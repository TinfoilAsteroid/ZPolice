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
