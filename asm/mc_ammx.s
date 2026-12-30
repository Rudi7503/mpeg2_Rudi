; asm/mc_ammx.s
; Apollo 68080 AMMX Motion Compensation for libmpeg2 (100% bit-exact memcmp==0)
; Exports 16 functions for mpeg2_mc_ammx:
;   MC_{put,avg}_{o,x,y,xy}_{16,8}_ammx(uint8_t *dest, const uint8_t *ref, int stride, int height)
;
; Touches only caller-saved d0, d1, a0, a1 (+ E0..E15).
; Assemble: vasmm68k_mot -Fhunk -m68080 -opt-speed

            section code,code

            xdef    _MC_put_o_16_ammx
            xdef    _MC_put_x_16_ammx
            xdef    _MC_put_y_16_ammx
            xdef    _MC_put_xy_16_ammx
            xdef    _MC_put_o_8_ammx
            xdef    _MC_put_x_8_ammx
            xdef    _MC_put_y_8_ammx
            xdef    _MC_put_xy_8_ammx

            xdef    _MC_avg_o_16_ammx
            xdef    _MC_avg_x_16_ammx
            xdef    _MC_avg_y_16_ammx
            xdef    _MC_avg_xy_16_ammx
            xdef    _MC_avg_o_8_ammx
            xdef    _MC_avg_x_8_ammx
            xdef    _MC_avg_y_8_ammx
            xdef    _MC_avg_xy_8_ammx

; Macro: load args dest->a0, ref->a1, stride->d0, height-1->d1
MC_PROLOG   macro
            movea.l 4(sp),a0
            movea.l 8(sp),a1
            move.l  12(sp),d0
            move.l  16(sp),d1
            subq.l  #1,d1
            endm

; Register-only entrypoints table: a0=dest, a1=ref, d0=stride, d1=height-1
            xdef    _mc_reg_table
            xdef    _mc_put_o_16_reg
            xdef    _mc_put_o_8_reg
            xdef    _mc_set_fast_mode

            section data,data
            cnop    0,4
_mc_reg_table:
            dc.l    _mc_put_o_16_reg,_mc_put_x_16_reg,_mc_put_y_16_reg,_mc_put_xy_16_reg
            dc.l    _mc_put_o_8_reg, _mc_put_x_8_reg, _mc_put_y_8_reg, _mc_put_xy_8_reg
            dc.l    _mc_avg_o_16_reg,_mc_avg_x_16_reg,_mc_avg_y_16_reg,_mc_avg_xy_16_reg
            dc.l    _mc_avg_o_8_reg, _mc_avg_x_8_reg, _mc_avg_y_8_reg, _mc_avg_xy_8_reg

            section code,code
; void mc_set_fast_mode(int fast) — 0=100% bit-exact (default), 1=visually identical fast XY MC
_mc_set_fast_mode:
            lea     _mc_reg_table,a0
            tst.l   4(sp)
            bne.s   .msf_on
            move.l  #_mc_put_xy_16_reg,12(a0)
            move.l  #_mc_put_xy_8_reg,28(a0)
            move.l  #_mc_avg_xy_16_reg,44(a0)
            move.l  #_mc_avg_xy_8_reg,60(a0)
            rts
.msf_on:
            move.l  #_mc_put_xy_16_fast_reg,12(a0)
            move.l  #_mc_put_xy_8_fast_reg,28(a0)
            move.l  #_mc_avg_xy_16_fast_reg,44(a0)
            move.l  #_mc_avg_xy_8_fast_reg,60(a0)
            rts

; Macro: exact avg4 of 8 bytes in E0, E1, E2, E3 -> E0
; Requires E15 = 0. Uses E4..E11 as scratch.
AVG4_8B     macro
            vperm   #$80818283,E0,E15,E4
            vperm   #$84858687,E0,E15,E5
            vperm   #$80818283,E1,E15,E6
            vperm   #$84858687,E1,E15,E7
            paddw   E6,E4,E4
            paddw   E7,E5,E5

            vperm   #$80818283,E2,E15,E8
            vperm   #$84858687,E2,E15,E9
            vperm   #$80818283,E3,E15,E10
            vperm   #$84858687,E3,E15,E11
            paddw   E10,E8,E8
            paddw   E11,E9,E9

            paddw   E8,E4,E4
            paddw   E9,E5,E5
            paddw.w #2,E4,E4
            paddw.w #2,E5,E5
            pmulh.w #16384,E4,E4
            pmulh.w #16384,E5,E5
            vperm   #$13579BDF,E4,E5,E0
            endm

