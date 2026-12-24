/* The Pi's side of the handshake (accel.py): accel_poll does one step, so the same code runs forever on the Pi
 * (main.c) or a step at a time under the tests (the pipe transport).
 *
 * The maths (marked present with DOTS_MARK): the buildings, and the occlusion: the frame rasterised here, as
 * fill_poly would, only to see which polygon each pixel ends with; the list has only what shows of each, and the
 * figures, rounds and particles placed (figs.c); the Z80 clears the view and draws it.  --fill (FILL_MARK): the Pi
 * draws the view itself (the sky, the ground, the street dots and the buildings) and sends what has changed in the
 * buffer as rectangles and spans for the Z80 to fill (fill.c, encode_changes), then, in a second list, the figures
 * and the rest.  --no-cull (PRESENT_MARK): the whole list, as the Python's; the Z80 places the figures. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "piaccel.h"

static const uint32_t MAILBOX = SRAM_BASE + MAILBOX_PAGE * 0x2000u;

#define TURN_FRAMES 100                  /* comparing (pi_cfg_fill 2): drawing the view, then the maths only, each */
#define QUIET_FRAMES 500                 /* quiet: every so many (15 to 20 s: a line or two always there to fetch) */
#define LIST2_ROOM 1500                  /* kept for the second list (--fill) */

static double now_ms(void)
{
#if defined(__linux__) && defined(CLOCK_MONOTONIC)
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1e6;
#else
    return clock() * 1000.0 / CLOCKS_PER_SEC;
#endif
}

void accel_init(PiAccel *a, PiDebug *d, void (*log)(const char *))
{
    memset(a, 0, sizeof *a);
    a->d = d;
    a->log = log;
    a->fill = 0;
    a->cull = 1;
    a->strips = 1;
    a->delta = 1;
    a->grey_roofs = 0;
    a->windows = 1;
    a->win_force = -1;
    a->last_vision = -1;
    a->runs = 1;
    a->win_far = WIN_FAR_DEFAULT;
    a->win_far_set = 0;
    a->own_trig = 1;
    a->turn_frames = TURN_FRAMES;
    a->quiet_frames = QUIET_FRAMES;
    a->list_room = MB_LIST_MAX - MB_LIST - LIST2_ROOM;
    a->gap = GAP_DEFAULT;
}

const char *poll_name(PollResult r)
{
    static const char *names[] = {"no game", "attached", "idle", "done", "error", "link", "waiting"};
    return names[r];
}

static void say(PiAccel *a, const char *text)
{
    if (a->log)
        a->log(text);
}

static int put1(PiAccel *a, unsigned offset, uint8_t value)
{
    return dbg_write_sram(a->d, MAILBOX + offset, &value, 1);
}

static Entry entries[MAX_ENTRIES], bentries[MAX_ENTRIES], fentries[MAX_ENTRIES];
static Frame frame = {entries, 0, MAX_ENTRIES, 0, 0};      /* the whole frame: buildings and figures */
static Frame bframe = {bentries, 0, MAX_ENTRIES, 0, 0};    /* the buildings (stage A) */
static Frame fframe = {fentries, 0, MAX_FIGS, 0, 0};       /* the figures (stage B) */
static Shots shots;                                        /*   and the rounds and particles */

/* the frame's map rows, camera and figures: kept from stage A to stage B */
static uint8_t map[GRID_MAX * GRID_MAX], col[GRID_MAX * GRID_MAX];
static uint8_t mapc[GRID_MAX * GRID_MAX], colc[GRID_MAX * GRID_MAX];   /* the whole map, copied (map_ver) */
static View view;
static City city;
static uint8_t buf[192 * 256];          /* the view as filled here (stage A) */
static uint16_t owner[192 * 256];       /*   and which building drew each pixel last */

/* what the Z80 has packed for us to place (pi_figs): the figures, rounds and particles; 0, or -4 the link */
static int read_figs(PiAccel *a, const Header *h)
{
    static uint8_t block[MB_FIGS_MAX];
    if (h->figs_len < PIF_RECS || h->figs_len > MB_FIGS_MAX) {
        memset(block, 0, PIF_RECS);      /* (none: pi_figs always writes the header) */
    } else if (dbg_read_sram(a->d, MAILBOX + MB_FIGS, block, (size_t)h->figs_len)) {
        return -4;
    }
    place_figs(&view, &city, h, block, &fframe, &shots);
    return 0;
}

static int check_header(PiAccel *a, const Header *h)
{
    char msg[160];
    if (h->grid != 64 || h->view_r < 1 || h->view_r > 16 || h->view_h < 16 || h->view_h > 192 || h->nr == 0) {
        snprintf(msg, sizeof msg, "bad mailbox: grid %d, view_r %d, view_h %d, near %d", h->grid, h->view_r,
                 h->view_h, h->nr);
        say(a, msg);
        return -3;
    }
    if (h->map_at + h->grid * h->grid > 0x2000 || h->col_at + h->grid * h->grid > 0x2000) {
        snprintf(msg, sizeof msg, "bad mailbox: map at %04X, colours at %04X", h->map_at, h->col_at);
        say(a, msg);
        return -3;
    }
    return 0;
}

