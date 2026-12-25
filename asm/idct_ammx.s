; asm/idct_ammx.s
; Apollo 68080 AMMX 4-wide 8x8 2D-IDCT for libmpeg2
; Exports:
;   _mpeg2_idct_copy_ammx(int16_t *block, uint8_t *dest, int stride)
;   _mpeg2_idct_add_ammx(int last, int16_t *block, uint8_t *dest, int stride)
;
; Assemble: vasmm68k_mot -Fhunk -m68080 -opt-speed

            section code,code

            xdef    _mpeg2_idct_copy_ammx
            xdef    _mpeg2_idct_add_ammx
            xdef    _idct_copy_reg
            xdef    _idct_add_reg
            xdef    _idct_set_fast_mode

            section data,data
_g_idct_fast:
            dc.l    0

            section code,code
; void idct_set_fast_mode(int fast) — 0=100% bit-exact (default), 1=mismatch-relaxed sparse IDCT
_idct_set_fast_mode:
            move.l  4(sp),_g_idct_fast
            rts

; Macro: 4-wide 1D-IDCT for Row Pass (inputs in E16..E23, pre-scaled <<4 by libmpeg2)
; Overflow-free for full-scale DC up to 32640 (Y=255, U/V=128).
; Output is 0.5 * row_c in E16..E23.
; Args \1..\8 = scratch T0..T7 (must be even:odd pairs \1:\2, \3:\4, \5:\6, \7:\8)
IDCT_1D_ROW macro
            pmulh.w #16384,E16,\1
            paddw.w #1,\1,\1
            pmulh.w #16384,E18,\2
            bflyw   \2,\1,\3:\4             ; \3=t0, \4=t1

            pmulh.w #8864,E19,\5
            pmulh.w #21408,E17,\6
            paddw   \5,\6,\5                ; \5=t2
            pmulh.w #8864,E17,\6
            pmulh.w #21408,E19,\7
            psubw   \7,\6,\6                ; \6=t3

            bflyw   \5,\3,\1:\2             ; \1=a0, \2=a3
            bflyw   \6,\4,\3:\4             ; \3=a1, \4=a2

            pmulh.w #4520,E23,\5
            pmulh.w #22728,E20,\6
            paddw   \5,\6,\5                ; \5=u0
            pmulh.w #4520,E20,\6
            pmulh.w #22728,E23,\7
            psubw   \7,\6,\6                ; \6=u1
            pmulh.w #19264,E21,\7
            pmulh.w #12872,E22,\8
            paddw   \7,\8,\7                ; \7=u2
            pmulh.w #19264,E22,\8
            pmulh.w #12872,E21,E20
            psubw   E20,\8,\8               ; \8=u3

            bflyw   \7,\5,E20:E21           ; E20=b0, E21=u0'
            bflyw   \8,\6,E22:E23           ; E22=b3, E23=u1'

            bflyw   E23,E21,\5:\6           ; \5=u0'+u1', \6=u0'-u1'
            pmulh.w #23170,\5,\5
            paddw   \5,\5,\5                ; \5=b1
            pmulh.w #23170,\6,\6
            paddw   \6,\6,\6                ; \6=b2

            bflyw   E20,\1,E16:E17          ; E16=out[0], E17=out[7]
            bflyw   \5,\3,E18:E19           ; E18=out[1], E19=out[6]
            bflyw   \6,\4,E20:E21           ; E20=out[2], E21=out[5]
            bflyw   E22,\2,\7:\8            ; \7=out[3], \8=out[4]

            paddw.w #0,E17,E23              ; E23=out[7]
            paddw.w #0,E18,E17              ; E17=out[1]
            paddw.w #0,E20,E18              ; E18=out[2]
            paddw.w #0,E19,E22              ; E22=out[6]
            paddw.w #0,\7,E19               ; E19=out[3]
            paddw.w #0,\8,E20               ; E20=out[4] (E16=out[0], E21=out[5] stay!)
            endm

