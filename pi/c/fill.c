/* The polygons filled as the Z80 fills them (city.asm's fill_poly: every edge walked with the same integer DDA
 * into one of two tables, downward edges into TA and upward ones into TB, then each row filled between them), and
 * the lists for the Z80.
 *
 * With the Pi drawing the view, the Z80 still draws what has changed, from a list of rectangles and spans
 * (encode_changes), and then the figures, which go between the buildings behind them and those in front.  So the
 * figures' list is each figure that isn't wholly hidden, farthest first, and after it the pixels of its rectangle
 * that nearer buildings own, put back in the picture's own colours (encode_figs).  Nothing else has to be drawn
 * again, and what's put back needn't be one flat colour a building.
 */
#include <math.h>
#include <stdlib.h>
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

static int put_spr(const Entry *e, const Placed *placed, uint8_t *out, size_t cap, size_t *len)
{
    const Placed *p = &placed[e->idx];
    if (*len + (size_t)p->len > cap)
        return -1;
    memcpy(out + *len, p->out, (size_t)p->len);
    *len += (size_t)p->len;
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

/* a figure wholly hidden: every pixel of its rectangle drawn last by a polygon after it (a later cell's:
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

int encode_visible(const Frame *f, const Placed *placed, const Frame *b, int view_h, const uint16_t *owner,
                   uint8_t *out, size_t cap, int *figs, int *polys)
{
    static uint8_t seen[MAX_ENTRIES];
    owners(b, view_h, owner, seen);
    size_t len = 0;
    *figs = *polys = 0;
    for (int k = 0; k < f->n; k++) {
        const Entry *e = &f->e[k];
        int r = 0;
        if (e->kind == E_SPR) {
            if (fig_hidden(e, b, view_h, owner))
                continue;
            r = put_spr(e, placed, out, cap, &len);
            (*figs)++;
        } else if (seen[e->id]) {
            r = put_poly(e, -1, out, cap, &len);
            (*polys)++;
        }
        if (r)
            return r;
    }
    return f->full ? -1 : (int)len;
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

/* ---- windows on the walls (F25, --fill only): perspective-correct, from each pixel's ray ---- */

#define WIN_BAY 64                       /* a bay across, world units (4 to a wall) */
#define WIN_STOREY 80                    /* a storey (two of the old ones: half as many rows) */
#define WIN_U0 20                        /* the pane in its bay: 24 wide (half as wide again as before), */
#define WIN_U1 44
#define WIN_V0 31                        /*   18 tall */
#define WIN_V1 49
#define WIN_TOP 8                        /* none this close under the roof */
                                         /* (none further than the View's win_far: the Next's PI WINDOWS) */

static const View *win;
static int nv;                           /* night vision: the buildings black, outlined (fill_nv) */

void fill_windows(const View *v)
{
    win = v;
}

void fill_nv(int on)
{
    nv = on;
}

static int mono;                         /* night vision monochrome: the buildings shaded by distance (fill_mono) */

void fill_mono(int on)
{
    mono = on;
}

/* e's colour in monochrome: a building's grey by its distance (the cell it's in counted as 1 away), else its own */
static uint8_t mono_col(const Entry *e)
{
    if (!e->dist)
        return e->col;
    int d = e->dist > 1 ? e->dist - 1 : 1;
    return MONO_RAMP(e->roof ? MONO_ROOF(d) : MONO_WALL(d));
}

/* One row of a wall's windows.  Each pixel's ray (camera space, Z 1) turned back to the world: across the row its
 * components are straight lines in x, so the depth to the wall's plane t = num / d(x) and the point it meets,
 * (along the wall u, up it yy), are exact at every WIN_STEP-th pixel and stepped in a straight line between them
 * (where the depth changes little over the run, the panes' edges as near as makes no difference).  Where a run
 * crosses the camera's side of the plane or the distance limit, or its depth changes faster, each of its pixels
 * exactly.  Single precision. */
#define WIN_STEP 8
#define WIN_BEND 0.04f                   /* the depth changing more than this fraction over a run: each pixel
                                          * exactly (where stepping would bend the panes' edges) */
#define WIN_OFS 4096.0f                  /* (u + this: positive, so the int's & is a floor) */

typedef struct {
    float d0, dd, a0, da;                /* d(x) = d0 + dd x: the ray's part across the plane; a(x): along it */
    float num, dy, ua, fh;               /* the plane's distance; the ray's rise; the camera along the wall, less
                                          * fs, plus WIN_OFS; the top of the windows */
    float far;
} WinRow;

/* pixel x's pane: 1 if in one (exactly) */
static inline int pane_exact(const WinRow *w, const View *v, int x)
{
    float d = w->d0 + w->dd * (float)x;
    if (d == 0)
        return 0;
    float t = w->num / d;
    if (t <= 0 || t > w->far)
        return 0;
    float yy = (float)v->uy + t * w->dy;
    if (yy < 0 || yy > w->fh)
        return 0;
    int uu = (int)(w->ua + t * (w->a0 + w->da * (float)x)) & (WIN_BAY - 1), vv = (int)yy % WIN_STOREY;
    return uu >= WIN_U0 && uu < WIN_U1 && vv >= WIN_V0 && vv < WIN_V1;
}

/* row y, x0..x1 of wall e (flat already in buf): its panes in the family's other shade; pane[x] set for each
 * (night vision: not drawn, pane[] outlined by fill_one) */
static void windows_row(const Entry *e, int y, int x0, int x1, uint8_t *row, uint8_t *pane)
{
    const View *v = win;
    int base = e->col & 0xFC;
    uint8_t wc = (uint8_t)((e->col & 3) == 1 ? base : base | 2);   /* the face shade: darker; the dark side: lighter */
    if (mono && e->dist) {               /* (monochrome: two greys darker than its wall) */
        int d = e->dist > 1 ? e->dist - 1 : 1;
        wc = MONO_RAMP(MONO_WALL(d) - 2);
    }
    float yc = (float)(v->cy - y) / 128.0f;
    float sy = (float)v->sy, cyw = (float)v->cyw, sp = (float)v->sp, cp = (float)v->cp;
    float z1 = -yc * sp + cp;
    /* dx(x) = (x - 128) / 128 cyw + z1 sy, dz(x) = -(x - 128) / 128 sy + z1 cyw */
    float dx0 = -cyw + z1 * sy, ddx = cyw / 128.0f, dz0 = sy + z1 * cyw, ddz = -sy / 128.0f;
    int xface = e->face < 2;
    WinRow w;
    w.d0 = xface ? dx0 : dz0;
    w.dd = xface ? ddx : ddz;
    w.a0 = xface ? dz0 : dx0;
    w.da = xface ? ddz : ddx;
    w.num = (float)(e->fw - (xface ? v->ux : v->uz));
    w.dy = yc * cp + sp;
    w.ua = (float)((xface ? v->uz : v->ux) - e->fs) + WIN_OFS;
    w.fh = (float)(e->fh - WIN_TOP);
    w.far = (float)v->win_far;
    float uy = (float)v->uy;
    for (int xs = x0; xs <= x1; xs += WIN_STEP) {
        int xe = xs + WIN_STEP;          /* (the run's end, exact: the next run's start) */
        int n = xe <= x1 ? WIN_STEP : x1 - xs + 1;
        float da = w.d0 + w.dd * (float)xs, db = w.d0 + w.dd * (float)xe;
        float ta = da != 0 ? w.num / da : -1, tb = db != 0 ? w.num / db : -1;
        if (ta <= 0 || tb <= 0 || ta > w.far || tb > w.far ||
            fabsf(ta - tb) > WIN_BEND * (ta < tb ? ta : tb)) {
            for (int x = xs; x < xs + n; x++)   /* (the plane's edge, or the limit, in the run, or the depth
                                                 * changing too fast to step: each exactly) */
                if (pane_exact(&w, v, x)) {
                    pane[x] = 1;
                    if (!nv)
                        row[x] = wc;
                }
            continue;
        }
        float ua = w.ua + ta * (w.a0 + w.da * (float)xs), ub = w.ua + tb * (w.a0 + w.da * (float)xe);
        float ya = uy + ta * w.dy, yb = uy + tb * w.dy;
        float du = (ub - ua) / WIN_STEP, dv = (yb - ya) / WIN_STEP;
        for (int x = xs; x < xs + n; x++, ua += du, ya += dv) {
            if (ya < 0 || ya > w.fh)
                continue;
            int uu = (int)ua & (WIN_BAY - 1), vv = (int)ya % WIN_STOREY;
            if (uu >= WIN_U0 && uu < WIN_U1 && vv >= WIN_V0 && vv < WIN_V1) {
                pane[x] = 1;
                if (!nv)
                    row[x] = wc;
            }
        }
    }
}

/* night vision: a line in colour c (Bresenham), its pixels e's */
static void nv_line(int xa, int ya, int xb, int yb, uint8_t c, uint16_t who, uint8_t *buf, uint16_t *owner)
{
    int dx = abs(xb - xa), dy = -abs(yb - ya), sx = xa < xb ? 1 : -1, sy = ya < yb ? 1 : -1, err = dx + dy;
    for (;;) {
        buf[ya * 256 + xa] = c;
        owner[ya * 256 + xa] = who;
        if (xa == xb && ya == yb)
            return;
        int e2 = 2 * err;
        if (e2 >= dy) {
            err += dy;
            xa += sx;
        }
        if (e2 <= dx) {
            err += dx;
            ya += sy;
        }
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
    static uint8_t pane[256], above[256];   /* this row's pane pixels, and the row above's (night vision) */
    int panes = win && e->face >= 0;
    if (panes && nv)
        memset(above, 0, sizeof above);
    for (int y = lo; y <= y1; y++) {
        int a = TA[y], b = TB[y];
        int l = a < b ? a : b, r = a < b ? b : a;
        uint8_t *row = buf + y * 256;
        memset(row + l, col, (size_t)(r - l + 1));
        if (panes) {
            if (nv)
                memset(pane, 0, sizeof pane);
            windows_row(e, y, l, r, row, pane);
            if (nv) {                    /* each pane's outline: where it starts or ends, across or down */
                for (int x = l; x <= r; x++)
                    if (pane[x] != (x > l ? pane[x - 1] : 0) || pane[x] != above[x])
                        row[x] = NV_WIN;
                memcpy(above, pane, sizeof above);
            }
        }
        for (int x = l; x <= r; x++)
            owner[y * 256 + x] = who;
    }
    if (nv)                              /* the face's own edges (not those the clipping made) */
        for (int k = 0; k < n && k < MAXV; k++)
            if (!(e->cut >> k & 1)) {
                int j = (k + 1) % n;
                nv_line(e->pts[k][0], e->pts[k][1], e->pts[j][0], e->pts[j][1], NV_EDGE, who, buf, owner);
            }
}

void fill_frame(const Frame *f, int view_h, int grey, uint8_t *buf, uint16_t *owner)
{
    memset(owner, 0, (size_t)view_h * 256 * sizeof *owner);
    for (int k = 0; k < f->n; k++) {
        const Entry *e = &f->e[k];
        if (e->kind != E_POLY)
            continue;
        fill_one(e, view_h, nv ? NV_FACE : mono ? mono_col(e) : (grey >= 0 && e->roof) ? (uint8_t)grey : e->col,
                 (uint16_t)(k + 1), buf,
                 owner);
    }
}

/* ---- strips: each visible polygon's own pixels ---- */

#define RECT_ROWS 3                      /* rows alike, or more: a rectangle (a span costs the Z80 ~300 T, a rectangle ~650) */
#define DD_MAX_ROWS 32                   /* and at most this many (city.asm: the sound) */

static int put_rect(int x0, int y0, int x1, int y1, int col, uint8_t *out, size_t cap, size_t *len, int *entries)
{
    for (int y = y0; y <= y1; y += DD_MAX_ROWS) {
        int rows = y1 - y + 1 < DD_MAX_ROWS ? y1 - y + 1 : DD_MAX_ROWS;
        if (*len + 6 > cap)
            return -1;
        out[(*len)++] = LIST_RECT;
        out[(*len)++] = (uint8_t)x0;
        out[(*len)++] = (uint8_t)y;
        out[(*len)++] = (uint8_t)(x1 - x0 + 1);
        out[(*len)++] = (uint8_t)rows;
        out[(*len)++] = (uint8_t)col;
        (*entries)++;
    }
    return 0;
}

#define MAXR 16                          /* spans a row (more: the polygons instead) */

/* rows start.. of one span each, xl to xr: RECT_ROWS alike or more as rectangles, those between as spans */
static int put_strip(const uint8_t *xl, const uint8_t *xr, int start, int rows, int col, uint8_t *out, size_t cap,
                     size_t *len, int *strips)
{
    int from = 0;                        /* the rows waiting to go as spans */
    for (int k = 0; k <= rows;) {
        int n = 1;
        while (k + n < rows && xl[k + n] == xl[k] && xr[k + n] == xr[k])
            n++;
        if (k < rows && n < RECT_ROWS) {
            k += n;
            continue;
        }
        if (k > from) {
            if (*len + 4 + 2 * (size_t)(k - from) > cap)
                return -1;
            out[(*len)++] = LIST_SPANS;
            out[(*len)++] = (uint8_t)col;
            out[(*len)++] = (uint8_t)(start + from);
            out[(*len)++] = (uint8_t)(k - from);
            for (int q = from; q < k; q++) {
                out[(*len)++] = xl[q];
                out[(*len)++] = xr[q];
            }
            (*strips)++;
        }
        if (k == rows)
            break;
        if (put_rect(xl[k], start + k, xr[k], start + k + n - 1, col, out, cap, len, strips))
            return -1;
        k += n;
        from = k;
    }
    return 0;
}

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
            for (int s = 0; s < prev; s++)
                if (put_strip(xl[s], xr[s], start, rows, e->col, out, cap, len, strips))
                    return -1;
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

int encode_strips(const Frame *f, const Placed *placed, const Frame *b, int view_h, const uint16_t *owner,
                  uint8_t *out, size_t cap, int *figs, int *strips)
{
    static uint8_t seen[MAX_ENTRIES];
    owners(b, view_h, owner, seen);
    size_t len = 0;
    *figs = *strips = 0;
    for (int k = 0; k < f->n; k++) {
        const Entry *e = &f->e[k];
        int r = 0;
        if (e->kind == E_SPR) {
            if (fig_hidden(e, b, view_h, owner))
                continue;
            r = put_spr(e, placed, out, cap, &len);
            (*figs)++;
        } else if (seen[e->id]) {
            r = put_strips(e, view_h, owner, out, cap, &len, strips);
        }
        if (r)
            return r;
    }
    return f->full ? -1 : (int)len;
}

/* ---- pixels as rectangles and spans ---- */

/* A row's piece: pixels n0..n1 must be drawn, in colour c; a0..a1 may be (they're that colour too) */
typedef struct {
    uint8_t y, a0, a1, n0, n1, c, taken;
    int next;                            /* the piece under it, of the same colour (-1 none) */
} Piece;
#define MAX_PIECES 6000
static Piece pieces[MAX_PIECES];
static int npieces, row_at[194];         /* each row's first piece */

/* how many pieces from k down one rectangle can draw; its left and right */
static int alike(int k, int *x0, int *x1)
{
    int lo = 0, hi = 255, n0 = 255, n1 = 0, rows = 0;
    for (; k >= 0; k = pieces[k].next) {
        const Piece *p = &pieces[k];
        if (p->a0 > lo) lo = p->a0;
        if (p->a1 < hi) hi = p->a1;
        if (p->n0 < n0) n0 = p->n0;
        if (p->n1 > n1) n1 = p->n1;
        if (lo > n0 || hi < n1)
            break;
        *x0 = n0;
        *x1 = n1;
        rows++;
    }
    return rows;
}

/* the n pieces from k down, no rectangles in them */
static int put_spans(int k, int n, uint8_t *out, size_t cap, size_t *len, int *entries)
{
    int x0, x1;
    if (n == 0)
        return 0;
    if (n <= 2 && alike(k, &x0, &x1) >= n) {
        if (n == 1) {
            x0 = pieces[k].n0;
            x1 = pieces[k].n1;
        }
        return put_rect(x0, pieces[k].y, x1, pieces[k].y + n - 1, pieces[k].c, out, cap, len, entries);
    }
    if (*len + 4 + 2 * (size_t)n > cap)
        return -1;
    out[(*len)++] = LIST_SPANS;
    out[(*len)++] = pieces[k].c;
    out[(*len)++] = pieces[k].y;
    out[(*len)++] = (uint8_t)n;
    for (; n > 0; n--, k = pieces[k].next) {
        out[(*len)++] = pieces[k].n0;
        out[(*len)++] = pieces[k].n1;
    }
    (*entries)++;
    return 0;
}

/* the marked pixels of rows y0..y1, columns x0..x1 as pieces; wide: a piece may run over unmarked pixels of its colour
 * (not: only over marked ones).  Rows of more than RAW_SPANS: none, marked in raw (if there is one) */
static int find_pieces(const uint8_t *buf, const uint8_t *need, int wide, int x0, int y0, int x1, int y1, uint8_t *raw)
{
    npieces = 0;
    for (int y = y0; y <= y1; y++) {
        const uint8_t *b = buf + y * 256, *m = need + y * 256;
        int x = x0;
        row_at[y] = npieces;
        while (x <= x1) {
            const uint8_t *f = memchr(m + x, 1, (size_t)(x1 - x + 1));
            if (!f)
                break;
            int a0 = (int)(f - m), n0 = a0, n1 = a0, a1 = a0;
            uint8_t col = b[n0];
            if (wide)
                while (a0 > x && b[a0 - 1] == col)
                    a0--;
            while (a1 < x1 && b[a1 + 1] == col && (wide || m[a1 + 1])) {
                a1++;
                if (m[a1])
                    n1 = a1;
            }
            if (npieces == MAX_PIECES)
                return -1;
            Piece p = {(uint8_t)y, (uint8_t)a0, (uint8_t)a1, (uint8_t)n0, (uint8_t)n1, col, 0, -1};
            pieces[npieces++] = p;
            x = a1 + 1;
        }
        if (raw && npieces - row_at[y] > RAW_SPANS) {
            raw[y] = 1;
            npieces = row_at[y];
        }
    }
    row_at[y1 + 1] = npieces;
    return 0;
}

static int put_pieces(int y0, int y1, uint8_t *out, size_t cap, size_t *len, int *entries)
{
    for (int y = y0; y < y1; y++) {      /* each piece's one below: its colour, under it */
        int q = row_at[y + 1];
        for (int k = row_at[y]; k < row_at[y + 1]; k++) {
            Piece *p = &pieces[k];
            while (q < row_at[y + 2] && pieces[q].a1 < p->a0)
                q++;
            for (int j = q; j < row_at[y + 2] && pieces[j].a0 <= p->a1; j++)
                if (!pieces[j].taken && pieces[j].c == p->c) {
                    p->next = j;
                    pieces[j].taken = 1;
                    break;
                }
        }
    }
    for (int k = 0; k < npieces; k++) {
        if (pieces[k].taken)
            continue;                    /* (done with the one above it) */
        int from = k, n = 0, q = k;      /* the pieces waiting to go as spans */
        while (q >= 0) {
            int x0 = 0, x1 = 0, rows = alike(q, &x0, &x1);
            if (rows >= RECT_ROWS) {
                if (put_spans(from, n, out, cap, len, entries) ||
                    put_rect(x0, pieces[q].y, x1, pieces[q].y + rows - 1, pieces[q].c, out, cap, len, entries))
                    return -1;
                while (rows-- > 0)
                    q = pieces[q].next;
                from = q;
                n = 0;
            } else {
                q = pieces[q].next;
                n++;
            }
        }
        if (put_spans(from, n, out, cap, len, entries))
            return -1;
    }
    return 0;
}

int encode_changes(const uint8_t *buf, const uint8_t *need, int view_h, uint8_t *raw, uint8_t *out, size_t cap,
                   int *entries)
{
    size_t len = 0;
    *entries = 0;
    if (find_pieces(buf, need, 1, 0, 0, 255, view_h - 1, raw) || put_pieces(0, view_h - 1, out, cap, &len, entries))
        return -1;
    return (int)len;
}

int encode_runs(const uint8_t *buf, const uint8_t *need, int view_h, uint8_t *raw, uint8_t *out, size_t cap,
                int *rows)
{
    size_t len = 0;
    *rows = 0;
    for (int y = 0; y < view_h; y++) {
        if (!raw[y])
            continue;
        const uint8_t *b = buf + y * 256, *n = need + y * 256;
        uint8_t row[7 + 2 * 255];
        int nc = 0, nr = 0, ok = 1;
        row[0] = LIST_RUNS;
        row[1] = (uint8_t)y;
        memset(row + 3, 0, 4);
        for (int x = 0; x < 256 && ok;) {
            if (!n[x]) {
                x++;
                continue;
            }
            uint8_t c = b[x];
            int e = x;                   /* the last marked pixel of the run */
            for (int q = x + 1; q < 256 && q - x < 64 && b[q] == c; q++)
                if (n[q])
                    e = q;
            int k = 0;
            while (k < nc && row[3 + k] != c)
                k++;
            if (k == nc) {
                if (nc == 4) {
                    ok = 0;
                    break;
                }
                row[3 + nc++] = c;
            }
            if (nr == 255) {
                ok = 0;
                break;
            }
            row[7 + 2 * nr] = (uint8_t)x;
            row[8 + 2 * nr] = (uint8_t)(k << 6 | (e - x));
            nr++;
            x = e + 1;
        }
        if (!ok || !nr)
            continue;
        size_t sz = 7 + 2 * (size_t)nr;
        if (len + sz > cap)
            break;                       /* (the rest as pixels) */
        row[2] = (uint8_t)nr;
        memcpy(out + len, row, sz);
        len += sz;
        raw[y] = 0;
        (*rows)++;
    }
    return (int)len;
}

int encode_figs(const Frame *figs, const Placed *placed, const Frame *b, int view_h, const uint8_t *buf,
                const uint16_t *owner, uint8_t *out, size_t cap, int *nfigs, int *redo)
{
    static uint8_t need[192 * 256];
    size_t len = 0;
    *nfigs = *redo = 0;
    for (int k = 0; k < figs->n; k++) {
        const Entry *e = &figs->e[k];
        if (fig_hidden(e, b, view_h, owner))
            continue;                    /* behind buildings: not drawn at all */
        if (put_spr(e, placed, out, cap, &len))
            return -1;
        (*nfigs)++;
        int any = 0;
        for (int y = e->y0; y <= e->y1; y++)
            for (int x = e->x0; x <= e->x1; x++) {
                unsigned o = owner[y * 256 + x];
                any |= need[y * 256 + x] = o && b->e[o - 1].ord > e->ord;
            }
        if (any && (find_pieces(buf, need, 0, e->x0, e->y0, e->x1, e->y1, NULL) ||
                    put_pieces(e->y0, e->y1, out, cap, &len, redo)))
            return -1;
    }
    return figs->full ? -1 : (int)len;
}
