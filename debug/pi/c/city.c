/* The city's maths (city.py, which follows city.asm step by step; see its notes): from the camera and the map's
 * rows in view, every building face that shows, back to front, clipped to the view and projected to the screen,
 * and the street cells with figures, in draw_cells' order; and the street dots.  Double precision, as Python's
 * floats, so with the Z80's trig (--z80-trig) the list is byte for byte city.py's.  With the Pi's own trig (the
 * default) the heading and pitch keep their fractions and the camera its fraction of a world unit. */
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
#define FIG_MARGIN 2                     /* a figure cell with no record found: this many cells round it, */
#define FIG_TOP 2048                     /*   up to this far above the camera (flying ghosts, the devil) */
#define FIG_PX 2                         /* a figure's rectangle: this many pixels more each side */
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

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

void view_init(View *v, const Header *h, int own_trig)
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
    v->uy = h->cam_y;
    if (own_trig) {
        v->ux = (h->cam_x & 0xFFFFFF) / 256.0;
        v->uz = (h->cam_z & 0xFFFFFF) / 256.0;
        double yaw = (h->yaw + h->yaw_frac / 256.0) * 2 * M_PI / 256;
        double pitch = (h->pitch + h->pitch_frac / 256.0) * 2 * M_PI / 256;
        v->sy = sin(yaw);
        v->cyw = cos(yaw);
        v->sp = sin(pitch);
        v->cp = cos(pitch);
        v->pitched = h->pitch != 0 || h->pitch_frac != 0;
        double hz = v->cy + 128 * tan(pitch);  /* (as gentables.py's hztab) */
        v->horizon = hz < 0 ? 0 : hz > v->view_h ? v->view_h : (int)(hz + 0.5);
    } else {
        v->ux = (int)(h->cam_x >> 8 & 0xFFFF);
        v->uz = (int)(h->cam_z >> 8 & 0xFFFF);
        v->sy = h->sin_y / 256.0;
        v->cyw = h->cos_y / 256.0;
        v->sp = h->sin_p / 256.0;
        v->cp = h->cos_p / 256.0;
        v->pitched = h->pitch != 0;
        v->horizon = h->horizon;
    }
    v->cull_c = v->cp - fabs(v->sp) / 2;
}

static void yaw_space(const View *v, double dx, double dz, double *X, double *Z1)
{
    *X = dx * v->cyw - dz * v->sy;
    *Z1 = dx * v->sy + dz * v->cyw;
}

static P3 camera_space_d(const View *v, double x, double y, double z)
{
    double X, Z1, dy = y - v->uy;
    yaw_space(v, x - v->ux, z - v->uz, &X, &Z1);
    P3 p = {X, dy * v->cp - Z1 * v->sp, dy * v->sp + Z1 * v->cp};
    return p;
}

static P3 camera_space(const View *v, int x, int y, int z)
{
    return camera_space_d(v, x, y, z);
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
    yaw_space(v, (i * CELL + 128) - v->ux, (j * CELL + 128) - v->uz, &X, &Z1);
    if (v->pitched)
        return Z1 + WALK_R < 0;
    return fabs(X) - Z1 >= WALK_R;
}

static int bld_out(const View *v, int i, int j)
{
    double X, Z1;
    yaw_space(v, (i * CELL + 128) - v->ux, (j * CELL + 128) - v->uz, &X, &Z1);
    return fabs(X) * (v->pitched ? v->cull_c : 1) - Z1 - BLD_R >= 0;
}

static int cur_ord;                     /* the cell being done: its place in draw_cells' order */

static Entry *add(Frame *f)
{
    if (f->n >= f->cap) {
        f->full = 1;
        return NULL;
    }
    f->e[f->n].ord = (uint16_t)cur_ord;
    f->e[f->n].id = (uint16_t)f->n;
    return &f->e[f->n++];
}

