"""The gunsight and the missile reticule as hardware sprites (sight_spr,
hud_sprites.asm; until 2026-12-21 they were drawn into Layer 2).  What's
checked is what the game sends to the hardware: each crosshair's sprite
shows its arms 3 to 6 pixels out from (sight_*x, sight_*y), the ones not in
sight_mask hidden; the reticule a 13 x 13 square round (ret_x, ret_y),
yellow searching, red locked, the two by turns locking, hidden without
ret_on; all moved with the view while it shakes.
"""
import zptest as zp
from zptest import sym

S0, RET = sym["SIGHT_SPR0"], sym["RET_SPR"]
SX, SY = sym["SPR_SCREEN_X"], sym["SPR_SCREEN_Y"]
YELLOW, RED, GREEN = 0xFD, 0xE4, 0x1C


def game():
    sd = zp.SD()
    cpu = zp.machine(sd)
    zp.start_game(cpu, 1)
    zp.frames(cpu, 2)
    return sd, cpu


def hud(cpu):
    """hud_sprites (the sprites page in slot 7), to its return"""
    pc0, sp0 = cpu.pc, cpu.sp
    mmu7 = cpu.mmu[7]
    cpu.set_nextreg(0x57, sym["PAGE_SPRITES"])
    cpu.push(pc0)
    cpu.pc = sym["hud_sprites"]
    zp.run_until(cpu, lambda: cpu.pc == pc0 and cpu.sp == sp0, "hud_sprites to return", limit=5_000_000)
    cpu.set_nextreg(0x57, mmu7)


def pixels(cpu, k):
    """Sprite k's pixels on the sprite screen: {(x, y): colour}; {} hidden"""
    a = cpu.spr_attr[k]
    if not a[3] & 0x80:
        return {}
    zp.check(a[2] & 0x0E == 0 and a[4] & 0x1E == 0, f"sprite {k}: mirrored, turned or scaled")
    x, y = a[0] | (a[2] & 1) << 8, a[1] | (a[4] & 1) << 8
    pat = (a[3] & 0x3F) * 256
    out = {}
    for v in range(16):
        for u in range(16):
            c = cpu.spr_pat[pat + v * 16 + u]
            if c != 0xE3:
                out[((x + u) & 511, (y + v) & 511)] = c
    return out


def cross(x, y, dx=0, dy=0):
    x, y = x + SX + dx, y + SY + dy
    return {(x + s * d, y) for s in (-1, 1) for d in range(3, 7)} | \
           {(x, y + s * d) for s in (-1, 1) for d in range(3, 7)}


def square(x, y, dx=0, dy=0):
    x, y = x + SX + dx - 6, y + SY + dy - 6
    return {(x + i, y + j) for i in range(13) for j in range(13) if i in (0, 12) or j in (0, 12)}


def sights(cpu, mask, at):
    cpu.wr(sym["sight_mask"], mask)
    for name, (x, y) in zip(("sight_ax", "sight_lx", "sight_rx"), at):
        cpu.wr(sym[name], x)
        cpu.wr(sym[name] + 1, y)


def test_crosshairs():
    sd, cpu = game()
    try:
        cpu.wr(sym["ret_on"], 0)
        at = [(128, 70), (100, 75), (160, 66)]
        for mask in (sym["SM_CENTRE"], sym["SM_LINK_L"] | sym["SM_LINK_R"], sym["SM_LINK_R"]):
            sights(cpu, mask, at)
            hud(cpu)
            for i, (x, y) in enumerate(at):
                got = pixels(cpu, S0 + i)
                if mask >> i & 1:
                    zp.check(set(got) == cross(x, y), f"mask {mask}: crosshair {i} not round ({x}, {y})")
                    zp.check(set(got.values()) == {GREEN}, f"crosshair {i}: colours {set(got.values())}")
                else:
                    zp.check(not got, f"mask {mask}: crosshair {i} shown")
            zp.check(not pixels(cpu, RET), "the reticule shown without ret_on")
    finally:
        sd.close()


def test_reticule():
    sd, cpu = game()
    try:
        cpu.wr(sym["ret_on"], 1)
        cpu.wr(sym["ret_x"], 90)
        cpu.wr(sym["ret_y"], 50)
        for state, t, col in ((0, 0, YELLOW), (2, 0, RED), (1, 0, YELLOW), (1, 4, RED), (1, 9, YELLOW)):
            cpu.wr(sym["lock_state"], state)
            cpu.wr(sym["lock_t"], t)
            hud(cpu)
            got = pixels(cpu, RET)
            zp.check(set(got) == square(90, 50), f"state {state}: the square not round (90, 50)")
            zp.check(set(got.values()) == {col}, f"state {state}, lock_t {t}: {set(got.values())}, not {col:02X}")
        cpu.wr(sym["ret_on"], 0)
        hud(cpu)
        zp.check(not pixels(cpu, RET), "ret_on 0: the reticule still shown")
    finally:
        sd.close()


def test_shake():
    """Layer 2 scrolled by (2, 192-1): what was at x shows at x - 2, y at
    y + 1; the sights go with it, and back with shake_off."""
    sd, cpu = game()
    try:
        sights(cpu, sym["SM_CENTRE"], [(128, 70)])
        cpu.wr(sym["ret_on"], 1)
        cpu.wr(sym["ret_x"], 128)
        cpu.wr(sym["ret_y"], 70)
        cpu.wr(sym["lock_state"], 2)
        for sx, sy, dx, dy in ((2, 191, -2, 1), (254, 1, 2, -1), (0, 0, 0, 0)):
            cpu.wr(sym["shk_x"], sx)
            cpu.wr(sym["shk_y"], sy)
            hud(cpu)
            zp.check(set(pixels(cpu, S0)) == cross(128, 70, dx, dy), f"scroll ({sx}, {sy}): the crosshair")
            zp.check(set(pixels(cpu, RET)) == square(128, 70, dx, dy), f"scroll ({sx}, {sy}): the reticule")
    finally:
        sd.close()


def test_in_flight():
    """Flying, after a frame: the centre crosshair's sprite where gun_aim
    put it"""
    sd, cpu = game()
    try:
        cpu.keys = set("W")
        zp.frames(cpu, 10)
        cpu.keys = set()
        zp.frames(cpu, 2)
        x, y = cpu.rd(sym["sight_ax"]), cpu.rd(sym["sight_ay"])
        zp.check(cpu.rd(sym["sight_mask"]) == sym["SM_CENTRE"], "not the centre crosshair")
        zp.check(set(pixels(cpu, S0)) == cross(x, y), f"the crosshair's sprite not round ({x}, {y})")
        zp.note(f"crosshair at ({x}, {y})")
    finally:
        sd.close()


if __name__ == "__main__":
    zp.main(globals())