/* the view, and the map's rows in view (and one each side) into map / col: from the Next (fresh, as the Python
 * does: --no-cull), or from the copy of the whole map, read again only when map_ver changes, its marks cleared
 * (stage B puts the figures in from their records); 0, or -4 the link */
static int setup_view(PiAccel *a, const Header *h, int copy)
{
    view_init(&view, h, a->own_trig);
    view.win_far = a->fill && a->windows ? a->win_far : 0;    /* (the walls near enough have windows) */
    int g = h->grid;
    int j0 = view.cz - view.r - 1, j1 = view.cz + view.r + 1;
    if (j0 < 0)
        j0 = 0;
    if (j1 > g - 1)
        j1 = g - 1;
    static int htab[32];                 /* (kept for stage B, as the map is) */
    memcpy(htab, h->htab, sizeof htab);
    City c = {&view, map, col, j0, j1, htab};
    city = c;
    if (j0 > j1)
        return 0;
    size_t n = (size_t)(j1 - j0 + 1) * g;
    if (!copy)
        return dbg_read_sram(a->d, page_address(h->map_page, h->map_at + j0 * g), map, n) ||
               dbg_read_sram(a->d, page_address(h->map_page, h->col_at + j0 * g), col, n) ? -4 : 0;
    if (!a->have_map || a->map_ver != h->map_ver) {
        if (dbg_read_sram(a->d, page_address(h->map_page, h->map_at), mapc, (size_t)g * g) ||
            dbg_read_sram(a->d, page_address(h->map_page, h->col_at), colc, (size_t)g * g))
            return -4;
        a->have_map = 1;
        a->map_ver = h->map_ver;
        a->map_reads++;
    }
    for (size_t k = 0; k < n; k++)
        map[k] = mapc[j0 * g + k] & 0x3F;                /* (no marks: CELL_ZOMBIE, CELL_HUMAN) */
    memcpy(col, colc + j0 * g, n);
    return 0;
}

/* ---- the log: frames timed ---- */

#define LOG_FRAMES 50                    /* a line every so many */
#define TURN_SKIP 5                      /* each turn's first few not counted (the change, the buffers drawn afresh) */

static void stat_clear(PiAccel *a)
{
    a->st_n = a->st_gaps = 0;
    a->st_period = a->st_ms = a->st_maths = a->st_send = a->st_wait = a->st_figs = 0;
    a->st_rd = a->st_wr = a->st_sent = 0;
}

/* the means since the last line: the Next's whole frame (from one camera to the next: what it runs at), and where the
 * Pi's time in it went.  waiting: the Pi waiting for the Next to move the figures */
static int by_size(const void *p, const void *q)
{
    float a = *(const float *)p, b = *(const float *)q;
    return (a > b) - (a < b);
}

static void stat_say(PiAccel *a)
{
    char msg[500];
    double n = a->st_n, p = a->st_gaps ? a->st_period / a->st_gaps : 0;
    if (!a->st_n)
        return;
    int g = a->st_gaps < ST_MAX ? a->st_gaps : ST_MAX, over = 0;
    double most = 0, slowest = 0;        /* (how even: 95% of the frames under, the slowest, how many past 50 fps) */
    if (g) {
        qsort(a->st_gap, (size_t)g, sizeof a->st_gap[0], by_size);
        most = a->st_gap[(g * 95 + 99) / 100 - 1];
        slowest = a->st_gap[g - 1];
        for (int k = 0; k < g; k++)
            over += a->st_gap[k] > 20;
    }
    snprintf(msg, sizeof msg, "%s: %d frames, %.1f ms each (%.1f fps), 95%% within %.1f, slowest %.1f, %d over 20; the Pi %.1f ms: buildings %.1f, view %.1f, "
             "waiting %.1f, figures and list %.1f; the link: %.0f bytes read, %.0f written (view %.0f); "
             "%lu errors", a->fill ? "Pi draws" : a->cull ? "Pi's maths" : "whole list", a->st_n, p,
             p > 0 ? 1000 / p : 0, most, slowest, over, a->st_ms / n, a->st_maths / n, a->st_send / n, a->st_wait / n, a->st_figs / n,
             a->st_rd / n, a->st_wr / n, a->st_sent / n, a->errors);
    say(a, msg);
    stat_clear(a);
}

