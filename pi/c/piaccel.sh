#!/bin/sh
# Z-Police's Pi accelerator in C (pi/c), as one script (tools/pi_shar.py: don't edit this).
# On the Pi:  sh piaccel.sh [folder]  writes the source into the folder (/ram/pic if none) and builds it
# (make: gcc, from apk add build-base linux-headers).  Anything after the exit at the end (the padding a
# transfer from the Next may leave) is never read.
set -e
D="${1:-/ram/pic}"
mkdir -p "$D"
cat > "$D/Makefile" <<'ZP_END_OF_FILE'
# Z-Police's Pi accelerator in C (docs/PI_HOWTO.md).  On a Pi:  make  then  ./piaccel
# -ffp-contract=off: no fused multiply-add, so the maths rounds as Python's (the list byte for byte city.py's).
# make static: linked statically, to copy to a Pi that can't compile it (the old NextPi). On AlpineNext: make.
CC ?= gcc
CFLAGS ?= -O2 -Wall -Wextra -std=c99 -D_POSIX_C_SOURCE=200809L -ffp-contract=off
SRC = main.c protocol.c accel.c city.c spi.c pipe.c

piaccel: $(SRC) piaccel.h
	$(CC) $(CFLAGS) -o $@ $(SRC) -lm

static: $(SRC) piaccel.h
	$(CC) $(CFLAGS) -static -o piaccel $(SRC) -lm

clean:
	rm -f piaccel piaccel.exe

.PHONY: clean static
ZP_END_OF_FILE
cat > "$D/piaccel.h" <<'ZP_END_OF_FILE'
/* Z-Police's Pi accelerator in C: the same as the Python package pi/piaccel (docs/PIACCEL.md), for speed on a
 * Pi Zero.  Build on the Pi with make (gcc), run ./piaccel.
 *
 *   protocol.c   the Pi debug interface's commands, over a transport (exchange: n bytes out, n back)
 *   spi.c        the transport on the Pi: /dev/spidev0.0 (Linux only)
 *   pipe.c       a transport over stdin / stdout, for the tests on a PC (tests/test_piaccel.py)
 *   city.c       the maths (city.py): which faces show, clipped and projected, back to front; the list
 *   accel.c      the handshake (accel.py): the mailbox, one poll at a time
 *   main.c       the program
 *
 * The maths is double precision, as Python's floats, and built without fused multiply-add (-ffp-contract=off) and,
 * on x86, with SSE (not the x87's extended precision), so the list is byte for byte Python's.
 */
#ifndef PIACCEL_H
#define PIACCEL_H

#include <stddef.h>
#include <stdint.h>

/* ---- the transport: one call is one chip select; every byte sent clocks one back ---- */
typedef struct Transport {
    int (*exchange)(struct Transport *t, const uint8_t *tx, uint8_t *rx, size_t n);   /* 0: done */
    void (*close)(struct Transport *t);
} Transport;

Transport *spi_open(int bus, int device, uint32_t hz);   /* NULL on failure (a message on stderr) */
Transport *pipe_open(void);

/* ---- protocol.c: the Pi debug interface (core 3.02.04 on) ---- */
#define CMD_VERSION 0xA1
#define CMD_STATUS 0xA2
#define CMD_SRAM_R 0xA7
#define CMD_SRAM_W 0xA8
#define SRAM_BASE 0x40000u               /* 8K page p is at SRAM_BASE + p * 0x2000 */
#define MAX_TRANSFER 4096                /* the most bytes one command may move (spidev's buffer) */

typedef struct {
    Transport *t;
    unsigned long commands, bytes;
} PiDebug;

uint32_t page_address(unsigned page, unsigned offset);
int dbg_version(PiDebug *d, int *version, int *caps);
int dbg_read_sram(PiDebug *d, uint32_t addr, uint8_t *out, size_t n);
int dbg_write_sram(PiDebug *d, uint32_t addr, const uint8_t *data, size_t n);

