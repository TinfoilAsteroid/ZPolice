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
        self.frames = self.errors = self.last_polys = self.last_sent = 0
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
                what, frames, errors, ms, polys, figs, redo, sent = line[2:].split("|")
                self.last_sent = int(sent)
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

    def trouble(self):
        """What it logged but the settings and the vision mode (which it says each time they change, quiet or
        not)"""
        return [x for x in self.log if not x.startswith(("settings: ", "vision: "))]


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
        if c:                           # (the Next says who draws: --fill alone is overridden)
            set_cfg(cpu, fill=1 if "--fill" in args else 0)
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
                 "PIMB_FIGS_LEN": mb.FIGS_LEN, "PIMB_LIST2": mb.LIST2, "PIMB_VIEW_SEQ": mb.VIEW_SEQ,
                 "PIMB_ANIMS": mb.ANIMS, "PIMB_FIGS": mb.FIGS, "PIMB_DIRTY_N": mb.DIRTY_N,
                 "PI_LIST_RECT": mb.LIST_RECT, "PI_LIST_SPR": mb.LIST_SPR, "PI_LIST_DEVIL": mb.LIST_DEVIL,
                 "PI_LIST_PARTS": mb.LIST_PARTS, "PI_LIST_LINE": mb.LIST_LINE, "PI_LIST_SPANS": mb.LIST_SPANS, "PI_LIST_RUNS": mb.LIST_RUNS,
                 "PI_FILL_MARK": mb.FILL_MARK, "PI_DOTS_MARK": mb.DOTS_MARK, "PI_LIST_STRIP": mb.LIST_STRIP,
                 "PI_LIST_DOTS": mb.LIST_DOTS, "PIMB_CFG_SEQ": mb.CFG_SEQ, "PIMB_CFG_UP": mb.CFG_UP,
                 "PIMB_CFG_DOWN": mb.CFG_DOWN, "PIMB_CFG_QUIET": mb.CFG_QUIET, "PIMB_CFG_FILL": mb.CFG_FILL, "PIMB_CFG_WIN": mb.CFG_WIN, "PIMB_VISION": mb.VISION, "PIMB_LIGHT": mb.LIGHT,
                 "PIMB_MODE": mb.MODE, "PIMB_CLEARED": mb.CLEARED, "PIMB_DIRTY_PAGE": mb.DIRTY_PAGE,
                 "PIMB_DIRTY": mb.DIRTY, "PIMB_LIST_MAX": mb.LIST_MAX, "PIMB_MAP_VER": mb.MAP_VER, "PIMB_FIGS_SEQ": mb.FIGS_SEQ,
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
    zp.check(not pi.trouble(), "the Pi logged: " + " / ".join(pi.log)[:2000])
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
    zp.check(not pi.trouble(), "the C logged: " + " / ".join(pi.log)[:2000])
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
    zp.check(not pi.trouble(), "the C logged: " + " / ".join(pi.log)[:2000])
    zp.check(pi.accel.errors == 0, f"{pi.accel.errors} errors")
    zp.check(not any(z80), f"draw_city ran in views {[i for i, n in enumerate(z80) if n]}")
    zp.check(done >= len(tr.VIEWS), f"only {done} frames the Pi's")
    return pics, times, pi


def moved(p, q, dot):
    """the pixels of p that aren't q's, nor a dot's, nor a figure's a pixel over (the Pi places the figures from the
    camera's fraction, the Z80 in whole steps): neither colour next to the other picture's"""
    def near(a, pic, k):
        x, y = k & 255, k >> 8
        return any(pic[j << 8 | i] == a for j in range(max(0, y - 1), min(128, y + 2))
                   for i in range(max(0, x - 1), min(256, x + 2)))
    return [k for k in range(256 * 128) if p[k] != q[k] and p[k] != dot and q[k] != dot
            and not (near(p[k], q, k) and near(q[k], p, k))]


def test_c_culls():
    """pi/c's default, the maths and the occlusion (the Z80 trig, to compare): the Z80 draws the view from a list of
    only what shows: the street dots (where the Pi puts them: a pixel off the Z80's at most), then each visible
    polygon as strips of its own pixels (filled from TA / TB, no edges walked, nothing twice) and the figures not
    wholly hidden; each picture the one the Z80 makes from the Python's whole list but for the dots and a figure's
    place (a pixel at most: moved), its frame time down. With --no-strips the visible polygons whole, the same pictures."""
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
            bad = moved(p, q, dot)
            zp.check(not bad, f"{args} view {i}: {len(bad)} pixels differ, not dots nor a figure's a pixel over, "
                     f"e.g. {bad[:3]}")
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
    pics, _, pi = c_views(["--fill", "--z80-trig", "--no-windows"])   # (filling: the roofs grey, as the game has it)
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
            zp.check(pi.accel.errors == 0 and not pi.trouble(), f"errors: {pi.log}")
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
        self.ready = True               # the ready check's answer (False: something missing)
        self.screen = []                # the start-up screen's rows (deploy_boot)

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
        elif line.startswith("[ -d /ram ] && [ -w /ram ]"):
            self.say("ZP7Y\r\n" if self.ready else "ZP6F\r\n")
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


def boot_screen(cpu):
    """The start-up screen's rows of text (pi_deploy.asm's stages), read off the ULA screen: [(text, attribute)]
    for each row with any text"""
    sym = zp.sym
    font = [bytes(cpu.rd(sym["font8"] + c * 8 + k) for k in range(8)) for c in range(64)]
    ula = cpu.page(sym["PAGE_ULA0"])
    rows = []
    for row in range(24):
        text = ""
        for col in range(32):
            at = (row & 24) * 256 + (row & 7) * 32 + col
            cell = bytes(ula[at + 256 * y] for y in range(8))
            text += chr(32 + font.index(cell)) if cell in font else "?"
        if text.strip():
            rows.append((text.rstrip(), ula[0x1800 + row * 32]))
    return rows


