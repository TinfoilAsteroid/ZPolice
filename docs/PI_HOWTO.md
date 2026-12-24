# How to: the Pi accelerator's C program on the Next's Pi (AlpineNext)

This gets `pi/c` (the C version of the Pi accelerator, see [PIACCEL.md](PIACCEL.md)) running on the Pi Zero on the
accelerator header: by the game itself (the easy way), or by hand, compiled on the Pi.

The Pi runs **AlpineNext**, the replacement for NextPi (the Next's FAQ: "AlpineNext - the KS3 replacement for
NextPi"). AlpineNext is Alpine Linux: unlike NextPi it can install packages (`apk`), so the Pi can compile the
program itself, and its `.p3` dot command uploads files to the Pi and runs commands on it.

**Untested:** written from AlpineNext's own notes (`AlpineNext/README.md` and `AlpineNext/AlpineNext.md` in the
Next distribution, AlpineNext 0.4 to 0.5.2). Nothing here has been tried on a real Next and Pi yet; where a step is
unsure it says so.

## The easy way: the game does it (from 2026-12-02)

The PI_ACCEL build sends the program and starts it itself, at start-up, over the Pi's UART to AlpineNext's shell
(`pi_deploy.asm`): no compiler on the Pi, no network, no typing.

1. `build.bat hardware pi` (or `pi`) cross-compiles the program on the PC with Zig (`tools/pi_build.py`, Zig in
   `C:\zig`) and puts it in `ZPDATA` as `PIVER.ZPD` and `PIUP.ZPD`; `debug/` (or `release/`) has them.
2. Copy the folder to the Next's SD card as usual.
3. Switch on with AlpineNext on the Pi and **let the Pi boot** (20 to 30 seconds) before loading the game.
4. Load `zpolice_pihw.nex`. At start-up it finds the Pi's shell (trying AlpineNext's 8 UART speeds), checks
   the shell is ready (`/ram` there and writable; `base64`, `md5sum`, `pgrep`, `pkill` and `nohup` there), checks
   whether this version is already in `/ram`, sends it if not (the border changes colour with each 1.2K sent:
   about 7 seconds at 115200 baud, under a second at 2M), starts it, checks it runs, and waits for it to mark the
   mailbox. With no Pi answering it carries on after about 0.8 s, and the Z80 draws as usual.
   Each stage is shown on the screen as it starts (white), and its result over it (green, or red and why), the
   last left 1.5 s to read: if the Next hangs or resets at start-up, the last line shows how far it got:

   | Line | Stage |
   |---|---|
   | `PI INTERFACE ON (NEXTREG $A0)` | `pi_init`: the Pi debug interface switched on |
   | `TRYING UART AT ... BAUD` | the UART routed to the Pi, each speed tried in turn |
   | `PI ANSWERED AT ... BAUD` / `NO PI ANSWERED` | the shell found, or not (the game goes on) |
   | `WAITING FOR PI READY` | the ready check above; `PI NOT READY: ...` and nothing sent if it fails |
   | `CHECKING THE PI PROGRAM` | `PIVER.ZPD`: this version in `/ram` already? |
   | `SENDING: PART n` / `CHECKING WHAT ARRIVED (MD5)` | `PIUP.ZPD`, each acknowledged part, then the md5 check |
   | `LAUNCHING PIACCEL` | started, `pgrep` checking it runs |
   | `WAITING FOR THE PI HANDSHAKE` | the program marking the mailbox over SPI |
   | `PI ACCELERATOR RUNNING` / `NO HANDSHAKE` | then `STARTING THE GAME` |

It runs as `/ram/piaccel --quiet`, its log in `/ram/piaccel.log`. Its settings come from the game at each level's start: `pi_cfg_up` and
`pi_cfg_down` (the SPI clocks, MHz as 8.8: 4.0 and 11.0), `pi_cfg_quiet` (1) and `pi_cfg_fill` (1: the Pi draws the view,
only what changed; 0: the Next draws; 2: A/B, by turns and timed), in `piaccel.asm` (docs/PIACCEL.md, "The Next's settings for the Pi"). `/ram` is lost when the Pi is switched off, so
it's sent again after that (and whenever the game's version of it changes). SPI must be on, as AlpineNext's own
SPI tools need (`/dev/spidev0.0`; step 5 below if not), and nothing else should be using the SPI or the UART
(AlpineNext's dashboard's Debug and Monitor tabs, `.fileserv`).

*Unsure until tried on the real thing:* that AlpineNext's shell is waiting on the UART at start-up as `.p3 -i`
finds it, that `stty -echo` and busybox's `base64 -d`, `md5sum`, `pkill` and `pgrep` behave as expected, and the
UART speed it's set to. If it doesn't start, the steps below do the same by hand.

## By hand: compiling on the Pi

## What you need

