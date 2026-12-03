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
SRC = main.c protocol.c accel.c city.c fill.c spi.c pipe.c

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
 *   city.c       the maths (city.py): which faces show, clipped and projected, back to front (entries)
 *   fill.c       the polygons filled as the Z80's fill_poly fills them, into the shadow Layer 2, and the
 *                figures' list (each figure cell with the nearer polygons over it); or the whole list (--no-fill)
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
    uint32_t speed;                      /* the clock for the next exchange (spi.c; 0: its own) */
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
    uint32_t read_hz, write_hz;          /* the SPI clock reading (and for the small commands), writing */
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
#define MB_HORIZON 23
#define MB_CANVAS_PAGE 24
#define MB_GREY 25
#define MB_SKY 26
#define MB_GROUND 27
#define MB_DOT 28
#define MB_DOT_R 29
#define MB_MAP_VER 30
#define MB_FIGS_SEQ 31
#define MB_CAMERA 32
#define MB_TRIG 44
#define MB_LIST_LEN 52
#define MB_STATS 54
#define MB_HTAB 64
#define MB_CFG_SEQ 137                   /* the Next's settings for the Pi, sent at each level's start */
#define MB_CFG_UP 138                    /* DW MHz 8.8: the clock reading the Next */
#define MB_CFG_DOWN 140                  /* DW: writing to it */
#define MB_CFG_QUIET 142
#define MB_CFG_FILL 143
#define MB_MODE 144                      /* the Present mark the Z80 posted this frame under */
#define MB_FIG_PAGE 128
#define MB_ZOMBIES_AT 129
#define MB_HUMANS_AT 131
#define MB_NMON 133
#define MB_ZREC 134
#define MB_HUMAN_MAX 135
#define MB_HREC 136
#define MB_LIST 160
#define MB_SIZE 0x2000
#define MB_HEADER 160

#define CMD_DRAW 0
#define ST_READY 0
#define ST_BUSY 1
#define ST_DONE 2
#define ST_ERROR 3
#define PRESENT_MARK 'P'                 /* present, the maths only (the Z80 fills: --no-fill) */
#define FILL_MARK 'F'                    /* present, and drawing the whole view */
#define DOTS_MARK 'S'                    /* present, its list with the dots and strips (the default) */
#define FLAG_WALL 1
#define LIST_END 0
#define LIST_FIG 0x80
#define LIST_STRIP 0x82                  /* colour, first row, rows, then each row's left and right x */
#define LIST_DOTS 0x83                   /* how many (1-255), then x, row each */
#define ERR_INTERNAL 1
#define ERR_BAD_MAILBOX 2
#define ERR_LIST_FULL 3

typedef struct {
    int grid, view_h, view_cy, nr, vd, flags, view_r;
    int horizon, canvas_page, grey, sky, ground, dot, dot_r;
    int fig_page, zombies_at, humans_at, nmon, zrec, human_max, hrec;
    int map_ver, figs_seq;
    int map_page, map_at, col_at;
    uint32_t cam_x, cam_z;               /* world units * 256 (24 bits) */
    int cam_y, yaw, pitch, yaw_frac, pitch_frac;
    int sin_y, cos_y, sin_p, cos_p;      /* S7.8 */
    int htab[32];
} Header;

void header_read(Header *h, const uint8_t *raw);

/* ---- city.c ---- */
#define GRID_MAX 64

typedef struct {
    int grid, view_h, cy, nr, vd, wall, r;
    int cx, cz, uy, pitched, horizon;
    double ux, uz;                       /* the camera in world units (its fraction too, with the Pi's own trig) */
    double sy, cyw, sp, cp, cull_c;
} View;

/* a figure the Z80 draws (a monster, a human): where, how big, its cell (map index) */
typedef struct {
    double x, y, z;
    int h, hw;                           /* its height, half its width (world units) */
    int cell;
} Fig;

typedef struct {
    const View *v;
    const uint8_t *map;                  /* rows j0..j1, grid bytes each */
    const uint8_t *col;
    int j0, j1;
    const int *htab;
    const Fig *figs;                     /* (figs: may be none, then each cell's bounds are generous) */
    int nfigs;
} City;

#define MAXV 16                          /* a clipped face's corners: 4 + one a plane at most */
#define MAX_ENTRIES 4096
#define E_POLY 0
#define E_FIG 1

