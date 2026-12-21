;==============================================================================
; Z-POLICE - the Pi accelerator's log fetched to the SD card: plog_fetch, for
; the game (key 9's menu, D: pi_logkey.asm; page PAGE_PIDEPLOY) and getlog.nex
; (getlog.asm).  Needs pi_uart.asm, and file_handler.asm in slot 7.
;
; It finds AlpineNext's shell on the Pi's UART, has it gather /ram/piaccel.log
; and what's running into one file, and reads that back 256 bytes at a time,
; each part with its length and checksum and asked for again if it's wrong.  Any
; answer fits the UART's 512-byte buffer, so none can be lost however slow the
; card, and interrupts may be on (the waits only get longer).  Saved as
; PIACCEL.LOG in the root of drive D:, or of the default drive if there's no D:.
;==============================================================================
GL_PART         equ 256             ; bytes a part (dd's bs)
GL_TRIES        equ 5
GL_ANSWER_MS    equ 3000
GL_GATHER_MS    equ 15000

PLOG_SAVED_D    equ 0               ; plog_fetch's answers: on drive D:
PLOG_SAVED      equ 1               ;   in the default drive's root (no D:)
PLOG_NO_TIMES   equ 2               ;   saved (either), but no A/B comparison in it
PLOG_NO_PI      equ 3               ;   no shell answered
PLOG_NO_GATHER  equ 4               ;   it did, but didn't gather the log
PLOG_NO_FILE    equ 5               ;   the file can't be made
PLOG_NO_WRITE   equ 6               ;   or written (the card's full?)
PLOG_LOST       equ 7               ;   the Pi stopped: the file is cut short

; B = more bits to set in NextReg $A0 (pd_find) -> A = PLOG_*.  Calls
; plog_shown, the includer's, with HL = the parts saved so far: 0 once the Pi is
; found, then after each
plog_fetch:
        call pd_find
        ld a,PLOG_NO_PI
        ret c
        ld hl,0
        ld (plog_part),hl
        call plog_shown
        ld hl,s_setup                   ; the log and what's running gathered
        call pd_send_str
        ld hl,k_ready
        ld de,k_no_times
        ld bc,GL_GATHER_MS
        call pd_wait2                   ; (A = 1: no comparison)
        ld (plog_bare),a
        ld a,PLOG_NO_GATHER
        ret c

        ld hl,n_drive_d                 ; the file: on D:, or here
        ld b,FA_OVERWRITE
        call fh_open
        ld a,PLOG_SAVED_D
        jr nc,.open
        ld hl,n_here
        ld b,FA_OVERWRITE
        call fh_open
        ld a,PLOG_NO_FILE
        jr c,.tidy
        ld a,PLOG_SAVED
.open:  ld (plog_as),a

.next:  ld a,GL_TRIES
        ld (plog_tries),a
.try:   call get_part
        jr nc,.got
        ld hl,s_break                   ; whatever it was doing: stopped
        call pd_send_str
        ld hl,0
        ld de,300
        call pd_wait
        ld hl,plog_tries
        dec (hl)
        jr nz,.try
        ld a,PLOG_LOST
        jr .bad
.got:   ld hl,(plog_len)
        ld a,h
        or l
        jr z,.done                      ; (nothing more)
        call save_part
        ld a,PLOG_NO_WRITE
        jr c,.bad
        ld hl,(plog_part)
        inc hl
        ld (plog_part),hl
        call plog_shown
        jr .next

.bad:   ld (plog_as),a                  ; closed, what came kept
        call .close
        jr .end
.done:  call .close
        ld a,PLOG_NO_WRITE
        jr c,.set
        ld a,(plog_bare)
        or a
        jr z,.end
        ld a,PLOG_NO_TIMES
.set:   ld (plog_as),a
.end:   ld a,(plog_as)
.tidy:  push af                         ; the Pi's copies deleted, its echo on
        ld hl,s_tidy
        call pd_send_str
        pop af
        ret
.close: ld a,(fh_handle)
        jp fh_close

; Part number (plog_part) asked for, into plog_buf, its length in plog_len; carry: no answer,
; or the wrong one.  The answer: ZP2=length,checksum:bytes
get_part:
        ld hl,s_get
        call pd_send_str
        ld hl,(plog_part)
        call decimal
        ld hl,digits
        call pd_send_str
        ld a,13
        call pd_tx
        ld hl,k_part
        ld de,GL_ANSWER_MS
        call pd_wait
        ret c
        ld c,","
        call get_number
        ret c
        ld (plog_len),hl
        ld de,GL_PART+1
        or a
        sbc hl,de
        ccf
        ret c                           ; (too long: garbled)
        ld c,":"
        call get_number
        ret c
        ld (plog_sum),hl
        ld bc,(plog_len)
        ld hl,plog_buf
        ld de,0                         ; the checksum: sum's (BSD): rotated
.b:     ld a,b                          ; right, the byte added
        or c
        jr z,.end
        call getc
        ret c
        ld (hl),a
        inc hl
        srl d
        rr e
        jr nc,.r
        set 7,d
.r:     add a,e
        ld e,a
        jr nc,.n
        inc d
.n:     dec bc
        jr .b
.end:   ld hl,(plog_sum)
        or a
        sbc hl,de
        ret z
        scf
        ret

; A decimal number up to the character C -> HL; carry: something else came
get_number:
        ld hl,0
.d:     call getc
        ret c
        cp c
        ret z
        cp " "
        jr z,.d
        sub "0"
        ret c
        cp 10
        ccf
        ret c
        add hl,hl                       ; x 10
        ld d,h
        ld e,l
        add hl,hl
        add hl,hl
        add hl,de
        add hl,a
        jr .d

; A byte from the UART -> A; carry: none for about a second.  Keeps BC, DE, HL
getc:   push bc
        push de
        ld de,0
.w:     call pd_rx                      ; (keeps DE)
        jr nz,.got
        dec de
        ld a,d
        or e
        jr nz,.w
        scf
        jr .x
.got:   ld a,(pd_win+3)
        or a
.x:     pop de
        pop bc
        ret

; The part in plog_buf written, its line ends (sent as 1s) as CR LF; carry: not
save_part:
        ld hl,plog_buf
        ld de,plog_out
        ld bc,(plog_len)
.b:     ld a,(hl)
        inc hl
        cp 1
        jr nz,.c
        ld a,13
        ld (de),a
        inc de
        ld a,10
.c:     ld (de),a
        inc de
        dec bc
        ld a,b
        or c
        jr nz,.b
        ex de,hl
        ld de,plog_out
        or a
        sbc hl,de
        push hl
        ld b,h
        ld c,l
        ex de,hl
        ld a,(fh_handle)
        call fh_write
        pop hl
        ret c
        or a
        sbc hl,bc
        ret z                           ; (all of it)
        scf                             ; the card's full
        ret

; HL -> digits: 5 characters, a 0 after them
decimal:
        ld de,digits
        ld bc,-10000
        call .d
        ld bc,-1000
        call .d
        ld bc,-100
        call .d
        ld bc,-10
        call .d
        ld a,l
        add a,"0"
        ld (de),a
        ret
.d:     ld a,"0"-1
.s:     inc a
        add hl,bc
        jr c,.s
        sbc hl,bc                       ; (carry clear: put back)
        ld (de),a
        inc de
        ret

; To the shell.  All that's printable and the line ends kept, the line ends as
; 1s (the terminal would turn them into two bytes); g: a part, its length and
; checksum (sum) before it.  ZP2=, ZP7G and ZP7E are never in the commands' own echo.
s_setup:        db "stty -echo", 13
                db "{ date; ls -l /ram; echo; echo RUNNING:; pgrep -l piaccel || echo NOTHING: THE PI PROGRAM IS NOT RUNNING; echo; "
                db "cat /ram/piaccel.log; echo; cat /ram/zpgame 2>/dev/null; } 2>&1 | tr -c '\\n -~' '?' | tr '\\n' '\\001' > /ram/zplog", 13
                db "g() { dd if=/ram/zplog bs=256 skip=$1 count=1 2>/dev/null > /ram/zpc; "
                db "set -- $(wc -c < /ram/zpc) $(sum < /ram/zpc); "
                db "printf 'ZP%d=%s,%s:' 2 $1 $2; cat /ram/zpc; }", 13
                db "if grep -q 'maths: [0-9]' /ram/zplog; then echo ZP$((3+4))G; else "
                db "printf 'NO COMPARISON (PI MATHS) YET. IN THE GAME: KEY 9, D, 9, PLAY 30 SECONDS, THEN 9, D\\001' "
                db ">> /ram/zplog; echo ZP$((3+4))E; fi", 13, 0
s_get:          db "g ", 0
s_break:        db 3, 13, 0
s_tidy:         db "rm -f /ram/zplog /ram/zpc /ram/zpgame; stty echo", 13, 0
k_ready:        db "ZP7G"
k_no_times:     db "ZP7E"
k_part:         db "ZP2="


n_drive_d:      db "D:/PIACCEL.LOG", 0
n_here:         db "/PIACCEL.LOG", 0

plog_as:        db 0                    ; PLOG_*
plog_bare:      db 0                    ; 1: no comparison in the log
plog_part:      dw 0
plog_tries:     db 0
plog_len:       dw 0
plog_sum:       dw 0
digits:         ds 6
plog_buf:       ds GL_PART
plog_out:       ds GL_PART*2