def deploy_boot(baud, files=None, ready=True):
    """a boot of the PI_ACCEL build with pi_deploy on and AlpineNext on the UART at baud; pi/c (the C) started
    as the shell starts piaccel: (the shell, pd_state, the speed found, the Pi); the start-up screen's rows in
    shell.screen.  ready: the shell's answer to the ready check"""
    sym = zp.sym
    with zp.SD() as sd:
        cpu = zp.machine(sd)
        cpu.page(sym["PAGE_PIDEPLOY"])[sym["pd_enable"] - sym["LOGIC_ADDR"]] = 1
        pis = []
        shell = FakeAlpine(cpu, baud, files, on_start=lambda: pis.append(Pi(cpu, c=True)))
        shell.ready = ready
        cpu.uart = shell
        try:
            zp.run_until(cpu, lambda: cpu.pc == sym["pi_deploy_boot"], "the Pi's start", limit=3_000_000_000)
            zp.run_until(cpu, lambda: cpu.pc == sym["kbd_double_on"], "the Pi started", limit=3_000_000_000)
            shell.screen = boot_screen(cpu)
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
    zp.check(not pi.trouble() and pi.accel.errors == 0, f"errors: {pi.log}")
    dot = sym["DOT_COL"]
    bad = [i for i, (p, q) in enumerate(zip(pics, py_pics))
           if moved(p, q, dot)]
    zp.check(not bad, f"views {bad} aren't the Python's (but for the dots, and a pixel's place) after the map changed")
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
                zp.check(said and "reading at 2.50 MHz, writing at 3.00 MHz" in said[-1] and "drawing the view"
                         in said[-1], f"the settings logged: {said}")
                main = cpu.page(sym["PAGE_MAIN"])
                zp.check(main[sym["pi_skip"] - sym["MAIN_ADDR"]] or pi.accel.frames, "the Pi isn't drawing")
            finally:
                pi.accel.close()
    with_build(NEX, SYM, go)