static void stat_add(PiAccel *a, int seq)
{
    double gap = a->t0 - a->t_start;
    int next = ((seq - a->st_seq) & 255) == 1;
    a->t_start = a->t0;
    a->st_seq = seq;
    unsigned long rd = a->d->rd_bytes - a->rd0, wr = a->d->wr_bytes - a->wr0;
    a->rd0 = a->d->rd_bytes;
    a->wr0 = a->d->wr_bytes;
    a->turn++;
    if (a->st_skip > 0) {
        a->st_skip--;
        return;
    }
    if (next && gap < 1000) {            /* (the frame before this one's: not over a pause) */
        if (a->st_gaps < ST_MAX)
            a->st_gap[a->st_gaps] = (float)gap;
        a->st_period += gap;
        a->st_gaps++;
    }
    a->st_n++;
    a->st_ms += a->last_ms;
    a->st_maths += a->t_maths;
    a->st_send += a->t_send;
    a->st_wait += a->t_wait;
    a->st_figs += a->t_figs;
    a->st_rd += rd;
    a->st_wr += wr;
    a->st_sent += a->fill ? a->last_sent : 0;
    if (!a->compare && a->st_n >= (a->quiet ? a->quiet_frames : LOG_FRAMES))
        stat_say(a);
}

/* the frame over: the stats, the error code, DoneSeq, then the status */
static PollResult finish_frame(PiAccel *a, int seq, int len, int polys)
{
    int status, error = 0;
    if (len >= 0) {
        a->frames++;
        status = ST_DONE;
    } else {
        status = ST_ERROR;
        error = len == -3 ? ERR_BAD_MAILBOX : len == -1 ? ERR_LIST_FULL : ERR_INTERNAL;
        if (len == -1)
            say(a, "list full");
        else if (len == -2)
            say(a, "internal: a polygon of more than 15 corners");
        if (len != -5)                   /* (-5: the game gave the frame up: not an error of ours) */
            a->errors++;
        polys = 0;
    }
    a->last_ms = now_ms() - a->t0;
    a->last_polys = polys;
    unsigned ms = a->last_ms > 0xFFFF ? 0xFFFF : (unsigned)a->last_ms;
    unsigned st[4] = {ms, a->frames & 0xFFFF, a->errors & 0xFFFF, polys > 0xFFFF ? 0xFFFF : (unsigned)polys};
    uint8_t sb[8];
    for (int k = 0; k < 4; k++) {
        sb[2 * k] = st[k] & 255;
        sb[2 * k + 1] = st[k] >> 8;
    }
    uint8_t eb = (uint8_t)error, qb = (uint8_t)seq, tb = (uint8_t)status;
    if (dbg_queue_sram(a->d, MAILBOX + MB_STATS, sb, 8) || dbg_queue_sram(a->d, MAILBOX + MB_ERROR, &eb, 1) ||
        dbg_queue_sram(a->d, MAILBOX + MB_DONE_SEQ, &qb, 1) ||     /* before the status: the Z80 reads DoneSeq first */
        dbg_queue_sram(a->d, MAILBOX + MB_STATUS, &tb, 1) || dbg_flush(a->d))
        return P_LINK;
    a->light = 0;                        /* (the next poll the whole header: new settings, the other way's turn) */
    a->have_seq = 1;
    a->last_seq = seq;
    a->pending = 0;
    if (status == ST_DONE)
        stat_add(a, seq);
    return status == ST_DONE ? P_DONE : P_ERROR;
}

/* a list into the mailbox: 0, or -4 the link */
static int put_list(PiAccel *a, const uint8_t *list, int len)   /* (sent with the frame's end: finish_frame) */
{
    uint8_t ll[2] = {len & 255, len >> 8};
    if (dbg_queue_sram(a->d, MAILBOX + MB_LIST, list, (size_t)len) || dbg_queue_sram(a->d, MAILBOX + MB_LIST_LEN, ll, 2))
        return -4;
    return 0;
}

static uint8_t list[MB_LIST_MAX - MB_LIST];

/* --fill, delta: what the Pi knows of each Layer 2 buffer (by its first 8K page): a copy of it as the Pi left
 * it, and the pixels drawn over since (the figures, rounds and particles, the sights: drawn again next time) */
typedef struct {
    int page, valid, used;
    uint8_t img[192 * 256];
    uint8_t dirty[192 * 256];            /* 1: drawn over since (by the Z80, or from the second list) */
} Copy;
static Copy copies[2];
static int copy_tick;

static Copy *copy_for(int page)
{
    Copy *c = NULL;
    for (int k = 0; k < 2; k++)
        if (copies[k].page == page && copies[k].used)
            c = &copies[k];
    if (!c) {                            /* a new page: the copy used longest ago */
        c = copies[0].used <= copies[1].used ? &copies[0] : &copies[1];
        c->page = page;
        c->valid = 0;
    }
    c->used = ++copy_tick;
    return c;
}

static void mark(Copy *c, int view_h, int x0, int y0, int x1, int y1)   /* (the corners either way round) */
{
    if (x0 > x1) { int t = x0; x0 = x1; x1 = t; }
    if (y0 > y1) { int t = y0; y0 = y1; y1 = t; }
    if (x1 > 255)
        x1 = 255;
    for (int y = y0; y <= y1 && y < view_h; y++)
        memset(c->dirty + y * 256 + x0, 1, (size_t)(x1 - x0 + 1));
}

