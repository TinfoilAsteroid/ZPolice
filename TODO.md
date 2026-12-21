# Z-Police TODO

## Today (2026-11-03)

- Vision modes (built and tested in the emulator: the rest is in DONE.md):
  - Check the colours in CSpect in each mode, in play.
  - The panel's city map changes colour with the mode (it draws cells in
    their building colours): keep it, or give the map its own colours.
  - The terrace round the pad is magenta in thermal (its top counts as a
    roof): keep it, or keep the terrace and pad families cold.
  - Try the map editor's palettes by hand (its code is checked, not its
    window): Edit colours on a vision palette, Save in level mode.

## Before a release

- `build.bat release` turns off the debug settings and makes `release/`: see
  README "Building and running".

## Suggested features, enhancements and optimisations (2026-10-30, to review)

Items marked "(also below)" repeat an open point further down this file.

### Controls and input

- Optional mouse aiming for the centre gun.

### Graphics

- Draw the figures' real art in the sprite editor (tools/sprite_editor.py):
  they are still the original stick men, coloured, at 4 levels of detail
  (16, 12, 8, 4 rows). Larger levels for close figures (up to 64x64).
- Better monster graphics: more animation frames, a death animation (a new
  purpose: spritefile.FIGURES and the game's chooser), distinct ghoul,
  ghost and banshee art, and perhaps hardware sprites for close monsters.
- Better menu graphics: a Layer 2 title picture or logo, animated
  backgrounds, consistent fonts and panels for the load-out and redefine
  screens.
- Better human graphics, including boarding and leaving animations.
- A visible sky (`SKY_IS_WALL` off), with each city's sky colour and perhaps
  a skyline or clouds (also below).
- VTOL effects: a damage smoke trail, a landing-pad beacon and rotor or jet
  wash.
- Explosion polish: screen shake, a flash and debris on hits to buildings.
- Night and fog cities: a darker palette, searchlights and a limited draw
  distance (the per-level draw distance already exists).
- HUD polish: weapon icons in place of letters, an ammo bar per slot, and a
  warning flash at low integrity.

### Sound

- AY sound effects for monster attacks, rescues and alarms (weapons and
  explosions are done: see DONE.md).
- Title and in-game music using the Next's three AY chips (TurboSound).
- Spatial cues: a monster's attack louder when close, and a
  base-under-attack alarm.

### Gameplay
- Salvage point change - 1 point per human not killed, 2 points per human rescuded, -5 per killed human: never goes below 0 or removes unlocks, or reactivates locks of player saves more
- Review the levels and waves: there seem to be a lot of zombies early in the
  game. Zombies could also be weaker at the start, while the player hasn't
  unlocked weapons yet.
- Ghosts respawning during a level, not only at the start (also below).
- New monster types, or a boss every 10 levels.
- Add super zombie, big and bulky as wide has 20 hit points.
- Barricade gameplay: rebuild or place barricades, or repair them at the
  pad, using salvage.
- When a weapon slot's ammo runs out, flash its 000 (it shows red now)
- Salvage points can be used to repair barriers. Before moving to VTOL load out page
  salvage points can be used at 1 point to generate a pool of 25 hit points.On the repair screen a mini map will be displayed and the damage status listed for each barrier and terrace as a simple list.
  When the player navigates down the list the barrier or terrace will highlight red.
  Pressing 0 applies 5 repair points from the pool each time it is pressed to the highlighted location. Any unspent repair points are carried between levels.
- More uses for salvage: armour, fuel, a faster reload, a bigger passenger
  cabin.
- A score, a high-score table saved to SD, and a results screen per level
  (time, kills, humans lost).
- Difficulty settings: easy, normal, hard.
- Level objectives beyond "clear all waves", such as escort, defend the base
  for N minutes, or rescue a VIP.

### Performance

- Speed up building rendering, which runs at about 14-18 fps in busy views.
  Profile (2026-11-01): transforming and projecting corners ~29% of a
  frame, filling spans ~19% (per-row overhead ~10%), walking edges ~8.5%,
  clipping ~7%, occlusion ~6%. Every change to be checked pixel-identical
  against the frames before it (the same views rendered with the old and
  new builds, Layer 2 compared byte for byte).
  - Still to look at, if anything: scale_comp itself (3-4% of a frame in
    corner projections), and occ_record (5-11% in level flight).
  - Possible later (not needed): the pitched occlusion pre-test is
    3,600-4,500 T a building (5 fmuls on top of the level one's work), and
    it costs where little is hidden (low, steep views: up to +18%; render
    views 4 and 5 +5% and +13%). Per-frame tables of the height terms
    (h sinP, h cosP for the 15 heights) would take 2 of the 5 fmuls off
    each. Choosing per view (the better of on and off) would add only ~1%
    more.
  - Not to do: keeping SP borrowed for a whole polygon (saves the per-span
    SP restore and DI / EI, ~3%) would hold interrupts off long enough to
    miss some (the engines' sound); and clamping x instead of clipping the
    left / right planes needs proof the spans come out the same.
- Faster occlusion when facing the wall (the one view where occlusion is
  slower).
- Spread zombie path decisions over more frames when waves are large.
- Faster loading with a single combined city-and-level file.
- DMA+ blitter work: see "DMA optimisation" below.
- Corner transform and projection: see "Projection optimisation" below.

Completed items are in DONE.md.

## Screens in Layer 2 320x256

All the screens outside the game are done (DONE.md). Maybe still:
- A title picture (see Graphics above), and lower case / more
  punctuation in the large font (59 characters now: space to Z).
- The load-out: red (`SCR_BAD`, a weapon that can't go in the slot) is
  hard to read on the dark blue: maybe a lighter red.

## Pi accelerator (2026-11-25)

`PI_ACCEL` (`build.bat pi`): a Raspberry Pi on the accelerator header does
the city's maths, the Z80 fills the polygons it sends back. Built after
EliteNext's Pi renderer; see docs/PIACCEL.md. Proven in the emulator only
(tests/test_piaccel.py: the ten render views as the Z80 draws them, but for
edges a pixel out).

- [ ] On hardware: a 2MB Next (core 3.02.04 on) with a Pi Zero running
  `python3 -m piaccel`. Check the handshake, then measure: the SPI clock
  that works, the Pi's time a frame in Python, and what its reads and
  writes cost the Z80 (SRAM contention).
- [x] (2026-12-02) **Deploy and start the Pi's code from the Next**: the
  program cross-compiled here with Zig (tools/pi_build.py: pi/bin/piaccel,
  static, ARMv6 musl) and sent at start-up over the Pi's UART to
  AlpineNext's shell (pi_deploy.asm, page 97): the speed found, a version
  check, the upload in acknowledged chunks with an md5 check, started, and
  the mailbox handshake. Tested in the emulator against a fake AlpineNext
  shell (tests/test_piaccel.py: test_deploy, test_deploy_no_pi).
- [ ] On hardware: the deploy against the real AlpineNext (its shell on the
  UART at start-up, the prompt, stty, busybox's base64 / md5sum / pgrep;
  how long it takes the Pi to boot, so the Pi is up before the game).
- [x] (2026-12-01) The Pi draws the fills (pi/c): the polygons into the
  shadow Layer 2 (rows 0-127), the Z80 only the figures and the polygons
  over them (docs/PIACCEL.md, "The Pi filling the polygons"); pixel for
  pixel the Z80's picture in the emulator, its frame time -67%. Roofs grey
  for now (`--true-roofs` to turn it off).
- [x] (2026-12-01) The Pi draws the whole view (pi/c): the sky and ground
  and the street dots too, into its own memory, sent in one pass (32K, ~9 ms
  at 28 MHz); the Z80 neither clears nor dots the view. SPI 28 MHz by
  default.
- [x] (2026-12-01) Fewer figure redraws: each figure's rectangle from its
  record (position, feet, height and width by type), an 8 x 8 tile mask.
- [x] (2026-12-01) Occlusion on the Pi: hidden polygons and wholly hidden
  figure cells left out of the Z80's list (from the Pi's own picture: which
  polygon drew each pixel). The Z80's frame time -83% in the emulator.
- [x] (2026-12-01) The Pi's own sines and cosines and the camera's fraction
  (the default; `--z80-trig` for the Z80's).
- [x] (2026-12-02) On hardware: the link reliable only up to about 4 MHz;
  --fill then ~115 ms a frame (~8 fps, the 32K view). So the default is the
  maths and the occlusion again (the Z80 draws only what shows: in the
  emulator the same picture, half the fills, its frame time -54% against no
  Pi); --fill kept. SPI 4 MHz by default.
- [ ] On hardware: the default's frame time (the log's maths and the frame's
  ms) against the Z80 alone.
- [x] (2026-12-03) Two SPI clocks (--read-hz 3 MHz, --write-hz 6 MHz); the
  map copied on the Pi, read again only when map_ver changes (MAP_CHANGED);
  the frame in two stages: the buildings while the Next moves the figures
  (pi_begin after setup_frame, pi_figs after the logic), the HUD drawn while
  it waits.
- [ ] On hardware: the log's split (buildings, figures and list) and the
  frame rate, against the Z80 alone; then decide on the next two:
- [x] (2026-12-03) Partly hidden polygons clipped to what shows: strips of
  each polygon's own pixels, filled from TA / TB (no edges, no overdraw);
  the street dots from the Pi. The Next's frame 28.9 -> 20.1 ms in the
  emulator.
- [x] (2026-12-20) The Pi projecting the figures, rounds and explosions: see
  DONE.md and docs/PIACCEL.md.
- [x] (2026-12-11) With the Pi drawing the view, only what changed sent
  (its copy of each buffer; the Next's DMA clearing a buffer the Pi doesn't
  know; the rows the Next drew on after it resent). Hovering ~5K a frame,
  moving 10-16K, against 32K.
- [ ] On hardware: the view bytes in the log, fill against the default.
- [x] (2026-12-03) The Pi's settings on the Next (pi_cfg_up / _down MHz 8.8,
  4.0 and 11.0 (found on a real Next); _quiet; _fill), sent at each
  level's start.
- [ ] A menu (or the options screen) for the Pi's settings.
- [x] (2026-11-26) The C version, `pi/c` (`make`, `./piaccel`): its lists
  byte for byte the Python's (tests/test_piaccel.py, `--no-fill
  --z80-trig`).
- [ ] Speed on the Pi: read `city_col` only when it changes (a level's start, a
  building brought down); read only the cells in view, not whole rows.
- 2MB Next only for the Pi accelerator (the mailbox is page 96): no 1MB
  version planned (2026-12-01).
- [ ] CSpect: try the PI_ACCEL build there (no Pi: the Z80 draws), with
  2MB.

## Projection optimisation (2026-11-07, to review)

Transforming and projecting building corners is about 27% of a frame, spread
over a dozen steps of 1-9% each: about 1,550 T for every corner that reaches
the screen (outcode ~450, projection ~1,100) and about 1,000 T for every
building considered. Profiled in the emulator (its instruction timings are
exact) over one frame of each of the 10 render-test views, 1.79 million T a
frame on average. Every change pixel-identical: the render test compares the
frames byte for byte. These help CSpect and the hardware alike.

Where the time goes (share of a frame):
- Projecting corners ~8.6%: 1,015 full projections (vtx_proj / project) at
  ~1,100 T each, the level shortcut (proj_y) and the loop round them.
- Occlusion pre-test 4.2% (occ_pretest: rough screen bounds per building).
- Outcodes 3.9%: 1,554 at ~450 T (vtx_oc / calc_oc).
- Corners from the edge vectors and rot_pitch 2.7% (draw_bld's VBOX code).
- The cell frustum cull and draw_bld's set-up 2.5% (every cell in range).
- row_start's yaw rotation 2.4% (4 fmuls, twice a row).
- Back faces and neighbour cover (nb_cover) 1.6%; shading and masks ~1%.

Why a projection is ~1,100 T: X, Y, Z read from memory; zpatch normalises Z
(barrel shift, table) and patches the reciprocal into scale_comp (227 T);
scale_comp twice, x and y (213 T each: sign, shift, two MULs, the 9-bit
range, rounding); clamping to the screen; and ~300 T of push / pop / store
in vtx_proj and project. calc_oc then reads X, Y, Z again (338 T).

Repeats (neighbouring buildings share their grid corners), over the 10
frames: bottom-corner projections 493 for 320 corners (35% repeats), top
corners 522 for 405 (22%), outcodes 1,554 for 1,192 (23%). The level
shortcut (only Y for a top corner) did 198 of 720 top corners: it needs
level flight and the bottom corner on screen, so pitched views get none.

To do, roughly 6-8% of a frame together (estimates; item 1 done, 2.0%;
item 2 done, no benefit; item 4 done, 2.8%):
3. Outcode and projection in one pass (~1-1.5%): the corner read once, the
   outcode worked out on the way into the projection.
- A larger gain (2-3x) would need drawing front to back, skipping hidden
  buildings before any corner work (the overdraw item under Performance:
  measure overdraw first).

## DMA optimisation (2026-11-07, to review)

DMA+ (the zxnDDMA blitter, core 3.03.00) on real hardware only: each item
goes behind `REAL_HARDWARE` (`build.bat hardware`), keeping the plain zxnDMA
path for CSpect, with its DMA+ commands modelled in tools/nexsim.py (it stops
on any it doesn't model) and checked on a real Next: the frame rate with
`DRAW_FPS`, before and after. Done so far: `dma_fill` uses fill mode, and
NextRegs $CC-$CE are 0 (no interrupt holds a transfer back); items 1-3
below (2026-11-12). The DMA+ reference: docs/ZXNDDMA.md (from the Next
distribution's guide); tests/test_hardware.py checks the hardware build
draws as the plain one.

Estimates below are from the 10 render-test views (399 faces, 291,000
pixels), with DMA costs from the primer (docs/zxnDDMA/zxnddma.gde in the
Next distribution), not measured: filling faces is about 20% of a frame now
(it agrees with the 2026-11-01 profile).

- Items 1-3 (done: DONE.md): check the frame rate on a real Next
  (`DRAW_FPS`) and the sound with the long bursts.
- Item 5 (done: DONE.md): the fading ghost (spr_col: one colour) can't
  be blitted, the CPU draws it, ~20% slower than the plain build. To do:
  fade it by stepping its own palette entries towards the background,
  and blit it too.
4. 2-cycle DMA timing (WR1 / WR2 timing bytes) for the fills: another ~7%
   of the face fill, and the clear down to ~65,000 T, if it is reliable on
   the hardware: to try.

Things to watch:
- A large rectangle is one long DMA burst: with $CC-$CE 0 no interrupt
  breaks into it, so the 50 Hz interrupt can wait up to ~3 ms (a full-view
  wall). The clear already does this in pieces: check the sound.
- Expected gain overall: about 8% of a frame from items 1-4, roughly +1 to
  1.5 fps at 14-18 fps. Projecting corners (~29% of a frame) is still the
  largest cost, and DMA+ doesn't touch it.

## Menu music on the DACs (2026-11-16, to do)

Music on the screens outside the game, from the 8-bit DACs: the DMA
streaming it from the SD card through a 16K ring (docs/DAC.md, "Plan:
music on the main menu").
- [ ] **Create the music (to do: the author).** A track for the menus that
      loops cleanly (its end runs into its start). Any length: it streams
      from the SD card, about 15K a second. Hand it over as a WAV: it's
      turned into `ZPDATA/MENU.ZPM` (raw unsigned 8-bit mono, 15,625 Hz) by
      a tool, so any rate or bit depth will do, but mix it for 8-bit mono
      (no quiet detail that 8 bits would lose; nothing that needs stereo).
- [ ] Until then: a test track (a tone or a beat) to build the player with.
- [ ] Check on CSpect and a real Next: the DMA prescaler's rate, the DMA's
      address read back, the DACs heard (NextReg `$08` bit 3).
- [ ] The DACs on at start-up (`$08` bit 3).
- [ ] The player: the ring in slots 3 and 4, the DMA looping over it
      (burst, prescaler 56, auto restart), refilled from the file each
      `menu_frame`, looping at the file's end.
- [ ] Stop and start it around screen changes (`screen320`: the screens'
      own DMA), loading and saving, and for good when a game starts (slots
      3 and 4 back).
- [ ] Without the file: silence, as now.
- [ ] Model the DAC writes and the DMA's prescaler in tools/nexsim.py, for
      the tests (the music's position stepping on, the refills, the
      stops).

## Timing: real time instead of frame counting (2026-11-15, to review)

See docs/CTC.md. The game logic runs once per rendered frame. Every speed is
in units a frame and every interval is a count of frames, tuned for 14 fps
(`NOMINAL_FPS`). So game time follows the frame rate: a busy view slows the
whole game, and a sparse one speeds it up (facing a wall: 34-46 fps, 2-3
times too fast). The fix is to time things by a real clock.

**The approach: one master clock, software timers. No CTC channel per
feature.**
- There are dozens of timers: one per weapon, per monster, per human, per
  effect. The CTC has 4 channels (8 on some cores), and every interrupt
  costs 100-200 T.
- So use one master tick counter, and a "ready at" time stamp for each
  timer, compared when it matters.
- The clock starts as the 50 Hz frame interrupt's `isr_ticks`, which
  already exists. It moves to a CTC channel only if 20 ms proves too
  coarse.
- CTC channels go only to things that need a rate of their own: the
  sound, and profiling.

**Clock ticks.** A tick is one 50 Hz interrupt, 20 ms (`TICK_HZ` 50).
Intervals are whole numbers of ticks. No fractional ticks.

**`ASSUMED_FPS`** (replaces `NOMINAL_FPS`, 14 to start with) is the frame
rate the current per-frame values were tuned at. A value not given its own
tick count below is converted as:
- ticks = round(frames × `TICK_HZ` / `ASSUMED_FPS`). At 14 fps a frame is
  3.57 ticks.
- distance a tick = the per-frame distance × `ASSUMED_FPS` / `TICK_HZ`.

Real hardware renders faster than the emulator. Re-balancing for it is
then one constant: `ASSUMED_FPS`.

### Still open from §1-§4 (the done parts: DONE.md)
- [X] The VTOL's collision isn't sub-stepped: at `DT_MAX` a boosted move
  is 125 units, under half a cell, so it can't pass through a building.
  Only needed if `DT_MAX` or the speeds go up.
- [ ] The rounds' performance ideas (§3, Rounds): tile-crossing tests,
  monster tiles only, the ground point.
- [ ] Smoother ghosts, humans and particles at high frame rates: scale
  their moves by fs instead of whole frames' worth.

### 5. CTC channels for specific jobs
- [ ] **Model the CTC in `tools/nexsim.py`** first: the channel ports,
  timer and counter modes, chaining, `$C5` / `$C9`, and hardware IM 2
  mode (`$C0`) with its vectors. Test it against the two worked examples
  in docs/CTC.md.
- [ ] **Hardware IM 2 mode for the game** (`$C0` bit 0):
  - replace the 257-entry, `$xyxy` table with a 32-byte, 16-entry one
    (taylorza's layout): the frame interrupt at entry 11, the CTC
    channels at 3-10. That frees most of a page in the zombie page.
  - Every routine already ends `ei` / `reti`.
  - Check the `$243B` read-back the frame routine relies on, on real
    hardware.
- [ ] **A CTC master clock** (only if 50 Hz is too coarse):
  - channel 0 as a 10 kHz timer, chained into channel 1 counting to 200 Hz
    (5 ms) or 1 kHz;
  - a minimal routine: its own stack, as `im2_routine` (the span filler
    borrows SP), count `game_now`, no paging, `ei` / `reti`;
  - `TICK_HZ` changes, and every interval follows.
  - Decide whether `$CD` lets it interrupt DMA bursts (`dv_flush`, the
    fills): ticks are otherwise merged during a long burst.
- [ ] **Sound on its own CTC channel:**
  - run `engine_tick` / `sfx_tick` at 100 Hz from a CTC channel instead
    of the 50 Hz frame interrupt, for smoother engine slides and finer
    effect steps (sounds rewritten at 10 ms a step);
  - the frame interrupt then only counts frames;
  - later, sample playback (speech, a siren) on a DAC from a CTC channel.
- [ ] **Profiling on real hardware:**
  - a free-running 10 kHz CTC count (or reading a channel's counter
    directly) to time the parts of a frame in 0.1 ms steps;
  - show them with `DRAW_FPS`, to tune the renderer on the real Next
    rather than the emulator.
- [ ] **Measure the CTC clock once on a real Next:** CTC ticks against 50
  frame interrupts, in VGA 0 and HDMI. Confirm 28 MHz.

### Suggested order
1. The game clock on `isr_ticks`, the helpers, the test hooks (§1).
2. The attack rates (`ZHIT_FRAMES` and the specials': the base's
   fairness) and the weapons' rates, reloads and cool-downs (§2, §4). No
   new hardware set-up is needed.
3. The VTOL's and the rounds' movement by `dt` (§3), then the monsters'.
4. CTC in nexsim, hardware IM 2 mode, then a CTC clock or sound channel if
   step 3 shows 50 Hz is too coarse (§5).

## Open points from the level files (2026-10-27)

- More in the level complete (to come).
- A visible sky (`SKY_IS_WALL` off) to show each city's sky colour (also
  under Graphics).

## Fable Optimisations (2026-12-16, to action)

A review of the whole frame, profiled in the emulator. The scenes: the 10
render-test views, and two played ones (levels 10 and 40: in among 35-38
monsters, firing, turning 3 steps of yaw a frame, 16 frames each). Items are
numbered for reference; the suggested order is at the end.

**How far to trust the numbers.** T-states of Z80 code are the emulator's
count (exact, but with no wait states or interrupts). DMA time is nexsim's
estimate. Link times are the bytes counted, divided by the real clocks (4 MHz
reading, 11 MHz writing): they leave out the Pi's system calls and its own
maths, which have not been measured. Every *saving* is an estimate until it is
built and profiled again. Savings overlap, so they don't simply add up.
1 ms = 28,000 T.

### Where the frame went (before F2-F4 and F6)

| Build | The Next's work a frame | Biggest parts |
|---|---|---|
| `hardware`, no Pi | 56-66 ms (15-18 fps) | draw_city 72-82% |
| `hardware pi`, Pi's maths (`pi_cfg_fill` 0) | 18-26 ms | strips 28-45%, particles 12% |
| `hardware pi`, Pi draws (`pi_cfg_fill` 1) | 10-18 ms | figures 20-31%, particles 15-20%, zombies 15-16% |

With the Pi those are the Next's own times, without its wait for the Pi. The
link, in the level 10 scene (the figures' records always cost about 2,000
bytes of reading, 3.9 ms):

| Mode | Scene | Sent by the Pi | At 11 MHz |
|---|---|---|---|
| Pi draws | hovering | 10.7K | 7.8 ms |
| Pi draws | turning slowly | 28.7K | 20.9 ms |
| Pi draws | turning faster | 25.9K | 18.9 ms |
| Pi's maths | turning | 1.9-2.0K | 1.4 ms |

So **when the Pi draws, the link is the limit, not the Z80**. Most of what it
sends is already on the screen: hovering, 10,480 of 10,517 pixels; turning
slowly, 19,600 of 28,100. Rough whole frames from these figures, taking 3 ms
for the Pi's maths: Pi draws ~36 ms turning and ~23 ms hovering; Pi's maths
~30 ms either way. The default (the Pi drawing) may well be the slower one in
a turn: F1 settled it, after F2-F4 (2026-12-21, below).

Also measured: overdraw without the Pi is only **1.26** (277,262 pixels filled
for 220,537 covered; 82 of 353 faces end up wholly hidden). The occlusion cull
already has most of the gain, so the "2-3x from drawing front to back" under
"Projection optimisation" isn't there: at most ~4% of a frame. Not worth doing.

### A. The Pi and the link (`hardware pi`)

F1 to F3 and F6 are done, and F4's boxes: see DONE.md. **F1 on a real Next
(2026-12-21): the Pi drawing 10.8 ms a frame (8.4-11.8), its maths only 26.2 ms
(25.1-27.5), no errors**, so the Pi drawing stays the default (docs/PIACCEL.md).
What's left:

- [ ] **F4. The gunsight and the reticule as hardware sprites** (the rest of F4:
  the Pi resends boxes now, not rows). It would save only the Z80's drawing,
  ~3,600 T a frame (0.1 ms), and the sights would look a little different.
- [ ] **F5. Rectangles in the Pi's list (`LIST_RECT`).** In the Pi's-maths mode
  a wall goes as a left and right x for every row, which `pi_draw_list` copies
  to TA / TB (29-65K T) and `fill_blocks` scans again to find the rectangle
  the Pi knew all along (19-49K T). Send x, y, width, height, colour straight
  to `dd_rect`; strips only for sloping rows. (The entry and its drawing are in
  since F3, for the Pi drawing the view: only this mode's list is left.)
  *Gain:* ~40-80K T, 1.5-3 ms (6-11% of that mode), and a shorter list.
  *Effort:* small. To be looked at for how even the frame times are, not only the
  mean: that mode is the slower one (F1), so it matters only when it's chosen.
- [ ] **F7. Cheaper polling and fewer transfers.** To be looked at for steadier
  frames (F1: the Pi drawing varied 8.4-11.8 ms with the view's changes).
  - Each poll reads the whole header: 167 bytes, 0.33 ms at 4 MHz. Poll only
    the few sequence and command bytes, then read the header once.
    *Gain:* ~0.3-0.7 ms of waiting a frame.
  - A view goes as 10 to 140 separate `ioctl`s, and the end of a frame as 5
    more. Send them together: one `SPI_IOC_MESSAGE(n)` with `cs_change`
    (within `bufsiz`), and the stats, error, DoneSeq and status placed next to
    each other, status last. *Gain:* at a guessed 20-50 us a call, 1-5 ms
    when turning; little now F3 is in (8 transfers a frame).
  - `GAP` (24 bytes) is under 20 us of link: raise it to match the real cost
    of a transfer (F1's log: a view of 0.55K takes 3.3 ms, 0.4 of it link).
  - The Pi's clock governor on `performance`, and a real-time priority
    (`SCHED_FIFO`) for piaccel; compare the view with its copy 32 bits at a
    time, not a byte. *Gain:* unknown; the log will show it.
- [ ] **F8. A third Layer 2 buffer (not needed now: F1 found the link isn't the limit).**
  2 MB has room for 6 more pages (194-199 look free: check). The Pi sends the
  next view while the Next draws the figures on this one, so a frame takes the
  longer of the two, not their sum. *Gain:* ~5-8 ms a frame, for up to a frame
  more lag on the controls: to be judged by flying it. *Effort:* medium.
- [ ] **F9. The Pi draws the figures into the view.** The graphics
  (67 pages, 536K) read once over the link, ~1.1 s at 4 MHz, or sent with the
  program. Then no figure blits and no polygons redrawn over them, but the
  figures move after the buildings are drawn, so their areas are sent last.
  *Gain:* another ~1.5-3 ms. *Effort:* large.

- [ ] **F25. Windows on the buildings, textured by the Pi** (a feature, not a
  saving: it's here for what it costs). Only with the Pi drawing the view:
  with the Pi's maths, or no Pi, the Z80 would have to fill them, too slowly.
  Tried in a scratch copy of pi/c (perspective-correct windows 32 x 40 units,
  none on the level's walls, left out where far off), sent through the delta
  in the emulator:

  | Scene | Flat, at 11 MHz | Windows |
  |---|---|---|
  | Level 10, hovering | 7.8 ms | 7.8 ms |
  | Level 10, forward | 9.1 ms | 9.5 ms |
  | Level 10, turning | 18.9-20.9 ms | 21.1-22.9 ms |
  | Level 40, hovering, forward | 2.9, 6.4 ms | the same |
  | Level 40, turning | 10.5-12.1 ms | 13.2-13.9 ms |

  64 x 64 windows cost about the same. The whole view (32K, ~24 ms) is the
  most it can ever be.
  *Cost:* ~2-3 ms of link turning, and the Pi's own time (a guess: 2-3 ms on a
  Pi Zero worked out for each pixel, under 1 ms stepped along the row). A
  turning frame ~36 to ~38-40 ms (28 to 25-26 fps). *Effort:* medium.
  - **To solve first:** the Z80 fills 3-5 polygons again in nearly every frame,
    over the figures behind them (`encode_figs`), and flat: the windows would
    vanish there, and the Pi's copy of the buffer would be wrong. Send textured
    patches instead, only what covers the figures' rectangles (a guess: 1-2 ms
    of link, less the Z80's fills saved). F9 would do away with it too.
  - **It undoes F3 (done 2026-12-20):** turning in level 10 the changed runs go from ~850-900 to
    ~3,500-3,600 a frame (~2,700 with 64 x 64 windows), ~13-20 ms of Z80
    filling. With windows, F4 and F8 are the ones to do: they work with any
    picture.

### B. The game's logic and the HUD (every build)

These are small, safe changes. They matter most with the Pi, where the Next's
own frame is short: % below is of the Pi-draws frame (~490K T), then of the
frame without the Pi (~1.7M T).

One catch: F10, F11, F14 and `part_update` run while the Pi is working. In a
frame where the Next is waiting for the Pi they save nothing that shows; the
wait just gets longer. They count in the Pi's-maths mode, without the Pi, and
in the Pi-draws mode once F2-F4 have cut the wait. F12, F13 (in part) and F15
come after the wait, so they always count.

- [ ] **F10. `zflags` only when a marked cell changes** (zombie.asm). It clears
  and sets every monster's mark in `city_map`, and runs twice a frame (after
  `zombie_update` and again after `spec_update`): 32-34K T. Drop the first
  call, and first compare each record's cell (+1, +3) and active bit with its
  mark (+19, +20): redo the marks only if one differs. Check nothing in
  `spec_update` reads the marks. *Gain:* ~28K T, 1 ms (6% / 1.6%).
- [ ] **F11. `draw_gauges` draws only the rows that changed** (hud.asm). 48 rows
  x 24 pixels every frame, 27.7K T, though the bars rarely move more than a
  pixel or two. Keep the last levels *for each of the two buffers* (and the
  speed bar's colour) and redraw between old and new; all of it after a level
  starts or the panel is redrawn. *Gain:* ~24K T, 0.9 ms (5% / 1.4%).
- [ ] **F12. Particles** (`draw_particles`, `bul_cam`, city2.asm): ~3,800 T
  each, ~24 alive while firing. In level flight skip the two height multiplies
  (cosP is 1, sinP 0: ~350 T each particle); use F13's multiplies; reject by
  depth before the full outcode; step rows with an unrolled plot per size, and
  mark the rows dirty once a particle, not once a row.
  *Gain:* ~30-40K T, 1.1-1.4 ms (7% / 2%). With the C Pi they're
  placed there now (F6): only for the frames without one.
- [ ] **F13. Multiply by the frame's sines with patched code** (`fmul`,
  zpolice.asm). 190-400 calls a frame at ~170 T, most by sin_y, cos_y, sin_p
  or cos_p, fixed for the frame. Four copies with the factor's size and sign
  patched in by `setup_frame`, no `PUSH AF` (one path for each sign), and 1.0
  / 0 patched to a straight copy / zero. Round as now (towards zero).
  *Gain:* 40-70 T a call: 11-26K T (3% / 1.3%).
- [ ] **F14. A zombie's step worked out once for each type** (`zcalc_step`,
  zombie.asm). The same `fs_mul` is redone for all 30-35 walkers (~18K T with
  it) for only four speeds. Four words set once a frame; each zombie only adds
  its own fraction. *Gain:* ~14K T, 0.5 ms (3% / 0.8%).
- [ ] **F15. Find a cell's monsters without walking all the records**
  (`zombie_cell`: 48 records, ~4,300 T a cell, 9-21K T a frame). Copy the
  active ones' cell x into a page-aligned array in the zflags pass and search
  it with `CPIR`, checking z on a hit; or chain them by cell. Keep the order,
  highest index first (`CPDR`). *Gain:* ~7-15K T (2-3% / 0.7%).
- [ ] **F16. Odds and ends,** ~10-15K T together (2-3% / 0.7%):
  - `vtol_ground`: ~3,000 T, three or so times a frame: its four offsets only
    when the heading changes; the answer kept for the same place and heading.
  - `lk_clear` (3.7K T) and `part_update` (13.6K T for 60 records, mostly
    stepping with `IX`): stop at the last one alive; `INC L` through
    page-aligned records.

### C. The Z80's own city drawing (no Pi, and the fallback)

% of a frame without the Pi. Each must leave the render test's ten views byte
for byte the same.

- [ ] **F17. Level flight: walls filled as rectangles directly** (`fill_poly`,
  `walk_edge`, `fill_blocks`; hardware build). A wall's two upright edges are
  written into TA / TB row by row (`walk_edge.vl`, 28-49K T) and compared row
  by row (`fill_blocks.ext`, 25-59K T) to find a rectangle its corners give at
  once: from the lower of the two tops to the higher of the two bottoms. Call
  `dd_rect` for that and walk only the sloping rows above and below. Split it
  at `DD_MAX_ROWS` as now. Off DMA+ the spans still save the vertical walk if
  its loop is unrolled (11 T a row, not 24).
  *Gain:* ~50-75K T (3-4.5%). *Effort:* medium.
- [ ] **F18. `occ_record`: corners straight into the record** (city2.asm; the
  open 5-11% item under Performance, now 4-5.4%, ~3,900 T a building). Build
  the corners in the next free record in place of vtx, so nothing is copied
  (the DMA copy and its set-up are ~900 T); keep the running min / max in
  registers (`EXX`, `IXH` / `IXL`) in place of `o_xmin` etc. in memory, with
  the 8 corners unrolled. *Gain:* ~40K T (2.4%). *Effort:* medium.
- [ ] **F19. `draw_bld`: decide the faces before making the corners**
  (city.asm, ~1,900 T a building besides its calls). Move the back-face and
  `nb_cover` tests ahead of the VBOX code, so a building with nothing to show
  stops sooner and only the corners in `bld_used` are made; do the four side
  tests with the 8-bit cell numbers (cell_i against cx), not 16-bit world
  coordinates. (The camera exactly on a grid line: check it draws the same.)
  *Gain:* ~40K T (2.4%). *Effort:* medium.
- [ ] **F20. Tighter edge and span loops** (mostly pitched views).
  - `walk_edge`'s sloping loops unrolled 8 times: ~42 to ~31 T a row.
  - `fs_loop` in the hardware build: physical DMA addresses, so no section
    paging or `AND 31` a row, and the constant commands sent with `OUT (C),r`
    from the alternate registers (12 T for 18).
  *Gain:* ~13K + ~30K T (2.5% pitched, ~1% level). *Effort:* medium.
- [ ] **F21. Walk only the cells in view** (`occ_row`, `WALK_TRY`: ~50K T, about
  180 T for each of some 270 cells, most of them rejected). X and Z1 step
  evenly along a row, so its first and last visible columns can be followed
  from the row before (they move by a cell or two) and the rest never tried.
  *Gain:* ~25K T (1.5%). *Effort:* medium; keep the order of the cells.
- [ ] **F22. The street dots from a map of open corners** (`draw_dots`: 33-80K
  T; the walk is 33-37K of it). 65 x 65 bytes, made when a level loads and
  updated with `MAP_CHANGED`: one byte to test for each corner, not two cells
  with two compares each. *Gain:* ~20-25K T (1.3%). *Effort:* small.
- [ ] **F23. Division by reciprocal** (`div_frac`, ~1,050 T, 20-28 a frame, for
  clipping). 16 steps of restoring division; a reciprocal from a table, two
  or three `MUL`s and one correction step gives the same quotient in ~350 T.
  Test it exhaustively on the PC against the old one, as `rcp8` is.
  *Gain:* ~15-20K T (1%). *Effort:* small to medium.
- [ ] **F24. Outcodes and the 3D clipper.** `calc_oc` is 338 T: shift the sign
  bits into a register with no `PUSH HL` / `POP HL` (~230 T), taken with item
  3 of "Projection optimisation". `plane_dist` (209 T, ~90 calls) works out
  its plane by compares each time: patch the plane's own routine in once for
  each `clip_poly`. *Gain:* ~15K + ~10K T (1.5%). *Effort:* small to medium.

### What it should come to (estimates)

The Next's own work a frame, without its wait for the Pi (which overlaps the
game's logic), in the played scenes:

| Build | Before | Now | After B (and F5) |
|---|---|---|---|
| Pi draws | 17-18 ms | 14 ms | ~11-12 ms |
| Pi's maths | 22-26 ms | 18-23 ms | ~14-18 ms |
| No Pi | 56-66 ms | the same | 45-54 ms (with C) |

"Now" is measured in the emulator. The link is down from ~21 ms to ~1-2 ms a
turning frame with the Pi drawing. The whole frame on a real Next (F1): 10.8 ms
with the Pi drawing, 26.2 with its maths.

### Suggested order

1. F7 and F5, for steadier frames.
2. F10, F11 and F14: small and low risk, ~2.4 ms.
3. If windows (F25) are wanted, F8 with them.
4. F15, F16; F12 and F13 for the frames without a Pi.
5. Without the Pi: F17, F18, F19, then F20-F24 as wanted.
6. F8 and F9 only if the numbers still call for them.

Checks for each: tests/test_render.py (byte for byte), test_hardware.py,
test_piaccel.py for part A (and the mailbox's version and layout, both
sides), test_figures.py and test_devil.py for F6, F10, F14 and F15 (test_devil
has two known failures with DEVIL_HP at 10). The routines F13, F23 and F24
change are shared by the city, the figures and the weapons: run all the tests.

Looked at and left: keeping SP borrowed over a whole polygon (the sound: see
Performance); moving the game's logic to the Pi (the Next would have to wait
for the answers, and it's about 6 ms now, ~4 ms after part B).
