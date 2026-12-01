"""The city's maths, as city.asm does it, in floating point: from the camera and the city map, every building face that
shows, back to front, clipped to the view and projected to the screen, with the street cells whose figures the Z80
draws in their place in the order.

It follows city.asm step by step, so the Z80 fills what it would have drawn itself:
  * the order: draw_cells / draw_row, rows from the far edges inwards, the camera's row last, and in each row the
    columns the same way; a cell whose centre is surely out of view (WALK_TRY) is skipped, but the camera's column
    never is;
  * a building (draw_bld): out if the circle round it is wholly outside the view's sides; it fills its cell, its height from htab (the perimeter wall's, with SKY_IS_WALL, the
    camera's height); the faces turned to the camera, less a side against a neighbour as tall or taller (nb_cover);
    the shading (the roof SHADE_ROOF, of two sides the one seen more squarely SHADE_FACE, the other SHADE_DARK; the
    wall every side SHADE_FACE); the faces in the order -X, +X, -Z, +Z, roof;
  * a face (draw_face): the outcodes (near Z < NEAR, left X < -Z, right X > Z, top Y > Z/2, bottom Y < -Z/2); wholly
    outside one plane, nothing; else clipped against the planes it crosses (Sutherland-Hodgman), each new corner put
    exactly on its plane, and projected: x = 128 + 128 X / Z, y = VIEW_CY - 128 Y / Z, rounded and kept on screen;
    a corner on a side plane goes exactly on that edge of the screen.

The camera is the Z80's: its position's whole world units (as city.asm uses cam_x + 1) and its own S7.8 sines and
cosines (setup_frame), so the two can only differ by the Z80's fixed point rounding.
"""
from . import mailbox as mb

CELL_CODE = 0x1F
CELL_HUMAN = 0x40
CELL_ZOMBIE = 0x80
SHADE_DARK, SHADE_FACE, SHADE_ROOF = 0, 1, 2
CELL = 256                  # world units a cell (BLD_SIZE: a building fills its cell)
WALK_R = 320                # WALK_TRY's margin
BLD_R = 256                 # draw_bld's cull radius
SCREEN_W = 256

# a face's corners: index = x + 2 z + 4 top (x, z: 0 the cell's low edge, 1 its high), city.asm's face_nx .. face_top
FACES = ((0, 2, 6, 4), (1, 3, 7, 5), (0, 1, 5, 4), (2, 3, 7, 6), (4, 5, 7, 6))
PLANES = (1, 2, 4, 8, 16)   # near, left, right, top, bottom: the outcode bits
class View:
    """The frame's camera and constants, from the mailbox header"""

    def __init__(self, h):
        self.grid, self.view_h, self.cy, self.near, self.void = h.grid, h.view_h, h.view_cy, h.near, h.void
        self.wall = bool(h.flags & mb.FLAG_WALL)
        self.r = h.view_r
        self.cx, self.cz = h.cam_x >> 16, h.cam_z >> 16             # the camera's cell
        self.ux, self.uz = h.cam_x >> 8 & 0xFFFF, h.cam_z >> 8 & 0xFFFF   # its whole world units (cam_x + 1)
        self.uy = h.cam_y
        self.pitched = h.pitch != 0
        self.sy, self.cyw, self.sp, self.cp = h.sin_y / 256, h.cos_y / 256, h.sin_p / 256, h.cos_p / 256
        self.cull_c = self.cp - abs(self.sp) / 2    # draw_bld's: a visible point has |X| c <= Z1 (1.0 level)

    def yaw_space(self, dx, dz):
        """(X, Z1): the offset (dx, dz) turned to the heading (rot_yaw)"""
        return dx * self.cyw - dz * self.sy, dx * self.sy + dz * self.cyw

    def camera_space(self, x, y, z):
        """a world point -> (X, Y, Z), camera space"""
        dx, dy, dz = x - self.ux, y - self.uy, z - self.uz
        X, Z1 = self.yaw_space(dx, dz)
        return X, dy * self.cp - Z1 * self.sp, dy * self.sp + Z1 * self.cp

    def outcode(self, p):
        X, Y, Z = p
        oc = 1 if Z < self.near else 0
        if X < -Z:
            oc |= 2
        if X > Z:
            oc |= 4
        if Y > Z / 2:
            oc |= 8
        if Y < -Z / 2:
            oc |= 16
        return oc

    def dist(self, p, plane):
        """the distance inside a plane (>= 0 inside: plane_dist)"""
        X, Y, Z = p
        if plane == 1:
            return Z - self.near
        if plane == 2:
            return Z + X
        if plane == 4:
            return Z - X
        if plane == 8:
            return Z / 2 - Y
        return Z / 2 + Y

    def project(self, p, on=0):
        """(x, y) on the screen; on: the plane the point was clipped onto (it goes exactly on that edge)"""
        X, Y, Z = p
        x = 128 + int(abs(X) * 128 / Z + 0.5) * (1 if X >= 0 else -1)
        y = self.cy - int(abs(Y) * 128 / Z + 0.5) * (1 if Y >= 0 else -1)
        x = 0 if on == 2 else SCREEN_W - 1 if on == 4 else min(SCREEN_W - 1, max(0, x))
        y = 0 if on == 8 else self.view_h - 1 if on == 16 else min(self.view_h - 1, max(0, y))
        return x, y


