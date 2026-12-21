;==============================================================================
; Z-POLICE - the Pi accelerator: the figures, particles and rounds packed for
; the Pi (PI_ACCEL; with pi_deploy.asm in page PAGE_PIDEPLOY, slot 6)
;
; pi_figs (piaccel.asm) calls it once the game logic has moved everything, the
; mailbox in slot 2: only what's there to draw, within the draw distance, and
; only what drawing needs, from PIMB_FIGS (its layout: PIF_*, piaccel.asm).
; The figures go in the order zombie_cell and human_cell draw a cell's: the
; monsters from the last record to the first, then the humans from the first.
;==============================================================================
pi_pack:
        xor a
        ld (pp_n),a
        ld a,(view_r)                   ; a figure's cell within view_r of the
        ld c,a                          ; camera's: cell - c + r <= 2r
        ld a,(cx)
        sub c
        ld (.mx+1),a
        ld (.hx+1),a
        ld a,(cz)
        sub c
        ld (.mz+1),a
        ld (.hz+1),a
        ld a,c
        add a,a
        inc a
        ld c,a                          ; C = 2r + 1
        ld de,PI_MB+PIMB_FIGS+PIF_RECS
        ld ix,zombies+(NMON-1)*ZREC
        ld b,NMON
.mon:   bit 0,(ix+10)                   ; active?
        jp z,.mn
        ld a,(ix+1)
.mx:    sub 0                           ; (patched)
        cp c
        jp nc,.mn
        ld a,(ix+3)
.mz:    sub 0                           ; (patched)
        cp c
        jp nc,.mn
        ld a,(devil_gfx)                ; the devil's graphics over the other
        or a                            ; monsters': it and the zombies drawn
        ld a,(ix+15)                    ; (zombie_draw, devil_draw); else all
        jr z,.nodev                     ; but it
        cp ZT_DEVIL
        jr z,.ok
        cp ZT_GHOUL
        jr c,.ok
        jp .mn
.nodev: cp ZT_DEVIL
        jp z,.mn
.ok:    ld l,a
        ld a,b                          ; its record
        dec a
        ld (de),a
        inc de
        ld a,l                          ; type
        ld (de),a
        inc de
        cp ZT_GHOST
        ld a,0
        jr c,.col                       ; (its own colours)
        call pp_fade
.col:   ld (de),a
        inc de
        push bc
        push ix
        pop hl
        DUP 6                           ; x, z, heading, walk frame
        ldi
        EDUP
        inc hl                          ; +7: standing still
        ldi
        ld a,(ix+15)                    ; the feet's height: a flier's; the
        cp ZT_GHOST                     ; rest walk on the ground
        jr c,.gnd
        ld bc,21-8
        add hl,bc
        ldi
        ldi
        DUP 4                           ; its velocity, x and z
        ldi
        EDUP
        jr .md
.gnd:   xor a
        ld (de),a
        inc de
        ld (de),a
        add de,5
.md:    pop bc
        ld hl,pp_n
        inc (hl)
.mn:    push de
        ld de,-ZREC
        add ix,de
        pop de
        dec b
        jp nz,.mon

        ld ix,humans
        ld b,0                          ; (its number)
.hum:   ld a,(ix+6)
        cp HS_WAIT
        jr nz,.hn
        ld a,(ix+1)
.hx:    sub 0                           ; (patched)
        cp c
        jr nc,.hn
        ld a,(ix+3)
.hz:    sub 0                           ; (patched)
        cp c
        jr nc,.hn
        ld a,b
        or $80
        ld (de),a
        inc de
        ld a,PIF_HUMAN
        ld (de),a
        inc de
        xor a
        ld (de),a
        inc de
        push bc
        push ix
        pop hl
        DUP 4                           ; x, z
        ldi
        EDUP
        ld a,(ix+13)                    ; how it's drawn (standing, waving,
        ld (de),a                       ; or running its way)
        inc de
        inc de
        inc de
        ldi                             ; +4, 5: its feet
        ldi
        add de,4
        pop bc
        ld a,(pp_n)
        inc a
        ld (pp_n),a
