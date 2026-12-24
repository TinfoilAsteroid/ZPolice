;==============================================================================
; Z-POLICE - the Pi accelerator: the lists the Pi sends, drawn (PI_ACCEL;
; included in the second city page, slot 4; piaccel.asm has the protocol)
;
; A list, from HL in the mailbox page (slot 2): entries one after another, then
; PI_LIST_END (0).  A byte n under PI_LIST_FIG: a polygon of n corners; else
; one of the PI_LIST_* entries (piaccel.asm).  The painter's way: each entry
; over the ones before it; nothing is recorded (occ_on 0) and nothing cut
; (bld_cut VIEW_H).
;==============================================================================
pi_draw_list:
    IFDEF OCCLUSION_CULL
        xor a
        ld (occ_on),a
    ENDIF
        ld a,VIEW_H
        ld (bld_cut),a
pl_next:
        ld a,(hl)
        inc hl
        or a
        ret z                           ; PI_LIST_END
        cp PI_LIST_FIG
        jr c,pl_poly
        add a,a                         ; (bit 7 off) the entry's routine
        push hl
        ld hl,pl_tab
        add hl,a
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        ex (sp),hl
        ret                             ; (HL -> its first byte)
pl_tab: dw pl_fig, pl_rect, pl_strip, pl_dots, pl_spr, pl_devil, pl_parts
        dw pl_line, pl_spans, pl_runs
        ASSERT PI_LIST_FIG == $80 && PI_LIST_RECT == $81 && PI_LIST_STRIP == $82
        ASSERT PI_LIST_DOTS == $83 && PI_LIST_SPR == $84 && PI_LIST_DEVIL == $85
        ASSERT PI_LIST_PARTS == $86 && PI_LIST_LINE == $87 && PI_LIST_SPANS == $88
        ASSERT PI_LIST_RUNS == $89

; A polygon: n, its colour, n x (x, y)
pl_poly:
        ld (p2n),a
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
        jp pl_next
        ASSERT high p2buf == high (p2buf + 4*15 + 1)    ; (inc e: 15 corners)

; A cell's figures (the Python Pi's list): its index in city_map
pl_fig: ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        push hl
        ld hl,city_map
        add hl,de
        push hl
        call zombie_cell
        pop hl
        call human_cell
        pop hl
        jp pl_next

; A rectangle: x, y, width (0: 256), rows (1 to 32), colour
pl_rect:
    IFDEF REAL_HARDWARE
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld c,(hl)
        inc hl
        ld b,(hl)
        inc hl
        ld a,(hl)
        inc hl
        push hl
        call dd_rect                    ; (city.asm)
        pop hl
        ld a,(hl)                       ; they come in runs: the spans' flags
        inc hl                          ; back after the last
        cp PI_LIST_RECT
        jr z,pl_rect
        dec hl
        call dd_spans
        jp pl_next
    ELSE
        ld e,(hl)                       ; (no DMA+: its rows as spans)
        inc hl
        ld a,(hl)
        inc hl
        ld (fy0),a
        ld c,a
        ld a,(hl)
        inc hl
        dec a
        add a,e
        ld d,a                          ; D = its right x
        ld b,(hl)
        inc hl
        ld a,c
        add a,b
        dec a
        ld (fy1),a
        ld a,(hl)
        inc hl
        ld (face_col),a
        push hl
        ld l,c
.r:     ld h,high TA
        ld (hl),e
        inc h
        ld (hl),d
        inc l
        djnz .r
        call pl_fill
        pop hl
        jp pl_next
    ENDIF

