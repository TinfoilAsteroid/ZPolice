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
        ld b,%00000010                  ; (the debug slave on, too)
        call pd_find                    ; (pi_uart.asm)
        jr c,.out                       ; no Pi
        ld a,PD_FAILED
        ld (pd_state),a
        ld hl,pd_s_noecho
        call pd_send_str
        ld hl,0
        ld de,100
        call pd_wait                    ; (its prompt drained)
        ld hl,pd_f_ver                  ; this version there already?
        call pd_send_file
        jr c,.out
        ld hl,pd_t_have
        ld de,pd_t_need
        ld bc,2000
        call pd_wait2
        jr c,.out
        or a
        jr z,.start                     ; ZP8H: there already
        ld hl,pd_f_up                   ; ZP9N: sent
        call pd_send_file
        jr c,.out
.start: ld hl,pd_s_start
        call pd_send_str
        ld hl,pd_t_run
        ld de,3000
        call pd_wait
        jr c,.out
        ld a,PD_STARTED
        ld (pd_state),a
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
        jr .occ
.run:   ld a,PD_RUNNING
        ld (pd_state),a
.occ:   nextreg OCC_MMU,PAGE_OCC0
.out:   xor a
        out ($FE),a                     ; (the border back)
        ret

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
        ld hl,pd_tok
        ld de,PD_ACK_MS
        jp pd_wait

pd_s_noecho:    db "stty -echo", 13, 0
pd_s_start:     db "pkill -x piaccel; nohup /ram/piaccel --quiet > /ram/piaccel.log 2>&1 &", 13
                db "sleep 1; pgrep -x piaccel > /dev/null && echo ZP$((3+5))R", 13, 0
pd_t_have:      db "ZP8H"
pd_t_need:      db "ZP9N"
pd_t_run:       db "ZP8R"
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
