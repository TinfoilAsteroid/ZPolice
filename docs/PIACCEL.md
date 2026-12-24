# The Pi accelerator: the city's maths on a Raspberry Pi

A Raspberry Pi Zero on the Next's accelerator header can read and write the Next's memory, NextRegs and CPU directly over the official Pi debug interface, with no Z80 code running. Z-Police uses it to hand the city's maths to the Pi: see [Z-Police's Pi accelerator](#z-polices-pi-accelerator) below (what's still to do is in [TODO.md](../TODO.md#pi-accelerator-2026-11-25)).

The interface itself (from [Overview](#overview) to [Addresses](#addresses), [Limits](#limits) and [Using it from the Pi](#using-it-from-the-pi-python)) is copied from EliteNext's `PIRENDER.md`, where the same approach draws Elite's ships. `pi/piaccel/protocol.py`, `transport.py` and nexsim's `PiDebugSlave` are EliteNext's code.

Sources: the official core's `pi_debug_control` (core 3.02.04 on, by David Saphier, in the ZX Spectrum Next FPGA tree under `cores/zxnext/src/device/pi_debug_control`, with a `readme.txt`), and [NextTang](https://github.com/jattree/NextTang), which carries the same logic and a Python client (`host/debug/nexttang_debug/protocol.py`) checked against it in simulation. Read from NextTang on 2026-11-23; check the official readme before relying on a detail.

## Overview

- The **Pi is the SPI master** and the FPGA is the slave. The Pi's own SPI0 pins are used, so Linux `spidev` works as is.
- **SPI mode 0** (CPOL 0, CPHA 0), most significant bit first.
- **One command is one chip select.** Every byte the Pi sends clocks one byte back. Raising chip select resets the slave's command state.
- The Pi sends `00` whenever it has nothing to send (filler while reading). If the Pi loses sync the slave goes into an error state (status bit 0); dropping chip select and starting again clears the command state.
- Main memory (SRAM) can be read and written **while the Z80 runs**. Banks 5 and 7 and the CPU registers need the CPU paused.

## Pins and enabling it

| Pi GPIO | SPI0 signal | Direction when the slave is on |
|---|---|---|
| 8 | CE0 | Pi to Next |
| 9 | MISO | Next to Pi |
| 10 | MOSI | Pi to Next |
| 11 | SCLK | Pi to Next |

NextReg `0xA0` (Pi peripheral enable):
- bit 1: Pi SPI0 **slave**, the debug interface (the Pi is master).
- bit 0: Pi SPI0 **master**, the older mode where the Next drives the Pi through ports `0xE7` / `0xEB`.

The two modes use the same pins, so only one can be on; the slave takes priority. The Pi's UART (GPIO 14 / 15) is separate, so a NextPi / AlpineNext console over UART keeps working. Set bit 1 from the Z80 at start up (read NextReg `0xA0` first and keep its other bits), or by any other means that writes NextRegs.

## Commands

Every valid command byte has `A` as its upper nibble. `xx` is a filler byte the Pi sends (`00`); "junk" is a byte that comes back undefined.

| Byte | Command | Pi sends | Reply | Needs |
|---|---|---|---|---|
| `A0` | NOP | `A0` | | |
| `A1` | VERSION | `A1 xx xx xx` | byte 2: version in bits 7:4; byte 3: capabilities | |
| `A2` | STATUS | `A2 xx xx xx` | byte 2: status; byte 3: hotkeys | |
| `A3` | SYSTEM | `A3 bits` | | |
| `A4` | CPU PAUSE | `A4` | poll STATUS until paused | |
| `A5` | CPU RESUME | `A5` | cancels a pause or a step at once | |
| `A6` | CPU STEP | `A6` | runs one instruction, then pauses (acts as PAUSE if not paused) | |
| `A7` | SRAM READ | `A7 A20:16 A15:8 A7:0 L15:8 L7:0`, then `L + 1` fillers | byte 6 junk, data from byte 7 | |
| `A8` | SRAM WRITE | `A8 A20:16 A15:8 A7:0 L15:8 L7:0 data...` | | |
| `A9` | BRAM READ | `A9 A15:8 A7:0 L15:8 L7:0`, then `L + 1` fillers | byte 5 junk, data from byte 6 | CPU paused |
| `AA` | BRAM WRITE | `AA A15:8 A7:0 L15:8 L7:0 data...` | | CPU paused |
| `AB` | NEXTREG READ | `AB reg xx xx` | byte 3: value | |
| `AC` | NEXTREG WRITE | `AC reg value xx` | | |
| `AD` | CPU REG READ | `AD reg xx xx` | byte 3: value | CPU paused |
| `AE` | CPU REG WRITE | `AE reg value xx` | | CPU paused |

### Info bytes

- **Version:** bits 7:4.
- **Capabilities** (bit 7 to 0): tape hotkeys, CPU registers, BRAM (banks 5 / 7), pause / resume / step, SRAM, NextReg write, NextReg read, system. VERSION and STATUS are always there.
- **Status** (bit 7 to 0): had reset, bus state (2 bits: `00` running, `01` stopping the CPU, `10` paused, `11` releasing for one step), DMA active (active low), CPU halted (active low), 0, 0, had error.
- **Hotkeys:** `0 0 0 Q W E R T` (tape controls, pulsed).
- **System bits** (`A3`): `01` soft reset, `02` hard reset, `04` DivMMC NMI, `08` Multiface NMI, `10` CTC channel 3 interrupt.

### CPU register numbers (`AD` / `AE`)

| Reg | No. | Reg | No. | Reg | No. |
|---|---|---|---|---|---|
| A | 00 | A' | 08 | IXH | 10 |
| F | 01 | F' | 09 | IXL | 11 |
| B | 02 | B' | 0A | IYH | 12 |
| C | 03 | C' | 0B | IYL | 13 |
| D | 04 | D' | 0C | SPH | 14 |
| E | 05 | E' | 0D | SPL | 15 |
| H | 06 | H' | 0E | PCH | 16 |
| L | 07 | L' | 0F | PCL | 17 |
| I | 18 | R | 19 | | |

`1A` reads the CPU state: `0 0 IM1 IM0 0 HALT IFF2 IFF1`. `1B` writes HALT, IFF2 and IFF1 only. NextTang clears HALT when it sets PC, as JNext does, or the CPU stays parked on the HALT.

## Addresses

SRAM commands take a **21 bit physical address** (2 MB), not a Z80 address.

- 8K page `p` is at `0x40000 + p * 0x2000` (16K bank `b` is at `0x40000 + b * 0x4000`).
- To turn a Z80 address into a physical one, read the MMU slot's page from NextReg `0x50 + (addr >> 13)` with `AB`.
- **Banks 5 and 7 are only in FPGA block RAM** (8K pages `0A`, `0B` and `0E`). An SRAM write to them doesn't reach what the Z80 or the ULA sees, and an SRAM read doesn't see what the Z80 wrote. Use the BRAM commands, with the CPU paused: address bit 15 = 0 is bank 5 (16K), 1 is bank 7 (8K); the address wraps at the bank's size. **For Z-Police this matters:** the resident page 11 (`PAGE_MAIN`: the camera, the trig, `htab`) is bank 5's second half, so the Pi can't read it while the game runs. The Z80 copies what the Pi needs into the mailbox instead.
- **ROM (page `FF`) can't be reached.** NextTang reads it as `FF`.

Z-Police's pages the Pi uses ([MEMORYMAP.md](../MEMORYMAP.md)):

| What | 8K page | Physical |
|---|---|---|
| `city_col`, `city_map` (`PAGE_OCC1`) | 7 | `0x4E000` (`city_col`), `0x4F000` (`city_map`) |
| Layer 2 buffer A (`L2_BANK_A`, 16K banks 9 to 11) | 18 to 23 | `0x64000` to `0x6FFFF`; the view (top 128 rows) to `0x6BFFF` |
| Layer 2 buffer B (`L2_BANK_B`, 16K banks 12 to 14) | 24 to 29 | `0x70000` to `0x7BFFF`; the view to `0x77FFF` |
| The mailbox (`PAGE_PIACCEL`, PI_ACCEL builds) | 96 | `0x100000` |

Which buffer is drawn into changes each frame (`l2_flip`): read NextReg `0x13` (the one being drawn) with `AB` rather than assume.

## Limits

- **Speed.** NextTang runs it cleanly at up to 3 MHz SCLK (its slave is reached through an FPGA side master, not a real Pi). That's about 375 KB/s less 6 bytes a command. The top speed on a real Next with a real Pi is not known: measure it.
- **Pausing stops only the CPU.** Video, sound, timers and the copper carry on, and an interrupt due during a pause is missed.
- **Contention.** SRAM port C shares the memory with the CPU and the DMA. What it costs the Z80 at 28 MHz isn't known: measure it.
- **Frame size.** NextTang splits transfers into 256 byte frames because of its UART link. Over SPI from a Pi the length field allows up to 65535 bytes in one command; `spidev`'s own buffer limit (4096 bytes by default, the `bufsiz` module parameter) is what to watch.

## Using it from the Pi (Python)

Enable SPI on the Pi (`dtparam=spi=on` in `config.txt`, giving `/dev/spidev0.0` for CE0). A transport is one `exchange` method ([pi/piaccel/transport.py](../pi/piaccel/transport.py)):

```python
import spidev

class SpiTransport:
    """One call is one chip select: send every byte, return every byte that came back."""

    def __init__(self, bus=0, device=0, hz=3_000_000):
        self.spi = spidev.SpiDev()
        self.spi.open(bus, device)
        self.spi.mode = 0
        self.spi.max_speed_hz = hz

    def exchange(self, sent: bytes) -> bytes:
        return bytes(self.spi.xfer2(list(sent)))
```

Using [pi/piaccel/protocol.py](../pi/piaccel/protocol.py):

```python
from piaccel.protocol import PiDebug, page_address
from piaccel.transport import SpiTransport

debug = PiDebug(SpiTransport())
print(debug.version())                                   # (version, capabilities)
row = debug.read_sram(page_address(7, 0x1000), 64)       # city_map's first row
shown = debug.nextreg(0x12)                              # the 16K bank on screen
```

Or by hand, a write of `data` at physical address `a`:

```python
n = len(data)
spi.xfer2([0xA8, a >> 16 & 0x1F, a >> 8 & 0xFF, a & 0xFF, n >> 8, n & 0xFF, *data])
```

## Testing without hardware

`nexsim.PiDebugSlave(cpu)` ([tools/nexsim.py](../tools/nexsim.py)) is the interface as the Pi sees it, with the same `exchange(bytes) -> bytes` shape as `SpiTransport`, so the Pi's code drives the emulator unchanged. It models what matters for the Next: off until NextReg `0xA0` bit 1, physical SRAM addresses, banks 5 and 7 out of reach of the SRAM commands (and only through BRAM while paused), the error bit. It doesn't stop the emulated CPU on PAUSE: it sets `paused`, which a test has to honour. (It caught the first bug: the Pi reading `htab` from bank 5 got zeros, as it would on the Next.)

## Z-Police's Pi accelerator

**What the Pi does:** the maths of the city view. From the camera (position, heading, pitch) and the city map, it works out every building face that shows, back to front as `draw_city` would, clipped to the view and projected to the screen, and which street cells have figures to draw. **What the Z80 still does:** everything else, including filling those polygons (`fill_poly`), the figures, the dots, the bullets and the HUD. The next step, the Pi filling the polygons itself into the Layer 2 buffer, is on the TODO list once the maths is proven on hardware.

Without a Pi, or with one that stops answering, the Z80 draws the city itself (`draw_city`), so a PI_ACCEL build runs on any **2MB** Next. (The mailbox is page 96, past the 1MB of an unexpanded Next, because pages 0 to 95 are all in use. The .nex asks for 2MB.)

| Part | Where |
|---|---|
| The Z80 side (build with `PI_ACCEL`) | [piaccel.asm](../piaccel.asm), in the resident page; the mailbox's header assembled into page 96 (`zpolice.asm`); `pi_begin` and `pi_draw_city` called from `main_loop` |
| The Pi side | [pi/piaccel](../pi/piaccel): `protocol.py` (the commands), `transport.py` (spidev), `mailbox.py` (the layout), `city.py` (the maths), `accel.py` (the handshake), `__main__.py` |
| Tests | [tests/test_piaccel.py](../tests/test_piaccel.py), on nexsim's slave, building `tests/pi.nex` |

### Each frame

1. `pi_begin` (`main_loop`, after the game logic, before the view is cleared): the Pi is used this frame if it has marked itself present and its status is ready. Command = wait, then the camera block (`cam_x` to `pitch`, 12 bytes), the trig (`sin_y`, `cos_y`, `sin_p`, `cos_p`), `htab` and the draw distance, FrameSeq + 1, then Command = draw.
2. While the Z80 clears the view and draws the street dots, the Pi (polling the mailbox) sets status busy, reads the map's rows in view (and one each side) from page 7, works out the frame, writes the list, then DoneSeq = FrameSeq and status done (or error).
3. `pi_draw_city` (in place of `draw_city`): waits for done or error with DoneSeq = FrameSeq, sets the status back to ready and draws the list: each polygon through `fill_poly`, each figure cell through `zombie_cell` and `human_cell`, in the list's order. Error: `draw_city`. No answer after `PI_WAIT_OUTER` x 65536 polls (about 1 s at 28 MHz): Command back to wait (so a Pi starting late doesn't), `draw_city`, and the Z80 draws for `PI_RETRY_FRAMES` (50) frames, or until a late answer comes in.

The game logic doesn't run again until the list is drawn, so the map doesn't change under the Pi.

### Drawing the view: only what changed, as rectangles (2026-12-11; rectangles and two lists from 2026-12-20)

With the Pi drawing the view (`pi_cfg_fill`), it sends only what changed since it last drew into that Layer 2 buffer (the two alternate, so that's two frames before), as rectangles and spans of one colour for the Next's DMA to fill, not as pixels:

- **The Pi's copies:** it keeps a copy of each buffer as it left it (by its first 8K page), and a mark on each pixel drawn over since. The pixels that differ, or are marked, are found again each frame and made into rectangles (`LIST_RECT`) and, where the edges slope, spans (`LIST_SPANS`): `pi/c/fill.c`, `encode_changes`. They may take in unchanged pixels of their own colour, so there are fewer of them. Rows broken into over 20 pieces go as pixels, straight into the buffer; so does everything past the list's room.
- **The first list** (at 160) is those rectangles, its end at List2, then ViewSeq (offset 150) = FrameSeq. The Next draws it while the Pi places the figures.
- **The second list** (at the offset in List2, 148), ready with DoneSeq: each figure, then what of the nearer buildings covers it, in the picture's own colours (rectangles and spans again, only the covered pixels: no polygon is filled whole over a figure any more), then the rounds and the particles.
- **The Next's DMA clears a buffer the Pi doesn't know:** `pi_valid` (a bit for each buffer) says which hold only the Pi's frame and the Next's drawing over it since. A level's start, a frame the Next drew itself (a time out, a change of who draws), a frame given up (GAME OVER, level complete) or a frame the Pi wasn't drawing clears it, and then `pi_begin` clears that buffer by DMA (`clear_screen`: the sky and the ground) before posting the frame, with Cleared = 1 (offset 145). The Pi takes its copy as that clear (the Next's horizon), so the first frame sends only the buildings and the dots.
- **What's drawn over the Pi's view:** what its own second list draws the Pi marks itself, as boxes round each. What the Next adds after it, all through `draw_line` (the bolt, the storm, the gunsight, the reticule), `pi_box` notes in the mailbox as boxes of two corners (from `$1E04`; `pi_end` writes the buffer's page and how many at `$1E00`, `$1E01`). Past 127 lines the first box becomes the whole view.
- `--no-delta`: the whole view, as pixels, every frame.

In the emulator (`test_c_delta`, `test_c_played`): every frame's picture exactly the one with the whole view sent, and exactly the one of the Pi's maths drawn by the Next, in five played scenes (levels 10, 25 and 40, the lich, the devil; each weapon; turning and pitching), with DMA+ and without. `test_c_no_room`: the same with too little room for the list, or for the boxes.

### The figures, particles and rounds placed by the Pi (from 2026-12-20)

`pi_figs` calls `pi_pack` ([pi_pack.asm](../pi_pack.asm), in page 97), which packs what there is to draw into the mailbox at `$1600`, its length at FigsLen (offset 146): a header of 18 bytes, then 16 bytes for each monster and human within the draw distance, 7 for each particle and 14 for each round (`PIF_*`, `PIR_*` in piaccel.asm). The Pi reads only that (200 to 600 bytes, not the 2,000 of the records), works out each one's place, size, purpose and frame (`pi/c/figs.c`) and sends it ready to draw: `LIST_SPR`, `LIST_DEVIL` (the Z80 still draws all of the devil), `LIST_PARTS`, `LIST_LINE`. [pi_draw.asm](../pi_draw.asm) only blits and plots. This is in both of the C's modes; the Python, and `--no-cull`, send the cells with figures as before and the Z80 places them.

The Pi uses the camera's fraction of a unit, where the Z80 uses whole units, so a figure can land a pixel from where the Z80 would put it. In the played scenes up to about 160 pixels of a frame's 32,768 differ.

### What it came to (2026-12-20)

The hardware build in the emulator, the same 16 frames before and after. The Next's own work, without its wait for the Pi:

| Mode | Scene | Before | After |
|---|---|---|---|
| The Pi draws | Level 10 | 16.7 ms | 14.1 ms |
| | Level 40 | 18.2 ms | 14.2 ms |
| The Pi's maths | Level 10 | 26.1 ms | 22.9 ms |
| | Level 40 | 22.4 ms | 17.8 ms |

The link with the Pi drawing, level 10, without the polls: bytes, and the time they take at 11 MHz writing and 4 MHz reading:

| | Before | After |
|---|---|---|
| Sent, turning | 28.7K (20.9 ms) | 0.6K (0.5 ms) |
| Sent, hovering | 10.7K (7.8 ms) | 0.1K (0.1 ms) |
| Read (the figures) | ~2.0K (3.9 ms) | 0.3K (0.6 ms); level 40: 0.7K (1.3 ms) |

Not measured: the Pi's own time, its system calls, and the whole frame on a real Next. The A/B setting below is for that.

### The Next's settings for the Pi (from 2026-12-03)

Four variables on the Next (`piaccel.asm`, in the resident page), sent to the Pi at each level's start (`pi_level`, from `next_level`: copied to the mailbox at 138 to 143, then CfgSeq at 137 counted on) and taken up by the Pi before its next frame. They override the Pi's command line.

| Variable | Default | |
|---|---|---|
| `pi_cfg_up` | `$0400` (4.0) | DW, MHz 8.8: the SPI clock for data from the Next to the Pi (the Pi reading) |
| `pi_cfg_down` | `$0B00` (11.0) | DW, MHz 8.8: from the Pi to the Next (the Pi writing) |
| `pi_cfg_quiet` | 1 | 1: the Pi logs the settings each time they're sent and the mean times every 500 frames (comparing, below: each turn); 0: every 50 frames' mean times (`/ram/piaccel.log` when the game started it) |
| `pi_cfg_fill` | 1 | 1: the Pi draws the view (as `--fill`), the Next only the figures; 0: the Pi's maths, the Next draws; 2: A/B, the two by turns, timed |

Drawing changing hands changes the Pi's Present mark (`S` or `F`). `pi_begin` notes the mark each frame is posted under (offset 144, Mode), and the Pi lets go of a frame posted under another one (the Next draws it, as it chose), so the switch is clean.

**Comparing them (A/B, from 2026-12-20):** with `pi_cfg_fill` 2 (PI FILL A/B in the debug menu, key 9) the Pi draws the view for 100 frames, then does only the maths for 100, and so on, and logs each turn whatever `pi_cfg_quiet` says. Fly steadily (hold a turn, say) through several turns, then read the log (`.p3 -e cat /ram/piaccel.log`):

    Pi draws: 95 frames, NN.N ms each (NN.N fps); the Pi ...: buildings ..., view ..., waiting ..., figures and list ...; the link: ...
    Pi's maths: 95 frames, NN.N ms each (NN.N fps); ...

"ms each" is the Next's whole frame, from one camera to the next: the number to compare. "waiting" is the Pi waiting for the Next to move the figures. The first 5 frames of a turn aren't counted. `--turn-frames` changes the 100.

**On a real Next (2026-12-21)**, reading at 4 MHz and writing at 11, one steady stretch of a level, by turns (the mean of the turns, and the lowest and highest):

| | Pi draws (22 turns) | Pi's maths (21 turns) |
|---|---|---|
| The Next's whole frame | **10.8 ms** (8.4-11.8), 92 fps | **26.2 ms** (25.1-27.5), 38 fps |
| The Pi's time in it | 5.7 ms | 9.1 ms |
| - buildings | 1.3 | 1.1 |
| - view | 3.3 | |
| - waiting for the Next | 0.7 | 3.5 |
| - figures and list | 0.3 | 4.4 |
| Read / written a frame | 1,035 / 613 bytes | 3,213 / 1,870 bytes |

No errors, no frame missed. So the Pi drawing is the default. Busier scenes (a late level, the devil) haven't been measured.

### Steadier frames (F5 and F7, 2026-12-21; measured on a real Next the same day)

PI FILL A/B on a real Next, 27 turns with the Pi drawing and 26 with its maths, 95 frames each (key 9, D's log), against F1's run before F5 and F7 (other scenes, so the drawing's numbers are near enough the same):

| The Next's whole frame | Before (F1) | Now: mean | Turns' means | Each turn: 95% within | Slowest | Over 20 ms |
|---|---|---|---|---|---|---|
| Pi draws | 10.8 ms (8.4-11.8) | 10.0 ms (100 fps) | 7.5-13.2 | mean + 0.6 to 3.2 | 16.8 | none |
| Pi's maths | 26.2 ms (25.1-27.5) | 17.0 ms (59 fps) | 14.2-21.3 | mean + 0.6 to 3.0 | 24.6 | 218 of 2,470 (6 busy turns) |

- The maths only is a third faster (38 -> 59 fps): F5's rectangles mostly, as in the emulator. The drawing is about the same.
- Within a turn the frames are even: 95% within 3 ms of the mean. What changes is the scene: the turns' means follow the view's bytes written (174 bytes: 8.0 ms; 892: 12.3 ms).
- The Pi took full clock, real-time priority and the writes together; 0 errors and 0 frames missed in 6,607. Its own time is 3.7-6.9 ms a frame, so the Next is the limit now, not the Pi or the link. In the busiest maths turns its waiting rose to 3 ms.
- Quiet, with the Pi drawing (500 frames each): 6.8 and 7.3 ms, slowest 8.1 and 10.2.

- **The log says how even the frames are:** after the mean, `95% within NN.N, slowest NN.N, N over 20` (ms; over 20: missed 50 fps).
- **F5, rectangles in the maths' list:** rows of a visible polygon that are alike go as `LIST_RECT` (3 rows or more), those between as `LIST_SPANS`, so the Z80 needn't look for the rectangles again. The Next's frame with the Pi's maths, played scenes, the hardware build in the emulator: level 10 23.1 -> 16.6 ms, level 25 20.8 -> 17.5, level 40 20.9 -> 17.3; the slowest of each 24.3 -> 17.7, 23.4 -> 19.8, 22.9 -> 19.7; the list half as long or less. The pictures are the same, pixel for pixel. Nothing changes with the Pi drawing.
- **F7, the link:**
  - Most polls read 32 bytes (to FigsSeq), not 160: 0.08 ms of link at 4 MHz, not 0.33. When the figures are ready only their length is read, not the header again. One poll in 20, and the first after each frame, is the whole header (new settings).
  - Between frames it polls about every 0.2 ms, not 0.5 and more. With the game paused it sleeps 1 ms between polls.
  - Writes go together in one system call (`dbg_queue_sram`, `dbg_flush`; `SPI_IOC_MESSAGE(n)` with `cs_change`): the list with the frame's end, the view's pixels with its list. Tried once at the start and read back; if it's not right, one at a time (`--no-batch`: always).
  - `SCHED_FIFO` priority 10 and the CPU's governor on `performance` until the Pi restarts (`--no-tune`: neither). The log says if either is refused.
  - The view is compared with its copy 4 bytes at a time.
  - **The gap** (the rest of F7, 2026-12-21): rows too broken up for the list go as pixels, and unchanged pixels
    between two changes are sent with them when that's cheaper than another transfer (they're the buffer's own, so
    nothing changes). It was a fixed 24 bytes. Now the Pi works it out at the start: 16 writes of 1 byte, then of
    129, as the view's go (together), the quickest of 8 tries each; the gap is a transfer's own cost over a byte's,
    8 to 512. The log says `the gap sent over: N bytes (a transfer X us, a byte Y us)`; `--gap N` sets it.

### Windows on the buildings (F25, 2026-12-21; fewer and only near from 2026-12-22)

With the Pi drawing the view, the walls of the buildings have windows: `fill_windows` (pi/c/fill.c) draws them into the Pi's own picture as each wall is filled, so everything after it (the view's changes, what covers each figure, the Pi's copy of each buffer) carries them with no change to the Next. With the Pi's maths only, or no Pi, the walls stay flat: the Z80 would fill them too slowly.

- **Perspective-correct:** each pixel's ray (camera space, depth 1) turned back to the world and met with the wall's plane (`Entry.face`, `fw`, `fs`, `fh`, set by `building` in city.c). From 2026-12-22 the maths is cheaper (`windows_row`): single precision, no `floor()`, and the ray worked out exactly only every 8th pixel (`WIN_STEP`), the point on the wall stepped in a straight line between; a run where the depth changes by more than 4% (`WIN_BEND`: near walls seen edge-on), or that crosses the plane's edge or the distance limit, is done a pixel at a time. Against the exact double-precision sum, on random walls within 3 cells: 5.6 times faster on a PC (likely more on the Pi Zero, whose double divides and `floor()` cost more), 0.28% of pane pixels a pixel out. First real-Next figures to beat (PI WINDOWS 3): buildings 1.2-4.9 ms a frame; at PI WINDOWS 9, 3.0-7.1.
- **Sizes (world units, 12.8 to the metre), from 2026-12-22:** bays 64 across (4 to a wall), storeys 80 (~6.2 m); the pane 24 x 18 in each (~1.9 x 1.4 m); none within 8 of the roof. About a third of the pane pixels of the first sizes (bays 32, storeys 40, panes 16 x 18), which cost too much on a real Next (below).
- **Colour:** the family's other shade: on a wall in the face shade the dark one, on the darker side the roof shade.
- **Only on the buildings the map gives them:** bit 5 of their city_map byte (CELL_WINDOWS; the map's "windows", set in the map editor; for now a random 25% of each city's buildings).
- **Not on:** roofs, the landing pad and the terraces (codes 16 and 17), the level's perimeter walls (nor the void past them), or a wall further across the ground than PI WINDOWS cells (and no pixel deeper than that): nearer walls only, as they show the panes best and cost the most to leave flat.
- **Options:** the Next's key 9 menu, **PI WINDOWS**: OFF, or 1-9 cells (256 units each), default 3 (`pi_cfg_win`, mailbox byte 136, sent with the other settings). On the Pi: `--no-windows`, or `--true-roofs` (the tests' pictures), flat whatever the Next says; `--windows` on all the same; `--win-far N` the distance in world units whatever the Next says. The Pi's log's settings line says which.
- **Checked** (`test_c_windows`): against the same frames flat, every pixel that differs is a wall turned to its pane colour; 570-2,050 pane pixels a frame in the played scenes (1,500-5,500 with the first sizes); the same monsters drawn; the hardware build's pictures the same; `--win-far 300` a subset of the panes (about 1,000 a frame fewer). `test_settings_mid_level`: PI WINDOWS changed in the menu is sent.
- **Cost, the first sizes on a real Next (2026-12-21, no A/B run):** the Next's frame 23.5-37.1 ms (mostly 26-32) against 9.6 flat, hovering 12.1 against ~7-8; the Pi 20-28 ms a frame (buildings 7-12 ms against 1-2: the per-pixel divide; view 10-17 against 2-4: 2,500-5,700 bytes a frame as pixels, too broken up for the list). F8 couldn't help: the Pi itself was the limit. Hence the fewer, nearer panes; still to be measured.
- **spidev's limit, found with it:** the Pi sends up to 16 writes in one system call; spidev rounds each up to the DMA alignment before checking the total against its 4K buffer, so a group near 4K was refused ("Message too large") and the Pi then sent one at a time for the rest of the run. Now `dbg_queue_sram` (protocol.c) counts each write rounded up to 128 bytes, so a group fits, and a refused group goes one at a time on its own (`spi_batch`, spi.c; given up after 20 refusals).

**Fixed with it:** in the Pi's view the landing pad and the terraces round it (the green barricades) had grey roofs, as the buildings' are while the Pi draws (proof it does). Only the buildings' roofs are grey now; the pad keeps its white and the terraces their green.

### The cheaper window maths on a real Next (2026-12-22)

PI WINDOWS 5 (windows on 25% of the buildings), 47 played blocks of 500 frames and 5 A/B turns each way; against the two runs before it (the old maths), the blocks with the view changing:

| | 3 cells, old maths | 9 cells, old maths | **5 cells, new maths** |
|---|---|---|---|
| The Next's frame | 11.4 ms | 13.9 ms | **10.1 ms** |
| The Pi's time | 6.5 ms | 8.8 ms | **5.8 ms** |
| — buildings (flat walls alone ~1.2) | 2.39 (most 4.9) | 4.70 (most 7.1) | **1.94 (most 3.5)** |
| Frames over 20 ms | 2.0% | 7.0% | **0.5%** |

- The windows' own share of the buildings' time (less the ~1.2 ms of flat walls): ~1.2 ms at 3 cells and ~3.5 at 9 with the old maths, ~0.75 at 5 cells with the new: about 3 times cheaper on the Pi (5.6 on a PC).
- A/B turns: the Pi drawing 7.3-8.1 ms (7.6 on average), its maths 13.1-15.6 (14.2): light scenes (48-154 view bytes a frame).
- Six single frames of 34-40 ms, one in each of six otherwise quiet blocks: not the windows (those blocks sent little); to watch.
- The GAME line showed the vision palettes not loaded (owned 7, palettes 0): the reason (vis_why, vis_code) is in the line from now on.
- The next run (PI WINDOWS 9, the new maths, 21 moving blocks): the frame 11.9 ms, the Pi 7.1, buildings 2.77 (most 4.5), 2.9% of frames over 20 ms; against 13.9, 8.8, 4.70 and 7.0% at 9 cells with the old maths. Its GAME line said why the vision palettes weren't there: 2, 596: the read returned 596 of the file's 2,056 bytes. A real Next's F_READ may stop short before the end; `fh_read` (file_handler.asm) now reads on until it has everything or the file ends (test_vision's test_short_reads: nexsim's `esx_read_max` stops each read at a boundary; without the fix the game doesn't even start).

### Night vision green as outlines (2026-12-22)

The Pi logs each change of vision mode ("vision: ..."), and the log's GAME line (key 9, D) ends with the vision modes owned (VIS_* bits: 7 all three), whether the level's vision palettes loaded (1), and the mode in use: N does nothing with none owned (a continued save game keeps the modes it was saved with, even in a debug build) or no LEVELnn.ZPV on the card.

With the Pi drawing the view and the vision mode night vision green (`vision_mode` 1, posted by the Next each frame at mailbox byte 128, `PIMB_VISION`), `fill_frame` (pi/c/fill.c, `fill_nv`) draws each building's faces black and its edges green, with no lighting:

- **Colours:** entries every vision palette keeps (tools/visionpal.py `KEEP`): faces `NV_FACE` 39 (MAP_BG, black), edges `NV_EDGE` 15 (HUD_COL, bright green), the window panes' outlines `NV_WIN` 51 (MAP_ZOMBIE_MID, mid green). The ground (the roads) is black too, with no street dots (from 2026-12-23: less to send). The sky and figures keep the night vision palette's colours. The perimeter wall above the horizon (SKY_IS_WALL) is black too, like its near cells.
- **Edges:** each face's, a line after it is filled, so nearer faces cover them as they do the faces. Edges the clipping made (the screen's edges, the near plane: both ends on one clip plane) aren't drawn (`Entry.cut`, `cut_edges` in city.c).
- **Windows:** on the buildings that have them (city_map bit 5, within PI WINDOWS), each pane's outline: the pixels where a row's panes start or end, across or down.
- **Cost:** the same maths as the flat view and the windows, plus the lines; the view's changes are a little more broken up, so a little more over the link. Not yet measured on a real Next.
- Without the Pi drawing (no Pi, or PI FILL off) night vision is still the palette's alone: a TODO item.

### Night vision monochrome and thermal by distance (2026-12-23)

With the Pi drawing the view and the vision mode night vision monochrome (`vision_mode` 2), each building is shaded by its distance from the VTOL, not by its colour family: the nearer, the lighter.

- **Distance:** in cells, the larger of across and along between the building's cell and the camera's (its own cell counted as 1): `Entry.dist` (city.c).
- **Greys (0 black .. 7 white):** walls 6, 5, 4, 3, then 2 from 5 cells on; each roof the shade of the walls a cell nearer: 7, 6, 5, 4, then 3 (`MONO_WALL`, `MONO_ROOF`, piaccel.h). One grey for all of a building's walls: no lighting. Windows two greys darker than their wall. The landing pad and the terraces keep their colours. The far perimeter wall standing for the sky (SKY_IS_WALL) is grey 2, as the furthest walls; the roads are grey 1 in the monochrome palette (they were 2: the far walls ran into them).
- **The ramp:** 8 entries only the monochrome palette has as greys, entries 0-2 of colour families 16-18 (kept free; `MONO_RAMP` in piaccel.h and tools/visionpal.py, the same: `test_c_mono`). A hand-tuned LEVELnn_NVM.json gets them too (gentables.py).
- **Thermal** the same, in blues: the same entries are a blue ramp in the thermal palette (`visionpal.RAMP["THM"]`, dark to light blue); its roads stay (0, 0, 1). Figures stay warm, as before.
- Without the Pi drawing, monochrome and thermal are still the palettes' alone (each family's brightness).
- `test_c_mono`: in both modes no building colour left, four or more shades used, the same monsters drawn, the ramps in every level's palettes.

### Rows as packed runs (`LIST_RUNS`, 2026-12-23)

A real Next's night vision green frames were 18.7-23.1 ms against 8-10 in normal vision, the Pi sending 3.3-5 KB a frame: thin outlines that move break rows into more than `RAW_SPANS` (20) pieces, and those rows went as pixels (the unchanged ones between the changes sent too). Measured in the emulator first (`--measure-nv`: each frame's sending worked out three ways, in the log), against the Next's own costs (16.9 us a transfer, 1.53 us a byte):

| A frame's link | Turning, level 10 | Cruising, level 10 | Hovering |
|---|---|---|---|
| As it was | 4.8 ms | 6.9 ms | 0.03 ms |
| The Next clearing the view black, the Pi sending what isn't | 22 ms + the clear (~4.7 ms) | 20 ms + the clear | 31 ms + the clear |
| The same, the green as packed runs | 3.8 ms + the clear | 3.5 ms + the clear | 3.2 ms + the clear |
| **What changed, the broken rows as packed runs** | **3.1 ms** | **3.7 ms** | **0.03 ms** |

So the rows too broken up go in the first list as `LIST_RUNS` (`$89`): the row, how many runs (1-255), the row's 4 colours, then 2 bytes a run: x, and the colour (0-3) << 6 | the length - 1 (1-64 pixels; a run may take in unchanged pixels of its own colour). `pl_runs` (pi_draw.asm) plots them straight into the row. A row of more than 4 colours or 255 runs, or past the list's room, still goes as pixels (`encode_runs`, fill.c). In every vision mode: normal vision's windows break rows up too. `--no-runs`: as pixels.

The roads black in night vision: when turning, the pixels' bytes about 60% fewer again (the street dots).

`test_c_runs`: night vision with windows, hovering and firing then turning, every frame's picture exactly the whole view's, with DMA+ and without, and as with the rows as pixels; the view's bytes a frame turning 2,900-3,350 against 8,400-9,000 as pixels.

### After F15 and F16 (real Next, 2026-12-21)

PI FILL A/B, 35 turns with the Pi drawing and 34 with its maths, 95 frames each; the same Pi program as the run below (89,024 bytes: F15 and F16 changed only the Next's code). The scenes were busier: the view's changes about 520 bytes a frame on average, against about 370 (one turn 1,360 bytes, the most seen: 14.3 ms).

| The Next's whole frame | The run below | This run |
|---|---|---|
| Pi draws, A/B turns | 9.1 ms (8 turns) | 9.6 ms (35 turns, 6.7-14.3) |
| Pi's maths, A/B turns | 14.5 ms (7 turns) | 14.8 ms (34 turns, 13.5-16.3) |
| Frames over 20 ms | 1 of 20,455 | none of 7,171 |
| Errors, frames missed | 0, 0 | 0, 0 |

Turns with about as much written, compared:

| Scene (bytes written a frame) | The run below | This run | Change |
|---|---|---|---|
| Pi draws, ~250-330 | 8.6-8.7 ms | 7.8-8.0 ms | ~0.6 ms faster |
| Pi draws, ~370-450 | 9.2-9.3 ms | 8.7-9.4 ms | ~0.3 ms faster |
| Pi draws, ~620-710 | 10.7-10.8 ms | 10.0-10.8 ms | ~0.4 ms faster |
| Maths, ~740-810 | 14.1-14.6 ms | 13.8-14.5 ms | ~0.2 ms faster |
| Maths, ~870-890 | 15.9 ms | 14.3-14.8 ms | ~1.2 ms faster |
| Maths, ~1,030-1,090 | 16.6 ms | 15.2-16.0 ms | ~1.0 ms faster |

- F15 and F16: an estimated 0.3-0.5 ms a frame (3-5%) with the Pi drawing, ~0.5 ms (~3%) with its maths (noisier: the run below had only 7 such turns). The emulator gave 1.2 ms; its views likely have more monsters in the cells drawn, where most of F15's saving is.
- Within a turn 95% of frames within about 1-3 ms of the mean; the slowest 17.8 ms drawing, 18.2 with the maths. The 37.8 ms frame of the run below didn't come again.
- The gap measured 10 bytes (a transfer 16.2 us, a byte 1.61 us; 11 the time before).
- The Pi 3.4-7.4 ms a frame, waiting 0.3: the Next is still the limit.
- Since F1 (before F2-F16): the Pi drawing 10.8 -> ~9.6 ms in busier scenes (likely more on the same ones), its maths only 26.2 -> ~14.8 ms (-43%), and frames over 20 ms with the maths from a regular thing to none.

### After the sights as sprites, F10, F11, F14 and the measured gap (real Next, 2026-12-21)

| The Next's whole frame | After F5 and F7 | Now |
|---|---|---|
| Pi draws, PI FILL A/B turns | 10.0 ms (27 turns, 7.5-13.2) | 9.1 ms (8 turns, 7.1-10.8) |
| Pi draws, played (500-frame blocks) | 6.8, 7.3 ms (2 blocks) | 9.1 ms (36 blocks, 7.5-11.2) |
| Pi's maths, A/B turns | 17.0 ms (26 turns, 14.2-21.3) | 14.5 ms (7 turns, 13.1-16.6) |
| Frames over 20 ms | none drawing; 218 of 2,470 with the maths | 1 of 20,455 (one of 37.8 ms), none with the maths |

- 0 errors and 0 frames missed. The comparison was short (8 turns) and the scenes differ, so the percentages (the maths ~15% faster, the drawing ~9%) are rough; the emulator gave 1.6 ms.
- Within a turn 95% of frames still within about 2 ms of the mean; the 500-frame blocks spread 2-4 ms, more scenes in each.
- The gap measured: 11 bytes (a transfer 17.0 us, a byte 1.53 us: the writes nearer 5 MHz than 11 on the wire). Too small a saving to show.
- The Pi 4.0-5.9 ms a frame, waiting 0.3: the Next is still the limit.

### Strips and the dots from the Pi (from 2026-12-03)

Profiled in the emulator (the ten render views, the Pi's time not counted), the Next's frame in the default mode was 28.9 ms, of which `fill_poly` 15.4 ms (edge walking 3 ms of it), `draw_dots` 2.9 ms, `clear_screen` 2.5 ms; the figures (projection and drawing) 0.7 ms and the rounds and particles 0.3 ms. So:

- **Strips** (`LIST_STRIP`, `$82`): each visible polygon is sent as only its own pixels, the ones it ends up owning in the Pi's picture: strips of rows with one span each (colour, first row, rows, then each row's left and right x). The Z80 puts them in `TA` / `TB` and fills from there (`fill_from_tables`, `fill_poly`'s spans and blocks, DMA+ included): no edges walked, nothing filled twice. The figures still go in between in the painter's order: a nearer polygon's strips are its pixels in front of them. A frame whose strips don't fit the mailbox goes as polygons (`--no-strips` always).
- **The street dots** (`LIST_DOTS`, `$83`) at the head of the list: the Pi works them out anyway; the Z80 only plots them (`draw_dots` skipped: the Pi marks itself `S`). They can land a pixel off where the Z80 would put them.
- Result: the Next's frame 28.9 -> 20.1 ms (fill 8.2 ms); the list 0.4 to 1.9K a frame (under 2 ms to write at 11 MHz). `test_c_culls`: every picture the whole list's but for the dots.
- **The figures, rounds and explosions projected by the Pi** (point 5): left then, as about 1 ms of the Next's 20; in played scenes they were 6 to 8 ms, and the Pi places them since 2026-12-20 (above).

### Two clocks, the map copied, the frame in two stages (from 2026-12-03)

- **Two SPI clocks:** `--read-hz` (4 MHz by default) for reading the Next and `--write-hz` (11 MHz) for writing to it, as a real Next managed (`--hz` sets both). Each exchange carries its own clock (`spidev`'s per-transfer speed).
- **The map copied:** the Pi keeps the whole map (`city_map`, `city_col`, 8K) and reads it again only when the mailbox's MapVer (offset 30, `map_ver`) changes: the game counts it on (`MAP_CHANGED`) wherever it changes a cell's code or colour: each level's start, a base tile destroyed, the devil's buildings coming down. The figures' marks in the map change every frame, so the Pi leaves them out and works from the packed figures. That saves about 3K of reading a frame (~8 ms at 3 MHz). `--no-cull` still reads the rows fresh, as the Python does.
- **Two stages:** `pi_begin` now runs as soon as the camera is set (`setup_frame`), before the rest of the game logic, and the Pi works out the buildings and fills them (for the occlusion; with `--fill`, draws and sends the view) **while the Next moves the monsters, the specials, the rounds and the humans**. `pi_figs`, after the logic, sets FigsSeq (offset 31) = FrameSeq and copies `htab` again; the Pi then reads the packed figures, merges them into the order (each after its cell's building) and sends the list. The Next draws the HUD (the lower third, the gauges) while it waits, then the view. GAME OVER and level complete cancel the frame (`pi_cancel`). The Python waits for FigsSeq and does the whole frame then.
- **The log** (every 50 frames, without `--quiet`): the mean of the Next's whole frame, the Pi's time in it (buildings, view, waiting, figures and list) and the link's bytes.

In the emulator the pictures are as before (`test_c_culls`: pixel for pixel), and `test_c_map_copy` checks the copy: a building knocked down with the count, every picture the Python's; without it, the Pi's still shows the building. (The emulator's Pi takes no time, so the overlap shows only on the real thing.)

### The program sent and started by the game (from 2026-12-02)

`tools/pi_build.py` cross-compiles `pi/c` on the PC with Zig (`zig cc -target arm-linux-musleabihf -mcpu=arm1176jzf_s -static`: a 58K program for any Pi on the Next) into `pi/bin/piaccel`, and writes `ZPDATA/PIVER.ZPD` (a shell line: this version in `/ram` already?) and `ZPDATA/PIUP.ZPD` (the shell lines that write it to `/ram/piaccel`: base64 in 16-line chunks, each acknowledged, then an md5 check). At start-up `pi_deploy` (page 97) finds AlpineNext's shell on the Pi's UART (`$133B` to `$163B`; the speed from each of AlpineNext's 8, the prescaler from NextReg `$11`'s clock), sends what's needed, starts the program in the background and waits for the mailbox's Present byte: `pd_state` 4 when it's running, 1 when no shell answered. The answers it waits for are printed as `echo ZP$((a+b))X`, so the shell's echo of the command is never taken for one. `tests/test_piaccel.py` runs it against a fake AlpineNext shell on nexsim's UART (`test_deploy`, `test_deploy_no_pi`); docs/PI_HOWTO.md has the steps.

### The default: the maths and the occlusion (pi/c, from 2026-12-02)

On a real Next the Pi debug link was found reliable only up to about **4 MHz**, where sending the whole view (32K) took most of a 115 ms frame: about 8 fps, half the Z80's own rate. So the C program's default is back to the list for the Z80 (marked present with `P`, so the Z80 clears the view and draws the dots as usual), with the **occlusion** worked out on the Pi:

- it rasterises the frame in its own memory exactly as `fill_poly` would, only to see which polygon each pixel ends with (nothing is sent);
- the list then has only the polygons that own a pixel of the frame, and the figure cells whose rectangle (from their records, below) isn't wholly covered by polygons after them; a hidden polygon only ever drew where later ones draw over it, so the Z80's picture is exactly the whole list's.

In the emulator (`test_c_culls`, with `--z80-trig` to compare): every view **pixel for pixel** the whole list's picture; `fill_poly` 273 calls over the ten views instead of 541 (views 6 to 8: under 10 a frame instead of about 60); the Z80's frame time 8.1 M T over the ten views against 10.8 M T with the whole list and 17.7 M T with no Pi (the Pi's time not counted). The link carries about 4K a frame (the map's rows in view, the figures' records, the list).

Options: `--hz` (4 MHz by default), `--no-cull` (the whole list, byte for byte the Python's), `--z80-trig`, and `--fill` for the whole-view mode below (`--grey-roofs` with it), kept for a faster link.

### Drawing the whole view (--fill, from 2026-12-01)

(How it began. Since then only the changes are sent, as rectangles, and the figures come in a second list, placed by the Pi, with what covers them: above.)

With `--fill` the C program draws the **whole view** itself: rows 0 to `VIEW_H` - 1 of the shadow Layer 2 (the panel below is the Z80's). It marks itself present with `F` (offset 9; the Python, the maths only, with `P`), and then:

1. As soon as FrameSeq changes it works out the frame, then draws, in its own memory: the sky and the ground as `clear_screen` does (from the horizon row, offset 23, or its own from the fractional pitch), the street dots as `draw_dots` does (`dot_r`, offset 29), and the buildings, filled exactly as `fill_poly` fills them (`pi/c/fill.c`: the same edge walk into two tables, the same rows and spans).
2. It sends the view into the shadow Layer 2 (its first 8K page at offset 24, `$13` x 2, written by `pi_begin`) **in one pass**: 32K in eight 4K transfers, about 9 ms at 28 MHz.
3. Its list is only what the Z80 must still draw (below), then DoneSeq and status done.

The Z80 (`pi_begin`) sees the `F` and sets `pi_skip`: `pi_clear` and `pi_dots` (in `main_loop`, in place of `clear_screen` and `draw_dots`) then leave the view alone (only setting the DMA up for `fill_poly`'s spans). If the Pi fails or times out, `pi_draw_city` clears the view and draws the dots after all before `draw_city`.

**The figures.** The Z80 still draws the monsters and humans (`zombie_cell`, `human_cell`), and in the painter's order a figure goes between the buildings behind it and those in front. So the list is a subsequence of the whole list, in order:

- **Occlusion:** from its own picture the Pi knows which polygon drew each pixel last. A polygon that owns no pixel (wholly hidden by nearer ones) is left out; so is a figure cell whose rectangle is wholly covered by polygons after it: the Z80 doesn't draw it at all.
- **Each figure's rectangle:** the Pi reads the monsters' and humans' records (the zombie page, 5: offsets 128 to 136 say where and how big) and bounds each figure by its position, feet, height and width for its type (a zombie 26 high, a ghoul 13, a lich 52, ghosts and banshees 64, the devil 597, humans 32), plus 2 pixels; a cell with no record found gets two cells round it up to 2048 above the camera.
- **The redraws:** every visible polygon after a figure that touches a "dirty" 8 x 8 tile of the screen (one a figure's rectangle, or a polygon already in the list, covers) goes in the list and makes its own tiles dirty. From the moment a tile turns dirty everything visible after it that touches it is redrawn by the Z80 in order over the Pi's picture, so the tile ends up as the whole list would leave it.

**Options:** `--grey-roofs` (the roofs in the mid grey at offset 25, `MAP_GHOST_DARK`: the proof it's the Pi drawing; always on when the Next's `pi_cfg_fill` turns filling on), `--z80-trig` (the Z80's S7.8 sines and whole world units, so the picture is the Z80's own; by default the Pi's own sines and cosines from the fractional heading and pitch, and the camera's fraction of a world unit), `--no-fill` (the maths only, the whole list for the Z80, as the Python does). Every 50 frames it prints the frame's time, split into the maths and drawing and the sending.

**In the emulator** (`tests/test_piaccel.py`):
- `test_c_draws_the_view` (`--fill --z80-trig`): each of the ten views is the Z80's own picture (`tests/ref/render.ref`) but for the edges' rounding, as before; `fill_poly` runs 0 to 14 times a frame instead of 35 to 64, and the **Z80's frame time falls from 17.7 M T to 3.0 M T over the ten views (-83%)**, the Pi's time not counted.
- `test_c_own_trig`: with its own trig each view is within 2.6% of the Z80's (the views are whole angles: only the sines' rounding).
- `test_c_grey_roofs` (`--fill --grey-roofs`): every pixel that turns from the true roofs is the grey.
- `test_c_timeout`: a Pi that stops is timed out once; the Z80 then clears the view and draws the dots itself, and the Pi is used again after `PI_RETRY_FRAMES`.

### The mailbox (8K page 96, physical `0x100000`; in slot 2 while the Z80 uses it)

| Offset | Field | Written by |
|---|---|---|
| 0 | `ZPPI` | assembled |
| 4 | version (2) | assembled |
| 5 | command: 0 draw, 1 wait (data not ready) | Z80 |
| 6 | status: 0 ready, 1 busy, 2 done, 3 error | Pi (the Z80 sets it back to 0) |
| 7 | FrameSeq | Z80 |
| 8 | DoneSeq | Pi |
| 9 | present (`P`) | Pi (cleared by `pi_init` at start-up) |
| 10 | error code (1 internal, 2 bad mailbox, 3 list full) | Pi |
| 11 | the draw distance in cells (`view_r`) | Z80, each frame |
| 12 | `city_map` and `city_col`'s 8K page (7) | assembled |
| 13, 15 | DW their offsets in it (`0x1000`, `0`) | assembled |
| 17 to 22 | `GRID`, `VIEW_H`, `VIEW_CY`, `NEAR`, `VOID_CODE`, flags (bit 0: `SKY_IS_WALL`) | assembled |
| 23 | the horizon row (`horizon`) | Z80, each frame |
| 24 | the shadow Layer 2's first 8K page (`$13` x 2) | Z80, each frame |
| 25 to 28 | the roofs' mid grey (`MAP_GHOST_DARK`), the sky's colour (the wall's with `SKY_IS_WALL`), the ground's, the dots' | assembled |
| 29 | `dot_r` | Z80, each frame |
| 32 | the camera: `cam_x` (3), `cam_z` (3), `cam_y` (2), `yaw_frac`, `yaw`, `pitch_frac`, `pitch` | Z80, each frame |
| 44 | `sin_y`, `cos_y`, `sin_p`, `cos_p` (S7.8, DW each) | Z80, each frame |
| 52 | DW the list's length | Pi |
| 54 | stats: DW ms, frames, errors, polygons | Pi |
| 64 | `htab`: the 32 heights (DW each) | Z80, each frame |
| 137 to 143 | the settings (above): CfgSeq, `pi_cfg_up`, `pi_cfg_down` (DW each), `pi_cfg_quiet`, `pi_cfg_fill` | Z80, each level |
| 144 | Mode: the Present mark this frame was posted under | Z80 |
| 145 | Cleared: 1, this frame's buffer was cleared by the Z80 | Z80 |
| 146 | FigsLen: DW the packed figures' bytes | Z80 (`pi_figs`) |
| 148 | List2: DW the second list's offset | Pi |
| 150 | ViewSeq: FrameSeq once the first list is there | Pi |
| 151 to 159 | the figures' purposes (`ANIM_*`) | assembled |
| 160 | the list (drawing the view: the first, then the second), to `$1600` | Pi |
| `$1600` | the packed figures, particles and rounds | Z80 (`pi_pack`) |
| `$1E00` | the boxes drawn over the Pi's view: the buffer's page, how many, then from `$1E04` 4 bytes each | Z80 (`pi_end`, `pi_box`) |

Offset 9 is `P` from the Python (and the C with `--no-cull`), `S` from the C doing the maths and `F` drawing the view. The list is entries one after another, then 0. `n` (1 to 127) is a polygon: `n`, its colour, then `n` x (x, y), already clipped to the view. `0x80`, DW index is a cell with figures (map index `j * 64 + i`). The others, `0x81` to `0x88`, only from the C: `PI_LIST_*` in piaccel.asm, their bytes in [pi_draw.asm](../pi_draw.asm). [pi/piaccel/mailbox.py](../pi/piaccel/mailbox.py) has the same layout; `test_mailbox_layout_matches` checks the two agree.

### The maths (`city.py`)

It follows city.asm step by step, so the Z80 fills what it would have drawn itself:

- **The order:** `draw_cells`' rows from the far edges inwards, the camera's row last, and the columns in each row the same way. A cell whose centre is surely out of view (`WALK_TRY`) is skipped, but the camera's column never is.
- **A building:** out if the circle round it is wholly outside the view's sides (`draw_bld`'s first test). This isn't only a shortcut: looking straight along the grid, a face that touches the view only at a corner exactly on a side plane is left out by it, as on the Z80. The building fills its cell, with its height from `htab` (the perimeter wall's, with `SKY_IS_WALL`, the camera's). Its faces are those turned to the camera, less a side against a neighbour as tall or taller (`nb_cover`). The shading is the Z80's.
- **A face:** outcodes against near (Z < 16), left, right, top and bottom. A face wholly outside one plane is dropped; otherwise it's clipped against the planes it crosses (Sutherland-Hodgman, each new corner put exactly on its plane) and projected: `x = 128 + 128 X / Z`, `y = 64 - 128 Y / Z`, rounded and kept on screen.
- **The numbers:** floating point, from the Z80's own inputs: the camera's whole world units (as city.asm uses `cam_x + 1`) and its S7.8 sines and cosines. So the two can differ only by the Z80's fixed point rounding.

### Proven so far (in the emulator)

`tests/test_piaccel.py` runs the render test's ten views on the PI_ACCEL build with `pi/piaccel` attached to nexsim's slave. Every frame is the Pi's (`draw_city` never runs), and every picture is the Z80's own (`tests/ref/render.ref`) but for edges a pixel out where floating point and fixed point round differently:

| View | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 |
|---|---|---|---|---|---|---|---|---|---|---|
| Pixels differing (of 32,768) | 25 | 130 | 191 | 83 | 440 | 416 | 0 | 0 | 202 | 580 |
| Of those, not on an edge | 0 | 0 | 0 | 0 | 12 | 4 | 0 | 0 | 0 | 0 |

The few off an edge (views 4 and 5, pitched) are where a face is clipped at the screen's right side: the Z80 clips those in 2D from rounded screen corners (`CLIP_2D`), the Pi in 3D, and the two place the edge 1 to 3 pixels apart. The test fails if a view differs by more than 2.5%, or has more than 32 pixels differing off the edges.

Also tested: with no Pi the build draws the reference byte for byte, at about 140 T a frame more (`pi_begin`'s check). A Pi that stops answering is timed out once, the Z80 draws, and the Pi is used again after 50 frames. A bad mailbox gets status error with DoneSeq set, so the Z80 isn't left waiting. The plain build (no `PI_ACCEL`) is byte for byte what it was.

**The Z80's frame time** (the Pi's own time not counted) falls from 17.9 M T to 10.8 M T over the ten views (-40%). Two views are slower, 6 and 7 (+3% and +17%): the Pi's list is drawn the painter's way, every face in full, where the Z80's own path culls buildings hidden behind nearer ones (`OCCLUSION_CULL`). The Pi could drop those faces before sending them (TODO).

### Running it

1. Build with `PI_ACCEL` (`build.bat pi`, or uncomment it in `zpolice.asm`, or `sjasmplus -DPI_ACCEL`), on core 3.02.04 or later, for a 2MB Next.
2. On the Pi: `dtparam=spi=on` in `config.txt`, `apt install python3-spidev`, copy the `pi` folder over, then from inside it run `python3 -m piaccel` (`--hz` for the SPI clock). It waits for the game, marks itself present and prints its frame times every 50 frames.
3. Start the game. The Pi or the game can start first.

Or the C version (faster on a Pi Zero), in `pi/c` (step by step, from the Next's SD card to AlpineNext, compiled on the Pi: [PI_HOWTO.md](PI_HOWTO.md)): copy that folder over, `make` (gcc), then `./piaccel` (the same `--hz`, `--bus`, `--device` and `--quiet`). It's a straight port of the Python: the same handshake and the same maths in double precision, built without fused multiply-add (`-ffp-contract=off`) so its lists are byte for byte the Python's. `tests/test_piaccel.py` builds it with gcc on the PC (with SSE doubles) and runs it on the ten views through a pipe (`./piaccel --pipe`: its SPI exchanges over stdin / stdout to nexsim's slave), checking every list against the Python's (`test_c_draws_as_the_python`), and a bad mailbox (`test_c_bad_mailbox`); 500 random cameras on a random map gave the same lists too.

The Python runs as is on the Pi and in the tests. It hasn't run on a real Next and Pi yet: the SPI clock, what the Pi's reads cost the Z80, and the Pi Zero's time per frame are still to be measured (TODO.md). On this PC the Python takes about 1 ms a frame; a Pi Zero is much slower.