; Macro: 4-wide 1D-IDCT for Col Pass (input = 0.5 * row_c, scratch in E16..E23)
; Args \1..\8 = input X0..X7 (must be even:odd pairs \1:\2, \3:\4, \5:\6, \7:\8)
; Outputs land directly in butterfly order (zero extra register copies!):
;   out[0]=\1, out[7]=\2, out[1]=\3, out[6]=\4, out[2]=\5, out[5]=\6, out[3]=\7, out[4]=\8
IDCT_1D_COL macro
            pmulh.w #8192,\1,E16
            paddw.w #2,E16,E16
            pmulh.w #8192,\3,E17
            bflyw   E17,E16,E18:E19         ; E18=t0, E19=t1

            pmulh.w #8864,\4,E20
            pmulh.w #21408,\2,E21
            paddw   E20,E21,E20             ; E20=t2
            pmulh.w #8864,\2,E21
            pmulh.w #21408,\4,E22
            psubw   E22,E21,E21             ; E21=t3

            bflyw   E20,E18,E16:E17         ; E16=a0, E17=a3
            bflyw   E21,E19,E18:E19         ; E18=a1, E19=a2

            pmulh.w #4520,\8,E20
            pmulh.w #22728,\5,E21
            paddw   E20,E21,E20             ; E20=u0
            pmulh.w #4520,\5,E21
            pmulh.w #22728,\8,E22
            psubw   E22,E21,E21             ; E21=u1
            pmulh.w #19264,\6,E22
            pmulh.w #12872,\7,E23
            paddw   E22,E23,E22             ; E22=u2
            pmulh.w #19264,\7,E23
            pmulh.w #12872,\6,\5
            psubw   \5,E23,E23              ; E23=u3

            bflyw   E22,E20,\5:\6           ; \5=b0, \6=u0'
            bflyw   E23,E21,\7:\8           ; \7=b3, \8=u1'

            bflyw   \8,\6,E20:E21           ; E20=u0'+u1', E21=u0'-u1'
            pmulh.w #23170,E20,E20
            paddw   E20,E20,E20             ; E20=b1
            pmulh.w #23170,E21,E21
            paddw   E21,E21,E21             ; E21=b2

            bflyw   \5,E16,\1:\2            ; \1=a0+b0, \2=a0-b0
            bflyw   E20,E18,\3:\4           ; \3=a1+b1, \4=a1-b1
            bflyw   E21,E19,\5:\6           ; \5=a2+b2, \6=a2-b2
            bflyw   \7,E17,\7:\8            ; \7=a3+b3, \8=a3-b3

            pmulh.w #16384,\1,\1            ; out[0]
            pmulh.w #16384,\2,\2            ; out[7]
            pmulh.w #16384,\3,\3            ; out[1]
            pmulh.w #16384,\4,\4            ; out[6]
            pmulh.w #16384,\5,\5            ; out[2]
            pmulh.w #16384,\6,\6            ; out[5]
            pmulh.w #16384,\7,\7            ; out[3]
            pmulh.w #16384,\8,\8            ; out[4]
            endm

; Macro: Clamp 4x int16_t in \1 to [0..255]
CLAMP_U8_4  macro
            paddw.w #$8000,\1,\1
            psubusw.w #$8000,\1,\1
            paddusw.w #$FF00,\1,\1
            psubusw.w #$FF00,\1,\1
            endm

; Macro: Clamp 8 pixels (\1, \2) to [0..255], pack into E16, store to (a1), advance a1 += d0
STORE_COPY_ROW macro
            packuswb \1,\2,E16
            store   E16,(a1)
            adda.l  d0,a1
            endm

; Macro: Load 8 bytes from (a1), unpack with E23=0 into E17:E18, add \1/\2, clamp, pack, store
STORE_ADD_ROW macro
            load    (a1),E16
            vperm   #$80818283,E16,E23,E17
            vperm   #$84858687,E16,E23,E18
            paddw   E17,\1,\1
            paddw   E18,\2,\2
            packuswb \1,\2,E16
            store   E16,(a1)
            adda.l  d0,a1
            endm

; void mpeg2_idct_copy_ammx(int16_t *block, uint8_t *dest, int stride)
_mpeg2_idct_copy_ammx:
            movea.l 4(sp),a0
            movea.l 8(sp),a1
            move.l  12(sp),d0
; Register-only entry: a0=block, a1=dest, d0=stride (touches only d0,d1,a0,a1,E0..E23)
_idct_copy_reg:
            tst.l   _g_idct_fast
            bne.w   _idct_copy_fast_reg
