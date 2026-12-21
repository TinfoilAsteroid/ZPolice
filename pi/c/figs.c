/* The figures, rounds and particles the Z80 packed (pi_pack.asm, at MB_FIGS), placed on the screen: the Z80 only draws
 * them (pi_draw.asm).  Each follows the Z80's own routine, which still runs when there's no Pi: the figures fig_draw,
 * fig_size, zfig_sel and gfig_sel (zombie.asm) and hum_sel (human.asm); the rounds draw_bullets, draw_rocket and
 * draw_fireball, the particles draw_particles (city2.asm).  Their places are worked out in floating point, from the
 * camera's fraction and the Pi's own trig, so they move with the buildings. */
#include <stdlib.h>
#include <string.h>

#include "piaccel.h"

#define ZT_GHOUL 2                       /* the types (zombie.asm): 0 a zombie, 1 a fast one */
#define ZT_LICH 3
#define ZT_GHOST 4
#define ZT_BANSHEE 5
#define ZT_DEVIL 6
#define HUM_WAVING 5
#define DEVIL_H 597
#define MIN_H 3                          /* GFX_MIN_H: not drawn smaller */
#define LICH_Z 27                        /* (nearer: over 255 rows) */
#define PART_NEAR3 160                   /* particles nearer: 3 x 3 pixels, */
#define PART_NEAR2 448                   /*   2 x 2 */
enum { A_ZOMBIE, A_FAST, A_GHOUL, A_LICH, A_GHOST, A_BANSHEE, A_STAND, A_WAVE, A_RUN };   /* Header.anims */

static int w16(const uint8_t *p)
{
    return p[0] | p[1] << 8;
}

static int s16(const uint8_t *p)
{
    int v = w16(p);
    return v & 0x8000 ? v - 0x10000 : v;
}

static int clampi(int a, int lo, int hi)
{
    return a < lo ? lo : a > hi ? hi : a;
}

static int fmul(int a, int f)            /* a * f / 256 towards 0, as the Z80's */
{
    int m = abs(a) * abs(f) >> 8;
    return (a < 0) != (f < 0) ? -m : m;
}

/* a walker's way (0 +z, 1 +x, 2 -z, 3 -x) as seen: 0 front, 1 side, 2 rear; 0x80: mirrored (face_tab) */
static int facing(int way, int yaw)
{
    static const uint8_t tab[4] = {2, 1 | 0x80, 0, 1};
    return tab[(way * 64 - yaw + 32) >> 6 & 3];
}

/* its purpose (bit 7: mirrored) and frame */
static int choose(const Header *h, const uint8_t *r, int zanim, int hanim, int *frame)
{
    int type = r[1], f;
    if (type == PIF_HUMAN) {
        *frame = 0;
        if (r[7] == 0)
            return h->anims[A_STAND];
        if (r[7] == HUM_WAVING) {
            *frame = hanim >> 2;
            return h->anims[A_WAVE];
        }
        *frame = hanim >> 1;
        f = facing(r[7] - 1, h->yaw);
        return (h->anims[A_RUN] + (f & 3)) | (f & 0x80);
    }
    if (type >= ZT_GHOST) {              /* a flier: by its velocity across and along the view */
        int vx = s16(r + 12), vz = s16(r + 14), view = 0, mir = 0;
        int along = fmul(vx, h->sin_y) + fmul(vz, h->cos_y), across = fmul(vx, h->cos_y) - fmul(vz, h->sin_y);
        if (abs(along) < abs(across)) {
            view = 2;
            mir = across < 0 ? 0 : 0x80;
        } else if (along > 0) {
            view = 1;
        }
        *frame = zanim >> 2;
        return (h->anims[type == ZT_BANSHEE ? A_BANSHEE : A_GHOST] + view) | mir;
    }
    f = facing(r[7], h->yaw);
    *frame = r[9] ? 0 : type == ZT_GHOUL ? zanim : type & 1 ? zanim >> 1 : zanim >> 2;
    *frame = (*frame + r[8]) & 255;
    return (h->anims[type] + (f & 3)) | (f & 0x80);
}