/* ---- the mailbox (mailbox.py, piaccel.asm) ---- */
#define MAILBOX_PAGE 96
#define MB_VERSION 1
#define MB_MAGIC_AT 0
#define MB_VERSION_AT 4
#define MB_COMMAND 5
#define MB_STATUS 6
#define MB_FRAME_SEQ 7
#define MB_DONE_SEQ 8
#define MB_PRESENT 9
#define MB_ERROR 10
#define MB_VIEW_R 11
#define MB_MAP_PAGE 12
#define MB_MAP_AT 13
#define MB_COL_AT 15
#define MB_GRID 17
#define MB_VIEW_H 18
#define MB_VIEW_CY 19
#define MB_NEAR 20
#define MB_VOID 21
#define MB_FLAGS 22
#define MB_CAMERA 32
#define MB_TRIG 44
#define MB_LIST_LEN 52
#define MB_STATS 54
#define MB_HTAB 64
#define MB_LIST 128
#define MB_SIZE 0x2000
#define MB_HEADER 128

#define CMD_DRAW 0
#define ST_READY 0
#define ST_BUSY 1
#define ST_DONE 2
#define ST_ERROR 3
#define PRESENT_MARK 'P'
#define FLAG_WALL 1
#define LIST_END 0
#define LIST_FIG 0x80
#define ERR_INTERNAL 1
#define ERR_BAD_MAILBOX 2
#define ERR_LIST_FULL 3

typedef struct {
    int grid, view_h, view_cy, nr, vd, flags, view_r;
    int map_page, map_at, col_at;
    uint32_t cam_x, cam_z;               /* world units * 256 (24 bits) */
    int cam_y, yaw, pitch;
    int sin_y, cos_y, sin_p, cos_p;      /* S7.8 */
    int htab[32];
} Header;

void header_read(Header *h, const uint8_t *raw);

/* ---- city.c ---- */
#define GRID_MAX 64

typedef struct {
    int grid, view_h, cy, nr, vd, wall, r;
    int cx, cz, ux, uz, uy, pitched;
    double sy, cyw, sp, cp, cull_c;
} View;

typedef struct {
    const View *v;
    const uint8_t *map;                  /* rows j0..j1, grid bytes each */
    const uint8_t *col;
    int j0, j1;
    const int *htab;
} City;

void view_init(View *v, const Header *h);
/* The frame's list, encoded as the Z80 reads it (its end mark included), into out (cap bytes).  Returns its
 * length, -1 if it doesn't fit (list full), -2 if a polygon has more than 15 corners (internal).  *polys: the
 * polygons in it. */
int city_frame(const View *v, const City *c, uint8_t *out, size_t cap, int *polys);

/* ---- accel.c ---- */
typedef enum { P_NO_GAME, P_ATTACHED, P_IDLE, P_DONE, P_ERROR, P_LINK } PollResult;   /* P_LINK: the transport failed */

typedef struct {
    PiDebug *d;
    int have_seq, last_seq;
    unsigned long frames, errors;
    double last_ms;
    int last_polys;
    void (*log)(const char *text);
} PiAccel;

void accel_init(PiAccel *a, PiDebug *d, void (*log)(const char *));
PollResult accel_poll(PiAccel *a);
const char *poll_name(PollResult r);

#endif
ZP_END_OF_FILE
cat > "$D/main.c" <<'ZP_END_OF_FILE'
/* ./piaccel [--hz 3000000] [--bus 0] [--device 0] [--quiet]
 *     On the Pi: waits for Z-Police (a PI_ACCEL build) to start, marks itself present in the mailbox and does each
 *     frame's city maths, as python3 -m piaccel does.  Needs SPI on (dtparam=spi=on).
 * ./piaccel --pipe
 *     For the tests: the transport over stdin / stdout (pipe.c), one poll for each "P" line read, its result
 *     written as "R <result> <frames> <errors> <ms> <polygons>"; log lines as "L <text>"; "Q" ends it. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef __linux__
#include <unistd.h>
#endif

#include "piaccel.h"

static int quiet, piped;

static void log_line(const char *text)
{
    if (piped) {
        printf("L %s\n", text);
        fflush(stdout);
    } else {
        fprintf(stderr, "%s\n", text);
    }
}

static void pause_us(long us)
{
#ifdef __linux__
    struct timespec ts = {us / 1000000, us % 1000000 * 1000};
    nanosleep(&ts, NULL);                /* (POSIX; usleep isn't, and musl hides it) */
