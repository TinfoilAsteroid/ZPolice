/* The Pi's side of the handshake (accel.py): accel_poll does one step, so the same code runs forever on the Pi
 * (main.c) or a step at a time under the tests (the pipe transport).
 *
 * The default (marked present with PRESENT_MARK): the maths, and the occlusion: the frame rasterised here, as
 * fill_poly would, only to see which polygon each pixel ends with; the list has only the polygons that show and
 * the figure cells not wholly hidden, and the Z80 draws the view from it (fill.c, encode_visible).  --no-cull: the
 * whole list, as the Python's.  --fill (FILL_MARK): the Pi draws the whole view itself (the sky, the ground, the
 * street dots and the buildings) and sends it into the shadow Layer 2 in one pass; the Z80 neither clears the
 * view nor draws the dots, and gets only the figures' list (encode_figs).  That needs a fast link: 32K a frame. */
#include <stdio.h>
#include <string.h>
#include <time.h>

#include "piaccel.h"

static const uint32_t MAILBOX = SRAM_BASE + MAILBOX_PAGE * 0x2000u;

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
    a->grey_roofs = 0;
    a->own_trig = 1;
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

static Entry entries[MAX_ENTRIES];
static Frame frame = {entries, 0, MAX_ENTRIES, 0, 0};

/* the frame's map rows, camera and figures: kept for the drawing after the maths */
static uint8_t map[GRID_MAX * GRID_MAX], col[GRID_MAX * GRID_MAX];
static View view;
static City city;
#define MAX_FIGS 96
static Fig figs[MAX_FIGS];

/* the monsters and humans the Z80 will draw (its records in the zombie page): where each is, its size and its
 * cell, so a figure cell's rectangle on the screen is tight (fill.c); 0, or -4 the link */
static int read_figs(PiAccel *a, const Header *h)
{
    static uint8_t zr[64 * 40], hr[64 * 20];
    int nz = h->nmon, nh = h->human_max;
    city.nfigs = 0;
    if (h->zrec < 31 || h->hrec < 13 || (size_t)nz * h->zrec > sizeof zr || (size_t)nh * h->hrec > sizeof hr)
        return 0;                        /* (not the layout this knows: the cells' generous bounds) */
    if (dbg_read_sram(a->d, page_address(h->fig_page, h->zombies_at), zr, (size_t)nz * h->zrec) ||
        dbg_read_sram(a->d, page_address(h->fig_page, h->humans_at), hr, (size_t)nh * h->hrec))
        return -4;
    int n = 0;
    for (int k = 0; k < nz && n < MAX_FIGS; k++) {      /* zombie records: +0,1 x, +2,3 z (8.8 cells = world
                                                         * units), +10 active, +15 type, +21,22 feet */
        const uint8_t *r = zr + k * h->zrec;
        if (!(r[10] & 1))
            continue;
        Fig *f = &figs[n++];
        f->x = r[0] | r[1] << 8;
        f->z = r[2] | r[3] << 8;
        int y = r[21] | r[22] << 8;
        f->y = y & 0x8000 ? y - 0x10000 : y;
        static const int H[7] = {26, 26, 13, 52, 64, 64, 597};   /* ZOMBIE_H, fast, GHOUL_H, LICH_H, ghost,
                                                                  * banshee, DEVIL_H */
        f->h = r[15] < 7 ? H[r[15]] : 64;
        f->hw = f->h / 2 + 16;
        f->cell = r[3] * 64 + r[1];      /* (zombie_cell: its x and z cells) */
    }
    for (int k = 0; k < nh && n < MAX_FIGS; k++) {      /* humans: +0,1 x, +2,3 z, +4,5 feet, +6 state, +11,12
                                                         * the cell marked */
        const uint8_t *r = hr + k * h->hrec;
        if (r[6] == 0 || r[11] == 0xFF)
            continue;
        Fig *f = &figs[n++];
        f->x = r[0] | r[1] << 8;
        f->z = r[2] | r[3] << 8;
        int y = r[4] | r[5] << 8;
        f->y = y & 0x8000 ? y - 0x10000 : y;
        f->h = 32;
        f->hw = 24;
        f->cell = r[12] * 64 + r[11];
    }
    city.nfigs = n;
    return 0;
}

/* the frame's entries (frame), from the camera in the header and the map's rows in view: 0, -3 bad mailbox, -4
 * the link */
static int work(PiAccel *a, const Header *h)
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
    view_init(&view, h, a->own_trig);
    int g = h->grid;
    int j0 = view.cz - view.r - 1, j1 = view.cz + view.r + 1;   /* the rows in view, and one each side */
    if (j0 < 0)
        j0 = 0;
    if (j1 > g - 1)
        j1 = g - 1;
    City c = {&view, map, col, j0, j1, h->htab, figs, 0};
    city = c;
    if (j0 <= j1) {
        size_t n = (size_t)(j1 - j0 + 1) * g;
        if (dbg_read_sram(a->d, page_address(h->map_page, h->map_at + j0 * g), map, n) ||
            dbg_read_sram(a->d, page_address(h->map_page, h->col_at + j0 * g), col, n))
            return -4;
    }
    if ((a->fill || a->cull) && read_figs(a, h))
        return -4;
    city_frame(&view, &city, &frame);
    return 0;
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
    if (dbg_write_sram(a->d, MAILBOX + MB_STATS, sb, 8) || put1(a, MB_ERROR, (uint8_t)error) ||
        put1(a, MB_DONE_SEQ, (uint8_t)seq) ||          /* before the status: the Z80 reads DoneSeq first */
        put1(a, MB_STATUS, (uint8_t)status))
        return P_LINK;
    a->have_seq = 1;
    a->last_seq = seq;
    return status == ST_DONE ? P_DONE : P_ERROR;
}

