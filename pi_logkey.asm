;==============================================================================
; Z-POLICE - debug: key 9's menu (debug_level_select, zpolice.asm), D: the Pi's
; log saved to the SD card (PI_ACCEL; page PAGE_PIDEPLOY, slot 6), over the
; UART from the Pi's shell: pi_getlog.asm.  Its progress and how it ended go in
; the menu's last line.  Interrupts stay on (the engines' sound).  If no Pi has
; joined the game (it was still booting when the game looked), its program is sent
; and started instead: there's no log yet.  No comparison in the log (the Pi's maths): PI FILL is
; set to A/B and sent, so there will be.  The game's own counts go in the file.
;==============================================================================

; Leaves the file handler in slot 7
pi_log_key:
        ld a,(pi_armed)                 ; again without closing the menu: the
        or a                            ; Pi's had no frame to time yet
        ld hl,t_too_soon
        jp nz,pk_say
        call pi_present
        jr nz,.log
        ld hl,t_start
        call pk_say
        call pi_deploy
        ld a,(pd_state)
        cp PD_RUNNING
        ld hl,t_started
        jr z,pk_times
        ld hl,t_no_pi
        cp PD_FAILED
        jr c,pk_say
        ld hl,t_failed                  ; the log anyway: it may say why
        jr z,.why
        ld hl,t_no_link
.why:   push hl
        call .log
        pop hl
        jr pk_say
.log:   nextreg CODE_MMU,PAGE_FILE
        ld hl,t_look
        call pk_say
        ld b,%00000010                  ; (the debug slave stays on)
        call plog_fetch
        cp PLOG_NO_TIMES
        ld hl,t_no_times
        jr z,pk_times
        ld hl,t_results                 ; its answer's text
        add hl,a
        add hl,a
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        jr pk_say

; The frame times turned on (PI FILL A/B, sent now if it hasn't been), the menu
; drawn again for it, then HL -> the text
pk_times:
        push hl
        ld a,2
        ld (pi_cfg_fill),a
        call pi_changed                 ; (piaccel.asm)
        ld a,1
        ld (pi_armed),a
        call dls_show
        pop hl
pk_say: ld de,DLS_ROW3<<8 | DLS_COL2
        ld c,PAUSE_ATTR
        jp menu_print

; plog_fetch's progress: HL = the parts saved, 0 when it finds the Pi
plog_shown:
        ld a,h
        or l
        jr nz,.n
        call pk_game                    ; (the shell's there: the game's counts)
        ld hl,0
.n:     call decimal
        ld hl,digits
        ld de,t_parts
        ld bc,5
        ldir
        ld hl,t_read
        jr pk_say

; The game's side of it, to the Pi's shell for the file (pi_getlog.asm: zpgame):
; pi_cfg_fill, quiet; the frames the Pi did, those it missed; then from the
; mailbox, the settings sent and the Pi's last frame's ms, frames, errors;
; the vision modes owned (VIS_*), their palettes loaded (vis_ok), the mode
pk_game:
        nextreg OCC_MMU,PAGE_PIACCEL
        ld hl,(PI_MB+PIMB_CFG_QUIET)    ; (quiet, fill)
        ld (pk_sent),hl
        ld hl,PI_MB+PIMB_STATS
        ld de,pk_stats
        ld bc,6
        ldir
        ld a,(PI_MB+PIMB_PRESENT)
        ld (t_mark),a
        nextreg OCC_MMU,PAGE_OCC0
        ld hl,t_game
        call pd_send_str
        ld ix,pk_nums
        ld b,PK_NUMS
.n:     push bc
        ld l,(ix+0)                     ; its variable, its bytes
        ld h,(ix+1)
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        ld a,(ix+2)
        dec a
        jr nz,.w
        ld h,a
.w:     call decimal
        ld hl,digits
        call pd_send_str
        ld a," "
        call pd_tx
        ld de,3
        add ix,de
        pop bc
        djnz .n
        ld hl,t_game_end
        jp pd_send_str
pk_nums:
        dw pi_cfg_fill
        db 1
        dw pi_cfg_quiet
        db 1
        dw pk_sent+1
        db 1
        dw pk_sent
        db 1
        dw pi_frames
        db 2
        dw pi_timeouts
        db 2
        dw pk_stats
        db 2
        dw pk_stats+2
        db 2
        dw pk_stats+4
        db 2
        dw vision_owned                 ; the vision modes: owned (VIS_* bits),
        db 1
        dw vis_ok                       ;   the level's palettes loaded (1),
        db 1
        dw vision_mode                  ;   and the one in use; if the
        db 1                            ;   palettes aren't there, why
        dw vis_why                      ;   (vis_load: 1 open or read, with
        db 1                            ;   the error; 2 the size, read;
        dw vis_code                     ;   3 the header), and the file's
        db 2                            ;   size
        dw vis_fsize
        db 2
        dw vis_stall                    ; where its reads first stalled,
        db 2                            ;   and the tries again
        dw vis_retry
        db 1
PK_NUMS         equ ($-pk_nums)/3
        ASSERT PIMB_CFG_FILL == PIMB_CFG_QUIET+1
pk_sent:        dw 0
pk_stats:       ds 6
t_game:         db "echo 'GAME: MARK "
t_mark:         db "-; FILL, QUIET; SENT FILL, QUIET; PI FRAMES, MISSED; PI MS, FRAMES, ERRORS; "
                db "VISION OWNED, PALETTES, MODE, WHY NOT, CODE, FILE SIZE, STALLED AT, RETRIES: ", 0
t_game_end:     db "BUILT ", __DATE__, " ", __TIME__, "' > /ram/zpgame", 13, 0   ; (which game ran)

t_results:      dw t_saved_d, t_saved, t_no_times, t_no_pi, t_no_gather, t_no_file, t_no_write, t_lost
        ASSERT $ - t_results == 2*(PLOG_LOST+1)

        MACRO PK_TEXT text              ; a whole line, over the last one
.s:     db text
        ds DLS_W3 - ($ - .s), " "
        ASSERT $ - .s == DLS_W3
        db 0
        ENDM
t_start:        PK_TEXT " STARTING THE PI: 20 SECONDS..."
t_started:      PK_TEXT " PI STARTED: 9, PLAY 30S, 9, D"
t_too_soon:     PK_TEXT " NOT YET: PRESS 9 AND PLAY 30S"
t_failed:       PK_TEXT " PI FOUND, BUT IT DIDN'T START"
t_no_link:      PK_TEXT " PI STARTED, BUT NO SPI LINK"
t_look:         PK_TEXT " LOOKING FOR THE PI..."
t_read:         db " READING THE PI LOG: PART "
t_parts:        db "00000 ", 0
        ASSERT $ - t_read == DLS_W3 + 1
t_saved_d:      PK_TEXT " SAVED: D:/PIACCEL.LOG"
t_saved:        PK_TEXT " SAVED: SD CARD'S /PIACCEL.LOG"
t_no_times:     PK_TEXT " TIMING NOW: 9, PLAY 30S, 9, D"
t_no_pi:        PK_TEXT " NO ANSWER FROM THE PI"
t_no_gather:    PK_TEXT " THE PI DIDN'T GATHER ITS LOG"
t_no_file:      PK_TEXT " CAN'T MAKE PIACCEL.LOG"
t_no_write:     PK_TEXT " CAN'T WRITE: SD CARD FULL?"
t_lost:         PK_TEXT " PI STOPPED: LOG CUT SHORT"