- A 2MB Next with a core that has the Pi debug interface (3.02.04 or later; AlpineNext calls it "the SPI core"),
  and the PI_ACCEL build of Z-Police (`build.bat pi`).
- A Pi Zero or Zero 2W on the accelerator header with the AlpineNext image on its SD card, and the `AlpineNext`
  folder at the root of the Next's SD card, its `1_setup.bas` run once (it copies `.p3`, `.xsend` and the other dot
  commands into the Next's DOT folder).
- **A network for the Pi, once:** to install the compiler (`apk`). A Zero 2W has WiFi; a Zero needs a USB WiFi or
  Ethernet dongle. Set it up with `alpine-next-setup` (AlpineNext's README, "Configure Wifi"). After the compiler
  is installed the network isn't needed.

AlpineNext's shell from the Next: `.p3 -i` (an interactive terminal; SYM SHIFT+SPACE goes back to BASIC; put BASIC
in LAYER 1,2 first for 80 columns). Log in as `root`, password `nextpi` (AlpineNext's default: change it in the
dashboard's Config tab).

## 1. Put the source on the Next's SD card

Copy **`pi/c/piaccel.sh`** from this repository onto the Next's SD card, for example into `/zpolice`. It's all of
`pi/c`'s source in one shell script, made by `tools/pi_shar.py` (`build.bat` remakes it whenever the source
changes).

Why one script and not the 10 source files: sending a file with `.p3` (or `.xsend`) can leave junk after the end of
it on the Pi, padding from the transfer, and a C compiler can't take that. The script ends with `exit 0`, so the
shell stops there and never reads the junk; it then writes each source file out exactly. (Copied over USB, the
plain files are fine.)

## 2. Send it to the Pi (in NextBASIC)

```
.CD "/zpolice"
.p3 -q
.p3 piaccel.sh
```

`.p3 -q` finds the Pi and its UART speed (it has to run first); `.p3 <file>` uploads a file to the Pi's `/ram/`
(base64 over the UART).

*Unsure:* whether the name reaches the Pi in the same case: check with `ls /ram` in step 4 (`piaccel.sh` or
`PIACCEL.SH`; either runs).

