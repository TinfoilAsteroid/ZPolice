"""getlog.nex (getlog.asm): the program that fetches the Pi accelerator's log to the SD card, on a fake AlpineNext
(test_piaccel.py's) that runs the shell commands it sends in a real shell (Git's bash), the UART's buffer 512 bytes
as the Next's is."""
import os
import shutil
import subprocess
import tempfile

import zptest as zp
import nexsim
from test_hardware import SJASM
from test_piaccel import FakeAlpine

NEX = os.path.join(zp.ROOT, "getlog.nex")
SYM = os.path.join(zp.ROOT, "getlog.sym")
LOG = "".join(f"Pi draws: {k} frames, 14.1 ms each (70.9 fps); 100% \\n 'quoted' $x\n" for k in range(60)) + "Pi's maths: 100 frames\n"


def bash():
    git = shutil.which("git")           # (Windows' own bash.exe is WSL's)
    for up in ("..", "../..", "../../.."):
        p = os.path.normpath(os.path.join(os.path.dirname(git or ""), up, "usr", "bin", "bash.exe"))
        if git and os.path.exists(p):
            return p
    return shutil.which("bash") if os.name != "nt" else None


class Shell(FakeAlpine):
    """spoil: the numbers of the parts' answers to spoil a byte of; dead: answers no part after so many"""

    def __init__(self, cpu, baud, ram, spoil=(), dead=None):
        super().__init__(cpu, baud)
        self.ram, self.spoil, self.dead, self.answers, self.defs, self.most = ram, spoil, dead, 0, "", 0

    def run(self, line):
        if line == "echo ZP$((1+1))K" or line == "":
            return super().run(line)
        if line.startswith("g() {"):
            self.defs = line
        part = line.startswith("g ")
        if part:
            self.answers += 1
        if part and self.dead is not None and self.answers > self.dead:
            return
        env = dict(os.environ, PATH=os.path.dirname(bash()) + os.pathsep + os.environ["PATH"])
        script = "stty() { :; }\npgrep() { echo 123 piaccel; }\n" + self.defs + "\n" + line
        out = subprocess.run([bash(), "-c", script.replace("/ram", self.ram.replace("\\", "/"))], env=env,
                             capture_output=True).stdout.replace(b"\n", b"\r\n")     # (as the terminal does)
        if line == "stty -echo":
            self.echo = False
        if part and self.answers in self.spoil:
            out = out[:-9] + bytes([out[-9] ^ 1]) + out[-8:]
        self.rx += out + b"alpinenext:/ram# "
        self.most = max(self.most, len(self.rx))
        del self.rx[512:]


def build():
    """getlog.nex, unless it's newer than its source (so that the tests can run side by side)"""
    src = [os.path.join(zp.ROOT, f) for f in ("getlog.asm", "pi_getlog.asm", "pi_uart.asm", "file_handler.asm", "tables_font.inc",
                                              "memory_bank_defs.asm")]
    if all(os.path.exists(f) and os.path.getmtime(f) > max(map(os.path.getmtime, src)) for f in (NEX, SYM)):
        return
    r = subprocess.run([SJASM, "--zxnext", "--nologo", f"--sym={SYM}", "getlog.asm"], cwd=zp.ROOT, capture_output=True,
                       text=True)
    zp.check(r.returncode == 0, "getlog.asm doesn't assemble:\n" + r.stdout + r.stderr)


def fetch(baud=115200, log=LOG, drive_d=False, pi=True, **how):
    """getlog.nex run until it waits for a key: (the file or None, the Pi's shell, its machine's saved_as)"""
    build()
    sym = zp.load_sym(SYM)
    with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as ram:
        if drive_d:
            os.mkdir(os.path.join(root, "drive_d"))
        if log is not None:
            with open(os.path.join(ram, "piaccel.log"), "w", newline="\n") as f:
                f.write(log)
        cpu = nexsim.Cpu()
        cpu.esx_root = root
        nexsim.load_nex(cpu, NEX)
        shell = cpu.uart = Shell(cpu, baud, ram, **how) if pi else None
        while cpu.pc != sym["key_up"]:
            cpu.step()
            zp.check(cpu.t < 3_000_000_000, "never finished")
        zp.check(not getattr(cpu, "esx_files", {}), "a file left open")
        path = os.path.join(root, "drive_d" if drive_d else "", "PIACCEL.LOG")
        data = open(path, "rb").read() if os.path.exists(path) else None
        ok = cpu.rd(0x5800 + 32 * 0) == 0x47
        zp.check(ok, "no title")
        return data, shell, any(cpu.rd(0x5800 + k) == 0x42 for k in range(768)), cpu


def ready():
    if os.path.exists(SJASM) and bash():
        return True
    zp.note("no sjasmplus or no shell: skipped")
    return False


def test_fetches():
    """The whole log, its lines ending CR LF, after what's running; two parts spoilt on the way asked for again;
    never more than the UART holds"""
    if not ready():
        return
    data, shell, red, cpu = fetch(spoil=(2, 5))
    zp.check(not red and data is not None, "it failed")
    zp.check(LOG.replace("\n", "\r\n").encode() in data, f"the log isn't what's saved: ...{data[-200:]}")
    zp.check(b"123 piaccel" in data and b"piaccel.log" in data, f"no list of what's running: {data[:300]}")
    zp.check(shell.most <= 512, f"{shell.most} bytes at once: over the UART's 512")
    parts = -(-(len(data) - data.count(b"\r")) // 256)
    zp.check(shell.answers == parts + 1 + 2, f"{shell.answers} asked for, {parts} parts")
    zp.note(f"{len(data)} bytes in {shell.answers} asks, at most {shell.most} in the UART")
    zp.check(b"cat: " not in data, "an error in the log")


def test_drive_d_and_speed():
    """With a drive D: it goes there; at 2M baud"""
    if ready():
        data, _, red, _ = fetch(baud=2000000, drive_d=True)
        zp.check(not red and data and LOG.replace("\n", "\r\n").encode() in data, "not on D:")


def test_no_log():
    """No log on the Pi: the file says so"""
    if ready():
        data, _, red, _ = fetch(log=None)
        zp.check(red and b"No such file" in data, f"saved {data}")


def test_no_times():
    """An empty log (the Pi quiet): saved, and both the screen and the file say there's no comparison"""
    if ready():
        data, _, red, _ = fetch(log="")
        zp.check(red and data.endswith(b"PLAY 30 SECONDS, THEN 9, D\r\n") and b"NO COMPARISON" in data, f"saved {data}")


def test_no_pi():
    """No Pi: said in red, no file"""
    if ready():
        data, _, red, _ = fetch(pi=False)
        zp.check(red and data is None, "no Pi, not said")


def test_pi_lost():
    """A Pi that stops half way: said, what came kept"""
    if not ready():
        return
    data, _, red, _ = fetch(dead=3)
    zp.check(red and data and len(data.replace(b"\r", b"")) == 3 * 256, "a Pi that stopped, not said")


if __name__ == "__main__":
    zp.main(globals())
