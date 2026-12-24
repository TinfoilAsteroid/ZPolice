"""The vision modes: each level's palettes (ZPDATA/LEVELnn.ZPV) are loaded;
the vision control (K_VISION, N) steps through the modes the VTOL has,
swapping each one's palette in, then back to normal; with none it does
nothing; and in a vision mode the figures are drawn from the same graphics,
recoloured by the mode's palette: each figure colour's own vision colour
(sprites/palette.json's "vision").
"""
import os
import sys

import zptest as zp
from zptest import sym
from test_figures import find_human

sys.path.insert(0, os.path.join(zp.ROOT, "tools"))
import spritefile as sf  # noqa: E402

L2_PAL = 1                                  # nexsim: Layer 2's first palette
VIS_ALL = sym["VIS_NV_GREEN"] | sym["VIS_NV_MONO"] | sym["VIS_THERMAL"]


def zpv(sd, mode, lv=1):
    """The level's palette for a vision mode, from its .ZPV, as 9-bit values."""
    data = open(sd.path(f"LEVEL{lv:02d}.ZPV"), "rb").read()
    p = 8 + 512 * mode
    return [data[p + 2 * i] << 1 | (data[p + 2 * i + 1] & 1) for i in range(256)]


def shown(cpu):
    return [cpu.palettes.get(L2_PAL, {}).get(i) for i in range(256)]


def press_n(cpu):
    """The vision control: N for a frame, then let go for one."""
    cpu.keys = {"N"}
    zp.frames(cpu, 1)
    cpu.keys = set()
    zp.frames(cpu, 1)


def game(owned):
    sd = zp.SD()
    cpu = zp.machine(sd)
    zp.start_game(cpu)
    cpu.wr(sym["vision_owned"], owned)
    return sd, cpu


def test_loaded():
    sd, cpu = game(0)
    try:
        zp.check(os.path.exists(sd.path("LEVEL01.ZPV")), "no ZPDATA/LEVEL01.ZPV")
        zp.check(cpu.rd(sym["vis_ok"]) == 1, "vis_ok is 0: LEVEL01.ZPV not loaded")
        zp.check(cpu.rd(sym["vision_mode"]) == 0, "not in normal vision at the start")
        zp.check(shown(cpu) == zpv(sd, 0), "the Layer 2 palette isn't the level's normal one")
        press_n(cpu)
        zp.check(cpu.rd(sym["vision_mode"]) == 0, "N changed the mode with no vision mode owned")
    finally:
        sd.close()


def test_why_not_loaded():
    """No vision palettes, and why, for the log (vis_why, vis_code): 1 the file couldn't be opened (the error), 2 it
    was the wrong size (the bytes read), 3 its header was wrong; whole, vis_ok 1 and the size read.  N does nothing
    without them, whatever's owned"""
    whole = None
    for case in ("whole", "missing", "short", "long", "header"):
        sd = zp.SD()
        try:
            p = sd.path("LEVEL01.ZPV")
            data = open(p, "rb").read()
            whole = len(data)
            if case == "missing":
                os.remove(p)
            elif case == "short":
                open(p, "wb").write(data[:1000])
            elif case == "long":
                open(p, "wb").write(data + b"X")
            elif case == "header":
                open(p, "wb").write(b"XXXX" + data[4:])
            cpu = zp.machine(sd)
            zp.start_game(cpu)
            cpu.wr(sym["vision_owned"], VIS_ALL)
            got = (cpu.rd(sym["vis_ok"]), cpu.rd(sym["vis_why"]), cpu.rd16(sym["vis_code"]), cpu.rd16(sym["vis_fsize"]))
            want = {"whole": (1, 0, whole, whole), "short": (0, 2, 1000, 1000), "long": (0, 2, whole, whole + 1),
                    "header": (0, 3, whole, whole)}.get(case)
            if case == "missing":
                zp.check(got[:2] == (0, 1) and got[2] != 0, f"{case}: (vis_ok, why, code, size) {got}")
            else:
                zp.check(got == want, f"{case}: (vis_ok, why, code, size) {got}, not {want}")
            press_n(cpu)
            zp.check(cpu.rd(sym["vision_mode"]) == (1 if case == "whole" else 0), f"{case}: N gave mode "
                     f"{cpu.rd(sym['vision_mode'])}")
        finally:
            sd.close()


def test_short_reads():
    """A real Next's F_READ may return fewer bytes than asked for before the end (a LEVELnn.ZPV read gave 596 of
    2,057): fh_read reads on until it has them all.  With every read stopping at a 300-byte boundary the game
    still starts with its figures' graphics, the city and the level, and the vision palettes (N works)"""
    sd = zp.SD()
    try:
        cpu = zp.machine(sd)
        cpu.esx_read_max = 300
        zp.start_game(cpu)
        cpu.wr(sym["vision_owned"], VIS_ALL)
        got = (cpu.rd(sym["vis_ok"]), cpu.rd(sym["vis_why"]), cpu.rd16(sym["vis_code"]), cpu.rd(sym["gfx_ok"]))
        zp.check(got == (1, 0, 2056, 1), f"(vis_ok, why, code, gfx_ok) {got}, not (1, 0, 2056, 1)")
        press_n(cpu)
        zp.check(cpu.rd(sym["vision_mode"]) == 1, "N: not night vision")
        zp.check(shown(cpu) == zpv(sd, 1), "night vision's palette isn't the level's")
    finally:
        sd.close()


