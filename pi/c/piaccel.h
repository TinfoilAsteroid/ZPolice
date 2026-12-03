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