/* a list into the mailbox: 0, or -4 the link */
static int put_list(PiAccel *a, const uint8_t *list, int len)
{
    uint8_t ll[2] = {len & 255, len >> 8};
    if (dbg_write_sram(a->d, MAILBOX + MB_LIST, list, (size_t)len) || dbg_write_sram(a->d, MAILBOX + MB_LIST_LEN, ll, 2))
        return -4;
    return 0;
}

static uint8_t list[MB_SIZE - MB_LIST];

/* the whole view drawn here (the sky and the ground as clear_screen does them, the street dots, the buildings),
 * sent into the shadow Layer 2 in one pass (rows 0 to VIEW_H - 1), then the figures' list */
static PollResult draw_view(PiAccel *a, const Header *h, int seq)
{
    static uint8_t buf[192 * 256];
    static uint16_t owner[192 * 256];
    int page = h->canvas_page, last = page + (h->view_h - 1) / 32;
    if (page < 16 || last > 223 || (page <= 0x0E && last >= 0x0A)) {
        char msg[96];
        snprintf(msg, sizeof msg, "bad mailbox: canvas page %d", page);
        say(a, msg);
        return finish_frame(a, seq, -3, 0);
    }
    int sky = view.horizon + ((h->flags & FLAG_WALL) ? 1 : 0);  /* (the wall covers the horizon row too) */
    if (sky > h->view_h)
        sky = h->view_h;
    memset(buf, h->sky, (size_t)sky * 256);
    memset(buf + sky * 256, h->ground, (size_t)(h->view_h - sky) * 256);
    city_dots(&view, &city, h->dot_r, h->dot, buf);
    int grey = a->grey_roofs ? h->grey : -1;
    fill_frame(&frame, h->view_h, grey, buf, owner);
    a->t_maths = now_ms() - a->t0;
    double t1 = now_ms();
    size_t n = (size_t)h->view_h * 256;
    if (dbg_write_sram(a->d, page_address((unsigned)page, 0), buf, n))
        return P_LINK;
    a->pixels_bytes += n;
    a->t_send = now_ms() - t1;
    int len = encode_figs(&frame, h->view_h, grey, owner, list, sizeof list, &a->last_figs, &a->last_redo);
    if (len >= 0 && put_list(a, list, len))
        return P_LINK;
    return finish_frame(a, seq, len, frame.polys);
}

static PollResult do_frame(PiAccel *a, const Header *h, int seq)
{
    if (put1(a, MB_STATUS, ST_BUSY))
        return P_LINK;
    a->t0 = now_ms();
    int r = work(a, h);
    if (r == -4)
        return P_LINK;
    if (r < 0)
        return finish_frame(a, seq, r, 0);
    if (a->fill)
        return draw_view(a, h, seq);
    int len;
    if (a->cull) {                       /* the occlusion: the frame rasterised here only to see what shows */
        static uint8_t buf[192 * 256];
        static uint16_t owner[192 * 256];
        fill_frame(&frame, h->view_h, -1, buf, owner);
        len = encode_visible(&frame, h->view_h, owner, list, sizeof list, &a->last_figs, &a->last_redo);
    } else {
        len = encode_list(&frame, list, sizeof list);
    }
    a->t_maths = now_ms() - a->t0;
    if (len >= 0 && put_list(a, list, len))
        return P_LINK;
    return finish_frame(a, seq, len, frame.polys);
}

PollResult accel_poll(PiAccel *a)
{
    uint8_t raw[MB_HEADER];
    if (dbg_read_sram(a->d, MAILBOX, raw, MB_HEADER))
        return P_LINK;
    if (memcmp(raw + MB_MAGIC_AT, "ZPPI", 4) != 0 || raw[MB_VERSION_AT] != MB_VERSION) {
        a->have_seq = 0;
        return P_NO_GAME;
    }
    uint8_t mark = a->fill ? FILL_MARK : PRESENT_MARK;
    if (raw[MB_PRESENT] != mark) {       /* a new game (pi_init clears it at start-up) */
        a->have_seq = 0;
        return put1(a, MB_PRESENT, mark) ? P_LINK : P_ATTACHED;
    }
    int seq = raw[MB_FRAME_SEQ];
    if (raw[MB_STATUS] != ST_READY || raw[MB_COMMAND] != CMD_DRAW || (a->have_seq && seq == a->last_seq))
        return P_IDLE;
    Header h;
    header_read(&h, raw);
    return do_frame(a, &h, seq);
}