; ---- PUT O ----
_MC_put_o_16_ammx:
            MC_PROLOG
_mc_put_o_16_reg:
            exg     a0,a1               ; a0 = ref (src), a1 = dest (dst)
            subi.l  #16,d0              ; (a0)+/(a1)+ already advance by 16
            cmpi.l  #15,d1
            bne.w   .po16_gen
            rept    15
            dc.w    $0ed8,$5419         ; AMMX MOVE16 (a0)+,(a1)+ (16B, unaligned-safe)
            adda.l  d0,a0
            adda.l  d0,a1
            endr
            dc.w    $0ed8,$5419         ; row 15 (no trailing adda)
            rts
.po16_gen:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1               ; pairs of rows (height is 8)
.loop:
            dc.w    $0ed8,$5419         ; AMMX MOVE16 (a0)+,(a1)+ (16B, unaligned-safe)
            adda.l  d0,a0
            adda.l  d0,a1
            dc.w    $0ed8,$5419         ; AMMX MOVE16 (a0)+,(a1)+
            adda.l  d0,a0
            adda.l  d0,a1
            dbra    d1,.loop
            rts

_MC_put_o_8_ammx:
            MC_PROLOG
_mc_put_o_8_reg:
            cmpi.l  #7,d1
            bne.w   .po8_gen
            ; 4-row grouped load/store (reduces DDR3 read/write turnarounds, zero loop overhead)
            load    (a1),E0
            load    (a1,d0.l),E1
            adda.l  d0,a1
            adda.l  d0,a1
            load    (a1),E2
            load    (a1,d0.l),E3
            adda.l  d0,a1
            adda.l  d0,a1
            store   E0,(a0)
            store   E1,(a0,d0.l)
            adda.l  d0,a0
            adda.l  d0,a0
            store   E2,(a0)
            store   E3,(a0,d0.l)
            adda.l  d0,a0
            adda.l  d0,a0

            load    (a1),E0
            load    (a1,d0.l),E1
            adda.l  d0,a1
            adda.l  d0,a1
            load    (a1),E2
            load    (a1,d0.l),E3
            store   E0,(a0)
            store   E1,(a0,d0.l)
            adda.l  d0,a0
            adda.l  d0,a0
            store   E2,(a0)
            store   E3,(a0,d0.l)
            rts
.po8_gen:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
.loop:
            load    (a1),E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            load    (a1),E1
            store   E1,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

; ---- AVG O ----
_MC_avg_o_16_ammx:
            MC_PROLOG
_mc_avg_o_16_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
.loop:
            load    (a1),E0
            load    8(a1),E1
            load    (a0),E2
            load    8(a0),E3
            pavgb   E2,E0,E0
            pavgb   E3,E1,E1
            store   E0,(a0)
            store   E1,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            load    (a1),E4
            load    8(a1),E5
            load    (a0),E6
            load    8(a0),E7
            pavgb   E6,E4,E4
            pavgb   E7,E5,E5
            store   E4,(a0)
            store   E5,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

_MC_avg_o_8_ammx:
            MC_PROLOG
_mc_avg_o_8_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
.loop:
            load    (a1),E0
            load    (a0),E1
            pavgb   E1,E0,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            load    (a1),E2
            load    (a0),E3
            pavgb   E3,E2,E2
            store   E2,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

; ---- PUT X ----
_MC_put_x_16_ammx:
            MC_PROLOG
_mc_put_x_16_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
.loop:
            load    (a1),E0
            load    1(a1),E1
            load    8(a1),E2
            load    9(a1),E3
            pavgb   E1,E0,E0
            pavgb   E3,E2,E2
            store   E0,(a0)
            store   E2,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            load    (a1),E4
            load    1(a1),E5
            load    8(a1),E6
            load    9(a1),E7
            pavgb   E5,E4,E4
            pavgb   E7,E6,E6
            store   E4,(a0)
            store   E6,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

_MC_put_x_8_ammx:
            MC_PROLOG
_mc_put_x_8_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
.loop:
            load    (a1),E0
            load    1(a1),E1
            pavgb   E1,E0,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            load    (a1),E2
            load    1(a1),E3
            pavgb   E3,E2,E2
            store   E2,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

