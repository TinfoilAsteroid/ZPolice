;==============================================================================
; Z-POLICE - HUD page (8K page PAGE_HUD, runs at $E000)
;
; ULA (Layer 1) code: panel set-up, FPS text, speed/altitude gauges and the
; city map with the flashing player marker.  Paged in by main_loop with
; nextreg CODE_MMU,PAGE_HUD.  Shared variables live in zpolice.asm.
;==============================================================================

; The gauges' labels on the panel: S (speed), A (altitude) and B (the
; booster's fuel, once fitted).  Comment this out to leave them off.
       ; DEFINE SHOW_GAUGE_LABELS
; The panel's dividers: the green rules across its top, the grey grooves
; between its sections and the green edge of the map.  Comment this out to
; leave them off.
        ; DEFINE SHOW_DIVIDER
; The panel's trim (panel_trim): its lines in TRIM_ATTR green and
; GROOVE_ATTR grey, the gauges' surrounds, the weapon slots' bracket, the
; grooves, the map's edge and the bottom rule.  Comment this out to leave
; them all off.
        ; DEFINE SHOW_TRIM

    IFDEF DRAW_FPS
; Print "nn FPS" at the top left of the ULA screen
fps_draw:
        ld a,(fps_value)
        cp 100
        jr c,.ok
        ld a,99
.ok:    ld c,0
.ten:   cp 10
        jr c,.unit
        sub 10
        inc c
        jr .ten
.unit:  push af                         ; units
        ld a,c
        or a
        jr nz,.t
        ld a,GLYPH_SPACE                ; no leading zero
.t:     ld e,0
        call print_glyph
        pop af
        ld e,1
        call print_glyph
        ld a,GLYPH_SPACE
        ld e,2
        call print_glyph
        ld a,GLYPH_F
        ld e,3
        call print_glyph
        ld a,GLYPH_P
        ld e,4
        call print_glyph
        ld a,GLYPH_S
        ld e,5
        jp print_glyph
    ENDIF

; A = glyph, E = character column on ULA row 0
print_glyph:
        ld d,high ULA_BMP               ; ULA row 0

; A = glyph, DE = ULA character cell address
print_glyph_at:
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld bc,font
        add hl,bc
        ld b,8
.l:     ld a,(hl)
        ld (de),a
        inc hl
        inc d                           ; next pixel line of the cell
        djnz .l
        ret

;------------------------------------------------------------------------------
; ULA (Layer 1) setup.  Rows 0-127: paper 0 is made transparent, so only the
; FPS text shows over the Layer 2 viewport.  Rows 128-191: opaque instrument
; panel with a green divider, gauge labels and the gauge tracks.
;------------------------------------------------------------------------------
; ULA palette: the panel colours and inks.  Set once at start-up (the menu
; uses them too).
ula_palette:
        nextreg $43,%00000000           ; edit ULA palette 1, auto-increment
        nextreg $40,C_YEL               ; ink 2
        nextreg $41,$FC                 ;   yellow
        nextreg $40,C_GROOVE            ; ink 5
        nextreg $41,$B6                 ;   light grey
        nextreg $40,C_TRIM              ; ink 1
        nextreg $41,$0C                 ;   dark green
        nextreg $40,3                   ; ink 3, ink 4
        nextreg $41,$E0                 ;   red
        nextreg $41,$1C                 ;   green
        nextreg $40,6                   ; ink 6, ink 7
        nextreg $41,$F4                 ;   amber
        nextreg $41,$FF                 ;   white
        nextreg $40,16                  ; paper 0..4
        nextreg $41,$E3                 ;   transparent (= NextReg $14)
        nextreg $41,$6D                 ;   panel (grey)
        nextreg $41,$00                 ;   empty gauge (black, opaque)
        nextreg $41,$E0                 ;   red
        nextreg $41,$1C                 ;   green
        nextreg $40,22                  ; paper 6
        nextreg $41,$F4                 ;   amber
        nextreg $40,24                  ; bright paper 0
        nextreg $41,$E3                 ;   transparent
        ret

ula_init:                               ; (the fills by DMA: layer2_cls.asm)
        call g_reset                    ; (the gauges all drawn again)
        ld hl,ULA_BMP
        ld bc,$1800
        xor a
        call dma_fill                   ; bitmap: all paper
        ld hl,ULA_ATTR
        ld bc,16*32
        ld a,%01000111                  ; viewport: bright, paper 0, ink 7
        call dma_fill
        ld hl,ULA_ATTR+16*32
        ld bc,8*32
        ld a,ATTR_PANEL                 ; panel
        call dma_fill
    IFDEF SHOW_DIVIDER
        ld hl,ULA_ATTR+16*32            ; divider: top pixel row of the panel
        ld b,32
.dv:    ld (hl),TRIM_ATTR
        inc hl
        djnz .dv
        ld hl,ULA_BMP+$1000             ; char row 16, pixel line 0
        ld b,32
.dl:    ld (hl),$FF
        inc hl
        djnz .dl
    ENDIF

    IFDEF SHOW_GAUGE_LABELS
        ld a,GLYPH_S                    ; gauge labels: S (speed) and
        ld de,ULA_ROW_LBL+SPD_GCOL      ; A (altitude | ground)
        call print_glyph_at
        ld a,GLYPH_A
        ld de,ULA_ROW_LBL+ALT_GCOL
        call print_glyph_at
    ENDIF
        ld a,(boost_fitted)             ; the booster's fuel, once fitted: B
        or a                            ; (SHOW_GAUGE_LABELS), and its cells
        jr z,.nb                        ; transparent too
    IFDEF SHOW_GAUGE_LABELS
        ld a,GLYPH_B
        ld de,ULA_ROW_LBL+BST_GCOL
        call print_glyph_at
    ENDIF
        ld hl,ULA_ATTR + 17*32 + BST_GCOL
        ld b,GAUGE_H/8
.gb:    ld (hl),0
        ld a,32
        add hl,a
        djnz .gb
.nb:
        ld hl,ULA_ATTR + 17*32 + SPD_GCOL  ; the gauges' cells: transparent,
        ld b,GAUGE_H/8                  ; showing the Layer 2 bars
.ga:    ld (hl),0
        ld a,ALT_GCOL-SPD_GCOL
        add hl,a
        ld (hl),0
        ld a,32-(ALT_GCOL-SPD_GCOL)
        add hl,a
        djnz .ga
    IFDEF SHOW_TRIM
        call panel_trim                 ; (after the labels: it edges them)
    ENDIF
        ld hl,wd_shown                  ; the weapon slots: all to draw
        ld b,4*WPN_SLOTS