/* The boxes the Z80 drew in last frame after the Pi's lists (pi_end): marked in that buffer's copy */
static int read_dirty(PiAccel *a, const Header *h)
{
    enum { HEAD = MB_DIRTY - MB_DIRTY_PAGE, FIRST = 20 };   /* (the sights' boxes in one go) */
    uint8_t d[HEAD + 255 * 4];
    if (dbg_read_sram(a->d, MAILBOX + MB_DIRTY_PAGE, d, HEAD + FIRST * 4))
        return -4;
    int n = d[1];
    if (n > (MB_SIZE - MB_DIRTY) / 4)
        n = (MB_SIZE - MB_DIRTY) / 4;
    if (n > FIRST && dbg_read_sram(a->d, MAILBOX + MB_DIRTY + FIRST * 4, d + HEAD + FIRST * 4, (size_t)(n - FIRST) * 4))
        return -4;
    for (int k = 0; k < 2; k++)
        if (copies[k].used && copies[k].page == d[0])
            for (const uint8_t *q = d + HEAD; q < d + HEAD + n * 4; q += 4)
                mark(&copies[k], h->view_h, q[0], q[1], q[2], q[3]);
    return 0;
}

/* the marked rows' changes (need) as pixels, in runs merged over gaps up to a->gap bytes (cheaper than another
 * transfer; their pixels are the buffer's already, so sending them changes nothing); 0, or -4 */
static unsigned long rows_tx;            /* send_rows' transfers (--measure-nv) */

/* --measure-nv: rows marked in rows, the changes (need) as transfers by the gap rule (tx), their bytes, and as
 * packed runs (each a run of one colour among the changes: 2 bytes each, and 2 a row) */
static void measure_rows(const PiAccel *a, const uint8_t *need, const uint8_t *rows, int view_h,
                         unsigned long *tx, unsigned long *bytes, unsigned long *runs, unsigned long *nrows)
{
    for (int y = 0; y < view_h; y++) {
        if (!rows[y])
            continue;
        size_t i = (size_t)y * 256, n = i + 256;
        int any = 0;
        while (i < n) {
            if (!need[i]) {
                i++;
                continue;
            }
            any = 1;
            size_t s0 = i, e = i;
            for (; i < n && i - e <= (size_t)a->gap; i++)
                if (need[i])
                    e = i;
            e++;
            (*tx)++;
            *bytes += e - s0;
            i = e;
        }
        for (size_t k = (size_t)y * 256; k < n; k++)
            if (need[k] && (k == (size_t)y * 256 || !need[k - 1] || buf[k - 1] != buf[k]))
                (*runs)++;
        *nrows += (unsigned long)any;
    }
}

static int send_rows(PiAccel *a, uint32_t base, const uint8_t *need, const uint8_t *rows, int view_h, size_t *sent)
{
    for (int y = 0; y < view_h; y++) {
        if (!rows[y])
            continue;
        int y1 = y;
        while (y1 + 1 < view_h && rows[y1 + 1])
            y1++;
        size_t i = (size_t)y * 256, n = (size_t)(y1 + 1) * 256;
        while (i < n) {
            if (!need[i]) {
                i++;
                continue;
            }
            size_t s0 = i, e = i;
            for (; i < n && i - e <= (size_t)a->gap; i++)   /* to the last change within gap of the one before */
                if (need[i])
                    e = i;
            e++;
            if (dbg_queue_sram(a->d, base + (uint32_t)s0, buf + s0, e - s0))
                return -4;
            rows_tx++;
            *sent += e - s0;
            i = e;
        }
        y = y1;
    }
    return 0;
}

/* --fill: the view drawn here (buf) into the shadow Layer 2 (rows 0 to VIEW_H - 1): only what differs from the Pi's
 * copy of that buffer, or has been drawn over since, as a list for the Z80 (rows too broken up, as pixels); all of it
 * as pixels if the copy is unknown (the Pi restarted), or with --no-delta.  Then the list's end and ViewSeq: the Z80
 * may draw it.  0, -3, -4 */