static void emit(Frame *f, int col, int roof, const uint8_t (*pts)[2], int n)
{
    Entry *e = add(f);
    if (!e)
        return;
    e->kind = E_POLY;
    e->col = (uint8_t)col;
    e->roof = (uint8_t)roof;
    e->n = (uint8_t)(n > MAXV ? MAXV : n);
    int x0 = 255, x1 = 0, y0 = 255, y1 = 0;
    for (int k = 0; k < e->n; k++) {
        e->pts[k][0] = pts[k][0];
        e->pts[k][1] = pts[k][1];
        if (pts[k][0] < x0) x0 = pts[k][0];
        if (pts[k][0] > x1) x1 = pts[k][0];
        if (pts[k][1] < y0) y0 = pts[k][1];
        if (pts[k][1] > y1) y1 = pts[k][1];
    }
    if (n > MAXV)
        e->n = (uint8_t)n;               /* (too many: told by encode) */
    e->x0 = (uint8_t)x0;
    e->x1 = (uint8_t)x1;
    e->y0 = (uint8_t)y0;
    e->y1 = (uint8_t)y1;
    f->polys++;
}

/* The screen rectangle of the box xa..xb, ya..yb, za..zb, into (lo, hi) as (x0, y0, x1, y1), widened; the
 * whole view if any of it is behind the near plane */
static void box_rect(const View *v, double xa, double xb, double ya, double yb, double za, double zb, int *r)
{
    double xs[2] = {xa, xb}, ys[2] = {ya, yb}, zs[2] = {za, zb};
    for (int k = 0; k < 8; k++) {
        P3 p = camera_space_d(v, xs[k & 1], ys[k >> 2], zs[k >> 1 & 1]);
        if (p.Z < v->nr) {
            r[0] = 0;
            r[1] = 0;
            r[2] = SCREEN_W - 1;
            r[3] = v->view_h - 1;
            return;
        }
        int x = 128 + scaled(p.X, p.Z), y = v->cy - scaled(p.Y, p.Z);
        if (x - FIG_PX < r[0]) r[0] = x - FIG_PX;
        if (y - FIG_PX < r[1]) r[1] = y - FIG_PX;
        if (x + FIG_PX > r[2]) r[2] = x + FIG_PX;
        if (y + FIG_PX > r[3]) r[3] = y + FIG_PX;
    }
}

/* A figure cell's rectangle on the screen at most: its figures' boxes (where they are, their height and width),
 * or with none found the box FIG_MARGIN cells round it, from the ground to FIG_TOP above the camera */
static void fig_rect(const View *v, const City *c, int i, int j, Entry *e)
{
    int r[4] = {100000, 100000, -100000, -100000}, found = 0;
    int cell = j * v->grid + i;
    for (int k = 0; k < c->nfigs; k++) {
        const Fig *f = &c->figs[k];
        if (f->cell != cell)
            continue;
        box_rect(v, f->x - f->hw, f->x + f->hw, f->y, f->y + f->h, f->z - f->hw, f->z + f->hw, r);
        found = 1;
    }
    if (!found)
        box_rect(v, (i - FIG_MARGIN) * CELL, (i + 1 + FIG_MARGIN) * CELL, 0, (v->uy > 0 ? v->uy : 0) + FIG_TOP,
                 (j - FIG_MARGIN) * CELL, (j + 1 + FIG_MARGIN) * CELL, r);
    e->x0 = (uint8_t)clampi(r[0], 0, SCREEN_W - 1);
    e->y0 = (uint8_t)clampi(r[1], 0, v->view_h - 1);
    e->x1 = (uint8_t)clampi(r[2], 0, SCREEN_W - 1);
    e->y1 = (uint8_t)clampi(r[3], 0, v->view_h - 1);
}

static void building(const View *v, const City *c, int i, int j, int byte, Frame *o)
{
    if (bld_out(v, i, j))
        return;
    int g = v->grid;
    int h = c->htab[byte & 31];
    int wall = v->wall && (i == 0 || i == g - 1 || j == 0 || j == g - 1);
    if (wall)
        h = v->uy;
    int x0 = i * CELL, x1 = (i + 1) * CELL, z0 = j * CELL, z1 = (j + 1) * CELL;   /* (vs the camera: doubles) */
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
        double dx = (vis & 1) ? x0 - v->ux : v->ux - x1;
        double dz = (vis & 4) ? z0 - v->uz : v->uz - z1;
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
        emit(o, cols[f], f == 4, (const uint8_t (*)[2])pts, n);
    }
}

/* draw_row's order: c - r .. c - 1, then c + r down to c */
static int row_at(int c, int r, int k)
{
    return k < r ? c - r + k : c + r - (k - r);
}

