; asm/vlc_68080.s
; Apollo 68080 optimized get_non_intra_block() for libmpeg2 (100% bit-exact)
; int get_non_intra_block_68080(mpeg2_decoder_t *decoder, const uint16_t *quant_matrix);
;
; Assemble: vasmm68k_mot -Fhunk -m68080 -opt-speed

            section code,code

            xdef    _get_non_intra_block_68080
            xdef    _get_intra_block_B14_68080
            xdef    _get_intra_block_B15_68080
            xdef    _vlc_non_intra_reg
            xdef    _vlc_b14_reg
            xdef    _vlc_b15_reg
            xdef    _vlc_set_fast_mode

            section data,data
_g_vlc_fast:
            dc.l    0

            section code,code
; void vlc_set_fast_mode(int fast) — 0=100% bit-exact (default), 1=deferred AMMX pmull dequant
_vlc_set_fast_mode:
            move.l  4(sp),_g_vlc_fast
            rts

            xref    _DCT_13
            xref    _DCT_15
            xref    _DCT_16

; NEEDBITS macro: d0=bit_buf, d1=bits, a0=bit_ptr, d4=scratch
NEEDBITS_M  macro
            tst.l   d1
            ble.s   .nb_done\@
            moveq   #0,d4
            move.w  (a0)+,d4
            lsl.l   d1,d4
            or.l    d4,d0
            moveq   #16,d4
            sub.l   d4,d1
.nb_done\@:
            endm

; TAB_LOOKUP macro: \1=table_sym, \2=shift_right, \3=sub_offset
TAB_LOOKUP  macro
            move.l  d0,d4
            moveq   #\2,d5
            lsr.l   d5,d4
            ifne    \3
            subi.l  #\3,d4
            endif
            lsl.l   #2,d4
            lea     \1,a5
            adda.l  d4,a5
            endm

; FAST_TAB_7 macro: top 5 bits * 4 using immediate rol.l #7 (eliminates moveq #25,d5!)
FAST_TAB_7  macro
            move.l  d0,d4
            rol.l   #7,d4
            andi.l  #$7C,d4
            lea     (\1,d4.l),a5
            endm

; FAST_TAB macro: \1=base_reg, top 10 bits * 4 using 68080 fast BFEXTU (2 ops instead of 5!)
FAST_TAB    macro
            bfextu  d0{0:10},d4
            lea     (\1,d4.l*4),a5
            endm

_get_non_intra_block_68080:
            movem.l d2-d7/a2-a6,-(sp)
            ; 11 regs = 44B + 4B ret = 48(sp)
            movea.l 48(sp),a4           ; a4 = decoder
            movea.l 52(sp),a3           ; a3 = quant_matrix
            move.l  (a4),d0             ; d0 = bit_buf
            move.l  4(a4),d1            ; d1 = bits
            movea.l 8(a4),a0            ; a0 = bit_ptr
            lea     208(a4),a1          ; a1 = dest (decoder->DCTblock)
            movea.l 16816(a4),a2        ; a2 = scan (decoder->scan)
            moveq   #64,d7              ; d7 = 64 constant for cmp.l d7,d2
            bsr.s   _vlc_non_intra_reg
            move.l  d0,(a4)             ; decoder->bitstream_buf
            move.l  d1,4(a4)            ; decoder->bitstream_bits
            move.l  a0,8(a4)            ; decoder->bitstream_ptr
            move.l  d2,d0               ; return i
            movem.l (sp)+,d2-d7/a2-a6
            rts

; Register-only entry: d0=bit_buf, d1=bits, a0=bit_ptr, a1=DCTblock, a2=scan, a3=quant_matrix, d7=64
; Clobbers: d2-d6, a5, a6. Returns: d0/d1/a0 updated, d2 = i (last).
            cnop    0,16
_vlc_non_intra_reg:
            tst.l   _g_vlc_fast
            bne.w   _vlc_non_intra_fast_reg