static int send_view(PiAccel *a, const Header *h, int seq)
{
    static uint8_t need[192 * 256];
    int page = h->canvas_page, last = page + (h->view_h - 1) / 32;
    if (page < 16 || last > 223 || (page <= 0x0E && last >= 0x0A)) {
        char msg[96];
        snprintf(msg, sizeof msg, "bad mailbox: canvas page %d", page);
        say(a, msg);
        return -3;
    }
    double t1 = now_ms();
    size_t n = (size_t)h->view_h * 256;
    uint32_t base = page_address((unsigned)page, 0);
    if (read_dirty(a, h))
        return -4;
    Copy *c = copy_for(page);
    if (h->cleared) {                    /* the Z80 cleared it (DMA): the sky and the ground, its horizon */
        int sky = h->horizon + ((h->flags & FLAG_WALL) ? 1 : 0);
        if (sky > h->view_h)
            sky = h->view_h;
        memset(c->img, h->sky, (size_t)sky * 256);
        memset(c->img + sky * 256, h->ground, (size_t)(h->view_h - sky) * 256);
        memset(c->dirty, 0, sizeof c->dirty);
        c->valid = 1;
    }
    size_t sent = 0;
    int len = 0;
    if (a->delta && c->valid) {
        uint8_t raw[192];
        memset(raw, 0, sizeof raw);
        for (size_t k = 0; k < n; k += 4) {              /* (4 at a time: most of it is as it was) */
            uint32_t b, i, m;
            memcpy(&b, buf + k, 4);
            memcpy(&i, c->img + k, 4);
            memcpy(&m, c->dirty + k, 4);
            if (b != i)
                for (size_t q = k; q < k + 4; q++)
                    need[q] = (uint8_t)(c->dirty[q] | (buf[q] != c->img[q]));
            else
                memcpy(need + k, &m, 4);
        }
        len = encode_changes(buf, need, h->view_h, raw, list, (size_t)a->list_room, &a->last_changes);
        if (len < 0) {                   /* (too much for the list) */
            len = 0;
            memset(raw, 1, sizeof raw);
        } else if (a->runs) {            /* rows too broken up: as runs, while there's room (then as pixels) */
            int rows;
            len += encode_runs(buf, need, h->view_h, raw, list + len, (size_t)a->list_room - (size_t)len, &rows);
            a->last_runs = rows;
        }
        int m = a->measure && h->vision == VM_NV_GREEN;
        unsigned long tx0 = rows_tx;
        size_t sent0 = sent;
        if (m) {                         /* the changes' raw rows as packed runs (the list: one transfer) */
            unsigned long t = 0, b = 0, dummy = 0;
            measure_rows(a, need, raw, h->view_h, &t, &b, &a->m_runs, &a->m_rrows);
            static uint8_t every[192];
            memset(every, 1, sizeof every);
            t = b = 0;
            measure_rows(a, need, every, h->view_h, &t, &b, &a->m_aruns, &a->m_arows);
            (void)dummy;
        }
        if (send_rows(a, base, need, raw, h->view_h, &sent))
            return -4;
        if (m) {                         /* now, and the Next clearing it black then all that isn't sent */
            a->m_frames++;
            a->m_tx += rows_tx - tx0;
            a->m_raw += sent - sent0;
            a->m_list += (unsigned long)len;
            static uint8_t nb[192 * 256], all[192];
            int sky = h->horizon + ((h->flags & FLAG_WALL) ? 1 : 0);
            if (sky > h->view_h)
                sky = h->view_h;
            int sc = (h->flags & FLAG_WALL) ? NV_FACE : h->sky;
            int gc = NV_FACE;
            for (size_t k = 0; k < n; k++)
                nb[k] = buf[k] != ((int)(k / 256) < sky ? sc : gc);
            memset(all, 1, sizeof all);
            measure_rows(a, nb, all, h->view_h, &a->m_btx, &a->m_bbytes, &a->m_bruns, &a->m_brows);
            {
                char msg[256];
                double f = (double)a->m_frames;
                snprintf(msg, sizeof msg, "measure-nv: %lu frames: now %.0f transfers %.0f bytes, list %.0f; "
                         "runs %.0f in %.0f rows; cleared: %.0f transfers %.0f bytes, runs %.0f in %.0f rows; "
                         "every changed row as runs: %.0f in %.0f rows",
                         a->m_frames, a->m_tx / f, a->m_raw / f, a->m_list / f, a->m_runs / f, a->m_rrows / f,
                         a->m_btx / f, a->m_bbytes / f, a->m_bruns / f, a->m_brows / f, a->m_aruns / f, a->m_arows / f);
                say(a, msg);
            }
        }
    } else {
        if (dbg_write_sram(a->d, base, buf, n))
            return -4;
        sent = n;
    }
    list[len++] = LIST_END;
    uint8_t ready[3] = {(uint8_t)(MB_LIST + len), (uint8_t)((MB_LIST + len) >> 8), (uint8_t)seq};
    if (dbg_queue_sram(a->d, MAILBOX + MB_LIST, list, (size_t)len) ||
        dbg_queue_sram(a->d, MAILBOX + MB_LIST2, ready, 3) || dbg_flush(a->d))          /* (ViewSeq last: the bytes go in order) */
        return -4;
    a->list2 = MB_LIST + len;
    sent += (size_t)len;
    memcpy(c->img, buf, n);              /* the buffer as it will be */
    memset(c->dirty, 0, sizeof c->dirty);
    c->valid = 1;
    a->pixels_bytes += sent;
    a->last_sent = sent;
    a->t_send = now_ms() - t1;
    return 0;
}

