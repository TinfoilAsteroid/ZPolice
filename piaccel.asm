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
; Each frame:
;   pi_begin      (main_loop, after the game logic, before the clear): the
;                 Pi is used this frame if it has marked itself present and
;                 its status is ready.  The camera block, htab, FrameSeq
;                 + 1, then Command = draw.
;   (the Z80 clears the view and draws the street dots meanwhile; the Pi
;    reads the camera, the heights and the city map's rows in view,
;    writes the list, then DoneSeq = FrameSeq and Status = done, or error)
;   pi_draw_city  (in place of draw_city): waits for done or error with
;                 DoneSeq = FrameSeq, Status back to ready, then draws the
;                 list (pi_draw_list).  Error, or no answer after
;                 PI_WAIT_OUTER * 65536 polls (~1 s): draw_city, and after
;                 a time out the Z80 draws for PI_RETRY_FRAMES frames, or
;                 until a late answer comes in.
;
; A Pi that fills (pi/c, marked present with PI_FILL_MARK) draws the whole
; view itself (rows 0 to VIEW_H - 1: the panel below is the Z80's): the sky
; and the ground, the street dots and the buildings, into its own memory,
; then the view in one pass into the shadow Layer 2.  The Z80 then neither
; clears the view nor draws the dots (pi_skip), and the list is only the
; figure cells it must draw and the nearer polygons over them, which it
; fills again after the figure (hidden ones left out by the Pi), so the
; painter's order holds.  Drawing the list is the same either way.
;
; The list, from PIMB_LIST: entries one after another, then PI_LIST_END (0)
;   n (1..PI_LIST_FIG-1)   a polygon: n, its colour, then n x (x, y), the
;                          corners in order, already clipped to the view
;   PI_LIST_FIG, DW index  a cell with figures (map index j * GRID + i):
;                          zombie_cell then human_cell, as draw_cell does
;==============================================================================
PI_MB           equ OCC_ADDR            ; the mailbox page, in slot 2
PI_VERSION      equ 1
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
PIMB_FIG_PAGE   equ 128         ; the figures' records' 8K page (PAGE_ZOMBIE)
PIMB_ZOMBIES_AT equ 129         ; DW zombies' offset in it, assembled
PIMB_HUMANS_AT  equ 131         ; DW humans'
PIMB_NMON       equ 133         ; NMON, ZREC, HUMAN_MAX, HREC
PIMB_ZREC       equ 134
PIMB_HUMAN_MAX  equ 135
PIMB_HREC       equ 136
PIMB_CFG_SEQ    equ 137         ; the settings' count: + 1 each level  Z80
PIMB_CFG_UP     equ 138         ; DW the SPI clock, Next to Pi (the Pi
                                ; reading), MHz 8.8                    Z80
PIMB_CFG_DOWN   equ 140         ; DW Pi to Next (the Pi writing)       Z80
PIMB_CFG_QUIET  equ 142         ; 1: the Pi logs nothing               Z80
PIMB_CFG_FILL   equ 143         ; 1: the Pi draws the view (--fill)    Z80
PIMB_MODE       equ 144         ; the Present mark this frame was posted
                                ; under (what the Z80 draws by)         Z80
PIMB_LIST       equ 160         ; the list, to the end of the page   Pi
PIMB_SIZE       equ MEMBANK_SIZE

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
PI_LIST_FIG     equ $80
PI_LIST_STRIP   equ $82         ; a strip: colour, first row, rows, then each
                                ; row's left and right x (the polygon's pixels
                                ; that show: filled from TA / TB, no edges)
PI_LIST_DOTS    equ $83         ; street dots: how many (1-255), then x, row each
PI_WAIT_OUTER   equ 8           ; x 65536 polls (~60 T each): ~1.1 s at 28 MHz
PI_RETRY_FRAMES equ 50          ; frames the Z80 draws itself after a time out

        ASSERT pitch == cam_x + 11      ; (the camera block: one copy)
        ASSERT cos_p == sin_y + 6       ; (and the trig)
HTAB_SIZE       equ 64
        ASSERT PIMB_HTAB + HTAB_SIZE <= PIMB_LIST