typedef struct {
    uint8_t kind;                        /* E_POLY or E_FIG */
    uint8_t col, n, roof;                /* a polygon: its colour, corners, 1 if a roof */
    uint8_t pts[MAXV][2];
    uint8_t x0, x1, y0, y1;              /* the screen rectangle it covers (a figure cell: at most) */
    uint16_t idx;                        /* a figure cell: its map index */
    uint16_t ord;                        /* its cell's place in draw_cells' order (merging the figures in) */
    uint16_t id;                         /* a polygon: its place among the buildings (owner[] counts by it) */
} Entry;

typedef struct {
    Entry *e;
    int n, cap;
    int full;                            /* more entries than cap */
    int polys;
} Frame;

/* own_trig: the Pi's own sines and cosines from the fractional heading and pitch, and the camera's fraction;
 * else the Z80's (its S7.8 trig, whole world units: the picture exactly the Z80's) */
void view_init(View *v, const Header *h, int own_trig);
/* The frame's entries, back to front, into f (f->e, f->cap set). */
void city_frame(const View *v, const City *c, Frame *f);
/* The figure cells only (marks: GRID x GRID, CELL_ZOMBIE / CELL_HUMAN where figures are), in their places in the
 * same order, into figs; then merge_figs: the buildings (b, from city_frame with no marks) and the figure cells
 * into out, each figure after its cell's building */
void city_figs(const View *v, const City *c, const uint8_t *marks, Frame *figs);
void merge_figs(const Frame *b, const Frame *figs, Frame *out);
/* The street dots (draw_dots: each grid corner whose four cells are open, in view) into buf, colour col;
 * city_dots_list: their (x, y) into pts (at most max), how many */
void city_dots(const View *v, const City *c, int dot_r, int col, uint8_t *buf);
int city_dots_list(const View *v, const City *c, int dot_r, uint8_t (*pts)[2], int max);

/* ---- fill.c ---- */
/* The whole list, as the Z80 reads it (city.py's encode): length, or -1 too long, -2 a polygon of more than
 * 15 corners */
int encode_list(const Frame *f, uint8_t *out, size_t cap);
/* The polygons filled into buf (256 x view_h colours, the background already there), owner[] the entry that
 * drew each pixel last (+1; 0 the background); roofs in grey if grey >= 0 */
void fill_frame(const Frame *f, int view_h, int grey, uint8_t *buf, uint16_t *owner);
/* The figures' list, with occlusion: the figure cells not wholly hidden, and the visible polygons after them
 * over them (the Z80 fills those again after the figure); length, or -1 / -2 as encode_list.  *figs, *polys:
 * how many of each went in */
int encode_figs(const Frame *f, const Frame *b, int view_h, int grey, const uint16_t *owner, uint8_t *out,
                size_t cap, int *figs, int *polys);
/* The list without what's hidden, for the Z80 to draw it all: the polygons that own a pixel of the frame and the
 * figure cells not wholly covered by polygons after them, in order; length, or -1 / -2 as encode_list.  f: the
 * buildings and the figures; b: the buildings alone, as filled (owner[] counts by their ids) */
int encode_visible(const Frame *f, const Frame *b, int view_h, const uint16_t *owner, uint8_t *out, size_t cap,
                   int *figs, int *polys);
/* As encode_visible, but each visible polygon as strips of only its own pixels (LIST_STRIP: rows of one span
 * each, from owner[]): the Z80 fills nothing twice and walks no edges.  -1 if it doesn't fit (then the polygons
 * instead) */
int encode_strips(const Frame *f, const Frame *b, int view_h, const uint16_t *owner, uint8_t *out, size_t cap,
                  int *figs, int *strips);

/* ---- accel.c ---- */
/* P_WAITING: a frame worked out, waiting for the view to be ready to draw into; P_LINK: the transport failed */
typedef enum { P_NO_GAME, P_ATTACHED, P_IDLE, P_DONE, P_ERROR, P_LINK, P_WAITING } PollResult;

