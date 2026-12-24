"""The mailbox the Z80 and the Pi share: 8K page MAILBOX_PAGE (PAGE_PIACCEL), the same layout as piaccel.asm
(tests/test_piaccel.py checks they agree). Each byte has one writer, noted below.

The handshake, one frame at a time:
  Z80  Command = WAIT, the camera block, the heights, the draw distance, FrameSeq + 1, then Command = DRAW
       (pi_begin)
  Pi   on Status READY, Command DRAW and a new FrameSeq: Status = BUSY, reads the city map's rows in view, writes
       the list (from LIST), then DoneSeq = FrameSeq and Status = DONE (or ERROR)
The Pi can't read banks 5 and 7 (block RAM, not SRAM), so what it needs from the resident page 11 (the camera, the
trig, htab) the Z80 copies here.
  Z80  on DONE / ERROR with DoneSeq = FrameSeq: Status = READY, then draws the list (pi_draw_city)
"""
import struct

MAILBOX_PAGE = 96                   # PAGE_PIACCEL
MAGIC = b"ZPPI"
VERSION = 2

MAGIC_AT = 0            # assembled
VERSION_AT = 4          # assembled
COMMAND = 5             # Z80
STATUS = 6              # Pi (the Z80 sets it back to READY)
FRAME_SEQ = 7           # Z80
DONE_SEQ = 8            # Pi
PRESENT = 9             # Pi (cleared by pi_init)
ERROR = 10              # Pi
VIEW_R = 11             # Z80, each frame: the draw distance in cells
MAP_PAGE = 12           # assembled: city_map and city_col's 8K page
MAP_AT = 13             # DW city_map's offset in it
COL_AT = 15             # DW city_col's
GRID = 17               # assembled: the constants the maths needs
VIEW_H = 18
VIEW_CY = 19
NEAR = 20
VOID = 21
FLAGS = 22
HORIZON = 23            # Z80, each frame: the horizon row
CANVAS_PAGE = 24        # Z80, each frame: the 8K page of the shadow Layer 2's first row
GREY = 25               # assembled: a grey (the roofs of a Pi showing it draws: pi/c --grey-roofs)
SKY = 26                # assembled: the view's colours, sky (the wall's), ground, the street dots
GROUND = 27
DOT = 28
DOT_R = 29              # Z80, each frame: dot_r
MAP_VER = 30            # Z80, each frame: map_ver (the map changed when it does)
FIGS_SEQ = 31           # Z80, each frame: FrameSeq once the figures have moved (the frame's second half)
CAMERA = 32             # Z80, each frame: cam_x (3), cam_z (3), cam_y (2), yaw_frac, yaw, pitch_frac, pitch
TRIG = 44               # Z80, each frame: sin_y, cos_y, sin_p, cos_p, S7.8
LIST_LEN = 52           # Pi: DW the list's bytes, its end mark included
STATS = 54              # Pi: DW ms, DW frames, DW errors, DW polygons
HTAB = 64               # Z80, each frame: htab, the 32 building heights (bank 5, where it is, is out of the Pi's reach)
LIGHT = 129             # Z80, each frame: light_axis, the buildings' sides lit (0 Z, 1 X, 2 both)
VISION = 128            # Z80, each frame: vision_mode (pi/c: night vision green drawn as outlines)
CFG_WIN = 136           # Z80, with the settings: PI WINDOWS, the walls' windows to so many cells, 0 none (pi/c)
CFG_SEQ = 137           # Z80, each level: the settings' count (pi_level), then the settings:
CFG_UP = 138            # DW the SPI clock reading the Next, MHz 8.8 (pi/c)
CFG_DOWN = 140          # DW writing to it
CFG_QUIET = 142         # 1: log nothing
CFG_FILL = 143          # 1: the Pi draws the view (pi/c --fill)
MODE = 144              # Z80, each frame: the Present mark it was posted under
CLEARED = 145           # Z80, each frame: 1 if it cleared this frame's buffer (DMA) before posting it
FIGS_LEN = 146          # Z80, each frame: DW the bytes used at FIGS
LIST2 = 148             # Pi (pi/c drawing): DW the second list's offset
VIEW_SEQ = 150          # Pi (pi/c drawing): FrameSeq once the first list is there
ANIMS = 151             # assembled: the figures' purposes (9), for pi/c
FIGS = 0x1600           # Z80, each frame (pi/c): the figures, particles and rounds to place (pi_pack.asm)
DIRTY_PAGE = 0x1E00     # Z80, each frame (pi/c drawing): the last frame's buffer, then how many boxes the Z80 drew
DIRTY_N = 0x1E01        #   in over the Pi's view
DIRTY = 0x1E04          #   and the boxes: x, y, x, y each
LIST_MAX = FIGS         # the list ends before them
LIST = 160              # Pi: the list (pi/c drawing: the first), to LIST_MAX
SIZE = 0x2000
HEADER = 160            # the bytes read each poll

