/* The city's maths (city.py, which follows city.asm step by step; see its notes): from the camera and the map's
 * rows in view, every building face that shows, back to front, clipped to the view and projected to the screen,
 * and the street cells with figures, in draw_cells' order.  Double precision, as Python's floats, so the list is
 * byte for byte city.py's. */
#include <math.h>
#include <string.h>

#include "piaccel.h"

#define CELL_CODE 0x1F
#define CELL_HUMAN 0x40
#define CELL_ZOMBIE 0x80
#define SHADE_FACE 1
#define SHADE_ROOF 2
#define CELL 256                         /* world units a cell */
#define WALK_R 320                       /* WALK_TRY's margin */
#define BLD_R 256                        /* draw_bld's cull radius */
#define SCREEN_W 256
#define MAXV 16                          /* a clipped face's corners: 4 + one a plane at most */

/* a face's corners: index = x + 2 z + 4 top; faces -X, +X, -Z, +Z, roof */
static const int FACES[5][4] = {{0, 2, 6, 4}, {1, 3, 7, 5}, {0, 1, 5, 4}, {2, 3, 7, 6}, {4, 5, 7, 6}};
static const int PLANES[5] = {1, 2, 4, 8, 16};   /* near, left, right, top, bottom */

typedef struct {
    double X, Y, Z;
} P3;

typedef struct {
    P3 p;
    int on;                              /* the plane it was clipped onto, or 0 */
} V;

void view_init(View *v, const Header *h)
{
    v->grid = h->grid;
    v->view_h = h->view_h;
    v->cy = h->view_cy;
    v->nr = h->nr;
    v->vd = h->vd;
    v->wall = (h->flags & FLAG_WALL) != 0;
    v->r = h->view_r;
    v->cx = (int)(h->cam_x >> 16);
    v->cz = (int)(h->cam_z >> 16);
    v->ux = (int)(h->cam_x >> 8 & 0xFFFF);
    v->uz = (int)(h->cam_z >> 8 & 0xFFFF);
    v->uy = h->cam_y;
    v->pitched = h->pitch != 0;
    v->sy = h->sin_y / 256.0;
    v->cyw = h->cos_y / 256.0;
    v->sp = h->sin_p / 256.0;
    v->cp = h->cos_p / 256.0;
    v->cull_c = v->cp - fabs(v->sp) / 2;
}

static void yaw_space(const View *v, int dx, int dz, double *X, double *Z1)
{
    *X = (double)dx * v->cyw - (double)dz * v->sy;
    *Z1 = (double)dx * v->sy + (double)dz * v->cyw;
}

static P3 camera_space(const View *v, int x, int y, int z)
{
    double X, Z1;
    int dy = y - v->uy;
    yaw_space(v, x - v->ux, z - v->uz, &X, &Z1);
    P3 p = {X, (double)dy * v->cp - Z1 * v->sp, (double)dy * v->sp + Z1 * v->cp};
    return p;
}

static int outcode(const View *v, P3 p)
{
    int oc = p.Z < v->nr ? 1 : 0;
    if (p.X < -p.Z)
        oc |= 2;
    if (p.X > p.Z)
        oc |= 4;
    if (p.Y > p.Z / 2)
        oc |= 8;
    if (p.Y < -p.Z / 2)
        oc |= 16;
    return oc;
}

static double dist(const View *v, P3 p, int plane)
{
    switch (plane) {
    case 1: return p.Z - v->nr;
    case 2: return p.Z + p.X;
    case 4: return p.Z - p.X;
    case 8: return p.Z / 2 - p.Y;
    default: return p.Z / 2 + p.Y;
    }
}

static int clampi(int a, int lo, int hi)
{
    return a < lo ? lo : a > hi ? hi : a;
}

/* int(abs(a) * 128 / Z + 0.5) with a's sign, as city.py's project (kept in range before the conversion) */
static int scaled(double a, double Z)
{
    double m = fabs(a) * 128 / Z + 0.5;
    if (m > 1e6)
        m = 1e6;
    int k = (int)m;
    return a >= 0 ? k : -k;
}