; The Pi's settings, sent at each level's start (pi_level) and taken up by the
; Pi then: change them any time before (a menu, a debugger)
pi_cfg_up:      dw $0400        ; the SPI clock reading the Next, MHz 8.8: 4.0
pi_cfg_down:    dw $0B00        ;   and writing to it: 11.0 (both as a real
                                ;   Next managed, 2026-12)
pi_cfg_quiet:   db 1            ; 1: the Pi logs nothing (0: its frame times)
pi_cfg_fill:    db 0            ; 1: the Pi draws the view (its roofs mid grey,
                                ; to see it is), the Next only the
                                ; figures (0: the Pi's maths, the Next draws)
        ASSERT pi_cfg_down == pi_cfg_up + 2 && pi_cfg_quiet == pi_cfg_up + 4
        ASSERT pi_cfg_fill == pi_cfg_up + 5
        ASSERT PIMB_CFG_DOWN == PIMB_CFG_UP + 2 && PIMB_CFG_QUIET == PIMB_CFG_UP + 4
        ASSERT PIMB_CFG_FILL == PIMB_CFG_UP + 5 && PIMB_CFG_FILL < PIMB_LIST

pi_pending:     db 0            ; this frame went to the Pi: wait for it
pi_skip:        db 0            ; and it draws the view: no clear, no dots
pi_nodots:      db 0            ; or its list has the dots: no draw_dots
pi_seq:         db 0            ; the last FrameSeq sent
pi_offline:     db 0            ; frames left drawing on the Z80
pi_timeouts:    dw 0            ; frames the Pi missed
pi_frames:      dw 0            ; frames the Pi did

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
        ld a,PI_CMD_WAIT
        ld (PI_MB+PIMB_COMMAND),a
        nextreg OCC_MMU,PAGE_OCC0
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
        jr .off
.use:   ld a,PI_CMD_WAIT                ; (the block changes under it)
        ld (PI_MB+PIMB_COMMAND),a
        ld a,(PI_MB+PIMB_PRESENT)       ; the mark it's drawn by (a Pi that
        ld (PI_MB+PIMB_MODE),a          ; has changed since lets it go)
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
        ld a,(pi_seq)
        inc a
        ld (pi_seq),a
        ld (PI_MB+PIMB_FRAME_SEQ),a
        ld a,PI_CMD_DRAW                ; last, once the rest is there
        ld (PI_MB+PIMB_COMMAND),a
        ld a,1
        ld (pi_pending),a
        ld a,(PI_MB+PIMB_PRESENT)       ; a Pi that fills: the view is its
        cp PI_DOTS_MARK                 ; (or its list has the dots)
        jr nz,.nd
        ld (pi_nodots),a
        jr .off
.nd:    cp PI_FILL_MARK
        jr nz,.off
        ld (pi_skip),a
.off:   nextreg OCC_MMU,PAGE_OCC0
        ret
.late:  xor a                           ; PI_ST_READY
        ld (PI_MB+PIMB_STATUS),a
        ld (pi_offline),a
        jr .off

; Each level's start (next_level): the Pi's settings to the mailbox, then
; their count on, so the Pi takes them up before its next frame
pi_level:
        nextreg OCC_MMU,PAGE_PIACCEL
        ld hl,pi_cfg_up
        ld de,PI_MB+PIMB_CFG_UP
        ld bc,6
        ldir
        ld hl,PI_MB+PIMB_CFG_SEQ
        inc (hl)
        nextreg OCC_MMU,PAGE_OCC0
        ret

; main_loop, after the game logic: the figures have moved (and the map's
; marks are theirs): the frame's second half to the Pi, with the heights
; again (a collapse's, this frame's)
pi_figs:
        ld a,(pi_pending)
        or a
        ret z
        nextreg OCC_MMU,PAGE_PIACCEL
        ld hl,htab
        ld de,PI_MB+PIMB_HTAB
        ld bc,HTAB_SIZE
        ldir
        ld a,(pi_seq)
        ld (PI_MB+PIMB_FIGS_SEQ),a
        nextreg OCC_MMU,PAGE_OCC0
        ret

; The frame given up (GAME OVER, level complete: no view drawn): the Pi lets
; it go (Command wait: its status error, handed back by pi_begin next time)
pi_cancel:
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