def clip(view, poly, planes):
    """Sutherland-Hodgman: poly = [(point, plane it's on or 0)], clipped against each plane in planes (bits)"""
    for plane in PLANES:
        if not planes & plane:
            continue
        out = []
        n = len(poly)
        s, sd = poly[-1], view.dist(poly[-1][0], plane)
        for k in range(n):
            e = poly[k]
            ed = view.dist(e[0], plane)
            if (ed >= 0) != (sd >= 0):
                t = sd / (sd - ed)
                X, Y, Z = (a + (b - a) * t for a, b in zip(s[0], e[0]))
                if plane == 1:          # snapped exactly onto the plane (clip_isect)
                    Z = view.near
                elif plane == 2:
                    X = -Z
                elif plane == 4:
                    X = Z
                elif plane == 8:
                    Y = Z / 2
                else:
                    Y = -Z / 2
                out.append(((X, Y, Z), plane))
            if ed >= 0:
                out.append(e)
            s, sd = e, ed
        poly = out
        if len(poly) < 3:
            return []
    return poly


class City:
    """The rows of the map the frame needs. rows: {j: (map bytes, colour bytes)}, htab: the 32 heights"""

    def __init__(self, view, rows, htab):
        self.view, self.rows, self.htab = view, rows, htab

    def code(self, i, j):
        g = self.view.grid
        if not (0 <= i < g and 0 <= j < g) or j not in self.rows:
            return None
        return self.rows[j][0][i]

    def height(self, byte):
        return self.htab[byte & 31]

    def covered(self, i, j, h):
        """nb_cover: a building at (i, j) at least h tall"""
        b = self.code(i, j)
        return b is not None and b & CELL_CODE and self.height(b) >= h


def cells(view):
    """(i, j, try it whatever WALK_TRY says) in draw_cells' order"""
    def row_order(c, r):
        return list(range(c - r, c)) + list(range(c + r, c - 1, -1))
    for j in row_order(view.cz, view.r):
        for i in row_order(view.cx, view.r):
            yield i, j, i == view.cx


def walk_out(view, i, j):
    """WALK_TRY: the cell's centre surely out of view"""
    X, Z1 = view.yaw_space(i * CELL + 128 - view.ux, j * CELL + 128 - view.uz)
    if view.pitched:
        return Z1 + WALK_R < 0
    return abs(X) - Z1 >= WALK_R


