"""pi/c's source as one shell script, pi/c/piaccel.sh, for sending to the Pi from the Next (.p3 piaccel.sh;
docs/PI_HOWTO.md).  On the Pi, sh piaccel.sh writes the files into /ram/pic (or the folder given) and builds them.

Why one script: the Next's transfers (.p3, .xsend) can leave padding after the end of a file, which a C compiler
won't take.  The script ends with "exit 0", so the shell never reads anything after it.

    python tools/pi_shar.py          (build.bat runs it; tests/test_piaccel.py checks it's up to date)
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "pi", "c")
OUT = os.path.join(SRC, "piaccel.sh")
FILES = ("Makefile", "piaccel.h", "main.c", "protocol.c", "accel.c", "city.c", "figs.c", "fill.c", "spi.c", "pipe.c")
MARK = "ZP_END_OF_FILE"


def script():
    out = ["#!/bin/sh",
           "# Z-Police's Pi accelerator in C (pi/c), as one script (tools/pi_shar.py: don't edit this).",
           "# On the Pi:  sh piaccel.sh [folder]  writes the source into the folder (/ram/pic if none) and builds it",
           "# (make: gcc, from apk add build-base linux-headers).  Anything after the exit at the end (the padding a",
           "# transfer from the Next may leave) is never read.",
           "set -e",
           'D="${1:-/ram/pic}"',
           'mkdir -p "$D"']
    for name in FILES:
        text = open(os.path.join(SRC, name), encoding="utf-8").read().replace("\r\n", "\n")
        if MARK in text:
            raise SystemExit(f"{name} contains {MARK}")
        if not text.endswith("\n"):
            text += "\n"
        out.append(f"cat > \"$D/{name}\" <<'{MARK}'")
        out.append(text.rstrip("\n"))
        out.append(MARK)
    out += ['cd "$D"',
            "if ! command -v make >/dev/null || ! command -v gcc >/dev/null; then",
            '    echo "the source is in $D, but no compiler to build it: apk add build-base linux-headers"',
            '    echo "(the card made writable first: nextpi-admin_rw), then sh $0 again"',
            "    exit 1",
            "fi",
            "make",
            'echo "built $D/piaccel"',
            "exit 0",
            ""]
    return "\n".join(out)


def main():
    s = script()
    old = open(OUT, encoding="utf-8", newline="").read() if os.path.exists(OUT) else None
    if old != s:
        with open(OUT, "w", encoding="utf-8", newline="\n") as f:
            f.write(s)
        print("wrote", os.path.relpath(OUT, ROOT))


if __name__ == "__main__":
    sys.exit(main())
