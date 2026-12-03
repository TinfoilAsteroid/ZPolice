"""The Pi accelerator (PI_ACCEL: piaccel.asm, pi/piaccel; docs/PIACCEL.md), on its own build (tests/pi.nex) with the
Pi's Python driving nexsim's Pi debug slave (nexsim.PiDebugSlave) as it drives the Next's over SPI:
  * the mailbox layout in piaccel.asm and pi/piaccel/mailbox.py agree, and the header assembled into page 96 is
    the constants the Pi needs (the map's and htab's places, GRID, VIEW_H, NEAR, ...);
  * nexsim's slave answers as the Next's does: off until NextReg $A0 bit 1, SRAM physical, banks 5 and 7 only
    through BRAM and only paused;
  * with the Pi attached, the render test's ten views: every frame is the Pi's (pi_frames counts them, draw_city
    never runs), and each picture is the Z80's own (tests/ref/render.ref) but for the edges, where the Pi's floating
    point and the Z80's fixed point round differently: the proof that the Pi's maths is the Z80's. (Off the edges
    a few pixels may differ where a face is clipped at the screen's side on a pitched view: the Z80 clips those in
    2D, from rounded screen corners, the Pi in 3D);
  * with no Pi the build draws exactly the reference, without waiting;
  * a Pi that stops answering is timed out once, the Z80 draws that frame (exactly the reference), and the Pi is
    used again after PI_RETRY_FRAMES; a bad mailbox gets status error, with DoneSeq, so the Z80 isn't left waiting.
"""
import gzip
import os
import pickle
import subprocess
import sys

import zptest as zp
import test_render as tr
from test_hardware import SJASM, with_build

sys.path.insert(0, os.path.join(zp.ROOT, "pi"))
import nexsim  # noqa: E402
from piaccel import mailbox as mb  # noqa: E402
from piaccel.accel import PiAccel  # noqa: E402
from piaccel.protocol import PiDebug, page_address  # noqa: E402

NEX = os.path.join(zp.ROOT, "tests", "pi.nex")
SYM = os.path.join(zp.ROOT, "tests", "pi.sym")
POLL_T = 20_000             # the Pi polls the mailbox every POLL_T T-states in the emulator
MAX_DIFF = 0.025            # at most this share of a view's pixels may differ from the Z80's (the edges' rounding)
MAX_OFF_EDGE = 32           # and at most this many of them away from the Z80's edges (no edge in the 3 x 3 round)

_built = []


def build():
    """tests/pi.nex and its symbols: the PI_ACCEL build (once a run)"""
    if not _built:
        r = subprocess.run([SJASM, "--zxnext", "--nologo", "-DPI_ACCEL", "-DTEST_PI", f"--sym={SYM}", "zpolice.asm"],
                           cwd=zp.ROOT, capture_output=True, text=True)
        zp.check(r.returncode == 0, "the PI_ACCEL build failed:\n" + r.stdout[-2000:] + r.stderr[-2000:])
        _built.append(1)


def have_sjasm():
    if os.path.exists(SJASM):
        build()
        return True
    zp.note(f"no {SJASM}: skipped")
    return False


C_DIR = os.path.join(zp.ROOT, "pi", "c")
C_EXE = os.path.join(zp.ROOT, "tests", "piaccel_c.exe")
_c_built = []


def build_c():
    """pi/c built here (gcc, as the Pi builds it: no fused multiply-add; on x86 SSE doubles, not the x87's), or
    None if there's no gcc"""
    if not _c_built:
        import shutil
        gcc = shutil.which("gcc")
        if not gcc:
            _c_built.append(None)
        else:
            src = [f for f in sorted(os.listdir(C_DIR)) if f.endswith(".c")]
            r = subprocess.run([gcc, "-O2", "-Wall", "-Wextra", "-Werror", "-std=c99", "-ffp-contract=off",
                                "-msse2", "-mfpmath=sse", "-o", C_EXE] + src + ["-lm"],
                               cwd=C_DIR, capture_output=True, text=True)
            zp.check(r.returncode == 0, "pi/c doesn't build:\n" + r.stdout[-2000:] + r.stderr[-2000:])
            _c_built.append(C_EXE)
    return _c_built[0]


