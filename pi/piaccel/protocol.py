"""The official ZX Spectrum Next Pi debug interface (core 3.02.04 on, pi_debug_control; docs/PIACCEL.md). Copied from EliteNext's Pi/pirender.

One command is one SPI chip select: every byte sent clocks one back. A transport runs one command:
exchange(bytes) -> bytes, the same length. SpiTransport (transport.py) on the Pi, nexsim.PiDebugSlave in the tests.
"""

CMD_NOP = 0xA0
CMD_VERSION = 0xA1
CMD_STATUS = 0xA2
CMD_SYSTEM = 0xA3
CMD_CPU_PAUSE = 0xA4
CMD_CPU_RESUME = 0xA5
CMD_CPU_SSTEP = 0xA6
CMD_SRAM_R = 0xA7
CMD_SRAM_W = 0xA8
CMD_BRAM_R = 0xA9
CMD_BRAM_W = 0xAA
CMD_NEXTREG_R = 0xAB
CMD_NEXTREG_W = 0xAC
CMD_CPU_REG_R = 0xAD
CMD_CPU_REG_W = 0xAE

SRAM_BASE = 0x40000         # 8K page p is at SRAM_BASE + p * 0x2000
BRAM_PAGES = (0x0A, 0x0B, 0x0E)   # banks 5 and 7: block RAM only, not reachable with the SRAM commands


def page_address(page, offset=0):
    """the physical SRAM address of an 8K page's byte"""
    return SRAM_BASE + page * 0x2000 + offset


def bank_address(bank16, offset=0):
    """the physical SRAM address of a 16K bank's byte (Layer 2's NextReg $12 / $13 count in these)"""
    return SRAM_BASE + bank16 * 0x4000 + offset


class DebugError(RuntimeError):
    pass


class PiDebug:
    """The commands. max_transfer: the most bytes one command may move (spidev's buffer is 4096 by default)"""

    def __init__(self, transport, max_transfer=4096):
        self.transport = transport
        self.max_transfer = max_transfer
        self.commands = 0               # commands sent, bytes sent (for the stats)
        self.bytes = 0

    def _x(self, sent):
        sent = bytes(sent)
        reply = self.transport.exchange(sent)
        self.commands += 1
        self.bytes += len(sent)
        if len(reply) != len(sent):
            raise DebugError(f"sent {len(sent)} bytes, {len(reply)} came back")
        return reply

    def version(self):
        """(version, capabilities)"""
        r = self._x([CMD_VERSION, 0, 0, 0])
        return r[2] >> 4, r[3]

    def status(self):
        """(status, hotkeys); status: had reset, bus state (2 bits, 2 = paused), DMA active_n, halted_n, 0, 0, error"""
        r = self._x([CMD_STATUS, 0, 0, 0])
        return r[2], r[3]

    def system(self, bits):
        self._x([CMD_SYSTEM, bits & 0x1F])

    def pause(self):
        self._x([CMD_CPU_PAUSE])

    def resume(self):
        self._x([CMD_CPU_RESUME])

    def read_sram(self, addr, n):
        out = bytearray()
        step = self.max_transfer - 7
        while n > 0:
            k = min(n, step)
            r = self._x([CMD_SRAM_R, addr >> 16 & 0x1F, addr >> 8 & 0xFF, addr & 0xFF, k >> 8, k & 0xFF] + [0] * (k + 1))
            out += r[7:7 + k]
            addr += k
            n -= k
        return bytes(out)

    def write_sram(self, addr, data):
        step = self.max_transfer - 6
        for s in range(0, len(data), step):
            chunk = data[s:s + step]
            a = addr + s
            self._x(bytes([CMD_SRAM_W, a >> 16 & 0x1F, a >> 8 & 0xFF, a & 0xFF, len(chunk) >> 8, len(chunk) & 0xFF])
                    + bytes(chunk))

    def nextreg(self, reg):
        return self._x([CMD_NEXTREG_R, reg & 0xFF, 0, 0])[3]

    def set_nextreg(self, reg, value):
        self._x([CMD_NEXTREG_W, reg & 0xFF, value & 0xFF, 0])