; ---- AVG X ----
_MC_avg_x_16_ammx:
            MC_PROLOG
_mc_avg_x_16_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
.loop:
            load    (a1),E0
            load    1(a1),E1
            load    8(a1),E2
            load    9(a1),E3
            load    (a0),E4
            load    8(a0),E5
            pavgb   E1,E0,E0
            pavgb   E3,E2,E2
            pavgb   E4,E0,E0
            pavgb   E5,E2,E2
            store   E0,(a0)
            store   E2,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            load    (a1),E6
            load    1(a1),E7
            load    8(a1),E8
            load    9(a1),E9
            load    (a0),E10
            load    8(a0),E11
            pavgb   E7,E6,E6
            pavgb   E9,E8,E8
            pavgb   E10,E6,E6
            pavgb   E11,E8,E8
            store   E6,(a0)
            store   E8,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

_MC_avg_x_8_ammx:
            MC_PROLOG
_mc_avg_x_8_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
.loop:
            load    (a1),E0
            load    1(a1),E1
            load    (a0),E2
            pavgb   E1,E0,E0
            pavgb   E2,E0,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            load    (a1),E3
            load    1(a1),E4
            load    (a0),E5
            pavgb   E4,E3,E3
            pavgb   E5,E3,E3
            store   E3,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

; ---- PUT Y ----
_MC_put_y_16_ammx:
            MC_PROLOG
_mc_put_y_16_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1                   ; pairs of rows (ping-pong, zero paddw copies!)
            load    (a1),E0
            load    8(a1),E1
            adda.l  d0,a1
.loop:
            load    (a1),E2
            load    8(a1),E3
            pavgb   E2,E0,E0
            pavgb   E3,E1,E1
            store   E0,(a0)
            store   E1,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            load    (a1),E0
            load    8(a1),E1
            pavgb   E0,E2,E2
            pavgb   E1,E3,E3
            store   E2,(a0)
            store   E3,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

_MC_put_y_8_ammx:
            MC_PROLOG
_mc_put_y_8_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
            load    (a1),E0
            adda.l  d0,a1
.loop:
            load    (a1),E1
            pavgb   E1,E0,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            load    (a1),E0
            pavgb   E0,E1,E1
            store   E1,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

; ---- AVG Y ----
_MC_avg_y_16_ammx:
            MC_PROLOG
_mc_avg_y_16_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
            load    (a1),E0
            load    8(a1),E1
            adda.l  d0,a1
.loop:
            load    (a1),E2
            load    8(a1),E3
            pavgb   E2,E0,E0
            pavgb   E3,E1,E1
            load    (a0),E4
            load    8(a0),E5
            pavgb   E4,E0,E0
            pavgb   E5,E1,E1
            store   E0,(a0)
            store   E1,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            load    (a1),E0
            load    8(a1),E1
            pavgb   E0,E2,E2
            pavgb   E1,E3,E3
            load    (a0),E4
            load    8(a0),E5
            pavgb   E4,E2,E2
            pavgb   E5,E3,E3
            store   E2,(a0)
            store   E3,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

_MC_avg_y_8_ammx:
            MC_PROLOG
_mc_avg_y_8_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
            load    (a1),E0
            adda.l  d0,a1
.loop:
            load    (a1),E1
            pavgb   E1,E0,E0
            load    (a0),E2
            pavgb   E2,E0,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            load    (a1),E0
            pavgb   E0,E1,E1
            load    (a0),E2
            pavgb   E2,E1,E1
            store   E1,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

; ---- PUT XY & AVG XY (EXACT 8-wide byte formula, ZERO vperm/16-bit unpack!) ----
; Exact identity for all bytes a,b,c,d in [0..255]:
;   x1  = pavgb(a, b),  s1 = a ^ b
;   x2  = pavgb(c, d),  s2 = c ^ d
;   err = ((s1 | s2) & (x1 ^ x2)) & 0x0101010101010101
;   out = pavgb(x1, x2) - err   == (a + b + c + d + 2) >> 2   (100% bit-exact!)
; Macro: load 8 bytes at (\1) and (\2) -> X=\3 (pavgb), S=\4 (xor)
HPAIR_8B    macro
            load    \1,E0
            load    \2,E1
            pavgb   E1,E0,\3
            peor    E1,E0,\4
            endm