def test_settings_menu():
    """The debug level select (key 9) on the PI_ACCEL build: cursor down to each of the Pi's settings, left / right
    to change it (fill off, on, A/B, on; quiet off; reading 4 -> 6 MHz, writing 11 -> 10 MHz), the chosen line yellow; SPACE: the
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
            for keys in (("DOWN", "LEFT", "RIGHT", "RIGHT", "LEFT"), ("DOWN", "LEFT"), ("DOWN", "RIGHT", "RIGHT"), ("DOWN", "LEFT")):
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


def log_key(pi):
    """Key 9's menu in the game, D pressed (with a Pi that has a log, or none), then a setting changed and 9 to
    carry on: (the file saved or None, the menu's last line after D, the shell)"""
    import tempfile
    import test_debug_keys as dk
    import test_getlog as tg
    sym = zp.sym
    with zp.SD() as sd, tempfile.TemporaryDirectory() as ram:
        with open(os.path.join(ram, "piaccel.log"), "w", newline="\n") as f:
            f.write(tg.LOG)
        cpu = zp.machine(sd)
        zp.start_game(cpu)
        zp.frames(cpu, 2)
        font = [bytes(cpu.rd(sym["font8"] + c * 8 + k) for k in range(8)) for c in range(64)]

        def line():
            """The menu's last line, read off the ULA screen; and its colours"""
            row, text = sym["DLS_ROW3"], ""
            at = sym["ULA_BMP"] + (row & 24) * 256 + (row & 7) * 32 + sym["DLS_COL2"]
            for k in range(sym["DLS_W3"]):
                text += chr(32 + font.index(bytes(cpu.rd(at + k + 256 * y) for y in range(8))))
            return text.strip(), {cpu.rd(sym["ULA_ATTR"] + row * 32 + sym["DLS_COL2"] + k) for k in range(sym["DLS_W3"])}

        cpu.keys = {"9"}
        zp.run_until(cpu, lambda: dk.in_select(cpu), "the level select")
        dk.scans(cpu, "", 1)
        zp.check(line()[0] == "D: SAVE THE PI LOG TO SD CARD", f"the menu's last line: {line()[0]!r}")
        shell = cpu.uart = tg.Shell(cpu, 576000, ram, spoil=(2,)) if pi else None
        cpu.page(mb.MAILBOX_PAGE)[mb.PRESENT] = mb.FILL_MARK    # (a Pi had joined)
        cpu.keys = {"D"}
        zp.run_until(cpu, lambda: cpu.pc == sym["pi_log_key"], "D")
        cpu.keys = set()
        slot0 = cpu.mmu[0], cpu.mmu[1], cpu.mmu[2], cpu.mmu[3], cpu.mmu[4], cpu.mmu[5]
        zp.run_until(cpu, lambda: cpu.pc == sym["kbd_scan"], "the menu again", limit=3_000_000_000)
        zp.check((*slot0, sym["PAGE_WEAPONS"], sym["PAGE_INPUT"]) == tuple(cpu.mmu), f"the pages after: {cpu.mmu}")
        zp.check(cpu.iff, "interrupts left off")
        zp.check(not getattr(cpu, "esx_files", {}), "a file left open")
        said, _ = line()
        cpu.page(mb.MAILBOX_PAGE)[mb.PRESENT] = 0       # (none is really there to wait for)
        dk.tap(cpu, "RIGHT")            # the menu still works: the level, and the line as it was
        zp.check(cpu.rd(sym["dls_level"]) == cpu.rd(sym["level"]) + 2, "the menu's level didn't change")
        zp.check(line()[0].startswith("D: SAVE"), f"the line after a change: {line()[0]!r}")
        cpu.keys = {"9"}
        zp.run_until(cpu, lambda: cpu.pc == sym["clock_reset"], "9: back to the game")
        cpu.keys = set()
        zp.check(line() == ("", {sym["VIEW_ATTR"]}), f"the line not cleared: {line()}")
        zp.frames(cpu, 3)
        path = os.path.join(cpu.esx_root, "PIACCEL.LOG")
        data = open(path, "rb").read() if os.path.exists(path) else None
        return data, said, shell


def test_log_key():
    """D in key 9's menu saves the Pi's log to the SD card (pi_logkey.asm), a part spoiled on the way asked for
    again, never more than the UART holds, and the game carries on; with no Pi it says so and saves nothing"""
    if not have_sjasm():
        return

    def go():
        import test_getlog as tg
        if tg.bash():
            data, said, shell = log_key(True)
            zp.check(said == "SAVED: SD CARD'S /PIACCEL.LOG", f"it said {said!r}")
            zp.check(data and tg.LOG.replace("\n", "\r\n").encode() in data, "the log isn't what's saved")
            zp.check(shell.most <= 512, f"{shell.most} bytes at once: over the UART's 512")
        else:
            zp.note("no shell: only without a Pi")
        data, said, _ = log_key(False)
        zp.check(said == "NO ANSWER FROM THE PI" and data is None, f"no Pi: it said {said!r}")
    with_build(NEX, SYM, go)


def test_log_key_turns_timing_on():
    """D with a Pi drawing but quiet (the defaults): the file has the game's counts and says there are no times,
    PI FILL goes to A/B, shown and sent; the game played on, D again: the file has both ways' frame times"""
    if not have_sjasm():
        return
    import test_getlog as tg
    if not build_c() or not tg.bash():
        zp.note("no gcc or no shell: skipped")
        return

    def go():
        import tempfile
        import test_debug_keys as dk
        sym = zp.sym
        with zp.SD() as sd, tempfile.TemporaryDirectory() as ram:
            cpu = zp.machine(sd)
            pi = Pi(cpu, c=True, args=["--turn-frames", "12", "--quiet-frames", "8"])
            cpu.uart = tg.Shell(cpu, 576000, ram)

            def save(again=False):
                """9, D, 9: the file"""
                with open(os.path.join(ram, "piaccel.log"), "w", newline="\n") as f:
                    f.write("".join(x + "\n" for x in pi.log))
                cpu.keys = {"9"}
                zp.run_until(cpu, lambda: dk.in_select(cpu), "the menu")
                dk.scans(cpu, "", 1)
                cpu.keys = {"D"}
                zp.run_until(cpu, lambda: cpu.pc == sym["pi_log_key"], "D")
                cpu.keys = set()
                zp.run_until(cpu, lambda: cpu.pc == sym["kbd_scan"], "the menu again", limit=3_000_000_000)
                dk.scans(cpu, "", 1)
                if again:                       # D again, the menu still open: nothing asked of the Pi
                    asks = cpu.uart.answers
                    dk.tap(cpu, "D")
                    zp.check(cpu.uart.answers == asks, "D again without playing fetched the log again")
                cpu.keys = {"9"}
                zp.run_until(cpu, lambda: cpu.pc == sym["clock_reset"], "9: back to the game")
                cpu.keys = set()
                flips(cpu, 2)
                with open(os.path.join(cpu.esx_root, "PIACCEL.LOG"), "rb") as f:
                    return f.read().decode()
            try:
                zp.start_game(cpu)
                flips(cpu, 24)
                first = save(True)
                game = [x for x in first.splitlines() if x.startswith("GAME: MARK F;")]
                zp.check(game and "NO COMPARISON" in first and "Pi draws: 8 frames" in first, f"the first file: {first}")
                nums = [int(x) for x in game[0].split("RETRIES: ")[1].split("BUILT")[0].split()]
                zp.check(nums[:4] == [1, 1, 1, 1] and nums[4] >= 5 and nums[5] == 0 and nums[7] >= 5 and nums[8] == 0,
                         f"the game's counts: {game[0]}")
                zp.check(nums[9:] == [7, 1, 0, 0, 2056, 2056, 0, 0] and " BUILT 20" in game[0],
                         f"the vision modes (owned, palettes, mode, why not, code, file size, stalled at, retries; a "
                         f"debug build: all): "
                         f"{game[0]}")
                zp.check(cpu.page(mb.MAILBOX_PAGE)[mb.CFG_FILL] == 2, "A/B not sent")
                flips(cpu, 36)
                second = save()
                zp.check("Pi draws: " in second and "Pi's maths: " in second and "NO COMPARISON" not in second,
                         f"the second file: {second}")
                zp.note(game[0])
            finally:
                pi.accel.close()
    with_build(NEX, SYM, go)


def test_space_with_a_pi():
    """SPACE in key 9's menu, the Pi half way through a frame: the level starts, the Pi takes the settings and goes
    on drawing (2026-12: left waiting for that frame's figures, it never drew again)"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return

    def go():
        import test_debug_keys as dk
        sym = zp.sym
        with zp.SD() as sd:
            cpu = zp.machine(sd)
            pi = Pi(cpu, c=True, args=["--turn-frames", "12"])
            try:
                zp.start_game(cpu)
                flips(cpu, 6)
                cpu.keys = {"9"}
                zp.run_until(cpu, lambda: dk.in_select(cpu), "the menu")
                dk.scans(cpu, "", 1)
                dk.tap(cpu, "DOWN")
                dk.tap(cpu, "RIGHT")
                dk.start_level(cpu)
                before = cpu.rd(sym["pi_frames"])
                flips(cpu, 36)
                done = cpu.rd(sym["pi_frames"]) - before
                zp.check(done >= 34, f"the Pi did {done} of 36 frames after SPACE")
                turns = [x.split(":")[0] for x in pi.log if "fps)" in x]
                zp.check(turns[:2] == ["Pi draws", "Pi's maths"], f"the log: {pi.log}")
            finally:
                pi.accel.close()
    with_build(NEX, SYM, go)


def test_settings_mid_level():
    """Settings changed in key 9's menu go to the Pi when 9 closes it, the level carrying on: PI FILL A/B from the
    default starts the log's turns; closed with nothing changed, nothing's sent"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return

    def go():
        import test_debug_keys as dk
        sym = zp.sym
        with zp.SD() as sd:
            cpu = zp.machine(sd)
            pi = Pi(cpu, c=True, args=["--turn-frames", "12"])
            try:
                zp.start_game(cpu)
                flips(cpu, 4)
                page = cpu.page(mb.MAILBOX_PAGE)

                def menu(*keys):
                    cpu.keys = {"9"}
                    zp.run_until(cpu, lambda: dk.in_select(cpu), "the menu")
                    dk.scans(cpu, "", 1)
                    for k in keys:
                        dk.tap(cpu, k)
                    cpu.keys = {"9"}
                    zp.run_until(cpu, lambda: cpu.pc == sym["clock_reset"], "9: back to the game")
                    cpu.keys = set()
                    flips(cpu, 2)       # (9 let go)
                zp.check(pi.log and all(x.startswith("settings") and "quiet" in x for x in pi.log),
                         f"the default log: {pi.log}")
                seq = page[mb.CFG_SEQ]
                menu()
                zp.check(page[mb.CFG_SEQ] == seq, "nothing changed, but sent")
                menu("DOWN", "RIGHT")
                zp.check(page[mb.CFG_SEQ] == (seq + 1) & 255 and page[mb.CFG_FILL] == 2, "A/B not sent")
                flips(cpu, 34)
                turns = [x.split(":")[0] for x in pi.log if "fps)" in x]
                zp.check(turns[:2] == ["Pi draws", "Pi's maths"], f"the log: {pi.log}")
                zp.check(page[mb.CFG_WIN] == 3, f"PI WINDOWS sent: {page[mb.CFG_WIN]}, not 3")
                seq = page[mb.CFG_SEQ]
                menu("DOWN", "DOWN", "DOWN", "DOWN", "DOWN", "LEFT")
                zp.check(page[mb.CFG_SEQ] == (seq + 1) & 255 and page[mb.CFG_WIN] == 2,
                         f"PI WINDOWS 2 not sent: {page[mb.CFG_WIN]}")
                zp.check(pi.accel.errors == 0, f"errors: {pi.log}")
            finally:
                pi.accel.close()
    with_build(NEX, SYM, go)


def delta_run(args, vision=0):
    """pi/c drawing the view (fill) with args: the game started, hovering with fire held for 8 frames (rounds over
    the view), then turning and moving for 8: each frame's picture and the view bytes the Pi sent (pi.runs: the
    rows sent as LIST_RUNS, all frames)"""
    sym = zp.sym
    with zp.SD() as sd:
        cpu = zp.machine(sd)
        set_cfg(cpu, fill=1)
        pi = Pi(cpu, c=True, args=args)
        sent = []
        step = cpu.stepi

        def note():
            step()
        try:
            zp.start_game(cpu)
            cpu.wr(sym["vision_mode"], vision)
            flips(cpu, 2)
            pics = []
            pi.runs = 0
            box = cpu.page(mb.MAILBOX_PAGE)
            for k in range(16):
                if k < 8:
                    cpu.keys = {" "}                    # fire: rounds drawn over the Pi's view
                else:
                    cpu.keys = {"o"}                    # (turning)
                    x = cpu.rd(sym["cam_x"] + 1) | cpu.rd(sym["cam_x"] + 2) << 8
                    x += 40
                    cpu.wr(sym["cam_x"] + 1, x & 255)
                    cpu.wr(sym["cam_x"] + 2, x >> 8)
                flips(cpu, 1)
                shown = cpu.nextreg.get(0x12, 0) * 2
                pics.append(b"".join(bytes(cpu.page(shown + i)) for i in range(4)))
                sent.append(pi.accel.last_sent)
                pi.runs += list_tags(box, mb.LIST).get(mb.LIST_RUNS, 0)
            cpu.keys = set()
            return pics, sent, pi
        finally:
            pi.accel.close()


def test_c_delta():
    """pi/c drawing the view sends only what changed (its copy of each buffer; the Next's DMA clearing a buffer it
    doesn't know; the rows the Next drew on after it resent): every frame's picture exactly as with the whole view
    sent each time (--no-delta), hovering with rounds flying and then turning and moving; and much less sent while
    hovering"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    full, fsent, _ = with_build(NEX, SYM, lambda: delta_run(["--z80-trig", "--no-delta"]))
    pics, sent, pi = with_build(NEX, SYM, lambda: delta_run(["--z80-trig"]))
    zp.check(not pi.trouble() and pi.accel.errors == 0, f"errors: {pi.log}")
    bad = [k for k, (p, q) in enumerate(zip(pics, full)) if p != q]
    zp.check(not bad, f"frames {bad} differ from sending the whole view")
    zp.note(f"view bytes sent a frame: whole {fsent}; delta {sent}")
    hover = sent[2:8]
    zp.check(max(hover) < 32768 // 3, f"hovering, still {max(hover)} bytes a frame")


def test_c_runs():
    """Rows too broken up for rectangles and spans go as LIST_RUNS (pl_runs plots them), not as pixels: night vision
    green with windows, hovering and firing then turning: every frame's picture exactly as with the whole view sent,
    with DMA+ and without, and as with the rows as pixels (--no-runs); runs were sent, and fewer bytes than as
    pixels.  The roads black in night vision, no street dots"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    build_hw()
    base = ["--z80-trig", "--windows"]
    full, fsent, _ = with_build(NEX, SYM, lambda: delta_run(base + ["--no-delta"], vision=1))
    for build in ((NEX, SYM), (NEX_HW, SYM_HW)):
        pics, sent, pi = with_build(*build, lambda: delta_run(base, vision=1))
        zp.check(not pi.trouble() and pi.accel.errors == 0, f"errors: {pi.log}")
        bad = [k for k, (p, q) in enumerate(zip(pics, full)) if p != q]
        zp.check(not bad, f"{os.path.basename(build[0])}: frames {bad} differ from sending the whole view")
        zp.check(pi.runs > 0, f"{os.path.basename(build[0])}: no rows sent as runs")
    raw_pics, raw_sent, raw_pi = with_build(NEX, SYM, lambda: delta_run(base + ["--no-runs"], vision=1))
    zp.check(raw_pics == pics, "the pictures differ with the rows as pixels")
    zp.check(raw_pi.runs == 0, "--no-runs: runs sent")
    zp.check(sum(sent) < sum(raw_sent), f"runs {sum(sent)} bytes, not fewer than as pixels, {sum(raw_sent)}")
    zp.note(f"view bytes a frame, night vision with windows: as runs {sent}; as pixels {raw_sent}; {pi.runs} rows "
            "as runs in all")
    ground = full[-1][100 * 256:128 * 256]       # (the ground near the craft: black, no street dots)
    zp.check(ground.count(39) > 0.8 * len(ground) and zp.sym["DOT_COL"] not in ground,
             f"the ground isn't black: {sorted(set(ground))}")


NEX_HW, SYM_HW = (os.path.join(zp.ROOT, "tests", "pihw" + e) for e in (".nex", ".sym"))
_built_hw = []


def build_hw():
    """tests/pihw.nex: PI_ACCEL and REAL_HARDWARE (DMA+), what runs on the Next"""
    if not _built_hw:
        r = subprocess.run([SJASM, "--zxnext", "--nologo", "-DPI_ACCEL", "-DREAL_HARDWARE", "-DTEST_PI",
                            f"--sym={SYM_HW}", "zpolice.asm"], cwd=zp.ROOT, capture_output=True, text=True)
        zp.check(r.returncode == 0, "the hardware build failed:\n" + r.stdout[-2000:] + r.stderr[-2000:])
        _built_hw.append(1)


def list_tags(page, at):
    """what a list in the mailbox has (pi_draw.asm): {tag: how many}, polygons 0"""
    n = {}
    while page[at]:
        t = page[at]
        n[t if t >= 0x80 else 0] = n.get(t if t >= 0x80 else 0, 0) + 1
        at += (2 + 2 * t if t < 0x80 else {0x80: 3, 0x81: 6, 0x84: 8, 0x85: 2, 0x87: 6}.get(t) or
               (2 + 2 * page[at + 1] if t == 0x83 else 3 + 3 * page[at + 2] if t == 0x86 else
                7 + 2 * page[at + 2] if t == 0x89 else 4 + 2 * page[at + 3]))
    return n


def records(cpu):
    sym = zp.sym
    page, at, size = cpu.page(sym["PAGE_ZOMBIE"]), sym["zombies"] - sym["ZOMBIE_ADDR"], sym["ZREC"]
    return page, [at + k * size for k in range(sym["NMON"])]


YAWS = [(0, 0), (3, 0), (6, 0), (9, 0), (9, 0), (9, 0), (9, -8), (12, -8), (250, 6), (244, 0), (238, 0), (232, 0)]


def thick_of_it(cpu, k):
    """the craft 3 cells south of where the monsters were thickest, turning and pitching"""
    if k == 0:
        page, recs = records(cpu)
        cells = [(page[r + 1], page[r + 3]) for r in recs if page[r + 10] & 1]
        cpu.at = max(cells, key=lambda c: sum(abs(c[0] - d[0]) <= 3 and abs(c[1] - d[1]) <= 3 for d in cells))
    yaw, pitch = YAWS[k % 12]
    zp.set_camera(cpu, (cpu.at[0] << 8 | 0x80) << 8, (max(1, cpu.at[1] - 3) << 8 | 0x80 + 20 * k) << 8, 40 + 6 * k, yaw,
                  pitch)


def the_big_one(kind, dists):
    """the craft south of the level's monster of that type, dists[k] from it"""
    def go(cpu, k):
        sym = zp.sym
        page, recs = records(cpu)
        if k == 0 and kind == "ZT_DEVIL":       # its wave: the last
            cpu.wr(sym["wave_number"], cpu.rd(sym["level_cur"] + sym["LV_WAVES"]) - 1)
            for r in recs:
                page[r + 10] = 0
            zp.set_camera(cpu, 0x208000, 0x088000, 100)
            flips(cpu, 2)
        r = next(r for r in recs if page[r + 10] & 1 and page[r + 15] == sym[kind])
        x, z = page[r] | page[r + 1] << 8, page[r + 2] | page[r + 3] << 8
        zp.set_camera(cpu, x << 8, (z - dists[k % len(dists)]) << 8, 60, YAWS[k % 12][0] // 2 if k < 8 else 250, 0)
    return go


# (name, level, the weapon in the chosen slot, the camera, frames)
SCENES = [("level 10", 10, "WPN_GUN", thick_of_it, 12), ("level 40", 40, "WPN_ROCKETS", thick_of_it, 12),
          ("level 25", 25, "WPN_BOMB", thick_of_it, 12),
          ("the lich", 36, "WPN_LASER", the_big_one("ZT_LICH", (300, 420, 420, 600, 900, 160)), 10),
          ("the devil", 50, "WPN_MISSILE", the_big_one("ZT_DEVIL", (1000, 1000, 700, 700, 420, 1500)), 10)]


def played_run(scene, args, fill=None, vision=0):
    """a scene played with fire held: each frame's view, the monsters' drawn marks (fig_seen: +31..33), what was in
    the lists, the frames' T-states, and the Pi. Every frame starts from the same place whatever the Pi does: no
    clock (zptest's clk_test), the camera set each frame"""
    sym = zp.sym
    name, level, weapon, camera, frames = scene
    with zp.SD() as sd:
        cpu = zp.machine(sd)
        set_cfg(cpu, fill=("--fill" in args) if fill is None else fill, quiet=1 if fill is None else 0)
        pi = Pi(cpu, c=True, args=args)
        try:
            zp.start_game(cpu, level)
            cpu.wr(sym["vision_mode"], vision)       # (the picture's indices: the palette doesn't matter)
            slot = cpu.rd(sym["wpn_sel"])
            cpu.wr(sym["wpn_slots"] + 2 * slot, sym[weapon])
            cpu.wr(sym["wpn_slots"] + 2 * slot + 1, 200)
            cpu.keys = {" "}
            pics, seen, tags, times = [], [], {}, []
            box = cpu.page(mb.MAILBOX_PAGE)
            for k in range(frames):
                camera(cpu, k)
                t = cpu.t
                flips(cpu, 1)
                times.append(cpu.t - t)
                shown = cpu.nextreg.get(0x12, 0) * 2
                pics.append(b"".join(bytes(cpu.page(shown + i)) for i in range(4))[:256 * 128])
                page, recs = records(cpu)
                seen.append([bytes(page[r + 31:r + 34]) for r in recs])
                at = box[mb.LIST2] | box[mb.LIST2 + 1] << 8 if box[mb.PRESENT] == mb.FILL_MARK else mb.LIST
                for t, n in list_tags(box, at).items():
                    tags[t] = tags.get(t, 0) + n
            done = cpu.rd(sym["pi_frames"]) | cpu.rd(sym["pi_frames"] + 1) << 8
            zp.check(pi.accel.errors == 0 and (fill is not None or not pi.trouble()),
                     f"{name}: errors: {pi.log}")
            zp.check(done >= frames, f"{name}: the Pi's frames {done} of {frames}")
            return pics, seen, tags, times, pi
        finally:
            pi.accel.close()


def test_c_played():
    """Played scenes (monsters round the craft, the lich, the devil; each weapon; turning, pitching): the Pi's maths,
    the figures, rounds and particles placed by the Pi, against the whole list, whose figures, rounds and particles
    the Z80 places itself: nearly the same pictures (a pixel's rounding). And the Pi drawing the view, sending
    only what changed, then what covers each figure: exactly the maths' pictures, every frame; on the hardware
    build too (DMA+: the rectangles by dd_rect)"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    build_hw()
    had = {}
    for scene in SCENES:
        name = scene[0]

        def run(*args, build=(NEX, SYM)):
            return with_build(*build, lambda: played_run(scene, ["--z80-trig", *args]))  # noqa: B023
        z80 = run("--no-cull")
        maths = run()
        drawn = run("--fill", "--true-roofs")
        hw = run("--fill", "--true-roofs", build=(NEX_HW, SYM_HW))
        dot = zp.sym["DOT_COL"]
        diff = [sum(a != b and a != dot and b != dot for a, b in zip(p, q)) for p, q in zip(maths[0], z80[0])]
        what = {n: drawn[2].get(t, 0) for n, t in (("figures", 0x84), ("devil", 0x85), ("particles", 0x86),
                                                   ("lines", 0x87), ("rects", 0x81), ("spans", 0x88))}
        for n, v in what.items():
            had[n] = had.get(n, 0) + v
        zp.note(f"{name}: {what}; placed by the Pi, not the Z80: pixels differing a frame {diff}")
        zp.note(f"{name}: mean frame, T: whole list {sum(z80[3]) // len(diff):,}, maths {sum(maths[3]) // len(diff):,}, "
                f"drawn {sum(drawn[3]) // len(diff):,}, drawn (DMA+) {sum(hw[3]) // len(diff):,}")
        zp.check(max(diff) < 600, f"{name}: up to {max(diff)} pixels differ from the Z80's")
        for build, got in (("", drawn), (" on the hardware build", hw)):
            bad = [(k, sum(a != b for a, b in zip(p, q))) for k, (p, q) in enumerate(zip(got[0], maths[0])) if p != q]
            zp.check(not bad, f"{name}{build}: (frame, pixels) {bad} differ, drawn by the Pi, from its maths")
            zp.check(got[1] == maths[1], f"{name}{build}: the monsters marked seen differ")
    zp.check(all(had.values()), f"not every kind drawn: {had}")


def test_c_windows():
    """The Pi drawing the view with windows on the walls of the buildings the map gives them (F25, city_map bit 5;
    --windows with --true-roofs: the roofs as the Z80's):
    against the same frames flat, every pixel that differs a wall's turned to its family's other shade (its panes),
    there are panes, and the same monsters drawn; the hardware build (DMA+) the same pictures.  So what the Pi sends
    (the view's changes, what covers the figures) carries the panes, and its copy of each buffer stays true"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    build_hw()
    for scene in SCENES[:3]:
        name = scene[0]

        def run(*args, build=(NEX, SYM)):
            return with_build(*build, lambda: played_run(scene, ["--z80-trig", "--fill", "--true-roofs", *args]))  # noqa: B023
        flat, win = run(), run("--windows")
        panes, bad = [], []
        for k, (p, q) in enumerate(zip(flat[0], win[0])):
            n = 0
            for a, b in zip(p, q):
                if a != b:
                    if (a & 0xFC) != (b & 0xFC) or (a & 3, b & 3) not in ((1, 0), (0, 2)):
                        bad.append((k, a, b))
                    n += 1
            panes.append(n)
        zp.check(not bad, f"{name}: {len(bad)} pixels differ other than as panes, e.g. (frame, flat, windows) {bad[:5]}")
        zp.check(sum(panes) > 100 and max(panes) > 20, f"{name}: pane pixels a frame {panes}")   # (on the
        # buildings the map gives windows: about a quarter of them)
        zp.check(win[1] == flat[1], f"{name}: the monsters marked seen differ")
        if scene is SCENES[0]:
            hw = run("--windows", build=(NEX_HW, SYM_HW))
            zp.check(hw[0] == win[0], f"{name}: the hardware build's pictures differ")
            near = run("--windows", "--win-far", "300")   # (nearer than PI WINDOWS' 3 cells: fewer walls)
            extra, fewer = 0, 0
            for p, q, r in zip(flat[0], win[0], near[0]):
                extra += sum(1 for a, b, c in zip(p, q, r) if c != a and c != b)
                fewer += sum(1 for a, b, c in zip(p, q, r) if a != b and c == a)
            zp.check(extra == 0 and fewer > 0, f"{name}: --win-far 300: {extra} pixels neither flat nor as 3 cells', "
                     f"{fewer} panes left out")
            zp.note(f"{name}: --win-far 300 leaves out {fewer // len(panes)} pane pixels a frame")
        zp.note(f"{name}: pane pixels a frame {min(panes)}-{max(panes)}; mean frame, T: flat {sum(flat[3]) // len(panes):,}, "
                f"windows {sum(win[3]) // len(panes):,}")


def test_c_night_vision():
    """Night vision, green (vision_mode 1), the Pi drawing the view: the buildings black (NV_FACE), their edges
    bright green (NV_EDGE), the panes of those with windows outlined mid green (NV_WIN); no building colours left;
    the ground black too (no street dots); the sky and figures as in normal vision; the same monsters drawn.  The three entries are ones every
    vision palette keeps (visionpal.KEEP), black and greens"""
    import visionpal as vp  # noqa: E402
    FACE, EDGE, WIN = 39, 15, 51
    zp.check({FACE, EDGE, WIN} <= vp.KEEP, "NV_FACE, NV_EDGE, NV_WIN aren't all kept by every vision palette")
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    for scene in SCENES[:2]:
        name = scene[0]

        def run(vision):
            return with_build(NEX, SYM, lambda: played_run(scene, ["--z80-trig", "--fill", "--true-roofs", "--windows"],
                                                           vision=vision))  # noqa: B023
        norm, nv = run(0), run(1)
        counts = {FACE: 0, EDGE: 0, WIN: 0}
        bld, same = [], 0
        for p, q in zip(norm[0], nv[0]):
            for a, b in zip(p, q):
                if b in counts:
                    counts[b] += 1
                if b < 64 and b % 4 != 3:
                    bld.append(b)        # (a building's shade: none should be left)
                same += a == b
        zp.check(not bld, f"{name}: {len(bld)} pixels in a building colour in night vision, e.g. {bld[:5]}")
        n = len(norm[0])
        zp.check(counts[FACE] > 1000 * n and counts[EDGE] > 50 * n and counts[WIN] > 0,
                 f"{name}: black {counts[FACE] // n}, edges {counts[EDGE] // n}, window outlines {counts[WIN] // n} "
                 "pixels a frame")
        zp.check(nv[1] == norm[1], f"{name}: the monsters marked seen differ")
        zp.check("vision: night vision green (the Pi drawing: outlines)" in nv[4].log and
                 not any(x.startswith("vision: ") for x in norm[4].log), f"{name}: the log's vision lines")
        zp.note(f"{name}: a frame: black {counts[FACE] // n}, edges {counts[EDGE] // n}, window outlines "
                f"{counts[WIN] // n}; {same // n} pixels as in normal vision (the sky, figures)")


def test_c_mono():
    """Night vision monochrome (vision_mode 2) and thermal (3, in blues), the Pi drawing the view: each building in greys by its distance in
    cells (walls 6, 5, 4 ... from a cell away, the roofs a step lighter: the shade of the walls a cell nearer), from
    the ramp only the monochrome palette has (visionpal.MONO_RAMP, the C's the same); no building colours left; the
    same monsters drawn; and every level's monochrome palette has the ramp as greys"""
    import visionpal as vp  # noqa: E402
    ramp = [64 + v // 3 * 4 + v % 3 for v in range(8)]
    zp.check(vp.MONO_RAMP == ramp, f"visionpal.MONO_RAMP {vp.MONO_RAMP}, not the C's {ramp}")
    for lv in (1, 25, 50):
        with open(os.path.join(zp.ROOT, "ZPDATA", f"LEVEL{lv:02d}.ZPV"), "rb") as f:
            data = f.read()
        for m, mode in ((2, "NVM"), (3, "THM")):
            pal = data[8 + m * 512:8 + (m + 1) * 512]
            want = [vp.pal_pair(c) for c in vp.RAMP[mode]]
            zp.check(all(pal[2 * i:2 * i + 2] == want[v] for v, i in enumerate(ramp)), f"level {lv}: no {mode} ramp")
        zp.check(vp.RAMP["NVM"] == [(v, v, v) for v in range(8)], "monochrome's ramp isn't greys")
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    for scene in SCENES[:2]:
        name = scene[0]

        def run(vision):
            return with_build(NEX, SYM, lambda: played_run(scene, ["--z80-trig", "--fill", "--true-roofs", "--windows"],
                                                           vision=vision))  # noqa: B023
        norm = run(0)
        for vision in (2, 3):
            mono = run(vision)
            check_ramp(name, vision, mono, norm, ramp)


def check_ramp(name, vision, mono, norm, ramp):
    """test_c_mono's checks of one run in monochrome or thermal"""
    bld, used = 0, {}
    name = f"{name}, {'monochrome' if vision == 2 else 'thermal'}"
    for q in mono[0]:
        for b in q:
            if b < 64 and b % 4 != 3:
                bld += 1
            if b in ramp:
                used[ramp.index(b)] = used.get(ramp.index(b), 0) + 1
    zp.check(not bld, f"{name}: {bld} pixels in a building colour")
    zp.check(len([v for v in used if v >= 2]) >= 4, f"{name}: shades used {sorted(used)}")
    zp.check(mono[1] == norm[1], f"{name}: the monsters marked seen differ")
    n = len(mono[0])
    zp.note(f"{name}: a frame's pixels by shade: " + ", ".join(f"{v}: {used[v] // n}" for v in sorted(used)))


def test_c_compare():
    """PI FILL at A/B (pi_cfg_fill 2): the Pi drawing the view, then its maths only, by turns (20 frames each here):
    the picture the maths' every frame, over the changes too, and a line in the log for each turn, its way named,
    whatever pi_cfg_quiet"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return
    name, level, weapon, camera, _ = SCENES[1]
    scene = (name, level, weapon, camera, 50)

    def run(args, fill):
        return with_build(NEX, SYM, lambda: played_run(scene, ["--z80-trig", "--true-roofs", *args], fill))
    maths = run([], 0)
    pics, seen, _, _, pi = run(["--turn-frames", "20"], 2)
    bad = [k for k, (p, q) in enumerate(zip(pics, maths[0])) if p != q]
    zp.check(not bad, f"frames {bad} differ, comparing")
    for line in pi.log:
        zp.note(line)
    turns = [x.split(":")[0] for x in pi.log if "fps" in x]
    zp.check(turns == ["Pi draws", "Pi's maths"], f"the log's turns {turns}")
    zp.check(all("95% within" in x and "slowest" in x and "over 20" in x for x in pi.log if "fps)" in x),
             "no spread of the frame times")


def test_c_no_room():
    """What doesn't fit: the view's list too short for its changes (--list-room: they go as pixels), and more lines
    drawn over the view than the mailbox has boxes for (the whole view drawn again): the same pictures.  (A line is
    drawn over each view, at pi_end, as the gunsight was before it became a sprite.)"""
    if not have_sjasm():
        return
    if not build_c():
        zp.note("no gcc: skipped")
        return

    def run(scene, *args):
        return with_build(NEX, SYM, lambda: played_run(scene, ["--z80-trig", "--true-roofs", *args]))

    def lined(camera):
        def cam(cpu, k):
            camera(cpu, k)
            if k == 0:
                step, inside = cpu.stepi, [False]

                def stepi():
                    if cpu.pc == zp.sym["pi_end"]:
                        inside[0] = not inside[0]
                        if inside[0]:           # draw_line (L, H to E, D), back here after
                            cpu.wr(zp.sym["line_col"], zp.sym["HUD_COL"])
                            cpu.r[5], cpu.r[4], cpu.r[3], cpu.r[2] = 122, 65, 125, 65
                            cpu.push(cpu.pc)
                            cpu.pc = zp.sym["draw_line"]
                    step()
                cpu.stepi = stepi
        return cam
    scene = SCENES[0]
    scene = (*scene[:3], lined(scene[3]), scene[4])
    maths, short = run(scene), run(scene, "--fill", "--list-room", "100")
    zp.check(short[0] == maths[0], "with no room in the list the pictures differ")
    wide = run(scene, "--fill", "--list-room", "100", "--gap", "400")       # (gaps' pixels sent: the buffer's own)
    zp.check(wide[0] == maths[0], "with --gap 400 the pictures differ")

    def last_box(cpu, k):                       # the next line's box in the last place but one
        camera(cpu, k)
        if k == 0:
            step = cpu.stepi

            def stepi():
                if cpu.pc == zp.sym["pi_box"] and cpu.rd(zp.sym["pi_mark"]):
                    at = cpu.rd16(zp.sym["pi_boxp"])
                    if at < 0x5FF8:
                        cpu.wr16(zp.sym["pi_boxp"], 0x5FF8)
                        counts.append(1)
                step()
            cpu.stepi = stepi
    counts = []
    camera = scene[3]
    full = run((*scene[:3], last_box, scene[4]), "--fill")
    zp.check(full[0] == maths[0], "with no more room for boxes the pictures differ")
    zp.check(counts, "no line was boxed")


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
        texts = [t for t, _ in shell.screen]
        parts = sum(1 for t in shell.lines if t == "echo ZP$((4+1))A")
        want = ["Z-POLICE: STARTING THE PI", "PI INTERFACE ON", "PI ANSWERED AT  576000 BAUD", "PI READY",
                "CHECKING THE PI PROGRAM", f"SENDING: PART {parts:05d}", "PI PROGRAM SENT AND CHECKED",
                "LAUNCHING PIACCEL", "PI ACCELERATOR RUNNING", "STARTING THE GAME"]
        zp.check(texts == want, f"the start-up screen: {texts}")
        zp.check(dict(shell.screen)["PI ACCELERATOR RUNNING"] == sym["PD_GREEN"], "the result not green")
        ready = [k for k, t in enumerate(shell.lines) if t.startswith("[ -d /ram ]")]
        ver = [k for k, t in enumerate(shell.lines) if t.startswith('[ "$(cat /ram/zpv')]
        zp.check(len(ready) == 1 and ver and ready[0] < ver[0], "the ready check not once, before the version's")
        files = dict(shell.files)
        shell2, state2, _, _ = deploy_boot(576000, files)
        zp.check(shell2.uploads == 0, "the program sent again though it was there")
        zp.check(state2 == sym["PD_RUNNING"], f"booted again: pd_state {state2}")
        texts = [t for t, _ in shell2.screen]
        zp.check("PI PROGRAM UP TO DATE" in texts and not any(t.startswith("SENDING") for t in texts),
                 f"booted again, the screen: {texts}")
    with_build(NEX, SYM, go)


def test_deploy_not_ready():
    """The shell answers but isn't ready (no /ram, or a tool missing: its ready check says ZP6F): nothing sent
    or started, pd_state PD_FAILED, and the start-up screen says why, in red"""
    if not have_sjasm():
        return

    def go():
        sym = zp.sym
        shell, state, _, _ = deploy_boot(115200, ready=False)
        zp.check(state == sym["PD_FAILED"], f"pd_state {state}, not PD_FAILED")
        zp.check(shell.uploads == 0 and not shell.started, "sent or started anyway")
        zp.check(not any(t.startswith('[ "$(cat /ram/zpv') for t in shell.lines), "the version checked anyway")
        rows = dict(shell.screen)
        zp.check(rows.get("PI NOT READY: /RAM OR TOOLS") == sym["PD_RED"], f"the screen: {shell.screen}")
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
            texts = [t for t, _ in boot_screen(cpu)]
            zp.check("NO PI ANSWERED: Z80 DRAWS" in texts, f"the start-up screen: {texts}")
            zp.note(f"start-up with the probes: {(cpu.t - t0) / 28e6:.2f} s at 28 MHz")
    with_build(NEX, SYM, go)


def test_late_pi():
    """The Pi still booting when the game starts: D in key 9's menu then finds it, sends its program and starts
    it, and it draws from the next frame; or the next level's start does"""
    if not have_sjasm():
        return
    if not os.path.exists(os.path.join(zp.ROOT, "pi", "bin", "piaccel")) or not build_c():
        zp.note("no cross-compiled pi/bin/piaccel (Zig) or no gcc: skipped")
        return

    def late(by_key):
        import test_debug_keys as dk
        sym = zp.sym
        with zp.SD() as sd:
            cpu = zp.machine(sd)
            box = cpu.page(sym["PAGE_PIDEPLOY"])
            box[sym["pd_enable"] - sym["LOGIC_ADDR"]] = 1

            def state():
                return box[sym["pd_state"] - sym["LOGIC_ADDR"]]
            pis = []
            zp.run_until(cpu, lambda: zp.at_scan(cpu, sym["PAGE_MAINMENU"]), "the main menu", limit=3_000_000_000)
            zp.check(state() == sym["PD_NO_PI"], f"no Pi yet, but pd_state {state()}")
            if by_key:
                zp.start_game(cpu)
                zp.frames(cpu, 2)
            cpu.uart = FakeAlpine(cpu, 576000, None, on_start=lambda: pis.append(Pi(cpu, c=True)))
            try:
                if by_key:
                    cpu.keys = {"9"}
                    zp.run_until(cpu, lambda: dk.in_select(cpu), "the menu")
                    dk.scans(cpu, "", 1)
                    cpu.keys = {"D"}
                    zp.run_until(cpu, lambda: cpu.pc == sym["pi_log_key"], "D")
                    cpu.keys = set()
                    zp.run_until(cpu, lambda: cpu.pc == sym["kbd_scan"], "the menu again", limit=3_000_000_000)
                    cpu.keys = {"9"}
                    zp.run_until(cpu, lambda: cpu.pc == sym["clock_reset"], "9: back to the game")
                    cpu.keys = set()
                else:
                    zp.start_game(cpu)
                zp.check(state() == sym["PD_RUNNING"], f"pd_state {state()}, not running")
                flips(cpu, 4)
                done = cpu.rd(sym["pi_frames"])
                zp.check(done >= 2 and not pis[0].trouble(), f"the Pi's frames: {done}; {pis[0].log}")
            finally:
                for pi in pis:
                    pi.accel.close()

    def go():
        late(True)
        late(False)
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