/* --fill: what the second list draws over this buffer: drawn again next time */
static void mark_drawn(const Header *h)
{
    Copy *c = NULL;
    for (int k = 0; k < 2; k++)
        if (copies[k].used && copies[k].page == h->canvas_page)
            c = &copies[k];
    if (!c)
        return;
    for (int k = 0; k < fframe.n; k++)
        mark(c, h->view_h, fframe.e[k].x0, fframe.e[k].y0, fframe.e[k].x1, fframe.e[k].y1);
    for (int k = 0; k < shots.nlines; k++)
        mark(c, h->view_h, shots.lines[k].x0, shots.lines[k].y0, shots.lines[k].x1, shots.lines[k].y1);
    for (int k = 0; k < shots.nparts; k++) {
        const Part *p = &shots.parts[k];
        mark(c, h->view_h, p->x, p->y, p->x + p->size - 1, p->y + p->size - 1);
    }
}

/* the rounds, the particles and the list's end after len bytes of out; the length, or -1 */
static int put_shots(uint8_t *out, size_t len, size_t cap)
{
    for (int k = 0; k < shots.nlines; k++) {
        const Line *l = &shots.lines[k];
        if (len + 6 > cap)
            return -1;
        out[len++] = LIST_LINE;
        out[len++] = l->x0;
        out[len++] = l->y0;
        out[len++] = l->x1;
        out[len++] = l->y1;
        out[len++] = l->col;
    }
    for (int k = 0; k < shots.nparts;) {  /* in their order (some lie over others), one size to an entry */
        int n = 1, size = shots.parts[k].size;
        while (k + n < shots.nparts && shots.parts[k + n].size == size)
            n++;
        if (len + 3 + 3 * (size_t)n > cap)
            return -1;
        out[len++] = LIST_PARTS;
        out[len++] = (uint8_t)size;
        out[len++] = (uint8_t)n;
        for (; n > 0; n--, k++) {
            out[len++] = shots.parts[k].x;
            out[len++] = shots.parts[k].y;
            out[len++] = shots.parts[k].col;
        }
    }
    if (len + 1 > cap)
        return -1;
    out[len++] = LIST_END;
    return (int)len;
}

/* Stage A (as soon as the camera is posted, while the Next moves the figures): the buildings, filled here to see
 * which pixels each owns; with --fill the view drawn and sent too */
static PollResult stage_a(PiAccel *a, const Header *h, int seq)
{
    a->h = *h;                           /* (for stage B) */
    if (put1(a, MB_STATUS, ST_BUSY))
        return P_LINK;
    a->t0 = now_ms();
    int r = check_header(a, h);
    if (r < 0)
        return finish_frame(a, seq, r, 0);
    if (setup_view(a, h, 1))
        return P_LINK;
    city_frame(&view, &city, &bframe);  /* (no marks in the copy: the buildings alone) */
    int grey = a->grey_roofs ? h->grey : -1;
    if (a->fill) {
        int sky = view.horizon + ((h->flags & FLAG_WALL) ? 1 : 0);
        if (sky > h->view_h)
            sky = h->view_h;
        int nvw = h->vision == VM_NV_GREEN && (h->flags & FLAG_WALL);  /* (night vision: the wall above the
                                                                        * horizon black, as its near cells) */
        int mw = (h->vision == VM_NV_MONO || h->vision == VM_THERMAL) && (h->flags & FLAG_WALL);   /* (the far
                                                                       * wall's shade) */
        memset(buf, nvw ? NV_FACE : mw ? MONO_RAMP(MONO_WALL(8)) : h->sky, (size_t)sky * 256);
        int dark = h->vision == VM_NV_GREEN;   /* (night vision green: the roads black, no street dots) */
        memset(buf + sky * 256, dark ? NV_FACE : h->ground, (size_t)(h->view_h - sky) * 256);
        if (!dark)
            city_dots(&view, &city, h->dot_r, h->dot, buf);
    }
    fill_windows(view.win_far > 0 ? &view : NULL);
    fill_nv(a->fill && h->vision == VM_NV_GREEN);   /* (night vision, green: the buildings as outlines) */
    fill_mono(a->fill && (h->vision == VM_NV_MONO || h->vision == VM_THERMAL));  /* (by distance) */
    if (h->vision != a->last_vision) {   /* (a change of vision mode: in the log, quiet or not) */
        static const char *const names[] = {"normal", "night vision green (the Pi drawing: outlines)",
                                            "night vision monochrome (the Pi drawing: by distance)",
                                            "thermal (the Pi drawing: by distance)"};
        char msg[80];
        snprintf(msg, sizeof msg, "vision: %s", h->vision < 4 ? names[h->vision] : "?");
        if (a->last_vision >= 0 || h->vision)
            say(a, msg);
        a->last_vision = h->vision;
    }
    fill_frame(&bframe, h->view_h, a->fill ? grey : -1, buf, owner);
    a->t_maths = now_ms() - a->t0;
    a->t_send = 0;
    if (a->fill) {
        r = send_view(a, h, seq);
        if (r == -4)
            return P_LINK;
        if (r < 0)
            return finish_frame(a, seq, r, 0);
    }
    a->pending = 1;
    a->pend_seq = seq;
    a->t_wait = now_ms();
    return P_WAITING;
}