#else
    (void)us;
#endif
}

static int run_pipe(void)
{
    PiDebug d = {pipe_open(), 0, 0};
    PiAccel a;
    accel_init(&a, &d, log_line);
    char line[64];
    while (fgets(line, sizeof line, stdin)) {
        if (line[0] == 'Q')
            break;
        if (line[0] != 'P')
            continue;
        PollResult r = accel_poll(&a);
        printf("R %s|%lu|%lu|%.3f|%d\n", poll_name(r), a.frames, a.errors, a.last_ms, a.last_polys);
        fflush(stdout);
        if (r == P_LINK)
            return 1;
    }
    return 0;
}

int main(int argc, char **argv)
{
    long hz = 3000000;
    int bus = 0, device = 0;
    for (int k = 1; k < argc; k++) {
        if (!strcmp(argv[k], "--hz") && k + 1 < argc)
            hz = atol(argv[++k]);
        else if (!strcmp(argv[k], "--bus") && k + 1 < argc)
            bus = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--device") && k + 1 < argc)
            device = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--quiet"))
            quiet = 1;
        else if (!strcmp(argv[k], "--pipe"))
            piped = 1;
        else {
            fprintf(stderr, "usage: %s [--hz N] [--bus N] [--device N] [--quiet] | --pipe\n", argv[0]);
            return 2;
        }
    }
    if (piped)
        return run_pipe();

    Transport *t = spi_open(bus, device, (uint32_t)hz);
    if (!t)
        return 1;
    PiDebug d = {t, 0, 0};
    /* The Next's side answers only once NextReg $A0 bit 1 is set (Z-Police's pi_init does it at start-up); until
     * then every byte comes back 0, so a version of 0 with no capabilities means "not on yet", not "no such core":
     * wait for it.  Capabilities, bit 7 to 0: hotkeys, CPU registers, BRAM, pause, SRAM, NextReg write, NextReg
     * read, system. */
    int version, caps, waited = 0;
    for (;;) {
        if (dbg_version(&d, &version, &caps))
            return 1;
        if (version || caps)
            break;
        if (!waited && !quiet) {
            printf("waiting for the Next's Pi debug interface (NextReg $A0 bit 1: the game turns it on)\n");
            fflush(stdout);
        }
        waited = 1;
        pause_us(250000);
    }
    if (!quiet) {
        printf("Pi debug interface version %d, capabilities %02X\n", version, caps);
        fflush(stdout);
    }
    if (!(caps & 0x08)) {
        fprintf(stderr, "the Pi debug interface answers (version %d, capabilities %02X) but without SRAM access "
                "(capability bit 3): check the core (3.02.04 or later) and the SPI wiring\n", version, caps);
        return 1;
    }
    PiAccel a;
    accel_init(&a, &d, log_line);
    PollResult last = P_LINK;
    for (;;) {
        PollResult r = accel_poll(&a);
        if (r == P_LINK) {
            fprintf(stderr, "the SPI link failed\n");
            return 1;
        }
        if (r != last && (r == P_NO_GAME || r == P_ATTACHED) && !quiet) {
            printf("%s\n", poll_name(r));
            fflush(stdout);
        }
        last = r;
        if (r == P_DONE && a.frames % 50 == 0 && !quiet) {
            printf("%lu frames, last %.1f ms, %d polygons, %lu errors\n", a.frames, a.last_ms, a.last_polys,
                   a.errors);
            fflush(stdout);
        }
        if (r == P_IDLE)
            pause_us(500);
        else if (r == P_NO_GAME)
            pause_us(250000);
    }
}
ZP_END_OF_FILE
cat > "$D/protocol.c" <<'ZP_END_OF_FILE'
/* The Pi debug interface's commands (protocol.py): each is one exchange, every byte sent clocking one back. */
#include <stdlib.h>
#include <string.h>

#include "piaccel.h"

uint32_t page_address(unsigned page, unsigned offset)
{
    return SRAM_BASE + page * 0x2000u + offset;
}

