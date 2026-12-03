/* The polygons filled as the Z80 fills them (city.asm's fill_poly: every edge walked with the same integer DDA
 * into one of two tables, downward edges into TA and upward ones into TB, then each row filled between them), and
 * the lists for the Z80.
 *
 * With the Pi drawing the view, the Z80 still draws the figures (zombie_cell, human_cell), and in the painter's
 * order a figure goes between the buildings behind it and those in front.  So the figures' list is a
 * subsequence of the whole list, in order:
 *   - occlusion first: a polygon that owns no pixel of the Pi's finished picture (wholly hidden by nearer ones)
 *     is left out, and so is a figure cell whose rectangle is wholly covered by polygons after it (the figure
 *     can't show);
 *   - then every figure cell, and every visible polygon after one that touches a "dirty" 8 x 8 tile of the
 *     screen, one a figure (at most its rectangle, Entry.x0..y1) or a polygon already in the list may have
 *     drawn on; each one in the list makes its own tiles dirty.
 * So from the moment a tile turns dirty, everything visible after that touches it is drawn again by the Z80 in
 * order over the Pi's picture: the tile ends up just as the whole list would leave it (a hidden polygon left
 * out only ever drew where later ones draw over it). */
#include <string.h>

#include "piaccel.h"

/* ---- the whole list (city.py's encode) ---- */

static size_t poly_bytes(const Entry *e)
{
    return 2 + 2 * (size_t)e->n;
}

static int put_poly(const Entry *e, int grey, uint8_t *out, size_t cap, size_t *len)
{
    if (e->n < 1 || e->n > 15)
        return -2;
    if (*len + poly_bytes(e) > cap)
        return -1;
    out[(*len)++] = e->n;
    out[(*len)++] = (grey >= 0 && e->roof) ? (uint8_t)grey : e->col;
    for (int k = 0; k < e->n; k++) {
        out[(*len)++] = e->pts[k][0];
        out[(*len)++] = e->pts[k][1];
    }
    return 0;
}

static int put_fig(const Entry *e, uint8_t *out, size_t cap, size_t *len)
{
    if (*len + 3 > cap)
        return -1;
    out[(*len)++] = LIST_FIG;
    out[(*len)++] = e->idx & 255;
    out[(*len)++] = e->idx >> 8;
    return 0;
}

static int finish(const Frame *f, uint8_t *out, size_t cap, size_t len)
{
    if (f->full || len + 1 > cap)
        return -1;
    out[len++] = LIST_END;
    return (int)len;
}

int encode_list(const Frame *f, uint8_t *out, size_t cap)
{
    size_t len = 0;
    int bad = 0;
    for (int k = 0; k < f->n; k++) {
        const Entry *e = &f->e[k];
        int r = e->kind == E_POLY ? put_poly(e, -1, out, cap, &len) : put_fig(e, out, cap, &len);
        if (r == -2)
            bad = 1;                     /* (as city.py: told after the rest) */
        else if (r == -1)
            return bad ? -2 : -1;
    }
    return bad ? -2 : finish(f, out, cap, len);
}

#define TILE 8
#define TW (256 / TILE)
#define TH (192 / TILE)

static int rect_dirty(const uint8_t *dirty, const Entry *e)
{
    for (int ty = e->y0 / TILE; ty <= e->y1 / TILE; ty++)
        for (int tx = e->x0 / TILE; tx <= e->x1 / TILE; tx++)
            if (dirty[ty * TW + tx])
                return 1;
    return 0;
}

static void rect_mark(uint8_t *dirty, const Entry *e)
{
    for (int ty = e->y0 / TILE; ty <= e->y1 / TILE; ty++)
        for (int tx = e->x0 / TILE; tx <= e->x1 / TILE; tx++)
            dirty[ty * TW + tx] = 1;
}

/* a figure cell wholly hidden: every pixel of its rectangle drawn last by a polygon after it (a later cell's:
 * its own cell's building comes before it) */