typedef struct {
    PiDebug *d;
    int fill;                            /* 1: draw the whole view into Layer 2 (--fill); 0: the list */
    int cull;                            /* 1: the list without what's hidden (the default; --no-cull: all) */
    int strips;                          /* 1: the visible polygons as strips of their own pixels (the default) */
    int grey_roofs;                      /* 1: the roofs grey (proof the Pi draws them) */
    int true_roofs;                      /* 1: never grey (--true-roofs: the tests' pictures) */
    int own_trig;                        /* 1: the Pi's own sines, cosines and the camera's fraction */
    int have_seq, last_seq;
    int pending, pend_seq;               /* the buildings worked out, waiting for the figures (FigsSeq) */
    int have_map, map_ver;               /* the map copied (whole, at map_ver) */
    int have_cfg, cfg_seq;               /* the Next's settings taken up (at cfg_seq) */
    int quiet;                           /* 1: no log of the frame times */
    unsigned long map_reads;             /* times the whole map was read */
    double t0;
    unsigned long frames, errors, pixels_bytes;
    int last_figs, last_redo;            /* the last frame's figure cells and polygons in the list */
    double t_maths, t_send, t_figs;      /* the last frame's: stage A's maths, sending the view, stage B, ms */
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
/* ./piaccel [--read-hz 4000000] [--write-hz 11000000] [--hz N] [--bus 0] [--device 0] [--quiet] [--no-cull] [--fill]
 *           [--grey-roofs] [--z80-trig]
 *     On the Pi: waits for Z-Police (a PI_ACCEL build) to start, marks itself present in the mailbox and does each
 *     frame's maths and occlusion: the list the Z80 draws has only the polygons that show and the figures not
 *     wholly hidden.  --read-hz, --write-hz: the SPI clock reading from the Next and writing to it (4 and 11 MHz
 *     by default: what a real Next managed reliably; writes go faster), --hz both; the Pi gives the nearest it
 *     can at or below each; --no-strips: the visible polygons whole, not as strips of their own pixels; --no-cull: the whole list
 *     (as python3 -m piaccel); --fill: the Pi
 *     draws the whole view itself and sends it in one pass (32K a frame: a fast link only); --grey-roofs (with
 *     --fill): the roofs grey, to show it's the Pi drawing; --z80-trig: the Z80's sines and cosines and whole
 *     world units (the picture the Z80's own, for the tests) rather than the Pi's own from the fractional heading
 *     and pitch.
 * ./piaccel --pipe
 *     For the tests: the transport over stdin / stdout (pipe.c), one poll for each "P" line read, its result
 *     written as "R result|frames|errors|ms|polygons|figures|redrawn"; log lines as "L <text>"; "Q" ends it. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef __linux__
#include <unistd.h>
#endif

#include "piaccel.h"

static int quiet, piped, fill, no_cull, grey_roofs, true_roofs, z80_trig, no_strips;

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
    PiDebug d = {pipe_open(), 0, 0, 0, 0};
    PiAccel a;
    accel_init(&a, &d, log_line);
    a.fill = fill;
    a.cull = !no_cull;
    a.grey_roofs = grey_roofs;
    a.true_roofs = true_roofs;
    a.own_trig = !z80_trig;
    a.strips = !no_strips;
    a.quiet = quiet;
    char line[64];
    while (fgets(line, sizeof line, stdin)) {
        if (line[0] == 'Q')
            break;
        if (line[0] != 'P')
            continue;
        PollResult r = accel_poll(&a);
        printf("R %s|%lu|%lu|%.3f|%d|%d|%d\n", poll_name(r), a.frames, a.errors, a.last_ms, a.last_polys,
               a.last_figs, a.last_redo);
        fflush(stdout);
        if (r == P_LINK)
            return 1;
    }
    return 0;
}

int main(int argc, char **argv)
{
    long read_hz = 4000000, write_hz = 11000000;    /* (what a real Next managed reliably, 2026-12) */
    int bus = 0, device = 0;
    for (int k = 1; k < argc; k++) {
        if (!strcmp(argv[k], "--hz") && k + 1 < argc)
            read_hz = write_hz = atol(argv[++k]);
        else if (!strcmp(argv[k], "--read-hz") && k + 1 < argc)
            read_hz = atol(argv[++k]);
        else if (!strcmp(argv[k], "--write-hz") && k + 1 < argc)
            write_hz = atol(argv[++k]);
        else if (!strcmp(argv[k], "--bus") && k + 1 < argc)
            bus = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--device") && k + 1 < argc)
            device = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--quiet"))
            quiet = 1;
        else if (!strcmp(argv[k], "--pipe"))
            piped = 1;
        else if (!strcmp(argv[k], "--fill"))
            fill = 1;
        else if (!strcmp(argv[k], "--no-fill"))
            fill = 0;                    /* (the default now) */
        else if (!strcmp(argv[k], "--no-cull"))
            no_cull = 1;
        else if (!strcmp(argv[k], "--no-strips"))
            no_strips = 1;
        else if (!strcmp(argv[k], "--grey-roofs"))
            grey_roofs = 1;
        else if (!strcmp(argv[k], "--true-roofs"))
            true_roofs = 1;
        else if (!strcmp(argv[k], "--z80-trig"))
            z80_trig = 1;
        else {
            fprintf(stderr, "usage: %s [--read-hz N] [--write-hz N] [--hz N] [--bus N] [--device N] [--quiet] [--no-cull] [--no-strips] [--fill] [--grey-roofs] "
                    "[--z80-trig] "
                    "[--pipe]\n", argv[0]);
            return 2;
        }
    }
    if (piped)
        return run_pipe();

    Transport *t = spi_open(bus, device, (uint32_t)(read_hz > write_hz ? read_hz : write_hz));
    if (!t)
        return 1;
    PiDebug d = {t, 0, 0, (uint32_t)read_hz, (uint32_t)write_hz};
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
    a.fill = fill;
    a.cull = !no_cull;
    a.grey_roofs = grey_roofs;
    a.true_roofs = true_roofs;
    a.own_trig = !z80_trig;
    a.strips = !no_strips;
    a.quiet = quiet;
    PollResult last = P_LINK;
    for (;;) {
        PollResult r = accel_poll(&a);
        if (r == P_LINK) {
            fprintf(stderr, "the SPI link failed\n");
            return 1;
        }
        if (r != last && (r == P_NO_GAME || r == P_ATTACHED) && !a.quiet) {
            printf("%s\n", poll_name(r));
            fflush(stdout);
        }
        last = r;
        if (r == P_DONE && a.frames % 50 == 0 && !a.quiet) {
            printf("%lu frames; the last %.1f ms from the camera to the list: the buildings %.1f, sending the "
                   "view %.1f, the figures and the list %.1f; %d polygons, %d figure cells and %d polygons for the "
                   "Z80; the map read %lu times; %lu errors\n", a.frames, a.last_ms, a.t_maths, a.t_send,
                   a.t_figs, a.last_polys, a.last_figs, a.last_redo, a.map_reads, a.errors);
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

static int x(PiDebug *d, size_t n, uint32_t hz)
{
    d->t->speed = hz;
    d->commands++;
    d->bytes += n;
    return d->t->exchange(d->t, txb, rxb, n);
}

int dbg_version(PiDebug *d, int *version, int *caps)
{
    memset(txb, 0, 4);
    txb[0] = CMD_VERSION;
    if (x(d, 4, d->read_hz))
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
        if (x(d, k + 7, d->read_hz))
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
        if (x(d, k + 6, d->write_hz))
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
    h->horizon = r[MB_HORIZON];
    h->canvas_page = r[MB_CANVAS_PAGE];
    h->grey = r[MB_GREY];
    h->sky = r[MB_SKY];
    h->ground = r[MB_GROUND];
    h->dot = r[MB_DOT];
    h->dot_r = r[MB_DOT_R];
    h->fig_page = r[MB_FIG_PAGE];
    h->zombies_at = w16(r + MB_ZOMBIES_AT);
    h->humans_at = w16(r + MB_HUMANS_AT);
    h->nmon = r[MB_NMON];
    h->zrec = r[MB_ZREC];
    h->human_max = r[MB_HUMAN_MAX];
    h->hrec = r[MB_HREC];
    h->map_ver = r[MB_MAP_VER];
    h->figs_seq = r[MB_FIGS_SEQ];
    const uint8_t *c = r + MB_CAMERA;
    h->cam_x = c[0] | c[1] << 8 | (uint32_t)c[2] << 16;
    h->cam_z = c[3] | c[4] << 8 | (uint32_t)c[5] << 16;
    h->cam_y = s16(c[6] | c[7] << 8);
    h->yaw = c[9];
    h->yaw_frac = c[8];
    h->pitch_frac = c[10];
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
    a->strips = 1;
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

static Entry entries[MAX_ENTRIES], bentries[MAX_ENTRIES], fentries[MAX_ENTRIES];
static Frame frame = {entries, 0, MAX_ENTRIES, 0, 0};      /* the whole frame: buildings and figures */
static Frame bframe = {bentries, 0, MAX_ENTRIES, 0, 0};    /* the buildings (stage A) */
static Frame fframe = {fentries, 0, MAX_ENTRIES, 0, 0};    /* the figure cells (stage B) */

/* the frame's map rows, camera and figures: kept from stage A to stage B */
static uint8_t map[GRID_MAX * GRID_MAX], col[GRID_MAX * GRID_MAX];
static uint8_t mapc[GRID_MAX * GRID_MAX], colc[GRID_MAX * GRID_MAX];   /* the whole map, copied (map_ver) */
static uint8_t marks[GRID_MAX * GRID_MAX];                             /* the figures' cells, from their records */
static View view;
static City city;
static uint8_t buf[192 * 256];          /* the view as filled here (stage A) */
static uint16_t owner[192 * 256];       /*   and which building drew each pixel last */
#define MAX_FIGS 96
static Fig figs[MAX_FIGS];

/* the monsters and humans the Z80 will draw (its records in the zombie page): where each is, its size and its
 * cell, so a figure cell's rectangle on the screen is tight (fill.c), and the cells they mark in city_map (marks:
 * the Pi's map copy has none of its own); 0, or -4 the link */
static int read_figs(PiAccel *a, const Header *h)
{
    static uint8_t zr[64 * 40], hr[64 * 20];
    int nz = h->nmon, nh = h->human_max, g = h->grid;
    city.nfigs = 0;
    memset(marks, 0, sizeof marks);
    if (h->zrec < 31 || h->hrec < 13 || (size_t)nz * h->zrec > sizeof zr || (size_t)nh * h->hrec > sizeof hr)
        return 0;                        /* (not the layout this knows) */
    if (dbg_read_sram(a->d, page_address(h->fig_page, h->zombies_at), zr, (size_t)nz * h->zrec) ||
        dbg_read_sram(a->d, page_address(h->fig_page, h->humans_at), hr, (size_t)nh * h->hrec))
        return -4;
    int n = 0;
    for (int k = 0; k < nz; k++) {      /* zombie records: +0,1 x, +2,3 z (8.8 cells = world units), +10 active,
                                         * +15 type, +19,20 the cell it marks ($FF none), +21,22 feet */
        const uint8_t *r = zr + k * h->zrec;
        if (r[19] < g && r[20] < g)
            marks[r[20] * g + r[19]] |= 0x80;            /* (CELL_ZOMBIE) */
        if (!(r[10] & 1) || n >= MAX_FIGS)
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
        f->cell = r[3] * g + r[1];       /* (zombie_cell: its x and z cells) */
    }
    for (int k = 0; k < nh; k++) {      /* humans: +0,1 x, +2,3 z, +4,5 feet, +6 state, +11,12 the cell marked */
        const uint8_t *r = hr + k * h->hrec;
        if (r[6] == 0 || r[11] >= g || r[12] >= g)
            continue;
        marks[r[12] * g + r[11]] |= 0x40;                /* (CELL_HUMAN) */
        if (n >= MAX_FIGS)
            continue;
        Fig *f = &figs[n++];
        f->x = r[0] | r[1] << 8;
        f->z = r[2] | r[3] << 8;
        int y = r[4] | r[5] << 8;
        f->y = y & 0x8000 ? y - 0x10000 : y;
        f->h = 32;
        f->hw = 24;
        f->cell = r[12] * g + r[11];
    }
    city.nfigs = n;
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
    int g = h->grid;
    int j0 = view.cz - view.r - 1, j1 = view.cz + view.r + 1;
    if (j0 < 0)
        j0 = 0;
    if (j1 > g - 1)
        j1 = g - 1;
    City c = {&view, map, col, j0, j1, h->htab, figs, 0};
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
    if (dbg_write_sram(a->d, MAILBOX + MB_STATS, sb, 8) || put1(a, MB_ERROR, (uint8_t)error) ||
        put1(a, MB_DONE_SEQ, (uint8_t)seq) ||          /* before the status: the Z80 reads DoneSeq first */
        put1(a, MB_STATUS, (uint8_t)status))
        return P_LINK;
    a->have_seq = 1;
    a->last_seq = seq;
    a->pending = 0;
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

/* --fill: the whole view drawn here (the sky and the ground as clear_screen does them, the street dots, the
 * buildings: buf) sent into the shadow Layer 2 in one pass (rows 0 to VIEW_H - 1); 0, -3, -4 */
static int send_view(PiAccel *a, const Header *h)
{
    int page = h->canvas_page, last = page + (h->view_h - 1) / 32;
    if (page < 16 || last > 223 || (page <= 0x0E && last >= 0x0A)) {
        char msg[96];
        snprintf(msg, sizeof msg, "bad mailbox: canvas page %d", page);
        say(a, msg);
        return -3;
    }
    double t1 = now_ms();
    size_t n = (size_t)h->view_h * 256;
    if (dbg_write_sram(a->d, page_address((unsigned)page, 0), buf, n))
        return -4;
    a->pixels_bytes += n;
    a->t_send = now_ms() - t1;
    return 0;
}

/* Stage A (as soon as the camera is posted, while the Next moves the figures): the buildings, filled here to see
 * which pixels each owns; with --fill the view drawn and sent too */
static PollResult stage_a(PiAccel *a, const Header *h, int seq)
{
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
        memset(buf, h->sky, (size_t)sky * 256);
        memset(buf + sky * 256, h->ground, (size_t)(h->view_h - sky) * 256);
        city_dots(&view, &city, h->dot_r, h->dot, buf);
    }
    fill_frame(&bframe, h->view_h, a->fill ? grey : -1, buf, owner);
    a->t_maths = now_ms() - a->t0;
    a->t_send = 0;
    if (a->fill) {
        r = send_view(a, h);
        if (r == -4)
            return P_LINK;
        if (r < 0)
            return finish_frame(a, seq, r, 0);
    }
    a->pending = 1;
    a->pend_seq = seq;
    return P_WAITING;
}

/* Stage B (the figures have moved: FigsSeq = FrameSeq): their cells merged in, then the list */
static PollResult stage_b(PiAccel *a, const Header *h)
{
    int seq = a->pend_seq;
    double t1 = now_ms();
    if (read_figs(a, h))
        return P_LINK;
    city_figs(&view, &city, marks, &fframe);
    merge_figs(&bframe, &fframe, &frame);
    if (frame.full)
        return finish_frame(a, seq, -1, 0);
    int len;
    if (a->fill) {
        len = encode_figs(&frame, &bframe, h->view_h, a->grey_roofs ? h->grey : -1, owner, list, sizeof list,
                          &a->last_figs, &a->last_redo);
    } else {                             /* the dots first (behind everything), then what shows */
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
        if (a->strips)
            len = encode_strips(&frame, &bframe, h->view_h, owner, list + d, sizeof list - d, &a->last_figs,
                                &a->last_redo);
        if (len == -1)                   /* (too many strips for the mailbox: the polygons) */
            len = encode_visible(&frame, &bframe, h->view_h, owner, list + d, sizeof list - d, &a->last_figs,
                                 &a->last_redo);
        if (len >= 0)
            len += (int)d;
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

PollResult accel_poll(PiAccel *a)
{
    uint8_t raw[MB_HEADER];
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
        a->quiet = raw[MB_CFG_QUIET] != 0;
        a->grey_roofs = raw[MB_CFG_FILL] != 0 && !a->true_roofs;  /* (the Pi drawing: its roofs mid grey, to see
                                                                   * it is; --true-roofs: not) */
        int fill = raw[MB_CFG_FILL] != 0;
        char msg[120];
        snprintf(msg, sizeof msg, "settings: reading at %.2f MHz, writing at %.2f MHz, %s, %s",
                 a->d->read_hz / 1e6, a->d->write_hz / 1e6, a->quiet ? "quiet" : "logging",
                 fill ? "the Pi drawing the view" : "the Next drawing");
        if (!a->quiet)
            say(a, msg);
        if (a->cull)                     /* (drawing changes hands: the mark below, frames by the old one let go) */
            a->fill = fill;
    }
    uint8_t mark = a->fill ? FILL_MARK : a->cull ? DOTS_MARK : PRESENT_MARK;
    if (raw[MB_PRESENT] != mark) {       /* a new game (pi_init clears it at start-up) */
        a->have_seq = a->pending = a->have_map = 0;
        return put1(a, MB_PRESENT, mark) ? P_LINK : P_ATTACHED;
    }
    if (a->pending) {
        if (raw[MB_COMMAND] != CMD_DRAW || seq != a->pend_seq)
            return finish_frame(a, a->pend_seq, -5, 0);  /* the game gave it up (GAME OVER, a time out) */
        if (raw[MB_FIGS_SEQ] != a->pend_seq)
            return P_WAITING;
        Header h;
        header_read(&h, raw);
        return stage_b(a, &h);
    }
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
ZP_END_OF_FILE
cat > "$D/city.c" <<'ZP_END_OF_FILE'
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
ZP_END_OF_FILE
cat > "$D/fill.c" <<'ZP_END_OF_FILE'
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
    x.speed_hz = t->speed ? t->speed : s->hz;   /* (each exchange its own: reading, writing) */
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
    static Transport t = {pipe_exchange, 0, pipe_close};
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
