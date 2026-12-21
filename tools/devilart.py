"""The final boss's starting art: the devil (Quatermass's horned Martian, as
the giant apparition over London: a locust's head, great swept horns, its
eyes on the sides of its head, ghostly white with blue tints), on legs,
DEVIL_W x DEVIL_SRC_H pixels a frame,
drawn from shapes.  gengraphics.py writes it to sprites/devil.json when that
is missing; from then on that file is the devil (edit it by hand or with
the sprite editor's format: tools/spritefile.py has it).

Colours (the figure palette's numbers, drawn in the devil's own palette
entries: spritefile.DEVIL_COLOURS, black in thermal): white, pale blue
shading and horns, blue ribs and feet, a dark blue outline and mouth, and
its eyes DEVIL_EYE_COLOUR (the game's own glowing entry).
"""
import math

import spritefile as sf

W, H = sf.DEVIL_W, sf.DEVIL_SRC_H
BODY, SHADE, DARK, OUTLINE = 2, 21, 12, 13     # white, pale blue, blue, dark blue
HORN, TIP, BONE, MAW = 21, 2, 2, 13
EYE = sf.DEVIL_EYE_COLOUR


class Canvas:
    def __init__(self):
        self.px = [[0] * W for _ in range(H)]

    def put(self, x, y, c):
        # (rounded away from the middle, 31.5: both sides mirror exactly)
        x = math.floor(x + 0.5) if x <= (W - 1) / 2 else math.ceil(x - 0.5)
        y = math.floor(y + 0.5)
        if 0 <= x < W and 0 <= y < H:
            self.px[y][x] = c

    def disc(self, cx, cy, r, c):
        for y in range(int(cy - r) - 1, int(cy + r) + 2):
            for x in range(int(cx - r) - 1, int(cx + r) + 2):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r * r + 0.25:
                    self.put(x, y, c)

    def line(self, pts, r0, r1, c):
        """A thick polyline, its radius r0 at the start to r1 at the end."""
        segs = list(zip(pts, pts[1:]))
        total = sum(math.dist(a, b) for a, b in segs) or 1
        done = 0
        for (x0, y0), (x1, y1) in segs:
            n = max(1, int(math.dist((x0, y0), (x1, y1)) * 2))
            for k in range(n + 1):
                t = k / n
                d = (done + t * math.dist((x0, y0), (x1, y1))) / total
                self.disc(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, r0 + (r1 - r0) * d, c)
            done += math.dist((x0, y0), (x1, y1))

    def ellipse(self, cx, cy, rx, ry, c):
        for y in range(int(cy - ry) - 1, int(cy + ry) + 2):
            for x in range(int(cx - rx) - 1, int(cx + rx) + 2):
                if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1.0:
                    self.put(x, y, c)

    def poly(self, pts, c):
        ys = [p[1] for p in pts]
        for y in range(int(min(ys)), int(max(ys)) + 1):
            xs = []
            for (x0, y0), (x1, y1) in zip(pts, pts[1:] + pts[:1]):
                if (y0 <= y < y1) or (y1 <= y < y0):
                    xs.append(x0 + (y - y0) * (x1 - x0) / (y1 - y0))
            xs.sort()
            for a, b in zip(xs[::2], xs[1::2]):
                for x in range(int(math.ceil(a)), int(math.floor(b)) + 1):
                    self.put(x, y, c)

    def shade_left(self, c_from, c_to, frac=0.3, soft=2):
        """The left part of each run of c_from pixels in shadow (c_to), the
        next soft pixels dithered half way (a rounded look)."""
        for y, row in enumerate(self.px):
            x = 0
            while x < W:
                if row[x] == c_from:
                    e = x
                    while e < W and row[e] == c_from:
                        e += 1
                    cut = x + max(1, int((e - x) * frac))
                    for k in range(x, cut):
                        row[k] = c_to
                    if e - x >= 6:
                        for k in range(cut, min(e - 1, cut + soft)):
                            if (k + y) % 2 == 0:
                                row[k] = c_to
                    x = e
                else:
                    x += 1

    def curve(self, pts, r0, r1, c, n=12):
        """A thick line along a smooth curve through pts (Catmull-Rom)."""
        ext = [pts[0]] + list(pts) + [pts[-1]]
        out = []
        for i in range(1, len(ext) - 2):
            p0, p1, p2, p3 = ext[i - 1], ext[i], ext[i + 1], ext[i + 2]
            for k in range(n):
                t = k / n
                out.append(tuple(0.5 * (2 * p1[j] + (-p0[j] + p2[j]) * t
                                        + (2 * p0[j] - 5 * p1[j] + 4 * p2[j] - p3[j]) * t * t
                                        + (-p0[j] + 3 * p1[j] - 3 * p2[j] + p3[j]) * t ** 3)
                                 for j in (0, 1)))
        out.append(pts[-1])
        self.line(out, r0, r1, c)

    def outline(self):
        """Black round the outside: a transparent pixel next to the figure."""
        src = [r[:] for r in self.px]
        for y in range(H):
            for x in range(W):
                if src[y][x]:
                    continue
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    xx, yy = x + dx, y + dy
                    if 0 <= xx < W and 0 <= yy < H and src[yy][xx] not in (0, OUTLINE):
                        self.px[y][x] = OUTLINE
                        break

    def mirrored(self):
        out = Canvas()
        out.px = [list(reversed(r)) for r in self.px]
        return out