With the Pi on a network there are quicker ways: the dashboard's Files tab (`http://<the Pi's IP>:8080`, with
`.fileserv` running on the Next) copies from the Next's SD card to the Pi, and the share `\\<IP>\NextPi` (the
Pi's `/ram`) takes files straight from a PC. The share doesn't pad (it's a network copy); the Files tab goes
 through `.fileserv`'s XMODEM, which may, so send the script that way too.

## 3. Install the compiler (once)

AlpineNext's SD card is read only until you change it, and installing needs it writable. In `.p3 -i`:

```sh
nextpi-admin_rw
```

It asks to reboot: let it, wait 20 to 30 seconds, and start `.p3 -i` again. Then, with the network up:

```sh
apk update
apk add build-base linux-headers
```

`build-base` is gcc, make and the C library's headers; `linux-headers` has `linux/spi/spidev.h`, which `spi.c`
needs. Leave the card writable for step 4.

## 4. Unpack and compile it

```sh
ls /ram
sh /ram/piaccel.sh
```

The script writes the 10 source files into `/ram/pic` and runs `make` there; it should end with
`built /ram/pic/piaccel`. (`sh /ram/piaccel.sh /some/folder` uses another folder.) `/ram` is lost at a reboot, so
keep the program on the SD card:

```sh
mkdir -p /root/zpolice
cp /ram/pic/piaccel /root/zpolice/
chmod +x /root/zpolice/piaccel
```

Then put the card back to read only (safer if the power goes off), and let it reboot:

```sh
nextpi-admin_ro
```

*Unsure:* that `apk add` and `/root` keep their changes over a reboot on AlpineNext (Alpine can run from RAM,
where changes need saving with `lbu commit`). If the compiler or `/root/zpolice/piaccel` is gone after the reboot,
save them with `lbu commit` before `nextpi-admin_ro`, or keep the program on the Next's SD card and send it over
(`.p3`) after each boot, to `/ram`.

## 5. Check SPI

The program talks to the Next through the Pi's SPI (`/dev/spidev0.0`), as AlpineNext's own SPI tools do, so it
should already be on. In `.p3 -i`:

```sh
ls /dev/spidev*
```

If it isn't there: `nextpi-admin_rw` (and reboot), add `dtparam=spi=on` to the Pi's `config.txt` (on Alpine on a
Pi it's on the boot partition, usually `/media/mmcblk0p1/config.txt`), reboot, then `nextpi-admin_ro`.

Only one program should drive the SPI at a time: stop AlpineNext's own users of it first (the dashboard's Debug
and Monitor tabs, `.spiserv`, the SPI demos).

## 6. Run it

From NextBASIC (`.p3 -c` runs a command in the Pi's login shell):

```
.p3 -c /root/zpolice/piaccel --quiet > /ram/piaccel.log 2>&1 &
```

By default it does the maths and works out what's hidden, and the Z80 draws only what shows. The SPI reads at
4 MHz and writes at 11 MHz by default, what a real Next managed (`--read-hz`, `--write-hz`; `--hz` sets both). `--fill` has it draw the whole view itself and
send it over (32K a frame: too slow at 4 MHz, about 8 fps; `--grey-roofs` with it shows its roofs grey);
`--no-cull` sends the whole list; `--z80-trig` uses the Z80's sines and cosines instead of its own.

The `&` leaves it running in the background, and the log keeps its output off the UART. Then load Z-Police (the
PI_ACCEL build). Either can start first: the program waits for the game's mailbox, marks itself present and then
does every frame's city maths; if it isn't there the Z80 draws as usual.

*Unsure:* whether `.p3 -c` passes the `>` and `&` through as typed. If not, put the line in a script on the Next's
SD card, `runpi.sh`:

```sh
#!/bin/sh
/root/zpolice/piaccel --quiet > /ram/piaccel.log 2>&1 &
```

and send it with `.p3 -S runpi.sh` (it uploads to `/ram` and makes it executable), then `.p3 -c /ram/runpi.sh`.

## 7. Check it's working

```
.p3 -e cat /ram/piaccel.log
.p3 -e pgrep piaccel
```

**Or the log to a file, from the game:** in a debug build, key 9 then D. The menu's last line shows its progress and
where it saved the file; then carry on (9) or go to a level. If the Pi hadn't booted when the game looked for it, D
sends and starts its program instead (as each level's start does): play, then D again.

**Or after the game:** run `getlog.nex` (in `debug/`, from `build.bat pi`) on the Next, without switching the Pi
off (`/ram` is lost then).

Both work the same way (`pi_getlog.asm`): each finds the Pi's shell over the UART as the game does, reads
`/ram/piaccel.log` in checked parts and saves it, with what's running and what's in `/ram` at its top, as
`PIACCEL.LOG` in the root of drive D:, or of the SD card if the Next has no D:. After `getlog.nex` a key
resets the Next.

- With `--quiet` the log has a `settings:` line for each time the game sends them (none at all: the Pi never met the
  game), the frame times every 500 frames, not every 50, and anything that went wrong. Without `--quiet` it shows `attached` when the
  game starts and a line every 50 frames, all means: the Next's whole frame in ms and fps, the Pi's time in it (the
  buildings, the view, waiting for the Next, the figures and the list), the link's bytes and any errors.
- The game sets quiet itself, at each level's start and when key 9's menu closes with something changed. D there
  turns PI FILL to A/B if the log has no comparison of the two ways yet ("TIMING NOW"): 9, play 30 seconds, 9, D again. Its file
  ends with the game's own counts (`GAME:`). Or by hand: key 9 in a debug build, PI QUIET OFF; or PI FILL
  at A/B to compare the Pi drawing with its maths only, 100 frames of each by turns (it logs even when quiet).
- The dashboard's Processes tab shows it too (and can stop it).
- To stop it: `.p3 -e pkill piaccel`.

## When something's wrong

| What | Why, and what to do |
|---|---|
| `.p3` can't find the Pi | it's still booting (20 to 30 s), or run `.p3 -q` (or `.p3 -Q`) first |
| `apk` can't fetch | no network: `alpine-next-setup`; check the IP on the dashboard |
| `apk`: read-only file system | step 3's `nextpi-admin_rw` and reboot first |
| `make`: `linux/spi/spidev.h: No such file` | `apk add linux-headers` |
| `make: not found` | the compiler isn't installed: step 3 |
| `/dev/spidev0.0: No such file or directory` | SPI is off: step 5 |
| `waiting for the Next's Pi debug interface` | normal until the game starts: the Next's side answers only once NextReg `$A0` bit 1 is set, which the PI_ACCEL build's `pi_init` does. If it still waits with the game running: not the PI_ACCEL build, or the SPI wiring / `--bus` / `--device` |
| `answers ... but without SRAM access` | the interface is on but its capabilities lack SRAM (bit 3): the core, or garbled SPI (try a lower `--hz`) |
| it stays at `no game` | not the PI_ACCEL build, or the game's `pi_init` didn't turn the interface on (NextReg `$A0` bit 1) |
| the game slower with the Pi than without | the Pi is too slow at this SPI clock: try `--hz 6000000` or higher; see the frame times in the log |

The SPI clock that works on real hardware isn't known yet (3 MHz is the default): measuring it is on TODO.md.

## On the old NextPi

NextPi (now deprecated) has no compiler and can't install one, so the program would have to be compiled on
another 32-bit Raspberry Pi OS (`make static`, for a program that needs nothing from NextPi's libraries) and sent
over with `.piput`. Use AlpineNext instead.
