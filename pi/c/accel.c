/* The Pi's side of the handshake (accel.py): accel_poll does one step, so the same code runs forever on the Pi
 * (main.c) or a step at a time under the tests (the pipe transport). */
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
}

const char *poll_name(PollResult r)
{
    static const char *names[] = {"no game", "attached", "idle", "done", "error", "link"};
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

/* the frame's list into list (the mailbox's room); its length, or -1 list full, -2 internal, -3 bad mailbox,
 * -4 the link */
static int work(PiAccel *a, const Header *h, uint8_t *list, size_t cap, int *polys)
{
    static uint8_t map[GRID_MAX * GRID_MAX], col[GRID_MAX * GRID_MAX];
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
    View v;
    view_init(&v, h);
    int g = h->grid;
    int j0 = v.cz - v.r - 1, j1 = v.cz + v.r + 1;     /* the rows in view, and one each side (nb_cover) */
    if (j0 < 0)
        j0 = 0;
    if (j1 > g - 1)
        j1 = g - 1;
    City c = {&v, map, col, j0, j1, h->htab};
    if (j0 <= j1) {
        size_t n = (size_t)(j1 - j0 + 1) * g;
        if (dbg_read_sram(a->d, page_address(h->map_page, h->map_at + j0 * g), map, n) ||
            dbg_read_sram(a->d, page_address(h->map_page, h->col_at + j0 * g), col, n))
            return -4;
    }
    int len = city_frame(&v, &c, list, cap, polys);
    if (len == -1) {
        say(a, "list full");
    } else if (len == -2) {
        say(a, "internal: a polygon of more than 15 corners");
    }
    return len;
}

static PollResult do_frame(PiAccel *a, const Header *h, int frame_seq)
{
    static uint8_t list[MB_SIZE - MB_LIST];
    if (put1(a, MB_STATUS, ST_BUSY))
        return P_LINK;
    double t0 = now_ms();
    int polys = 0, status, error;
    int len = work(a, h, list, sizeof list, &polys);
    if (len == -4)
        return P_LINK;
    if (len >= 0) {
        uint8_t ll[2] = {len & 255, len >> 8};
        if (dbg_write_sram(a->d, MAILBOX + MB_LIST, list, len) || dbg_write_sram(a->d, MAILBOX + MB_LIST_LEN, ll, 2))
            return P_LINK;
        a->frames++;
        status = ST_DONE;
        error = 0;
    } else {
        status = ST_ERROR;
        error = len == -3 ? ERR_BAD_MAILBOX : len == -1 ? ERR_LIST_FULL : ERR_INTERNAL;
        a->errors++;
        polys = 0;
    }
    a->last_ms = now_ms() - t0;
    a->last_polys = polys;
    unsigned ms = a->last_ms > 0xFFFF ? 0xFFFF : (unsigned)a->last_ms;
    unsigned st[4] = {ms, a->frames & 0xFFFF, a->errors & 0xFFFF, polys > 0xFFFF ? 0xFFFF : (unsigned)polys};
    uint8_t sb[8];
    for (int k = 0; k < 4; k++) {
        sb[2 * k] = st[k] & 255;
        sb[2 * k + 1] = st[k] >> 8;
    }
    if (dbg_write_sram(a->d, MAILBOX + MB_STATS, sb, 8) || put1(a, MB_ERROR, (uint8_t)error) ||
        put1(a, MB_DONE_SEQ, (uint8_t)frame_seq) ||    /* before the status: the Z80 reads DoneSeq first */
        put1(a, MB_STATUS, (uint8_t)status))
        return P_LINK;
    a->have_seq = 1;
    a->last_seq = frame_seq;
    return status == ST_DONE ? P_DONE : P_ERROR;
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
    if (raw[MB_PRESENT] != PRESENT_MARK) {       /* a new game (pi_init clears it at start-up) */
        a->have_seq = 0;
        return put1(a, MB_PRESENT, PRESENT_MARK) ? P_LINK : P_ATTACHED;
    }
    int seq = raw[MB_FRAME_SEQ];
    if (raw[MB_STATUS] != ST_READY || raw[MB_COMMAND] != CMD_DRAW || (a->have_seq && seq == a->last_seq))
        return P_IDLE;
    Header h;
    header_read(&h, raw);
    return do_frame(a, &h, seq);
}