def legs_front(cv, lift_l, lift_r):
    """Two legs, front on, nearly straight (the knee on the line from hip to
    foot, a touch out): a lifted foot is higher, its knee bent up."""
    for side, lift in ((-1, lift_l), (1, lift_r)):
        hip = (31.5 + side * 6, 76)
        knee = (31.5 + side * (7.5 + lift / 6), 98 - lift / 2)
        ankle = (31.5 + side * 8, 118 - lift)
        cv.line([hip, knee], 4.0, 3.2, BODY)
        cv.line([knee, ankle], 3.0, 2.0, BODY)
        cv.disc(knee[0], knee[1], 2.4, SHADE)
        foot_y = 127 - lift
        cv.poly([(ankle[0] - 3, ankle[1]), (ankle[0] + 3, ankle[1]),
                 (ankle[0] + 4, foot_y), (ankle[0] - 4, foot_y)], DARK)


def claw(cv, wx, wy, out, fwd=0.0, col=None):
    """An open claw hand seen down the line of its thumb and first finger: the
    fingers hooking down and in from the outer side, the thumb opposite them,
    a gap between.  out: the side the fingers are on (-1, 1); fwd: tilt."""
    near = col or BODY                                            # (col: all of it, as a far hand)
    cv.ellipse(wx, wy + 2, 2.6, 3.0, near)                        # the palm
    for k, (dx, c) in enumerate(((0.6, col or SHADE), (0.0, near))):  # fingers (the far one in shade)
        x0 = wx + out * (1.2 + dx)
        pts = [(x0, wy + 3), (x0 + out * 2.6, wy + 7 + fwd), (x0 + out * 2.2, wy + 11 + fwd),
               (x0 - out * 0.4, wy + 14 + fwd)]
        cv.curve(pts, 1.3 if k else 1.1, 0.6, c)
        cv.put(pts[-1][0] - out * 0.6, pts[-1][1] + 0.6, DARK)    # its talon
    pts = [(wx - out * 1.6, wy + 3), (wx - out * 3.2, wy + 6), (wx - out * 2.6, wy + 9.5)]
    cv.curve(pts, 1.1, 0.6, near)                                 # the thumb
    cv.put(pts[-1][0] + out * 0.4, pts[-1][1] + 0.8, DARK)


