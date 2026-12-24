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
SRC = main.c protocol.c accel.c city.c figs.c fill.c spi.c pipe.c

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
 *   figs.c       the figures, rounds and particles placed on the screen (as zombie.asm, city2.asm place them)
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
    /* count exchanges one after another, their bytes back not wanted: tx holds them end to end, n[] their lengths
     * (NULL: none, one exchange at a time) */
    int (*batch)(struct Transport *t, const uint8_t *tx, const size_t *n, int count);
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
    unsigned long commands, bytes, rd_bytes, wr_bytes;   /* (reading: and the small commands) */
    uint32_t read_hz, write_hz;          /* the SPI clock reading (and for the small commands), writing */
} PiDebug;

uint32_t page_address(unsigned page, unsigned offset);
int dbg_version(PiDebug *d, int *version, int *caps);
int dbg_read_sram(PiDebug *d, uint32_t addr, uint8_t *out, size_t n);
int dbg_write_sram(PiDebug *d, uint32_t addr, const uint8_t *data, size_t n);
/* writes kept (copied) to go together, in order, in as few system calls as they fit; then sent */
int dbg_queue_sram(PiDebug *d, uint32_t addr, const uint8_t *data, size_t n);
int dbg_flush(PiDebug *d);

/* ---- the mailbox (mailbox.py, piaccel.asm) ---- */
#define MAILBOX_PAGE 96
#define MB_VERSION 2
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
#define MB_LIGHT 129                     /* the buildings' sides lit this frame: 0 Z, 1 X, 2 both (light_frame) */
#define MB_VISION 128                    /* the vision mode (vision_mode), each frame: VM_NV_GREEN drawn as outlines */
#define MB_CFG_WIN 136                   /* PI WINDOWS: the walls' windows to this many cells away; 0 none */
#define MB_CFG_SEQ 137                   /* the Next's settings for the Pi, sent at each level's start */
#define MB_CFG_UP 138                    /* DW MHz 8.8: the clock reading the Next */
#define MB_CFG_DOWN 140                  /* DW: writing to it */
#define MB_CFG_QUIET 142
#define MB_CFG_FILL 143
#define MB_MODE 144                      /* the Present mark the Z80 posted this frame under */
#define MB_CLEARED 145                   /* 1: the Z80 cleared this frame's buffer (DMA) before posting it */
#define MB_FIGS_LEN 146                  /* DW the bytes used at MB_FIGS */
#define MB_LIST2 148                     /* DW (--fill) the second list's offset, then */
#define MB_VIEW_SEQ 150                  /*   FrameSeq once the first is there */
#define MB_ANIMS 151                     /* the figures' purposes: the first of each kind's (A_*) */
#define MB_FIGS 0x1600                   /* the figures, particles and rounds (PIF_*, pi_pack.asm) */
#define MB_FIGS_MAX 0x0800
#define MB_DIRTY_PAGE 0x1E00             /* the last frame's buffer, then how many boxes the Z80 drew in after the
                                          * Pi's lists, and (MB_DIRTY) each one's corners */
#define MB_DIRTY_N 0x1E01
#define MB_DIRTY 0x1E04
#define MB_LIST_MAX MB_FIGS              /* (the lists end before them) */
/* the block at MB_FIGS: a header, then the figures, the particles, the rounds */
#define PIF_NFIG 0
#define PIF_NPART 1
#define PIF_NRND 2
#define PIF_ZANIM 3
#define PIF_HANIM 4
#define PIF_COLS 5                       /* a rocket's colour, its trail's, a fireball's, its trail's */
#define PIF_LENS 9                       /* a rocket's length, to its trail's end, a fireball's trail */
#define PIF_MAX_H 12                     /* the tallest level, then the width bound (rows * it / 16 + 1) */
#define PIF_HEIGHT 14                    /* a figure's height, a ghoul's, a lich's */
#define PIF_RECS 18
#define PIF_SIZE 16
#define PIF_PSIZE 7
#define PIF_RSIZE 14
#define PIF_HUMAN 16
#define PIR_LINE 0
#define PIR_ROCKET 1
#define PIR_BOMB 2
#define PIR_FIREBALL 3
#define MB_LIST 160
#define GAP_DEFAULT 24                   /* a gap of unchanged pixels sent too, not a new transfer: bytes */
#define GAP_MIN 8
#define GAP_MAX 512
#define MB_SIZE 0x2000
#define MB_HEADER 160
#define MB_POLL 32                       /* what most polls read: to FigsSeq */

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
#define LIST_FIG 0x80                    /* a cell with figures (the whole list's) */
#define LIST_RECT 0x81                   /* x, y, width (0: 256), rows (1-32), colour */
#define LIST_STRIP 0x82                  /* colour, first row, rows, then each row's left and right x */
#define LIST_DOTS 0x83                   /* how many (1-255), then x, row each */
#define LIST_SPR 0x84                    /* a figure: record, centre x, top row, rows, purpose, frame, colour */
#define LIST_DEVIL 0x85                  /* its record */
#define LIST_PARTS 0x86                  /* pixels across, how many, then x, row, colour each */
#define LIST_LINE 0x87                   /* x, row, x, row, colour */
#define LIST_SPANS 0x88                  /* as a strip */
#define LIST_RUNS 0x89                   /* one row's runs: row, how many (1-255), 4 colours, then x and
                                          * (colour 0-3) << 6 | length - 1 each (a run 1-64 pixels) */