static int fig_hidden(const Entry *e, const Frame *b, int view_h, const uint16_t *owner)
{
    if (e->y0 >= view_h)
        return 1;
    int y1 = e->y1 < view_h ? e->y1 : view_h - 1;
    for (int y = e->y0; y <= y1; y++)
        for (int x = e->x0; x <= e->x1; x++) {
            unsigned o = owner[y * 256 + x];
            if (!o || b->e[o - 1].ord <= e->ord)
                return 0;
        }
    return 1;
}

/* the polygons (b's ids) that own a pixel of the picture */
static void owners(const Frame *f, int view_h, const uint16_t *owner, uint8_t *seen)
{
    memset(seen, 0, (size_t)f->n);
    for (int p = 0; p < view_h * 256; p++)
        if (owner[p])
            seen[owner[p] - 1] = 1;
}

int encode_visible(const Frame *f, const Frame *b, int view_h, const uint16_t *owner, uint8_t *out, size_t cap,
                   int *figs, int *polys)
{
    static uint8_t seen[MAX_ENTRIES];
    owners(b, view_h, owner, seen);
    size_t len = 0;
    *figs = *polys = 0;
    for (int k = 0; k < f->n; k++) {
        const Entry *e = &f->e[k];
        int r = 0;
        if (e->kind == E_FIG) {
            if (fig_hidden(e, b, view_h, owner))
                continue;
            r = put_fig(e, out, cap, &len);
            (*figs)++;
        } else if (seen[e->id]) {
            r = put_poly(e, -1, out, cap, &len);
            (*polys)++;
        }
        if (r)
            return r;
    }
    return finish(f, out, cap, len);
}

int encode_figs(const Frame *f, const Frame *b, int view_h, int grey, const uint16_t *owner, uint8_t *out,
                size_t cap, int *figs, int *polys)
{
    static uint8_t seen[MAX_ENTRIES];    /* a polygon owns a pixel of the picture */
    uint8_t dirty[TW * TH];
    owners(b, view_h, owner, seen);
    memset(dirty, 0, sizeof dirty);
    int any = 0;
    size_t len = 0;
    *figs = *polys = 0;
    for (int k = 0; k < f->n; k++) {
        const Entry *e = &f->e[k];
        int r = 0;
        if (e->kind == E_FIG) {
            if (fig_hidden(e, b, view_h, owner))
                continue;                /* behind buildings: not drawn at all */
            rect_mark(dirty, e);
            any = 1;
            r = put_fig(e, out, cap, &len);
            (*figs)++;
        } else if (any && seen[e->id] && rect_dirty(dirty, e)) {
            rect_mark(dirty, e);
            r = put_poly(e, grey, out, cap, &len);
            (*polys)++;
        }
        if (r)
            return r;
    }
    return finish(f, out, cap, len);
}

/* ---- filling (fill_poly) ---- */

static uint8_t TA[256], TB[256];         /* as the Z80's tables, kept from polygon to polygon */

/* walk_edge: (xa, ya) -> (xb, yb), yb > ya, every row's x into t: xa + floor((k |dx| + dy / 2) / dy) towards xb,
 * the end exact (the Z80's biased accumulator, in closed form) */
static void walk(int xa, int ya, int xb, int yb, uint8_t *t)
{
    int dy = yb - ya, dx = xb - xa, adx = dx < 0 ? -dx : dx;
    for (int k = 0; k <= dy; k++) {
        int off = (k * adx + dy / 2) / dy;
        t[(ya + k) & 255] = (uint8_t)(dx < 0 ? xa - off : xa + off);
    }
}