/* Stage B (the figures have moved: FigsSeq = FrameSeq): placed, then the list (--fill: the second) */
static PollResult stage_b(PiAccel *a, const Header *h)
{
    int seq = a->pend_seq, len;
    double t1 = now_ms();
    a->t_wait = t1 - a->t_wait;
    if (read_figs(a, h))
        return P_LINK;
    if (a->fill) {
        size_t cap = (size_t)(MB_LIST_MAX - a->list2);
        len = encode_figs(&fframe, shots.placed, &bframe, h->view_h, buf, owner, list, cap, &a->last_figs,
                          &a->last_redo);
        if (len >= 0)
            len = put_shots(list, (size_t)len, cap);
        if (len >= 0) {
            mark_drawn(h);
            if (dbg_queue_sram(a->d, MAILBOX + (unsigned)a->list2, list, (size_t)len))
                return P_LINK;
        }
        a->t_figs = now_ms() - t1;
        return finish_frame(a, seq, len, bframe.polys);
    }
    merge_figs(&bframe, &fframe, &frame);
    if (frame.full)
        return finish_frame(a, seq, -1, 0);
    /* the dots first (behind everything), then what shows */
    static uint8_t pts[1024][2];
    int nd = city_dots_list(&view, &city, h->dot_r, pts, 1024);
    size_t d = 0;
    for (int k = 0; k < nd; k += 255) {
        int m = nd - k < 255 ? nd - k : 255;
        list[d++] = LIST_DOTS;
        list[d++] = (uint8_t)m;
        for (int q = 0; q < m; q++) {
            list[d++] = pts[k + q][0];
            list[d++] = pts[k + q][1];
        }
    }
    len = -1;
    if (a->strips) {
        len = encode_strips(&frame, shots.placed, &bframe, h->view_h, owner, list + d, sizeof list - d, &a->last_figs,
                            &a->last_redo);
        if (len >= 0)
            len = put_shots(list, d + (size_t)len, sizeof list);
    }
    if (len == -1) {                     /* (too many strips for the mailbox: the polygons) */
        len = encode_visible(&frame, shots.placed, &bframe, h->view_h, owner, list + d, sizeof list - d,
                             &a->last_figs, &a->last_redo);
        if (len >= 0)
            len = put_shots(list, d + (size_t)len, sizeof list);
    }
    if (len >= 0 && put_list(a, list, len))
        return P_LINK;
    a->t_figs = now_ms() - t1;
    return finish_frame(a, seq, len, frame.polys);
}

/* --no-cull: the whole frame at once, once the figures have moved, the map's rows read fresh (as the Python) */
static PollResult whole_frame(PiAccel *a, const Header *h, int seq)
{
    if (put1(a, MB_STATUS, ST_BUSY))
        return P_LINK;
    a->t0 = now_ms();
    int r = check_header(a, h);
    if (r < 0)
        return finish_frame(a, seq, r, 0);
    if (setup_view(a, h, 0))
        return P_LINK;
    city_frame(&view, &city, &frame);
    a->t_maths = now_ms() - a->t0;
    int len = encode_list(&frame, list, sizeof list);
    if (len >= 0 && put_list(a, list, len))
        return P_LINK;
    return finish_frame(a, seq, len, frame.polys);
}

#define FULL_POLLS 20                    /* one poll in so many reads the whole header (new settings, no frames posted) */