class PiC:
    """pi/c's program (piaccel --pipe) in place of PiAccel: each poll() a "P" line to it, its exchanges answered
    by the slave, its result back. The same frames, errors, last_ms, last_polys"""

    def __init__(self, slave, log=None, args=()):
        self.slave, self.logf = slave, log
        self.proc = subprocess.Popen([build_c(), "--pipe", *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     text=True, bufsize=1)
        self.frames = self.errors = self.last_polys = 0
        self.last_ms = 0.0

    def poll(self):
        self.proc.stdin.write("P\n")
        self.proc.stdin.flush()
        while True:
            line = self.proc.stdout.readline().rstrip("\r\n")
            zp.check(line, "pi/c stopped")
            if line.startswith("X "):
                reply = self.slave.exchange(bytes.fromhex(line[2:]))
                self.proc.stdin.write(reply.hex() + "\n")
                self.proc.stdin.flush()
            elif line.startswith("L "):
                if self.logf:
                    self.logf(line[2:])
            elif line.startswith("R "):
                what, frames, errors, ms, polys, figs, redo = line[2:].split("|")
                self.frames, self.errors, self.last_ms, self.last_polys = int(frames), int(errors), float(ms), \
                    int(polys)
                self.last_figs, self.last_redo = int(figs), int(redo)
                return what

    def close(self):
        try:
            self.proc.stdin.write("Q\n")
            self.proc.stdin.close()
        except OSError:
            pass
        self.proc.wait(timeout=10)


class Pi:
    """A Pi attached to the machine: polled every POLL_T T-states as the machine steps (cpu.stepi). answer: False
    leaves the mailbox unread (a Pi that has stopped). c: pi/c's program instead of the Python, each of its lists
    checked byte for byte against the Python's for the same mailbox (self.same counts them)"""

    def __init__(self, cpu, c=False, args=()):
        self.cpu = cpu
        slave = nexsim.PiDebugSlave(cpu)
        self.accel = PiC(slave, log=self.logged, args=args) if c else PiAccel(PiDebug(slave), log=self.logged)
        self.py = PiAccel(PiDebug(nexsim.PiDebugSlave(cpu))) if c and "--no-cull" in args else None
        self.same = 0
        self.list_lens = []             # each frame's list, bytes
        self.answer = True
        self.log = []
        self.seen = []
        self.next_t = 0
        step = cpu.stepi

        def stepi():
            step()
            if cpu.t >= self.next_t:
                self.next_t = cpu.t + POLL_T
                if self.answer:
                    self.seen.append(self.accel.poll())
                    if self.seen[-1] == "done":
                        page = cpu.page(mb.MAILBOX_PAGE)
                        self.list_lens.append(page[mb.LIST_LEN] | page[mb.LIST_LEN + 1] << 8)
                    if self.py and self.seen[-1] == "done":
                        self.compare()
        cpu.stepi = stepi

    def compare(self):
        """the C's list just written, against the Python's from the same mailbox and map"""
        page = self.cpu.page(mb.MAILBOX_PAGE)
        h = mb.Header(bytes(page[:mb.HEADER]))
        n = page[mb.LIST_LEN] | page[mb.LIST_LEN + 1] << 8
        from piaccel import city
        want = city.encode(self.py.work(h))
        got = bytes(page[mb.LIST:mb.LIST + n])
        zp.check(got == want, f"frame {h.frame_seq}: the C's list ({len(got)} bytes) isn't the Python's "
                 f"({len(want)}), first difference at {next((k for k in range(min(len(got), len(want))) if got[k] != want[k]), None)}")
        self.same += 1

    def logged(self, text):
        self.log.append(text)


def flips(cpu, n):
    """run n more Layer 2 flips; a frame may take the Z80's whole wait for the Pi (PI_WAIT_OUTER * 65536 polls)"""
    seen = []
    old = cpu.on_flip
    cpu.on_flip = lambda b: seen.append(b)
    try:
        zp.run_until(cpu, lambda: len(seen) >= n, f"{n} frames", limit=n * 80 * zp.FRAME_T)
    finally:
        cpu.on_flip = old


def ref():
    with gzip.open(tr.REF, "rb") as f:
        return pickle.load(f)


def set_cfg(cpu, **cfg):
    """The Next's settings for the Pi (piaccel.asm pi_cfg_*: up, down (MHz 8.8), quiet, fill), before the level
    starts (pi_level sends them)"""
    sym = zp.sym
    page = cpu.page(sym["PAGE_MAIN"])
    for name, v in cfg.items():
        a = sym["pi_cfg_" + name] - sym["MAIN_ADDR"]
        page[a] = v & 255
        if name in ("up", "down"):
            page[a + 1] = v >> 8


def views(attach, after_start=None, c=False, args=()):
    """the render test's views on the PI_ACCEL build: (pictures, T-states, the Pi or None, draw_city calls a view,
    the frames the Pi did: pi_frames)"""
    sym = zp.sym
    with zp.SD() as sd:
        cpu = zp.machine(sd)
        if "--fill" in args:
            set_cfg(cpu, fill=1)        # (the Next says who draws: --fill alone is overridden)
        pi = Pi(cpu, c, args) if attach else None
        calls = [0]
        zp.start_game(cpu)
        if after_start:
            after_start(cpu, pi)
        flips = []
        cpu.on_flip = lambda b: flips.append(1)
        dc, fp = sym["draw_city"], sym["fill_poly"]
        pics, times, z80, fills = [], [], [], []
        for x, z, h, yaw, pitch in tr.VIEWS:
            zp.set_camera(cpu, x << 16 | 0x8000, z << 16 | 0x8000, h, yaw, pitch)
            f0 = len(flips)
            while len(flips) < f0 + 1:
                cpu.stepi()
            t0, calls[0], nf = cpu.t, 0, 0
            while len(flips) < f0 + 2:
                if cpu.pc == dc:
                    calls[0] += 1
                elif cpu.pc == fp:
                    nf += 1
                cpu.stepi()
            times.append(cpu.t - t0)
            z80.append(calls[0])
            fills.append(nf)
            shown = cpu.nextreg.get(0x12, 0) * 2
            pics.append(b"".join(bytes(cpu.page(shown + i)) for i in range(4)))
        done = cpu.rd(sym["pi_frames"]) | cpu.rd(sym["pi_frames"] + 1) << 8
        if pi:
            pi.fills = fills
            if c:
                pi.accel.close()
        return pics, times, pi, z80, done


def test_mailbox_layout_matches():
    """piaccel.asm's PIMB_* offsets, commands, states and PAGE_PIACCEL are mailbox.py's; the assembled header's
    constants are the game's"""
    if not have_sjasm():
        return

    def go():
        s = zp.sym
        pairs = {"PIMB_MAGIC": mb.MAGIC_AT, "PIMB_VERSION": mb.VERSION_AT, "PIMB_COMMAND": mb.COMMAND,
                 "PIMB_STATUS": mb.STATUS, "PIMB_FRAME_SEQ": mb.FRAME_SEQ, "PIMB_DONE_SEQ": mb.DONE_SEQ,
                 "PIMB_PRESENT": mb.PRESENT, "PIMB_ERROR": mb.ERROR, "PIMB_VIEW_R": mb.VIEW_R,
                 "PIMB_MAP_PAGE": mb.MAP_PAGE, "PIMB_MAP_AT": mb.MAP_AT, "PIMB_COL_AT": mb.COL_AT,
                 "PIMB_HTAB": mb.HTAB, "PIMB_GRID": mb.GRID,
                 "PIMB_VIEW_H": mb.VIEW_H, "PIMB_VIEW_CY": mb.VIEW_CY, "PIMB_NEAR": mb.NEAR, "PIMB_VOID": mb.VOID,
                 "PIMB_FLAGS": mb.FLAGS, "PIMB_CAMERA": mb.CAMERA, "PIMB_TRIG": mb.TRIG,
                 "PIMB_HORIZON": mb.HORIZON, "PIMB_CANVAS_PAGE": mb.CANVAS_PAGE, "PIMB_GREY": mb.GREY,
                 "PIMB_SKY": mb.SKY, "PIMB_GROUND": mb.GROUND, "PIMB_DOT": mb.DOT, "PIMB_DOT_R": mb.DOT_R,
                 "PIMB_FIG_PAGE": mb.FIG_PAGE, "PIMB_ZOMBIES_AT": mb.ZOMBIES_AT, "PIMB_HUMANS_AT": mb.HUMANS_AT,
                 "PIMB_NMON": mb.NMON, "PIMB_ZREC": mb.ZREC, "PIMB_HUMAN_MAX": mb.HUMAN_MAX, "PIMB_HREC": mb.HREC,
                 "PI_FILL_MARK": mb.FILL_MARK, "PI_DOTS_MARK": mb.DOTS_MARK, "PI_LIST_STRIP": mb.LIST_STRIP,
                 "PI_LIST_DOTS": mb.LIST_DOTS, "PIMB_CFG_SEQ": mb.CFG_SEQ, "PIMB_CFG_UP": mb.CFG_UP,
                 "PIMB_CFG_DOWN": mb.CFG_DOWN, "PIMB_CFG_QUIET": mb.CFG_QUIET, "PIMB_CFG_FILL": mb.CFG_FILL,
                 "PIMB_MODE": mb.MODE, "PIMB_MAP_VER": mb.MAP_VER, "PIMB_FIGS_SEQ": mb.FIGS_SEQ,
                 "PIMB_LIST_LEN": mb.LIST_LEN, "PIMB_STATS": mb.STATS, "PIMB_LIST": mb.LIST, "PIMB_SIZE": mb.SIZE,
                 "PI_VERSION": mb.VERSION, "PI_CMD_DRAW": mb.CMD_DRAW, "PI_CMD_WAIT": mb.CMD_WAIT,
                 "PI_ST_READY": mb.ST_READY, "PI_ST_BUSY": mb.ST_BUSY, "PI_ST_DONE": mb.ST_DONE,
                 "PI_ST_ERROR": mb.ST_ERROR, "PI_PRESENT_MARK": mb.PRESENT_MARK, "PI_FLAG_WALL": mb.FLAG_WALL,
                 "PI_LIST_END": mb.LIST_END, "PI_LIST_FIG": mb.LIST_FIG, "PAGE_PIACCEL": mb.MAILBOX_PAGE}
        bad = [f"{k} {s.get(k)} != {v}" for k, v in pairs.items() if s.get(k) != v]
        zp.check(not bad, "piaccel.asm and mailbox.py differ: " + ", ".join(bad))
        zp.check(s["pi_mailbox"] == s["OCC_ADDR"], f"the mailbox isn't at the start of its page ({s['pi_mailbox']:04X})")
        with zp.SD() as sd:
            cpu = zp.machine(sd)
            h = mb.Header(bytes(cpu.page(mb.MAILBOX_PAGE)[:mb.HEADER]))
        zp.check(h.valid, f"no mailbox header in page {mb.MAILBOX_PAGE}: {h.raw[:8]}")
        want = {"map_page": s["PAGE_OCC1"], "map_at": s["city_map"] - s["TABLES_ADDR"],
                "col_at": s["city_col"] - s["TABLES_ADDR"], "grid": s["GRID"], "view_h": s["VIEW_H"],
                "view_cy": s["VIEW_CY"], "near": s["NEAR"], "void": s["VOID_CODE"], "flags": mb.FLAG_WALL,
                "command": mb.CMD_WAIT, "grey": s["MAP_GHOST_DARK"]}
        bad = [f"{k} {getattr(h, k)} != {v}" for k, v in want.items() if getattr(h, k) != v]
        zp.check(not bad, "the assembled header: " + ", ".join(bad))
        nex = open(NEX, "rb").read()
        zp.check(nex[8] == 1, "the .nex doesn't ask for 2MB (its mailbox is page 96)")
    with_build(NEX, SYM, go)


def test_slave():
    """nexsim's Pi debug slave: off until NextReg $A0 bit 1; SRAM physical; banks 5 and 7 hidden from the SRAM
    commands and reached through BRAM only while paused; the error bit"""
    cpu = nexsim.Cpu()
    d = PiDebug(nexsim.PiDebugSlave(cpu))
    zp.check(d.version() == (0, 0), "answers while off")
    cpu.set_nextreg(0xA0, 2)
    zp.check(d.version()[0] == 1, f"version {d.version()}")
    d.write_sram(page_address(96, 5), b"\x12\x34")
    zp.check(cpu.page(96)[5:7] == b"\x12\x34", "an SRAM write didn't reach page 96")
    cpu.page(7)[0x1000] = 0x55
    zp.check(d.read_sram(page_address(7, 0x1000), 1) == b"\x55", "an SRAM read of page 7")
    d.write_sram(page_address(10, 0), b"\x99")
    zp.check(cpu.page(10)[0] == 0, "an SRAM write reached bank 5")
    zp.check(d.status()[0] & 1 == 0, "the error bit set by plain commands")


def test_pi_draws_as_the_z80():
    """the ten views with the Pi attached: every frame the Pi's list, no draw_city, and each picture the Z80's but
    for the edges' rounding"""
    if not have_sjasm():
        return
    pics, times, pi, z80, done = with_build(NEX, SYM, lambda: views(True))
    ref_pics, ref_times = ref()
    a = pi.accel
    zp.check(not pi.log, "the Pi logged: " + " / ".join(pi.log)[:2000])
    zp.check("attached" in pi.seen, "the Pi never attached")
    zp.check(a.errors == 0, f"{a.errors} errors")
    zp.check(not any(z80), f"draw_city ran in views {[i for i, n in enumerate(z80) if n]}")
    zp.check(done >= len(tr.VIEWS), f"only {done} frames the Pi's")
    n = 256 * 128                       # the view: rows 0-127
    worst = worst_off = 0
    for i, (p, q) in enumerate(zip(pics, ref_pics)):
        diff = [k for k in range(n) if p[k] != q[k]]
        off = sum(not on_edge(q, k) for k in diff)
        worst = max(worst, len(diff) / n)
        worst_off = max(worst_off, off)
        zp.note(f"view {i} {tr.VIEWS[i]}: {len(diff)} of {n} pixels differ ({100 * len(diff) / n:.2f}%), "
                f"{off} off the edges; frame {ref_times[i]:,} -> {times[i]:,} T")
    zp.note(f"the Pi's last frame: {a.last_polys} polygons, {a.last_ms:.0f} ms of Python on this PC")
    zp.note(f"Z80 frame time, all views: {sum(ref_times):,} -> {sum(times):,} T "
            f"({100 * (sum(times) - sum(ref_times)) / sum(ref_times):+.1f}%, the Pi's time not counted)")
    zp.check(worst <= MAX_DIFF, f"a view differs by {100 * worst:.2f}% (at most {100 * MAX_DIFF:.1f}%)")
    zp.check(worst_off <= MAX_OFF_EDGE, f"a view has {worst_off} pixels differing off the edges (at most {MAX_OFF_EDGE})")


def test_c_draws_as_the_python():
    """pi/c (the C for the Pi, built here with gcc) on the ten views: every frame the C's, its list byte for byte
    the Python's for the same mailbox, and so each picture the Python Pi's"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    pics, times, pi, z80, done = with_build(NEX, SYM, lambda: views(True, c=True,
                                                                    args=["--no-cull", "--z80-trig"]))
    a = pi.accel
    zp.check(not pi.log, "the C logged: " + " / ".join(pi.log)[:2000])
    zp.check("attached" in pi.seen, "the C never attached")
    zp.check(a.errors == 0, f"{a.errors} errors")
    zp.check(not any(z80), f"draw_city ran in views {[i for i, n in enumerate(z80) if n]}")
    zp.check(done >= len(tr.VIEWS), f"only {done} frames the C's")
    zp.check(pi.same >= len(tr.VIEWS), f"only {pi.same} lists compared")
    zp.note(f"{pi.same} frames, every list the Python's; the C's last: {a.last_polys} polygons, "
            f"{a.last_ms:.2f} ms on this PC")


def test_c_bad_mailbox():
    """pi/c with a draw distance out of range: status error, the code, DoneSeq; then idle"""
    if not build_c():
        zp.note("no gcc: skipped")
        return
    cpu = nexsim.Cpu()
    cpu.set_nextreg(0xA0, 2)
    page = cpu.page(mb.MAILBOX_PAGE)
    page[0:4] = mb.MAGIC
    page[mb.VERSION_AT] = mb.VERSION
    page[mb.COMMAND], page[mb.STATUS], page[mb.FRAME_SEQ], page[mb.FIGS_SEQ] = mb.CMD_DRAW, mb.ST_READY, 7, 7
    page[mb.GRID], page[mb.VIEW_H], page[mb.NEAR], page[mb.VIEW_R] = 64, 128, 16, 200
    page[mb.MODE] = mb.PRESENT_MARK            # (posted under the mark a --no-cull Pi gives)
    log = []
    a = PiC(nexsim.PiDebugSlave(cpu), log=log.append, args=["--no-cull"])
    try:
        zp.check(a.poll() == "attached" and page[mb.PRESENT] == mb.PRESENT_MARK, "didn't mark itself present")
        zp.check(a.poll() == "error", "not an error")
        zp.check(page[mb.STATUS] == mb.ST_ERROR and page[mb.ERROR] == mb.ERR_BAD_MAILBOX and page[mb.DONE_SEQ] == 7,
                 f"status {page[mb.STATUS]}, error {page[mb.ERROR]}, DoneSeq {page[mb.DONE_SEQ]}")
        zp.check(a.poll() == "idle", "did the same frame twice")
        zp.check(any("bad mailbox" in m for m in log), f"not logged: {log}")
        page[0] = 0
        zp.check(a.poll() == "no game", "a mailbox without its magic not 'no game'")
    finally:
        a.close()


def test_c_script():
    """pi/c/piaccel.sh (tools/pi_shar.py) is up to date, and unpacks pi/c exactly even with junk after its end (as a
    transfer from the Next may leave), then runs make"""
    import shutil
    import tempfile
    sys.path.insert(0, os.path.join(zp.ROOT, "tools"))
    import pi_shar
    have = open(pi_shar.OUT, encoding="utf-8", newline="").read()
    zp.check(have == pi_shar.script(), "pi/c/piaccel.sh is out of date: run build.bat (tools/pi_shar.py)")
    sh = shutil.which("sh") or shutil.which("bash")
    if not sh:
        zp.note("no sh: the unpacking not tried")
        return
    with tempfile.TemporaryDirectory() as t:
        bin_ = os.path.join(t, "bin")
        os.makedirs(bin_)
        with open(os.path.join(bin_, "make"), "w", newline="\n") as f:
            f.write("#!/bin/sh\necho made > made.txt\n")
        os.chmod(os.path.join(bin_, "make"), 0o755)
        junk = os.path.join(t, "piaccel.sh")
        with open(junk, "wb") as f:
            f.write(have.encode() + bytes(range(256)) + b"\x1a" * 200 + b"}}} not shell (\n")
        out = os.path.join(t, "pic").replace("\\", "/")
        env = dict(os.environ, PATH=bin_ + os.pathsep + os.environ.get("PATH", ""))
        r = subprocess.run([sh, junk.replace("\\", "/"), out], capture_output=True, text=True, env=env)
        zp.check(r.returncode == 0, f"the script failed: {r.stdout[-500:]} {r.stderr[-500:]}")
        for name in pi_shar.FILES:
            want = open(os.path.join(pi_shar.SRC, name), encoding="utf-8").read().replace("\r\n", "\n")
            got = open(os.path.join(t, "pic", name), encoding="utf-8", newline="").read()
            zp.check(got == want, f"{name} unpacked differently")
        zp.check(os.path.exists(os.path.join(t, "pic", "made.txt")), "make wasn't run in the folder")


_py_views = []


def py_views():
    """the ten views with the Python Pi (the maths only: the Z80 fills), once a run"""
    if not _py_views:
        _py_views.append(with_build(NEX, SYM, lambda: views(True)))
    return _py_views[0]


def compare_views(pics, ref_pics, label):
    """(worst share of a view's pixels differing, most of them off an edge of the reference), each view noted"""
    n = 256 * 128
    worst = worst_off = 0
    for i, (p, q) in enumerate(zip(pics, ref_pics)):
        diff = [k for k in range(n) if p[k] != q[k]]
        off = sum(not on_edge(q, k) for k in diff)
        worst = max(worst, len(diff) / n)
        worst_off = max(worst_off, off)
        zp.note(f"{label} view {i}: {len(diff)} pixels differ, {off} off the edges")
    return worst, worst_off


def c_views(args):
    """the ten views with pi/c drawing the view, with these options; (pictures, times, the Pi, draw_city calls)"""
    pics, times, pi, z80, done = with_build(NEX, SYM, lambda: views(True, c=True, args=args))
    zp.check(not pi.log, "the C logged: " + " / ".join(pi.log)[:2000])
    zp.check(pi.accel.errors == 0, f"{pi.accel.errors} errors")
    zp.check(not any(z80), f"draw_city ran in views {[i for i, n in enumerate(z80) if n]}")
    zp.check(done >= len(tr.VIEWS), f"only {done} frames the Pi's")
    return pics, times, pi


def test_c_culls():
    """pi/c's default, the maths and the occlusion (the Z80 trig, to compare): the Z80 draws the view from a list of
    only what shows: the street dots (where the Pi puts them: a pixel off the Z80's at most), then each visible
    polygon as strips of its own pixels (filled from TA / TB, no edges walked, nothing twice) and the figures not
    wholly hidden; each picture the one the Z80 makes from the Python's whole list but for the dots, its frame time
    down. With --no-strips the visible polygons whole, the same pictures."""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    py_pics, py_times, py_pi, _, _ = py_views()
    dot = zp.sym["DOT_COL"]
    for args in (["--z80-trig", "--no-strips"], ["--z80-trig"]):
        pics, times, pi = c_views(args)
        n = 256 * 128
        for i, (p, q) in enumerate(zip(pics, py_pics)):
            diff = [k for k in range(n) if p[k] != q[k]]
            bad = [k for k in diff if p[k] != dot and q[k] != dot]
            zp.check(not bad, f"{args} view {i}: {len(bad)} pixels differ, not dots, e.g. {bad[:3]}")
            zp.check(len(diff) <= 64, f"{args} view {i}: {len(diff)} dot pixels differ")
        zp.note(f"{args}: Z80 frame time, all views: {sum(py_times):,} -> {sum(times):,} T "
                f"({100 * (sum(times) - sum(py_times)) / sum(py_times):+.1f}%); fill_poly calls "
                f"{sum(py_pi.fills)} -> {sum(pi.fills)}; the list {min(pi.list_lens)} to {max(pi.list_lens)} bytes")
        zp.check(sum(times) < sum(py_times), f"{args}: no faster")


def test_c_draws_the_view():
    """pi/c drawing the whole view itself (--fill: the sky and ground, the street dots, the buildings) with the
    Z80's trig and the roofs' own colours: each picture the one the Z80 makes itself (tests/ref/render.ref) but for the edges and
    the dots' rounding; the Z80 filling only the polygons over the figures that show, far fewer fill_poly calls,
    and its frame time well down"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    ref_pics, ref_times = ref()
    py_pics, _, py_pi, _, _ = py_views()
    pics, times, pi = c_views(["--fill", "--z80-trig", "--true-roofs"])
    worst, worst_off = compare_views(pics, ref_pics, "Z80 trig")
    for i in range(len(tr.VIEWS)):
        zp.note(f"view {i}: fill_poly {py_pi.fills[i]} -> {pi.fills[i]} calls; frame {ref_times[i]:,} -> "
                f"{times[i]:,} T")
    zp.note(f"Z80 frame time, all views: {sum(ref_times):,} -> {sum(times):,} T "
            f"({100 * (sum(times) - sum(ref_times)) / sum(ref_times):+.1f}%, the Pi's time not counted)")
    zp.check(worst <= MAX_DIFF, f"a view differs by {100 * worst:.2f}%")
    zp.check(worst_off <= MAX_OFF_EDGE, f"a view has {worst_off} pixels differing off the edges")
    zp.check(sum(pi.fills) < sum(py_pi.fills) // 4, f"the Z80 still fills {sum(pi.fills)} polygons "
             f"(of {sum(py_pi.fills)})")
    zp.check(sum(times) < sum(ref_times) // 2, "the Z80's frames not halved")


def test_c_own_trig():
    """pi/c with its own trig (the default): each picture close to the Z80's (the views are whole angles and
    cells, so only the sines' rounding and the edges differ)"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    ref_pics, _ = ref()
    pics, _, pi = c_views([])
    worst, worst_off = compare_views(pics, ref_pics, "own trig")
    zp.check(worst <= 0.05, f"a view differs by {100 * worst:.2f}%")


def test_c_grey_roofs():
    """pi/c drawing the view with grey roofs (--fill --grey-roofs: the proof it's the Pi drawing), the Z80's
    trig: the pixels that differ from the same with the roofs' own colours are the grey, and there are some"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    true_pics, _, _ = c_views(["--fill", "--z80-trig", "--true-roofs"])
    pics, _, pi = c_views(["--fill", "--z80-trig"])          # (filling: the roofs grey, as the game has it)
    grey = zp.sym["MAP_GHOST_DARK"]
    total = 0
    for i, (p, q) in enumerate(zip(pics, true_pics)):
        diff = [k for k in range(256 * 128) if p[k] != q[k]]
        bad = [k for k in diff if p[k] != grey]
        zp.check(not bad, f"view {i}: {len(bad)} pixels differ and aren't grey, e.g. {bad[:3]}")
        total += len(diff)
    zp.check(total > 1000, f"only {total} pixels turned grey: the roofs aren't the Pi's")
    zp.note(f"{total} roof pixels grey over the ten views")


def on_edge(pic, k, w=256, h=128):
    """pixel k of a view is on an edge of it: a pixel of another colour in the 3 x 3 round it"""
    x, y = k % w, k // w
    c = pic[k]
    return any(pic[yy * w + xx] != c for yy in range(max(0, y - 1), min(h, y + 2))
               for xx in range(max(0, x - 1), min(w, x + 2)))


def test_no_pi():
    """with no Pi the PI_ACCEL build draws exactly the reference, and never waits"""
    if not have_sjasm():
        return
    pics, times, _, z80, _ = with_build(NEX, SYM, lambda: views(False))
    ref_pics, ref_times = ref()
    bad = [i for i, (p, q) in enumerate(zip(pics, ref_pics)) if p != q]
    zp.check(not bad, f"views {bad} differ from the reference")
    zp.check(all(n == 1 for n in z80), f"draw_city calls {z80}")
    zp.note(f"frame time, all views: {sum(ref_times):,} -> {sum(times):,} T (pi_begin's check)")


def test_timeout_and_back():
    """a Pi that stops answering: one time out, the Z80 draws (the reference, exactly), the Pi used again after
    PI_RETRY_FRAMES frames"""
    if not have_sjasm():
        return

    def go():
        sym = zp.sym
        main = lambda cpu, name: cpu.page(sym["PAGE_MAIN"])[sym[name] - sym["MAIN_ADDR"]]   # noqa: E731
        with zp.SD() as sd:
            cpu = zp.machine(sd)
            pi = Pi(cpu)
            zp.start_game(cpu)
            flips(cpu, 2)
            zp.check(main(cpu, "pi_frames") > 0, "the Pi isn't drawing")
            pi.answer = False
            flips(cpu, 1)
            zp.check(main(cpu, "pi_timeouts") == 1, f"{main(cpu, 'pi_timeouts')} time outs")
            zp.check(main(cpu, "pi_offline") > 0, "not drawing on the Z80 after the time out")
            pi.answer = True
            done = main(cpu, "pi_frames")
            flips(cpu, 4)
            zp.check(main(cpu, "pi_timeouts") == 1, "timed out again")
            zp.check(main(cpu, "pi_frames") == done, "the Pi was used before PI_RETRY_FRAMES")
            flips(cpu, sym["PI_RETRY_FRAMES"] + 2)
            zp.check(main(cpu, "pi_frames") > done, "the Pi wasn't used again")
            zp.check(pi.accel.errors == 0 and not pi.log, f"errors: {pi.log}")
    with_build(NEX, SYM, go)


def test_c_timeout():
    """pi/c drawing the view (--fill), then stopping: the frame it was to draw is timed out, and the Z80 clears the view
    and draws the dots itself before the city (the view isn't left as the last frame's); the Pi used again after
    PI_RETRY_FRAMES"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return

    def go():
        sym = zp.sym
        main = lambda cpu, name: cpu.page(sym["PAGE_MAIN"])[sym[name] - sym["MAIN_ADDR"]]   # noqa: E731
        with zp.SD() as sd:
            cpu = zp.machine(sd)
            set_cfg(cpu, fill=1)
            pi = Pi(cpu, c=True, args=["--fill"])
            try:
                zp.start_game(cpu)
                flips(cpu, 2)
                zp.check(main(cpu, "pi_frames") > 0, "the Pi isn't drawing")
                cs, dd = sym["clear_screen"], sym["draw_dots"]
                hits = {cs: 0, dd: 0}
                step = cpu.stepi

                def watch():
                    if cpu.pc in hits:
                        hits[cpu.pc] += 1
                    step()
                cpu.stepi = watch
                flips(cpu, 1)
                zp.check(hits[cs] == 0 and hits[dd] == 0, f"the Z80 cleared the Pi's view: {hits}")
                pi.answer = False
                flips(cpu, 1)
                zp.check(main(cpu, "pi_timeouts") == 1, f"{main(cpu, 'pi_timeouts')} time outs")
                zp.check(hits[cs] == 1 and hits[dd] == 1, f"timed out: the view not cleared and dotted: {hits}")
                pi.answer = True
                done = main(cpu, "pi_frames")
                flips(cpu, sym["PI_RETRY_FRAMES"] + 3)
                zp.check(main(cpu, "pi_frames") > done, "the Pi wasn't used again")
            finally:
                pi.accel.close()
    with_build(NEX, SYM, go)


class FakeAlpine:
    """AlpineNext's shell on the Pi's UART, as nexsim's UART device (cpu.uart): bytes come through only at the
    speed set (baud), the shell echoes until stty -echo, prints its prompts, and runs what pi_deploy.asm sends:
    the probe, the version check, the upload (heredocs into files in /ram, base64 -d, the md5 check), starting
    piaccel (on_start() then) and pgrep. files: /ram's, kept between boots if passed in."""

    FSYS = (28000000, 28571429, 29464286, 30000000, 31000000, 32000000, 33000000, 27000000)

    def __init__(self, cpu, baud, files=None, on_start=None):
        self.cpu, self.baud, self.on_start = cpu, baud, on_start
        self.files = files if files is not None else {}
        self.presc, self.rx, self.line, self.echo = 0, bytearray(), bytearray(), True
        self.here = None                # (file, end mark) while a heredoc is read
        self.started = False
        self.lines = []                 # every command line run
        self.uploads = 0

    def in_sync(self):
        want = self.FSYS[self.cpu.nextreg.get(0x11, 0) & 7] // self.baud
        return self.presc == want

    def port_in(self, port):
        if port == 0x133B:
            return 0x10 | (1 if self.rx else 0)
        if port == 0x143B:
            return self.rx.pop(0) if self.rx else 0
        return 0

    def port_out(self, port, v):
        if port == 0x153B and v & 0x10:
            self.presc = (self.presc & 0x3FFF) | (v & 7) << 14
        elif port == 0x143B:
            if v & 0x80:
                self.presc = (self.presc & ~(0x7F << 7)) | (v & 0x7F) << 7
            else:
                self.presc = (self.presc & ~0x7F) | v & 0x7F
        elif port == 0x163B and v & 0x80:
            self.rx.clear()
        elif port == 0x133B and self.in_sync():
            self.byte(v)

    def say(self, text):
        self.rx += text.encode()

    def byte(self, v):
        if v == 3:                      # ^C
            self.line.clear()
            self.here = None
            self.say("^C\r\nalpinenext:/ram# ")
            return
        if v in (10, 13):
            if self.echo:
                self.say("\r\n")
            line = self.line.decode()
            self.line.clear()
            self.run(line)
            return
        self.line.append(v)
        if self.echo:
            self.rx.append(v)

    def run(self, line):
        import base64
        import hashlib
        import re
        if self.here:
            name, end = self.here
            if line == end:
                self.here = None
                self.say("alpinenext:/ram# ")
            else:
                self.files[name] = self.files.get(name, b"") + line.encode() + b"\n"
                self.say("> ")
            return
        self.lines.append(line)
        m = re.match(r"cat >> (\S+) <<'(\w+)'$", line)
        if m:
            self.here = (m.group(1), m.group(2))
            self.say("> ")
            return
        if line == "echo ZP$((1+1))K":
            self.say("ZP2K\r\n")
        elif line == "stty -echo":
            self.echo = False
        elif line.startswith('[ "$(cat /ram/zpv'):
            md5 = re.search(r"= ([0-9a-f]{32}) \]", line).group(1)
            have = self.files.get("/ram/zpv") == (md5 + "\n").encode() and "/ram/piaccel" in self.files
            self.say("ZP8H\r\n" if have else "ZP9N\r\n")
        elif line == "rm -f /ram/zp.b64":
            self.files.pop("/ram/zp.b64", None)
            self.uploads += 1
        elif line == "echo ZP$((4+1))A":
            self.say("ZP5A\r\n")
        elif line.startswith("base64 -d /ram/zp.b64"):
            md5 = re.search(r"= ([0-9a-f]{32}) \]", line).group(1)
            data = base64.b64decode(self.files.get("/ram/zp.b64", b""))
            if hashlib.md5(data).hexdigest() == md5:
                self.files["/ram/piaccel"] = data
                self.files["/ram/zpv"] = (md5 + "\n").encode()
                self.files.pop("/ram/zp.b64", None)
                self.say("ZP6V\r\n")
        elif line.startswith("pkill -x piaccel; nohup /ram/piaccel"):
            if "/ram/piaccel" in self.files and not self.started:
                self.started = True
                if self.on_start:
                    self.on_start()
        elif line.startswith("sleep 1; pgrep -x piaccel"):
            if self.started:
                self.say("ZP8R\r\n")
        self.say("alpinenext:/ram# ")


def deploy_boot(baud, files=None):
    """a boot of the PI_ACCEL build with pi_deploy on and AlpineNext on the UART at baud; pi/c (the C) started
    as the shell starts piaccel: (the shell, pd_state, the speed found, the Pi)"""
    sym = zp.sym
    with zp.SD() as sd:
        cpu = zp.machine(sd)
        cpu.page(sym["PAGE_PIDEPLOY"])[sym["pd_enable"] - sym["LOGIC_ADDR"]] = 1
        pis = []
        shell = FakeAlpine(cpu, baud, files, on_start=lambda: pis.append(Pi(cpu, c=True)))
        cpu.uart = shell
        try:
            zp.run_until(cpu, lambda: zp.at_scan(cpu, sym["PAGE_MAINMENU"]), "the main menu", limit=3_000_000_000)
            page = cpu.page(sym["PAGE_PIDEPLOY"])
            state = page[sym["pd_state"] - sym["LOGIC_ADDR"]]
            speed = page[sym["pd_baud"] - sym["LOGIC_ADDR"]]
        finally:
            for pi in pis:
                pi.accel.close()
        return shell, state, speed, (pis[0] if pis else None)


def test_c_map_copy():
    """pi/c's default keeps its own copy of the map, read again only when map_ver changes: a building in view
    knocked down (made road) with MAP_CHANGED's count, every picture still the Python's (which reads the map
    fresh each frame); knocked down without the count, the Pi's pictures keep the building (its copy)"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    sym = zp.sym

    def knock(bump):
        def hook(cpu, pi):
            flips(cpu, 2)                               # (the Pi's copy read first)
            m = cpu.page(sym["PAGE_OCC1"])
            base = sym["city_map"] - sym["TABLES_ADDR"]
            x, z = tr.VIEWS[0][0], tr.VIEWS[0][1]
            for dz in range(2, 8):                      # the first building ahead of view 0
                k = base + (z + dz) * 64 + x
                if m[k] & 0x1F and m[k] & 0x1F < 16:
                    m[k] &= 0xE0
                    break
            if bump:
                cpu.wr(sym["map_ver"], (cpu.rd(sym["map_ver"]) + 1) & 255)
        return hook

    def go(c, bump):
        return views(True, after_start=knock(bump), c=c, args=["--z80-trig"] if c else ())
    py_pics = with_build(NEX, SYM, lambda: go(False, True))[0]
    pics, _, pi, _, _ = with_build(NEX, SYM, lambda: go(True, True))
    zp.check(not pi.log and pi.accel.errors == 0, f"errors: {pi.log}")
    dot = sym["DOT_COL"]
    bad = [i for i, (p, q) in enumerate(zip(pics, py_pics))
           if any(a != b and a != dot and b != dot for a, b in zip(p, q))]
    zp.check(not bad, f"views {bad} aren't the Python's (but for the dots) after the map changed")
    stale = with_build(NEX, SYM, lambda: go(True, False))[0]
    zp.check(stale[0] != py_pics[0], "the map copy was read again with no change counted (or the building "
             "isn't in view 0)")


def test_c_settings():
    """The Next's settings, taken up by the Pi at the level's start: the SPI clocks (2.5 and 3.0 MHz here), quiet
    off (it logs them), and the Pi drawing the view (its mark F: the Next neither clears nor dots)"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return

    def go():
        sym = zp.sym
        with zp.SD() as sd:
            cpu = zp.machine(sd)
            set_cfg(cpu, up=0x0280, down=0x0300, quiet=0, fill=1)
            pi = Pi(cpu, c=True)
            try:
                zp.start_game(cpu)
                flips(cpu, 3)
                page = cpu.page(mb.MAILBOX_PAGE)
                zp.check(page[mb.PRESENT] == mb.FILL_MARK, f"the mark {chr(page[mb.PRESENT])!r}, not F")
                said = [m for m in pi.log if m.startswith("settings")]
                zp.check(said and "reading at 2.50 MHz, writing at 3.00 MHz" in said[0] and "drawing the view"
                         in said[0], f"the settings logged: {said}")
                main = cpu.page(sym["PAGE_MAIN"])
                zp.check(main[sym["pi_skip"] - sym["MAIN_ADDR"]] or pi.accel.frames, "the Pi isn't drawing")
            finally:
                pi.accel.close()
    with_build(NEX, SYM, go)


def test_settings_menu():
    """The debug level select (key 9) on the PI_ACCEL build: cursor down to each of the Pi's settings, left / right
    to change it (fill on, quiet off, reading 4 -> 6 MHz, writing 11 -> 10 MHz), the chosen line yellow; SPACE: the
    level starts and pi_level sends them to the mailbox"""
    if not have_sjasm():
        return

    def go():
        sym = zp.sym
        sys.path.insert(0, os.path.dirname(__file__))
        import test_debug_keys as dk
        with zp.SD() as sd:
            cpu = zp.machine(sd)
            zp.start_game(cpu)
            zp.frames(cpu, 2)
            main = cpu.page(sym["PAGE_MAIN"])

            def var(name, n=1):
                a = sym[name] - sym["MAIN_ADDR"]
                return main[a] | (main[a + 1] << 8 if n == 2 else 0)
            cpu.keys = {"9"}
            zp.run_until(cpu, lambda: dk.in_select(cpu), "the level select")
            dk.scans(cpu, "", 1)
            for keys in (("DOWN", "RIGHT"), ("DOWN", "LEFT"), ("DOWN", "RIGHT", "RIGHT"), ("DOWN", "LEFT")):
                for k in keys:
                    dk.tap(cpu, k)
            zp.check(var("dls_item") == 4, f"the line chosen: {var('dls_item')}, not 4")
            attr = cpu.rd(sym["ULA_ATTR"] + (sym["DLS_ROW"] + 4) * 32 + sym["DLS_COL"] + 2)
            zp.check(attr == sym["DLS_SEL_ATTR"], f"the chosen line's colour {attr:02X}")
            got = (var("pi_cfg_fill"), var("pi_cfg_quiet"), var("pi_cfg_up", 2), var("pi_cfg_down", 2))
            zp.check(got == (1, 0, 0x0600, 0x0A00), f"the settings {got}")
            dk.start_level(cpu)
            page = cpu.page(mb.MAILBOX_PAGE)
            sent = (page[mb.CFG_FILL], page[mb.CFG_QUIET], page[mb.CFG_UP] | page[mb.CFG_UP + 1] << 8,
                    page[mb.CFG_DOWN] | page[mb.CFG_DOWN + 1] << 8)
            zp.check(sent == got, f"the mailbox's settings {sent}, not {got}")
    with_build(NEX, SYM, go)


def test_deploy():
    """At start-up the PI_ACCEL build finds AlpineNext's shell on the Pi's UART (here at 576000 baud, the 4th
    speed it tries), sends tools/pi_build.py's program (pi/bin/piaccel) with its acknowledged chunks and md5
    check, starts it and sees it running (pgrep, then the mailbox marked: pd_state PD_RUNNING); booted again
    with the program still in /ram, it isn't sent again"""
    if not have_sjasm():
        return
    binp = os.path.join(zp.ROOT, "pi", "bin", "piaccel")
    if not os.path.exists(binp) or not build_c():
        zp.note("no cross-compiled pi/bin/piaccel (Zig) or no gcc: skipped")
        return

    def go():
        sym = zp.sym
        shell, state, speed, pi = deploy_boot(576000)
        zp.check(speed == 3, f"the speed found: {speed}, not 3 (576000)")
        zp.check(shell.files.get("/ram/piaccel") == open(binp, "rb").read(), "the program on the Pi isn't "
                 "pi/bin/piaccel")
        zp.check(shell.started, "piaccel not started")
        zp.check(state == sym["PD_RUNNING"], f"pd_state {state}, not running (the handshake)")
        zp.check(pi and "attached" in pi.seen, "the Pi never marked the mailbox")
        zp.note(f"sent in {shell.uploads} upload, {len(shell.lines)} shell lines")
        files = dict(shell.files)
        shell2, state2, _, _ = deploy_boot(576000, files)
        zp.check(shell2.uploads == 0, "the program sent again though it was there")
        zp.check(state2 == sym["PD_RUNNING"], f"booted again: pd_state {state2}")
    with_build(NEX, SYM, go)


def test_deploy_no_pi():
    """Nothing on the UART: every speed tried, no answer, pd_state PD_NO_PI, the game starts as before"""
    if not have_sjasm():
        return

    def go():
        sym = zp.sym
        with zp.SD() as sd:
            cpu = zp.machine(sd)
            cpu.page(sym["PAGE_PIDEPLOY"])[sym["pd_enable"] - sym["LOGIC_ADDR"]] = 1
            t0 = cpu.t
            zp.run_until(cpu, lambda: zp.at_scan(cpu, sym["PAGE_MAINMENU"]), "the main menu", limit=3_000_000_000)
            state = cpu.page(sym["PAGE_PIDEPLOY"])[sym["pd_state"] - sym["LOGIC_ADDR"]]
            zp.check(state == sym["PD_NO_PI"], f"pd_state {state}, not PD_NO_PI")
            zp.note(f"start-up with the probes: {(cpu.t - t0) / 28e6:.2f} s at 28 MHz")
    with_build(NEX, SYM, go)


def test_bad_mailbox():
    """a draw distance out of range: status error, error code, DoneSeq = FrameSeq"""
    cpu = nexsim.Cpu()
    cpu.set_nextreg(0xA0, 2)
    page = cpu.page(mb.MAILBOX_PAGE)
    page[0:4] = mb.MAGIC
    page[mb.VERSION_AT] = mb.VERSION
    page[mb.PRESENT] = mb.PRESENT_MARK
    page[mb.COMMAND], page[mb.STATUS], page[mb.FRAME_SEQ], page[mb.FIGS_SEQ] = mb.CMD_DRAW, mb.ST_READY, 7, 7
    page[mb.GRID], page[mb.VIEW_H], page[mb.NEAR], page[mb.VIEW_R] = 64, 128, 16, 200
    a = PiAccel(PiDebug(nexsim.PiDebugSlave(cpu)))
    zp.check(a.poll() == "error", "not an error")
    zp.check(page[mb.STATUS] == mb.ST_ERROR and page[mb.ERROR] == mb.ERR_BAD_MAILBOX and page[mb.DONE_SEQ] == 7,
             f"status {page[mb.STATUS]}, error {page[mb.ERROR]}, DoneSeq {page[mb.DONE_SEQ]}")
    zp.check(a.poll() == "idle", "did the same frame twice")


if __name__ == "__main__":
    zp.main(globals())