static void fill_one(const Entry *e, int view_h, uint8_t col, uint16_t who, uint8_t *buf, uint16_t *owner)
{
    int n = e->n, lo = 255, hi = 0;
    for (int k = 0; k < n; k++) {
        if (e->pts[k][1] < lo) lo = e->pts[k][1];
        if (e->pts[k][1] > hi) hi = e->pts[k][1];
    }
    if (lo == hi)
        return;                          /* zero height */
    if (lo >= view_h)
        return;
    int y1 = hi < view_h - 1 ? hi : view_h - 1;
    for (int k = 0; k < n; k++) {
        int xa = e->pts[k][0], ya = e->pts[k][1];
        int xb = e->pts[(k + 1) % n][0], yb = e->pts[(k + 1) % n][1];
        if (ya == yb)
            continue;                    /* horizontal */
        if (ya < yb)
            walk(xa, ya, xb, yb, TA);
        else
            walk(xb, yb, xa, ya, TB);
    }
    for (int y = lo; y <= y1; y++) {
        int a = TA[y], b = TB[y];
        int l = a < b ? a : b, r = a < b ? b : a;
        memset(buf + y * 256 + l, col, (size_t)(r - l + 1));
        for (int x = l; x <= r; x++)
            owner[y * 256 + x] = who;
    }
}

void fill_frame(const Frame *f, int view_h, int grey, uint8_t *buf, uint16_t *owner)
{
    memset(owner, 0, (size_t)view_h * 256 * sizeof *owner);
    for (int k = 0; k < f->n; k++) {
        const Entry *e = &f->e[k];
        if (e->kind != E_POLY)
            continue;
        fill_one(e, view_h, (grey >= 0 && e->roof) ? (uint8_t)grey : e->col, (uint16_t)(k + 1), buf, owner);
    }
}

/* ---- strips: each visible polygon's own pixels ---- */

#define MAXR 16                          /* spans a row (more: the polygons instead) */

static int put_strips(const Entry *e, int view_h, const uint16_t *owner, uint8_t *out, size_t cap, size_t *len,
                      int *strips)
{
    static uint8_t xl[MAXR][192], xr[MAXR][192];
    unsigned id = (unsigned)e->id + 1;
    int y1 = e->y1 < view_h ? e->y1 : view_h - 1;
    int prev = 0, start = 0, rows = 0;
    for (int y = e->y0; y <= y1 + 1; y++) {
        int n = 0;
        uint8_t l[MAXR], r[MAXR];
        if (y <= y1) {                   /* this row's spans of its own pixels */
            const uint16_t *o = owner + y * 256;
            int x = e->x0;
            while (x <= e->x1) {
                if (o[x] != id) {
                    x++;
                    continue;
                }
                int x0 = x;
                while (x <= e->x1 && o[x] == id)
                    x++;
                if (n == MAXR)
                    return -1;
                l[n] = (uint8_t)x0;
                r[n] = (uint8_t)(x - 1);
                n++;
            }
        }
        if (n != prev || rows == 255) {  /* the spans' count changes: the strips so far out */
            for (int s = 0; s < prev; s++) {
                if (*len + 4 + 2 * (size_t)rows > cap)
                    return -1;
                out[(*len)++] = LIST_STRIP;
                out[(*len)++] = e->col;
                out[(*len)++] = (uint8_t)start;
                out[(*len)++] = (uint8_t)rows;
                for (int k = 0; k < rows; k++) {
                    out[(*len)++] = xl[s][k];
                    out[(*len)++] = xr[s][k];
                }
                (*strips)++;
            }
            prev = n;
            start = y;
            rows = 0;
        }
        for (int s = 0; s < n; s++) {
            xl[s][rows] = l[s];
            xr[s][rows] = r[s];
        }
        if (n)
            rows++;
    }
    return 0;
}

int encode_strips(const Frame *f, const Frame *b, int view_h, const uint16_t *owner, uint8_t *out, size_t cap,
                  int *figs, int *strips)
{
    static uint8_t seen[MAX_ENTRIES];
    owners(b, view_h, owner, seen);
    size_t len = 0;
    *figs = *strips = 0;
    for (int k = 0; k < f->n; k++) {
        const Entry *e = &f->e[k];
        int r = 0;
        if (e->kind == E_FIG) {
            if (fig_hidden(e, b, view_h, owner))
                continue;
            r = put_fig(e, out, cap, &len);
            (*figs)++;
        } else if (seen[e->id]) {
            r = put_strips(e, view_h, owner, out, cap, &len, strips);
        }
        if (r)
            return r;
    }
    return finish(f, out, cap, len);
}
