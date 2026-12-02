"""On the Pi: python3 -m piaccel [--hz 4000000] [--quiet]

Waits for Z-Police (a PI_ACCEL build) to start, marks itself present in the mailbox and does each frame's city maths.
Needs SPI on (dtparam=spi=on) and python3-spidev; run it from the pi folder (the one holding piaccel)."""
import argparse
import sys
import time

from .accel import PiAccel
from .protocol import PiDebug
from .transport import SpiTransport


def main(argv=None):
    ap = argparse.ArgumentParser(prog="piaccel")
    ap.add_argument("--hz", type=int, default=4_000_000, help="SPI clock (4 MHz: the fastest found "
                    "reliable on a real Next; the Pi gives the nearest it can at or below it)")
    ap.add_argument("--bus", type=int, default=0)
    ap.add_argument("--device", type=int, default=0)
    ap.add_argument("--quiet", action="store_true")
    a = ap.parse_args(argv)
    debug = PiDebug(SpiTransport(a.bus, a.device, a.hz))
    say = (lambda *m: None) if a.quiet else print
    # The Next's side answers only once NextReg $A0 bit 1 is set (the game's pi_init); until then every byte is 0,
    # so version 0 with no capabilities means "not on yet": wait for it
    version, caps = debug.version()
    if not version and not caps:
        say("waiting for the Next's Pi debug interface (NextReg $A0 bit 1: the game turns it on)")
    while not version and not caps:
        time.sleep(0.25)
        version, caps = debug.version()
    say(f"Pi debug interface version {version}, capabilities {caps:08b}")
    if not caps & 0x08:
        sys.exit(f"the Pi debug interface answers (version {version}, capabilities {caps:08b}) but without SRAM "
                 "access (capability bit 3): check the core (3.02.04 or later) and the SPI wiring")
    p = PiAccel(debug, log=print)
    last = None
    while True:
        what = p.poll()
        if what != last and what in ("no game", "attached"):
            say(what)
        last = what
        if what == "done" and p.frames % 50 == 0:
            say(f"{p.frames} frames, last {p.last_ms:.0f} ms, {p.last_polys} polygons, {p.errors} errors")
        if what in ("idle", "no game"):
            time.sleep(0.0005 if what == "idle" else 0.25)


if __name__ == "__main__":
    main()