def test_stalled_reads():
    """On a real Next the LEVELnn.ZPV reads stopped at 596 bytes and then gave none, whether straight into ll_vbuf
    (slot 6) or through slot 4, so the vision palettes never loaded.  With nexsim doing that, vis_load reads the
    rest after opening the file again and seeking to where it stopped, and the log has where (vis_stall) and the
    tries again (vis_retry)"""
    sd = zp.SD()
    try:
        cpu = zp.machine(sd)
        cpu.esx_stall_at = 596
        zp.start_game(cpu)
        got = (cpu.rd(sym["vis_ok"]), cpu.rd(sym["vis_why"]), cpu.rd16(sym["vis_code"]), cpu.rd(sym["gfx_ok"]),
               cpu.rd16(sym["vis_stall"]), cpu.rd(sym["vis_retry"]))
        zp.check(got == (1, 0, 2056, 1, 596, 1), f"(vis_ok, why, code, gfx_ok, stall, retries) {got}, not "
                 f"(1, 0, 2056, 1, 596, 1)")
        cpu.wr(sym["vision_owned"], VIS_ALL)
        press_n(cpu)
        zp.check(cpu.rd(sym["vision_mode"]) == 1 and shown(cpu) == zpv(sd, 1), "N: not the level's night vision")
    finally:
        sd.close()


def test_cycle_all():
    sd, cpu = game(VIS_ALL)
    try:
        for want in (1, 2, 3, 0, 1):
            press_n(cpu)
            got = cpu.rd(sym["vision_mode"])
            zp.check(got == want, f"N: mode {got}, not {want}")
            zp.check(shown(cpu) == zpv(sd, want), f"mode {want}: the Layer 2 palette isn't its palette")
    finally:
        sd.close()


def test_cycle_thermal_only():
    sd, cpu = game(sym["VIS_THERMAL"])
    try:
        for want in (3, 0, 3):
            press_n(cpu)
            got = cpu.rd(sym["vision_mode"])
            zp.check(got == want, f"N with thermal only: mode {got}, not {want}")
    finally:
        sd.close()


def drawn_entries(cpu, x, z, y):
    """Look at the human: the Layer 2 entries of the first level drawn for
    it (the pixel data spr_draw gets: spr_pg, spr_ptr)."""
    zp.set_camera(cpu, x << 8, (z - 150) << 8, y + 24)
    got = []
    flips = []
    cpu.on_flip = lambda b: flips.append(1)
    while len(flips) < 2:
        if (not got and cpu.pc == sym["spr_draw"] and cpu.mmu[4] == sym["PAGE_CITY2"]
                and cpu.rd(sym["fig_anim"]) >= sym["ANIM_HUMAN_WAVE"]):
            page = cpu.page(cpu.rd(sym["spr_pg"]))     # (an absolute page)
            p = cpu.rd16(sym["spr_ptr"]) - 0xC000
            for _ in range(cpu.rd(sym["zh"])):      # its rows: skip, count, entries
                n = page[p + 1]
                got += [v for v in page[p + 2:p + 2 + n] if v]
                p += 2 + n
        cpu.step()
    cpu.on_flip = None
    return set(got)


def nine_bit(c):
    r, g, b = c
    return (r << 6) | (g << 3) | b


def test_figures_by_palette():
    """The same graphics in every mode; each figure colour's palette entry
    its own colour for the mode, in the palette the game swaps in."""
    sd, cpu = game(VIS_ALL)
    try:
        x, z, y = find_human(cpu)
        normal = drawn_entries(cpu, x, z, y)
        zp.check(normal, "no human drawn")
        vis = sf.load_vision()
        for mode, name in ((1, "NVG"), (2, "NVM"), (3, "THM")):
            press_n(cpu)
            zp.check(cpu.rd(sym["vision_mode"]) == mode, f"not in mode {mode}")
            drawn = drawn_entries(cpu, x, z, y)
            zp.check(drawn == normal, f"{name}: drawn with entries {sorted(drawn)}, not {sorted(normal)}")
            pal = shown(cpu)
            for e in drawn:
                want = nine_bit(vis[name][e - sym["SPR_PAL0"]])
                zp.check(pal[e] == want, f"{name}: entry {e} is {pal[e]:03o}, not its vision colour {want:03o}")
        zp.note(f"human entries {sorted(normal)} in every mode")
    finally:
        sd.close()


if __name__ == "__main__":
    zp.main(globals())