CMD_DRAW = 0
CMD_WAIT = 1
ST_READY = 0
ST_BUSY = 1
ST_DONE = 2
ST_ERROR = 3
PRESENT_MARK = ord("P")  # present, the maths only (this package)
FILL_MARK = ord("F")     # present, and it draws the whole view (pi/c)
DOTS_MARK = ord("S")     # present, its list has the street dots and strips (pi/c's default)
FLAG_WALL = 1           # SKY_IS_WALL

LIST_END = 0            # the list's entries: n (1..127) a polygon (n, colour, n x (x, y)),
LIST_FIG = 0x80         # LIST_FIG, DW map index: a cell with figures, LIST_END
LIST_STRIP = 0x82       # a strip: colour, first row, rows, then each row's left and right x (pi/c)
LIST_DOTS = 0x83        # street dots: how many, then x, row each (pi/c)
LIST_RECT = 0x81        # a rectangle: x, y, width, rows, colour (pi/c, as the rest)
LIST_SPR = 0x84         # a figure placed: record, centre x, top row, rows, purpose, frame, colour
LIST_DEVIL = 0x85       # the devil: its record
LIST_PARTS = 0x86       # particles: pixels across, how many, then x, row, colour each
LIST_LINE = 0x87        # a line: x, row, x, row, colour
LIST_SPANS = 0x88       # as a strip
LIST_RUNS = 0x89        # one row's runs: row, how many, 4 colours, then x and colour << 6 | length - 1 each

ERR_INTERNAL = 1        # ERROR's codes: the maths failed,
ERR_BAD_MAILBOX = 2     #   a value out of range,
ERR_LIST_FULL = 3       #   the list doesn't fit the page


def s16(v):
    return v - 0x10000 if v & 0x8000 else v


class Header:
    """the mailbox's first HEADER bytes, as read"""

    def __init__(self, raw):
        r = self.raw = bytes(raw)
        self.magic = r[MAGIC_AT:MAGIC_AT + 4]
        self.version = r[VERSION_AT]
        self.command, self.status, self.frame_seq, self.done_seq = r[COMMAND], r[STATUS], r[FRAME_SEQ], r[DONE_SEQ]
        self.present, self.error, self.view_r = r[PRESENT], r[ERROR], r[VIEW_R]
        self.map_page = r[MAP_PAGE]
        self.map_at, self.col_at = struct.unpack_from("<HH", r, MAP_AT)
        self.grid, self.view_h, self.view_cy, self.near, self.void, self.flags = r[GRID:FLAGS + 1]
        self.horizon, self.canvas_page, self.grey = r[HORIZON], r[CANVAS_PAGE], r[GREY]
        self.map_ver, self.figs_seq = r[MAP_VER], r[FIGS_SEQ]
        self.light = r[LIGHT] if len(r) > LIGHT else 0
        c = r[CAMERA:CAMERA + 12]
        self.cam_x = c[0] | c[1] << 8 | c[2] << 16          # world units * 256
        self.cam_z = c[3] | c[4] << 8 | c[5] << 16
        self.cam_y = s16(c[6] | c[7] << 8)
        self.yaw, self.pitch = c[9], c[11] - 256 if c[11] & 0x80 else c[11]
        self.sin_y, self.cos_y, self.sin_p, self.cos_p = (s16(v) for v in struct.unpack_from("<4H", r, TRIG))
        self.htab = [s16(v) for v in struct.unpack_from("<32H", r, HTAB)]

    @property
    def valid(self):
        return self.magic == MAGIC and self.version == VERSION