static void project(const View *v, P3 p, int on, uint8_t *xy)
{
    int x = 128 + scaled(p.X, p.Z);
    int y = v->cy - scaled(p.Y, p.Z);
    x = on == 2 ? 0 : on == 4 ? SCREEN_W - 1 : clampi(x, 0, SCREEN_W - 1);
    y = on == 8 ? 0 : on == 16 ? v->view_h - 1 : clampi(y, 0, v->view_h - 1);
    xy[0] = (uint8_t)x;
    xy[1] = (uint8_t)y;
}

/* Sutherland-Hodgman against each plane in planes; poly[] in place, returns its corners (0: nothing left) */
static int clip(const View *v, V *poly, int n, int planes)
{
    V out[MAXV];
    for (int q = 0; q < 5; q++) {
        int plane = PLANES[q];
        if (!(planes & plane))
            continue;
        int m = 0;
        V s = poly[n - 1];
        double sd = dist(v, s.p, plane);
        for (int k = 0; k < n; k++) {
            V e = poly[k];
            double ed = dist(v, e.p, plane);
            if ((ed >= 0) != (sd >= 0)) {
                double t = sd / (sd - ed);
                P3 r = {s.p.X + (e.p.X - s.p.X) * t, s.p.Y + (e.p.Y - s.p.Y) * t, s.p.Z + (e.p.Z - s.p.Z) * t};
                switch (plane) {          /* snapped exactly onto the plane (clip_isect) */
                case 1: r.Z = v->nr; break;
                case 2: r.X = -r.Z; break;
                case 4: r.X = r.Z; break;
                case 8: r.Y = r.Z / 2; break;
                default: r.Y = -r.Z / 2; break;
                }
                if (m < MAXV) {
                    out[m].p = r;
                    out[m].on = plane;
                    m++;
                }
            }
            if (ed >= 0 && m < MAXV)
                out[m++] = e;
            s = e;
            sd = ed;
        }
        memcpy(poly, out, m * sizeof(V));
        n = m;
        if (n < 3)
            return 0;
    }
    return n;
}

/* the map byte at (i, j), -1 off the map or outside the rows read */
static int code_at(const City *c, int i, int j)
{
    int g = c->v->grid;
    if (i < 0 || i >= g || j < 0 || j >= g || j < c->j0 || j > c->j1)
        return -1;
    return c->map[(j - c->j0) * g + i];
}

static int covered(const City *c, int i, int j, int h)
{
    int b = code_at(c, i, j);
    return b >= 0 && (b & CELL_CODE) && c->htab[b & 31] >= h;
}

static int walk_out(const View *v, int i, int j)
{
    double X, Z1;
    yaw_space(v, i * CELL + 128 - v->ux, j * CELL + 128 - v->uz, &X, &Z1);
    if (v->pitched)
        return Z1 + WALK_R < 0;
    return fabs(X) - Z1 >= WALK_R;
}

static int bld_out(const View *v, int i, int j)
{
    double X, Z1;
    yaw_space(v, i * CELL + 128 - v->ux, j * CELL + 128 - v->uz, &X, &Z1);
    return fabs(X) * (v->pitched ? v->cull_c : 1) - Z1 - BLD_R >= 0;
}

/* the list being written: into buf, its length len (past cap: still counted, so a full list is told) */
typedef struct {
    uint8_t *buf;
    size_t cap, len;
    int polys, bad;
} Out;

static void put(Out *o, uint8_t b)
{
    if (o->len < o->cap)
        o->buf[o->len] = b;
    o->len++;
}

static void emit(Out *o, int col, const uint8_t (*pts)[2], int n)
{
    if (n < 1 || n > 15) {
        o->bad = 1;
        return;
    }
    put(o, (uint8_t)n);
    put(o, (uint8_t)col);
    for (int k = 0; k < n; k++) {
        put(o, pts[k][0]);
        put(o, pts[k][1]);
    }
    o->polys++;
}