; Macro: exact avg4 from top (X=\1, S=\2) and bot (X=\3, S=\4) -> E0 (keeps bot in \3,\4!)
; Requires E15 = 0x0101010101010101. Uses E4, E5 as scratch.
AVG4_BYTE   macro
            por     \2,\4,E4
            peor    \1,\3,E5
            pand    E4,E5,E5
            pand    E15,E5,E5
            pavgb   \3,\1,E0
            psubusb E5,E0,E0
            endm

_MC_put_xy_16_ammx:
            MC_PROLOG
_mc_put_xy_16_reg:
            load    _mc_ones_01(pc),E15
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1                   ; pairs of rows (height is 8 or 16)
            HPAIR_8B (a1),1(a1),E8,E9       ; row 0 left
            HPAIR_8B 8(a1),9(a1),E10,E11    ; row 0 right
            adda.l  d0,a1
.loop:
            ; --- Row 1: load BOTH halves before any store (hides load latency + clean 16B burst store!) ---
            HPAIR_8B (a1),1(a1),E12,E13     ; row 1 left
            HPAIR_8B 8(a1),9(a1),E2,E3      ; row 1 right
            adda.l  d0,a1
            por     E9,E13,E4
            peor    E8,E12,E5
            pavgb   E12,E8,E0
            pand    E4,E5,E5
            pand    E15,E5,E5
            psubusb E5,E0,E0                ; E0 = left out
            por     E11,E3,E4
            peor    E10,E2,E5
            pavgb   E2,E10,E1
            pand    E4,E5,E5
            pand    E15,E5,E5
            psubusb E5,E1,E1                ; E1 = right out
            store   E0,(a0)
            store   E1,8(a0)
            adda.l  d0,a0

            ; --- Row 2: load BOTH halves before any store ---
            HPAIR_8B (a1),1(a1),E8,E9       ; row 2 left
            HPAIR_8B 8(a1),9(a1),E10,E11    ; row 2 right
            adda.l  d0,a1
            por     E13,E9,E4
            peor    E12,E8,E5
            pavgb   E8,E12,E0
            pand    E4,E5,E5
            pand    E15,E5,E5
            psubusb E5,E0,E0                ; E0 = left out
            por     E3,E11,E4
            peor    E2,E10,E5
            pavgb   E10,E2,E1
            pand    E4,E5,E5
            pand    E15,E5,E5
            psubusb E5,E1,E1                ; E1 = right out
            store   E0,(a0)
            store   E1,8(a0)
            adda.l  d0,a0
            dbra    d1,.loop
            rts

_MC_put_xy_8_ammx:
            MC_PROLOG
_mc_put_xy_8_reg:
            load    _mc_ones_01(pc),E15
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
            HPAIR_8B (a1),1(a1),E8,E9
            adda.l  d0,a1
.loop:
            HPAIR_8B (a1),1(a1),E12,E13
            AVG4_BYTE E8,E9,E12,E13
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            HPAIR_8B (a1),1(a1),E8,E9
            AVG4_BYTE E12,E13,E8,E9
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

; ---- AVG XY ----
_MC_avg_xy_16_ammx:
            MC_PROLOG
_mc_avg_xy_16_reg:
            load    _mc_ones_01(pc),E15
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
            HPAIR_8B (a1),1(a1),E8,E9
            HPAIR_8B 8(a1),9(a1),E10,E11
            adda.l  d0,a1
.loop:
            ; --- Row 1: preload dst (a0) EARLY + both src halves -> back-to-back 16B store! ---
            load    (a0),E6
            load    8(a0),E7
            HPAIR_8B (a1),1(a1),E12,E13
            HPAIR_8B 8(a1),9(a1),E2,E3
            adda.l  d0,a1
            por     E9,E13,E4
            peor    E8,E12,E5
            pavgb   E12,E8,E0
            pand    E4,E5,E5
            pand    E15,E5,E5
            psubusb E5,E0,E0
            pavgb   E6,E0,E0
            por     E11,E3,E4
            peor    E10,E2,E5
            pavgb   E2,E10,E1
            pand    E4,E5,E5
            pand    E15,E5,E5
            psubusb E5,E1,E1
            pavgb   E7,E1,E1
            store   E0,(a0)
            store   E1,8(a0)
            adda.l  d0,a0

            ; --- Row 2: preload dst (a0) EARLY + both src halves -> back-to-back 16B store! ---
            load    (a0),E6
            load    8(a0),E7
            HPAIR_8B (a1),1(a1),E8,E9
            HPAIR_8B 8(a1),9(a1),E10,E11
            adda.l  d0,a1
            por     E13,E9,E4
            peor    E12,E8,E5
            pavgb   E8,E12,E0
            pand    E4,E5,E5
            pand    E15,E5,E5
            psubusb E5,E0,E0
            pavgb   E6,E0,E0
            por     E3,E11,E4
            peor    E2,E10,E5
            pavgb   E10,E2,E1
            pand    E4,E5,E5
            pand    E15,E5,E5
            psubusb E5,E1,E1
            pavgb   E7,E1,E1
            store   E0,(a0)
            store   E1,8(a0)
            adda.l  d0,a0
            dbra    d1,.loop
            rts

