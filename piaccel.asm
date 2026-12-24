;==============================================================================
; Z-POLICE - the Pi accelerator (PI_ACCEL; docs/PIACCEL.md, pi/piaccel)
;
; A Raspberry Pi on the accelerator header does the city's maths: from the
; camera (position, heading, pitch) and the city map it works out, back to
; front as draw_city would, every building face that shows, clipped and
; projected to the screen, and the street cells with figures to draw.  The
; Z80 then only fills those polygons (fill_poly) and draws the figures.  The
; Pi reads and writes the Next's memory over the official Pi debug interface
; (core 3.02.04 on): no Z80 code runs for it.  It can't reach banks 5 and 7
; (block RAM: the resident page 11 and the ULA), so what it needs from there
; (the camera, the trig, htab) the Z80 copies into the mailbox.  With no Pi,
; or one that stops answering, the Z80 draws the city itself (draw_city), so
; a PI_ACCEL build runs on any 2MB Next.
;
; The mailbox is 8K page PAGE_PIACCEL (96, physical $100000: past the 1MB
; of an unexpanded Next, so the .nex asks for 2MB), mapped into slot 2 over
; the occlusion page only while it's read or written.  Its header is
; assembled there (zpolice.asm); pi/piaccel/mailbox.py has the same layout
; (tests/test_piaccel.py checks they agree).  Each byte has one writer.
;
;
; Each frame:
;   pi_begin      (main_loop, as soon as the camera is this frame's): the Pi
;                 is used this frame if it has marked itself present and its
;                 status is ready.  The camera block, htab, FrameSeq + 1,
;                 then Command = draw.  The Pi works out the buildings while
;                 the game logic runs.
;   pi_figs       (after the logic): the figures, particles and rounds to
;                 draw, packed into PIMB_FIGS (pi_pack.asm), FigsSeq =
;                 FrameSeq: the Pi places them.
;   pi_draw_city  (in place of draw_city): the Pi's lists drawn
;                 (pi_draw_list, pi_draw.asm).  Error, or no answer after
;                 PI_WAIT_OUTER * 65536 polls (~1 s): draw_city, and after
;                 a time out the Z80 draws for PI_RETRY_FRAMES frames, or
;                 until a late answer comes in.
;
; Present says how the Pi works:
;   PI_PRESENT_MARK  the Python, or the C with --no-cull: one list, the whole
;                    frame's polygons and cells with figures (PI_LIST_FIG);
;                    the Z80 clears the view, draws the dots, places the
;                    figures and draws the rounds and particles;
;   PI_DOTS_MARK     the C doing the maths (pi_cfg_fill 0): one list, the
;                    dots, the strips of what shows, and the figures, rounds
;                    and particles placed; the Z80 clears the view;
;   PI_FILL_MARK     the C drawing the view (pi_cfg_fill 1): two lists.  The
;                    first (PIMB_LIST, ready when ViewSeq = FrameSeq: the Z80
;                    draws it while the Pi places the figures) is only what
;                    has changed in this buffer since it was last drawn, as
;                    rectangles and spans; anything too broken up for that
;                    the Pi writes into the shadow Layer 2 itself.  The second
;                    (at PIMB_LIST2, ready with DoneSeq) is the figures, each
;                    followed by what of the nearer buildings covers it, then
;                    the rounds and particles.
;
; Drawing the view, the Pi keeps a copy of each Layer 2 buffer as it left it.
; The Z80 keeps pi_valid, which buffers hold only the Pi's frame and what was
; drawn over it since; anything else (a level's start, a frame the Z80 drew
; itself, one given up) clears it, and then pi_begin clears that buffer by
; DMA before posting the frame (PIMB_CLEARED), so the Pi's copy is the clear.
; The Pi knows what its own lists draw.  What the Z80 draws over the view
; after them (the bolt, the storm, the sights: draw_line) it notes as boxes
; (pi_box, in PIMB_DIRTY) for the Pi to have drawn again next time.
;
; The lists' entries, one after another, then PI_LIST_END (0)
;   n (1..PI_LIST_FIG-1)   a polygon: n, its colour, then n x (x, y), the
;                          corners in order, already clipped to the view
;   PI_LIST_*              the others: below, and pi_draw.asm
;==============================================================================
PI_MB           equ OCC_ADDR            ; the mailbox page, in slot 2
PI_VERSION      equ 2
; the mailbox: offsets in the page                          written by
PIMB_MAGIC      equ 0           ; "ZPPI"                    assembled
PIMB_VERSION    equ 4           ; PI_VERSION                assembled
PIMB_COMMAND    equ 5           ; PI_CMD_DRAW / _WAIT       Z80
PIMB_STATUS     equ 6           ; PI_ST_*                   Pi; the Z80 sets
                                ;                           it back to ready
PIMB_FRAME_SEQ  equ 7           ; + 1 for each frame        Z80
PIMB_DONE_SEQ   equ 8           ; the FrameSeq last done    Pi
PIMB_PRESENT    equ 9           ; PI_PRESENT_MARK           Pi (cleared by
                                ;                           pi_init)
PIMB_ERROR      equ 10          ; why, with PI_ST_ERROR     Pi
PIMB_VIEW_R     equ 11          ; the draw distance, cells  Z80, each frame
PIMB_MAP_PAGE   equ 12          ; city_map and city_col's 8K page
PIMB_MAP_AT     equ 13          ; DW city_map's offset in it
PIMB_COL_AT     equ 15          ; DW city_col's
PIMB_GRID       equ 17          ; GRID
PIMB_VIEW_H     equ 18          ; VIEW_H
PIMB_VIEW_CY    equ 19          ; VIEW_CY
PIMB_NEAR       equ 20          ; NEAR
PIMB_VOID       equ 21          ; VOID_CODE
PIMB_FLAGS      equ 22          ; PI_FLAG_*
PIMB_HORIZON    equ 23          ; the horizon row (setup_frame)  Z80, each frame
PIMB_CANVAS_PAGE equ 24         ; the 8K page of the shadow   Z80, each frame
                                ; Layer 2's first row (NextReg $13 * 2)
PIMB_GREY       equ 25          ; a mid grey (MAP_GHOST_DARK): the assembled
                                ; roofs of a Pi showing it draws (--grey-roofs)
PIMB_SKY        equ 26          ; the view's colours: sky     assembled
PIMB_GROUND     equ 27          ;   (the wall's, SKY_IS_WALL), ground,
PIMB_DOT        equ 28          ;   the street dots
PIMB_DOT_R      equ 29          ; dot_r                       Z80, each frame
PIMB_MAP_VER    equ 30          ; map_ver: the map changed    Z80, each frame
PIMB_FIGS_SEQ   equ 31          ; FrameSeq once the figures   Z80, each frame
                                ; have moved (pi_figs): the frame's second half
PIMB_CAMERA     equ 32          ; cam_x .. pitch, 12 bytes  Z80, each frame
PIMB_TRIG       equ 44          ; sin_y, cos_y, sin_p, cos_p (S7.8)  Z80
PIMB_LIST_LEN   equ 52          ; DW the list's bytes       Pi
PIMB_STATS      equ 54          ; DW ms, frames, errors, polygons   Pi
PIMB_HTAB       equ 64          ; htab, the 32 heights      Z80, each frame
                                ; (in bank 5, which the Pi can't read)
PIMB_VISION     equ 128         ; vision_mode: the Pi draws night vision green  Z80, each frame
                                ; as outlines
PIMB_LIGHT      equ 129         ; light_axis: the buildings' sides lit  Z80, each frame
                                ; (0 Z, 1 X, 2 both: light_frame)
PIMB_CFG_WIN    equ 136         ; PI WINDOWS: walls' windows to so many cells, 0 none  Z80
PIMB_CFG_SEQ    equ 137         ; the settings' count: + 1 each level  Z80
PIMB_CFG_UP     equ 138         ; DW the SPI clock, Next to Pi (the Pi
                                ; reading), MHz 8.8                    Z80
PIMB_CFG_DOWN   equ 140         ; DW Pi to Next (the Pi writing)       Z80
PIMB_CFG_QUIET  equ 142         ; 1: the Pi logs nothing               Z80
PIMB_CFG_FILL   equ 143         ; 1: the Pi draws the view (--fill)    Z80
PIMB_MODE       equ 144         ; the Present mark this frame was posted
                                ; under (what the Z80 draws by)         Z80
PIMB_CLEARED    equ 145         ; 1: the Z80 cleared this frame's buffer
                                ; (DMA, pi_begin) before posting it     Z80
PIMB_FIGS_LEN   equ 146         ; DW the bytes used at PIMB_FIGS  Z80, pi_figs
PIMB_LIST2      equ 148         ; DW the second list's offset (the Pi
                                ; drawing the view)                   Pi
PIMB_VIEW_SEQ   equ 150         ; FrameSeq once the first list is there,
                                ; drawing the view                    Pi
PIMB_ANIMS      equ 151         ; the figures' purposes (ANIM_*), assembled:
                                ; the first of a zombie's, a fast one's, a
                                ; ghoul's, a lich's, a ghost's, a banshee's;
                                ; a human's standing, waving, running
PIMB_FIGS       equ $1600       ; the figures, particles and rounds: PIF_*
PIMB_FIGS_MAX   equ PIMB_DIRTY_PAGE-PIMB_FIGS
PIMB_DIRTY_PAGE equ $1E00       ; the last frame's buffer (its 8K page),  Z80
PIMB_DIRTY_N    equ $1E01       ; how many boxes the Z80 drew in over the
PIMB_DIRTY      equ $1E04       ; Pi's view (pi_end), and the boxes: x, y, x,
                                ; y, either way round (pi_box)
PIMB_LIST_MAX   equ PIMB_FIGS   ; (the lists end before them)
PIMB_LIST       equ 160         ; the list (or the first), to PIMB_LIST_MAX  Pi
PIMB_SIZE       equ MEMBANK_SIZE
        ASSERT PIMB_ANIMS + 9 <= PIMB_LIST

; PIMB_FIGS: a header, then NFIG figures, NPART particles and NRND rounds
; (pi_pack.asm)
PIF_NFIG        equ 0
PIF_NPART       equ 1
PIF_NRND        equ 2
PIF_ZANIM       equ 3           ; the animation clocks, the monsters'
PIF_HANIM       equ 4           ;   and the humans'
PIF_COLS        equ 5           ; assembled: ROCKET_COL, TRAIL_COL, FB_COL,
                                ;   FB_TRAIL_COL,
PIF_LENS        equ 9           ;   ROCKET_LEN, ROCKET_TRAIL, FB_TRAIL,
PIF_MAX_H       equ 12          ;   GFX_MAX_H, GFX_W16 (gfx_ids.inc),
PIF_HEIGHT      equ 14          ;   ZOMBIE_H, GHOUL_H, LICH_H, 0
PIF_RECS        equ 18
PIF_SIZE        equ 16          ; a figure: +0 its record (128 up: a human),
                                ; +1 type (PIF_HUMAN a human), +2 colour (0
                                ; its own), +3 x, +5 z, +7 heading (a human:
                                ; as its +13), +8 walk frame, +9 standing
                                ; still, +10 its feet's height, +12 velocity
                                ; x, +14 z (fliers)
PIF_HUMAN       equ 16
PIF_PSIZE       equ 7           ; a particle: x, y, z, its colour
PIF_RSIZE       equ 14          ; a round: PIR_*, a line's colour, x, y, z,
                                ; then a line's start (x, y, z), or its way
                                ; (sin, cos, slope)
PIR_LINE        equ 0           ; a round, a shell, the laser beam
PIR_ROCKET      equ 1           ; a rocket or a missile
PIR_BOMB        equ 2
PIR_FIREBALL    equ 3
        ASSERT PIF_RECS + (NMON+HUMAN_MAX)*PIF_SIZE + NPART*PIF_PSIZE + (NBULLETS+1)*PIF_RSIZE <= PIMB_FIGS_MAX
PI_BOXES        equ (PIMB_SIZE-PIMB_DIRTY)/4    ; boxes at most

PI_CMD_DRAW     equ 0           ; the camera block is this frame's: go
PI_CMD_WAIT     equ 1           ; data not ready
PI_ST_READY     equ 0           ; ready for a frame
PI_ST_BUSY      equ 1           ; working on one
PI_ST_DONE      equ 2           ; the list is there
PI_ST_ERROR     equ 3           ; no list (PIMB_ERROR says why)
PI_PRESENT_MARK equ 'P'         ; present, the maths only (the Python)
PI_FILL_MARK    equ 'F'         ; present, and it fills: the whole view (the C)
PI_DOTS_MARK    equ 'S'         ; present, its list has the street dots and
                                ; strips (the C's default): no draw_dots
PI_FLAG_WALL    equ 1           ; SKY_IS_WALL: the perimeter drawn to camera
                                ; height, every side in the base shade
PI_LIST_END     equ 0
PI_LIST_FIG     equ $80         ; a cell with figures: DW its city_map index (j *
                                ; GRID + i): zombie_cell, then human_cell
PI_LIST_RECT    equ $81         ; a rectangle: x, y, width (0: 256), rows (1
                                ; to 32), colour
PI_LIST_STRIP   equ $82         ; a strip: colour, first row, rows, then each
                                ; row's left and right x (the polygon's pixels
                                ; that show: filled from TA / TB, no edges)
PI_LIST_DOTS    equ $83         ; street dots: how many (1-255), then x, row each
PI_LIST_SPR     equ $84         ; a figure placed: its record, centre column, top
                                ; row, rows, purpose, frame, colour
PI_LIST_DEVIL   equ $85         ; the devil: its record (devil_draw places it)
PI_LIST_PARTS   equ $86         ; particles: pixels across, how many, then x,
                                ; row, colour each
PI_LIST_LINE    equ $87         ; a line: x, row, x, row, colour
PI_LIST_SPANS   equ $88         ; as a strip, its rows all different
PI_LIST_RUNS    equ $89         ; one row's runs: row, how many (1-255), 4
                                ; colours, then x and (colour 0-3) << 6 |
                                ; length - 1 each (rows too broken up for
                                ; rectangles and spans)
PI_WAIT_OUTER   equ 8           ; x 65536 polls (~60 T each): ~1.1 s at 28 MHz
PI_RETRY_FRAMES equ 50          ; frames the Z80 draws itself after a time out

        ASSERT pitch == cam_x + 11      ; (the camera block: one copy)
        ASSERT cos_p == sin_y + 6       ; (and the trig)
HTAB_SIZE       equ 64
        ASSERT PIMB_HTAB + HTAB_SIZE <= PIMB_LIST

; The Pi's settings, sent at each level's start (pi_level) and when the debug
; menu (key 9) has changed them (pi_changed), and taken up by the Pi then
pi_cfg_up:      dw $0400        ; the SPI clock reading the Next, MHz 8.8: 4.0
pi_cfg_down:    dw $0B00        ;   and writing to it: 11.0 (both as a real
                                ;   Next managed, 2026-12)
pi_cfg_quiet:   db 1            ; 1: the Pi logs nothing (0: its frame times)
pi_cfg_fill:    db 1            ; 1: the Pi draws the view (its roofs mid grey,
                                ; to see it is), the Next only what it says
                                ; has changed, and the figures; 0: the Pi's
                                ; maths, the Next draws; 2: both by turns,
                                ; 100 frames each, timed in the Pi's log
                                ; (with pi_cfg_quiet 0)
pi_cfg_win:     db 3            ; the Pi drawing: its buildings' walls with
                                ; windows to this many cells away (1-9), 0 none
                                ; (PIMB_CFG_WIN, sent with the rest)
        ASSERT PIMB_CFG_WIN >= PIMB_HTAB + HTAB_SIZE && PIMB_CFG_WIN < PIMB_CFG_SEQ
        ASSERT PIMB_VISION >= PIMB_HTAB + HTAB_SIZE && PIMB_VISION < PIMB_CFG_WIN
        ASSERT pi_cfg_down == pi_cfg_up + 2 && pi_cfg_quiet == pi_cfg_up + 4
        ASSERT pi_cfg_fill == pi_cfg_up + 5
        ASSERT PIMB_CFG_DOWN == PIMB_CFG_UP + 2 && PIMB_CFG_QUIET == PIMB_CFG_UP + 4
        ASSERT PIMB_CFG_FILL == PIMB_CFG_UP + 5 && PIMB_CFG_FILL < PIMB_LIST

pi_pending:     db 0            ; this frame went to the Pi: wait for it
pi_skip:        db 0            ; and it draws the view: no clear, no dots
pi_nodots:      db 0            ; or its list has the dots: no draw_dots
pi_valid:       db 0            ; buffers whose contents the Pi knows: bit 0
                                ; L2_BANK_A's, bit 1 L2_BANK_B's
pi_shot:        db 0            ; 1: its list had the rounds and particles too
pi_mark:        db 0            ; 1: lines drawn now are noted (pi_box),
pi_boxp:        dw 0            ;   the next box's place
pi_seq:         db 0            ; the last FrameSeq sent
pi_offline:     db 0            ; frames left drawing on the Z80
pi_timeouts:    dw 0            ; frames the Pi missed
pi_frames:      dw 0            ; frames the Pi did
pi_armed:       db 0            ; 1: D in key 9's menu has just turned the timing
                                ; on, not a frame played since (pi_logkey.asm)

; At start-up: the Pi debug interface on (NextReg $A0 bit 1: the Pi's SPI0
; drives the Next; bit 0, the Next driving the Pi on the same pins, off),
; and no Pi present until it sees the mailbox and marks itself.  Leaves the
; occlusion page in slot 2.
pi_init:
        ld a,$A0
        call read_nextreg
        or %00000010
        and %11111110
        nextreg $A0,a
        nextreg OCC_MMU,PAGE_PIACCEL
        xor a
        ld (PI_MB+PIMB_PRESENT),a
        ld (PI_MB+PIMB_STATUS),a        ; PI_ST_READY
        ld (PI_MB+PIMB_FRAME_SEQ),a
        ld (pi_pending),a
        ld (pi_seq),a
        ld (pi_offline),a
        ld (pi_valid),a
        ld a,PI_CMD_WAIT
        ld (PI_MB+PIMB_COMMAND),a
        nextreg OCC_MMU,PAGE_OCC0
        ret

; NZ: a Pi has marked the mailbox.  Leaves the occlusion page in slot 2
pi_present:
        nextreg OCC_MMU,PAGE_PIACCEL
        ld a,(PI_MB+PIMB_PRESENT)
        nextreg OCC_MMU,PAGE_OCC0
        or a
        ret

; main_loop, as soon as the camera is this frame's (setup_frame), before the
; rest of the game logic: the frame to the Pi, if it's there and ready, so
; it works out the buildings while the figures move.  pi_figs, after the
; logic, tells it they have: then it finishes the frame (the figures, the
; occlusion).  A late answer (done or error after a time out) hands the turn
; back: the Z80 draws this frame, the Pi the next.
pi_begin:
        xor a
        ld (pi_pending),a
        ld (pi_skip),a
        ld (pi_nodots),a
        nextreg OCC_MMU,PAGE_PIACCEL
        ld a,(PI_MB+PIMB_PRESENT)
        cp PI_PRESENT_MARK
        jr z,.on
        cp PI_DOTS_MARK
        jr z,.on
        cp PI_FILL_MARK
        jp nz,.off                      ; no Pi: the Z80 draws
.on:
        ld a,(PI_MB+PIMB_STATUS)
        cp PI_ST_DONE
        jp z,.late
        cp PI_ST_ERROR
        jp z,.late
        or a
        jp nz,.off                      ; still on a timed out frame
        ld a,(pi_offline)
        or a
        jr z,.use
        dec a                           ; drawing on the Z80 for a while
        ld (pi_offline),a               ; after a time out
        jp .off
.use:   ld a,PI_CMD_WAIT                ; (the block changes under it)
        ld (PI_MB+PIMB_COMMAND),a
        ld a,(PI_MB+PIMB_PRESENT)       ; the mark it's drawn by, read once (a
        ld (PI_MB+PIMB_MODE),a          ; Pi that changes it now lets it go)
        xor a
        ld (PI_MB+PIMB_CLEARED),a
        ld a,(PI_MB+PIMB_MODE)          ; drawing the view: this buffer's
        cp PI_FILL_MARK                 ; contents known to the Pi?  If not,
        call z,pi_clear_buf             ; cleared now, before it's posted
        ld a,(horizon)
        ld (PI_MB+PIMB_HORIZON),a
        ld a,(dot_r)
        ld (PI_MB+PIMB_DOT_R),a
        ld a,(map_ver)
        ld (PI_MB+PIMB_MAP_VER),a
        ld a,$13                        ; the shadow Layer 2: where it draws
        call read_nextreg
        add a,a
        ld (PI_MB+PIMB_CANVAS_PAGE),a
        ld hl,cam_x
        ld de,PI_MB+PIMB_CAMERA
        ld bc,12
        ldir
        ld hl,sin_y
        ld de,PI_MB+PIMB_TRIG
        ld bc,8
        ldir
        ld hl,htab                      ; (a collapse changes its heights)
        ld de,PI_MB+PIMB_HTAB
        ld bc,HTAB_SIZE
        ldir
        ld a,(view_r)
        ld (PI_MB+PIMB_VIEW_R),a
        ld a,(vision_mode)              ; (night vision green: the Pi's
        ld (PI_MB+PIMB_VISION),a        ;   buildings black, outlined)
        ld a,(light_axis)               ; (the sides lit: light_frame)
        ld (PI_MB+PIMB_LIGHT),a
        ld a,(pi_seq)
        inc a
        ld (pi_seq),a
        ld (PI_MB+PIMB_FRAME_SEQ),a
        ld a,PI_CMD_DRAW                ; last, once the rest is there
        ld (PI_MB+PIMB_COMMAND),a
        ld a,1
        ld (pi_pending),a
        ld a,(PI_MB+PIMB_MODE)          ; a Pi that fills: the view is its
        cp PI_DOTS_MARK                 ; (or its list has the dots)
        jr nz,.nd
        ld (pi_nodots),a
        jr .off
.nd:    cp PI_FILL_MARK
        jr nz,.off
        ld (pi_skip),a
.off:   nextreg OCC_MMU,PAGE_OCC0
        ld a,(pi_skip)                  ; not the Pi's view this frame: what
        or a                            ; the Pi knows of the buffers is gone
        ret nz
        ld (pi_valid),a
        ret
.late:  xor a                           ; PI_ST_READY
        ld (PI_MB+PIMB_STATUS),a
        ld (pi_offline),a
        jr .off

; (pi_begin, the mailbox in slot 2) The shadow buffer's bit in pi_valid; not
; set: the buffer cleared now as clear_screen clears it (DMA: the sky and the
; ground from this frame's horizon), PIMB_CLEARED 1, its bit set
pi_clear_buf:
        ld a,$13
        call read_nextreg
        cp L2_BANK_A
        ld c,1
        jr z,.b
        ld c,2
.b:     ld a,(pi_valid)
        and c
        ret nz                          ; known: the Pi sends what changed
        ld a,(pi_valid)
        or c
        ld (pi_valid),a
        ld a,1
        ld (PI_MB+PIMB_CLEARED),a
        ld a,$57                        ; (clear_screen: the city page)
        call read_nextreg
        push af
        call map_shadow
        nextreg CODE_MMU,PAGE_CITY
        call clear_screen
        pop af
        nextreg CODE_MMU,a
        ret

; draw_line (L, H to E, D) over the Pi's view: its box noted for the Pi to
; have drawn again (pi_mark set: the mailbox in slot 2).  Keeps HL, DE, BC, IX,
; IY.  No more room: the first box is made the whole view.
pi_box:
        ld a,(pi_mark)
        or a
        ret z
        push de
        ex de,hl                        ; (E, D the first end)
        push hl
        ld hl,(pi_boxp)
        ld (hl),e
        inc l
        ld (hl),d
        inc l
        ex (sp),hl
        ex de,hl                        ; HL the line's start again, DE its end
        ex (sp),hl
        ld (hl),e
        inc l
        ld (hl),d
        inc hl
        bit 5,h                         ; past the page: $6000
        jr nz,.full
        ld (pi_boxp),hl
.x:     pop hl
        pop de
        ret
.full:  ld hl,PI_MB+PIMB_DIRTY
        ld (hl),0
        inc l
        ld (hl),0
        inc l
        ld (hl),255
        inc l
        ld (hl),VIEW_H-1
        jr .x
        ASSERT PI_MB == $4000 && (PIMB_DIRTY & 3) == 0

; main_loop, the frame drawn (before the flip): the boxes drawn in after the
; Pi's lists counted, with this buffer's page; the occlusion page back in slot 2
pi_end:
        ld hl,pi_mark
        ld a,(hl)
        or a
        ret z
        ld (hl),0
        ld a,$13
        call read_nextreg
        add a,a
        ld (PI_MB+PIMB_DIRTY_PAGE),a
        ld hl,(pi_boxp)
        ld de,-(PI_MB+PIMB_DIRTY)
        add hl,de
        srl h
        rr l
        srl l
        ld a,l
        ld (PI_MB+PIMB_DIRTY_N),a
        nextreg OCC_MMU,PAGE_OCC0
        ret
        ASSERT PI_BOXES <= 127

    IFNDEF RELEASE
; Back to the game from the debug menu (key 9): the settings sent at once if
; they've changed since the last time (the Pi takes them up between frames)
pi_changed:
        xor a
        ld (pi_armed),a
        nextreg OCC_MMU,PAGE_PIACCEL
        ld hl,pi_cfg_up
        ld de,PI_MB+PIMB_CFG_UP
        ld b,6
.c:     ld a,(de)
        cp (hl)
        jr nz,pi_level
        inc hl
        inc de
        djnz .c
        ld a,(PI_MB+PIMB_CFG_WIN)
        ld hl,pi_cfg_win
        cp (hl)
        jr nz,pi_level
        nextreg OCC_MMU,PAGE_OCC0
        ret
    ENDIF

; Each level's start (next_level): the Pi's settings to the mailbox, then
; their count on, so the Pi takes them up before its next frame
pi_level:
        xor a
        ld (pi_armed),a
        ld (pi_valid),a                 ; (a new level: the buffers drawn anew)
        nextreg OCC_MMU,PAGE_PIACCEL
        ld hl,pi_cfg_up
        ld de,PI_MB+PIMB_CFG_UP
        ld bc,6
        ldir
        ld a,(pi_cfg_win)
        ld (PI_MB+PIMB_CFG_WIN),a
        ld hl,PI_MB+PIMB_CFG_SEQ
        inc (hl)
        nextreg OCC_MMU,PAGE_OCC0
        ret

; main_loop, after the game logic: the figures have moved (and the map's
; marks are theirs): the frame's second half to the Pi: what there is to place
; (pi_pack.asm), and the heights again (a collapse's, this frame's)
pi_figs:
        ld a,(pi_pending)
        or a
        ret z
        nextreg OCC_MMU,PAGE_PIACCEL
        ld hl,htab
        ld de,PI_MB+PIMB_HTAB
        ld bc,HTAB_SIZE
        ldir
        ld a,(pi_skip)                  ; (the whole list's Pi places nothing)
        ld hl,pi_nodots
        or (hl)
        jr z,.seq
        nextreg LOGIC_MMU,PAGE_PIDEPLOY
        call pi_pack
.seq:   ld a,(pi_seq)
        ld (PI_MB+PIMB_FIGS_SEQ),a
        nextreg OCC_MMU,PAGE_OCC0
        ret

; The frame given up (GAME OVER, level complete: no view drawn): the Pi lets
; it go (Command wait: its status error, handed back by pi_begin next time)
pi_cancel:
        xor a
        ld (pi_valid),a
        ld a,(pi_pending)
        or a
        ret z
        xor a
        ld (pi_pending),a
        ld (pi_skip),a
        ld (pi_nodots),a
        nextreg OCC_MMU,PAGE_PIACCEL
        ld a,PI_CMD_WAIT
        ld (PI_MB+PIMB_COMMAND),a
        nextreg OCC_MMU,PAGE_OCC0
        ret

; main_loop, in place of clear_screen: the view cleared unless the Pi draws
; it (pi_skip); then only the DMA set up for the spans, as clear_screen
; leaves it (fill_poly's, for the list's polygons)
pi_clear:
        ld a,(pi_skip)
        or a
        jp z,clear_screen
    IFDEF REAL_HARDWARE
        jp span_arm
    ELSE
        ld a,DMA_WR0_LEN_HI
        out (IO_DATAGEAR_DMA_PORT),a
        xor a
        out (IO_DATAGEAR_DMA_PORT),a
        ret
    ENDIF

; main_loop, in place of draw_dots: the street dots unless the Pi draws them
; or sends them in its list
pi_dots:
        ld a,(pi_skip)
        ld hl,pi_nodots
        or (hl)
        jp z,draw_dots
        ret

; main_loop, in place of draw_bullets and draw_particles: unless they were in
; the Pi's list
pi_shots:
        ld a,(pi_shot)
        or a
        ret nz
        call draw_bullets
        jp draw_particles

; In place of draw_city (the city pages in slots 4 and 7): the Pi's lists, or
; draw_city if the Pi isn't doing this frame, failed or doesn't answer.  The Pi
; drawing the view, leaves the mailbox in slot 2 (and pi_mark set) until pi_end.
pi_draw_city:
        xor a
        ld (pi_shot),a
        ld a,(pi_pending)
        or a
        jp z,draw_city
        xor a
        ld (pi_pending),a
        nextreg OCC_MMU,PAGE_PIACCEL
        ld a,(pi_skip)
        or a
        jr z,.one
        ld de,PI_MB+PIMB_VIEW_SEQ       ; drawing the view: what has changed
        call pi_wait                    ; first
        jr c,.late
        jr nz,.err
        ld hl,PI_MB+PIMB_LIST
        call pi_draw_list
.one:   ld de,PI_MB+PIMB_DONE_SEQ       ; the whole frame
        call pi_wait
        jr c,.late
        jr nz,.err
        xor a
        ld (PI_MB+PIMB_STATUS),a        ; PI_ST_READY
        ld hl,(pi_frames)
        inc hl
        ld (pi_frames),hl
        ld a,(pi_skip)
        or a
        jr z,.list
        ld hl,(PI_MB+PIMB_LIST2)        ; the figures, rounds and particles
        ld a,h
        and high (PIMB_SIZE-1)
        or high PI_MB
        ld h,a
        call pi_draw_list
        ld hl,PI_MB+PIMB_DIRTY          ; from here on lines are noted
        ld (pi_boxp),hl
        ld a,1
        ld (pi_mark),a
        ld (pi_shot),a
        ret
.list:  ld a,(pi_nodots)                ; (the whole list's: no rounds in it)
        ld (pi_shot),a
        ld hl,PI_MB+PIMB_LIST
        call pi_draw_list
        nextreg OCC_MMU,PAGE_OCC0
        ret
.late:  ld a,PI_CMD_WAIT                ; timed out: a Pi that starts late
        ld (PI_MB+PIMB_COMMAND),a       ; mustn't now
        ld a,PI_RETRY_FRAMES
        ld (pi_offline),a
        ld hl,(pi_timeouts)
        inc hl
        ld (pi_timeouts),hl
        nextreg OCC_MMU,PAGE_OCC0
        jr .z80
.err:   xor a                           ; PI_ST_READY: its turn is over
        ld (PI_MB+PIMB_STATUS),a
        nextreg OCC_MMU,PAGE_OCC0
        ; fall through
; The Z80 draws the city after all: the view first, if the Pi was to draw it
; (pi_skip: not cleared, no dots)
.z80:
        xor a                           ; (the Z80's frame: the Pi knows
        ld (pi_valid),a                 ; neither buffer now)
        ld a,(pi_nodots)                ; (the dots were to come in the list)
        or a
        jr z,.zs
        xor a
        ld (pi_nodots),a
        call draw_dots
.zs:    ld a,(pi_skip)
        or a
        jp z,draw_city
        xor a
        ld (pi_skip),a
        call clear_screen
        call draw_dots
        jp draw_city

; Wait (the mailbox in slot 2) until (DE), the mailbox's ViewSeq or DoneSeq, is
; this frame's.  Carry: no answer in PI_WAIT_OUTER * 65536 polls.  NZ: the Pi
; gave an error.
pi_wait:
        ld hl,pi_seq
        ld a,PI_WAIT_OUTER
        ld (.n),a
        ld bc,0                         ; (65536 polls)
.poll:  ld a,(de)
        cp (hl)
        jr z,.ok
        ld a,(PI_MB+PIMB_DONE_SEQ)      ; (an error: DoneSeq too)
        cp (hl)
        jr nz,.wait
        ld a,(PI_MB+PIMB_STATUS)
        cp PI_ST_ERROR
        jr z,.bad
.wait:  dec bc
        ld a,b
        or c
        jr nz,.poll
        ld a,(.n)
        dec a
        ld (.n),a
        jr nz,.poll
        scf
        ret
.ok:    ld a,e                          ; ViewSeq: that's all
        cp low PIMB_DONE_SEQ
        jr nz,.yes
        ld a,(PI_MB+PIMB_STATUS)        ; DoneSeq: its status just after it
        cp PI_ST_DONE
        ret z
        cp PI_ST_ERROR
        jr nz,.wait
.bad:   or a                            ; (PI_ST_ERROR: not 0)
        ret
.yes:   xor a
        ret
.n:     db 0
        ASSERT low PI_MB == 0 && PI_ST_ERROR != 0