; A strip: colour, first row, rows, then each row's left and right x: a visible
; polygon's own pixels (fill_from_tables: equal rows as one rectangle)
pl_strip:
        call pl_tables
        push hl
        call fill_from_tables           ; (city.asm: fill_poly's spans)
        pop hl
        jp pl_next

; Spans: as a strip, but rows the Pi has found no rectangles in
pl_spans:
        call pl_tables
        push hl
        call pl_fill
        pop hl
        jp pl_next

; A strip's rows into TA and TB, fy0, fy1 and face_col
pl_tables:
        ld a,(hl)
        inc hl
        ld (face_col),a
        ld e,(hl)
        inc hl
        ld a,e
        ld (fy0),a
        ld b,(hl)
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
        ret
        ASSERT TB == TA + 256 && low TA == 0

; Rows fy0 to fy1 between TA and TB in face_col, as spans
pl_fill:
        ld a,(face_col)
        ld (l2_cls_byte),a              ; (the DMA's source byte)
        ld d,a
        ld e,a
    IFDEF REAL_HARDWARE
        ld a,DDMA_FILL_VALUE            ; DMA+: the fill value
        out (IO_DATAGEAR_DMA_PORT),a
        ld a,d
        out (IO_DATAGEAR_DMA_PORT),a
    ENDIF
        jp fill_spans

; Street dots: how many (1-255), then x, row each
pl_dots:
        ld b,(hl)
        inc hl
.dl:    ld e,(hl)
        inc hl
        ld a,(hl)
        inc hl
        push hl
        ld l,e
        call seg_map                    ; (keeps BC, DE, L)
        ld h,a
        ld (hl),DOT_COL
        pop hl
        djnz .dl
        jp pl_next

; One row's runs (a row too broken up for rectangles and spans: night
; vision's outlines, the windows): row, how many (1-255), 4 colours, then x
; and (colour 0-3) << 6 | length - 1 each, plotted straight into the row
pl_runs:
        ld a,(hl)                       ; the row
        inc hl
        ld c,(hl)                       ; C: how many
        inc hl
        push hl
        call seg_map                    ; (keeps BC, DE, L)
        pop hl
        ld d,a                          ; D: the row in its section
        ld a,(hl)                       ; the 4 colours
        inc hl
        ld (pr_col),a
        ld a,(hl)
        inc hl
        ld (pr_col+1),a
        ld a,(hl)
        inc hl
        ld (pr_col+2),a
        ld a,(hl)
        inc hl
        ld (pr_col+3),a
.run:   ld e,(hl)                       ; x
        inc hl
        ld a,(hl)                       ; its colour and length
        inc hl
        push hl
        ld b,a
        rlca
        rlca
        and 3
        ld hl,pr_col
        add hl,a
        ld a,b
        and 63
        inc a
        ld b,a                          ; B: the length, 1-64
        ld a,(hl)
        pop hl
.px:    ld (de),a
        inc e
        djnz .px
        dec c
        jr nz,.run
        jp pl_next
pr_col: ds 4                            ; pl_runs: the row's colours

; A figure the Pi has placed: its record (a monster's; 128 up a human), centre
; column, top row (can be off the view: -31 up), rows (its projected height),
; purpose (ANIM_*, bit 7: mirrored), frame, colour (0: its own)
pl_spr:
        ld a,(hl)
        inc hl
        ld c,0
        cp NMON
        jr nc,.hu
        ld d,a                          ; a monster: its record, for fig_seen
        ld e,ZREC
        mul d,e
        ld ix,zombies
        add ix,de
        inc c
.hu:    ld a,c
        ld (fig_mon),a
        ld a,(hl)
        inc hl
        ld (zsx),a
        ld a,(hl)
        inc hl
        ld (zy),a
        ld a,(hl)
        inc hl
        ld (zhr),a
        ld a,(hl)
        inc hl
        ld c,a
        and $7F
        ld (fig_anim),a
        ld a,c
        rlca                            ; bit 7 -> zface bit 1
        rlca
        and 2
        ld (zface),a
        ld a,(hl)
        inc hl
        ld (fig_frame),a
        ld a,(hl)
        inc hl
        ld (spr_col),a
        push hl
        call spr_lod                    ; (no graphics: carry)
        call nc,zspr
        pop hl
        jp pl_next
        ASSERT NMON <= 128

; The devil: its record
pl_devil:
        ld d,(hl)
        inc hl
        ld e,ZREC
        mul d,e
        ld ix,zombies
        add ix,de
        push hl
        ld a,1
        ld (fig_mon),a
        call devil_draw                 ; (puts slot 2 back)
        pop hl
        jp pl_next

; Particles: pixels across (1 to 3), how many, then x, row, colour each (cut
; to the view here)
pl_parts:
        ld a,(hl)
        inc hl
        ld (pt_y),a
        ld b,(hl)
        inc hl
.p:     push bc
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld c,(hl)
        inc hl
        push hl
        ld a,(pt_y)
        ld b,a
.row:   ld a,d
        cp VIEW_H
        jr nc,.nx
        call seg_map                    ; (keeps BC, DE)
        ld h,a
        ld l,e
        ld a,(pt_y)
.px:    ld (hl),c
        inc l
        jr z,.re                        ; (the right edge)
        dec a
        jr nz,.px
.re:    inc d
        djnz .row
.nx:    pop hl
        pop bc
        djnz .p
        jp pl_next

; A line: x, row, x, row, colour
pl_line:
        ld e,(hl)                       ; (from here)
        inc hl
        ld d,(hl)
        inc hl
        ld c,(hl)                       ; (to here)
        inc hl
        ld b,(hl)
        inc hl
        ld a,(hl)
        inc hl
        ld (line_col),a
        push hl
        ex de,hl
        ld e,c
        ld d,b
        call draw_line
        pop hl
        jp pl_next