PollResult accel_poll(PiAccel *a)
{
    uint8_t raw[MB_HEADER];
    if (a->light && ++a->polls < FULL_POLLS) {           /* most polls: has anything happened? */
        if (dbg_read_sram(a->d, MAILBOX, raw, MB_POLL))
            return P_LINK;
        if (!memcmp(raw + MB_MAGIC_AT, "ZPPI", 4) && raw[MB_VERSION_AT] == MB_VERSION &&
            raw[MB_PRESENT] == (a->fill ? FILL_MARK : a->cull ? DOTS_MARK : PRESENT_MARK)) {
            if (a->pending) {
                if (raw[MB_COMMAND] == CMD_DRAW && raw[MB_FRAME_SEQ] == a->pend_seq) {
                    if (raw[MB_FIGS_SEQ] != a->pend_seq)
                        return P_WAITING;
                    uint8_t fl[2];       /* the figures are there: all that's new in the header is their length */
                    if (dbg_read_sram(a->d, MAILBOX + MB_FIGS_LEN, fl, 2))
                        return P_LINK;
                    a->h.figs_len = fl[0] | fl[1] << 8;
                    return stage_b(a, &a->h);
                }
            } else if (raw[MB_STATUS] != ST_READY || raw[MB_COMMAND] != CMD_DRAW ||
                       (a->have_seq && raw[MB_FRAME_SEQ] == a->last_seq)) {
                return P_IDLE;
            }
        }
    }
    a->light = a->polls = 0;
    if (dbg_read_sram(a->d, MAILBOX, raw, MB_HEADER))
        return P_LINK;
    int seq = raw[MB_FRAME_SEQ];
    if (memcmp(raw + MB_MAGIC_AT, "ZPPI", 4) != 0 || raw[MB_VERSION_AT] != MB_VERSION) {
        a->have_seq = a->pending = a->have_map = a->have_cfg = 0;
        return P_NO_GAME;
    }
    if (!a->pending && (!a->have_cfg || raw[MB_CFG_SEQ] != a->cfg_seq)) {
        /* the Next's settings (a new level): the SPI clocks, quiet, filling */
        a->have_cfg = 1;
        a->cfg_seq = raw[MB_CFG_SEQ];
        unsigned up = raw[MB_CFG_UP] | raw[MB_CFG_UP + 1] << 8, down = raw[MB_CFG_DOWN] | raw[MB_CFG_DOWN + 1] << 8;
        if (up >= 0x0020 && up <= 0x3200)                /* (0.125 to 50 MHz) */
            a->d->read_hz = (uint32_t)(up * 1000000.0 / 256);
        if (down >= 0x0020 && down <= 0x3200)
            a->d->write_hz = (uint32_t)(down * 1000000.0 / 256);
        a->grey_roofs = raw[MB_CFG_FILL] != 0 && !a->true_roofs;  /* (the Pi drawing: its roofs mid grey, to see
                                                                   * it is; --true-roofs: not) */
        int wc = raw[MB_CFG_WIN];         /* PI WINDOWS: to so many cells; 0 none */
        a->windows = a->win_force >= 0 ? a->win_force : wc != 0;
        if (!a->win_far_set && wc)
            a->win_far = wc * CELL;
        int fill = raw[MB_CFG_FILL] != 0;
        a->compare = raw[MB_CFG_FILL] == 2 && a->cull;
        a->quiet = raw[MB_CFG_QUIET] != 0 && !a->compare;   /* (comparing is for its log) */
        a->turn = 0;
        a->st_skip = TURN_SKIP;
        stat_clear(a);
        char msg[200];
        char wins[60] = "no windows";
        if (a->windows)
            snprintf(wins, sizeof wins, "windows to %d units (%.1f cells)", a->win_far, a->win_far / (double)CELL);
        snprintf(msg, sizeof msg, "settings: reading at %.2f MHz, writing at %.2f MHz, %s, %s, %s",
                 a->d->read_hz / 1e6, a->d->write_hz / 1e6, a->quiet ? "quiet" : "logging",
                 a->compare ? "comparing: the Pi drawing the view, then its maths only, by turns"
                 : fill ? "the Pi drawing the view" : "the Next drawing", wins);
        say(a, msg);                     /* (quiet or not: an empty log is a Pi that never met the game) */
        if (a->cull)                     /* (drawing changes hands: the mark below, frames by the old one let go) */
            a->fill = fill;
    }
    if (a->compare && !a->pending && a->turn >= a->turn_frames) {       /* the other way's turn */
        stat_say(a);
        a->fill = !a->fill;
        a->turn = 0;
        a->st_skip = TURN_SKIP;
        stat_clear(a);
    }
    uint8_t mark = a->fill ? FILL_MARK : a->cull ? DOTS_MARK : PRESENT_MARK;
    if (raw[MB_PRESENT] != mark) {
        a->pending = 0;
        if (raw[MB_PRESENT] == 0)        /* a new game (pi_init clears it at start-up); else only the mark changes */
            a->have_seq = a->have_map = 0;
        return put1(a, MB_PRESENT, mark) ? P_LINK : P_ATTACHED;
    }
    if (a->pending) {
        if (raw[MB_COMMAND] != CMD_DRAW || seq != a->pend_seq)
            return finish_frame(a, a->pend_seq, -5, 0);  /* the game gave it up (GAME OVER, a time out) */
        if (raw[MB_FIGS_SEQ] != a->pend_seq) {
            a->light = 1;
            return P_WAITING;
        }
        header_read(&a->h, raw);
        return stage_b(a, &a->h);
    }
    a->light = 1;                        /* (all as it should be) */
    if (raw[MB_STATUS] != ST_READY || raw[MB_COMMAND] != CMD_DRAW || (a->have_seq && seq == a->last_seq))
        return P_IDLE;
    if (raw[MB_MODE] != mark)            /* posted under another mark (it changed since): the Next draws it, as */
        return finish_frame(a, seq, -5, 0);  /* it chose by that mark */
    Header h;
    header_read(&h, raw);
    if (!a->cull && !a->fill) {
        if (raw[MB_FIGS_SEQ] != seq)
            return P_IDLE;               /* (the figures still moving) */
        return whole_frame(a, &h, seq);
    }
    return stage_a(a, &h, seq);
}