def arms_front(cv, swing):
    """Long arms, the elbows bent and out, the forearms coming forward and
    in to open claws at the hips; walking, the hands swing a little."""
    for side in (-1, 1):
        s = swing * side / 2.0                     # -1 .. 1: this hand forward
        shoulder = (31.5 + side * 15, 41)
        elbow = (31.5 + side * 22, 56 - s * 0.5)
        wrist = (31.5 + side * 19 - s * 0.6, 70 - s * 2.0)
        cv.curve([shoulder, (31.5 + side * 20, 48), elbow], 3.6, 2.6, BODY)     # upper arm
        cv.curve([elbow, (31.5 + side * 21.5, 63 - s), wrist], 2.6, 1.8, BODY)  # forearm
        cv.disc(elbow[0] + side * 0.6, elbow[1], 2.0, SHADE)                    # the elbow
        claw(cv, wrist[0], wrist[1], side, fwd=-s * 0.6)


def horns_front(cv):
    """The Martian's great horns: thick at the head's crown, sweeping out
    and up to fine points, a second, smaller pair inside them"""
    for side in (-1, 1):
        base = (31.5 + side * 6, 13)
        cv.line([base, (31.5 + side * 13, 9), (31.5 + side * 19, 4), (31.5 + side * 21, 0)],
                3.2, 0.6, HORN)
        cv.put(31.5 + side * 21, 0, TIP)
        cv.line([(31.5 + side * 3, 12), (31.5 + side * 7, 5), (31.5 + side * 8, 1)],
                1.6, 0.5, HORN)


def torso_front(cv, back=False):
    """Gaunt and rounded: sloping shoulders, a barrel ribcage, a pinched
    waist and a narrow pelvis; the ribs curving round it (from behind: the
    spine and shoulder blades)."""
    cv.line([(31.5, 29), (31.5, 39)], 3.0, 4.0, SHADE)   # the neck
    for side in (-1, 1):                                  # sloping shoulders
        cv.curve([(31.5 + side * 3, 37), (31.5 + side * 10, 37.5), (31.5 + side * 15, 41)],
                 3.4, 4.4, BODY)
    cv.ellipse(31.5, 49, 13.5, 11.5, BODY)               # the ribcage
    cv.ellipse(31.5, 62, 8.0, 8.5, BODY)                 # the waist
    cv.ellipse(31.5, 72, 10.0, 5.5, BODY)                # the pelvis
    for side in (-1, 1):                                  # shoulder spikes
        cv.curve([(31.5 + side * 13, 38), (31.5 + side * 16, 33), (31.5 + side * 19, 30)],
                 1.6, 0.4, HORN)
    if back:
        for side in (-1, 1):                              # shoulder blades
            cv.curve([(31.5 + side * 4, 42), (31.5 + side * 9, 43), (31.5 + side * 10, 50),
                      (31.5 + side * 5, 54)], 0.6, 0.6, SHADE)
        cv.line([(31.5, 38), (31.5, 70)], 0.7, 0.7, DARK)    # the spine
        return
    for i, y0 in enumerate((42.0, 45.5, 49.0, 52.5, 56.0)):  # the ribs, curving
        for side in (-1, 1):
            half = 13.5 * math.sqrt(max(0.0, 1 - ((y0 + 3 - 49) / 11.5) ** 2)) - 1.5
            pts = [(31.5 + side * (2.5 + t * (half - 2.5)),
                    y0 + 0.9 * t * t * (half - 2.5) / 4) for t in (0, 0.5, 1)]
            cv.curve(pts, 0.5, 0.4, DARK)
    cv.line([(31.5, 39), (31.5, 56)], 0.7, 0.6, SHADE)   # the breastbone
    for y in (60.5, 64.5):                                # the belly's segments
        cv.curve([(28.5, y), (31.5, y + 0.8), (34.5, y)], 0.4, 0.4, SHADE)
    cv.line([(31.5, 58), (31.5, 67)], 0.4, 0.4, SHADE)
    for side in (-1, 1):                                  # hip bones
        cv.curve([(31.5 + side * 8, 68), (31.5 + side * 5, 73), (31.5 + side * 2, 75)], 0.5, 0.4, SHADE)


