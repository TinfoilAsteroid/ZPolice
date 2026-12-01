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

    def __init__(self, slave, log=None):
        self.slave, self.logf = slave, log
        self.proc = subprocess.Popen([build_c(), "--pipe"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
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
                what, frames, errors, ms, polys = line[2:].split("|")
                self.frames, self.errors, self.last_ms, self.last_polys = int(frames), int(errors), float(ms), \
                    int(polys)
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

    def __init__(self, cpu, c=False):
        self.cpu = cpu
        slave = nexsim.PiDebugSlave(cpu)
        self.accel = PiC(slave, log=self.logged) if c else PiAccel(PiDebug(slave), log=self.logged)
        self.py = PiAccel(PiDebug(nexsim.PiDebugSlave(cpu))) if c else None
        self.same = 0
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


def views(attach, after_start=None, c=False):
    """the render test's views on the PI_ACCEL build: (pictures, T-states, the Pi or None, draw_city calls a view,
    the frames the Pi did: pi_frames)"""
    sym = zp.sym
    with zp.SD() as sd:
        cpu = zp.machine(sd)
        pi = Pi(cpu, c) if attach else None
        calls = [0]
        zp.start_game(cpu)
        if after_start:
            after_start(cpu, pi)
        flips = []
        cpu.on_flip = lambda b: flips.append(1)
        dc = sym["draw_city"]
        pics, times, z80 = [], [], []
        for x, z, h, yaw, pitch in tr.VIEWS:
            zp.set_camera(cpu, x << 16 | 0x8000, z << 16 | 0x8000, h, yaw, pitch)
            f0 = len(flips)
            while len(flips) < f0 + 1:
                cpu.stepi()
            t0, calls[0] = cpu.t, 0
            while len(flips) < f0 + 2:
                if cpu.pc == dc:
                    calls[0] += 1
                cpu.stepi()
            times.append(cpu.t - t0)
            z80.append(calls[0])
            shown = cpu.nextreg.get(0x12, 0) * 2
            pics.append(b"".join(bytes(cpu.page(shown + i)) for i in range(4)))
        done = cpu.rd(sym["pi_frames"]) | cpu.rd(sym["pi_frames"] + 1) << 8
        if pi and c:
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
                "command": mb.CMD_WAIT}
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
    pics, times, pi, z80, done = with_build(NEX, SYM, lambda: views(True, c=True))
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
    page[mb.COMMAND], page[mb.STATUS], page[mb.FRAME_SEQ] = mb.CMD_DRAW, mb.ST_READY, 7
    page[mb.GRID], page[mb.VIEW_H], page[mb.NEAR], page[mb.VIEW_R] = 64, 128, 16, 200
    log = []
    a = PiC(nexsim.PiDebugSlave(cpu), log=log.append)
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


def test_bad_mailbox():
    """a draw distance out of range: status error, error code, DoneSeq = FrameSeq"""
    cpu = nexsim.Cpu()
    cpu.set_nextreg(0xA0, 2)
    page = cpu.page(mb.MAILBOX_PAGE)
    page[0:4] = mb.MAGIC
    page[mb.VERSION_AT] = mb.VERSION
    page[mb.PRESENT] = mb.PRESENT_MARK
    page[mb.COMMAND], page[mb.STATUS], page[mb.FRAME_SEQ] = mb.CMD_DRAW, mb.ST_READY, 7
    page[mb.GRID], page[mb.VIEW_H], page[mb.NEAR], page[mb.VIEW_R] = 64, 128, 16, 200
    a = PiAccel(PiDebug(nexsim.PiDebugSlave(cpu)))
    zp.check(a.poll() == "error", "not an error")
    zp.check(page[mb.STATUS] == mb.ST_ERROR and page[mb.ERROR] == mb.ERR_BAD_MAILBOX and page[mb.DONE_SEQ] == 7,
             f"status {page[mb.STATUS]}, error {page[mb.ERROR]}, DoneSeq {page[mb.DONE_SEQ]}")
    zp.check(a.poll() == "idle", "did the same frame twice")


if __name__ == "__main__":
    zp.main(globals())