#define ERR_INTERNAL 1
#define ERR_BAD_MAILBOX 2
#define ERR_LIST_FULL 3

typedef struct {
    int grid, view_h, view_cy, nr, vd, flags, view_r;
    int horizon, canvas_page, grey, sky, ground, dot, dot_r;
    int map_ver, figs_seq, cleared, figs_len;
    uint8_t anims[9];
    int map_page, map_at, col_at;
    uint32_t cam_x, cam_z;               /* world units * 256 (24 bits) */
    int cam_y, yaw, pitch, yaw_frac, pitch_frac;
    int sin_y, cos_y, sin_p, cos_p;      /* S7.8 */
    int htab[32];
    int vision;                          /* vision_mode: 0 normal, VM_NV_GREEN, ... */
    int light;                           /* MB_LIGHT */
} Header;

void header_read(Header *h, const uint8_t *raw);

/* ---- city.c ---- */
#define GRID_MAX 64
/* Night vision, green (vision_mode VM_NV_GREEN), the Pi drawing: the buildings black, their edges and their
 * windows' outlines green.  Entries every vision palette keeps as they are (tools/visionpal.py KEEP). */
#define VM_NV_GREEN 1
#define VM_NV_MONO 2
#define VM_THERMAL 3
#define NV_FACE 39                       /* MAP_BG: black */
#define NV_EDGE 15                       /* HUD_COL: bright green */
#define NV_WIN 51                        /* MAP_ZOMBIE_MID: mid green */
/* Night vision monochrome and thermal, the Pi drawing: each building's shade by its distance in cells from the VTOL
 * (the nearer lighter), from a ramp only those palettes have (greys; thermal's blues), in colour families 16-18 (kept
 * free: tools/visionpal.py MONO_RAMP, RAMP): shade v (0 darkest .. 7 lightest) at MONO_RAMP(v) */
#define MONO_RAMP(v) ((uint8_t)(64 + (v) / 3 * 4 + (v) % 3))
#define MONO_WALL(d) ((d) >= 6 ? 2 : 7 - (d))   /* a wall d cells away (1 or more): 6, 5, 4, 3, 2 ... */
#define MONO_ROOF(d) ((d) >= 5 ? 3 : 8 - (d))   /*   its roof the shade of the walls a cell nearer: 7, 6, 5, 4, 3 ... */
#define CELL 256                         /* world units a cell */
#define WIN_FAR_DEFAULT (3 * CELL)       /* a wall's windows this near (--windows; the Next's PI WINDOWS 3) */

typedef struct {
    int grid, view_h, cy, nr, vd, wall, r;
    int cx, cz, uy, pitched, horizon;
    double ux, uz;                       /* the camera in world units (its fraction too, with the Pi's own trig) */
    double sy, cyw, sp, cp, cull_c;
    double win_far;                      /* walls with windows this near (world units, across the ground); 0 none */
    int light;                           /* the sides lit: 0 the Z sides (the X dark), 1 the X sides, 2 both */
} View;

typedef struct {
    const View *v;
    const uint8_t *map;                  /* rows j0..j1, grid bytes each */
    const uint8_t *col;
    int j0, j1;
    const int *htab;
} City;

#define MAXV 16                          /* a clipped face's corners: 4 + one a plane at most */
#define MAX_ENTRIES 4096
#define E_POLY 0
#define E_FIG 1                          /* a cell with figures (the whole list) */
#define E_SPR 2                          /* a figure placed (figs.c) */