_MC_avg_xy_8_ammx:
            MC_PROLOG
_mc_avg_xy_8_reg:
            load    _mc_ones_01(pc),E15
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
            HPAIR_8B (a1),1(a1),E8,E9
            adda.l  d0,a1
.loop:
            HPAIR_8B (a1),1(a1),E12,E13
            AVG4_BYTE E8,E9,E12,E13
            load    (a0),E4
            pavgb   E4,E0,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            HPAIR_8B (a1),1(a1),E8,E9
            AVG4_BYTE E12,E13,E8,E9
            load    (a0),E4
            pavgb   E4,E0,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

; ---- FAST XY (--fast quality switch: pavgb(pavgb(a,b), pavgb(c,d)), max +-1 LSB) ----
HPAIR_FAST  macro
            load    \1,E0
            load    \2,E1
            pavgb   E1,E0,\3
            endm

_mc_put_xy_16_fast_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
            HPAIR_FAST (a1),1(a1),E8
            HPAIR_FAST 8(a1),9(a1),E10
            adda.l  d0,a1
.loop:
            HPAIR_FAST (a1),1(a1),E12
            pavgb   E12,E8,E0
            store   E0,(a0)
            HPAIR_FAST 8(a1),9(a1),E2
            pavgb   E2,E10,E0
            store   E0,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            HPAIR_FAST (a1),1(a1),E8
            pavgb   E8,E12,E0
            store   E0,(a0)
            HPAIR_FAST 8(a1),9(a1),E10
            pavgb   E10,E2,E0
            store   E0,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

_mc_put_xy_8_fast_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
            HPAIR_FAST (a1),1(a1),E8
            adda.l  d0,a1
.loop:
            HPAIR_FAST (a1),1(a1),E12
            pavgb   E12,E8,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            HPAIR_FAST (a1),1(a1),E8
            pavgb   E8,E12,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

_mc_avg_xy_16_fast_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
            HPAIR_FAST (a1),1(a1),E8
            HPAIR_FAST 8(a1),9(a1),E10
            adda.l  d0,a1
.loop:
            HPAIR_FAST (a1),1(a1),E12
            pavgb   E12,E8,E0
            load    (a0),E4
            pavgb   E4,E0,E0
            store   E0,(a0)
            HPAIR_FAST 8(a1),9(a1),E2
            pavgb   E2,E10,E0
            load    8(a0),E4
            pavgb   E4,E0,E0
            store   E0,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            HPAIR_FAST (a1),1(a1),E8
            pavgb   E8,E12,E0
            load    (a0),E4
            pavgb   E4,E0,E0
            store   E0,(a0)
            HPAIR_FAST 8(a1),9(a1),E10
            pavgb   E10,E2,E0
            load    8(a0),E4
            pavgb   E4,E0,E0
            store   E0,8(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

_mc_avg_xy_8_fast_reg:
            addq.l  #1,d1
            lsr.l   #1,d1
            subq.l  #1,d1
            HPAIR_FAST (a1),1(a1),E8
            adda.l  d0,a1
.loop:
            HPAIR_FAST (a1),1(a1),E12
            pavgb   E12,E8,E0
            load    (a0),E4
            pavgb   E4,E0,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0

            HPAIR_FAST (a1),1(a1),E8
            pavgb   E8,E12,E0
            load    (a0),E4
            pavgb   E4,E0,E0
            store   E0,(a0)
            adda.l  d0,a1
            adda.l  d0,a0
            dbra    d1,.loop
            rts

            cnop    0,8
_mc_ones_01:
            dc.l    $01010101,$01010101