vlc_ni_exact:
            lea     _DCT_B14AC_10FAST,a6 ; combined 10-bit B14AC+B14_8+B14_10 LUT (4KB)
            moveq   #-1,d2              ; d2 = i = -1
            moveq   #-1,d3              ; d3 = mismatch = -1

            NEEDBITS_M
            lea     _DCT_B14DC_8FAST,a5 ; first-coeff 8-bit lookup (no $28000000 branch!)
            move.l  d0,d4
            swap    d4
            lsr.w   #6,d4
            andi.w  #$3FC,d4
            adda.w  d4,a5
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            bge.w   .ni_slow_or_done
            bra.s   .normal_code

.loop:
            FAST_TAB a6,20,$FFC         ; single 10-bit lookup!
            moveq   #0,d4
            move.b  (a5),d4             ; tab->run (or 255 for <$04000000)
            add.l   d4,d2               ; i += tab->run
            cmp.l   d7,d2
            bge.w   .ni_slow_or_done

.normal_code:
            move.b  (a2,d2.l),d4        ; j = scan[i] (upper 24 bits of d4 are already 0!)
            moveq   #0,d5
            move.b  2(a5),d5            ; tab->len
            add.l   d4,d4               ; j * 2 (hides d5 load latency)
            lsl.l   d5,d0               ; bit_buf <<= tab->len
            move.w  (a3,d4.l),d6        ; quant_matrix[j] (issued early!)
            addq.l  #1,d5
            add.l   d5,d1               ; bits += tab->len + 1
            moveq   #0,d5
            move.b  3(a5),d5            ; precomputed 2 * tab->level + 1 (in B14 LUT byte 3!)
.have_2l1:
            mulu.w  d6,d5               ; (2*level+1) * quant_matrix[j] (d6 upper ignored)
            lsr.l   #1,d5               ; (>>5)<<4 == (>>1)&~15
            andi.w  #$FFF0,d5
            cmpi.l  #32752,d5           ; fast saturate check (2047 << 4)
            bhi.s   .n_sat_slow
            tst.l   d0                  ; SBITS(bit_buf, 1)
            bpl.s   .n_sat_ok
            neg.l   d5
.n_sat_ok:
            move.w  d5,(a1,d4.l)        ; dest[j] = val
            eor.l   d5,d3               ; mismatch ^= val
            add.l   d0,d0               ; bit_buf <<= 1
            tst.l   d1
            ble.s   .loop               ; 1 taken branch when bits <= 0!
            moveq   #0,d4
            move.w  (a0)+,d4
            lsl.l   d1,d4
            or.l    d4,d0
            moveq   #16,d4
            sub.l   d4,d1
            bra.s   .loop
.n_sat_slow:
            tst.l   d0
            bmi.s   .n_sat_neg
            move.l  #32752,d5           ; 2047 << 4
            bra.s   .n_sat_ok
.n_sat_neg:
            move.l  #-32768,d5          ; -2048 << 4
            bra.s   .n_sat_ok

.ni_slow_or_done:
            cmpi.w  #255,d4
            bne.s   .ni_check_esc
            sub.l   d4,d2
            cmpi.l  #$02000000,d0
            blo.w   .lt_0200
            FAST_TAB a6,20,$FFC
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .normal_code
            bra.w   .done
.ni_check_esc:
            cmpi.w  #65,d4
            bne.w   .done

            ; Escape code: i += UBITS(bit_buf << 6, 6) - 64
            move.l  d0,d4
            lsl.l   #6,d4
            moveq   #26,d5
            lsr.l   d5,d4
            moveq   #64,d5
            sub.l   d5,d4
            add.l   d4,d2
            cmp.l   d7,d2
            bge.w   .done

            lsl.l   #8,d0
            lsl.l   #4,d0
            moveq   #12,d5
            add.l   d5,d1
            NEEDBITS_M
            moveq   #0,d4
            move.b  (a2,d2.l),d4        ; j = scan[i] (after NEEDBITS_M!)

            move.l  d0,d5
            moveq   #20,d6
            asr.l   d6,d5               ; SBITS(bit_buf, 12)
            tst.l   d0
            bpl.s   .esc_p
            subq.l  #1,d5               ; + SBITS(bit_buf, 1)