static Entry *place(const View *v, const Header *h, const uint8_t *block, const uint8_t *r, Frame *o, Placed *p)
{
    int type = r[1], maxh = block[PIF_MAX_H], w16ths = block[PIF_MAX_H + 1];
    double x = w16(r + 3), z = w16(r + 5), y = s16(r + 10);
    Entry *e = &o->e[o->n];
    if (type == ZT_DEVIL) {
        int q[4] = {100000, 100000, -100000, -100000}, hw = DEVIL_H / 2 + 16;
        box_rect(v, x - hw, x + hw, y, y + DEVIL_H, z - hw, z + hw, q);
        if (q[0] > 255 || q[1] >= v->view_h || q[2] < 0 || q[3] < 0)
            return NULL;
        e->x0 = (uint8_t)clampi(q[0], 0, 255);
        e->y0 = (uint8_t)clampi(q[1], 0, v->view_h - 1);
        e->x1 = (uint8_t)clampi(q[2], 0, 255);
        e->y1 = (uint8_t)clampi(q[3], 0, v->view_h - 1);
        p->out[0] = LIST_DEVIL;
        p->out[1] = r[0];
        p->len = 2;
        return e;
    }
    int height = block[PIF_HEIGHT + (type == ZT_GHOUL ? 1 : type == ZT_LICH ? 2 : 0)], feet = 1;
    P3 q = camera_space_d(v, x, y, z);
    int oc = outcode(v, q);
    if (oc) {                            /* only its feet under the view: placed by its head */
        if (oc != 16)
            return NULL;
        q = camera_space_d(v, x, y + height, z);
        if (outcode(v, q))
            return NULL;
        feet = 0;
    }
    uint8_t xy[2];
    project(v, q, 0, xy);
    int rows = scaled(height, q.Z);
    if (rows > 255 || (type == ZT_LICH && q.Z < LICH_Z))
        rows = 255;
    if (rows < MIN_H)
        return NULL;
    int shown = rows < maxh ? rows : maxh;   /* (the Z80's level: the largest if it's past it) */
    int top = feet ? xy[1] - shown + 1 : xy[1] + rows - shown;
    if (top >= v->view_h)
        return NULL;
    int frame, anim = choose(h, r, block[PIF_ZANIM], block[PIF_HANIM], &frame), half = (shown * w16ths / 16 + 1) / 2;
    e->x0 = (uint8_t)clampi(xy[0] - half, 0, 255);
    e->x1 = (uint8_t)clampi(xy[0] + half, 0, 255);
    e->y0 = (uint8_t)clampi(top, 0, v->view_h - 1);
    e->y1 = (uint8_t)clampi(top + shown - 1, 0, v->view_h - 1);
    p->out[0] = LIST_SPR;
    p->out[1] = r[0];
    p->out[2] = xy[0];
    p->out[3] = (uint8_t)top;
    p->out[4] = (uint8_t)rows;
    p->out[5] = (uint8_t)anim;
    p->out[6] = (uint8_t)frame;
    p->out[7] = r[2];
    p->len = 8;
    return e;
}

static void line(Shots *s, int x0, int y0, int x1, int y1, int col)
{
    if (s->nlines < MAX_LINES) {
        Line l = {(uint8_t)x0, (uint8_t)y0, (uint8_t)x1, (uint8_t)y1, (uint8_t)col};
        s->lines[s->nlines++] = l;
    }
}

/* a point of the world (x, y, z) on the screen: 1 if it's in view */
static int point(const View *v, const int *w, P3 *q, uint8_t *xy)
{
    *q = camera_space_d(v, (uint16_t)w[0], w[1], (uint16_t)w[2]);
    if (outcode(v, *q))
        return 0;
    project(v, *q, 0, xy);
    return 1;
}

static void back(const int *head, const uint8_t *way, int d, int *w)   /* rk_back: d back along its path */
{
    w[0] = head[0] - fmul(d, s16(way));
    w[1] = head[1] - fmul(d, s16(way + 4));
    w[2] = head[2] - fmul(d, s16(way + 2));
}