def bld_out(view, i, j):
    """draw_bld's first test: the circle of radius BLD_R round the cell's centre wholly outside the view's sides.
    Not only quicker: where a face only touches the view at a corner exactly on a side plane (looking straight along
    the grid) this is what leaves it out, as on the Z80."""
    X, Z1 = view.yaw_space(i * CELL + 128 - view.ux, j * CELL + 128 - view.uz)
    return abs(X) * (view.cull_c if view.pitched else 1) - Z1 - BLD_R >= 0


def building(view, city, i, j, byte, emit):
    """draw_bld: the building's faces that show, through emit(colour, [(x, y)...])"""
    if bld_out(view, i, j):
        return
    g = view.grid
    h = city.height(byte)
    wall = view.wall and (i in (0, g - 1) or j in (0, g - 1))
    if wall:
        h = view.uy
    x0, x1, z0, z1 = i * CELL, (i + 1) * CELL, j * CELL, (j + 1) * CELL
    vis = 0
    if view.ux < x0:
        vis |= 1
    if x1 < view.ux:
        vis |= 2
    if view.uz < z0:
        vis |= 4
    if z1 < view.uz:
        vis |= 8
    if h < view.uy:
        vis |= 16
    for bit, (ni, nj) in ((1, (i - 1, j)), (2, (i + 1, j)), (4, (i, j - 1)), (8, (i, j + 1))):
        if vis & bit and city.covered(ni, nj, h):
            vis &= ~bit
    if not vis:
        return
    base = city.rows[j][1][i] & 0xFC
    col_x = col_z = base | SHADE_FACE
    if vis & 3 and vis & 12:            # an X and a Z side: the one seen less squarely darker
        dx = x0 - view.ux if vis & 1 else view.ux - x1
        dz = z0 - view.uz if vis & 4 else view.uz - z1
        if dz < dx:
            col_z = base
        else:
            col_x = base
    if wall:
        col_x = col_z = base | SHADE_FACE
    cols = (col_x, col_x, col_z, col_z, base | SHADE_ROOF)
    corners = [view.camera_space((x0, x1)[k & 1], (0, h)[k >> 2], (z0, z1)[k >> 1 & 1]) for k in range(8)]
    ocs = [view.outcode(p) for p in corners]
    for f, face in enumerate(FACES):
        if not vis & 1 << f:
            continue
        a, o = 0xFF, 0
        for k in face:
            a &= ocs[k]
            o |= ocs[k]
        if a:
            continue                    # wholly outside one plane
        if not o:
            pts = [view.project(corners[k]) for k in face]
        else:
            poly = clip(view, [(corners[k], 0) for k in face], o)
            if len(poly) < 3:
                continue
            pts = [view.project(p, on) for p, on in poly]
        emit(cols[f], pts)


def frame(view, city):
    """the frame's list: ("poly", colour, [(x, y)...]) and ("fig", map index), back to front"""
    out = []

    def emit(col, pts):
        out.append(("poly", col, pts))
    for i, j, always in cells(view):
        byte = city.code(i, j)
        if byte is None:
            continue                    # off the map (draw_row, try_cell)
        if not always and walk_out(view, i, j):
            continue
        code = byte & CELL_CODE
        if code == view.void:
            continue                    # out of bounds: never drawn, nor its figures
        if code:
            building(view, city, i, j, byte, emit)
        if byte & (CELL_ZOMBIE | CELL_HUMAN):
            out.append(("fig", j * view.grid + i))
    return out


def encode(entries):
    """the list as the Z80 reads it (piaccel.asm), its end mark included"""
    b = bytearray()
    for e in entries:
        if e[0] == "poly":
            _, col, pts = e
            if not 1 <= len(pts) <= 15:
                raise ValueError(f"a polygon of {len(pts)} corners")
            b.append(len(pts))
            b.append(col)
            for x, y in pts:
                b += bytes((x, y))
        else:
            b += bytes((mb.LIST_FIG, e[1] & 255, e[1] >> 8))
    b.append(mb.LIST_END)
    return bytes(b)
