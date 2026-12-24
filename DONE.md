# Z-Police DONE

Completed items moved from TODO.md, under the same headings.

## Pi accelerator (2026-11-25)

- (Done 2026-12-23, start-up: each stage of starting the Pi on the screen,
  for a KS2 that crashed at start-up: the interface switched on, each UART
  speed tried, the shell found, ready, the version checked, each part sent,
  the md5 check, launched, the handshake; each result over its stage in
  green, or red and why; the last left 1.5 s to read (`pd_boot_show`,
  `pi_deploy_boot`, pi_deploy.asm; docs/PI_HOWTO.md). And before anything is
  sent, the shell checked ready: `/ram` there and writable, `base64`,
  `md5sum`, `pgrep`, `pkill`, `nohup` there (ZP7Y; ZP6F: nothing sent). Only
  at start-up: a level's start and key 9's D still say nothing.
  test_deploy, test_deploy_not_ready, test_deploy_no_pi.)
- (Done 2026-12-23, the buildings' lighting by time of day: each building
  chose its darker side by the camera's distance to each side's plane, so
  the nearer side was always the darker, neighbours on a street were shaded
  oppositely and a building's sides swapped as the VTOL crossed its
  diagonal. Now every building alike (`light_frame`, zpolice.asm; the city
  file's byte +16, from its time of day): day and dusk the Z sides light and
  the X sides dark, dawn the X sides light, night by the heading (the sides
  faced most light; within LIGHT_BAND, ~5.6 degrees, of 45 both light, so
  the swap is two steps). The Z80, the C and the Python Pi alike (mailbox
  byte 129, PIMB_LIGHT). The render references saved again (level 1, London,
  day); test_render's test_lighting.)
- (Done 2026-12-23, night vision monochrome and thermal (in blues) by
  distance, the Pi drawing the view: each building's greys by its distance in cells from the VTOL, nearer
  lighter (walls 6, 5, 4, 3, 2; each roof the shade of the walls a cell
  nearer), from a grey ramp only the monochrome palette has (families
  16-18); windows two greys darker; the monochrome roads grey 1. docs/PIACCEL.md;
  test_c_mono.)
- (Done 2026-12-23, night vision green cheaper to send: rows too broken up
  for rectangles and spans go in the list as packed runs (`LIST_RUNS`, 2
  bytes a run, `pl_runs` plots them) in every vision mode, not as pixels;
  and the roads black in night vision green, no street dots. Measured in the
  emulator first against the Next clearing the view black each frame (far
  worse: `--measure-nv`). Turning with windows, 2,900-3,350 view bytes a
  frame against 8,400-9,000. test_c_runs.)
- (Done 2026-12-23, **fixed for good:** the vision palettes still read 596
  bytes on a real Next, through slot 4 as well. vis_load reads LEVELnn.ZPV in
  256-byte pieces, each from its place, never asking for more than is left
  (the old read asked for one byte more than the file, to catch a longer
  one: esxDOS's size says that now); a piece that doesn't come is tried again
  with the file opened again, up to 8 times. The GAME line has where the
  reads first stalled and the tries (0 and 0 on the Next since), and the
  build's date. nexsim can stall a .ZPV read (`esx_stall_at`);
  test_stalled_reads.)
- (Done 2026-12-22, **fixed:** night vision and thermal did nothing on a real
  Next: the level's vision palettes didn't load, as F_READ returned 596 of
  LEVELnn.ZPV's 2,056 bytes (a real Next may return fewer before the end).
  `fh_read` reads on until it has them all or the file ends, for every file
  the game reads. vis_load records why the palettes aren't there (vis_why,
  vis_code: in the log's GAME line). nexsim can stop each read short
  (`esx_read_max`); test_vision's test_short_reads and test_why_not_loaded.)
- (Done 2026-12-22, the windows' maths cheaper (`windows_row`, pi/c/fill.c):
  single precision, no floor(), exact every 8th pixel and stepped between
  (each pixel exactly where the depth changes over 4% in the run): 5.6x faster
  on a PC, 0.28% of pane pixels a pixel out. The log: the Pi says each change
  of vision mode; the GAME line has the vision modes owned, their palettes
  loaded, and the mode. Checked: the debug build gives a new game all three
  vision modes and N steps through them, the plain and Pi builds alike.)
- (Done 2026-12-22, night vision green as outlines, the Pi drawing the view:
  the buildings black (NV_FACE 39, MAP_BG), their edges bright green (NV_EDGE
  15, HUD_COL), the panes of those with windows outlined mid green (NV_WIN 51,
  MAP_ZOMBIE_MID): entries every vision palette keeps. No lighting. Edges the
  clipping made (screen edges, the near plane) aren't outlined (Entry.cut);
  the perimeter wall above the horizon is black too. The Next posts
  vision_mode each frame (mailbox byte 128). The sky, ground, dots and
  figures as the night vision palette has them. Checked: test_c_night_vision.)
- (Done 2026-12-22, windows per building: bit 5 of city_map, CELL_WINDOWS,
  set on the buildings whose walls have windows; the Pi draws windows only on
  those. The maps hold them as an optional "windows" layer (tools/citymap.py:
  "W" or ".", 64 rows), each city's set on a random 25% of its buildings
  (seeded, "windows n"), for tuning by hand. gentables.py puts the bit in
  CITYnn.ZPC and a WINDOWS section in CITYnn.TXC; the map editor has Windows
  on / off tools, a white mark on each such building (View > Show windows)
  and Edit > Windows on a random share...; validate refuses windows on
  anything but a building (or on the perimeter wall). The Z80's readers all
  mask with CELL_CODE (or bld_height's 31): its pictures are unchanged.
  A level's map changes write the whole code, so a changed cell has none.
  Checked: test_data's test_map_windows, test_c_windows.)
- (Done 2026-12-21, F25: windows on the buildings' walls with the Pi drawing the
  view (`fill_windows`, pi/c/fill.c): perspective-correct, bays 32 x storeys 40
  units, panes 16 x 18, none past 768 units; `--no-windows`, `--windows`;
  `test_c_windows`. **Fixed:** the pad and the terraces (the barricades) had
  the buildings' grey roofs in the Pi's view: only buildings' roofs are grey
  now. Details in docs/PIACCEL.md.)
  2026-12-22, after a real Next's 3x slower frames: bays 64 x storeys 80,
  panes 24 x 18 (about a third of the pane pixels), only on walls within PI
  WINDOWS cells (key 9's menu, OFF or 1-9, default 3; `--win-far N`).
  **Fixed:** spidev refusing a group of writes near its 4K (each rounded up
  to the DMA alignment) and the Pi then sending one at a time for good:
  groups counted at 128 bytes a write, a refusal for that group only.
- (Done 2026-12-21, part B's F15 and F16: about 34,600 T (1.2 ms) less a frame
  in test_render's views (31-39K T each), each pixel the same:
  - **F15:** `zombie_cell` scans `zcx` (each record's marked x, kept by
    `zflags`) with `CPDR`, highest index first, checking each hit where it
    stands: about 1,200 T a marked cell, not 4,300. nexsim has CPI, CPD,
    CPIR and CPDR now.
  - **F16:** `vtol_ground` works its offsets out again only when the heading
    changes, and keeps its answer for the same place, heading and map
    (`map_ver`); `lk_clear` steps with HL, not IY; the particles are looked
    at only up to `part_n` (raised by the spawners, `part_mark`; lowered by
    `part_update`), in `part_update`, `draw_particles` and `pi_pack`.
  - Their checks in tests/test_part_b.py.)
- (Done 2026-12-21, the rest of F7: the gap of unchanged pixels sent with a row's
  changes, rather than another transfer, worked out by the Pi at the start from
  what a transfer and a byte take (was a fixed 24 bytes); `--gap N` sets it.
  docs/PIACCEL.md, "Steadier frames".)
- (Done 2026-12-21, F4's sights and part B's F10, F11 and F14: about 44,700 T
  (1.6 ms) less a frame in test_render's views, each pixel the same but for
  the sights.
  - **F4:** the gunsight's crosshairs and the missile reticule are hardware
    sprites (`sight_spr`, hud_sprites.asm; patterns `GSPR_CROSS`,
    `RSPR_SEARCH`, `RSPR_LOCK`), moved with the view's shake. Nothing is
    drawn into the view for them, nor boxed for the Pi.
  - **F10:** `zflags` once a frame (after the specials), checking each
    record against its mark and redoing the marks only when one has changed
    or been wiped.
  - **F11:** `draw_gauges` draws only the rows that changed in the buffer it
    draws into (`g_last`: each buffer's levels and colours; `g_reset` at each
    level's start).
  - **F14:** the four walkers' steps worked out once a frame (`zst_set`,
    `zst_tab`); `zcalc_step` only adds a zombie's fraction.
  - tests/test_sights.py and tests/test_part_b.py; test_render's reference
    saved again (the only change: the crosshair's 16 pixels gone).)
- (Done 2026-12-21, F5 and F7, measured on a real Next the same day: the Pi's
  maths only 26.2 -> 17.0 ms a frame (38 -> 59 fps), the Pi drawing 10.8 -> 10.0;
  within a turn 95% of frames within 3 ms of the mean, none over 20 ms with the
  Pi drawing. F5: the maths' list sends alike rows as rectangles. F7: smaller
  polls, writes sent together, the Pi at full clock and real-time priority.
  The log gives each turn's spread. Details in docs/PIACCEL.md.)
- (Done 2026-12-21, F1: the comparison run on a real Next, from PI FILL A/B's log:
  the Pi drawing the view 10.8 ms a frame (92 fps), its maths only 26.2 ms
  (38 fps), over 43 turns of 95 frames, no errors. The Pi drawing stays the
  default. The table's in docs/PIACCEL.md. On the way there:
  - **The log to the SD card:** key 9 then D in the game (`pi_logkey.asm`), or
    `getlog.nex` after it (`getlog.asm`); both by `pi_getlog.asm`.
  - Key 9's settings go to the Pi when the menu closes, not only at the next
    level; a quiet Pi logs its times every 500 frames.
  - A Pi still booting when the game starts is looked for again at each level's
    start, and by D.
  - **Fixed:** SPACE in key 9's menu dropped the frame the Pi was half way
    through without telling it, and it never drew again (`pi_cancel`).)
- (Done 2026-12-20, "Fable Optimisations" F2, F3, F6, most of F4 and F1's
  tools; mailbox version 2; details and measurements in docs/PIACCEL.md:
  - **F2:** `pi_pack` (pi_pack.asm) packs the figures, particles and rounds for
    the Pi: 0.3-0.7K read a frame, not 2.0K.
  - **F3:** the view's changes go as rectangles and spans for the Next's DMA,
    not pixels: a turning frame 0.6K, not 28.7K (level 10).
  - **F4:** what's drawn over the view is sent again by its boxes, not its whole
    rows: hovering 0.1K, not 10.7K. (The sights as sprites: not done, in TODO.)
  - **F6:** the Pi places the figures, particles and rounds (pi/c/figs.c); the
    Z80 only draws them (pi_draw.asm). In both of the C program's modes.
  - **F1's tools:** PI FILL at A/B (key 9) has the Pi take the two modes by
    turns and log the Next's whole frame in each. Still to be run on a Next.
  In the emulator the Next's own work went from 16.7-18.2 to 14.1-14.2 ms with
  the Pi drawing, 22.4-26.1 to 17.8-22.9 ms with its maths only. Tests:
  `test_c_played`, `test_c_compare`, `test_c_no_room`.)
- (Done 2026-11-25: `PI_ACCEL`, the city's maths on a Raspberry Pi over the
  Pi debug interface: `piaccel.asm` (the Z80 side, the mailbox in page 96),
  `pi/piaccel` (the Pi side, Python), nexsim's `PiDebugSlave` and
  `tests/test_piaccel.py`, `build.bat pi`. In the emulator the Pi's list
  draws the ten render views as the Z80 does but for edges a pixel out; the
  Z80's frame time falls by 40%. See docs/PIACCEL.md.)

## Graphics

- (Done 2026-11-06: `build.bat release`: a release build with the debug
  settings off, in a `release/` folder that runs as it stands, with a
  short manual, `docs/MANUAL.txt`. See README, "Building and running".)
- (Done 2026-11-06: a HUD sprite editor, `tools/hud_sprite_editor.py`, for the
  16x16 hardware sprites, now in `sprites/hud.json`. See README, "HUD sprites
  and their editor".)
- (Done 2026-11-04: a fancier HUD. The weapon slots show their ammo down a
  bar, hundreds at the top (INF for infinite, red at 000), their slot number
  above it if used; trim round the gauges, the weapon slots and the panel's
  sections; a viewport frame with curved corners, in hardware sprites. See
  README, the HUD sections.)

- (Done 2026-11-02: a sprite editor for the humans and monsters
  (tools/sprite_editor.py), their graphics as JSON (sprites/), 32 colours of
  their own in every palette (entries 192-223), purposes (zombie walking
  front / side / rear, ghoul the same, ghost and banshee floating, human
  waving and running), levels of detail by distance (each with its size
  and nearest Z), built by gengraphics.py into ZPDATA/SPRITES.ZPG and
  loaded by the game at start-up. Humans running to the VTOL now run
  (front, side or rear by their way), not wave. Distant figures use their
  smaller levels. See README "Figures and the sprite editor".)

- (Done 2026-11-13) Screens outside the game in Layer 2 320x256: all of
  them (see "Screens in Layer 2 320x256" below).

## Controls and input

- (Done 2026-11-02: the key and joystick definitions are saved to the SD
  card (ZPDATA/KEYS.ZPK) when leaving the redefine keys screen after a
  change, and loaded at start-up if the file fits this game. See README
  "Input".)
- (Done 2026-11-02: quit without saving from the pause screen, X: QUIT, NO
  SAVE. See README "Save games".)

- (Done 2026-10-30: joystick support. Kempston 1/2, Mega Drive 1/2 with
  3 or 6 buttons; each control has a key and a joystick input, both
  redefinable. keys.asm is now input.asm. See README "Input".)
- (Done 2026-10-30: a pause control, BREAK or Mega Drive START by
  default, with a PAUSED box over the view.) (Done 2026-11-01: S while
  paused saves and quits to the main menu; CONTINUE on the main menu. See
  README "Save games".)

## Sound

- (Done 2026-10-30: the VTOL's jet engine sound on AY 1: a roar, a whine
  and a shimmer, pitch and volume rising with speed, idling at zero
  throttle. See README "Engine sound". Since: played by the interrupt
  routine, spooling up and down smoothly; interrupts are now on.)
- (Done 2026-10-30: the sound effect player on AY 2, the machine gun, the
  chain gun, the laser, rockets, missiles and the autocannon / proximity
  cannon, explosions on AY 3 sized to each blast, and a splat when a
  zombie is hit. See README "Sound effects".)

## Gameplay

- (Done 2026-11-04: zombie clusters. CLUSTERS n on a wave's line in a level
  file spawns its zombies in n clusters: n parents at random, the rest in
  turn within 2 tiles of each, on streets. On trial on levels 2 and 4, with
  40 zombies and 4 clusters; and 4 clusters on the middle wave of every 3rd
  level. See README "Waves and level progress".)

- (Done 2026-11-04: the boss, a lich: a skeleton in a crown, twice a
  zombie's height, in the last wave of each city's last level. It walks the
  streets at 4 times a zombie's speed, its map blip flashing red, with 50
  hit points + 25 a city. Fireballs at where the VTOL will be (200 m/s),
  +/-1.5 degrees, within 200 m, every 60 frames, 10 fewer a city, to 10; they
  burst at a building, the ground, the VTOL or after 200 m, for 10 within
  5 m to the VTOL, humans and the base, not monsters. See README "Special
  monsters".)

- (Done 2026-11-03: the linked chain guns. Linked Chain Gun L (salvage 50,
  was a chain gun) fits only slot 4, just left of slot 1 on the HUD;
  Linked Chain Gun R (salvage 55, was a proximity cannon) only slot 5.
  Chain gun stats, firing straight ahead from 2 m to their side, 200 rounds each; either
  selected fires both. A crosshair for each fitted, 8 pixels either side
  of the centre. The proximity cannon moved to 75 (was a chain gun); the
  chain gun at 95 removed. Save game version 5. See README "Linked chain
  guns".)
- (Done 2026-11-11: aim assist for the two linked chain guns, each its own
  from its own muzzle, and their sights at 50 m. See README "Linked chain
  guns".)

- (Done 2026-11-03: the lateral thrusters, a salvage reward at 90 in place
  of a pulse laser (and 65 is now night vision, monochrome only). K / L,
  new redefinable controls, strafe sideways while held, 2.5 units (about
  0.2 m) a frame, not while landed; the booster can't start while
  landed either. The redefine keys screen scrolls (23 controls); KEYS.ZPK
  is version 3, the save game version 4. See README "Controls".)
- (Done 2026-11-03: the human status sprites on the left of the HUD moved
  up, the middle one at row 128, 16 pixels apart as before.)

- (Done 2026-11-03: landing. Resting on the road, a roof or the pad, the
  VTOL brakes any speed to 0 as the air brake does, with a shake, and the
  speed keys only bring it back to 0 (no speeding up or reversing there).
  See README "Landing and rescuing humans".)
- (Done 2026-11-03: the bomb, `WPN_BOMB`, a salvage reward at 40 in place
  of a pulse laser. One a pod, released at the VTOL's speed + 20, gliding
  down from 10°, a step (1.4°) steeper every 5 frames; drawn as a white
  streak 2 pixels wide; its blast does 30 to everything within 2 tiles on
  each axis, the VTOL included, with 30 particles. Each frame's drop of a
  round is now rounded, not truncated. Tried in play. See README "Bomb".)
- (Done 2026-11-03, built and tested in the emulator: the vision modes. N (the new
  control `K_VISION`) steps through the night vision green, monochrome and
  thermal modes the VTOL has, then back to normal, swapping in the level's
  palette for each: 4 per level in `ZPDATA/LEVELnn.ZPV`, generated by
  gentables.py (`tools/visionpal.py`), hand-tunable as
  `levels/LEVELnn_NVG.json` and so on. The figures are drawn from a vision
  set made by gengraphics.py (face, core and outline roles), so a thermal
  human has a white face, yellow core and orange outline. KEYS.ZPK is now
  version 2 (21 controls). See README "Vision modes".)
- (Done 2026-11-03: the booster module tested: the salvage reward at 45,
  fitted, its fuel, the boost, the HUD fuel gauge, saved and loaded.)
- (Done 2026-11-02: unloading a weapon on the load-out screen. U empties
  the selected slot, its weapon back into the store. See README, the
  load-out screen under "Waves and level progress".)
- (Done 2026-11-02: guided missiles. With the missile pod selected, a
  square reticule wanders within 40 pixels of the view's centre until a
  monster is seen within 8 tiles, then moves to it and locks after 2
  seconds on it (a double beep; yellow searching, flashing red locking,
  red locked). A missile fires only with a lock, leaves straight ahead and
  turns towards its target at 3 degrees a frame, flying straight on once
  the target is more than 8 tiles away or dead. Settings: `LOCK_RANGE`,
  `LOCK_TIME`, `MISSILE_TURN`, `RET_*` in zpolice.asm.)
- (Done 2026-11-02: human behaviour. Waiting humans stand, and wave while
  the VTOL is within 80 m. On the road they flee the nearest monster
  within 20 m, along the road in a random way away from it; on a roof
  they never flee. A new figure purpose, the human's `stand`. See README
  "Landing and rescuing humans".)
- (Done 2026-11-01: hand-edited level files, `levels/LEVELnn.TXL`: map
  changes, draw distances, waves and specials. See README "Hand-edited
  levels".)

- At the final city we want something like an entrance to hell where the zombies come from
  this will be represented by a large road section as a circle, a boss monster will spawn in the road and attempt to destroy the landing pad
  (Done 2026-11-12: level 50's map changes clear a circle of road, radius
  3, round (12, 52); the devil rises there in the last wave, with that
  wave's zombies, and hunts the VTOL: "Final boss" below.)

- Missile lock, add a key to cycle through targets near by to select a
  different target
  (Done 2026-11-13: M, `K_TARGET`, redefinable, NEXT TARGET: the next
  monster by index, round the list, drawn last frame and in range; it
  locks on afresh, `LOCK_TIME` again; none other, the lock stays.
  `lk_next`, weapons.asm; tests/test_lock.py. The redefine list now
  scrolls, 23 of 24 shown; KEYS.ZPK version 4.)

## Performance

- (Done 2026-11-09: occlusion in pitched views, `OCC_PITCHED` (zpolice.asm),
  up to `OCC_PMAX` (18). Measured first (TODO "Front to back"): in pitched
  views, which had no occlusion, buildings that end up wholly overdrawn
  took 15-56% of the frame. The cover rule holds pitched except that a
  building's vertical edges lean on screen, so it now covers only the
  columns of both its top and bottom corners; occ_pretest has bounds of
  its own when pitched (Z and Y from the cell centre over the building's
  height and circle, a margin for rounding). Over 124 random pitched views:
  pixel-identical, frame time -7.7%, median frame 14.9 -> 16.7 fps (by view
  -45% to +18%; past pitch 18 it lost, so it's off there). test_render.py's
  test_pitched_occlusion checks 16 views against the painter's path. See
  README "When it runs".)

- (Done 2026-11-09: fewer cells reaching the transform, all three
  pixel-identical, 2.8% off the frame in all (1,750,943 -> 1,701,843 T a
  frame over the 10 render-test views). Before: the walk tried all 289
  cells of the 17x17 square every frame, 69% of them out of view, and
  occ_pretest was 2,828 T a call.
  - A leaner occ_pretest (city2.asm), 0.5%: the near Z normalised once
    (oz_norm), the far Z the first time it's needed (oz_far), the
    components by oz_sc / oz_sx (vproj's VP_SCALE), no zpatch or
    scale_comp: 2,828 -> 2,504 T a call. The old occ_sx called zpatch
    with A = X's high byte, so for X 0-255 and Z < 256 it took Z as 1 (a
    bound at the screen's edge: safe, but fewer rejections); oz_norm
    always uses Z.
  - The walk's own cull (WALK_TRY, zpolice.asm), 1.25%: draw_row and
    occ_row skip try_cell for a cell whose centre is surely out of view,
    from the walk's registers (level |X| - Z1 >= WALK_R, 320; pitched
    Z1 < -WALK_R). Every cell still stepped. try_cell calls 2,822 -> 1,207.
    320 rather than BLD_R's 256 for figures at a street cell's edge: over
    2,816 figures drawn by zombies at the view's edges, the furthest
    cell was at 141. 280 level and 80 pitched views with zombies at the
    edges are the same with it off (WALK_R 12000).
  - Whole rows skipped (row_cull, city.asm), 1.1%: row_skip, worked out
    once a frame (9,300 T) from the rows' end cells against the left,
    right and behind edges (they're linear along a row), with a margin
    (ROW_M) for rounding; it skips exactly the 39 rows of 170 with no
    cell in view, and their row_start calls with them (340 -> 262).)

- (Done 2026-11-09: a leaner projection for building corners, `vproj` and
  `vproj_y` (city.asm), pixel-identical: the same arithmetic as
  `vtx_proj` / `project` / `zpatch` / `scale_comp`, step for step, in one
  routine, with Z's shift chosen by a branch rather than patched in, X and
  Y made positive and shifted as they're read, the reciprocal kept in BC
  for both, the rounding added first so the 17-bit sum's top bit is the
  carry, and no calls, push / pop or self-patching. Measured in the
  emulator over one frame of each of the 10 render-test views:
  - A corner's projection 1,096 T -> 703 T (-36%), 944 of them over the
    10 frames.
  - The level-flight shortcut (screen y only) 311 T -> 462 T, 198 calls:
    it used to share `scale_comp`'s patched reciprocal with the corner
    below; it now works out Z's shift and reciprocal again (cheaper than
    saving them on every corner).
  - The frame 1,786,178 T -> 1,750,943 T (-2.0%), about +0.3 fps at 16.
  - tests/test_project.py checks 4,064 corners (every shift of Z and the
    frustum's edges) give the same screen x and y as before.)

- (Done 2026-11-03: city drawing 15.5% faster over the ten reference views,
  pixel-identical (level flight 15.0 → 18.2 fps, pitched 11.6 → 13.5): the
  street dots only at corners whose four cells are all road (a building's
  corners are always covered by it), the cell walk's place in the
  alternate registers, the corners' shared sums made once, `div8` by
  reciprocal, the occlusion records copied by DMA, and `scale_comp`'s shift
  patched by `zpatch`. See README "City drawing (2026-11-03)".)
- (Done 2026-11-01: the span loop's per-row overhead trimmed, no
  multiplies by the pitch in level flight, vertical edges walked as a
  fill: 3.7% off the frame time, 4.9-6.5% in level flight. See README
  "Performance".)
- (Done 2026-11-01: rejected buildings made cheaper: the frustum test
  first in draw_bld, and a coarse cover buffer for the occlusion test.
  5.0% off the frame in all, 3-9% at street level. See README
  "Performance".)
- (Done 2026-11-09: No real benefit in testing. A cache of building
  corners by grid point, `GRID_CACHE`, built, measured and removed: each
  grid point's outcode and screen x, y, kept for the frame (top corners by
  their height too) in 256 slots, i + 16 j, and reused by the neighbouring
  buildings. Measured in the emulator over the 10 render-test views:
  - It found what was expected: 352 of 1,554 outcodes (23%) and 272 of
    1,142 projections, ~355,000 T of work saved.
  - But its lookups and stores cost ~460,000 T, ~300 T a corner (every
    corner looked up, every miss kept), so the frame was 0.8% slower
    (1,750,943 -> 1,765,598 T a frame). Even with free lookups, keeping
    every miss would leave under 1%.
  - Not pixel-identical either: the same grid point comes out a unit
    apart in camera space from two neighbours in 46% of repeats (each
    building's corners are made from its own walked centre), and 15
    corners a pixel apart, so views 4, 5 and 9 changed (6-152 bytes).
  The code was deleted.)
- (Measured 2026-11-01, not worth doing: a per-frame cache of projected
  corners, about 0-1% (only 10-24 corners a frame match their row
  neighbour's exactly, and the corners would have to be kept between
  buildings); walking a building's shared vertical edge once, about
  0.5%. See README "Performance".)
- (Tried 2026-11-01, no gain, reverted: in level flight, a top corner
  taking its bottom's near/left/right outcode bits and only the top /
  bottom test; skipping those bits for every corner of a building surely
  inside the near and side planes; and the occlusion pre-test patching
  each Z once (2 zpatch, not 3). All pixel-identical, but the shortcut's
  own tests and bookkeeping cost about what they saved (an outcode's
  near/left/right part is only ~100 T; a zpatch ~200 T): 0.1-0.6%
  slower. See README "Performance".)
- (Done 2026-11-01: faster face drawing: LDI vertex copies, a faster
  divide and a tighter steep-edge walk, all pixel-identical; plus 2D
  (guard-band) clipping of pitched faces and of multi-plane faces in
  level flight, which moves some clipped edges by a pixel. 8.7% off the
  frame in all. The city page then had only about 10 bytes free (since split: city2.asm). See
  README "Performance".)

- Speed up building rendering (2026-11-09):
  - (Done 2026-11-09: front to back looked at, occlusion pitched on;
    closed, it looks fine in play. See DONE.md.) Front to back, measured
    in the emulator over the 10 render-test views: every write to the
    view's pixels counted, by what wrote it.
    - Level flight is already nearly there: the occlusion pass and the cut
      rows leave an overdraw of only 1.00-1.32 (face writes / pixels
      kept). Drawing the faces' visible runs only (an ideal span buffer,
      60 T a row) would save 0-1.3% of a frame: not worth a rewrite.
    - Pitched views have no occlusion (OCCLUSION_CULL is level flight
      only): overdraw 1.3-1.9, and buildings that end up wholly overdrawn
      take 15-56% of the frame (view 8, pitch -20: 40 of 47 buildings,
      56%).
    - The clear: only 33% of its pixels survive, but clearing just the
      gaps would cost about what the one DMA fill does.
    - Tried: occlusion at any pitch (`OCC_PITCHED`, zpolice.asm, off).
      The cover rule still holds pitched (no roll, camera above the
      ground), except that the vertical edges lean, so only the columns
      of both a building's top and bottom corners are covered from its
      top down (the first try, the whole span, changed 50 of 124 views).
      With that: pixel-identical over 124 random pitched views (and the
      render test's 4), frame time -5.4% (median -3.4%; -31.6% to +9.6%
      by view). It drops 74% of the wholly overdrawn buildings, but
      every one is still transformed (occ_pretest's bounds are level
      flight only, so it's skipped when pitched) and recorded: in view 8
      it saves 424K T of faces and spends ~420K T more on the pass.
    - (Done 2026-11-09: a pitch-aware occ_pretest, and `OCC_PITCHED` on up
      to `OCC_PMAX` (18): -7.7% over the 124 pitched views, pixel-identical.
      See DONE.md.)

## Testing

- (Done 2026-11-02: a regression suite in `tests/`, run by build.bat after
  assembling (`notest` skips it): the source data's checks, the renderer
  against reference views, drawing under interrupts, the figures, the key
  definitions, the save game, every level, and crashing into a building.
  See README "Regression tests".)

## Map editor and tools

- (Done 2026-11-03, its code checked: the map editor shows the four palettes
  side by side (normal, night vision green, night vision mono, thermal);
  clicking one's title shows the map in it and edits it. In level mode each
  vision palette has Copy normal, Convert to green / grey / thermal (blues,
  warmer roofs) and Generated, and Save writes `levels/LEVELnn_NVG.json`,
  `_NVM.json`, `_THM.json`. See the editor's notes at the top of
  tools/map_editor.py.)

- (Done 2026-11-01: in the map editor, editing a level's map changes, fill,
  line, box, rectangle, select with copy / paste and mirroring, a "wall
  round out of bounds" helper, level settings, a colour family editor, and
  a preview of the city from a point (tools/preview.py); a check of every
  map and level from the command line (tools/check_maps.py). See README
  "City maps and the map editor".)

## Done 2026-10-27: level configuration files and pre-built city maps

See README "Levels and cities".

- (Done: the zombie, wave, fast-zombie and special-monster counts are used,
  and levels move on after LEVEL COMPLETE. See README "Waves and level
  progress".)
- (Done: after level 50, CONGRATULATIONS, GAME OVER, the main menu.)
- (Done 2026-11-01: hand-made level files, `levels/LEVELnn.TXL`.)

## Ghosts (done 2026-10-27)

- (Done 2026-10-28: the VTOL's hit points are shown on the HUD as
  INTEGRITY, a percentage. At 0 it spins down, then GAME OVER: done.)
- (Done: the banshee, special type `ZT_BANSHEE`.)
- (Done 2026-11-01: specials per wave from the level file, up to 5 types
  and counts a wave, wave 1 the level's start; `LV_SPECIAL_MAX` replaced
  by the types. See README "Special monsters".)

## Screens in Layer 2 320x256 (2026-11-09, done 2026-11-13)

Move the screens outside the game from the ULA (`text.asm`: 32x24
characters, attribute colours) to Layer 2 320x256 (40x32 characters, any
colour). The graphics page is done and tested: `layer2-320x256.asm`
(`PAGE_L320`, in slot 2 over the occlusion page), test_l320.py; see README.
The game start already switches back to 256x192 and puts the occlusion page
back (`l2_game_mode`).

Each screen, in place of `menu_clear` / `menu_print`:
- `nextreg L320_MMU,PAGE_L320`, `l320_cls`, `l320_mode320` (clear before
  switching, so the old contents never show).
- Its text tables (row, column, colour, text) through `l320_print_list`,
  with the colours as RRRGGGBB (`L320_WHITE`, `L320_YELLOW`, ...) in place
  of the `MENU_*` attributes, re-laid out for 40x32.
- Highlights (the selected option, a fit / can't-fit colour) with
  `l320_recolour`, or by printing again in the new colour.
- Panels and frames with `l320_box` / `l320_fill`.

1. (Done 2026-11-10) Main menu: its own page now (`mainmenu.asm`,
   `PAGE_MAINMENU`, page 36), and its NO SAVED GAME message.
2. (Done 2026-11-13) Game over: drawn over the view in the Layer 2 large
   font (`game_over_screen`, menu.asm); after game complete there's none
   (the congratulations go back to the main menu).
3. (Done 2026-11-10) Level complete: its own page now (`levelend.asm`,
   `PAGE_LEVELEND`, page 37), with the salvage and its rewards and its own
   PRESS SPACE (`le_space`). (Done 2026-11-13: game complete,
   `game_complete_screen`, menu.asm: 320x256, the large font, PRESS SPACE
   back to the main menu.)
4. (Done 2026-11-13) Load error (`load_error_screen`, menu.asm): 320x256,
   the large font, its message on three lines (CANNOT LOAD LEVEL, PUT THE
   ZPDATA FOLDER / BESIDE ZPOLICE.NEX).
5. (Done 2026-11-10) VTOL load-out (`loadout_screen`, loadout.asm). Since:
   a schematic of the VTOL's underside with the slots' hardpoints
   (ZPDATA/VTOL.ZPI, read when the screen opens; tools/screen_editor.py,
   tools/vtol_schematic.py). Red
   (`SCR_BAD`, a weapon that can't go in the slot) is hard to read on the
   dark blue: maybe a lighter red.
6. (Done 2026-11-10) Redefine keys (`keydef_screen`, keydef.asm): all 23
   controls show at once now (no scrolling).
7. (Done 2026-11-13) `menu_clear` removed (nothing used it); `menu_print`
   and `menu_char` stay, for the boxes over the game (PAUSED, PREPARE FOR
   COMBAT).
8. (Done 2026-11-10) A large font for these screens: 12x10 cells in
   colour gradients, ZPDATA/FONT12.ZPF, loaded at start-up, edited with
   tools/font_editor.py. The 8x8 font in the same style too, FONT8.ZPF
   (every text screen and the HUD). Maybe still: a title picture (see Graphics above),
   and lower case / more punctuation in the font (59 characters now:
   space to Z).

## Projection optimisation (2026-11-07)

1. (Done 2026-11-09: a leaner projection, `vproj`: 36% off a corner's
   projection, 2.0% off the frame. See DONE.md.)
2. (Done 2026-11-09: No real benefit in testing. See DONE.md.)
   The street dots (draw_dots, 4.2% of a
   frame) project grid points too, but likely couldn't have shared it
   with the buildings: a dot is only worked out for a corner with no building next
   to it, when drawing a floor tile, so the two sets of points barely
   meet. A cache of the dots' own among the floor tiles is still open: a
   dot already cached for the frame when a tile gets ready to project it means that
   dot is already drawn, so the tile can skip it (no second projection,
   no second draw).
4. (Done 2026-11-09: fewer cells reaching the transform, a leaner
   occ_pretest, the walk's own cull and whole rows skipped: 2.8% off the
   frame, pixel-identical. See DONE.md.)

## DMA optimisation (2026-11-07)

1. (Done 2026-11-12) Clear screen as two rectangles, sky and ground: fill
   mode, 2D, in 32-row pieces (`dd_band`), by physical address in the
   buffer being drawn (seg_base), so no paging. Not X,Y on the hidden
   screen: the level's start clears both buffers before NextReg $13 is set
   (tests/test_hardware.py caught it writing over pages 0-2).
   - (Before: the clear by dma_fill in fill mode, section by section; that
     part was already done.)
2. (Done 2026-11-12) Long spans in fill mode: `span_arm` leaves the DMA in
   fill mode, `fill_poly` sends the face's colour as the fill value,
   `occ_dma` turns fill off round its copy. With item 1: -7.8% of a frame
   (emulator, 6 T a DMA byte).
3. (Done 2026-11-12) Block fill buildings (`fill_blocks`): runs of rows with
   the same left and right x, scanned row by row; a run of 4 rows or more,
   8 wide or more, one DMA+ rectangle, the rest spans. Level flight only:
   pitched, rows rarely repeat and the scan cost more than it saved. With
   items 1-2: -8.4% (-6% to -17% by view). Still to do: check the frame
   rate on a real Next (`DRAW_FPS`) and the sound with the long bursts.
5. (Done 2026-11-12) Draw the figures with DMA+ (`spr_rect.asm`): one 2D
   transparent transfer a figure, by physical address (not X,Y: see item
   1), clipped by cutting the row length, rows and source start; mirrored
   by port B counting down. The hardware build loads its own file,
   ZPDATA/SPRITEHW.ZPG (gengraphics.py), each level a rectangle: 48 pages
   of the 58 allowed (pages 86-95 shared with the load-out's background
   copy and read back at a level's start: wave_prepare, gfx_reload); past
   58, a 2 MB Next's pages. A near figure: ~25,000
   T to ~3,000 (-89%, emulator, 6 T a DMA byte). Tried first: a DMA copy
   per row from SPRITES.ZPG's runs: only ~2% (rows of at most 16 pixels).
   - The fading ghost (spr_col: every pixel one colour) can't be blitted:
     the CPU draws it from the rectangle, ~20% slower than the plain
     build. To do: fade it by stepping its own palette entries towards the
     background instead, and blit it too.

## Final boss monster (done 2026-11-12 to 2026-11-13)

- this will be a large "staypuft" type boss monster about 10 building levels tall and taking a whole square. It will look more like the devil from the end of quatermass and the pitt.
- It will walk and each step shake the screen. Each step will be half a tile. its objective to destroy the vtol. It takes 3 seconds to charge up its eyes from black to blue. Then will fire lightning at the vtol. it will always fire instantly in a straight line regardless of anything in the way. if it hits a building on the way. 
- That building will be destroyed replaced with say 50 particles and high reducing at 2 frames per meter until height of 1m. if the lightning hits the player it will cause 20 damage and spin the player in a random direction for a random 15 to 90 degrees. 
- the building is only desctroyed from the in memory map the file on SD will not be touched.
- it will also randomly pitch the vtol up or down by 45 degrees and decellerate to 0 as per pressing the z key.
 - to make space for tge graphics all other monsters can eb swapped out with the new one from SD card.

(Done 2026-11-12: the devil, devil.asm and devil_draw.asm; README "Special
monsters" has the details, tests/test_devil.py the checks.  As asked, but:
- (2026-11-13) it chases the VTOL, not the pad; it walks through
  buildings under level 5, terraces, barricades and the pad, knocking them
  down as its lightning does (the pad: no game over), and over rubble; it
  shoots the VTOL within 160 m;
- the VTOL's nose is pitched half way to its limit (PITCH_KICK, PMAX/2:
  17 degrees), not 45;
- its graphics (ZPDATA/DEVIL.ZPB, sprites/devil.json: a first go, drawn by
  tools/devilart.py, to edit) go over the figures' pages from the kept
  ones on (the humans', zombies' and fast zombies' are kept: its wave has
  zombies) at its wave's start, behind PREPARE FOR COMBAT;
- it's scaled as it's drawn.  (2026-11-13) On real hardware, from 150
  rows tall each frame row is drawn once and DMA+ copies it down the rows
  that repeat it: close to, 62-72% less than the CPU alone (about 400K T at
  most); smaller, the CPU draws it (about 120-280K T);
- (2026-11-13) buildings are cover: the bolt stops at the first one in the
  way (it comes down), the VTOL safe; a hit's spin, pitch halved (7-44
  degrees, half way up or down) and its speed braked to half, not to 0;
  it looks more like Quatermass's Martian (a locust's head, great horns),
  white with blue tints; thermal black with a grey outline, red eyes; night
  vision bright greens or light greys, white eyes; its footfall kills the
  zombies and humans under it;
- (2026-11-13) on its level the pad destroyed is no game over; the palette
  darkens a step every 100 hit points off it; its hit points on the HUD
  (debug); buildings' bursts wider; a chain gun hit: one quick spark;
- (2026-11-13) its eyes charge for 10 s, not 3, with a rising whine for
  the last 3; its lightning does 10 damage, not 20, with a crackling zap
  and thunder;
- (2026-11-13) tools/sprite_editor.py edits sprites/devil.json (last in its
  list: one 64 x 128 size a frame, no Size menu).)

## (Original notes, kept for reference)

**Level configuration files, with pre-built city maps.** (Done 2026-10-27:
see "Done 2026-10-27: level configuration files and pre-built city maps"
above, and README "Levels and cities". Each city is built by gentables.py
into ZPDATA/CITYnn.ZPC, from maps/CITYnn.json, and loaded into the city bank
at each level's start; city_map.asm now holds only the shared constants.)

- Create a configuration file per level, loaded from the SD card with
  `file_handler.asm` (`fh_load`). Each file holds:
  - that level's level table data: the `levels.asm` fields (level number,
    8-character city name, number of zombies, waves, fast zombies, special
    monsters and the highest special monster id);
  - its city map.
- Pre-build each city map (`gentables.py` generates `city_map.asm` today) so
  it can be loaded into a bank of memory instead of being hard-coded in the
  resident page.

Points to settle when we start:

- **File format:** a header with the level table entry, then the 64 × 64 map,
  plus whatever goes with the map. For example the base and pad constants
  (`PAD_X`, `PAD_Z`, `BASE_YAW`), the per-cell colours (`city_col`) and the
  map's Layer 2 picture.
- **Where the loaded map lives:** `city_map` is read from slots 1, 3, 5, 6
  and 7, including the weapons page in slot 6 (see the earlier analysis). So
  a loaded map must sit in an always-mapped place, or the code that reads it
  must change.
- **Build tools:** `gentables.py` (or a new tool) writes one file per level.
- **Start-up:** load level 1's file into its bank before `newGame`, and the
  next level's file at each level change.
- **Constants:** today `gentables.py` emits the map constants as assembler
  equates. They would become data read from the file.

**Done 2026-10-27: zombie and human flags in the city map bytes.** (Kept
here for reference; see README "City map bytes".)

Loading the level's map at the start of each level also resets every cell,
before the zombies, special monsters and humans are placed. So the flags
below always start clear, and the map files are stored with bits 5–7 clear.

| Bits | Meaning |
|---|---|
| 0–4 | cell code: 0 road, 1–15 building height, 16 pad, 17 terrace (as now) |
| 5 | free (later: salvage, pickups, etc.) |
| 6 | a human is in this cell |
| 7 | a zombie or special monster is in this cell; its type comes from its record in the zombie table |

- **Memory:** removes `zcell` (4,096 bytes) and `znext` (20 bytes) from the
  zombie page, and `hum_bits` (512 bytes) from page 7: about 4.6K saved.
- **Speed:** the drawing tests bits 6 and 7 of the map byte it already has,
  instead of a `zcell` lookup plus a `hum_here` call per cell (about 1% of a
  frame saved). Only when a bit is set is the zombie or human list scanned
  for who is there (20 entries at most).
- **Updating:** each frame `zombie_update` clears bit 7 at each zombie's old
  cell and sets it at its new one (correct even with two zombies in one
  cell). Humans set bit 6 when placed, and clear or move it when they run,
  board or die.
- **The risk to cover:** every reader of a map byte must mask with `and $1F`
  first. About 30 places read map bytes, many testing "0 = road" with
  `or a`: the city traversal and occlusion list, collision and `floor_y`,
  zombie walking and junctions, weapons hits, human placement, the HUD map
  and the GRN gauge. Writes must keep the flags (e.g. a destroyed terrace
  tile clears only bits 0–4). Check with the pixel-identical render
  comparisons and the movement, weapons and siege tests.

## Console LEDs and warnings (2026-11-17, done 2026-11-18)

All in hud.asm `draw_leds` (every frame; each LED's tile written only when
it changes, `set_led`; reset at each level's start), tests in
tests/test_tiles.py. Flashing keeps time on the 50 Hz clock (`dt`).
- [x] **Speed LED** (row 29 column 5, under S): green; amber from 3/4 of
      SPEED_MAX (`SPEED_AMBER`) or reversing; red while boosting.
      *(The bands were mine to choose: change them if you like.)*
- [x] **Wall proximity LED** (the middle one on the right, row 13 column
      37): amber; flashes LED_A_BRIGHT / LED_A a second each while within
      0.20 of a cell (`WALL_NEAR`, 51/256) of an edge with a building past
      it the VTOL isn't clear of (roof + COLL_H above it), or the city's
      edge.
- [x] **Integrity LED and beeps** (row 26 column 25, right of the
      percentage): green; amber below 25% with a mid beep (SFX_WARN_MID);
      red below 10% with three high beeps (new SFX_WARN_HIGH). Once on
      crossing each; again after a repair lifts it back.
- [x] **Human nearby LED** (the top one on the right, row 10 column 37):
      green; flashes LED_G_BRIGHT / LED_G a second each while a human
      waiting to be rescued is within 2 cells on both axes.
- [x] **Enemy LED** (the bottom one on the right, row 16 column 37): red;
      a lich's fireball, the devil's bolt at the VTOL or a ghost's blow
      (`enemy_alert`) flash LED_R_BRIGHT / LED_R a second each, 3 times;
      another attack starts the 3 again.

## Timing: real time instead of frame counting (2026-11-15; §1-§4 done 2026-11-16)

Moved from TODO.md (the plan's introduction, the open points and §5 are still there).

### Done so far
- [x] (2026-11-15) The research: `docs/CTC.md` covers the CTC, the Next's
  interrupt registers, hardware IM 2 mode, and reviews of the CSpect and
  taylorza examples.
- [x] (2026-11-16) Zombie decisions spread one record a frame, with every
  step checked: see §3, Zombies.
- [x] (2026-11-16) §1-§4 done, on the 50 Hz clock (README, "Game time";
  tests/test_timing.py; all 28 test files pass). How, where it differs from
  the plan below:
  - **No "ready at" time stamps:** intervals count down by dt, the
    overshoot carried so a rate holds (`gun_rearm`, the zombies' blows).
    Countdowns are relative, so save games needed no change.
  - **dt with no fraction, as planned:** movement is scaled by `fs`
    (dt × `ASSUMED_FPS` / 50, 8.8, from `fs_tab` made at assembly) rather
    than a table per speed: one table serves every speed.
  - **Whole frames' worth (`fsteps`)** for discrete steps and frame-tuned
    behaviour: the speed and nose keys, air brake, damper, boost fuel, gun
    tilt; ghosts and banshees, humans, the devil's walk and sinking,
    particles, the shake, a zombie's stuck wait, the walk cycle, a lich's
    reload. Those keep their tuning exactly; at high frame rates they move
    in whole frames' steps (0 some frames).
  - **Values that didn't fit a byte as ticks** stay frames' worth: a
    lich's reload (150 frames = 536 ticks), `ZWAIT` (100 frames).
  - **Your tick values are in:** the linked guns 4, the laser 10 on 6
    off and 1 damage a tick, reloads 2 / 50 / 100 / 20 / 150, repairs 2 a
    point, lock 100, the slot flash 5. Disembarking: one a second
    (`DISEMBARK`, 14 frames' worth). The devil's spin is 32 ticks (256 /
    `SPIN_FR` must be whole).
  - **The tests** run with `clk_test`: 4 ticks and exactly one frame's
    worth a frame.
- [x] The wreck's fire and debris (`wreck_fx`) come every 2nd / 4th
  rendered frame (visual only): left so (decided 2026-11-16). It's the
  crash before GAME OVER, so its timing doesn't matter.

### 1. Foundation
- [x] **The game clock** (resident, `game_now`):
  - a 16-bit tick count advanced by the interrupt only while playing;
  - stopped while paused, on the menu screens, in the debug level select,
    on the load-out screen, and while a level loads;
  - a `TICK_HZ` constant, and an `MS n` macro that turns milliseconds into
    ticks, so that changing the clock (50 Hz `isr_ticks`, later a 200 Hz
    or 1 kHz CTC tick) re-scales every interval at build time;
  - reading it atomically: DI/EI around the two bytes, or read twice and
    compare.
- [x] **Timer helpers:**
  - `TIMER_SET var, ticks` (`var = now + ticks`);
  - `TIMER_DUE var`: carry clear when `now - var >= 0`, a signed 16-bit
    compare that is safe across the wrap. That allows intervals up to
    32767 ticks: 11 minutes at 50 Hz, 32 s at 1 kHz.
  - For rates (gunfire), add the interval to the old ready time, not to
    `now`, so the average rate holds when frames are long.
- [x] **The frame's elapsed time** `dt`:
  - a 16-bit integer: the ticks since the last rendered frame, worked out
    once a frame in `main_loop`;
  - the counter rolls over (new < last). A plain 16-bit `new - last`
    (`or a` / `sbc hl,de`) gives the right answer across the roll-over
    too: it is 65536 - last + new. (`(65535 - last) + new` would be one
    tick short.)
  - clamped to 1..`DT_MAX` (about 8 ticks, 160 ms), so a long stall (a
    load, a debug key) doesn't teleport anything;
  - no fraction. Movement uses **look-up tables precalculated at build
    time** (gentables.py), one per speed: dt ticks -> distance, from the
    per-frame speeds and `ASSUMED_FPS`.
  - Logic timed in ticks (intervals, cool-downs) uses dt, or the clock,
    as a whole number of ticks.
- [x] **Tests:**
  - give the emulator's tests a way to drive `game_now` themselves (poke
    it, or a mode where it advances a fixed amount a frame), so that the
    tests stay deterministic;
  - add a test helper, `zp.advance(cpu, ms)`.
- [x] **Save games:** store timers as time remaining, not as absolute
  ticks, or restart them on loading. Bump `SG_VERSION`.
### 2. Weapons: rate of fire, cool-down, reloading
- [x] **`gun_wait`** becomes a "ready at" time, with the intervals in ms:
  - `GUN_INTERVAL` 4 frames: 285 ms;
  - `CHAIN_INTERVAL` 1: 71 ms;
  - `ROCKET_INTERVAL` / `MISSILE_INTERVAL` 7: 500 ms;
  - `AUTOCANNON_INTERVAL` / `PROX_INTERVAL` 16: 1.14 s;
  - `BOMB_INTERVAL` 14: 1 s.

  The chain gun is the case to watch: at 14 fps it fires once a frame. At
  a lower frame rate a fixed rate means firing 2 rounds some frames, or
  capping at 1 a frame. Decide which.
- [x] **The linked chain guns:** a round every **4 ticks** (80 ms),
  alternating sides (`lk_fired`) as now.
- [x] **Pulse laser:** **10 ticks on** (200 ms) and **6 ticks off**
  (120 ms) (`LASER_ON`, `LASER_COOL`; now 3 and 8 frames: 214 ms on, 570
  ms off). That is a much higher duty cycle: 63% on, against 27% now.
  - While it's on, check every frame whether the beam hits a target.
  - **Damage: 1 point a clock tick** of beam on the target (`LASER_DMG`
    1). A frame's hit does 1 × dt (the ticks since the last frame,
    counting only the on phase), so a 10-tick pulse does 10 points
    whatever the frame rate.
- [x] **Reloading on the pad** (`pad_service`), ticks a shot:

  | Load | Now | New |
  |---|---|---|
  | `WCFG_RELOAD`, `LINK_RELOAD` | 1 frame | **2 ticks** |
  | `ROCKET_RELOAD` | 15 frames (1.07 s) | **50 ticks** (1 s) |
  | `MISSILE_RELOAD` | 30 (2.1 s) | **100 ticks** (2 s) |
  | `AUTOCANNON_RELOAD` | 7 (0.5 s) | **20 ticks** (0.4 s) |
  | `BOMB_RELOAD` | 30 (2.1 s) | **150 ticks** (3 s) |
  | Repairs | a point a frame | **2 ticks a point** |
  | `DISEMBARK` | a passenger a second (14 frames) | **one a second: 50 ticks** |
- [x] **Missile lock:** `LOCK_TIME` **100 ticks** (2 s, as now: 28
  frames). `RET_STEP` / `RET_WANDER` (the reticule's pixels a frame) by
  dt.
- [x] **Weapon slot flash** `WFLASH`: **5 ticks** (100 ms; now 5 frames,
  357 ms). Implement it on the clock.
### 3. Movement (by `dt`)
- [x] **The VTOL** (player.asm) first, because the player feels it most:
  - `SPEED_MAX` / `SPEED_MIN` / `BOOST_SPEED` (units a frame),
    `CLIMB_RATE`, `YAW_RATE` / `YAW_FINE`, the strafe
    (`STRAFE_D_HALVES`);
  - the acceleration per frame of the speed keys (`SPEED_STEP`,
    `AIRBRAKE_STEP`);
  - the pitch damper (`PDAMP_FRAMES`, `PDAMP_MIN`), `GUN_TILT_STEP`.
  - Convert them all to per-tick values from the current per-frame ones at
    14 fps, through `ASSUMED_FPS` (so they can be re-balanced for real
    hardware later), with dt -> distance tables (gentables.py).
  Its building collisions test one frame's move. With a long `dt`, test
  in sub-steps of at most a normal frame's move, so it can't pass through
  a wall.
- [x] **Rounds:**
  - `BULLET_STEP` 457, `ROCKET_STEP` 137, `MISSILE_STEP` 68 and `FB_STEP`
    182 units a frame;
  - Performance, with the longer paths:
    - test a building hit only when the path crosses a tile boundary;
    - test the monsters only in tiles that have one (`CELL_ZOMBIE`), a
      quick way to rule out a hit;
    - a new height below 0 means the round has hit the ground: the point
      on the path where y = 0 is where it lands.
  - `BOMB_SPEED` and `BOMB_STEEPEN` (5 frames a step);
  - `MISSILE_TURN` (3 degrees a frame);
  - the fireball's flight (14 frames) and the rounds' range (in frames).

  Their hit tests already sweep the frame's whole path (`B_PX`): keep
  that with the longer paths.
- [x] **Zombie decisions** (done 2026-11-16): taken one record a frame
  (`zdec_i`, round the NMON = 48 records: each walker every 48 frames,
  ghouls and a lich included), with every step checked against the next
  tile. A building or the map's edge within `ZMARGIN`: it stops and turns
  90 degrees at random; a base tile: it goes for it. So none walks into a
  building between decisions. Map blips also move on a cell change.
  tests/test_zombie_moves.py. This spreads a CPU cost over the frames, so
  it stays per frame; only the walking below goes by dt.
- [x] **Zombies' walking:**
  - `zspeed` (`ZSPEED_INIT`, units a frame), and `zsteps` (now only the
    decision's look-ahead: 10 frames of walking);
  - standing still when stuck, `ZWAIT` 100 frames (7 s);
  - their walking animation steps.
- [x] **Specials:**
  - ghosts: `GHOST_CLIMB`, `GHOST_DECIDE` (30 frames), roaming;
  - banshees' and ghouls' speeds (`zcalc_step`);
  - the lich (4 × a zombie's speed);
  - the devil: `DV_STEP_FR` (24 frames a step), `DV_STEP_U`, `DV_SINK`.
- [x] **Humans:** `HUMAN_RUN` / `HUMAN_FLEE` (9 units a frame),
  `FLEE_TIME` (a second).
- [x] **The wreck:** `DEAD_SPIN`, `DEAD_FALL_MAX`.
- [x] **Particles:** velocities and `PART_GRAV` per frame. They are visual
  only, so this is the lowest priority: they could stay per rendered
  frame.

### 4. Attacks and the monsters' timing
- [x] **Zombies hitting** the base, barricades and humans: `ZHIT_FRAMES`
  5 (357 ms). This is the base's real damage rate: at 30 fps the base
  takes twice the damage per second it does at 14. It is the first of
  these to fix: it affects fairness the most.

Every interval in this section: ticks = round(frames × `TICK_HZ` /
`ASSUMED_FPS`), computed at build time (an `equ` from the frame value, so
changing `ASSUMED_FPS` re-scales them all). At 14 fps:

| Value | Frames | Ticks |
|---|---|---|
| `ZHIT_FRAMES` | 5 | 18 |
| `GHOST_HIT_FRAMES` | 10 | 36 |
| `LICH_RATE` / `LICH_RATE_STEP` | 150 / 5 | 536 / 18 |
| `BOLT_FRAMES` | 4 | 14 |
| `SPIN_FR` | 8 | 29 |
| `DV_DIE_FR` | 40 | 143 |
| `DEAD_PAUSE` | 50 | 179 |
| `SHAKE_LEN` | 6 | 21 |
| `GHOST_FADE_FRAMES` (a step) | 3 | 11 |
| `HUM_FLASH` | 2 | 7 |

- [x] **Ghosts' blows:** `GHOST_HIT_FRAMES` 10 (714 ms).
- [x] **Banshees' attack rate** and anything else counted per frame in
  specials.asm.
- [x] **A lich's shots:** `LICH_WAIT` / `LICH_FRAMES` (now `LICH_RATE` 150
  frames less 5 a city: 10.7 s down to 7.5 s at 14 fps). Make them ms.
  (Did the 150 frames mean 3 s? At 14 fps they are 10.7 s.)
- [x] **The devil:**
  - `DV_CHARGE_T` / `DV_HUM_T` already count `isr_ticks` (real time);
  - `BOLT_FRAMES`, `SPIN_FR` (the VTOL's spin when hit), `DV_DIE_FR` and
    `DV_DIE_PARTS` are per frame: make the spin and the death last a fixed
    time.
- [x] **Waves and levels:**
  - `DEAD_PAUSE` (50 frames on the ground before GAME OVER: 3.6 s at 14
    fps, meant as about 2 s?);
  - the screen shake (`SHAKE_LEN` 6 frames, `shake_big`) as time;
  - `HUM_FLASH` (the humans' status flash);
  - `GHOST_FADE_FRAMES`;
  - `PREPARE FOR COMBAT` already uses `isr_ticks` (`WPREP_TICKS`).
