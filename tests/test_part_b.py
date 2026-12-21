"""TODO part B, F10, F11 and F14 (2026-12-21): work the game no longer
redoes each frame.

  * F10, zflags (zombie.asm) once a frame, redoing the marks only where a
    record no longer matches: still exactly the active monsters' cells have
    CELL_ZOMBIE, with each record's mark (+19, +20) its cell; a monster gone
    from a shared cell leaves the other's mark; a mark wiped is put back.
  * F11, draw_gauges (hud.asm) draws only the rows that changed in the
    buffer it draws into: each buffer's bars still show the levels it was
    drawn with (g_last), the one shown the frame's own (g_spd ...).
  * F14, zst_set (zombie.asm): each walking type's step worked out once a
    frame, as fs_mul would for it.
  * F15, zombie_cell finds a cell's monsters in zcx (each record's marked
    x, kept by zflags): zcx always the records' +19; two in one cell both
    drawn.
  * F16: vtol_ground's answer kept for the same place, heading and map:
    the same as worked out afresh; part_n never below the last particle
    alive.
"""
import zptest as zp
from zptest import sym

ZREC, NMON, GRID = sym["ZREC"], sym["NMON"], sym["GRID"]
CM, CZ = sym["city_map"], 0x80
HUD = sym["PAGE_HUD"]
GH, TOP = sym["GAUGE_H"], sym["GAUGE_TOP"]
BG = sym["MAP_BG"]
# the bars, in g_last's order: x, width
BARS = [(sym["SPD_GCOL"] * 8, 8), (sym["ALT_GCOL"] * 8, 4), (sym["ALT_GCOL"] * 8 + 4, 4),
        (sym["BST_GCOL"] * 8, 8)]


def rec(i):
    return sym["zombies"] + i * ZREC


def game(level=1):
    sd = zp.SD()
    cpu = zp.machine(sd)
    zp.start_game(cpu, level)
    zp.frames(cpu, 2)
    return sd, cpu