.esc_p:
            add.l   d5,d5
            addq.l  #1,d5               ; 2*(...) + 1
            add.l   d4,d4               ; j * 2
            moveq   #0,d6
            move.w  (a3,d4.l),d6        ; quant_matrix[j]
            muls.l  d6,d5               ; val * quant_matrix[j]
            tst.l   d5
            bpl.s   .esc_div
            addi.l  #31,d5
.esc_div:
            asr.l   #5,d5               ; / 32
            asl.l   #4,d5               ; val <<= 4
            move.w  d5,d6
            ext.l   d6
            cmp.l   d5,d6
            beq.s   .e_sat_ok
            tst.l   d5
            bmi.s   .e_sat_neg
            move.l  #32752,d5
            bra.s   .e_sat_ok
.e_sat_neg:
            move.l  #-32768,d5
.e_sat_ok:
            move.w  d5,(a1,d4.l)
            eor.l   d5,d3
            lsl.l   #8,d0
            lsl.l   #4,d0
            moveq   #12,d5
            add.l   d5,d1
            NEEDBITS_M
            bra.w   .loop

.lt_0200:
            cmpi.l  #$00800000,d0
            blo.s   .lt_0080
            TAB_LOOKUP _DCT_13,19,16
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .normal_code_slow
            bra.w   .done

.lt_0080:
            cmpi.l  #$00200000,d0
            blo.s   .lt_0020
            TAB_LOOKUP _DCT_15,17,16
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .normal_code_slow
            bra.w   .done

.normal_code_slow:
            move.b  (a2,d2.l),d4        ; j = scan[i]
            moveq   #0,d5
            move.b  2(a5),d5            ; tab->len
            add.l   d4,d4
            lsl.l   d5,d0
            move.w  (a3,d4.l),d6
            addq.l  #1,d5
            add.l   d5,d1
            moveq   #0,d5
            move.b  1(a5),d5
            add.l   d5,d5
            addq.l  #1,d5
            bra.w   .have_2l1

.lt_0020:
            TAB_LOOKUP _DCT_16,16,0
            swap    d0
            clr.w   d0                  ; bit_buf <<= 16
            moveq   #0,d4
            move.w  (a0)+,d4
            moveq   #16,d5
            add.l   d1,d5
            lsl.l   d5,d4
            or.l    d4,d0
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .normal_code_slow

.done:
            andi.l  #16,d3
            eor.w   d3,126(a1)          ; dest[63] ^= mismatch & 16
            moveq   #0,d5
            move.b  2(a5),d5            ; tab->len
            lsl.l   d5,d0
            add.l   d5,d1
            rts

; void get_intra_block_B15_68080(mpeg2_decoder_t *decoder, const uint16_t *quant_matrix);
_get_intra_block_B15_68080:
            movem.l d2-d7/a2-a6,-(sp)
            movea.l 48(sp),a4           ; a4 = decoder
            movea.l 52(sp),a3           ; a3 = quant_matrix
            move.l  (a4),d0             ; d0 = bit_buf
            move.l  4(a4),d1            ; d1 = bits
            movea.l 8(a4),a0            ; a0 = bit_ptr
            lea     208(a4),a1          ; a1 = dest (decoder->DCTblock)
            movea.l 16816(a4),a2        ; a2 = scan (decoder->scan)
            moveq   #64,d7              ; d7 = 64
            bsr.s   _vlc_b15_reg
            move.l  d0,(a4)
            move.l  d1,4(a4)
            move.l  a0,8(a4)
            movem.l (sp)+,d2-d7/a2-a6
            rts

; Register-only entry: d0=bit_buf, d1=bits, a0=bit_ptr, a1=DCTblock, a2=scan, a3=quant_matrix, d7=64
; Clobbers: d2-d6, a5, a6. Returns: d0/d1/a0 updated.
            cnop    0,16