def head_front(cv, face=True):
    """A locust's head: broad at the crown, its great eyes bulging on its
    sides, a ridge down its face to a small mouth between mandibles"""
    cv.ellipse(31.5, 21, 11, 11, BODY)
    cv.poly([(23, 24), (40, 24), (35, 37), (28, 37)], BODY)  # narrowing to the jaw
    if not face:
        cv.ellipse(31.5, 21, 7, 8, SHADE)
        cv.line([(31.5, 12), (31.5, 34)], 0.8, 0.8, DARK)
        return
    for side in (-1, 1):                                  # the eyes, on its sides
        cv.ellipse(31.5 + side * 7.5, 20, 3.4, 5, EYE)
    cv.line([(31.5, 12), (31.5, 31)], 1.2, 0.8, SHADE)   # the ridge down its face
    for side in (-1, 1):                                  # shadowed cheeks
        cv.line([(31.5 + side * 4, 27), (31.5 + side * 3, 34)], 0.8, 0.6, SHADE)
    cv.poly([(29.5, 33), (33.5, 33), (32.5, 36), (30.5, 36)], MAW)   # the mouth
    for side in (-1, 1):                                  # mandibles
        cv.line([(31.5 + side * 3, 35), (31.5 + side * 4, 39)], 1.0, 0.5, DARK)


# Its walk, DEVIL_FRAMES_EACH (4) frames a view: planted (both feet down),
# a leg lifted (moving: devil.asm advances the frame as a step starts and at
# its footfall), planted the other way, the other leg lifted.  (Pose A: its
# left leg forward, B: its right.)
def pose(frame):
    """-> (pose A?, a leg lifted?)"""
    return frame in (1, 2), frame % 2 == 1


def arm_swing(frame):
    """The arms: furthest as both feet are down (frames 0, 2), half way
    between them as a leg is up (1, 3: in-betweens), -1 .. 1."""
    return (-1, 0, 1, 0)[frame]


def front(frame):
    cv = Canvas()
    a, up = pose(frame)
    lift = ((6, 0) if a else (0, 6)) if up else (0, 0)
    legs_front(cv, *lift)
    torso_front(cv)
    arms_front(cv, 2 * arm_swing(frame))
    horns_front(cv)
    head_front(cv)
    cv.shade_left(BODY, SHADE, 0.28)
    cv.outline()
    return cv


def rear(frame):
    cv = Canvas()
    a, up = pose(frame)
    lift = ((6, 0) if a else (0, 6)) if up else (0, 0)
    sway = 3 if a else -3
    cv.line([(31.5, 74), (31.5 + sway, 90), (31.5 - sway, 104), (31.5, 112)], 2.2, 0.8, SHADE)  # tail
    cv.poly([(29.5, 112), (33.5, 112), (31.5, 117)], DARK)
    legs_front(cv, *lift)
    torso_front(cv, back=True)
    arms_front(cv, -2 * arm_swing(frame))
    horns_front(cv)
    head_front(cv, face=False)
    for y in range(37, 70, 5):                            # spines down the back
        cv.line([(31.5, y + 3), (31.5, y)], 1.3, 0.4, HORN)
    cv.shade_left(BODY, SHADE, 0.5)
    cv.outline()
    return cv.mirrored()