idct_full_copy_go:
            ; Deep profile proved dc-only=0.0% and r2=0=1.3%-3.1% due to mismatch bit block[63]=16.
            ; Skip the 16x/32x or.l scan completely and stream directly into the 2D-IDCT core!
            load    0(a0),E0
            load    8(a0),E8
            load    16(a0),E1
            load    24(a0),E9
            load    32(a0),E2
            load    40(a0),E10
            load    48(a0),E3
            load    56(a0),E11
            load    64(a0),E4
            load    72(a0),E12
            load    80(a0),E5
            load    88(a0),E13
            load    96(a0),E6
            load    104(a0),E14
            load    112(a0),E7
            load    120(a0),E15

            peor    E23,E23,E23
            store   E23,0(a0)
            store   E23,8(a0)
            store   E23,16(a0)
            store   E23,24(a0)
            store   E23,32(a0)
            store   E23,40(a0)
            store   E23,48(a0)
            store   E23,56(a0)
            store   E23,64(a0)
            store   E23,72(a0)
            store   E23,80(a0)
            store   E23,88(a0)
            store   E23,96(a0)
            store   E23,104(a0)
            store   E23,112(a0)
            store   E23,120(a0)

            transhi E0-E3,E16:E17
            translo E0-E3,E18:E19
            transhi E8-E11,E20:E21
            translo E8-E11,E22:E23
            IDCT_1D_ROW E0,E1,E2,E3,E8,E9,E10,E11
            transhi E16-E19,E0:E1
            translo E16-E19,E2:E3
            transhi E20-E23,E8:E9
            translo E20-E23,E10:E11

            transhi E4-E7,E16:E17
            translo E4-E7,E18:E19
            transhi E12-E15,E20:E21
            translo E12-E15,E22:E23
            IDCT_1D_ROW E4,E5,E6,E7,E12,E13,E14,E15
            transhi E16-E19,E4:E5
            translo E16-E19,E6:E7
            transhi E20-E23,E12:E13
            translo E20-E23,E14:E15

            IDCT_1D_COL E0,E1,E2,E3,E4,E5,E6,E7
            IDCT_1D_COL E8,E9,E10,E11,E12,E13,E14,E15

            STORE_COPY_ROW E0,E8            ; row 0
            STORE_COPY_ROW E2,E10           ; row 1
            STORE_COPY_ROW E4,E12           ; row 2
            STORE_COPY_ROW E6,E14           ; row 3
            STORE_COPY_ROW E7,E15           ; row 4
            STORE_COPY_ROW E5,E13           ; row 5
            STORE_COPY_ROW E3,E11           ; row 6
            STORE_COPY_ROW E1,E9            ; row 7
            rts

; Mismatch-relaxed sparse _idct_copy_fast_reg (ignores block[63]=16 mismatch bit!)
_idct_copy_fast_reg:
            move.l  64(a0),d1
            or.l    68(a0),d1
            or.l    72(a0),d1
            or.l    76(a0),d1
            or.l    80(a0),d1
            or.l    84(a0),d1
            or.l    88(a0),d1
            or.l    92(a0),d1
            or.l    96(a0),d1
            or.l    100(a0),d1
            or.l    104(a0),d1
            or.l    108(a0),d1
            or.l    112(a0),d1
            or.l    116(a0),d1
            or.l    120(a0),d1
            or.w    124(a0),d1          ; ignore block[63] at 126(a0)!
            bne.w   idct_full_copy_go

            ; Rows 4..7 empty (except possibly mismatch bit): clear block[63]
            clr.w   126(a0)
            move.w  2(a0),d1
            or.l    4(a0),d1
            or.l    8(a0),d1
            or.l    12(a0),d1
            or.l    16(a0),d1
            or.l    20(a0),d1
            or.l    24(a0),d1
            or.l    28(a0),d1
            or.l    32(a0),d1
            or.l    36(a0),d1
            or.l    40(a0),d1
            or.l    44(a0),d1
            or.l    48(a0),d1
            or.l    52(a0),d1
            or.l    56(a0),d1
            or.l    60(a0),d1
            bne.w   .cf_r2z

            ; DC-only copy!
            move.w  (a0),d1
            clr.w   (a0)
            ext.l   d1
            addi.l  #64,d1
            asr.l   #7,d1
            bpl.s   .cf_pos
            moveq   #0,d1
.cf_pos:
            cmpi.l  #255,d1
            ble.s   .cf_ok
            move.l  #255,d1
.cf_ok:
            vperm   #$77777777,d1,d1,E0
            store   E0,(a1)
            adda.l  d0,a1
            store   E0,(a1)
            adda.l  d0,a1
            store   E0,(a1)
            adda.l  d0,a1
            store   E0,(a1)
            adda.l  d0,a1
            store   E0,(a1)
            adda.l  d0,a1
            store   E0,(a1)
            adda.l  d0,a1
            store   E0,(a1)
            adda.l  d0,a1
            store   E0,(a1)
            rts

