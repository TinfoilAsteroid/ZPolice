;==============================================================================
; Z-POLICE - the Pi's UART: AlpineNext's shell spoken to (pi_deploy.asm, in the
; game, and getlog.asm, the program that fetches the Pi's log).  Needs
; read_nextreg (A = the register -> A).  Waits are counted in polls of the UART,
; interrupts off: PD_POLLS a millisecond at 28 MHz, roughly.
;==============================================================================
UART_TX         equ $133B           ; (R) status, (W) a byte out
UART_RX         equ $143B           ; (R) a byte in, (W) the prescaler
UART_SEL        equ $153B           ; bit 6: the Pi's UART; bit 4: bits 2-0 written
UART_FRAME      equ $163B           ; bit 7: reset; bits 4-3: 8 bits
PD_POLLS        equ 250             ; UART polls a millisecond (~110 T each)
PD_PROBE_MS     equ 60              ; each speed's answer

; The UART routed to the Pi (NextReg $A0 bits 4 and 5; B: more bits to set)
; and its speed found: each of AlpineNext's 8 (115200 to 2M baud) until the
; shell answers "echo ZP$((1+1))K" with ZP2K (the sum worked out, so its echo of
; the command isn't taken for the answer).  Carry: none did
pd_find:
        push bc
        ld a,$A0                        ; the Pi's UART on GPIO 14 / 15, the
        call read_nextreg               ; Pi's way round
        pop bc
        or b
        or %00110000
        and %11111110
        nextreg $A0,a
        xor a
        ld (pd_baud),a
.probe: ld hl,(pd_probe_hook)           ; (each speed shown, if asked:
        ld a,h                          ; pi_deploy.asm's start-up screen)
        or l
        call nz,.hook
        call pd_set_baud
        ld hl,pd_s_probe
        call pd_send_str
        ld hl,pd_t_probe
        ld de,PD_PROBE_MS
        call pd_wait
        ret nc
        ld a,(pd_baud)
        inc a
        ld (pd_baud),a
        cp 8
        jr nz,.probe
        scf
        ret
.hook:  jp (hl)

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

pd_s_probe:     db 3, 13, "echo ZP$((1+1))K", 13, 0
pd_t_probe:     db "ZP2K"
pd_baud:        db 0                ; the speed found (0-7)
pd_want:        dw 0                ; pd_wait's 4 characters,
pd_want2:       dw 0                ;   or either of two
pd_ms:          dw 0
pd_win:         ds 4                ; the last 4 bytes from the UART
pd_probe_hook:  dw 0                ; 0, or called before each speed is tried
digits:         ds 6                ; (decimal's)
