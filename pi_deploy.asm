;==============================================================================
; Z-POLICE - the Pi accelerator's program sent to the Pi and started (PI_ACCEL;
; 8K page PAGE_PIDEPLOY in slot 6, PAGE_FILE in slot 7; at start-up, after
; pi_init, interrupts still off: docs/PI_HOWTO.md)
;
; The Pi on the accelerator header runs AlpineNext, whose shell listens on the
; Pi's UART.  The program (pi/c, cross-compiled by tools/pi_build.py) is in
; ZPDATA as the shell lines that write it to /ram/piaccel:
;   1. the UART routed to the Pi (NextReg $A0 bits 4 and 5) and its speed
;      found: each of AlpineNext's 8 (115200 to 2M baud) until the shell
;      answers "echo ZP$((1+1))K" with ZP2K (the sum worked out, so the shell's
;      echo of the command isn't taken for the answer).  None: no Pi, the
;      game goes on as before (the Z80 draws);
;   2. stty -echo, then PIVER.ZPD: is this version in /ram already (ZP8H) or
;      not (ZP9N);
;   3. if not, PIUP.ZPD streamed: base64 in chunks, a 0x01 byte in it marking
;      the 4 characters to wait for (each chunk's ZP5A, the md5 check's ZP6V:
;      the border changes colour with each, as progress);
;   4. piaccel started in the background (an older one stopped first), pgrep
;      confirming it runs (ZP8R);
;   5. the handshake: the mailbox's Present byte (pi_init cleared it) set by
;      the program within PD_PRESENT_MS.
; pd_state says how far it got (PD_*).  The UART itself: pi_uart.asm.
;==============================================================================
PD_ACK_MS       equ 5000            ; each chunk's, the check's
PD_PRESENT_MS   equ 3000            ; the program marking the mailbox
PD_BUF          equ 512

PD_NOT_TRIED    equ 0               ; pd_state:
PD_NO_PI        equ 1               ;   no shell answered
PD_FAILED       equ 2               ;   it answered, but sending or starting failed
PD_STARTED      equ 3               ;   started, but no handshake
PD_RUNNING      equ 4               ;   running: it marked the mailbox

; Each level's start: tried again if there was no Pi, or it failed (it takes 20
; to 30 seconds to boot: the game may have started first).  No Pi: 0.8 s
pi_deploy_again:
        ld a,(pd_state)
        cp PD_STARTED
        ret nc
        call pi_present
        ret nz                          ; (started some other way)