.cf_r2z:
            load    0(a0),E0
            load    8(a0),E8
            load    16(a0),E1
            load    24(a0),E9
            load    32(a0),E2
            load    40(a0),E10
            load    48(a0),E3
            load    56(a0),E11
            peor    E23,E23,E23
            store   E23,0(a0)
            store   E23,8(a0)
            store   E23,16(a0)
            store   E23,24(a0)
            store   E23,32(a0)
            store   E23,40(a0)
            store   E23,48(a0)
            store   E23,56(a0)
            transhi E0-E3,E16:E17
            translo E0-E3,E18:E19
            transhi E8-E11,E20:E21
            translo E8-E11,E22:E23
            IDCT_1D_ROW E0,E1,E2,E3,E8,E9,E10,E11
            transhi E16-E19,E0:E1
            translo E16-E19,E2:E3
            transhi E20-E23,E8:E9
            translo E20-E23,E10:E11
            peor    E4,E4,E4
            peor    E5,E5,E5
            peor    E6,E6,E6
            peor    E7,E7,E7
            peor    E12,E12,E12
            peor    E13,E13,E13
            peor    E14,E14,E14
            peor    E15,E15,E15
            IDCT_1D_COL E0,E1,E2,E3,E4,E5,E6,E7
            IDCT_1D_COL E8,E9,E10,E11,E12,E13,E14,E15
            STORE_COPY_ROW E0,E8
            STORE_COPY_ROW E2,E10
            STORE_COPY_ROW E4,E12
            STORE_COPY_ROW E6,E14
            STORE_COPY_ROW E7,E15
            STORE_COPY_ROW E5,E13
            STORE_COPY_ROW E3,E11
            STORE_COPY_ROW E1,E9
            rts

; void mpeg2_idct_add_ammx(int last, int16_t *block, uint8_t *dest, int stride)
; Touches only caller-saved d0, d1, a0, a1 (+ E0..E23)
_mpeg2_idct_add_ammx:
            move.l  4(sp),d1
            movea.l 8(sp),a0
            movea.l 12(sp),a1
            move.l  16(sp),d0
; Register-only entry: d1=last, a0=block, a1=dest, d0=stride (touches only d0,d1,a0,a1,E0..E23)
_idct_add_reg:
            tst.l   _g_idct_fast
            bne.w   _idct_add_fast_reg
            cmpi.l  #129,d1
            bne.s   idct_full_add
            move.w  (a0),d1
            andi.w  #$0070,d1
            cmpi.w  #$0040,d1
            beq.s   idct_full_add

idct_dc_add_do:
            move.w  (a0),d1
            ext.l   d1
            addi.l  #64,d1
            asr.l   #7,d1
            clr.w   (a0)
            clr.w   126(a0)

            tst.w   d1
            bmi.s   .dc_neg
            vperm   #$77777777,d1,d1,E0
            moveq   #7,d1
.dc_pos_loop:
            load    (a1),E1
            paddusb E0,E1,E1
            store   E1,(a1)
            adda.l  d0,a1
            dbra    d1,.dc_pos_loop
            rts

.dc_neg:
            neg.w   d1
            vperm   #$77777777,d1,d1,E0
            moveq   #7,d1
.dc_neg_loop:
            load    (a1),E1
            psubusb E0,E1,E1
            store   E1,(a1)
            adda.l  d0,a1
            dbra    d1,.dc_neg_loop
            rts

idct_full_add:
            ; Deep profile proved r2=0=1.4%-3.8% due to mismatch bit block[63]=16.
            ; Skip the 16x or.l scan completely and stream directly into the 2D-IDCT core!
            load    0(a0),E0
            load    8(a0),E8
            load    16(a0),E1
            load    24(a0),E9
            load    32(a0),E2
            load    40(a0),E10
            load    48(a0),E3
            load    56(a0),E11
            load    64(a0),E4
            load    72(a0),E12
            load    80(a0),E5
            load    88(a0),E13
            load    96(a0),E6
            load    104(a0),E14
            load    112(a0),E7
            load    120(a0),E15

            peor    E23,E23,E23
            store   E23,0(a0)
            store   E23,8(a0)
            store   E23,16(a0)
            store   E23,24(a0)
            store   E23,32(a0)
            store   E23,40(a0)
            store   E23,48(a0)
            store   E23,56(a0)
            store   E23,64(a0)
            store   E23,72(a0)
            store   E23,80(a0)
            store   E23,88(a0)
            store   E23,96(a0)
            store   E23,104(a0)
            store   E23,112(a0)
            store   E23,120(a0)

            transhi E0-E3,E16:E17
            translo E0-E3,E18:E19
            transhi E8-E11,E20:E21
            translo E8-E11,E22:E23
            IDCT_1D_ROW E0,E1,E2,E3,E8,E9,E10,E11
            transhi E16-E19,E0:E1
            translo E16-E19,E2:E3
            transhi E20-E23,E8:E9
            translo E20-E23,E10:E11

            transhi E4-E7,E16:E17
            translo E4-E7,E18:E19
            transhi E12-E15,E20:E21
            translo E12-E15,E22:E23
            IDCT_1D_ROW E4,E5,E6,E7,E12,E13,E14,E15
            transhi E16-E19,E4:E5
            translo E16-E19,E6:E7
            transhi E20-E23,E12:E13
            translo E20-E23,E14:E15

            IDCT_1D_COL E0,E1,E2,E3,E4,E5,E6,E7
            IDCT_1D_COL E8,E9,E10,E11,E12,E13,E14,E15
            peor    E23,E23,E23

            STORE_ADD_ROW E0,E8             ; row 0
            STORE_ADD_ROW E2,E10            ; row 1
            STORE_ADD_ROW E4,E12            ; row 2
            STORE_ADD_ROW E6,E14            ; row 3
            STORE_ADD_ROW E7,E15            ; row 4
            STORE_ADD_ROW E5,E13            ; row 5
            STORE_ADD_ROW E3,E11            ; row 6
            STORE_ADD_ROW E1,E9             ; row 7
            rts

