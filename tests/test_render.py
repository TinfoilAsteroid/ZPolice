"""The city renderer: ten fixed views of level 1, drawn pixel for pixel as
the reference (tests/ref/render.ref), and how long each takes.

After a change meant to alter the picture (the renderer, the figures, level
1's city or palette), check the new views, then save them as the reference:

    python tests/test_render.py --save

The frame times are reported against the reference's but don't fail the
test: the emulator's timing is exact, so any change shows.
"""
import gzip
import os
import pickle
import sys

import zptest as zp
from zptest import sym

REF = os.path.join(zp.REF, "render.ref")
VIEWS = [  # (x cell, z cell, height, yaw byte, pitch)
    (32, 33, 100, 0, 0), (32, 33, 100, 40, 0), (32, 33, 100, 90, 0), (32, 33, 100, 160, 0),
    (32, 33, 100, 40, 12), (32, 33, 60, 200, -10), (20, 44, 30, 64, 0), (20, 44, 180, 128, 0),
    (20, 44, 180, 10, -20), (50, 12, 140, 222, 6)]


def render():
    """Each view's Layer 2 rows 0-127 (the city view) and its frame's T-states."""
    with zp.SD() as sd:
        cpu = zp.machine(sd)
        zp.start_game(cpu)
        flips = []
        cpu.on_flip = lambda b: flips.append(cpu.t)
        pics, times = [], []
        for x, z, h, yaw, pitch in VIEWS:
            zp.set_camera(cpu, x << 16 | 0x8000, z << 16 | 0x8000, h, yaw, pitch)
            f0 = len(flips)
            while len(flips) < f0 + 1:
                cpu.step()
            t0 = cpu.t
            while len(flips) < f0 + 2:
                cpu.step()
            times.append(cpu.t - t0)
            shown = cpu.nextreg.get(0x12, 0) * 2      # the 16K bank shown, as an 8K page
            pics.append(b"".join(bytes(cpu.page(shown + i)) for i in range(4)))
        return pics, times


def test_views():
    pics, times = render()
    if "--save" in sys.argv:
        os.makedirs(zp.REF, exist_ok=True)
        with gzip.open(REF, "wb") as f:
            pickle.dump((pics, times), f)
        zp.note(f"saved {len(pics)} views as the reference; total {sum(times):,} T")
        return
    zp.check(os.path.exists(REF), "no reference: run python tests/test_render.py --save")
    with gzip.open(REF, "rb") as f:
        ref_pics, ref_times = pickle.load(f)
    for i, (a, b) in enumerate(zip(ref_times, times)):
        if a != b:
            zp.note(f"view {i}: {a:,} -> {b:,} T ({100 * (b - a) / a:+.1f}%)")
    zp.note(f"frame time, all views: {sum(ref_times):,} -> {sum(times):,} T "
            f"({100 * (sum(times) - sum(ref_times)) / sum(ref_times):+.1f}%)")
    bad = [f"view {i} ({sum(x != y for x, y in zip(a, b))} bytes)"
           for i, (a, b) in enumerate(zip(ref_pics, pics)) if a != b]
    zp.check(not bad, "differ from the reference: " + ", ".join(bad))


def test_pitched_occlusion():
    """OCC_PITCHED: pitched views drawn with the occlusion pass are the same,
    byte for byte, as the painter's path (occ_begin patched to return before
    turning it on), up to OCC_PMAX and at the steepest (where it's off)."""
    import random
    rnd = random.Random(9)
    views = [v for v in VIEWS if v[4]]
    pmax = sym["OCC_PMAX"]
    while len(views) < 16:
        views.append((rnd.randint(3, 60), rnd.randint(3, 60), rnd.choice((20, 50, 80, 120, 170)),
                      rnd.randint(0, 255), rnd.choice((-pmax, -12, -6, 6, 12, pmax, 24))))
    occ_ret = sym["occ_begin"] + 7          # after xor a / ld (occ_on),a / ld (occ_full),a

    def frames(painter):
        out = []
        with zp.SD() as sd:
            cpu = zp.machine(sd)
            zp.start_game(cpu)
            page = cpu.page(sym["PAGE_CITY2"])
            zp.check(page[occ_ret - 0x8000 - 7] == 0xAF, "occ_begin doesn't start xor a")
            if painter:
                page[occ_ret - 0x8000] = 0xC9   # ret: occlusion never on
            flips = []
            cpu.on_flip = lambda b: flips.append(1)
            for x, z, h, yaw, pitch in views:
                zp.set_camera(cpu, x << 16 | 0x8000, z << 16 | 0x8000, h, yaw, pitch)
                f0 = len(flips)
                t0 = None
                while len(flips) < f0 + 2:
                    if t0 is None and len(flips) == f0 + 1:
                        t0 = cpu.t
                    cpu.step()
                shown = cpu.nextreg.get(0x12, 0) * 2
                out.append((cpu.t - t0, b"".join(bytes(cpu.page(shown + i)) for i in range(4))))
        return out

    occ, plain = frames(False), frames(True)
    bad = [views[i] for i in range(len(views)) if occ[i][1] != plain[i][1]]
    to, tp = sum(t for t, _ in occ), sum(t for t, _ in plain)
    zp.note(f"{len(views)} pitched views: frame time {tp:,} -> {to:,} T with occlusion "
            f"({100 * (to - tp) / tp:+.1f}%)")
    zp.check(not bad, f"pitched occlusion changed {len(bad)} views: {bad[:4]}")




def test_lighting():
    """The buildings' sides lit (light_frame, zpolice.asm: light_axis 0 the Z sides, 1 the X, 2 both): by the city's
    time of day (CITYnn.ZPC +16: day and dusk 0, dawn 1, night 2), and at night by the heading, both lit within
    LIGHT_BAND of 45 degrees; the picture's sides as it says"""
    with zp.SD() as sd:
        cpu = zp.machine(sd)
        zp.start_game(cpu)
        for n, want in ((1, 0), (2, 0), (3, 2), (4, 1)):
            with open(os.path.join(zp.ROOT, "ZPDATA", f"CITY{n:02d}.ZPC"), "rb") as f:
                zp.check(f.read()[16] == want, f"city {n}: its lighting byte isn't {want}")
        band = sym["LIGHT_BAND"]
        cases = [(0, 0, 0), (0, 64, 0), (1, 0, 1), (1, 200, 1)]
        for yaw in sorted(set(range(20, 50)) | set(range(88, 106)) | set(range(0, 256, 8))):
            t = (yaw + 32) & 127
            near = t < band or t >= 128 - band or 64 - band <= t < 64 + band
            cases.append((2, yaw, 2 if near else 0 if t < 64 else 1))
        for light, yaw, want in cases:
            cpu.wr(sym["city_light"], light)
            zp.set_camera(cpu, 32 << 16 | 0x8000, 33 << 16 | 0x8000, 100, yaw, 0)
            step_frame(cpu)
            got = cpu.rd(sym["light_axis"])
            zp.check(got == want, f"city_light {light}, yaw {yaw}: light_axis {got}, not {want}")
        # the night's two steps through 45 degrees: Z lit, both, X lit, never X and Z swapped at once
        seq = [c[2] for c in cases if c[0] == 2 and 20 <= c[1] < 50]
        zp.check(all(abs(a - b) != 1 or 2 in (a, b) for a, b in zip(seq, seq[1:])), f"night: {seq}")


def step_frame(cpu):
    """one more frame shown"""
    flips = []
    cpu.on_flip = lambda b: flips.append(1)
    while not flips:
        cpu.step()


if __name__ == "__main__":
    zp.main(globals())
