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
; pd_state says how far it got (PD_*).  Waits are counted in polls of the
; UART (interrupts are off): PD_POLLS a millisecond at 28 MHz, roughly.
;==============================================================================
UART_TX         equ $133B           ; (R) status, (W) a byte out
UART_RX         equ $143B           ; (R) a byte in, (W) the prescaler
UART_SEL        equ $153B           ; bit 6: the Pi's UART; bit 4: bits 2-0 written
UART_FRAME      equ $163B           ; bit 7: reset; bits 4-3: 8 bits
PD_POLLS        equ 250             ; UART polls a millisecond (~110 T each)
PD_PROBE_MS     equ 60              ; each speed's answer
PD_ACK_MS       equ 5000            ; each chunk's, the check's
PD_PRESENT_MS   equ 3000            ; the program marking the mailbox
PD_BUF          equ 512

PD_NOT_TRIED    equ 0               ; pd_state:
PD_NO_PI        equ 1               ;   no shell answered
PD_FAILED       equ 2               ;   it answered, but sending or starting failed
PD_STARTED      equ 3               ;   started, but no handshake
PD_RUNNING      equ 4               ;   running: it marked the mailbox

pi_deploy:
        ld a,(pd_enable)
        or a
        ret z                           ; (the tests' build: only when asked)
        nextreg CODE_MMU,PAGE_FILE      ; (fh_*)
        ld a,PD_NO_PI
        ld (pd_state),a
        ld a,$A0                        ; the Pi's UART on GPIO 14 / 15, the
        call read_nextreg               ; Pi's way round; the debug slave on
        or %00110010
        and %11111110
        nextreg $A0,a
        xor a
        ld (pd_baud),a
.probe: call pd_set_baud
        ld hl,pd_s_probe
        call pd_send_str
        ld hl,pd_t_probe
        ld de,PD_PROBE_MS
        call pd_wait
        jr nc,.found
        ld a,(pd_baud)
        inc a
        ld (pd_baud),a
        cp 8
        jr nz,.probe
        jr .out                         ; no Pi
.found: ld a,PD_FAILED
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

; The speed pd_baud (0-7: 115200 ... 2M baud) set for the Pi's UART, from
; the video timing's system clock (NextReg $11), the FIFOs emptied
pd_set_baud:
        ld a,$11
        call read_nextreg
        and 7
        add a,a
        add a,a
        add a,a
        ld hl,pd_baud
        add a,(hl)
        add a,a
        ld hl,pd_presc
        add hl,a
        ld e,(hl)
        inc hl
        ld d,(hl)                       ; DE = the prescaler (< 16384)
        ld bc,UART_SEL
        ld a,%01010000                  ; the Pi's UART, its bits 16-14: 0
        out (c),a
        ld bc,UART_RX
        ld a,e                          ; bits 13-7
        rla
        ld a,d
        rla
        or $80
        out (c),a
        ld a,e                          ; bits 6-0
        and $7F
        out (c),a
        ld bc,UART_FRAME
        ld a,$80|$18                    ; reset, 8 bits, no parity, 1 stop
        out (c),a
        ld a,$18
        out (c),a
        ld hl,0
        ld (pd_win),hl
        ld (pd_win+2),hl
        ret

; A byte from the UART, if one: into the window (the last 4 bytes), NZ; Z:
; none.  Keeps HL and DE.
pd_rx:  ld bc,UART_TX
        in a,(c)
        rra
        jr nc,.none                     ; (bit 0: bytes waiting)
        inc b                           ; ($143B)
        in a,(c)
        push hl
        push de
        ld hl,pd_win+1
        ld de,pd_win
        ld bc,3
        ldir
        ld (pd_win+3),a
        pop de
        pop hl
        or 1
        ret
.none:  xor a
        ret

; A out to the UART (the Rx kept emptied while the Tx is full).  Keeps HL, DE.
pd_tx:  push af
.w:     ld bc,UART_TX
        in a,(c)
        bit 1,a
        jr z,.go
        call pd_rx
        jr .w
.go:    pop af
        out (c),a
        ret

; HL -> a string ending 0, sent
pd_send_str:
        ld a,(hl)
        or a
        ret z
        call pd_tx
        inc hl
        jr pd_send_str

; HL -> the 4 characters to wait for (0: none, just the time), DE = ms:
; carry clear when they came back (the window then cleared), set when the
; time ran out.  pd_wait2: HL or DE, BC = ms; A = 0 HL's, 1 DE's.
pd_wait:
        ld (pd_want),hl
        ld hl,0
        ld (pd_want2),hl
        ld (pd_ms),de
        jr pd_wt
pd_wait2:
        ld (pd_want),hl
        ld (pd_want2),de
        ld (pd_ms),bc
pd_wt:
.ms:    ld hl,PD_POLLS
.lp:    push hl
        call pd_rx
        jr z,.no
        call pd_match
        jr nc,.got
.no:    pop hl
        dec hl
        ld a,h
        or l
        jr nz,.lp
        ld hl,(pd_ms)
        dec hl
        ld (pd_ms),hl
        ld a,h
        or l
        jr nz,.ms
        scf
        ret
.got:   pop hl
        ld hl,0
        ld (pd_win),hl
        ld (pd_win+2),hl
        ret                             ; (carry clear, A its index)

; The window against pd_want, then pd_want2: carry clear and A = 0 or 1 when
; one matches
pd_match:
        ld hl,(pd_want)
        call .cmp
        ld a,0
        ret nc
        ld hl,(pd_want2)
        call .cmp
        ld a,1
        ret
.cmp:   ld a,h
        or l
        scf
        ret z                           ; (none)
        ld de,pd_win
        ld b,4
.c:     ld a,(de)
        cp (hl)
        scf
        ret nz
        inc hl
        inc de
        djnz .c
        or a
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

; The prescalers: the system clock of each video timing (NextReg $11 bits 2-0)
; / each of AlpineNext's speeds
        MACRO PD_SPEEDS clk
        dw (clk)/115200, (clk)/230400, (clk)/460800, (clk)/576000
        dw (clk)/921600, (clk)/1152000, (clk)/1500000, (clk)/2000000
        ENDM
pd_presc:
        PD_SPEEDS 28000000
        PD_SPEEDS 28571429
        PD_SPEEDS 29464286
        PD_SPEEDS 30000000
        PD_SPEEDS 31000000
        PD_SPEEDS 32000000
        PD_SPEEDS 33000000
        PD_SPEEDS 27000000
        ASSERT 33000000/115200 < 16384

pd_s_probe:     db 3, 13, "echo ZP$((1+1))K", 13, 0
pd_s_noecho:    db "stty -echo", 13, 0
pd_s_start:     db "pkill -x piaccel; nohup /ram/piaccel --quiet > /ram/piaccel.log 2>&1 &", 13
                db "sleep 1; pgrep -x piaccel > /dev/null && echo ZP$((3+5))R", 13, 0
pd_t_probe:     db "ZP2K"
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
pd_baud:        db 0                ; the speed found (0-7)
pd_want:        dw 0                ; pd_wait's 4 characters,
pd_want2:       dw 0                ;   or either of two
pd_ms:          dw 0
pd_win:         ds 4                ; the last 4 bytes from the UART
pd_tok:         ds 4                ; a file's wait
pd_mk:          db 0                ; its characters still to come
pd_fh:          db 0
pd_flash:       db 0
pd_buf:         ds PD_BUF