typedef struct {
    uint8_t kind;                        /* E_POLY or E_FIG */
    uint8_t col, n, roof;                /* a polygon: its colour, corners, 1 if a roof */
    uint8_t pts[MAXV][2];
    uint8_t x0, x1, y0, y1;              /* the screen rectangle it covers (a figure cell: at most) */
    uint16_t idx;                        /* a figure cell: its map index; a figure: its place in placed[] */
    uint16_t ord;                        /* its cell's place in draw_cells' order (merging the figures in) */
    uint16_t id;                         /* a polygon: its place among the buildings (owner[] counts by it) */
    int8_t face;                         /* a building's wall with windows: 0 -X, 1 +X, 2 -Z, 3 +Z; -1 none */
    int16_t fw, fs, fh;                  /*   its plane (x or z), where it starts along it, its height (world) */
    uint16_t cut;                        /* a polygon: bit k, its edge k to k + 1 made by clipping (no outline) */
    uint8_t dist;                        /* a building's: 1 + its distance in cells from the camera's (the larger
                                          * of across and along); 0 not a building (the pad, the terraces) */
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
/* The buildings (b, from city_frame with no marks) and the figures (place_figs) into out, each figure after its
 * cell's building */
void merge_figs(const Frame *b, const Frame *figs, Frame *out);
int cell_ord(const View *v, const City *c, int i, int j);   /* a cell's place in draw_cells' order, -1 not drawn */
/* The street dots (draw_dots: each grid corner whose four cells are open, in view) into buf, colour col;
 * city_dots_list: their (x, y) into pts (at most max), how many */
void city_dots(const View *v, const City *c, int dot_r, int col, uint8_t *buf);
int city_dots_list(const View *v, const City *c, int dot_r, uint8_t (*pts)[2], int max);

/* the projection, as the maths does it (figs.c) */
typedef struct {
    double X, Y, Z;
} P3;
P3 camera_space_d(const View *v, double x, double y, double z);
int outcode(const View *v, P3 p);        /* 1 near, 2 left, 4 right, 8 top, 16 bottom: outside */
double plane_dist(const View *v, P3 p, int plane);
int scaled(double a, double Z);          /* a * 128 / Z, rounded */
void project(const View *v, P3 p, int on, uint8_t *xy);
void box_rect(const View *v, double xa, double xb, double ya, double yb, double za, double zb, int *r);

/* ---- figs.c: what the Z80 packed at MB_FIGS, placed ---- */
#define MAX_FIGS 96
#define MAX_LINES 256
#define MAX_PARTS 256
typedef struct {
    uint8_t out[8];                      /* its entry in the list */
    int len;
} Placed;
typedef struct {
    uint8_t x0, y0, x1, y1, col;
} Line;
typedef struct {
    uint8_t size, x, y, col;
} Part;
typedef struct {
    Placed placed[MAX_FIGS];
    Line lines[MAX_LINES];
    Part parts[MAX_PARTS];
    int nlines, nparts;
} Shots;
/* block: h->figs_len bytes from MB_FIGS.  The figures as entries (E_SPR) into figs, in draw_cells' order; the rounds'
 * lines and the particles into s */
void place_figs(const View *v, const City *c, const Header *h, const uint8_t *block, Frame *figs, Shots *s);

/* ---- fill.c ---- */
/* The whole list, as the Z80 reads it (city.py's encode): length, or -1 too long, -2 a polygon of more than
 * 15 corners */
int encode_list(const Frame *f, uint8_t *out, size_t cap);
/* The polygons filled into buf (256 x view_h colours, the background already there), owner[] the entry that
 * drew each pixel last (+1; 0 the background); roofs in grey if grey >= 0 */
void fill_frame(const Frame *f, int view_h, int grey, uint8_t *buf, uint16_t *owner);
void fill_windows(const View *v);
void fill_nv(int on);                    /* 1: fill_frame draws night vision's outlines (NV_*) */
void fill_mono(int on);                  /* 1: fill_frame shades the buildings by distance (MONO_*: monochrome,
                                          * thermal) */       /* the walls' windows drawn by fill_frame from this camera (NULL: none) */
/* The figures' list (--fill), with occlusion: each figure not wholly hidden, and after it what covers it: the pixels
 * of its rectangle that nearer buildings own, as rectangles and spans in buf's colours.  Its length (no LIST_END), or
 * -1 too long.  *figs, *redo: how many figures and other entries went in */
int encode_figs(const Frame *figs, const Placed *placed, const Frame *b, int view_h, const uint8_t *buf,
                const uint16_t *owner, uint8_t *out, size_t cap, int *nfigs, int *redo);
/* What's marked in need (256 x view_h) as rectangles and spans in buf's colours; they may run over unmarked pixels of
 * their own colour.  Rows of more than RAW_SPANS pieces are left out and marked in raw.  The length, or -1 */
#define RAW_SPANS 20
int encode_changes(const uint8_t *buf, const uint8_t *need, int view_h, uint8_t *raw, uint8_t *out, size_t cap,
                   int *entries);
/* The rows marked in raw (too broken up for encode_changes) as LIST_RUNS, as many as fit in cap, each done unmarked
 * in raw: what's marked in need, runs of one colour (over unmarked pixels of their own colour too).  A row of more
 * than 4 colours or 255 runs stays marked (as pixels).  The length */
int encode_runs(const uint8_t *buf, const uint8_t *need, int view_h, uint8_t *raw, uint8_t *out, size_t cap,
                int *rows);
/* The list without what's hidden, for the Z80 to draw it all: the polygons that own a pixel of the frame and the
 * figures not wholly covered by polygons after them, in order; its length (no LIST_END), or -1 / -2 as encode_list.
 * f: the buildings and the figures; b: the buildings alone, as filled (owner[] counts by their ids) */
int encode_visible(const Frame *f, const Placed *placed, const Frame *b, int view_h, const uint16_t *owner,
                   uint8_t *out, size_t cap, int *figs, int *polys);
/* As encode_visible, but each visible polygon as strips of only its own pixels (LIST_STRIP: rows of one span
 * each, from owner[]): the Z80 fills nothing twice and walks no edges.  -1 if it doesn't fit (then the polygons
 * instead) */
int encode_strips(const Frame *f, const Placed *placed, const Frame *b, int view_h, const uint16_t *owner,
                  uint8_t *out, size_t cap, int *figs, int *strips);

/* ---- accel.c ---- */
/* P_WAITING: a frame worked out, waiting for the view to be ready to draw into; P_LINK: the transport failed */
typedef enum { P_NO_GAME, P_ATTACHED, P_IDLE, P_DONE, P_ERROR, P_LINK, P_WAITING } PollResult;

#define ST_MAX 500
typedef struct {
    PiDebug *d;
    int fill;                            /* 1: draw the whole view into Layer 2 (--fill); 0: the list */
    int cull;                            /* 1: the list without what's hidden (the default; --no-cull: all) */
    int strips;                          /* 1: the visible polygons as strips of their own pixels (the default) */
    int delta;                           /* 1: drawing the view, only what changed sent (the default) */
    unsigned long last_sent;             /* the last frame's view bytes sent (the pixels, and the first list) */
    int grey_roofs;                      /* 1: the roofs grey (proof the Pi draws them) */
    int true_roofs;                      /* 1: never grey (--true-roofs: the tests' pictures) */
    int windows;                         /* --fill: the buildings' walls with windows (the Next's PI WINDOWS) */
    int win_force;                       /* -1: as the Next says; 0: never (--no-windows, --true-roofs: the Z80's
                                          * flat walls); 1: always (--windows) */
    int last_vision;                     /* the vision mode last logged (-1: none yet) */
    int win_far, win_far_set;            /* a wall's windows drawn this near, world units (the Next's PI WINDOWS
                                          * in cells; --win-far N, set: that, whatever the Next says) */
    int own_trig;                        /* 1: the Pi's own sines, cosines and the camera's fraction */
    int have_seq, last_seq;
    int pending, pend_seq;               /* the buildings worked out, waiting for the figures (FigsSeq) */
    int have_map, map_ver;               /* the map copied (whole, at map_ver) */
    int light, polls;                    /* 1: the last whole header held good: only MB_POLL bytes read; how many
                                          * times running */
    Header h;                            /* the pending frame's header */
    int have_cfg, cfg_seq;               /* the Next's settings taken up (at cfg_seq) */
    int quiet_frames;                    /* quiet: a line every so many frames all the same */
    int quiet;                           /* 1: no log of the frame times */
    unsigned long map_reads;             /* times the whole map was read */
    double t0;
    unsigned long frames, errors, pixels_bytes;
    int last_figs, last_redo;            /* the last frame's figures in the list, and other entries (what covers
                                          * them; not --fill: the strips or polygons) */
    int last_changes;                    /* --fill: the first list's entries */
    int list2;                           /* --fill: the second list's offset in the mailbox */
    double t_maths, t_send, t_figs;      /* the last frame's: stage A's maths, sending the view, stage B, ms */
    double last_ms;
    int last_polys;
    /* the log: the frames timed since the last line (stat_add, stat_say); compare: drawing the view and the maths
     * only by turns */
    int compare, turn, turn_frames;
    int list_room;                       /* the view's list at most, bytes (what's over: as pixels) */
    int gap;                             /* --fill: pixels as they are sent over gaps this short (GAP_DEFAULT, or
                                          * as main.c measured a transfer's cost; --gap) */
    int st_n, st_gaps, st_skip, st_seq;
    double st_period, st_ms, st_maths, st_send, st_wait, st_figs, t_start, t_wait;
    float st_gap[ST_MAX];                /* each frame's time, for how even they are */
    unsigned long st_rd, st_wr, st_sent, rd0, wr0;
    int measure;                         /* --measure-nv: night vision green's sending, three ways, in the log */
    int runs;                            /* --fill: rows too broken up as LIST_RUNS (the default; --no-runs: as
                                          * pixels) */
    int last_runs;                       /* the last frame's rows as runs */
    unsigned long m_frames, m_tx, m_raw, m_list, m_runs, m_rrows, m_btx, m_bbytes, m_bruns, m_brows, m_aruns, m_arows;
    void (*log)(const char *text);
} PiAccel;

void accel_init(PiAccel *a, PiDebug *d, void (*log)(const char *));
PollResult accel_poll(PiAccel *a);
const char *poll_name(PollResult r);

#endif
ZP_END_OF_FILE
cat > "$D/main.c" <<'ZP_END_OF_FILE'
/* ./piaccel [--read-hz 4000000] [--write-hz 11000000] [--hz N] [--bus 0] [--device 0] [--quiet] [--no-cull] [--fill]
 *           [--grey-roofs] [--z80-trig] [--turn-frames 100] [--list-room N]
 *     On the Pi: waits for Z-Police (a PI_ACCEL build) to start, marks itself present in the mailbox and does each
 *     frame's maths and occlusion: the list the Z80 draws has only the polygons that show and the figures not
 *     wholly hidden.  --read-hz, --write-hz: the SPI clock reading from the Next and writing to it (4 and 11 MHz
 *     by default: what a real Next managed reliably; writes go faster), --hz both; the Pi gives the nearest it
 *     can at or below each; --no-strips: the visible polygons whole, not as strips of their own pixels; --no-cull: the whole list
 *     (as python3 -m piaccel); --fill: the Pi
 *     draws the whole view itself and sends it in one pass (32K a frame: a fast link only); --grey-roofs (with
 *     --fill): the roofs grey, to show it's the Pi drawing; --z80-trig: the Z80's sines and cosines and whole
 *     world units (the picture the Z80's own, for the tests) rather than the Pi's own from the fractional heading
 *     and pitch; --turn-frames: comparing (the Next's PI FILL at A/B), the frames drawn each way before the other;
 *     --quiet-frames: quiet, a line of the frame times every so many all the same;
 *     --no-tune: the CPU's clock and this program's priority left alone; --no-batch: one SPI transfer a system call;
 *     --list-room (for the tests): the bytes the view's list may have, what's over sent as pixels;
 *     --no-windows: with --fill, the walls flat, as the Z80 draws them (--true-roofs too: the tests' pictures),
 *     --windows: with them all the same (otherwise as the Next's PI WINDOWS says); --win-far N: the walls with
 *     windows those within N world units (256 a cell) across the ground, whatever PI WINDOWS says (by default
 *     its cells, or 3 cells);
 *     --gap N: with --fill, unchanged pixels up to N bytes between changes sent with them rather than starting
 *     another transfer (by default worked out at the start from what a transfer and a byte take here).
 * ./piaccel --pipe
 *     For the tests: the transport over stdin / stdout (pipe.c), one poll for each "P" line read, its result
 *     written as "R result|frames|errors|ms|polygons|figures|redrawn"; log lines as "L <text>"; "Q" ends it. */
#define _GNU_SOURCE                      /* (syscall) */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef __linux__
#include <errno.h>
#include <sched.h>
#include <sys/syscall.h>
#include <unistd.h>
#endif

#include "piaccel.h"

static int quiet, piped, fill, no_cull, grey_roofs, true_roofs, z80_trig, no_strips, no_delta, turn_frames, quiet_frames, list_room, gap, no_tune, no_batch, no_windows, windows, win_far, measure_nv, no_runs;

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

/* steadier frames: the CPU kept at its full clock, and this program before the others (it sleeps whenever the game
 * is still, so the shell still runs).  Either may be refused: then as it was */
static void tune(void)
{
#ifdef __linux__
    FILE *f = fopen("/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor", "w");
    int clock = f && fputs("performance", f) >= 0;
    if (f && fclose(f))
        clock = 0;
    struct sched_param p;
    memset(&p, 0, sizeof p);
    p.sched_priority = 10;               /* (under the kernel's own SPI interrupt thread, 50) */
    long r = syscall(SYS_sched_setscheduler, 0, SCHED_FIFO, &p);     /* (musl's own only says ENOSYS) */
    fprintf(stderr, "tuning: the CPU's full clock %s, real-time priority %s\n", clock ? "on" : "refused",
            r == 0 ? "on" : "refused");
#endif
}

/* writes sent together, tried once in the mailbox's list (only the Pi writes it, before the first frame) and read
 * back: 0 the link failed.  Not right: one at a time from now on */
static int try_batch(PiDebug *d)
{
    uint32_t at = page_address(MAILBOX_PAGE, MB_LIST);
    uint8_t one[4] = {0x5A, 0xC3, 0x0F, 0x81}, two[4] = {0x99, 0x3C, 0xE7, 0x18}, got[24];
    if (!d->t->batch)
        return 1;
    memset(got, 0, sizeof got);
    if (dbg_write_sram(d, at, got, sizeof got) || dbg_queue_sram(d, at, one, 4) || dbg_queue_sram(d, at + 16, two, 4) ||
        dbg_flush(d) || dbg_read_sram(d, at, got, sizeof got))
        return 0;
    int good = !memcmp(got, one, 4) && !memcmp(got + 16, two, 4);
    for (int k = 4; k < 16; k++)
        good &= !got[k];
    if (!good)
        d->t->batch = NULL;
    fprintf(stderr, "SPI writes sent together: %s\n", !good ? "no good here, one at a time" :
            d->t->batch ? "on" : "refused");
    return 1;
}

static double clock_us(void)
{
#if defined(__linux__) && defined(CLOCK_MONOTONIC)
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1e6 + ts.tv_nsec / 1e3;
#else
    return clock() * 1e6 / CLOCKS_PER_SEC;    /* (the tests' build: never timed) */
#endif
}

/* The gap worth sending rather than starting another transfer: what one costs over its bytes, in bytes.  Timed as
 * the view's pixels go (dbg_queue_sram, 16 to a flush): 16 writes of 1 byte, then of 1 + EXTRA, each the quickest
 * of a few tries, into the mailbox's list (unused until a frame's DoneSeq says it's there).  GAP_DEFAULT if the
 * times make no sense. */
static int measure_gap(PiDebug *d)
{
    enum { N = 16, EXTRA = 128, TRIES = 8 };
    static uint8_t zero[1 + EXTRA];
    uint32_t at = page_address(MAILBOX_PAGE, MB_LIST);
    double best[2] = {1e9, 1e9};
    for (int t = 0; t < TRIES; t++)
        for (int s = 0; s < 2; s++) {
            size_t len = s ? 1 + EXTRA : 1;
            double t0 = clock_us();
            for (int k = 0; k < N; k++)
                if (dbg_queue_sram(d, at + (uint32_t)(k * len), zero, len))
                    return GAP_DEFAULT;
            if (dbg_flush(d))
                return GAP_DEFAULT;
            double us = clock_us() - t0;
            if (us < best[s])
                best[s] = us;
        }
    double byte = (best[1] - best[0]) / (N * EXTRA), each = best[0] / N - 7 * byte;
    int g = byte > 0 && each > 0 ? (int)(each / byte + 0.5) : GAP_DEFAULT;
    if (g < GAP_MIN)
        g = GAP_MIN;
    if (g > GAP_MAX)
        g = GAP_MAX;
    fprintf(stderr, "the gap sent over: %d bytes (a transfer %.1f us, a byte %.2f us)\n", g, each, byte);
    return g;
}

static int run_pipe(void)
{
    PiDebug d = {pipe_open(), 0, 0, 0, 0, 0, 0};
    PiAccel a;
    accel_init(&a, &d, log_line);
    a.fill = fill;
    a.cull = !no_cull;
    a.grey_roofs = grey_roofs;
    a.true_roofs = true_roofs;
    a.win_force = windows ? 1 : no_windows || true_roofs ? 0 : -1;
    a.windows = a.win_force != 0;
    a.measure = measure_nv;
    a.runs = !no_runs;
    if (win_far > 0) {
        a.win_far = win_far;
        a.win_far_set = 1;
    }
    a.delta = !no_delta;
    a.own_trig = !z80_trig;
    a.strips = !no_strips;
    a.quiet = quiet;
    if (turn_frames > 0)
        a.turn_frames = turn_frames;
    if (quiet_frames > 0)
        a.quiet_frames = quiet_frames;
    if (list_room > 0 && list_room < a.list_room)
        a.list_room = list_room;
    if (gap > 0)
        a.gap = gap;
    char line[64];
    while (fgets(line, sizeof line, stdin)) {
        if (line[0] == 'Q')
            break;
        if (line[0] != 'P')
            continue;
        PollResult r = accel_poll(&a);
        printf("R %s|%lu|%lu|%.3f|%d|%d|%d|%lu\n", poll_name(r), a.frames, a.errors, a.last_ms, a.last_polys,
               a.last_figs, a.last_redo, a.last_sent);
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
        else if (!strcmp(argv[k], "--turn-frames") && k + 1 < argc)
            turn_frames = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--quiet-frames") && k + 1 < argc)
            quiet_frames = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--list-room") && k + 1 < argc)
            list_room = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--gap") && k + 1 < argc)
            gap = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--quiet"))
            quiet = 1;
        else if (!strcmp(argv[k], "--no-tune"))
            no_tune = 1;
        else if (!strcmp(argv[k], "--no-batch"))
            no_batch = 1;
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
        else if (!strcmp(argv[k], "--no-delta"))
            no_delta = 1;
        else if (!strcmp(argv[k], "--grey-roofs"))
            grey_roofs = 1;
        else if (!strcmp(argv[k], "--true-roofs"))
            true_roofs = 1;
        else if (!strcmp(argv[k], "--no-windows"))
            no_windows = 1;
        else if (!strcmp(argv[k], "--measure-nv"))
            measure_nv = 1;
        else if (!strcmp(argv[k], "--no-runs"))
            no_runs = 1;
        else if (!strcmp(argv[k], "--windows"))
            windows = 1;
        else if (!strcmp(argv[k], "--win-far") && k + 1 < argc)
            win_far = atoi(argv[++k]);
        else if (!strcmp(argv[k], "--z80-trig"))
            z80_trig = 1;
        else {
            fprintf(stderr, "usage: %s [--read-hz N] [--write-hz N] [--hz N] [--bus N] [--device N] [--quiet] [--no-cull] [--no-strips] [--no-delta] [--fill] [--grey-roofs] "
                    "[--true-roofs] [--z80-trig] [--turn-frames N] [--quiet-frames N] [--list-room N] "
                    "[--gap N] [--no-windows] [--windows] [--win-far N] [--no-tune] [--no-batch] [--no-runs] [--measure-nv] [--pipe]\n", argv[0]);
            return 2;
        }
    }
    if (piped)
        return run_pipe();

    Transport *t = spi_open(bus, device, (uint32_t)(read_hz > write_hz ? read_hz : write_hz));
    if (!t)
        return 1;
    PiDebug d = {t, 0, 0, 0, 0, (uint32_t)read_hz, (uint32_t)write_hz};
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
    a.win_force = windows ? 1 : no_windows || true_roofs ? 0 : -1;
    a.windows = a.win_force != 0;
    a.measure = measure_nv;
    a.runs = !no_runs;
    if (win_far > 0) {
        a.win_far = win_far;
        a.win_far_set = 1;
    }
    a.delta = !no_delta;
    a.own_trig = !z80_trig;
    a.strips = !no_strips;
    a.quiet = quiet;
    if (turn_frames > 0)
        a.turn_frames = turn_frames;
    if (quiet_frames > 0)
        a.quiet_frames = quiet_frames;
    if (list_room > 0 && list_room < a.list_room)
        a.list_room = list_room;
    if (!no_tune)
        tune();
    if (no_batch)
        t->batch = NULL;
    if (!try_batch(&d))
        return 1;
    a.gap = gap > 0 ? gap : measure_gap(&d);
    PollResult last = P_LINK;
    int still = 0;                       /* polls running with nothing to do */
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
        if (r != P_IDLE && r != P_WAITING)
            still = 0;
        else if (still < 100000)
            still++;
        /* between frames, a poll every 0.2 ms or so; the game paused (a menu, even half way through a frame):
         * asleep most of the time, or at real-time priority the shell would never run */
        if (r == P_IDLE)
            pause_us(still < 300 ? 100 : 1000);
        else if (r == P_WAITING && still > 300)
            pause_us(1000);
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
    if (txb[0] == CMD_SRAM_W)
        d->wr_bytes += n;
    else
        d->rd_bytes += n;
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

/* ---- writes sent together: each still its own chip select ---- */
#define QUEUE_MAX 16
static uint8_t qb[MAX_TRANSFER];
#define Q_ALIGN 128                      /* spidev rounds each transfer in one call up to the DMA alignment (64 or
                                          * 128 bytes on ARM) before checking the total against its 4096 bufsiz */
#define Q_COST(n) (((n) + Q_ALIGN - 1) & ~(size_t)(Q_ALIGN - 1))
static size_t q_n[QUEUE_MAX], q_len, q_cost;
static int q_count;

int dbg_flush(PiDebug *d)
{
    int count = q_count;
    size_t at = 0;
    q_count = 0;
    if (!count)
        return 0;
    if (d->t->batch && count > 1) {
        d->t->speed = d->write_hz;
        d->commands += (unsigned long)count;
        d->bytes += q_len;
        d->wr_bytes += q_len;
        return d->t->batch(d->t, qb, q_n, count);
    }
    for (int k = 0; k < count; at += q_n[k++]) {
        memcpy(txb, qb + at, q_n[k]);
        if (x(d, q_n[k], d->write_hz))
            return -1;
    }
    return 0;
}

int dbg_queue_sram(PiDebug *d, uint32_t addr, const uint8_t *data, size_t n)
{
    if (!q_count)
        q_len = q_cost = 0;
    if ((q_count == QUEUE_MAX || q_len + n + 6 > sizeof qb || q_cost + Q_COST(n + 6) > sizeof qb) && dbg_flush(d))
        return -1;
    if (!q_count)
        q_len = q_cost = 0;
    if (n + 6 > sizeof qb)
        return dbg_write_sram(d, addr, data, n);
    addr6(CMD_SRAM_W, addr, n);
    memcpy(qb + q_len, txb, 6);
    memcpy(qb + q_len + 6, data, n);
    q_n[q_count++] = n + 6;
    q_len += n + 6;
    q_cost += Q_COST(n + 6);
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
    h->map_ver = r[MB_MAP_VER];
    h->cleared = r[MB_CLEARED];
    h->figs_seq = r[MB_FIGS_SEQ];
    h->figs_len = w16(r + MB_FIGS_LEN);
    memcpy(h->anims, r + MB_ANIMS, sizeof h->anims);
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
    h->vision = r[MB_VISION];
    h->light = r[MB_LIGHT];
}
ZP_END_OF_FILE
cat > "$D/accel.c" <<'ZP_END_OF_FILE'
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
ZP_END_OF_FILE
cat > "$D/city.c" <<'ZP_END_OF_FILE'
/* The city's maths (city.py, which follows city.asm step by step; see its notes): from the camera and the map's
 * rows in view, every building face that shows, back to front, clipped to the view and projected to the screen,
 * and the street cells with figures, in draw_cells' order; and the street dots.  Double precision, as Python's
 * floats, so with the Z80's trig (--z80-trig) the list is byte for byte city.py's.  With the Pi's own trig (the
 * default) the heading and pitch keep their fractions and the camera its fraction of a world unit. */
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "piaccel.h"

#define CELL_CODE 0x1F
#define CELL_WINDOWS 0x20                /* a building with windows (the map's "windows": fill_windows) */
#define CELL_HUMAN 0x40
#define CELL_ZOMBIE 0x80
#define SHADE_FACE 1
#define SHADE_ROOF 2
#define WALK_R 320                       /* WALK_TRY's margin */
#define BLD_R 256                        /* draw_bld's cull radius */
#define SCREEN_W 256
#define FIG_PX 2                         /* a figure's rectangle: this many pixels more each side */
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* a face's corners: index = x + 2 z + 4 top; faces -X, +X, -Z, +Z, roof */
static const int FACES[5][4] = {{0, 2, 6, 4}, {1, 3, 7, 5}, {0, 1, 5, 4}, {2, 3, 7, 6}, {4, 5, 7, 6}};
static const int PLANES[5] = {1, 2, 4, 8, 16};   /* near, left, right, top, bottom */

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
    v->light = h->light;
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

P3 camera_space_d(const View *v, double x, double y, double z)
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

int outcode(const View *v, P3 p)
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

double plane_dist(const View *v, P3 p, int plane)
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
int scaled(double a, double Z)
{
    double m = fabs(a) * 128 / Z + 0.5;
    if (m > 1e6)
        m = 1e6;
    int k = (int)m;
    return a >= 0 ? k : -k;
}

void project(const View *v, P3 p, int on, uint8_t *xy)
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
        double sd = plane_dist(v, s.p, plane);
        for (int k = 0; k < n; k++) {
            V e = poly[k];
            double ed = plane_dist(v, e.p, plane);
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

/* A clipped polygon's edges made by the clipping, not the building's own: both ends on one clip plane (bit k: the
 * edge k to k + 1).  Night vision draws no outline along them. */
static uint16_t cut_edges(const View *v, const V *poly, int n)
{
    uint16_t m = 0;
    for (int k = 0; k < n && k < 16; k++) {
        const V *a = &poly[k], *b = &poly[(k + 1) % n];
        if (!a->on || !b->on)
            continue;                    /* (an end of the building's own: its edge, or part of one) */
        for (int q = 0; q < 5; q++) {
            double ea = 1e-3 * (1 + fabs(a->p.Z)), eb = 1e-3 * (1 + fabs(b->p.Z));
            if (fabs(plane_dist(v, a->p, PLANES[q])) < ea && fabs(plane_dist(v, b->p, PLANES[q])) < eb) {
                m |= (uint16_t)(1u << k);
                break;
            }
        }
    }
    return m;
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

static Entry *emit(Frame *f, int col, int roof, const uint8_t (*pts)[2], int n)
{
    Entry *e = add(f);
    if (!e)
        return NULL;
    e->face = -1;
    e->cut = 0;
    e->dist = 0;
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
    return e;
}

/* The screen rectangle of the box xa..xb, ya..yb, za..zb, into (lo, hi) as (x0, y0, x1, y1), widened; the
 * whole view if any of it is behind the near plane */
void box_rect(const View *v, double xa, double xb, double ya, double yb, double za, double zb, int *r)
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

/* 1 if wall f (0 -X, 1 +X, 2 -Z, 3 +Z) of the cell x0..x1, z0..z1 comes within v->win_far of the camera, across
 * the ground: a wall further off has no windows (its panes a few pixels, shimmering, and costly) */
static int near_face(const View *v, int f, int x0, int x1, int z0, int z1)
{
    if (v->win_far <= 0)
        return 0;
    double dx, dz;
    if (f < 2) {
        dx = (f ? x1 : x0) - v->ux;
        dz = v->uz < z0 ? z0 - v->uz : v->uz > z1 ? v->uz - z1 : 0;
    } else {
        dz = (f == 3 ? z1 : z0) - v->uz;
        dx = v->ux < x0 ? x0 - v->ux : v->ux > x1 ? v->ux - x1 : 0;
    }
    return dx * dx + dz * dz <= v->win_far * v->win_far;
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
    int base = c->col[(j - c->j0) * g + i] & 0xFC;   /* the sides light or dark by the frame's lighting (the Next's
                                                      * light_frame: the city's time of day, at night the heading) */
    int col_x = v->light == 0 ? base : base | SHADE_FACE, col_z = v->light == 1 ? base : base | SHADE_FACE;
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
        uint16_t cut = 0;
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
            cut = cut_edges(v, poly, n);
            for (int k = 0; k < n; k++)
                project(v, poly[k].p, poly[k].on, pts[k]);
        }
        int bld = (byte & CELL_CODE) <= 15;     /* (a building: not the pad or the terraces) */
        Entry *e = emit(o, cols[f], f == 4 && bld, (const uint8_t (*)[2])pts, n);   /* (a roof: a building's; the
                                                  * pad's and the terraces' keep their colours, grey or not) */
        if (e) {
            e->cut = cut;
            if (bld) {
                int di = abs(i - v->cx), dj = abs(j - v->cz);
                e->dist = (uint8_t)(1 + (di > dj ? di : dj));
            }
        }
        if (e && f < 4 && bld && (byte & CELL_WINDOWS) && !wall && near_face(v, f, x0, x1, z0, z1)) {   /* its walls may have windows
                                                                                 * (fill_windows) */
            e->face = (int8_t)f;
            e->fw = (int16_t)(f == 0 ? x0 : f == 1 ? x1 : f == 2 ? z0 : z1);
            e->fs = (int16_t)(f < 2 ? z0 : x0);
            e->fh = (int16_t)h;
        }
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
                    e->x0 = e->y0 = 0;   /* (its place isn't needed: the Z80 does it) */
                    e->x1 = SCREEN_W - 1;
                    e->y1 = (uint8_t)(v->view_h - 1);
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

int cell_ord(const View *v, const City *c, int i, int j)
{
    int r = v->r, n = 2 * r + 1, di = i - v->cx, dj = j - v->cz;
    if (di < -r || di > r || dj < -r || dj > r)
        return -1;
    int byte = code_at(c, i, j);
    if (byte < 0 || (byte & CELL_CODE) == v->vd || (i != v->cx && walk_out(v, i, j)))
        return -1;
    int ki = di < 0 ? di + r : 2 * r - di, kj = dj < 0 ? dj + r : 2 * r - dj;   /* (row_at's k) */
    return kj * n + ki;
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
cat > "$D/figs.c" <<'ZP_END_OF_FILE'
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
ZP_END_OF_FILE
cat > "$D/fill.c" <<'ZP_END_OF_FILE'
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

#define BATCH_MAX 16
#define BATCH_FAILS 20                   /* groups refused before giving up on them */
/* several in one system call: chip select let go between them (cs_change) */
static int spi_batch(Transport *t, const uint8_t *tx, const size_t *n, int count)
{
    Spi *s = (Spi *)t;
    struct spi_ioc_transfer x[BATCH_MAX];
    static uint8_t rx[MAX_TRANSFER];
    size_t at = 0;
    if (count <= BATCH_MAX && t->batch) {
        memset(x, 0, sizeof x);
        for (int k = 0; k < count; at += n[k++]) {
            x[k].tx_buf = (unsigned long)(tx + at);
            x[k].len = (uint32_t)n[k];
            x[k].speed_hz = t->speed ? t->speed : s->hz;
            x[k].bits_per_word = 8;
            x[k].cs_change = k < count - 1;
        }
        if (ioctl(s->fd, SPI_IOC_MESSAGE(count), x) >= 0)
            return 0;
        static int fails;                /* refused: this group one at a time; given up after BATCH_FAILS */
        if (++fails >= BATCH_FAILS) {
            fprintf(stderr, "spi: %d transfers, %zu bytes at once: %s: one at a time from now on\n", count, at,
                    strerror(errno));
            t->batch = NULL;
        } else
            fprintf(stderr, "spi: %d transfers, %zu bytes at once: %s: these one at a time\n", count, at,
                    strerror(errno));
    }
    at = 0;
    for (int k = 0; k < count; at += n[k++])
        if (spi_exchange(t, tx + at, rx, n[k]))
            return -1;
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
    s->t.batch = spi_batch;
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
    static Transport t = {pipe_exchange, 0, pipe_close, NULL};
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