static void place_round(const View *v, const uint8_t *block, const uint8_t *r, Shots *s)
{
    int head[3] = {w16(r + 2), s16(r + 4), w16(r + 6)}, w[3];
    uint8_t a[2], b[2];
    P3 ph, q;
    if (!point(v, head, &ph, a))
        return;
    if (r[0] == PIR_LINE) {              /* from where it was: if that's out of view, from where it comes in */
        w[0] = w16(r + 8);
        w[1] = s16(r + 10);
        w[2] = w16(r + 12);
        if (!point(v, w, &q, b)) {
            int oc = outcode(v, q), on = 0;
            double t = 0;
            for (int plane = 1; plane <= 16; plane *= 2) {
                if (!(oc & plane))
                    continue;
                double fs = plane_dist(v, q, plane), fe = plane_dist(v, ph, plane), u = -fs / (fe - fs);
                if (u >= t) {
                    t = u;
                    on = plane;
                }
            }
            P3 in = {q.X + t * (ph.X - q.X), q.Y + t * (ph.Y - q.Y), q.Z + t * (ph.Z - q.Z)};
            project(v, in, on, b);
        }
        line(s, a[0], a[1], b[0], b[1], r[1]);
        return;
    }
    const uint8_t *cols = block + PIF_COLS, *lens = block + PIF_LENS;
    if (r[0] == PIR_FIREBALL) {
        back(head, r + 8, lens[2], w);
        if (point(v, w, &q, b))
            line(s, a[0], a[1], b[0], b[1], cols[3]);
        if (a[0] < 2 || a[0] > 253 || a[1] < 2 || a[1] >= v->view_h - 2)
            return;                      /* (the ball whole, or not at all) */
        line(s, a[0] - 1, a[1] - 1, a[0] + 1, a[1] - 1, cols[2]);
        line(s, a[0] - 2, a[1], a[0] + 2, a[1], cols[2]);
        line(s, a[0] - 1, a[1] + 1, a[0] + 1, a[1] + 1, cols[2]);
        line(s, a[0], a[1] - 2, a[0], a[1] + 2, cols[2]);
        return;
    }
    back(head, r + 8, lens[0], w);       /* a rocket, a missile, a bomb: its streak, its trail behind (a bomb: none) */
    if (point(v, w, &q, b)) {
        uint8_t e[2];
        back(head, r + 8, lens[1], w);
        if (r[0] == PIR_ROCKET && point(v, w, &q, e))
            line(s, b[0], b[1], e[0], e[1], cols[1]);
    } else {
        b[0] = a[0];
        b[1] = a[1];
    }
    line(s, a[0], a[1], b[0], b[1], cols[0]);
    if (r[0] == PIR_BOMB && a[0] < 255 && b[0] < 255)    /* (two pixels wide) */
        line(s, a[0] + 1, a[1], b[0] + 1, b[1], cols[0]);
}

void place_figs(const View *v, const City *c, const Header *h, const uint8_t *block, Frame *figs, Shots *s)
{
    figs->n = figs->full = figs->polys = 0;
    s->nlines = s->nparts = 0;
    int nf = block[PIF_NFIG], np = block[PIF_NPART], nr = block[PIF_NRND];
    if (nf > MAX_FIGS || np > MAX_PARTS ||
        PIF_RECS + nf * PIF_SIZE + np * PIF_PSIZE + nr * PIF_RSIZE != h->figs_len)
        return;                          /* (not a block this knows) */
    const uint8_t *r = block + PIF_RECS;
    for (int k = 0; k < nf; k++, r += PIF_SIZE) {
        int ord = cell_ord(v, c, r[4], r[6]);
        Entry *e = ord < 0 ? NULL : place(v, h, block, r, figs, &s->placed[k]);
        if (!e)
            continue;
        e->kind = E_SPR;
        e->idx = (uint16_t)k;
        e->ord = (uint16_t)ord;
        Entry t = *e;                    /* into the cells' order, after its cell's others */
        int j = figs->n++;
        for (; j > 0 && figs->e[j - 1].ord > t.ord; j--)
            figs->e[j] = figs->e[j - 1];
        figs->e[j] = t;
    }
    for (int k = 0; k < np; k++, r += PIF_PSIZE) {
        int w[3] = {w16(r), s16(r + 2), w16(r + 4)};
        P3 q;
        uint8_t xy[2];
        if (!point(v, w, &q, xy))
            continue;
        Part p = {q.Z < PART_NEAR3 ? 3 : q.Z < PART_NEAR2 ? 2 : 1, xy[0], xy[1], r[6]};
        s->parts[s->nparts++] = p;
    }
    for (int k = 0; k < nr; k++, r += PIF_RSIZE)
        place_round(v, block, r, s);
}