_vlc_b15_reg:
            lea     _DCT_B15_10FAST,a6  ; combined 10-bit B15_8+B15_10 LUT (4KB)
            moveq   #0,d2               ; d2 = i = 0
            move.w  (a1),d3
            ext.l   d3
            not.l   d3                  ; d3 = mismatch = ~dest[0]

            NEEDBITS_M

.b15_loop:
            FAST_TAB a6,20,$FFC         ; single 10-bit lookup!
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            bge.s   .b15_slow_or_done

.b15_normal:
            move.b  (a2,d2.l),d4        ; j = scan[i] (upper 24 bits of d4 are already 0!)
            moveq   #0,d5
            move.b  2(a5),d5            ; tab->len
            add.l   d4,d4               ; j * 2
            lsl.l   d5,d0
            move.w  (a3,d4.l),d6        ; quant_matrix[j] (issued early!)
            addq.l  #1,d5
            add.l   d5,d1               ; bits += tab->len + 1
            moveq   #0,d5
            move.b  1(a5),d5            ; tab->level
            mulu.w  d6,d5               ; tab->level * quant_matrix[j] (d6 upper ignored)
            andi.w  #$FFF0,d5           ; (>>4)<<4 == &~15
            cmpi.l  #32752,d5           ; fast saturate check (2047 << 4)
            bhi.s   .b15_sat_slow
            tst.l   d0
            bpl.s   .b15_nsat_ok
            neg.l   d5
.b15_nsat_ok:
            move.w  d5,(a1,d4.l)
            eor.l   d5,d3
            add.l   d0,d0
            tst.l   d1
            ble.s   .b15_loop           ; 1 taken branch when bits <= 0!
            moveq   #0,d4
            move.w  (a0)+,d4
            lsl.l   d1,d4
            or.l    d4,d0
            moveq   #16,d4
            sub.l   d4,d1
            bra.s   .b15_loop
.b15_sat_slow:
            tst.l   d0
            bmi.s   .b15_nsat_neg
            move.l  #32752,d5
            bra.s   .b15_nsat_ok
.b15_nsat_neg:
            move.l  #-32768,d5
            bra.s   .b15_nsat_ok

.b15_slow_or_done:
            cmpi.w  #255,d4
            bne.s   .b15_escape
            sub.l   d4,d2
            bra.w   .b15_lt_0200
.b15_escape:
            move.l  d0,d4
            lsl.l   #6,d4
            moveq   #26,d5
            lsr.l   d5,d4
            moveq   #64,d5
            sub.l   d5,d4
            add.l   d4,d2
            cmp.l   d7,d2
            bge.w   .b15_done

            lsl.l   #8,d0
            lsl.l   #4,d0
            moveq   #12,d5
            add.l   d5,d1
            NEEDBITS_M
            moveq   #0,d4
            move.b  (a2,d2.l),d4        ; j = scan[i]

            move.l  d0,d5
            moveq   #20,d6
            asr.l   d6,d5               ; SBITS(bit_buf, 12)
            add.l   d4,d4               ; j * 2
            moveq   #0,d6
            move.w  (a3,d4.l),d6        ; quant_matrix[j]
            muls.l  d6,d5               ; val * quant_matrix[j]
            tst.l   d5
            bpl.s   .b15_ediv
            moveq   #15,d6
            add.l   d6,d5
.b15_ediv:
            asr.l   #4,d5               ; / 16
            asl.l   #4,d5               ; val <<= 4
            move.w  d5,d6
            ext.l   d6
            cmp.l   d5,d6
            beq.s   .b15_esat_ok
            tst.l   d5
            bmi.s   .b15_esat_neg
            move.l  #32752,d5
            bra.s   .b15_esat_ok
.b15_esat_neg:
            move.l  #-32768,d5
