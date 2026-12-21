"""Make the release folder, release/, from a build with -DRELEASE (build.bat
release): the game (release_tmp/zpolice.nex), the data files it reads and
nothing else (not the .TXL / .TXC text forms, nor a player's KEYS.ZPK or
SAVEGAME.ZPS), the player's manual, docs/MANUAL.txt, and the Pi accelerator's
C program (pi/c: its source and piaccel.sh, the source in one script for
sending to the Pi; docs/PI_HOWTO.md).

    release/zpolice.nex
    release/ZPDATA/...
    release/MANUAL.txt
    release/pi/piaccel.sh, release/pi/c/..., release/pi/piaccel (the program built)

    python tools/make_release.py          the release folder
    python tools/make_release.py debug [name]
                                          the debug folder, the same way from
                                          the debug build: name.nex (zpolice,
                                          or zpolice_hw, _pi, _pihw: the build
                                          build.bat just made) and its .map
                                          and .sym (for CSpect's debugger),
                                          ZPDATA, MANUAL.txt, pi, and with
                                          _pi or _pihw getlog.nex (build.bat
                                          does this after every build without
                                          release)

The folder is made afresh each time, so anything else left in it goes.
"""
import glob
import os
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RELEASE = os.path.join(ROOT, "release")
DEBUG = os.path.join(ROOT, "debug")
TMP = os.path.join(ROOT, "release_tmp")
DATA = os.path.join(ROOT, "ZPDATA")
LEVELS = 50
CITIES = 10

MANUAL = os.path.join(ROOT, "docs", "MANUAL.txt")
PI_C = os.path.join(ROOT, "pi", "c")


def game_files():
    """The data files the game reads."""
    need = [f"LEVEL{n:02d}.ZPL" for n in range(1, LEVELS + 1)]
    need += [f"LEVEL{n:02d}.ZPV" for n in range(1, LEVELS + 1)]
    need += [f"CITY{n:02d}.ZPC" for n in range(1, CITIES + 1)]
    need += ["SPRITES.ZPG", "SPRITEHW.ZPG", "DEVIL.ZPB", "FONT8.ZPF", "FONT12.ZPF", "VTOL.ZPI", "MAINMENU.ZPI"]
    missing = [f for f in need if not os.path.exists(os.path.join(DATA, f))]
    if missing:
        raise SystemExit(f"ZPDATA: missing {', '.join(missing[:8])}")
    pi = [f for f in ("PIVER.ZPD", "PIUP.ZPD") if os.path.exists(os.path.join(DATA, f))]  # (the Pi's program:
    #                                                         tools/pi_build.py, with Zig)
    return need + sorted(os.path.basename(p) for p in glob.glob(os.path.join(DATA, "LEVEL*.ZPP"))) + pi


def clear_release(out=RELEASE):
    """Every file in the folder goes.  The folders are only removed if they
    can be: OneDrive or Explorer may have one open, and an empty one is fine."""
    for folder, dirs, names in os.walk(out, topdown=False):
        for n in names:
            os.remove(os.path.join(folder, n))
        for d in dirs:
            try:
                os.rmdir(os.path.join(folder, d))
            except OSError:
                pass


def pi_files(out):
    """pi/c's source and piaccel.sh (tools/pi_shar.py) into out/pi: piaccel.sh at the top (the one file to send
    to the Pi with .p3), the source files in pi/c (to copy over by USB or a share and make)"""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import pi_shar
    pi_shar.main()                      # (up to date)
    os.makedirs(os.path.join(out, "pi", "c"), exist_ok=True)
    shutil.copy2(pi_shar.OUT, os.path.join(out, "pi", "piaccel.sh"))
    for f in pi_shar.FILES:
        shutil.copy2(os.path.join(PI_C, f), os.path.join(out, "pi", "c", f))
    built = os.path.join(ROOT, "pi", "bin", "piaccel")     # (cross-compiled: tools/pi_build.py)
    if os.path.exists(built):
        shutil.copy2(built, os.path.join(out, "pi", "piaccel"))
    return len(pi_shar.FILES)


def main(argv=sys.argv[1:]):
    if "debug" in argv:
        rest = [a for a in argv if a != "debug"]
        name = rest[0] if rest else "zpolice"
        out, src, extra = DEBUG, ROOT, [name + ".map", name + ".sym"]
        hint = "build first (build.bat)"
    else:
        name = "zpolice"
        out, src, extra = RELEASE, TMP, []
        hint = "assemble with -DRELEASE first (build.bat release)"
    nex = os.path.join(src, name + ".nex")
    if not os.path.exists(nex):
        raise SystemExit(f"no {nex}: {hint}")
    files = game_files()
    clear_release(out)
    os.makedirs(os.path.join(out, "ZPDATA"), exist_ok=True)
    shutil.copy2(nex, out)
    for e in extra:
        if os.path.exists(os.path.join(src, e)):
            shutil.copy2(os.path.join(src, e), out)
    for f in files:
        shutil.copy2(os.path.join(DATA, f), os.path.join(out, "ZPDATA", f))
    with open(MANUAL, encoding="ascii") as src_f, \
            open(os.path.join(out, "MANUAL.txt"), "w", encoding="ascii", newline="\r\n") as f:
        f.write(src_f.read())
    getlog = os.path.join(ROOT, "getlog.nex")       # (the Pi's log to the SD card: getlog.asm)
    if out == DEBUG and name in ("zpolice_pi", "zpolice_pihw") and os.path.exists(getlog):
        shutil.copy2(getlog, out)
        extra.append("getlog.nex")
    npi = pi_files(out)
    print(f"wrote {out}: {name}.nex, {', '.join(extra + ['MANUAL.txt'])}, ZPDATA ({len(files)} files), "
          f"pi (piaccel.sh, {npi} source files)")


if __name__ == "__main__":
    sys.exit(main())