static uint8_t txb[MAX_TRANSFER], rxb[MAX_TRANSFER];

static int x(PiDebug *d, size_t n)
{
    d->commands++;
    d->bytes += n;
    return d->t->exchange(d->t, txb, rxb, n);
}

int dbg_version(PiDebug *d, int *version, int *caps)
{
    memset(txb, 0, 4);
    txb[0] = CMD_VERSION;
    if (x(d, 4))
        return -1;
    *version = rxb[2] >> 4;
    *caps = rxb[3];
    return 0;
}

static void addr6(uint8_t cmd, uint32_t a, size_t k)
{
    txb[0] = cmd;
    txb[1] = a >> 16 & 0x1F;
    txb[2] = a >> 8 & 0xFF;
    txb[3] = a & 0xFF;
    txb[4] = k >> 8 & 0xFF;
    txb[5] = k & 0xFF;
}

int dbg_read_sram(PiDebug *d, uint32_t addr, uint8_t *out, size_t n)
{
    const size_t step = MAX_TRANSFER - 7;
    while (n > 0) {
        size_t k = n < step ? n : step;
        addr6(CMD_SRAM_R, addr, k);
        memset(txb + 6, 0, k + 1);
        if (x(d, k + 7))
            return -1;
        memcpy(out, rxb + 7, k);
        out += k;
        addr += k;
        n -= k;
    }
    return 0;
}

int dbg_write_sram(PiDebug *d, uint32_t addr, const uint8_t *data, size_t n)
{
    const size_t step = MAX_TRANSFER - 6;
    for (size_t s = 0; s < n; s += step) {
        size_t k = n - s < step ? n - s : step;
        addr6(CMD_SRAM_W, addr + s, k);
        memcpy(txb + 6, data + s, k);
        if (x(d, k + 6))
            return -1;
    }
    return 0;
}

static int s16(int v)
{
    return v & 0x8000 ? v - 0x10000 : v;
}

static int w16(const uint8_t *p)
{
    return p[0] | p[1] << 8;
}

void header_read(Header *h, const uint8_t *r)
{
    h->view_r = r[MB_VIEW_R];
    h->map_page = r[MB_MAP_PAGE];
    h->map_at = w16(r + MB_MAP_AT);
    h->col_at = w16(r + MB_COL_AT);
    h->grid = r[MB_GRID];
    h->view_h = r[MB_VIEW_H];
    h->view_cy = r[MB_VIEW_CY];
    h->nr = r[MB_NEAR];
    h->vd = r[MB_VOID];
    h->flags = r[MB_FLAGS];
    const uint8_t *c = r + MB_CAMERA;
    h->cam_x = c[0] | c[1] << 8 | (uint32_t)c[2] << 16;
    h->cam_z = c[3] | c[4] << 8 | (uint32_t)c[5] << 16;
    h->cam_y = s16(c[6] | c[7] << 8);
    h->yaw = c[9];
    h->pitch = c[11] & 0x80 ? c[11] - 256 : c[11];
    h->sin_y = s16(w16(r + MB_TRIG));
    h->cos_y = s16(w16(r + MB_TRIG + 2));
    h->sin_p = s16(w16(r + MB_TRIG + 4));
    h->cos_p = s16(w16(r + MB_TRIG + 6));
    for (int k = 0; k < 32; k++)
        h->htab[k] = s16(w16(r + MB_HTAB + 2 * k));
}
ZP_END_OF_FILE
cat > "$D/accel.c" <<'ZP_END_OF_FILE'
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
ZP_END_OF_FILE
cat > "$D/city.c" <<'ZP_END_OF_FILE'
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
ZP_END_OF_FILE
cat > "$D/spi.c" <<'ZP_END_OF_FILE'
/* The transport on the Pi: SPI0 (GPIO 8 CE0, 9 MISO, 10 MOSI, 11 SCLK) to the Next's Pi debug interface, through
 * Linux spidev (dtparam=spi=on in config.txt: /dev/spidev0.0).  Mode 0, MSB first, 8 bits; one exchange is one
 * chip select (one SPI_IOC_MESSAGE transfer). */
