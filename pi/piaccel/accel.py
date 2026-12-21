"""PiAccel: the Pi's side of the handshake (mailbox.py). poll() does one step and returns what it did, so the same object
runs forever on the Pi (__main__.py) or a step at a time inside the emulator's loop (tests/test_piaccel.py)."""
import struct
import time
import traceback

from . import city
from . import mailbox as mb
from .protocol import page_address

MAILBOX = page_address(mb.MAILBOX_PAGE)


class BadMailbox(Exception):
    pass


class ListFull(Exception):
    pass


class PiAccel:
    def __init__(self, debug, clock=time.perf_counter, log=None):
        self.debug = debug
        self.clock = clock
        self.log = log
        self.last_seq = None
        self.frames = self.errors = 0
        self.last_ms = 0.0
        self.last_polys = 0
        self.last_list = None           # the last frame's entries (the tests look at them)

    def put(self, offset, *values):
        self.debug.write_sram(MAILBOX + offset, bytes(values))

    def poll(self):
        """one step: "no game" (no mailbox), "attached" (marked present), "idle", "done" or "error\""""
        h = mb.Header(self.debug.read_sram(MAILBOX, mb.HEADER))
        if not h.valid:
            self.last_seq = None
            return "no game"
        if h.present != mb.PRESENT_MARK:                # a new game (pi_init clears it at start-up)
            self.last_seq = None
            self.put(mb.PRESENT, mb.PRESENT_MARK)
            return "attached"
        if h.status != mb.ST_READY or h.command != mb.CMD_DRAW or h.frame_seq == self.last_seq:
            return "idle"
        if h.figs_seq != h.frame_seq:
            return "idle"                               # (the figures still moving: the whole frame after)
        return self.do_frame(h)

    def do_frame(self, h):
        self.put(mb.STATUS, mb.ST_BUSY)
        t0 = self.clock()
        n = 0
        try:
            entries = self.work(h)
            data = city.encode(entries)
            if mb.LIST + len(data) > mb.LIST_MAX:
                raise ListFull(f"{len(data)} bytes")
            self.debug.write_sram(MAILBOX + mb.LIST, data)
            self.put(mb.LIST_LEN, len(data) & 255, len(data) >> 8)
            n = sum(e[0] == "poly" for e in entries)
            self.last_list = entries
            self.frames += 1
            result, status, error = "done", mb.ST_DONE, 0
        except BadMailbox as e:
            result, status, error = "error", mb.ST_ERROR, mb.ERR_BAD_MAILBOX
            self._log(f"bad mailbox: {e}")
        except ListFull as e:
            result, status, error = "error", mb.ST_ERROR, mb.ERR_LIST_FULL
            self._log(f"list full: {e}")
        except Exception:
            result, status, error = "error", mb.ST_ERROR, mb.ERR_INTERNAL
            self._log(traceback.format_exc())
        if status == mb.ST_ERROR:
            self.errors += 1
        self.last_ms = (self.clock() - t0) * 1000
        self.last_polys = n
        stats = struct.pack("<4H", min(0xFFFF, int(self.last_ms)), self.frames & 0xFFFF, self.errors & 0xFFFF,
                            min(0xFFFF, n))
        self.debug.write_sram(MAILBOX + mb.STATS, stats)
        self.put(mb.ERROR, error)
        self.put(mb.DONE_SEQ, h.frame_seq)              # before the status: the Z80 reads DoneSeq first
        self.put(mb.STATUS, status)
        self.last_seq = h.frame_seq
        return result

    def work(self, h):
        """the frame's list, from the camera in the header and the map's rows in view"""
        if h.grid != 64 or not 1 <= h.view_r <= 16 or not 16 <= h.view_h <= 192 or h.near == 0:
            raise BadMailbox(f"grid {h.grid}, view_r {h.view_r}, view_h {h.view_h}, near {h.near}")
        if h.map_at + h.grid * h.grid > 0x2000 or h.col_at + h.grid * h.grid > 0x2000:
            raise BadMailbox(f"map at {h.map_at:04X}, colours at {h.col_at:04X}")
        view = city.View(h)
        g = h.grid
        j0 = max(0, view.cz - view.r - 1)               # the rows in view, and one each side (nb_cover)
        j1 = min(g - 1, view.cz + view.r + 1)
        rows = {}
        if j0 <= j1:
            n = (j1 - j0 + 1) * g
            m = self.debug.read_sram(page_address(h.map_page, h.map_at + j0 * g), n)
            c = self.debug.read_sram(page_address(h.map_page, h.col_at + j0 * g), n)
            for j in range(j0, j1 + 1):
                k = (j - j0) * g
                rows[j] = (m[k:k + g], c[k:k + g])
        return city.frame(view, city.City(view, rows, h.htab))

    def _log(self, text):
        if self.log:
            self.log(text)