pi_deploy:
        ld a,(pd_enable)
        or a
        ret z                           ; (the tests' build: only when asked)
        nextreg CODE_MMU,PAGE_FILE      ; (fh_*)
        ld a,PD_NO_PI
        ld (pd_state),a
        ld hl,pd_m_look
        call pd_say
        ld hl,pd_baud_shown             ; (each speed on the screen)
        ld a,(pd_show)
        or a
        jr nz,.hk
        ld h,a
        ld l,a
.hk:    ld (pd_probe_hook),hl
        ld b,%00000010                  ; (the debug slave on, too)
        call pd_find                    ; (pi_uart.asm)
        ld hl,0
        ld (pd_probe_hook),hl
        ld hl,pd_m_none
        jp c,.bad                       ; no Pi
        call pd_baud_text
        ld hl,pd_m_found
        call pd_say_ok
        ld a,PD_FAILED
        ld (pd_state),a
        ld hl,pd_s_noecho
        call pd_send_str
        ld hl,0
        ld de,100
        call pd_wait                    ; (its prompt drained)
        ld hl,pd_m_ready                ; the shell ready for the upload:
        call pd_say                     ; /ram there and writable, the
        ld hl,pd_s_ready                ; tools the upload and start use
        call pd_send_str
        ld hl,pd_t_ready
        ld de,pd_t_unready
        ld bc,PD_READY_MS
        call pd_wait2
        ld hl,pd_m_ready_no
        jp c,.bad                       ; no answer
        or a
        ld hl,pd_m_ready_bad
        jp nz,.bad                      ; ZP6F: something missing
        ld hl,pd_m_ready_ok
        call pd_say_ok
        ld hl,pd_m_ver
        call pd_say
        ld hl,pd_f_ver                  ; this version there already?
        call pd_send_file
        ld hl,pd_m_file
        jp c,.bad
        ld hl,pd_t_have
        ld de,pd_t_need
        ld bc,2000
        call pd_wait2
        ld hl,pd_m_ver_no
        jp c,.bad
        or a
        jr z,.have                      ; ZP8H: there already
        ld hl,0                         ; ZP9N: sent
        ld (pd_parts),hl
        ld hl,pd_m_send
        call pd_say
        ld hl,pd_f_up
        call pd_send_file
        jr nc,.sent
        ld hl,pd_m_send_no
        ld a,(pd_tok+3)
        cp "V"
        jr nz,.bad
        ld hl,pd_m_md5_no
        jr .bad
.sent:  ld hl,pd_m_sent
        jr .ok
.have:  ld hl,pd_m_have
.ok:    call pd_say_ok
        ld hl,pd_m_start
        call pd_say
        ld hl,pd_s_start
        call pd_send_str
        ld hl,pd_t_run
        ld de,3000
        call pd_wait
        ld hl,pd_m_start_no
        jr c,.bad
        ld a,PD_STARTED
        ld (pd_state),a
        ld hl,pd_m_hand
        call pd_say
        nextreg OCC_MMU,PAGE_PIACCEL    ; the handshake: the mailbox marked
        ld de,PD_PRESENT_MS
.pres:  ld a,(PI_MB+PIMB_PRESENT)
        cp PI_PRESENT_MARK
        jr z,.run
        cp PI_FILL_MARK
        jr z,.run
        cp PI_DOTS_MARK
        jr z,.run
        push de
        ld hl,0
        ld de,1
        call pd_wait                    ; (a millisecond)
        pop de
        dec de
        ld a,d
        or e
        jr nz,.pres
        nextreg OCC_MMU,PAGE_OCC0
        ld hl,pd_m_hand_no
        jr .bad
.run:   ld a,PD_RUNNING
        ld (pd_state),a
        nextreg OCC_MMU,PAGE_OCC0
        ld hl,pd_m_run
        call pd_say_ok
        jr .out
.bad:   call pd_say_bad
.out:   xor a
        out ($FE),a                     ; (the border back)
        ret

;------------------------------------------------------------------------------
; The start-up screen: each stage of pi_deploy on the ULA screen as it starts,
; so a hang or crash shows where (start, zpolice.asm: pd_boot_show before
; pi_init, pi_deploy_boot after).  At each level's start, and from key 9's
; menu, pi_deploy says nothing (pd_show 0).
;------------------------------------------------------------------------------
PD_ROW0         equ 2               ; the first stage's row
PD_ROWS         equ 20              ; then back to PD_ROW0
PD_READY_MS     equ 2000
PD_SHOWN_MS     equ 1500            ; the last stage left to read
PD_WHITE        equ %01000111       ; (bright, on black: the default ULA
PD_GREEN        equ %01000100       ;  palette, ula_palette not yet set)
PD_RED          equ %01000010
PD_YELLOW       equ %01000110

; The ULA screen cleared (black), the title, and the first stage: the Pi's
; debug interface switched on (pi_init, next)
pd_boot_show:
        ld a,(pd_enable)
        or a
        ret z
        nextreg ULA_MMU,PAGE_ULA0
        ld hl,ULA_BMP
        ld de,ULA_BMP+1
        ld bc,6143
        ld (hl),0
        ldir
        ld hl,ULA_ATTR
        ld de,ULA_ATTR+1
        ld bc,767
        ld (hl),PD_WHITE
        ldir
        ld a,1
        ld (pd_show),a
        ld de,0<<8 | 0
        ld c,PD_YELLOW
        ld hl,pd_m_title
        call menu_print                 ; (text.asm)
        ld a,PD_ROW0
        ld (pd_row),a
        ld hl,pd_m_iface
        jp pd_say

; pi_deploy with its stages shown, the last left PD_SHOWN_MS to read
pi_deploy_boot:
        ld a,(pd_show)
        or a
        ret z
        ld hl,pd_m_iface_ok
        call pd_say_ok
        call pi_deploy
        ld hl,pd_m_game
        call pd_say
        ld hl,0
        ld de,PD_SHOWN_MS
        call pd_wait
        xor a
        ld (pd_show),a
        ret

; HL -> a stage's text: on the next row, white (pd_say), or the stage's
; result, over its row: pd_say_ok green, pd_say_bad red (pd_line: C's).  Nothing
; unless pd_show.  Keep nothing.
pd_say: ld c,PD_WHITE
        ld a,(pd_row)
        inc a
        cp PD_ROW0+PD_ROWS
        jr c,.r
        ld a,PD_ROW0
.r:     ld (pd_row),a
        jr pd_line
pd_say_ok:
        ld c,PD_GREEN
        jr pd_line
pd_say_bad:
        ld c,PD_RED
pd_line:
        ld a,(pd_show)
        or a
        ret z
        nextreg ULA_MMU,PAGE_ULA0       ; (where it always is, at start-up)
        ld a,(pd_row)
        ld d,a
        ld e,0
.ch:    ld a,(hl)
        or a
        jr z,.pad
        inc hl
        push hl
        push de
        push bc
        call menu_char                  ; (text.asm)
        pop bc
        pop de
        pop hl
        inc e
        jr .ch
.pad:   ld a,e                          ; the rest of the row blank
        cp 32
        ret nc
        ld a," "
        push de
        push bc
        call menu_char
        pop bc
        pop de
        inc e
        jr .pad

; pd_find's hook, before each speed: shown over the stage's row
pd_baud_shown:
        call pd_baud_text
        ld hl,pd_m_try
        ld c,PD_WHITE
        jr pd_line

; The speed pd_baud's digits into pd_m_try and pd_m_found
pd_baud_text:
        ld a,(pd_baud)
        ld l,a
        add a,a
        add a,a
        add a,a
        sub l                           ; (7 each)
        ld hl,pd_bauds
        add hl,a
        push hl
        ld de,pd_m_try+PD_TRY_AT
        ld bc,7
        ldir
        pop hl
        ld de,pd_m_found+PD_FOUND_AT
        ld bc,7
        ldir
        ret

; In the upload, before each wait: the part's number, or the md5 check
pd_part_shown:
        ld a,(pd_show)
        or a
        ret z
        ld a,(pd_tok+3)
        cp "V"
        ld hl,pd_m_md5
        jr z,.say
        ld hl,(pd_parts)
        inc hl
        ld (pd_parts),hl
        call decimal                    ; (pi_uart.asm)
        ld hl,digits
        ld de,pd_m_part+PD_PART_AT
        ld bc,5
        ldir
        ld hl,pd_m_part
        ld c,PD_WHITE
        jp pd_line
.say:   jp pd_say

pd_bauds:       db " 115200", " 230400", " 460800", " 576000"
                db " 921600", "1152000", "1500000", "2000000"
pd_m_title:     db "Z-POLICE: STARTING THE PI", 0
pd_m_iface:     db "PI INTERFACE ON (NEXTREG $A0)", 0
pd_m_iface_ok:  db "PI INTERFACE ON", 0
pd_m_look:      db "LOOKING FOR THE PI'S SHELL", 0
pd_m_try:       db "TRYING UART AT ", "0000000 BAUD", 0
PD_TRY_AT       equ 15
pd_m_found:     db "PI ANSWERED AT ", "0000000 BAUD", 0
PD_FOUND_AT     equ 15
pd_m_none:      db "NO PI ANSWERED: Z80 DRAWS", 0
pd_m_ready:     db "WAITING FOR PI READY", 0
pd_m_ready_ok:  db "PI READY", 0
pd_m_ready_no:  db "PI NOT READY: NO ANSWER", 0
pd_m_ready_bad: db "PI NOT READY: /RAM OR TOOLS", 0
pd_m_ver:       db "CHECKING THE PI PROGRAM", 0
pd_m_file:      db "CAN'T READ ZPDATA/PIVER/PIUP", 0
pd_m_ver_no:    db "NO ANSWER TO VERSION CHECK", 0
pd_m_have:      db "PI PROGRAM UP TO DATE", 0
pd_m_send:      db "SENDING THE PI PROGRAM", 0
pd_m_part:      db "SENDING: PART ", "00000", 0
PD_PART_AT      equ 14
pd_m_md5:       db "CHECKING WHAT ARRIVED (MD5)", 0
pd_m_sent:      db "PI PROGRAM SENT AND CHECKED", 0
pd_m_send_no:   db "SENDING FAILED: NO ANSWER", 0
pd_m_md5_no:    db "SENT, BUT THE CHECK FAILED", 0
pd_m_start:     db "LAUNCHING PIACCEL", 0
pd_m_start_no:  db "PIACCEL DIDN'T START", 0
pd_m_hand:      db "WAITING FOR THE PI HANDSHAKE", 0
pd_m_hand_no:   db "NO HANDSHAKE: Z80 DRAWS", 0
pd_m_run:       db "PI ACCELERATOR RUNNING", 0
pd_m_game:      db "STARTING THE GAME", 0
pd_show:        db 0                ; 1: stages shown (start-up only)
pd_row:         db 0
pd_parts:       dw 0                ; the upload's parts sent

; HL = a file's name: its bytes sent, each 0x01 and the 4 after it a wait
; for those 4 to come back (pd_put).  Carry: not opened, or a wait timed out.
pd_send_file:
        ld b,FA_READ
        call fh_open
        ret c
        ld (pd_fh),a
        xor a
        ld (pd_mk),a
.rd:    ld a,(pd_fh)
        ld hl,pd_buf
        ld bc,PD_BUF
        call fh_read
        jr c,.err
        ld a,b
        or c
        jr z,.eof
        ld hl,pd_buf
.by:    push bc
        ld a,(hl)
        push hl
        call pd_put
        pop hl
        pop bc
        jr c,.err
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,.by
        jr .rd
.eof:   ld a,(pd_fh)
        call fh_close
        or a
        ret
.err:   ld a,(pd_fh)
        call fh_close
        scf
        ret

; A byte of a file: sent, or a wait's mark (0x01) and its 4 characters, the
; wait done after the 4th (carry: timed out); the border shows each one
pd_put: ld e,a
        ld a,(pd_mk)
        or a
        jr nz,.tok
        ld a,e
        cp 1
        jr z,.mark
        call pd_tx
        or a
        ret
.mark:  ld a,4
        ld (pd_mk),a
        or a
        ret
.tok:   dec a
        ld (pd_mk),a
        ld c,a
        ld a,3
        sub c
        ld hl,pd_tok
        add hl,a
        ld (hl),e
        ld a,c
        or a
        ret nz                          ; (more to come)
        ld a,(pd_flash)
        inc a
        ld (pd_flash),a
        and 7
        out ($FE),a
        call pd_part_shown
        ld hl,pd_tok
        ld de,PD_ACK_MS
        jp pd_wait

pd_s_noecho:    db "stty -echo", 13, 0
pd_s_start:     db "pkill -x piaccel; nohup /ram/piaccel --quiet > /ram/piaccel.log 2>&1 &", 13
                db "sleep 1; pgrep -x piaccel > /dev/null && echo ZP$((3+5))R", 13, 0
pd_t_have:      db "ZP8H"
pd_t_need:      db "ZP9N"
pd_t_run:       db "ZP8R"
pd_s_ready:     db "[ -d /ram ] && [ -w /ram ] && command -v base64 >/dev/null && "
                db "command -v md5sum >/dev/null && command -v pgrep >/dev/null && "
                db "command -v pkill >/dev/null && command -v nohup >/dev/null && "
                db "echo ZP$((3+4))Y || echo ZP$((2+4))F", 13, 0
pd_t_ready:     db "ZP7Y"
pd_t_unready:   db "ZP6F"
pd_f_ver:       db "ZPDATA/PIVER.ZPD", 0
pd_f_up:        db "ZPDATA/PIUP.ZPD", 0

    IFDEF TEST_PI
pd_enable:      db 0                ; (tests/test_piaccel.py turns it on)
    ELSE
pd_enable:      db 1
    ENDIF
pd_state:       db PD_NOT_TRIED
pd_tok:         ds 4                ; a file's wait
pd_mk:          db 0                ; its characters still to come
pd_fh:          db 0
pd_flash:       db 0
pd_buf:         ds PD_BUF