.b15_esat_ok:
            move.w  d5,(a1,d4.l)
            eor.l   d5,d3
            lsl.l   #8,d0
            lsl.l   #4,d0
            moveq   #12,d5
            add.l   d5,d1
            NEEDBITS_M
            bra.w   .b15_loop

.b15_lt_0200:
            cmpi.l  #$00800000,d0
            blo.s   .b15_lt_0080
            TAB_LOOKUP _DCT_13,19,16
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .b15_normal
            bra.w   .b15_done

.b15_lt_0080:
            cmpi.l  #$00200000,d0
            blo.s   .b15_lt_0020
            TAB_LOOKUP _DCT_15,17,16
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .b15_normal
            bra.w   .b15_done

.b15_lt_0020:
            TAB_LOOKUP _DCT_16,16,0
            swap    d0
            clr.w   d0
            moveq   #0,d4
            move.w  (a0)+,d4
            moveq   #16,d5
            add.l   d1,d5
            lsl.l   d5,d4
            or.l    d4,d0
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .b15_normal

.b15_done:
            andi.l  #16,d3
            eor.w   d3,126(a1)
            moveq   #0,d5
            move.b  2(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1
            rts

; void get_intra_block_B14_68080(mpeg2_decoder_t *decoder, const uint16_t *quant_matrix);
_get_intra_block_B14_68080:
            movem.l d2-d7/a2-a6,-(sp)
            movea.l 48(sp),a4
            movea.l 52(sp),a3
            move.l  (a4),d0
            move.l  4(a4),d1
            movea.l 8(a4),a0
            lea     208(a4),a1
            movea.l 16816(a4),a2
            moveq   #64,d7
            bsr.s   _vlc_b14_reg
            move.l  d0,(a4)
            move.l  d1,4(a4)
            move.l  a0,8(a4)
            movem.l (sp)+,d2-d7/a2-a6
            rts

; Register-only entry: d0=bit_buf, d1=bits, a0=bit_ptr, a1=DCTblock, a2=scan, a3=quant_matrix, d7=64
; Clobbers: d2-d6, a5, a6. Returns: d0/d1/a0 updated.
            cnop    0,16
_vlc_b14_reg:
            lea     _DCT_B14AC_10FAST,a6 ; combined 10-bit B14AC+B14_8+B14_10 LUT (4KB)
            moveq   #0,d2
            move.w  (a1),d3
            ext.l   d3
            not.l   d3

            NEEDBITS_M

.b14_loop:
            FAST_TAB a6,20,$FFC         ; single 10-bit lookup!
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            bge.w   .b14_slow_or_done

.b14_normal:
            move.b  (a2,d2.l),d4        ; j = scan[i] (upper 24 bits of d4 are already 0!)
            moveq   #0,d5
            move.b  2(a5),d5
            add.l   d4,d4               ; j * 2
            lsl.l   d5,d0
            move.w  (a3,d4.l),d6        ; quant_matrix[j] (issued early!)
            addq.l  #1,d5
            add.l   d5,d1
            moveq   #0,d5
            move.b  1(a5),d5
            mulu.w  d6,d5               ; tab->level * quant_matrix[j] (d6 upper ignored)
            andi.w  #$FFF0,d5           ; (>>4)<<4 == &~15
            cmpi.l  #32752,d5           ; fast saturate check (2047 << 4)
            bhi.s   .b14_sat_slow
            tst.l   d0
            bpl.s   .b14_nsat_ok
            neg.l   d5
.b14_nsat_ok:
            move.w  d5,(a1,d4.l)
            eor.l   d5,d3
            add.l   d0,d0
            tst.l   d1
            ble.s   .b14_loop           ; 1 taken branch when bits <= 0!
            moveq   #0,d4
            move.w  (a0)+,d4
            lsl.l   d1,d4
            or.l    d4,d0
            moveq   #16,d4
            sub.l   d4,d1
            bra.s   .b14_loop
.b14_sat_slow:
            tst.l   d0
            bmi.s   .b14_nsat_neg
            move.l  #32752,d5
            bra.s   .b14_nsat_ok
.b14_nsat_neg:
            move.l  #-32768,d5
            bra.s   .b14_nsat_ok

.b14_slow_or_done:
            cmpi.w  #255,d4
            bne.s   .b14_check_esc
            sub.l   d4,d2
            bra.w   .b14_lt_0200
.b14_check_esc:
            cmpi.w  #65,d4
            bne.w   .b14_done

            move.l  d0,d4
            lsl.l   #6,d4
            moveq   #26,d5
            lsr.l   d5,d4
            moveq   #64,d5
            sub.l   d5,d4
            add.l   d4,d2
            cmp.l   d7,d2
            bge.w   .b14_done

            lsl.l   #8,d0
            lsl.l   #4,d0
            moveq   #12,d5
            add.l   d5,d1
            NEEDBITS_M
            moveq   #0,d4
            move.b  (a2,d2.l),d4

            move.l  d0,d5
            moveq   #20,d6
            asr.l   d6,d5
            add.l   d4,d4
            moveq   #0,d6
            move.w  (a3,d4.l),d6
            muls.l  d6,d5
            tst.l   d5
            bpl.s   .b14_ediv
            moveq   #15,d6
            add.l   d6,d5
.b14_ediv:
            asr.l   #4,d5
            asl.l   #4,d5
            move.w  d5,d6
            ext.l   d6
            cmp.l   d5,d6
            beq.s   .b14_esat_ok
            tst.l   d5
            bmi.s   .b14_esat_neg
            move.l  #32752,d5
            bra.s   .b14_esat_ok
.b14_esat_neg:
            move.l  #-32768,d5
.b14_esat_ok:
            move.w  d5,(a1,d4.l)
            eor.l   d5,d3
            lsl.l   #8,d0
            lsl.l   #4,d0
            moveq   #12,d5
            add.l   d5,d1
            NEEDBITS_M
            bra.w   .b14_loop

.b14_lt_0200:
            cmpi.l  #$00800000,d0
            blo.s   .b14_lt_0080
            TAB_LOOKUP _DCT_13,19,16
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .b14_normal
            bra.w   .b14_done

.b14_lt_0080:
            cmpi.l  #$00200000,d0
            blo.s   .b14_lt_0020
            TAB_LOOKUP _DCT_15,17,16
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .b14_normal
            bra.w   .b14_done

.b14_lt_0020:
            TAB_LOOKUP _DCT_16,16,0
            swap    d0
            clr.w   d0
            moveq   #0,d4
            move.w  (a0)+,d4
            moveq   #16,d5
            add.l   d1,d5
            lsl.l   d5,d4
            or.l    d4,d0
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .b14_normal

.b14_done:
            andi.l  #16,d3
            eor.w   d3,126(a1)
            moveq   #0,d5
            move.b  2(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1
            rts

            include "asm/vlc_fast_lut.inc"

            section code,code
; Fast deferred-dequant non-intra VLC (--fast mode):
; Inner loop stores signed (2*level+1) with ZERO mulu.w, ZERO quant_matrix load, ZERO sat check!
; Exit runs 16x 4-wide AMMX pmull + (>>1) over the 64-entry block.
            cnop    0,16
_vlc_non_intra_fast_reg:
            ; Guard: pmull wraps if |(2*level+1)*q_j| > 32767.
            ; For normal B14AC codes, max level=40 => 2*40+1=81; 81*400=32400 < 32767!
            ; Also fallback to exact if any escape code occurs (rare ~0.5% of coeffs).
            cmpi.w  #400,(a3)
            bhi.w   vlc_ni_exact
            movem.l d0-d1/a0,-(sp)      ; save bitstream state for rare escape fallback
            lea     _DCT_B14AC_10FAST,a6
            moveq   #-1,d2              ; i = -1
            moveq   #0,d3               ; unused

            NEEDBITS_M
            lea     _DCT_B14DC_8FAST,a5
            move.l  d0,d4
            swap    d4
            lsr.w   #6,d4
            andi.w  #$3FC,d4
            adda.w  d4,a5
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            bge.w   .nf_slow_or_done
            bra.s   .nf_normal

.nf_loop:
            FAST_TAB a6,20,$FFC
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            bge.w   .nf_slow_or_done

.nf_normal:
            move.b  (a2,d2.l),d4        ; j = scan[i]
            moveq   #0,d5
            move.b  2(a5),d5            ; len
            add.l   d4,d4               ; j * 2
            lsl.l   d5,d0               ; bit_buf <<= len
            addq.l  #1,d5
            add.l   d5,d1               ; bits += len + 1
            moveq   #0,d5
            move.b  3(a5),d5            ; precomputed 2*level + 1 (in B14 LUT byte 3!)
.nf_have_2l1:
            tst.l   d0                  ; sign bit
            bpl.s   .nf_pos
            neg.w   d5                  ; -(2*level + 1)
.nf_pos:
            move.w  d5,(a1,d4.l)        ; dest[j] = +-(2*level + 1)
            add.l   d0,d0
            tst.l   d1
            ble.s   .nf_loop
            moveq   #0,d4
            move.w  (a0)+,d4
            lsl.l   d1,d4
            or.l    d4,d0
            moveq   #16,d4
            sub.l   d4,d1
            bra.s   .nf_loop

.nf_slow_or_done:
            cmpi.w  #255,d4
            bne.s   .nf_check_esc
            sub.l   d4,d2
            cmpi.l  #$02000000,d0
            blo.w   .nf_lt_0200
            FAST_TAB a6,20,$FFC
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .nf_normal
            bra.w   .nf_done

.nf_check_esc:
            cmpi.w  #65,d4
            bne.w   .nf_done
            ; Escape code: clear DCTblock, restore bitstream state, run exact VLC!
            peor    E0,E0,E0
            movea.l a1,a5
            rept    16
            store   E0,(a5)+
            endr
            movem.l (sp)+,d0-d1/a0
            bra.w   vlc_ni_exact

.nf_lt_0200:
            cmpi.l  #$00800000,d0
            blo.s   .nf_lt_0080
            TAB_LOOKUP _DCT_13,19,16
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .nf_normal_slow
            bra.w   .nf_done

.nf_lt_0080:
            cmpi.l  #$00200000,d0
            blo.s   .nf_lt_0020
            TAB_LOOKUP _DCT_15,17,16
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .nf_normal_slow
            bra.w   .nf_done

.nf_normal_slow:
            move.b  (a2,d2.l),d4        ; j = scan[i]
            moveq   #0,d5
            move.b  2(a5),d5            ; len
            add.l   d4,d4
            lsl.l   d5,d0
            addq.l  #1,d5
            add.l   d5,d1
            moveq   #0,d5
            move.b  1(a5),d5
            add.l   d5,d5
            addq.l  #1,d5
            bra.w   .nf_have_2l1

.nf_lt_0020:
            TAB_LOOKUP _DCT_16,16,0
            swap    d0
            clr.w   d0
            moveq   #0,d4
            move.w  (a0)+,d4
            moveq   #16,d5
            add.l   d1,d5
            lsl.l   d5,d4
            or.l    d4,d0
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d2
            cmp.l   d7,d2
            blt.w   .nf_normal_slow

.nf_done:
            lea     12(sp),sp           ; drop saved d0-d1/a0
            moveq   #0,d5
            move.b  2(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1

            ; Deferred 4-wide AMMX dequant: dest[k] = (dest[k] * quant_matrix[k]) >> 1
            ; (a1=DCTblock, a3=quant_matrix — both untouched after return!)
            movea.l a1,a5
            movea.l a3,a6
            rept    16
            load    (a5),E0
            load    (a6)+,E1
            pmull   E1,E0,E0
            pmulh.w #16384,E0,E0
            paddw   E0,E0,E0
            store   E0,(a5)+
            endr
            rts