#include <stdio.h>
#include <stdlib.h>

#include "piaccel.h"

#ifdef __linux__
#include <errno.h>
#include <fcntl.h>
#include <linux/spi/spidev.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

typedef struct {
    Transport t;
    int fd;
    uint32_t hz;
} Spi;

static int spi_exchange(Transport *t, const uint8_t *tx, uint8_t *rx, size_t n)
{
    Spi *s = (Spi *)t;
    struct spi_ioc_transfer x;
    memset(&x, 0, sizeof x);
    x.tx_buf = (unsigned long)tx;
    x.rx_buf = (unsigned long)rx;
    x.len = (uint32_t)n;
    x.speed_hz = s->hz;
    x.bits_per_word = 8;
    if (ioctl(s->fd, SPI_IOC_MESSAGE(1), &x) < 0) {
        fprintf(stderr, "spi: %s\n", strerror(errno));
        return -1;
    }
    return 0;
}

static void spi_close(Transport *t)
{
    Spi *s = (Spi *)t;
    close(s->fd);
    free(s);
}

Transport *spi_open(int bus, int device, uint32_t hz)
{
    char path[32];
    snprintf(path, sizeof path, "/dev/spidev%d.%d", bus, device);
    int fd = open(path, O_RDWR);
    if (fd < 0) {
        fprintf(stderr, "%s: %s (is SPI on? dtparam=spi=on in config.txt)\n", path, strerror(errno));
        return NULL;
    }
    uint8_t mode = SPI_MODE_0, bits = 8;
    if (ioctl(fd, SPI_IOC_WR_MODE, &mode) < 0 || ioctl(fd, SPI_IOC_WR_BITS_PER_WORD, &bits) < 0 ||
        ioctl(fd, SPI_IOC_WR_MAX_SPEED_HZ, &hz) < 0) {
        fprintf(stderr, "%s: setting it up: %s\n", path, strerror(errno));
        close(fd);
        return NULL;
    }
    Spi *s = calloc(1, sizeof *s);
    s->t.exchange = spi_exchange;
    s->t.close = spi_close;
    s->fd = fd;
    s->hz = hz;
    return &s->t;
}

#else

Transport *spi_open(int bus, int device, uint32_t hz)
{
    (void)bus;
    (void)device;
    (void)hz;
    fprintf(stderr, "no spidev here (Linux only): use --pipe for the tests\n");
    return NULL;
}

#endif
ZP_END_OF_FILE
cat > "$D/pipe.c" <<'ZP_END_OF_FILE'
/* A transport over stdin / stdout, for the tests on a PC (tests/test_piaccel.py drives nexsim's Pi debug slave on
 * the other end).  Each exchange: "X <hex of the bytes sent>" on stdout, then a line of the hex of the bytes that
 * came back on stdin. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "piaccel.h"

static int hexval(int c)
{
    return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
}

static int pipe_exchange(Transport *t, const uint8_t *tx, uint8_t *rx, size_t n)
{
    (void)t;
    fputs("X ", stdout);
    for (size_t k = 0; k < n; k++)
        printf("%02x", tx[k]);
    putchar('\n');
    fflush(stdout);
    for (size_t k = 0; k < n; k++) {
        int a = getchar(), b = getchar();
        if (hexval(a) < 0 || hexval(b) < 0)
            return -1;
        rx[k] = (uint8_t)(hexval(a) << 4 | hexval(b));
    }
    int c;
    while ((c = getchar()) != '\n')
        if (c == EOF)
            return -1;
    return 0;
}

static void pipe_close(Transport *t)
{
    (void)t;
}

Transport *pipe_open(void)
{
    static Transport t = {pipe_exchange, pipe_close};
    return &t;
}
ZP_END_OF_FILE
cd "$D"
if ! command -v make >/dev/null || ! command -v gcc >/dev/null; then
    echo "the source is in $D, but no compiler to build it: apk add build-base linux-headers"
    echo "(the card made writable first: nextpi-admin_rw), then sh $0 again"
    exit 1
fi
make
echo "built $D/piaccel"
exit 0
