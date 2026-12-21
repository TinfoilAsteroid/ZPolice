;==============================================================================
; Z-POLICE - getlog.nex: the Pi accelerator's log fetched to the SD card
; (docs/PI_HOWTO.md; build.bat pi puts it in debug\)
;
; A program of its own, run on the Next after the game, for when the game's own
; D key (key 9's menu) can't be used.  The fetching is pi_getlog.asm's, shared
; with the game; here, the screen.  A key then resets the Next.
;==============================================================================
        DEVICE ZXSPECTRUMNEXT
        OPT --zxnext --syntax=a --reversepop
        INCLUDE "memory_bank_defs.asm"

SCR             equ $4000
SCR_ATTR        equ $5800
WHITE           equ %01000111       ; bright white on black
GREEN           equ %01000100
RED             equ %01000010

        ORG $8000
start:  di
        ld sp,stack
        nextreg $07,3                   ; 28 MHz (PD_POLLS)
        nextreg $15,0                   ; the ULA alone: no sprites,
        nextreg $6B,0                   ; tilemap
        nextreg $68,0
        ld bc,$123B                     ; or Layer 2
        xor a
        out (c),a
        out ($FE),a
        ld hl,SCR
        ld de,SCR+1
        ld bc,6143
        ld (hl),a
        ldir
        ld hl,SCR_ATTR
        ld de,SCR_ATTR+1
        ld bc,767
        ld (hl),WHITE
        ldir
        ld hl,t_title
        call print
        call fh_init

        ld b,0
        call plog_fetch                 ; (pi_getlog.asm)
        ld hl,t_results                 ; its answer's text
        add hl,a
        add hl,a
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        cp PLOG_NO_TIMES                ; (saved: below it)
        ld a,GREEN
        jr c,.a
        ld a,RED
.a:     ld (attr),a
        call print
        ld a,WHITE
        ld (attr),a
        ld hl,t_key
        call print
key_up: xor a                           ; every key let go, then one pressed
        in a,($FE)
        cpl
        and 31
        jr nz,key_up
.down:  xor a
        in a,($FE)
        cpl
        and 31
        jr z,.down
        nextreg $02,1                   ; a soft reset: back to NextZXOS
.x:     jr .x

; plog_fetch's progress: HL = the parts saved, 0 when it finds the Pi
plog_shown:
        ld a,h
        or l
        jr nz,.parts
        ld hl,t_found
        jp print
.parts:
        call decimal
        ld hl,(at)
        push hl
        ld hl,digits
        call print
        ld hl,t_parts
        call print
        pop hl
        ld (at),hl                      ; (the next one over it)
        ret

; HL -> text ending 0 (13: a new line), printed in attr from at (E x, D row).
; ASCII 32-95, small letters as capitals
print:  ld a,(hl)
        or a
        ret z
        inc hl
        cp 13
        jr nz,.ch
        ld a,(at+1)
        inc a
        ld (at+1),a
        xor a
        ld (at),a
        jr print
.ch:    push hl
        cp "a"
        jr c,.up
        sub 32
.up:    sub 32
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,font8
        add hl,de
        ex de,hl                        ; DE -> its 8 rows
        ld hl,(at)                      ; L column, H row
        ld a,h
        and $18
        or high SCR
        ld b,a
        ld a,h
        rrca
        rrca
        rrca
        and $E0
        or l
        ld c,a                          ; BC -> the screen
        push bc
        ld l,c
        ld h,b
        ld b,8
.r:     ld a,(de)
        ld (hl),a
        inc de
        inc h
        djnz .r
        pop hl
        ld a,h                          ; its colour
        rrca
        rrca
        rrca
        and 3
        or high SCR_ATTR
        ld h,a
        ld a,(attr)
        ld (hl),a
        ld hl,at
        inc (hl)
        pop hl
        jr print

; NextReg A -> A
read_nextreg:
        ld bc,$243B
        out (c),a
        inc b
        in a,(c)
        ret

t_title:        db "Z-POLICE: THE PI'S LOG", 13, 13
                db "LOOKING FOR THE PI...", 13, 0
t_found:        db "FOUND. READING ITS LOG...", 13, 13, 0
t_parts:        db " PARTS OF 256 BYTES", 0
t_saved_d:      db 13, 13, "SAVED: D:/PIACCEL.LOG", 13, 0
t_saved:        db 13, 13, "SAVED: PIACCEL.LOG, IN THE", 13, "ROOT OF THIS SD CARD", 13, 0
t_no_times:     db 13, 13, "SAVED. TO COMPARE BOTH WAYS:", 13, "IN THE GAME: KEY 9, D, 9,", 13
                db "PLAY 30 SECONDS, THEN 9, D.", 13, 0
t_no_pi:        db 13, "NO ANSWER FROM THE PI.", 13
                db "IS IT ON, AND HAS IT BOOTED", 13, "(30 SECONDS)?", 13, 0
t_no_gather:    db 13, "THE PI ANSWERED, BUT DIDN'T", 13, "GATHER ITS LOG.", 13, 0
t_no_file:      db 13, "PIACCEL.LOG CAN'T BE MADE", 13, "ON THE SD CARD.", 13, 0
t_no_write:     db 13, 13, "THE SD CARD WON'T TAKE IT:", 13, "FULL?", 13, 0
t_lost:         db 13, 13, "THE PI STOPPED ANSWERING:", 13, "PIACCEL.LOG IS CUT SHORT.", 13, 0
t_key:          db 13, "PRESS A KEY TO RESET.", 0

t_results:      dw t_saved_d, t_saved, t_no_times, t_no_pi, t_no_gather, t_no_file, t_no_write, t_lost
        ASSERT $ - t_results == 2*(PLOG_LOST+1)

at:             dw 0                    ; column, row
attr:           db WHITE

        INCLUDE "pi_getlog.asm"
        INCLUDE "pi_uart.asm"
        INCLUDE "file_handler.asm"
        INCLUDE "tables_font.inc"
                ds 256
stack:
        ASSERT $ < $C000

        SAVENEX OPEN "getlog.nex", start, stack
        SAVENEX CORE 3,0,0
        SAVENEX CFG 0
        SAVENEX AUTO
        SAVENEX CLOSE