.ws:    ld (hl),$FF
        inc hl
        djnz .ws
        ld a,$FF
        ld (int_shown),a                ; (drawn next frame)
        ld (led_shown),a                ; (and the LEDs: console_on has
        ld (alt_led_shown),a            ; just put back the layout's)
        ld (spd_led_shown),a
        ld (int_led_shown),a
        ld (hum_led_shown),a
        ld (wall_led_shown),a
        ld (en_led_shown),a
        ld (int_band),a                 ; (no beep for the level's start)
        ld hl,wl_shown                  ; the weapon LEDs and labels
        ld b,2*WPN_SLOTS
.wl:    ld (hl),a
        inc hl
        djnz .wl
        xor a
        ld (en_cnt),a                   ; no flashing
        ld (enemy_alert),a
        ld a,LED_SEC
        ld (flash_t),a
        call map_init
    IFDEF DRAW_FPS
        jp fps_draw                     ; initial " 0 FPS"
    ELSE
        ret
    ENDIF

;------------------------------------------------------------------------------
; The panel's trim, once a level (all in the ULA bitmap and attributes, so it
; costs nothing a frame): a second rule under the divider and one along the
; bottom; a surround for each gauge, its corners left out to round them; a
; bracket round the weapon slots, and grooves between the panel's sections.
;------------------------------------------------------------------------------
TRIM_ATTR       equ P_PANEL<<3 | C_TRIM ; the green of the divider
GROOVE_ATTR     equ P_PANEL<<3 | C_GROOVE
; bitmap address of character row R (in the bottom third), pixel line N
ULA_B3          equ ULA_BMP+$1000
        ASSERT MAP_COL == 24

panel_trim:
    IFDEF SHOW_DIVIDER
        ld hl,ULA_B3+$200               ; the rule: row 16, line 2
        call .rule
    ENDIF
        ld hl,ULA_B3+7*32+$700          ; the bottom: row 23, line 7
        call .rule
        ld hl,ULA_ATTR+23*32            ; (in the same green; the percentage
        ld b,MAP_COL                    ; colours its own: draw_integrity)
.ba:    ld (hl),TRIM_ATTR
        inc hl
        djnz .ba
        ld a,SPD_GCOL
        call gauge_trim
        ld a,ALT_GCOL
        call gauge_trim
        ld a,(boost_fitted)
        or a
        ld a,BST_GCOL
        call nz,gauge_trim
        ld hl,ULA_B3+$700+WPN_COL0      ; the weapon slots' bracket: its top,
        call .top
        ld hl,ULA_B3+(INT_ROW-16)*32+WPN_COL0   ; bottom (line 0 of INTEGRITY's
        call .top                       ; row, its glyphs' blank line)
        ld hl,ULA_ATTR+INT_ROW*32+WPN_COL0-1    ; (INTEGRITY: the same green)
        ld b,2*WPN_SLOTS+1
.it:    ld (hl),TRIM_ATTR
        inc hl
        djnz .it
        ld a,WPN_COL0-1                 ; and sides
        ld c,$01
        ld b,WPN_BAR+2
        ld e,TRIM_ATTR
        call .side
        ld a,WPN_COL0+2*WPN_SLOTS-1
        ld c,$80
        ld b,WPN_BAR+2
        ld e,TRIM_ATTR
        call .side
    IFDEF SHOW_DIVIDER
        ld a,8                          ; the grooves
        ld c,$18
        ld b,7
        ld e,GROOVE_ATTR
        call .side
        ld a,MAP_COL-2
        ld c,$18
        ld b,7
        ld e,GROOVE_ATTR
        call .side
        ld a,MAP_COL-1                  ; the map's edge
        ld c,$01
        ld b,7
        ld e,TRIM_ATTR
        jr .side
    ELSE
        ret
    ENDIF
.rule:  ld b,MAP_COL
.rl:    ld (hl),$FF
        inc hl
        djnz .rl
        ret
.top:   ld b,2*WPN_SLOTS-1
        jr .rl
.side:  ; column A, from row 17 down B rows: bits C on every line, ink E
        ld d,a
        push bc
        ld hl,ULA_ATTR+17*32
        add hl,a
.sa:    ld (hl),e
        ld a,32
        add hl,a
        djnz .sa
        pop bc
        ld a,d
        ld hl,ULA_B3+32
        add hl,a
.sr:    push hl
        ld d,8
.sl:    ld a,(hl)
        or c
        ld (hl),a
        inc h
        dec d
        jr nz,.sl
        pop hl
        ld a,32
        add hl,a
        djnz .sr
        ret

; A = a gauge's column: its surround, a pixel line each side of the cell
gauge_trim:
        ld c,a
        ld hl,ULA_B3+$700               ; above it: row 16, line 7
        add hl,a
        ld (hl),$FF
        ld hl,ULA_ROW_LBL               ; below it: the label's blank line
        add hl,a
        ld (hl),$FF
        ld hl,ULA_ATTR+GAUGE_LROW*32    ; (its label the same green)
        add hl,a
        ld (hl),TRIM_ATTR
        ld a,c
        dec a
        ld c,a                          ; C = the column on its left
        ld d,0
        ld b,GAUGE_H/8
        ld hl,ULA_B3+32
        ld a,c
        add hl,a
.row:   push bc
        ld b,8
        push hl
.ln:    ld a,(hl)                       ; the left cell's last pixel,
        or $01
        ld (hl),a
        inc l
        inc l
        ld a,(hl)                       ; the right cell's first
        or $80
        ld (hl),a
        dec l
        dec l
        inc h
        djnz .ln
        pop hl
        ld a,32
        add hl,a
        pop bc
        djnz .row
        ld hl,ULA_ATTR+17*32
        ld a,c
        add hl,a
        ld b,GAUGE_H/8
.at:    ld (hl),TRIM_ATTR
        inc l
        inc l
        ld (hl),TRIM_ATTR
        ld a,30
        add hl,a
        djnz .at
        ret

;------------------------------------------------------------------------------
; Weapon slots: a column for each, at columns WPN_COL0, +2, ... in the order
; wpn_order (as numbered on keys 1-5: 2 4 1 5 3).  From the top:
;   * row WPN_NUM_ROW: its slot number, yellow if selected; none if unused;
;   * rows WPN_ROW..: a bar 1 character wide and WPN_BAR high, its ammo one
;     digit a row in black, hundreds at the top (infinite ammo: INF).  Green;
;     red with no ammo left; black if unused.  An unused slot that was asked
;     for flashes amber / black (WFLASH frames each, 3 times);
;   * row WPN_LTR_ROW: the letter of its weapon (wpn_glyph), yellow if
;     selected.
; The selected slot also has a yellow line above and below the bar, in the
; number's and the letter's cells (a cell has one ink: in the bar's they
; would be black).  Checked every frame, redrawn only when it changes
; (wd_shown).
;------------------------------------------------------------------------------
WPN_ATTR_ON     equ C_OK<<3             ; paper green, ink black
WPN_ATTR_OUT    equ C_WARN<<3           ; paper red
WPN_ATTR_OFF    equ P_EMPTY<<3          ; paper black
WPN_ATTR_FLASH  equ C_AMBER<<3          ; paper amber
WPN_NUM_ATTR    equ P_PANEL<<3 | 7
WPN_SEL_ATTR    equ P_PANEL<<3 | C_YEL
WPN_BMP         equ ULA_BMP + (WPN_ROW/8)*$800 + (WPN_ROW&7)*32 + WPN_COL0
        ASSERT WPN_NUM_ROW/8 == WPN_LTR_ROW/8   ; the rows in one third
        ASSERT WPN_COL0 + 2*(WPN_SLOTS-1) < MAP_COL

draw_wpn:
        ld c,$FF                        ; the slot flashing amber this frame
        ld a,(wflash_t)
        or a
        jr z,.nf
        dec a                           ; phase (t-1)/WFLASH: odd = amber
        ld b,-1
.dv:    inc b
        sub WFLASH
        jr nc,.dv
        bit 0,b
        jr z,.nf
        ld a,(wflash_slot)
        ld c,a
.nf:    ld a,c
        ld (wd_flash),a
        ld hl,wflash_t                  ; count the flash down (ticks)
        ld a,(dt)
        ld c,a
        ld a,(hl)
        sub c
        jr nc,.ws
        xor a
.ws:    ld (hl),a
.go:    ld b,0                          ; box position, left to right
.lp:    push bc
        ld a,b
        add a,a
        ld (wd_col),a                   ; its column offset
        ld hl,wpn_order
        ld a,b
        add hl,a
        ld c,(hl)                       ; C = its slot (0 = the centre gun)
        ld a,c
        ld (wd_slot),a
        add a,a
        ld hl,wpn_slots+WPN_TYPE
        add hl,a
        ld a,(hl)
        ld (wd_type),a
        inc hl
        ld a,(hl)
        ld (wd_ammo),a
        ld e,WPN_ATTR_ON                ; what it shows
        ld a,(wd_type)
        or a
        jr z,.em
        ld a,(wd_ammo)
        or a
        jr nz,.pc
        ld e,WPN_ATTR_OUT               ; out of ammo
        jr .pc
.em:    ld e,WPN_ATTR_OFF               ; unused, amber while flashing
        ld a,(wd_flash)
        cp c
        jr nz,.pc
        ld e,WPN_ATTR_FLASH
.pc:    ld a,e
        ld (wd_attr),a
        ld a,(wpn_sel)
        sub c
        ld (wd_sel),a                   ; 0: selected
        ld a,b                          ; changed since it was drawn?
        add a,a
        add a,a
        ld hl,wd_shown
        add hl,a
        ld de,wd_type
        ld bc,4<<8
.cmp:   ld a,(de)
        cp (hl)
        jr z,.same
        ld (hl),a
        ld c,1
.same:  inc de
        inc hl
        djnz .cmp
        ld a,c
        or a
        call nz,wpn_draw
        pop bc
        inc b
        ld a,b
        cp WPN_SLOTS
        jr nz,.lp
        ret
        ASSERT wd_ammo == wd_type+1 && wd_attr == wd_type+2 && wd_sel == wd_type+3

; Draw the weapon slot in wd_type .. wd_sel, column offset wd_col
wpn_draw:
        ld a,(wd_col)                   ; the bar's cells
        ld hl,ULA_ATTR + WPN_ROW*32 + WPN_COL0
        add hl,a
        ld a,(wd_attr)
        ld e,a
        ld b,WPN_BAR
.at:    ld (hl),e
        ld a,32
        add hl,a
        djnz .at
        ld a,(wd_col)                   ; its number and letter: yellow if
        ld hl,ULA_ATTR + WPN_NUM_ROW*32 + WPN_COL0      ; selected
        add hl,a
        ld a,(wd_sel)
        or a
        ld a,WPN_NUM_ATTR
        jr nz,.na
        ld a,WPN_SEL_ATTR
.na:    ld (hl),a
        ld de,(WPN_LTR_ROW-WPN_NUM_ROW)*32
        add hl,de
        ld (hl),a
        ld a,(wd_type)                  ; the number: none if unused
        or a
        ld a,GLYPH_SPACE
        jr z,.ng
        ld a,(wd_slot)
        inc a                           ; (keys 1-5; digits are glyphs 0-9)
.ng:    ld de,-32
        call .cell
        call wpn_digits                 ; the bar's digits
        ld hl,wd_dig
        ld de,0
        ld b,WPN_BAR
.dg:    push bc
        push de
        push hl
        ld a,(hl)
        call .cell
        pop hl
        pop de
        pop bc
        inc hl
        ld a,32
        add de,a
        djnz .dg
        ld a,(wd_type)                  ; its weapon's letter
        ld hl,wpn_glyph
        add hl,a
        ld a,(hl)
        ld de,WPN_BAR*32
        call .cell
        ld a,(wd_sel)                   ; selected: lines above and below
        or a                            ; (the glyphs' blank lines)
        ret nz
        ld a,(wd_col)
        ld hl,WPN_BMP-32+$700           ; the number's last line,
        add hl,a
        ld (hl),$FF
        ld de,WPN_BAR*32+32-$700        ; the letter's first
        add hl,de
        ld (hl),$FF
        ret
; Glyph A in the cell DE from the top of this column's bar
.cell:  ld hl,WPN_BMP
        add hl,de
        ex de,hl
        ld hl,wd_col
        ld l,(hl)
        ld h,0
        add hl,de
        ex de,hl
        jp print_glyph_at

; wd_dig = the ammo's WPN_BAR glyphs, hundreds first: INF for infinite ammo,
; spaces for an unused slot
wpn_digits:
        ld hl,wd_dig
        ld a,(wd_type)
        or a
        jr z,.sp
        ld a,(wd_ammo)
        cp AMMO_INF
        jr z,.inf
        ld b,100
        call .dig
        ld b,10
        call .dig
        ld (hl),a
        ret
.dig:   ld (hl),0                       ; A = A mod B, (HL) = A / B
.ds:    cp b
        jr c,.dd
        sub b
        inc (hl)
        jr .ds
.dd:    inc hl
        ret
.sp:    ld a,GLYPH_SPACE
        ld (hl),a
        inc hl
        ld (hl),a
        inc hl
        ld (hl),a
        ret
.inf:   ld (hl),GLYPH_I
        inc hl
        ld (hl),GLYPH_N
        inc hl
        ld (hl),GLYPH_F
        ret
        ASSERT WPN_BAR == 3

;------------------------------------------------------------------------------
; Integrity: the VTOL's hit points as a percentage of VTOL_HP, "nnn%" on row
; INT_ROW from INT_PCT_COL, after the console's INTEGE tiles (the label).
; The cells must let the ULA show: tiles flagged u, or none.  VTOL_HP is 50, so the percentage is
; just vtol_hp * 2 (a shift left).  Green, amber below INT_WARN, red below
; INT_DANGER.  Redrawn only when it changes (int_shown).
;------------------------------------------------------------------------------
draw_integrity:
        ld a,(vtol_hp)
        add a,a                         ; percent = hp * 2
        ld hl,int_shown
        cp (hl)
        ret z                           ; unchanged
        ld (hl),a
        ld c,P_PANEL<<3 | C_OK          ; its colour
        cp INT_WARN
        jr nc,.col
        ld c,P_PANEL<<3 | C_AMBER
        cp INT_DANGER
        jr nc,.col
        ld c,P_PANEL<<3 | C_WARN
.col:   ld hl,ULA_ATTR + INT_ROW*32 + INT_PCT_COL
        ld b,4
.at:    ld (hl),c
        inc hl
        djnz .at
        ld hl,int_txt                   ; the digits, no leading zeros
        ld b,100
        call .dig
        ld b,10
        call .dig
        ld (hl),a                       ; units
        ld a,(int_txt)
        or a
        jr nz,.pr
        ld a,GLYPH_SPACE
        ld (int_txt),a
        ld a,(int_txt+1)
        or a
        jr nz,.pr
        ld a,GLYPH_SPACE
        ld (int_txt+1),a
.pr:    ld hl,int_txt
        ld de,ULA_ROW_INT+INT_PCT_COL
        ld b,4
        jp print_glyphs
.dig:   ld (hl),0                       ; A = A mod B, (HL) = A / B
.ds:    cp b
        jr c,.dd
        sub b
        inc (hl)
        jr .ds
.dd:    inc hl
        ret
        ASSERT VTOL_HP == 50            ; (percent = hp * 2)
        ASSERT INT_PCT_COL+3 < MAP_COL

    IFNDEF RELEASE
;------------------------------------------------------------------------------
; Debug: the devil's hit points, "nnnn" in red after the integrity
; integrity (row INT_ROW+1, DHP_COL), while it's there; blank otherwise.
; Redrawn only when they change (dhp_shown).
;------------------------------------------------------------------------------
DHP_COL         equ 17
draw_devil_hp:
        ld hl,$FFFF                     ; none
        ld ix,zombies+NZOMB*ZREC
        ld b,NSPEC
.f:     bit 0,(ix+10)
        jr z,.n
        ld a,(ix+15)
        cp ZT_DEVIL
        jr nz,.n
        ld l,(ix+18)
        ld h,(ix+LICH_HP_HI)
        jr .got
.n:     ld de,ZREC
        add ix,de
        djnz .f
.got:   ld de,(dhp_shown)
        or a
        sbc hl,de
        add hl,de
        ret z                           ; unchanged
        ld (dhp_shown),hl
        ld a,h
        and l
        inc a
        jr nz,.num
        ld hl,dhp_txt                   ; none: blank
        ld b,4
.bl:    ld (hl),GLYPH_SPACE
        inc hl
        djnz .bl
        jr .pr
.num:   ld ix,dhp_txt
        ld de,1000
        call .dig
        ld de,100
        call .dig
        ld de,10
        call .dig
        ld (ix+0),l                     ; units
.pr:    ld hl,ULA_ATTR + (INT_ROW+1)*32 + DHP_COL
        ld b,4
.at:    ld (hl),P_PANEL<<3 | C_WARN
        inc hl
        djnz .at
        ld hl,dhp_txt
        ld de,ULA_ROW_INT+32+DHP_COL
        ld b,4
        jp print_glyphs
.dig:   ld a,-1                         ; (IX) = HL / DE, HL = the rest
.ds:    inc a
        or a
        sbc hl,de
        jr nc,.ds
        add hl,de
        ld (ix+0),a
        inc ix
        ret
dhp_shown:  dw $FFFE                    ; (nothing yet: drawn the first time)
dhp_txt:    ds 4
        ASSERT DHP_COL+3 < MAP_COL
    ENDIF

; HL -> B glyph codes, DE = first ULA cell: print them along the row
print_glyphs:
.l:     push bc
        push de
        ld a,(hl)
        inc hl
        push hl
        call print_glyph_at
        pop hl
        pop de
        inc e
        pop bc
        djnz .l
        ret

;------------------------------------------------------------------------------
; Layer 2 double buffering with the hardware shadow register.
;   NextReg $12 = active bank (on screen), NextReg $13 = shadow bank.
; The game always draws into the shadow bank; l2_flip swaps the two during
; vertical blank, so the registers themselves record which buffer is which.
;------------------------------------------------------------------------------

;==============================================================================
; HUD: the weapon slots, and the speed, altitude and ground height gauges
; (the humans and the compass are hardware sprites: hud_sprites.asm).  The
; gauges are vertical bars on Layer 2 (in the back buffer, every frame)
; behind transparent ULA cells: the
; altitude and ground bars share one 8-pixel cell column, which ULA
; attributes couldn't colour (green, amber and black in one cell).
;==============================================================================
draw_hud:
        call draw_wpn
        call draw_integrity
        call draw_boost_led
    IFNDEF RELEASE
        push ix
        call draw_devil_hp              ; (debug)
        pop ix
    ENDIF
        ; (the humans' states: hardware sprites, hum_hud in human.asm)

        call draw_gauges
        call draw_alt_led               ; (after: it uses the bars' heights)
        push ix
        call draw_leds                  ; speed, integrity, humans, walls,
        pop ix                          ; enemies
        call draw_wpn_leds              ; the weapon slots' LEDs and labels
        jp map_player

;------------------------------------------------------------------------------
; The LEDs under the gauges: the console's tiles in tilemap row LED_ROW,
; each gauge's column + 4 (the tilemap starts 4 columns left of the ULA):
; the layout's LED_G, changed to LED_A or LED_R.  Each is written only when
; its colour changes (its _shown byte: $FF at each level's start, ula_init,
; so the first frame sets it).
;
; The booster's LED: the console's tile under the B gauge (row BST_LED_ROW,
; column BST_LED_COL of the tilemap), green from half full, amber below half
; (BOOST_FUEL_MAX / 2), red below a tenth.  Changed only when its colour
; changes (led_shown: $FF at each level's start, ula_init); left as the
; layout has it until the booster is fitted.  The map is in PAGE_TILES,
; paged into slot 0 for the write and the slot put back.
;------------------------------------------------------------------------------
LED_ROW         equ 29                  ; (the layout's LED_Gs there)
BST_LED_ROW     equ LED_ROW
BST_LED_COL     equ BST_GCOL+4          ; (the tilemap starts 4 columns left)
BST_LED_MAP     equ TM_ADDR+TM_MAP+(BST_LED_ROW*TM_40+BST_LED_COL)*2
ALT_LED_ROW     equ LED_ROW
ALT_LED_COL     equ ALT_GCOL+4
ALT_LED_MAP     equ TM_ADDR+TM_MAP+(ALT_LED_ROW*TM_40+ALT_LED_COL)*2
ALT_LED_AMBER   equ 10                  ; the altitude bar this many pixels or
ALT_LED_RED     equ 2                   ; fewer above the ground's: amber; fewer
                                        ; than ALT_LED_RED: red

draw_boost_led:
        ld a,(boost_fitted)
        or a
        ret z
        ld a,(boost_fuel)
        ld c,0                          ; green
        cp BOOST_FUEL_MAX/2
        jr nc,.s
        inc c                           ; amber
        cp BOOST_FUEL_MAX/10
        jr nc,.s
        inc c                           ; red
.s:     ld hl,led_shown
        ld de,BST_LED_MAP
        ; fall through

; C = colour (LC_*: 0 green, 1 amber, 2 red, 3-5 the bright ones), HL -> the
; colour shown, DE = the cell's address in the map (slot 0): written if the
; colour changed
set_led:
        ld a,c
        cp (hl)
        ret z                           ; unchanged
        ld (hl),a
        push de
        add a,a
        ld hl,led_tiles
        add hl,a
        ld e,(hl)                       ; its tile
        inc hl
        ld d,(hl)                       ; its bank
        ld a,MMU_SLOT_0_REGISTER
        call read_nextreg
        pop hl                          ; (the cell)
        push af
        nextreg TM_MMU,PAGE_TILES
        ld (hl),e
        inc hl
        ld a,(hl)                       ; (its mirrors, rotation, ULA bit kept)
        and $0F
        or d
        ld (hl),a
        pop af
        nextreg TM_MMU,a
        ret
led_tiles:  db TM_FREE+CT_LED_G, CTA_LED_G
            db TM_FREE+CT_LED_A, CTA_LED_A
            db TM_FREE+CT_LED_R, CTA_LED_R
            db TM_FREE+CT_LED_G_BRIGHT, CTA_LED_G_BRIGHT
            db TM_FREE+CT_LED_A_BRIGHT, CTA_LED_A_BRIGHT
            db TM_FREE+CT_LED_R_BRIGHT, CTA_LED_R_BRIGHT
            db TM_FREE+CT_LED_OFF, CTA_LED_OFF
            db TM_FREE+CT_LABEL_WPNS, CTA_LABEL_WPNS
            db TM_FREE+CT_LABEL_WPNS_EMPTY, CTA_LABEL_WPNS_EMPTY
LC_G            equ 0                   ; the colours (led_tiles)
LC_A            equ 1
LC_R            equ 2
LC_GB           equ 3                   ; bright
LC_AB           equ 4
LC_RB           equ 5
LC_OFF          equ 6                   ; (unlit)
LC_LAB          equ 7                   ; (the weapon labels: a weapon fitted,
LC_LABE         equ 8                   ;   none)
led_shown:  db $FF                      ; the colour shown: 0 green, 1 amber, 2 red

; The altitude LED, under the A gauge: the altitude bar (g_alt) against the
; ground height's (g_gnd), both in pixels: green, amber within ALT_LED_AMBER
; pixels, red within less than ALT_LED_RED.  Every frame (draw_hud, after
; draw_gauges), written only when the colour changes (alt_led_shown).
draw_alt_led:
        ld a,(g_gnd)
        ld b,a
        ld a,(g_alt)
        sub b                           ; the gap (none if below: 0)
        jr nc,.p
        xor a
.p:     ld c,0                          ; green
        cp ALT_LED_AMBER+1
        jr nc,.s
        inc c                           ; amber
        cp ALT_LED_RED
        jr nc,.s
        inc c                           ; red
.s:     ld hl,alt_led_shown
        ld de,ALT_LED_MAP
        jr set_led
alt_led_shown: db $FF

;------------------------------------------------------------------------------
; The other LEDs (draw_leds, every frame from draw_hud; each written only
; when its tile changes):
;   speed      under the S gauge: green, amber from SPEED_AMBER or
;              reversing, red while boosting
;   integrity  right of the percentage: green, amber below INT_BEEP_A (25%),
;              red below INT_BEEP_R (10%).  Crossing down into amber: a mid
;              beep (SFX_WARN_MID), into red: three high ones
;              (SFX_WARN_HIGH), once each (again after a repair lifts it)
;   humans     the top LED on the right: green; flashing bright (a second
;              each) while a human waiting to be rescued is within HUM_NEAR
;              cells on both axes
;   walls      the middle one: amber; flashing bright while the VTOL is within
;              WALL_NEAR (256ths of a cell: 0.2) of a cell edge with a
;              building past it it couldn't fly over (its roof + COLL_H above
;              the VTOL), or the city's edge
;   enemies    the bottom one: red; when a monster attacks it or shoots at it
;              (enemy_alert: a lich's fireball, the devil's bolt, a ghost's
;              blow), bright a second, red a second, 3 times (again from the
;              start on another)
; Seconds on the 50 Hz clock (dt), so the flashing keeps time at any frame
; rate.
;------------------------------------------------------------------------------
LED_SEC         equ 50                  ; clock ticks a second
SPEED_AMBER     equ SPEED_MAX*3/4
INT_BEEP_A      equ 25                  ; integrity (percent) below this: amber
INT_BEEP_R      equ 10                  ;   and below this: red
HUM_NEAR        equ 2                   ; cells
WALL_NEAR       equ 51                  ; 0.2 of a cell
EN_FLASHES      equ 3

SPD_LED_MAP     equ TM_ADDR+TM_MAP+(LED_ROW*TM_40+SPD_GCOL+4)*2
INT_LED_MAP     equ TM_ADDR+TM_MAP+(26*TM_40+25)*2
HUM_LED_MAP     equ TM_ADDR+TM_MAP+(10*TM_40+37)*2
WALL_LED_MAP    equ TM_ADDR+TM_MAP+(13*TM_40+37)*2
EN_LED_MAP      equ TM_ADDR+TM_MAP+(16*TM_40+37)*2

draw_leds:
        ld hl,flash_t                   ; the flashing's second
        call led_tick
        jr nc,.ph
        ld a,(flash_ph)
        xor 1
        ld (flash_ph),a
.ph:    ld a,(enemy_alert)              ; attacked: flash 3 times
        or a
        jr z,.en
        xor a
        ld (enemy_alert),a
        ld a,2*EN_FLASHES
        ld (en_cnt),a
        ld a,LED_SEC
        ld (en_t),a
.en:    ld a,(en_cnt)
        or a
        jr z,.spd
        ld hl,en_t
        call led_tick
        jr nc,.spd
        ld hl,en_cnt
        dec (hl)

.spd:   ld c,LC_R                       ; speed
        ld a,(boost_on)
        or a
        jr nz,.ss
        ld c,LC_A
        ld a,(speed)
        bit 7,a
        jr nz,.ss                       ; reversing
        cp SPEED_AMBER
        jr nc,.ss
        ld c,LC_G
.ss:    ld hl,spd_led_shown
        ld de,SPD_LED_MAP
        call set_led

        ld a,(vtol_hp)                  ; integrity
        add a,a                         ; (percent)
        ld bc,LC_G                      ; B = its band, C = its colour
        cp INT_BEEP_A
        jr nc,.ib
        inc b
        inc c
        cp INT_BEEP_R
        jr nc,.ib
        inc b
        inc c
.ib:    ld a,(int_band)
        cp $FF
        jr z,.is                        ; (the level's start: quiet)
        cp b
        jr nc,.is                       ; no worse
        ld a,b
        cp 1
        ld a,SFX_WARN_MID
        jr z,.ir
        ld a,SFX_WARN_HIGH
.ir:    ld (sfx4_req),a
.is:    ld a,b
        ld (int_band),a
        ld hl,int_led_shown
        ld de,INT_LED_MAP
        call set_led

        call led_hum_near               ; humans
        ld c,LC_G
        call c,.flash
        ld hl,hum_led_shown
        ld de,HUM_LED_MAP
        call set_led

        call led_wall_near              ; walls
        ld c,LC_A
        call c,.flash
        ld hl,wall_led_shown
        ld de,WALL_LED_MAP
        call set_led

        ld c,LC_R                       ; enemies
        ld a,(en_cnt)
        bit 0,a
        jr nz,.es                       ; (odd: the second off)
        or a
        jr z,.es
        ld c,LC_RB
.es:    ld hl,en_led_shown
        ld de,EN_LED_MAP
        jp set_led
.flash: ld a,(flash_ph)                 ; C -> its bright one, this second
        or a
        ret z
        inc c
        inc c
        inc c
        ret
        ASSERT LC_GB == LC_G+3 && LC_AB == LC_A+3 && LC_RB == LC_R+3

; HL -> a timer (clock ticks): down by dt; carry set when a second is up
; (and it's a second again, the overshoot carried)
led_tick:
        ld a,(dt)
        ld b,a
        ld a,(hl)
        sub b
        jr z,.up
        jr nc,.st
.up:    add a,LED_SEC
        ld (hl),a
        scf
        ret
.st:    ld (hl),a                       ; (no carry)
        ret

; Carry set if a human waiting to be rescued is within HUM_NEAR cells of the
; VTOL on both axes
led_hum_near:
        ld a,(cam_x+2)
        ld d,a
        ld a,(cam_z+2)
        ld e,a
        ld ix,humans
        ld b,HUMAN_MAX
.h:     ld a,(ix+6)
        cp HS_WAIT
        jr nz,.n
        ld a,(ix+1)
        sub d
        jr nc,.x
        neg
.x:     cp HUM_NEAR+1
        jr nc,.n
        ld a,(ix+3)
        sub e
        jr nc,.z
        neg
.z:     cp HUM_NEAR+1
        ret c                           ; this one
.n:     push de
        ld de,HREC
        add ix,de
        pop de
        djnz .h
        or a
        ret

; Carry set if the VTOL is within WALL_NEAR of an edge of its cell with a
; building past it that it couldn't fly over, or the city's edge
led_wall_near:
        ld a,(cam_x+1)                  ; west
        cp WALL_NEAR
        jr nc,.e
        ld de,$FF00
        call .cell
        ret c
.e:     ld a,(cam_x+1)                  ; east
        cp 256-WALL_NEAR
        jr c,.nz
        ld de,$0100
        call .cell
        ret c
.nz:    ld a,(cam_z+1)                  ; north (-z)
        cp WALL_NEAR
        jr nc,.sz
        ld de,$00FF
        call .cell
        ret c
.sz:    ld a,(cam_z+1)                  ; south (+z)
        cp 256-WALL_NEAR
        ccf
        ret nc
        ld de,$0001
        ; fall through
; D, E = the step in x, z: carry if that cell stops the VTOL (off the city,
; or a roof it isn't COLL_H clear of)
.cell:  ld a,(cam_x+2)
        add a,d
        cp GRID
        ccf
        ret c                           ; off the city
        ld c,a
        ld a,(cam_z+2)
        add a,e
        cp GRID
        ccf
        ret c
        ld l,a
        ld h,0
        ROWOFS
        ld a,c
        add hl,a
        ld de,city_map
        add hl,de
        ld a,(hl)
        call bld_height                 ; HL = its height
        ld a,h
        or l
        ret z                           ; a road (no carry)
        ld de,COLL_H
        add hl,de
        ex de,hl
        ld hl,(cam_y)
        or a
        sbc hl,de                       ; carry: lower than that
        ret
        ASSERT GRID == 64               ; (ROWOFS)

flash_t:    db LED_SEC                  ; draw_leds: the flashing's second,
flash_ph:   db 0                        ;   1: the bright second
en_t:       db 0                        ; the enemy LED's second,
en_cnt:     db 0                        ;   its seconds left (even: bright)
int_band:   db $FF                      ; integrity: 0 >= 25%, 1, 2 < 10%
spd_led_shown:  db $FF                  ; (each LED's colour shown)
int_led_shown:  db $FF
hum_led_shown:  db $FF
wall_led_shown: db $FF
en_led_shown:   db $FF

;------------------------------------------------------------------------------
; The weapon slots' LEDs (tilemap row WL_ROW from column WL_COL0) and their
; labels (the row below), left to right in wpn_order, as the ULA's slots
; (keys 2, 4, 1, 5, 3).  Every frame, each written only when it changes, so
; the load-out, pick-ups, reloading and selecting all show at once.
;   LED    no weapon fitted: LED_OFF; out of ammo: LED_R / LED_R_BRIGHT a
;          second each (flash_ph) until reloaded; selected: LED_A, LED_R
;          while fire is held (fire_held); else LED_G.  With a linked chain
;          gun selected both of its slots count as selected.
;   label  LABEL_WPNS with a weapon fitted, LABEL_WPNS_EMPTY with none.
;------------------------------------------------------------------------------
WL_ROW          equ 29
WL_COL0         equ 30
WL_MAP          equ TM_ADDR+TM_MAP+(WL_ROW*TM_40+WL_COL0)*2
WLAB_MAP        equ WL_MAP+TM_40*2

draw_wpn_leds:
        ld a,(wpn_sel)                  ; a linked chain gun selected?
        add a,a
        ld hl,wpn_slots+WPN_TYPE
        add hl,a
        ld a,(hl)
        call is_link
        ld a,0
        jr nz,.nl
        inc a
.nl:    ld (wl_link),a
        ld b,0                          ; B = its place, left to right
.lp:    push bc
        ld hl,wpn_order
        ld a,b
        add hl,a
        ld c,(hl)                       ; C = its slot
        ld a,c
        add a,a
        ld hl,wpn_slots+WPN_TYPE
        add hl,a
        ld d,(hl)                       ; D = its weapon
        inc hl
        ld e,(hl)                       ; E = its ammo
        push bc
        push de
        ld a,d                          ; the label
        or a
        ld c,LC_LAB
        jr nz,.lb
        ld c,LC_LABE
.lb:    ld a,b
        ld hl,wlab_shown
        ld de,WLAB_MAP
        call .put
        pop de
        pop bc
        ld a,d                          ; the LED
        or a
        ld l,LC_OFF
        jr z,.set                       ; no weapon
        ld a,e
        or a
        jr nz,.am
        ld l,LC_R                       ; out of ammo: flashing
        ld a,(flash_ph)
        or a
        jr z,.set
        ld l,LC_RB
        jr .set
.am:    ld a,(wpn_sel)
        cp c
        jr z,.sel
        ld a,(wl_link)
        or a
        jr z,.uns
        ld a,d
        call is_link
        jr z,.sel                       ; (the other of the linked pair)
.uns:   ld l,LC_G
        jr .set
.sel:   ld l,LC_A
        ld a,(fire_held)
        or a
        jr z,.set
        ld l,LC_R                       ; firing
.set:   ld c,l
        ld a,b
        ld hl,wl_shown
        ld de,WL_MAP
        call .put
        pop bc
        inc b
        ld a,b
        cp WPN_SLOTS
        jr nz,.lp
        ret
; A = the place, HL -> its shown bytes, DE = its row's first cell, C = the
; tile (LC_*)
.put:   add hl,a
        add a,a
        add de,a
        jp set_led

; A = a weapon: Z if a linked chain gun's
is_link:
        cp WPN_LCHAIN_L
        ret z
        cp WPN_LCHAIN_R
        ret

wl_link:    db 0                        ; 1: a linked chain gun selected
wl_shown:   ds WPN_SLOTS, $FF           ; the LEDs shown,
wlab_shown: ds WPN_SLOTS, $FF           ;   the labels
        ASSERT wlab_shown == wl_shown+WPN_SLOTS

; The gauges, GAUGE_H (48) pixels tall:
;   S  speed, 8 wide: (speed * 55) / 32 pixels, so SPEED_MAX 28 fills it;
;      green, red when reversing, amber while boosting (full: BOOST_SPEED is
;      past the top)
;   A  left 4 pixels: altitude, green; right 4: the height of the city tile
;      under the craft (0 on a road), amber.  Both 1 pixel per 4 units, so
;      the ceiling (MAX_Y, 179) nearly fills the bar, 44 of 48; with the
;      vertical thrusters 1 per 8, so their ceiling (MAX_Y_THRUST, 384) does.
;      A tile taller than the bar's top fills it.  The ground under the
;      craft is always lower, so the gap between them is the clearance.
;   B  the booster's fuel, 8 wide: fuel * 62 / 256 pixels, so BOOST_FUEL_MAX
;      (200) fills it; green.  Drawn always, but its cells are opaque panel
;      until the booster is fitted (ula_init).
draw_gauges:
        ld a,(boost_fuel)
        ld d,a
        ld e,62
        mul d,e
        ld a,d
        call g_clamp
        ld (g_fuel),a
        ASSERT BOOST_FUEL_MAX*62/256 >= GAUGE_H
        ld a,(speed)
        ld c,HUD_COL
        bit 7,a
        jr z,.sp
        neg
        ld c,HUD_WARN
.sp:    ld b,a
        ld a,(boost_on)
        or a
        ld a,b
        jr z,.nbo
        ld c,GAUGE_AMBER                ; boosting
.nbo:   ld d,a
        ld e,55
        mul d,e
        ld b,5
        bsrl de,b
        ld a,c
        ld (g_spdc),a
        ld a,e
        call g_clamp
        ld (g_spd),a
        ld hl,(cam_y)
        call g_px
        ld (g_alt),a
        call cam_cell_ptr
        ld a,(hl)
        call bld_height                 ; HL = height of this tile
        call g_px
        ld (g_gnd),a
        ld hl,g_last                    ; what this buffer has: its 8 bytes
        ld a,(seg_base)
        cp PAGE_L2_A
        jr z,.buf
        ld l,low (g_last+GB_REC)
.buf:   ld (gb_p),hl
        ld a,SPD_GCOL*8                 ; speed
        ld (gb_x),a
        ld a,8
        ld (gb_w),a
        ld a,(g_spdc)
        ld c,a
        ld a,(g_spd)
        call gb_bar
        ld a,ALT_GCOL*8                 ; altitude
        ld (gb_x),a
        ld a,4
        ld (gb_w),a
        ld c,HUD_COL
        ld a,(g_alt)
        call gb_bar
        ld a,ALT_GCOL*8+4               ; the ground under the craft
        ld (gb_x),a
        ld c,GAUGE_AMBER
        ld a,(g_gnd)
        call gb_bar
        ld a,BST_GCOL*8                 ; the booster's fuel
        ld (gb_x),a
        ld a,8
        ld (gb_w),a
        ld c,HUD_COL
        ld a,(g_fuel)
        ; fall through

; A bar: level A (pixels from the bottom, 0..GAUGE_H) in colour C, at x gb_x,
; gb_w wide, over what's in the buffer: gb_p -> its level and colour there,
; set to these, gb_p on past them.  Only the rows between the two levels
; are drawn; all of them up to the new level too if the colour has changed.
gb_bar:
        ld hl,(gb_p)
        ld e,(hl)                       ; E = the old level
        ld (hl),a
        inc l
        ld d,a                          ; D = the new
        ld a,(hl)
        ld (hl),c
        inc l
        ld (gb_p),hl
        cp c
        ld a,c
        ld (gb_col),a
        jr z,.lv
        push de                         ; another colour: rows 1..new first
        ld e,0
        call gb_rows
        pop de
.lv:    ; fall through

; Rows of level min(D, E) + 1 .. max(D, E): colour gb_col up to level D,
; MAP_BG above it
gb_rows:
        ld a,d
        cp e
        ret z
        jr nc,.up
        ld b,e                          ; lower: B = the highest row's level,
        ld e,d                          ; E = the lowest's - 1
        jr .row
.up:    ld b,d                          ; higher (E already the lowest - 1)
.row:   push de
        ld a,GAUGE_TOP+GAUGE_H          ; its row: GAUGE_TOP + GAUGE_H - level
        sub b
        ld c,a
        rlca
        rlca
        rlca
        and 7                           ; its 32-row section
        ld e,a
        ld a,(seg_base)                 ; (the back buffer)
        add a,e
        nextreg L2SEC_MMU,a
        ld a,c
        and 31
        ld h,a
        ld a,(gb_x)
        ld l,a
        ld a,d                          ; filled (level <= D) or empty
        cp b
        ld a,(gb_col)
        jr nc,.c
        ld a,MAP_BG
.c:     ld e,a
        ld a,(gb_w)
        ld c,a
.px:    ld (hl),e
        inc l
        dec c
        jr nz,.px
        pop de
        dec b
        ld a,b
        cp e
        jr nz,.row
        ret

; The gauges as nothing drawn in either buffer: all of them drawn next time
; (ula_init: each level's start)
g_reset:
        ld hl,g_last
        ld b,2*GB_REC/2
.lp:    ld (hl),GAUGE_H                 ; full, in no colour: all its rows
        inc l
        ld (hl),$FF
        inc l
        djnz .lp
        ret

; HL = height (world units) -> A = HL / 4, at most GAUGE_H
g_px:
        ld a,(vthrust_fitted)           ; the thrusters' ceiling: half scale
        or a
        jr z,.s
        srl h
        rr l
.s:     srl h
        rr l
        srl h
        rr l
        ld a,h
        or a
        ld a,GAUGE_H
        ret nz
        ld a,l
g_clamp:
        cp GAUGE_H+1
        ret c
        ld a,GAUGE_H
        ret

;==============================================================================
; HUD page data
;==============================================================================
int_shown:  db $FF                      ; draw_integrity: the percentage shown
int_txt:    db 0, 0, 0, GLYPH_PCT       ;   its glyphs: digits, %
wd_flash:   db $FF                      ; draw_wpn: the slot flashing amber,
wd_col:     db 0                        ;   the column offset,
wd_slot:    db 0                        ;   its slot,
wd_type:    db 0                        ;   and what it shows: its weapon,
wd_ammo:    db 0                        ;   ammo,
wd_attr:    db 0                        ;   the bar's colours,
wd_sel:     db 0                        ;   0: selected
wd_dig:     ds WPN_BAR                  ; wpn_digits
wd_shown:   ds 4*WPN_SLOTS              ; each column's, as drawn (ula_init: $FF)
; the boxes' slots, left to right (keys 2 4 1 5 3)
wpn_order:  db 1, 3, 0, 4, 2
        ASSERT $ - wpn_order == WPN_SLOTS
; weapon type (WPN_*) -> its letter under the box
wpn_glyph:  db GLYPH_SPACE              ; WPN_NONE
            db GLYPH_M                  ; WPN_GUN: machine gun
            db GLYPH_L                  ; WPN_LASER
            db GLYPH_C                  ; WPN_CHAIN: chain gun
            db GLYPH_R                  ; WPN_ROCKETS: rocket pod
            db GLYPH_S                  ; WPN_MISSILE: missile pod
            db GLYPH_B                  ; WPN_BOMB: bomb
            db GLYPH_A                  ; WPN_AUTOCANNON: autocannon
            db GLYPH_P                  ; WPN_PROX: proximity cannon
            db GLYPH_C                  ; WPN_LCHAIN_L: linked chain guns
            db GLYPH_C                  ; WPN_LCHAIN_R
        ASSERT $ - wpn_glyph == WPN_LAST + 1
g_spd:      db 0                        ; draw_gauges: bar heights (pixels)
g_spdc:     db 0                        ;   and the speed bar's colour
g_alt:      db 0
g_gnd:      db 0
g_fuel:     db 0
gb_p:       dw 0                        ; gb_bar: -> the buffer's last levels,
gb_x:       db 0                        ;   the bar's x,
gb_w:       db 0                        ;   its width,
gb_col:     db 0                        ;   its colour
GB_REC      equ 8                       ; g_last: each buffer's 4 bars (speed,
        ALIGN 16                        ; altitude, ground, fuel): level and
g_last:     ds 2*GB_REC, $FF            ; colour as drawn, PAGE_L2_A's then B's
        ASSERT high g_last == high (g_last+2*GB_REC-1)

; 8x8 glyphs: digits 0-9, then F, P, S, space
GLYPH_F     equ 10
GLYPH_P     equ 11
GLYPH_S     equ 12
GLYPH_SPACE equ 13
GLYPH_D     equ 14
GLYPH_A     equ 15
GLYPH_L     equ 16
GLYPH_T     equ 17
GLYPH_G     equ 18
GLYPH_R     equ 19
GLYPH_N     equ 20
GLYPH_MAN   equ 21
GLYPH_SEAT  equ 22
GLYPH_M     equ 23
GLYPH_C     equ 24
GLYPH_B     equ 25
GLYPH_I     equ 26
GLYPH_E     equ 27
GLYPH_Y     equ 28
GLYPH_PCT   equ 29
; ULA bitmap cell addresses (pixel line 0) of the gauge rows
ULA_ROW_LBL equ ULA_BMP + (GAUGE_LROW/8)*$800 + (GAUGE_LROW&7)*32
ULA_ROW_INT equ ULA_BMP + (INT_ROW/8)*$800 + (INT_ROW&7)*32
        ASSERT INT_ROW/8 == (INT_ROW+1)/8       ; (+32: the next row)
font:
        db $00,$3C,$46,$4A,$52,$62,$3C,$00     ; 0
        db $00,$18,$28,$08,$08,$08,$3E,$00     ; 1
        db $00,$3C,$42,$02,$3C,$40,$7E,$00     ; 2
        db $00,$3C,$42,$0C,$02,$42,$3C,$00     ; 3
        db $00,$08,$18,$28,$48,$7E,$08,$00     ; 4
        db $00,$7E,$40,$7C,$02,$42,$3C,$00     ; 5
        db $00,$3C,$40,$7C,$42,$42,$3C,$00     ; 6
        db $00,$7E,$02,$04,$08,$10,$10,$00     ; 7
        db $00,$3C,$42,$3C,$42,$42,$3C,$00     ; 8
        db $00,$3C,$42,$42,$3E,$02,$3C,$00     ; 9
        db $00,$7E,$40,$7C,$40,$40,$40,$00     ; F
        db $00,$7C,$42,$42,$7C,$40,$40,$00     ; P
        db $00,$3C,$40,$3C,$02,$42,$3C,$00     ; S
        db $00,$00,$00,$00,$00,$00,$00,$00     ; space
        db $00,$78,$44,$42,$42,$44,$78,$00     ; D
        db $00,$3C,$42,$42,$7E,$42,$42,$00     ; A
        db $00,$40,$40,$40,$40,$40,$7E,$00     ; L
        db $00,$FE,$10,$10,$10,$10,$10,$00     ; T
        db $00,$3C,$42,$40,$4E,$42,$3C,$00     ; G
        db $00,$7C,$42,$42,$7C,$44,$42,$00     ; R
        db $00,$42,$62,$52,$4A,$46,$42,$00     ; N
        db $18,$18,$7E,$18,$18,$24,$24,$66     ; stick man (passenger aboard)
        db $00,$7E,$42,$42,$42,$42,$7E,$00     ; empty seat: hollow 6x6 square
        db $00,$42,$66,$5A,$42,$42,$42,$00     ; M
        db $00,$3C,$42,$40,$40,$42,$3C,$00     ; C
        db $00,$7C,$42,$7C,$42,$42,$7C,$00     ; B
        db $00,$3E,$08,$08,$08,$08,$3E,$00     ; I
        db $00,$7E,$40,$7C,$40,$40,$7E,$00     ; E
        db $00,$42,$24,$18,$08,$08,$08,$00     ; Y
        db $00,$62,$64,$08,$10,$26,$46,$00     ; %
