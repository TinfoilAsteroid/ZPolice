"""The Pi accelerator's C program (pi/c) cross-compiled here for AlpineNext (32-bit ARM Linux, musl, the Pi
Zero's ARMv6: a static program that runs on any Pi on the Next) with Zig's C compiler, and the files the game
uses to send it to the Pi over the UART at start-up (pi_deploy.asm):

    pi/bin/piaccel        the program (stripped, static)
    ZPDATA/PIVER.ZPD      a shell line: is this version already in /ram?  (prints ZP8H: yes, ZP9N: no)
    ZPDATA/PIUP.ZPD       the shell lines that write the program to /ram/piaccel: base64 in chunks, each
                          followed by an acknowledgement the game waits for (a 0x01 byte, then the 4-character
                          answer it waits for), and the check at the end (its md5: ZP6V)

The answers are printed by echo ZP$((a+b))X, so the shell's echo of the command itself (which has the sum
unworked) is never taken for the answer.

    python tools/pi_build.py      (build.bat runs it; with no Zig it says so and leaves the files as they are)

Zig: C:/zig/zig-windows-x86_64-0.13.0/zig.exe, or the ZIG environment variable, or zig on the PATH.
"""
import base64
import hashlib
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "pi", "c")
SOURCES = ("main.c", "protocol.c", "accel.c", "city.c", "figs.c", "fill.c", "spi.c", "pipe.c")
BIN = os.path.join(ROOT, "pi", "bin", "piaccel")
VER = os.path.join(ROOT, "ZPDATA", "PIVER.ZPD")
UP = os.path.join(ROOT, "ZPDATA", "PIUP.ZPD")
LINE = 76                       # base64 characters a line
CHUNK = 16                      # lines a chunk (about 1.2K), each acknowledged
WAIT = b"\x01"                  # in PIUP.ZPD: wait for the next 4 characters to come back


def zig():
    for z in (os.environ.get("ZIG"), r"C:\zig\zig-windows-x86_64-0.13.0\zig.exe", shutil.which("zig")):
        if z and os.path.exists(z):
            return z
    return None


def compile_pi(z):
    os.makedirs(os.path.dirname(BIN), exist_ok=True)
    cmd = [z, "cc", "-target", "arm-linux-musleabihf", "-mcpu=arm1176jzf_s", "-O2", "-static", "-s",
           "-std=c99", "-D_POSIX_C_SOURCE=200809L", "-ffp-contract=off", "-Wall", "-Wextra",
           "-o", BIN] + list(SOURCES) + ["-lm"]
    r = subprocess.run(cmd, cwd=SRC, capture_output=True, text=True)
    out = "\n".join(line for line in (r.stdout + r.stderr).splitlines()
                    if "musl" not in line and line.strip() and "warning generated" not in line
                    and not line.lstrip().startswith(("|", "^")) and "conflicting prototype" not in line)
    if r.returncode:
        raise SystemExit("pi/c doesn't cross-compile:\n" + out)
    return open(BIN, "rb").read()


def upload_script(data):
    """the shell lines (bytes) that write data to /ram/piaccel, acknowledged chunk by chunk"""
    md5 = hashlib.md5(data).hexdigest()
    b64 = base64.b64encode(data).decode()
    lines = [b64[k:k + LINE] for k in range(0, len(b64), LINE)]
    out = bytearray(b"rm -f /ram/zp.b64\n")
    for k in range(0, len(lines), CHUNK):
        out += b"cat >> /ram/zp.b64 <<'E'\n"
        out += "".join(s + "\n" for s in lines[k:k + CHUNK]).encode()
        out += b"E\necho ZP$((4+1))A\n" + WAIT + b"ZP5A"
    out += (f"base64 -d /ram/zp.b64 > /ram/piaccel.new && chmod +x /ram/piaccel.new && "
            f"[ \"$(md5sum < /ram/piaccel.new | cut -c1-32)\" = {md5} ] && mv /ram/piaccel.new /ram/piaccel && "
            f"echo {md5} > /ram/zpv && rm -f /ram/zp.b64 && echo ZP$((5+1))V\n").encode() + WAIT + b"ZP6V"
    return bytes(out), md5


def version_line(md5):
    return (f"[ \"$(cat /ram/zpv 2>/dev/null)\" = {md5} ] && [ -x /ram/piaccel ] && echo ZP$((7+1))H || "
            f"echo ZP$((8+1))N\n").encode()


def write_if_changed(path, data):
    if not os.path.exists(path) or open(path, "rb").read() != data:
        with open(path, "wb") as f:
            f.write(data)
        print("wrote", os.path.relpath(path, ROOT))


def main():
    z = zig()
    if not z:
        print("pi_build: no Zig (C:\\zig, ZIG or the PATH): the Pi's program not cross-compiled")
        return 0
    data = compile_pi(z)
    up, md5 = upload_script(data)
    write_if_changed(VER, version_line(md5))
    write_if_changed(UP, up)
    return 0


if __name__ == "__main__":
    sys.exit(main())