void city_frame(const View *v, const City *c, Frame *o)
{
    o->n = o->full = o->polys = 0;
    int r = v->r, n = 2 * r + 1;
    for (int kj = 0; kj < n; kj++) {
        int j = row_at(v->cz, r, kj);
        for (int ki = 0; ki < n; ki++) {
            int i = row_at(v->cx, r, ki);
            cur_ord = kj * n + ki;
            int byte = code_at(c, i, j);
            if (byte < 0)
                continue;                /* off the map */
            if (i != v->cx && walk_out(v, i, j))
                continue;
            int code = byte & CELL_CODE;
            if (code == v->vd)
                continue;                /* out of bounds: never drawn, nor its figures */
            if (code)
                building(v, c, i, j, byte, o);
            if (byte & (CELL_ZOMBIE | CELL_HUMAN)) {
                Entry *e = add(o);
                if (e) {
                    e->kind = E_FIG;
                    e->idx = (uint16_t)(j * v->grid + i);
                    fig_rect(v, c, i, j, e);
                }
            }
        }
    }
}

/* draw_dots: a corner (i, j) has cells (i-1, j-1), (i, j-1) above and (i-1, j), (i, j) below; it's drawn if all
 * four are open (a road, out of bounds or off the map; a building or the base cell touching it always covers it)
 * and the ground point is in view: |X| c < Z1 (c = cull_c pitched, 1 level), then no outcode */
static int open_cell(const City *c, int i, int j)
{
    int b = code_at(c, i, j);
    if (b < 0)
        return 1;
    int code = b & CELL_CODE;
    return code == 0 || code == c->v->vd;
}

int city_dots_list(const View *v, const City *c, int dot_r, uint8_t (*pts)[2], int max)
{
    int g = v->grid, n = 0;
    for (int j = v->cz - dot_r; j <= v->cz + dot_r + 1; j++) {
        if (j < 0 || j > g)
            continue;
        for (int i = v->cx - dot_r; i <= v->cx + dot_r + 1; i++) {
            if (i < 0 || i > g)
                continue;
            if (!open_cell(c, i - 1, j - 1) || !open_cell(c, i, j - 1) || !open_cell(c, i - 1, j) ||
                !open_cell(c, i, j))
                continue;
            double X, Z1;
            yaw_space(v, i * CELL - v->ux, j * CELL - v->uz, &X, &Z1);
            if (fabs(X) * (v->pitched ? v->cull_c : 1) - Z1 >= 0)
                continue;
            P3 p = camera_space(v, i * CELL, 0, j * CELL);
            if (outcode(v, p))
                continue;
            if (n < max)
                project(v, p, 0, pts[n++]);
        }
    }
    return n;
}

void city_dots(const View *v, const City *c, int dot_r, int col, uint8_t *buf)
{
    static uint8_t pts[4096][2];
    int n = city_dots_list(v, c, dot_r, pts, 4096);
    for (int k = 0; k < n; k++)
        buf[pts[k][1] * 256 + pts[k][0]] = (uint8_t)col;
}

void city_figs(const View *v, const City *c, const uint8_t *marks, Frame *o)
{
    o->n = o->full = o->polys = 0;
    int r = v->r, n = 2 * r + 1, g = v->grid;
    for (int kj = 0; kj < n; kj++) {
        int j = row_at(v->cz, r, kj);
        for (int ki = 0; ki < n; ki++) {
            int i = row_at(v->cx, r, ki);
            cur_ord = kj * n + ki;
            int byte = code_at(c, i, j);
            if (byte < 0)
                continue;
            if (i != v->cx && walk_out(v, i, j))
                continue;
            if ((byte & CELL_CODE) == v->vd)
                continue;
            if (!marks[j * g + i])
                continue;
            Entry *e = add(o);
            if (e) {
                e->kind = E_FIG;
                e->idx = (uint16_t)(j * g + i);
                fig_rect(v, c, i, j, e);
            }
        }
    }
}

void merge_figs(const Frame *b, const Frame *figs, Frame *out)
{
    out->n = out->full = 0;
    out->polys = b->polys;
    int i = 0, k = 0;
    while (i < b->n || k < figs->n) {
        const Entry *e;
        if (k >= figs->n || (i < b->n && b->e[i].ord <= figs->e[k].ord))
            e = &b->e[i++];              /* (a cell's building before its figures) */
        else
            e = &figs->e[k++];
        if (out->n >= out->cap) {
            out->full = 1;
            return;
        }
        out->e[out->n++] = *e;
    }
    out->full = b->full || figs->full;
}