; In place of draw_city (the city pages in slots 4 and 7): the Pi's list, or
; draw_city if the Pi isn't doing this frame, failed or doesn't answer
pi_draw_city:
        ld a,(pi_pending)
        or a
        jp z,draw_city
        xor a
        ld (pi_pending),a
        nextreg OCC_MMU,PAGE_PIACCEL
        ld hl,pi_seq
        ld d,PI_WAIT_OUTER
        ld bc,0                         ; (65536 polls)
.poll:  ld a,(PI_MB+PIMB_DONE_SEQ)
        cp (hl)
        jr nz,.wait
        ld a,(PI_MB+PIMB_STATUS)
        cp PI_ST_DONE
        jr z,.done
        cp PI_ST_ERROR
        jr z,.err
.wait:  dec bc
        ld a,b
        or c
        jr nz,.poll
        dec d
        jr nz,.poll
        ld a,PI_CMD_WAIT                ; timed out: a Pi that starts late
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
.done:  xor a
        ld (PI_MB+PIMB_STATUS),a
        ld hl,(pi_frames)
        inc hl
        ld (pi_frames),hl
        ; fall through, the mailbox in slot 2

; Draw the list (the mailbox page in slot 2; the occlusion page put back
; round each figure cell and at the end).  The painter's way: nothing is
; recorded (occ_on 0) and nothing cut (bld_cut VIEW_H).
pi_draw_list:
    IFDEF OCCLUSION_CULL
        xor a
        ld (occ_on),a
    ENDIF
        ld a,VIEW_H
        ld (bld_cut),a
        ld hl,PI_MB+PIMB_LIST
.next:  ld a,(hl)
        inc hl
        or a
        jp z,.end                       ; PI_LIST_END
        cp PI_LIST_FIG
        jp z,.fig
        cp PI_LIST_STRIP
        jr z,.strip
        cp PI_LIST_DOTS
        jr z,.dots
        ld (p2n),a                      ; a polygon: n corners
        ld b,a
        ld a,(hl)
        inc hl
        ld (face_col),a
        ld de,p2buf
.pt:    ld a,(hl)                       ; x
        inc hl
        ld (de),a
        inc e
        ld a,(hl)                       ; y
        inc hl
        ld (de),a
        inc e
        xor a
        ld (de),a                       ; (edge flag: outline_poly's)
        inc e
        inc e
        djnz .pt
        ld a,(p2buf)                    ; closed: corner 0 after the last
        ld (de),a
        inc e
        ld a,(p2buf+1)
        ld (de),a
        push hl
        call fill_poly
        pop hl
        jr .next
.strip: ld a,(hl)                       ; a strip: its colour,
        inc hl
        ld (face_col),a
        ld e,(hl)                       ; first row,
        inc hl
        ld a,e
        ld (fy0),a
        ld b,(hl)                       ; rows,
        inc hl
        add a,b
        dec a
        ld (fy1),a
.sr:    ld d,high TA                    ; each row's left (TA) and right (TB)
        ld a,(hl)
        inc hl
        ld (de),a
        inc d
        ld a,(hl)
        inc hl
        ld (de),a
        inc e
        djnz .sr
        push hl
        call fill_from_tables           ; (city.asm: fill_poly's spans)
        pop hl
        jp .next
.dots:  ld b,(hl)                       ; street dots: how many,
        inc hl
.dl:    ld e,(hl)                       ; each one's x
        inc hl
        ld a,(hl)                       ; and row
        inc hl
        push hl
        push bc
        ld l,e
        call seg_map                    ; (keeps L)
        ld h,a
        ld (hl),DOT_COL
        pop bc
        pop hl
        djnz .dl
        jp .next
        ASSERT TB == TA + 256 && low TA == 0
.fig:   ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        push hl
        nextreg OCC_MMU,PAGE_OCC0
        ld hl,city_map
        add hl,de
        push hl
        call zombie_cell
        pop hl
        call human_cell
        nextreg OCC_MMU,PAGE_PIACCEL
        pop hl
        jp .next
.end:   nextreg OCC_MMU,PAGE_OCC0
        ret
        ASSERT high p2buf == high (p2buf + 4*15 + 1)    ; (inc e: 15 corners)