static void building(const View *v, const City *c, int i, int j, int byte, Out *o)
{
    if (bld_out(v, i, j))
        return;
    int g = v->grid;
    int h = c->htab[byte & 31];
    int wall = v->wall && (i == 0 || i == g - 1 || j == 0 || j == g - 1);
    if (wall)
        h = v->uy;
    int x0 = i * CELL, x1 = (i + 1) * CELL, z0 = j * CELL, z1 = (j + 1) * CELL;
    int vis = 0;
    if (v->ux < x0) vis |= 1;
    if (x1 < v->ux) vis |= 2;
    if (v->uz < z0) vis |= 4;
    if (z1 < v->uz) vis |= 8;
    if (h < v->uy) vis |= 16;
    static const int NB[4][3] = {{1, -1, 0}, {2, 1, 0}, {4, 0, -1}, {8, 0, 1}};
    for (int k = 0; k < 4; k++)
        if ((vis & NB[k][0]) && covered(c, i + NB[k][1], j + NB[k][2], h))
            vis &= ~NB[k][0];
    if (!vis)
        return;
    int base = c->col[(j - c->j0) * g + i] & 0xFC;
    int col_x = base | SHADE_FACE, col_z = base | SHADE_FACE;
    if ((vis & 3) && (vis & 12)) {       /* an X and a Z side: the one seen less squarely darker */
        int dx = (vis & 1) ? x0 - v->ux : v->ux - x1;
        int dz = (vis & 4) ? z0 - v->uz : v->uz - z1;
        if (dz < dx)
            col_z = base;
        else
            col_x = base;
    }
    if (wall)
        col_x = col_z = base | SHADE_FACE;
    int cols[5] = {col_x, col_x, col_z, col_z, base | SHADE_ROOF};
    P3 corners[8];
    int ocs[8];
    for (int k = 0; k < 8; k++) {
        corners[k] = camera_space(v, (k & 1) ? x1 : x0, (k >> 2) ? h : 0, (k >> 1 & 1) ? z1 : z0);
        ocs[k] = outcode(v, corners[k]);
    }
    for (int f = 0; f < 5; f++) {
        if (!(vis & 1 << f))
            continue;
        int a = 0xFF, oo = 0;
        for (int k = 0; k < 4; k++) {
            a &= ocs[FACES[f][k]];
            oo |= ocs[FACES[f][k]];
        }
        if (a)
            continue;                    /* wholly outside one plane */
        uint8_t pts[MAXV][2];
        int n;
        if (!oo) {
            n = 4;
            for (int k = 0; k < 4; k++)
                project(v, corners[FACES[f][k]], 0, pts[k]);
        } else {
            V poly[MAXV];
            for (int k = 0; k < 4; k++) {
                poly[k].p = corners[FACES[f][k]];
                poly[k].on = 0;
            }
            n = clip(v, poly, 4, oo);
            if (n < 3)
                continue;
            for (int k = 0; k < n; k++)
                project(v, poly[k].p, poly[k].on, pts[k]);
        }
        emit(o, cols[f], (const uint8_t (*)[2])pts, n);
    }
}

/* draw_row's order: c - r .. c - 1, then c + r down to c */
static int row_at(int c, int r, int k)
{
    return k < r ? c - r + k : c + r - (k - r);
}

int city_frame(const View *v, const City *c, uint8_t *out, size_t cap, int *polys)
{
    Out o = {out, cap, 0, 0, 0};
    int r = v->r, n = 2 * r + 1;
    for (int kj = 0; kj < n; kj++) {
        int j = row_at(v->cz, r, kj);
        for (int ki = 0; ki < n; ki++) {
            int i = row_at(v->cx, r, ki);
            int byte = code_at(c, i, j);
            if (byte < 0)
                continue;                /* off the map */
            if (i != v->cx && walk_out(v, i, j))
                continue;
            int code = byte & CELL_CODE;
            if (code == v->vd)
                continue;                /* out of bounds: never drawn, nor its figures */
            if (code)
                building(v, c, i, j, byte, &o);
            if (byte & (CELL_ZOMBIE | CELL_HUMAN)) {
                int idx = j * v->grid + i;
                put(&o, LIST_FIG);
                put(&o, idx & 255);
                put(&o, idx >> 8 & 255);
            }
        }
    }
    put(&o, LIST_END);
    *polys = o.polys;
    if (o.bad)
        return -2;
    if (o.len > cap)
        return -1;
    return (int)o.len;
}
