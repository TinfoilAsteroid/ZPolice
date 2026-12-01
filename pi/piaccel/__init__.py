"""Z-Police's Pi accelerator: a Raspberry Pi on the Next's accelerator header does the city's maths (which building
faces show, clipped and projected to the screen, back to front) over the official Pi debug interface; the Z80 fills
the polygons (docs/PIACCEL.md; the Z80 side is piaccel.asm, built with PI_ACCEL).

    protocol.py   the Pi debug interface's commands (PiDebug), over any transport with exchange(bytes) -> bytes
    transport.py  SpiTransport: spidev on the Pi
    mailbox.py    the mailbox layout and handshake, shared with piaccel.asm
    city.py       the maths: the cell order, the buildings' faces, shading, clipping, projection; the list out
    accel.py      PiAccel: the handshake, the frame's camera and map from the Next's memory, the list back
    __main__.py   python -m piaccel on the Pi

Pure Python (no numpy), so the same code runs on the Pi and against tools/nexsim.py in the tests. protocol.py and
transport.py are EliteNext's (Pi/pirender), unchanged but for their notes.
"""