.hn:    push de
        ld de,HREC
        add ix,de
        pop de
        inc b
        ld a,b
        cp HUMAN_MAX
        jr nz,.hum
        ld a,(pp_n)
        ld (PI_MB+PIMB_FIGS+PIF_NFIG),a

        ; the particles: x, y, z, colour
        xor a
        ld (pp_n),a
        ld hl,particles
        ld a,(part_n)                   ; (none alive past them)
        or a
        jr z,.pend
        ld b,a
.part:  ld a,(hl)
        or a
        jr z,.pn
        push hl
        dec a                           ; its colour: at age 1, then 4 entries
        add a,a                         ; on each age
        add a,a
        push bc
        inc hl
        DUP 6
        ldi
        EDUP
        pop bc
        inc hl                          ; (+7..9 its velocity)
        inc hl
        inc hl
        add a,(hl)
        ld (de),a
        inc de
        ld hl,pp_n
        inc (hl)
        pop hl
.pn:    ld a,PREC
        add hl,a
        djnz .part
.pend:  ld a,(pp_n)
        ld (PI_MB+PIMB_FIGS+PIF_NPART),a

        ; the rounds and the laser beam
        xor a
        ld (pp_n),a
        ld ix,bullets
        ld b,NBULLETS+1
.rnd:   ld a,(ix+B_STATE)
        or a
        jr z,.rn
        ld h,PIR_ROCKET
        ld a,(ix+B_KIND)
        cp BK_ROCKET
        jr z,.kind
        cp BK_MISSILE
        jr z,.kind
        inc h
        cp BK_BOMB
        jr z,.kind
        inc h
        cp BK_FIREBALL
        jr z,.kind
        ld h,PIR_LINE
.kind:  ld a,h
        ld (de),a
        inc de
        ld a,(ix+B_STATE)               ; (a line's colour: 3 the laser)
        cp 3
        ld a,BULLET_COL
        jr nz,.rc
        ld a,LASER_COL
.rc:    ld (de),a
        inc de
        push bc
        ld a,h
        push ix
        pop hl
        inc hl
        DUP 6                           ; where it is
        ldi
        EDUP
        or a                            ; then its way (sin, cos, slope),
        jr nz,.way
        ld bc,B_PX-B_SIN                ; or a line's start
        add hl,bc
.way:   DUP 6
        ldi
        EDUP
        pop bc
        ld hl,pp_n
        inc (hl)
.rn:    push de
        ld de,BREC
        add ix,de
        pop de
        djnz .rnd
        ld a,(pp_n)
        ld (PI_MB+PIMB_FIGS+PIF_NRND),a
        ld a,(zanim)
        ld (PI_MB+PIMB_FIGS+PIF_ZANIM),a
        ld a,(hanim)
        ld (PI_MB+PIMB_FIGS+PIF_HANIM),a
        ex de,hl                        ; the block's bytes
        ld de,-(PI_MB+PIMB_FIGS)
        add hl,de
        ld (PI_MB+PIMB_FIGS_LEN),hl
        ret
        ASSERT PIR_LINE == 0 && PIR_BOMB == PIR_ROCKET+1 && PIR_FIREBALL == PIR_BOMB+1
        ASSERT B_COS == B_SIN+2 && B_SLOPE == B_COS+2 && B_SIN == B_X+6 && B_X == 1
        ASSERT PIF_SIZE == 16 && PIF_PSIZE == 7 && PIF_RSIZE == 14

; A flying monster IX's colour: 0 its own; dying, its fade's (zombie_draw)
pp_fade:
        ld a,(ix+16)
        cp GM_DYING
        ld a,0
        ret nz
        ld a,(ix+15)
        cp ZT_BANSHEE
        ld hl,bfade
        jr z,.f
        cp ZT_DEVIL                     ; (the devil: devil_draw's own)
        ld a,0
        ret z
        ld hl,gfade
.f:     ld a,(ix+17)
        dec a
        add hl,a
        ld a,(hl)
        ret

pp_n:   db 0                            ; records so far