def marks_right(cpu, when):
    want = set()
    for i in range(NMON):
        r = rec(i)
        if cpu.rd(r + 10) & 1:
            cell = (cpu.rd(r + 1), cpu.rd(r + 3))
            want.add(cell)
            zp.check((cpu.rd(r + 19), cpu.rd(r + 20)) == cell, f"{when}: record {i}'s mark not its cell")
        else:
            zp.check(cpu.rd(r + 19) == 0xFF, f"{when}: record {i} gone, still a mark")
    got = {(k % GRID, k // GRID) for k in range(GRID * GRID) if cpu.rd(CM + k) & CZ}
    zp.check(got == want, f"{when}: marked {sorted(got - want)} extra, {sorted(want - got)} missing")


def test_marks():
    sd, cpu = game(3)
    try:
        for n in range(8):              # walking, the cells changing
            zp.frames(cpu, 15)
            marks_right(cpu, f"after {15 * (n + 1)} frames")
        act = [i for i in range(sym["NZOMB"]) if cpu.rd(rec(i) + 10) & 1]
        zp.check(len(act) >= 2, "fewer than two zombies")
        a, b = act[0], act[1]           # b moved into a's cell, then a gone
        for o in (0, 1, 2, 3):
            cpu.wr(rec(b) + o, cpu.rd(rec(a) + o))
        zp.frames(cpu, 1)
        cell = (cpu.rd(rec(a) + 1), cpu.rd(rec(a) + 3))
        cpu.wr(rec(a) + 10, cpu.rd(rec(a) + 10) & ~1)
        zp.frames(cpu, 1)
        marks_right(cpu, "one of two in a cell gone")
        c = act[2] if len(act) > 2 else b   # a mark wiped (its byte written whole)
        x, z = cpu.rd(rec(c) + 19), cpu.rd(rec(c) + 20)
        cpu.wr(CM + z * GRID + x, cpu.rd(CM + z * GRID + x) & ~CZ)
        zp.frames(cpu, 1)
        marks_right(cpu, "a mark wiped")
        zp.note(f"shared cell {cell}")
    finally:
        sd.close()


def hud(cpu, name, n=1):
    p = cpu.page(HUD)
    a = sym[name] - 0xE000
    return list(p[a:a + n])


def l2(cpu, page0, x, y):
    return cpu.page(page0 + y // 32)[(y & 31) * 256 + x]


def bars_right(cpu, when):
    """Each buffer's bars as its g_last says; the shown one's the frame's"""
    last = hud(cpu, "g_last", 16)
    for b, page0 in enumerate((sym["PAGE_L2_A"], sym["PAGE_L2_B"])):
        for k, (x0, w) in enumerate(BARS):
            lv, col = last[8 * b + 2 * k], last[8 * b + 2 * k + 1]
            for c in range(GH):
                want = col if GH - c <= lv else BG
                row = [l2(cpu, page0, x0 + i, TOP + c) for i in range(w)]
                zp.check(row == [want] * w, f"{when}: buffer {b} bar {k} row {c}: {row}, not {want}")
    shown = cpu.nextreg.get(0x12) * 2
    b = 0 if shown == sym["PAGE_L2_A"] else 1
    frame = [hud(cpu, "g_spd")[0], hud(cpu, "g_spdc")[0], hud(cpu, "g_alt")[0], sym["HUD_COL"],
             hud(cpu, "g_gnd")[0], sym["GAUGE_AMBER"], hud(cpu, "g_fuel")[0], sym["HUD_COL"]]
    zp.check(last[8 * b:8 * b + 8] == frame, f"{when}: the shown buffer {last[8 * b:8 * b + 8]}, not {frame}")


def test_gauges():
    sd, cpu = game()
    try:
        bars_right(cpu, "the start")
        seen = set()
        for keys, n in ((set("W"), 12), (set("Q"), 20), (set(), 6), (set("A"), 10),
                        (set("S"), 30), (set(), 8)):
            cpu.keys = keys
            for _ in range(n // 2):
                zp.frames(cpu, 2)
                bars_right(cpu, f"keys {sorted(keys)}")
                seen.add((hud(cpu, "g_spd")[0], hud(cpu, "g_alt")[0]))
        cpu.keys = set()
        zp.check(len(seen) > 4, f"the bars hardly moved: {sorted(seen)}")
        zp.note(f"{len(seen)} speed and altitude pairs")
    finally:
        sd.close()


def test_steps():
    sd, cpu = game(3)
    try:
        zp.frames(cpu, 3)
        fs = cpu.rd16(sym["fs"])
        v = cpu.rd(sym["zspeed"])
        tab = [cpu.rd16(sym["zst_tab"] + 2 * t) for t in range(4)]
        for t, k in enumerate((1, 2, 5, 4)):
            x = (k * v & 255) * 16
            want = x * fs >> 8
            zp.check(abs(tab[t] - want) <= 1, f"type {t}: step {tab[t]}, not {want} (fs {fs:04X})")
        zp.note(f"zspeed {v}, fs {fs / 256:.2f}: {tab}")
    finally:
        sd.close()


def call(cpu, name):
    pc0, sp0 = cpu.pc, cpu.sp
    cpu.push(pc0)
    cpu.pc = sym[name]
    zp.run_until(cpu, lambda: cpu.pc == pc0 and cpu.sp == sp0, f"{name} to return", limit=5_000_000)


def test_cells():
    sd, cpu = game(3)
    try:
        for n in range(6):
            zp.frames(cpu, 10)
            zcx = [cpu.rd(sym["zcx"] + i) for i in range(NMON)]
            marks = [cpu.rd(rec(i) + 19) for i in range(NMON)]
            zp.check(zcx == marks, f"after {10 * (n + 1)} frames: zcx not the marks")
        drawn = []
        for _ in range(40):             # a zombie drawn: another put on it
            for i in range(NMON):
                cpu.wr(rec(i) + 31, 0)
            zp.frames(cpu, 1)
            drawn = [i for i in range(sym["NZOMB"]) if cpu.rd(rec(i) + 31) & 1 and cpu.rd(rec(i) + 10) & 1]
            if drawn:
                break
            cpu.wr(sym["yaw"], (cpu.rd(sym["yaw"]) + 16) & 255)
        zp.check(drawn, "no zombie drawn")
        a = drawn[0]
        others = [i for i in range(sym["NZOMB"]) if i != a and cpu.rd(rec(i) + 10) & 1]
        b = others[0]
        for o in (0, 1, 2, 3, 4, 6, 7, 16):
            cpu.wr(rec(b) + o, cpu.rd(rec(a) + o))
        zp.frames(cpu, 1)               # (zflags: b's cell marked, zcx)
        for i in range(NMON):
            cpu.wr(rec(i) + 31, 0)
        zp.frames(cpu, 1)
        zp.check(cpu.rd(rec(a) + 31) & 1 and cpu.rd(rec(b) + 31) & 1,
                 f"two in one cell: drawn {cpu.rd(rec(a) + 31) & 1}, {cpu.rd(rec(b) + 31) & 1}")
        zp.note(f"zombies {a} and {b} in cell ({cpu.rd(rec(a) + 1)}, {cpu.rd(rec(a) + 3)})")
    finally:
        sd.close()


def test_ground_kept():
    sd, cpu = game(3)
    try:
        def ground(fresh):
            if fresh:
                cpu.wr(sym["vg_ok"], 0)
                cpu.wr(sym["vg_offs"], 0)
            call(cpu, "vtol_ground")
            return cpu.r[4] << 8 | cpu.r[5]
        import random
        rnd = random.Random(5)
        for k in range(40):
            x, z = rnd.randrange(4, 60) * 256 + rnd.randrange(256), rnd.randrange(4, 60) * 256 + rnd.randrange(256)
            zp.set_camera(cpu, x << 8, z << 8, 300, rnd.randrange(256))
            a = ground(True)
            b = ground(False)
            zp.check(a == b, f"({x}, {z}): kept {b}, afresh {a}")
            if k % 8 == 0:              # the map changed under it: found again
                cx, cz = x >> 8, z >> 8
                cm = sym["city_map"] + cz * GRID + cx
                old = cpu.rd(cm)
                cpu.wr(cm, (old & ~sym["CELL_CODE"]) | 15)
                cpu.wr(sym["map_ver"], (cpu.rd(sym["map_ver"]) + 1) & 255)
                c, d = ground(False), ground(True)
                zp.check(c == d, f"({x}, {z}), the map changed: kept {c}, afresh {d}")
                cpu.wr(cm, old)
                cpu.wr(sym["map_ver"], (cpu.rd(sym["map_ver"]) + 1) & 255)
    finally:
        sd.close()


def test_particles_counted():
    """Bursts sprayed (part_spray, the weapons page) between frames: part_n
    always past the last particle alive, and back to 0 when they're gone"""
    sd, cpu = game(3)
    try:
        most = 0
        for n in range(70):
            if n % 9 == 0 and n < 45:
                for name in ("ps_x", "ps_z"):
                    cpu.wr16(sym[name], cpu.rd16(sym["cam_" + name[3]] + 1))
                cpu.wr16(sym["ps_y"], 200)
                cpu.wr16(sym["ps_col"], sym["HUD_COL"] | (20 + n % 13) << 8)
                cpu.wr(sym["ps_fire"], 0)
                mmu6 = cpu.mmu[6]
                cpu.set_nextreg(0x56, sym["PAGE_WEAPONS"])
                cpu.r[1] = 12                   # C: 12 particles
                call(cpu, "part_spray")
                cpu.set_nextreg(0x56, mmu6)
            zp.frames(cpu, 1)
            alive = [k for k in range(sym["NPART"]) if cpu.rd(sym["particles"] + k * sym["PREC"])]
            pn = cpu.rd(sym["part_n"])
            top = max(alive, default=-1)
            zp.check(pn > top, f"frame {n}: part_n {pn}, a particle alive at {top}")
            most = max(most, len(alive))
        zp.check(most > 12, f"at most {most} particles alive")
        zp.check(cpu.rd(sym["part_n"]) == 0, f"all gone, part_n {cpu.rd(sym['part_n'])}")
        zp.note(f"at most {most} particles alive")
    finally:
        sd.close()


if __name__ == "__main__":
    zp.main(globals())