def side(frame):
    """Side on, facing left (the game mirrors it for right)."""
    cv = Canvas()
    a, up = pose(frame)
    stride = 7 if a else -7
    tail = [(38, 72), (47, 82), (53, 97), (51, 110), (55, 116)]
    cv.line(tail, 2.4, 0.7, SHADE)
    for k, (st, col) in enumerate(((-stride, SHADE), (stride, BODY))):  # far leg, then near
        hip = (33, 74)
        knee = (28 - st * 0.6, 97)
        ankle = (35 - st * 0.3, 117 - (4 if up and (k == 0) == a else 0))
        toe_y = ankle[1] + 10
        cv.line([hip, knee], 4.2 if k else 3.6, 3.0, col)
        cv.line([knee, ankle], 2.8, 2.0, col)
        cv.poly([(ankle[0] - 2, ankle[1]), (ankle[0] + 2, ankle[1]),
                 (ankle[0] + 1, toe_y), (ankle[0] - 7, toe_y)], DARK)
    swing = arm_swing(frame)                              # the far arm forward (1) or back

    def arm(sw, col, edge=False):
        shoulder = (32, 41)
        elbow = (36 + sw * 2.0, 56)
        wrist = (20 - sw * 3.5, 64 + sw * 1.5)
        mid = (28 - sw * 2.5, 62 + sw)
        for c, g in (((DARK, 0.9),) if edge else ()) + ((col, 0.0),):
            cv.curve([shoulder, (35 + sw * 1.5, 48), elbow], 3.4 + g, 2.6 + g, c)
            cv.curve([elbow, mid, wrist], 2.6 + g, 1.8 + g, c)
        return wrist

    w = arm(swing, SHADE)                                 # the far arm (behind)
    claw(cv, w[0], w[1], -1, col=SHADE)
    cv.line([(31, 29), (30, 38)], 3.0, 3.8, SHADE)      # the neck
    cv.ellipse(31.5, 49, 8.5, 12, BODY)                   # the ribcage, deep
    cv.ellipse(31.0, 49, 9.0, 9.0, BODY)
    cv.ellipse(32.5, 62, 6.0, 8.0, BODY)                  # the waist
    cv.ellipse(33.5, 72, 7.5, 5.0, BODY)                  # the pelvis
    for y0 in (42, 45.5, 49, 52.5, 56):                   # ribs, side on: curving down and forward
        cv.curve([(36, y0 - 1), (31, y0 + 0.5), (25.5, y0 + 3)], 0.5, 0.4, DARK)
    for y in range(37, 70, 5):                            # spines down its back
        cv.line([(39.5 + (1 if 44 < y < 60 else 0), y + 3), (44, y)], 1.2, 0.4, HORN)
    w = arm(-swing, BODY, edge=True)                      # the near arm, edged
    cv.disc(36 - swing * 2.0 + 0.5, 56, 1.8, SHADE)       # its elbow
    claw(cv, w[0], w[1], -1, fwd=0)
    for k, dx in enumerate((3, 0)):                       # its horns, swept back
        cv.line([(31 + dx, 13), (39 + dx, 9), (46 + dx, 4), (50 + dx, 0)], 3.0, 0.6,
                DARK if k == 0 else HORN)
        cv.put(50 + dx, 0, TIP)
    cv.ellipse(30, 21, 10, 10, BODY)                      # the locust head, its
    cv.poly([(18, 20), (27, 16), (31, 34), (22, 35)], BODY)   # face sloping down
    cv.ellipse(25, 20, 3.4, 5, EYE)                       # its eye
    cv.line([(19, 25), (24, 34)], 0.8, 0.6, SHADE)       # the face's edge
    cv.poly([(21, 33), (25, 33), (25, 36), (22, 36)], MAW)    # the mouth
    cv.line([(22, 35), (20, 39)], 1.0, 0.5, DARK)        # a mandible
    cv.shade_left(BODY, SHADE, 0.0)
    for row in cv.px:                                     # its back in shadow
        xs = [x for x, v in enumerate(row) if v == BODY]
        for x in xs[-max(1, len(xs) // 4):] if xs else []:
            row[x] = SHADE
    cv.outline()
    return cv


def rows(cv):
    return ["".join(sf.PIXEL_CHARS[v] for v in r) for r in cv.px]


def devil_figure():
    """The devil's figure data (sprites/devil.json's)."""
    make = {"walk_front": front, "walk_side": side, "walk_rear": rear}
    anims = {a: {"frames": [{"lods": [{"min_z": 0, "rows": rows(make[a](f))}]}
                            for f in range(sf.DEVIL_FRAMES_EACH)]}
             for a, _ in sf.DEVIL_ANIMS}
    return {"name": sf.DEVIL, "height": sf.DEVIL_H, "anims": anims}


if __name__ == "__main__":                 # a look at it: python tools/devilart.py
    d = devil_figure()
    for a in d["anims"]:
        print(a)
        fr = d["anims"][a]["frames"]
        for y in range(0, H, 2):
            print("  ".join(fr[f]["lods"][0]["rows"][y] for f in range(len(fr))))