; Mismatch-relaxed sparse _idct_add_fast_reg (ignores block[63]=16 mismatch bit!)
_idct_add_fast_reg:
            cmpi.l  #129,d1
            beq.w   idct_dc_add_do
            move.l  64(a0),d1
            or.l    68(a0),d1
            or.l    72(a0),d1
            or.l    76(a0),d1
            or.l    80(a0),d1
            or.l    84(a0),d1
            or.l    88(a0),d1
            or.l    92(a0),d1
            or.l    96(a0),d1
            or.l    100(a0),d1
            or.l    104(a0),d1
            or.l    108(a0),d1
            or.l    112(a0),d1
            or.l    116(a0),d1
            or.l    120(a0),d1
            or.w    124(a0),d1          ; ignore block[63] at 126(a0)!
            bne.w   idct_full_add

            clr.w   126(a0)
            move.w  2(a0),d1
            or.l    4(a0),d1
            or.l    8(a0),d1
            or.l    12(a0),d1
            or.l    16(a0),d1
            or.l    20(a0),d1
            or.l    24(a0),d1
            or.l    28(a0),d1
            or.l    32(a0),d1
            or.l    36(a0),d1
            or.l    40(a0),d1
            or.l    44(a0),d1
            or.l    48(a0),d1
            or.l    52(a0),d1
            or.l    56(a0),d1
            or.l    60(a0),d1
            beq.w   idct_dc_add_do

            ; Rows 4..7 empty: skip 8x load, 8x store, Row Pass 2!
            load    0(a0),E0
            load    8(a0),E8
            load    16(a0),E1
            load    24(a0),E9
            load    32(a0),E2
            load    40(a0),E10
            load    48(a0),E3
            load    56(a0),E11
            peor    E23,E23,E23
            store   E23,0(a0)
            store   E23,8(a0)
            store   E23,16(a0)
            store   E23,24(a0)
            store   E23,32(a0)
            store   E23,40(a0)
            store   E23,48(a0)
            store   E23,56(a0)
            transhi E0-E3,E16:E17
            translo E0-E3,E18:E19
            transhi E8-E11,E20:E21
            translo E8-E11,E22:E23
            IDCT_1D_ROW E0,E1,E2,E3,E8,E9,E10,E11
            transhi E16-E19,E0:E1
            translo E16-E19,E2:E3
            transhi E20-E23,E8:E9
            translo E20-E23,E10:E11
            peor    E4,E4,E4
            peor    E5,E5,E5
            peor    E6,E6,E6
            peor    E7,E7,E7
            peor    E12,E12,E12
            peor    E13,E13,E13
            peor    E14,E14,E14
            peor    E15,E15,E15
            IDCT_1D_COL E0,E1,E2,E3,E4,E5,E6,E7
            IDCT_1D_COL E8,E9,E10,E11,E12,E13,E14,E15
            peor    E23,E23,E23
            STORE_ADD_ROW E0,E8
            STORE_ADD_ROW E2,E10
            STORE_ADD_ROW E4,E12
            STORE_ADD_ROW E6,E14
            STORE_ADD_ROW E7,E15
            STORE_ADD_ROW E5,E13
            STORE_ADD_ROW E3,E11
            STORE_ADD_ROW E1,E9
            rts
