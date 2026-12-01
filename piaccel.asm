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
PIMB_CAMERA     equ 32          ; cam_x .. pitch, 12 bytes  Z80, each frame
PIMB_TRIG       equ 44          ; sin_y, cos_y, sin_p, cos_p (S7.8)  Z80
PIMB_LIST_LEN   equ 52          ; DW the list's bytes       Pi
PIMB_STATS      equ 54          ; DW ms, frames, errors, polygons   Pi
PIMB_HTAB       equ 64          ; htab, the 32 heights      Z80, each frame
                                ; (in bank 5, which the Pi can't read)
PIMB_LIST       equ 128         ; the list, to the end of the page   Pi
PIMB_SIZE       equ MEMBANK_SIZE

PI_CMD_DRAW     equ 0           ; the camera block is this frame's: go
PI_CMD_WAIT     equ 1           ; data not ready
PI_ST_READY     equ 0           ; ready for a frame
PI_ST_BUSY      equ 1           ; working on one
PI_ST_DONE      equ 2           ; the list is there
PI_ST_ERROR     equ 3           ; no list (PIMB_ERROR says why)
PI_PRESENT_MARK equ 'P'
PI_FLAG_WALL    equ 1           ; SKY_IS_WALL: the perimeter drawn to camera
                                ; height, every side in the base shade
PI_LIST_END     equ 0
PI_LIST_FIG     equ $80
PI_WAIT_OUTER   equ 8           ; x 65536 polls (~60 T each): ~1.1 s at 28 MHz
PI_RETRY_FRAMES equ 50          ; frames the Z80 draws itself after a time out

        ASSERT pitch == cam_x + 11      ; (the camera block: one copy)
        ASSERT cos_p == sin_y + 6       ; (and the trig)
HTAB_SIZE       equ 64
        ASSERT PIMB_HTAB + HTAB_SIZE <= PIMB_LIST

pi_pending:     db 0            ; this frame went to the Pi: wait for it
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

; main_loop, after the game logic (the camera, the map's figure marks are
; this frame's) and before the view is drawn: the frame to the Pi, if it's
; there and ready.  A late answer (done or error after a time out) hands the
; turn back: the Z80 draws this frame, the Pi the next.
pi_begin:
        xor a
        ld (pi_pending),a
        nextreg OCC_MMU,PAGE_PIACCEL
        ld a,(PI_MB+PIMB_PRESENT)
        cp PI_PRESENT_MARK
        jr nz,.off                      ; no Pi: the Z80 draws
        ld a,(PI_MB+PIMB_STATUS)
        cp PI_ST_DONE
        jr z,.late
        cp PI_ST_ERROR
        jr z,.late
        or a
        jr nz,.off                      ; still on a timed out frame
        ld a,(pi_offline)
        or a
        jr z,.use
        dec a                           ; drawing on the Z80 for a while
        ld (pi_offline),a               ; after a time out
        jr .off
.use:   ld a,PI_CMD_WAIT                ; (the block changes under it)
        ld (PI_MB+PIMB_COMMAND),a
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
.off:   nextreg OCC_MMU,PAGE_OCC0
        ret
.late:  xor a                           ; PI_ST_READY
        ld (PI_MB+PIMB_STATUS),a
        ld (pi_offline),a
        jr .off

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
        jp draw_city
.err:   xor a                           ; PI_ST_READY: its turn is over
        ld (PI_MB+PIMB_STATUS),a
        nextreg OCC_MMU,PAGE_OCC0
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
        jr z,.end                       ; PI_LIST_END
        cp PI_LIST_FIG
        jr z,.fig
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
        jr .next
.end:   nextreg OCC_MMU,PAGE_OCC0
        ret
        ASSERT high p2buf == high (p2buf + 4*15 + 1)    ; (inc e: 15 corners)
