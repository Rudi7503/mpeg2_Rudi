; asm/slice_68080.s
; Apollo 68080 pure-ASM mpeg2_slice fastpath for progressive 4:2:0 FRAME_PICTURE
; (mpeg1==0, chroma_format==0, picture_structure==3, frame_pred_frame_dct==1,
;  concealment_motion_vectors==0, convert==NULL, vertical_position_extension==0,
;  coding_type in {I_TYPE=1, P_TYPE=2, B_TYPE=3}).
; Falls back to _mpeg2_slice_c for all other streams.
;
; Keeps bitstream state in registers d0=bit_buf, d1=bits, a0=bit_ptr for the
; ENTIRE slice (ZERO memory round-trips of decoder->bitstream_*!).
;
; Assemble: vasmm68k_mot -Fhunk -m68080 -opt-speed

            section code,code

            xdef    _mpeg2_slice
            xref    _mpeg2_slice_c

            xref    _vlc_non_intra_reg
            xref    _vlc_b15_reg
            xref    _vlc_b14_reg

            ifd     DIRECT_REG
            xref    _idct_copy_reg
            xref    _idct_add_reg
            xref    _mc_reg_table
            xref    _mc_put_o_16_reg
            xref    _mc_put_o_8_reg
            else
            xref    _mpeg2_idct_copy
            xref    _mpeg2_idct_add
            xref    _mpeg2_mc
            endc

            xref    _MB_I
            xref    _MB_P
            xref    _MB_B
            xref    _MV_4
            xref    _MV_10
            xref    _CBP_7
            xref    _CBP_9
            xref    _DC_lum_5
            xref    _DC_chrom_5
            xref    _DC_long
            xref    _MBA_5
            xref    _MBA_11

; Struct offsets in mpeg2_decoder_t (verified with m68k-amigaos-gcc 6.50)
O_BBUF      equ     0
O_BBITS     equ     4
O_BPTR      equ     8
O_DEST0     equ     12
O_DEST1     equ     16
O_DEST2     equ     20
O_OFFSET    equ     24
O_STRIDE    equ     28
O_UVSTRIDE  equ     32
O_SLSTRIDE  equ     36
O_SLUVSTR   equ     40
O_LIMITX    equ     48
O_LIMITY16  equ     52
O_LIMITY    equ     60
O_BMOTION   equ     64
O_FMOTION   equ     120
O_DCPRED    equ     196
O_DCTBLK    equ     208
O_PICDEST   equ     336
O_CONVERT   equ     348
O_VOFFSET   equ     360
O_QMAT      equ     364
O_CHRQ      equ     380
O_QPRESC    equ     388
O_WIDTH     equ     16772
O_VPEXT     equ     16780
O_CHROMA    equ     16784
O_CTYPE     equ     16788
O_DCPREC    equ     16792
O_PICSTR    equ     16796
O_FPFD      equ     16800
O_CMV       equ     16804
O_IVLC      equ     16808
O_SCAN      equ     16816
O_MPEG1     equ     16824

; motion_t offsets
M_REF0      equ     0
M_PMV00     equ     32
M_PMV01     equ     36
M_PMV10     equ     40
M_PMV11     equ     44
M_FCODE0    equ     48
M_FCODE1    equ     52

; Flags
MB_INTRA    equ     1
MB_PATTERN  equ     2
MB_BWD      equ     4
MB_FWD      equ     8
MB_QUANT    equ     16

; Macro: NEEDBITS (d0=bit_buf, d1=bits, a0=bit_ptr, d4=scratch)
NB_M        macro
            tst.l   d1
            ble.s   .nb\@
            moveq   #0,d4
            move.w  (a0)+,d4
            lsl.l   d1,d4
            or.l    d4,d0
            moveq   #16,d4
            sub.l   d4,d1
.nb\@:
            endm

; void mpeg2_slice(mpeg2_decoder_t *decoder, int code, const uint8_t *buffer)
_mpeg2_slice:
            movea.l 4(sp),a0            ; a0 = decoder
            ; Fastpath check: mpeg1==0, chroma==0, pic_struct==3 (progressive or interlaced),
            ;                 cmv==0, convert==NULL, vpext==0, coding_type in 1..3
            tst.l   O_MPEG1(a0)
            bne.s   .fallback
            tst.l   O_CHROMA(a0)
            bne.s   .fallback
            cmpi.l  #3,O_PICSTR(a0)
            bne.s   .fallback
            tst.l   O_CMV(a0)
            bne.s   .fallback
            tst.l   O_CONVERT(a0)
            bne.s   .fallback
            tst.l   O_VPEXT(a0)
            bne.s   .fallback
            move.l  O_CTYPE(a0),d0
            beq.s   .fallback
            cmpi.l  #3,d0
            bhi.s   .fallback
            bra.s   .fastpath
.fallback:
            jmp     _mpeg2_slice_c
.fastpath:

            movem.l d2-d7/a2-a6,-(sp)
            ; 11 regs = 44B + 4B ret = 48(sp)
            movea.l 48(sp),a4           ; a4 = decoder
            move.l  52(sp),d2           ; d2 = code
            movea.l 56(sp),a0           ; a0 = buffer

            ; bitstream_init(decoder, buffer) in registers!
            move.l  (a0)+,d0            ; d0 = bit_buf
            moveq   #-16,d1             ; d1 = bits = -16
            lea     O_DCTBLK(a4),a1     ; a1 = DCTblock
            movea.l O_SCAN(a4),a2       ; a2 = scan
            moveq   #64,d7              ; d7 = 64

            ; slice_init: dc_dct_pred = 16384
            move.w  #16384,d4
            move.w  d4,O_DCPRED(a4)
            move.w  d4,O_DCPRED+2(a4)
            move.w  d4,O_DCPRED+4(a4)

            ; pmv = 0
            clr.l   O_FMOTION+M_PMV00(a4)
            clr.l   O_FMOTION+M_PMV01(a4)
            clr.l   O_FMOTION+M_PMV10(a4)
            clr.l   O_FMOTION+M_PMV11(a4)
            clr.l   O_BMOTION+M_PMV00(a4)
            clr.l   O_BMOTION+M_PMV01(a4)
            clr.l   O_BMOTION+M_PMV10(a4)
            clr.l   O_BMOTION+M_PMV11(a4)

            ; v_offset = (code - 1) * 16
            subq.l  #1,d2
            move.l  d2,d3
            lsl.l   #4,d3
            move.l  d3,O_VOFFSET(a4)

            ; dest[0..2] = picture_dest[0..2] + (code-1)*slice_stride (>>2 for UV)
            move.l  O_SLSTRIDE(a4),d3
            muls.l  d2,d3
            movea.l O_PICDEST(a4),a3
            adda.l  d3,a3
            move.l  a3,O_DEST0(a4)
            asr.l   #2,d3
            movea.l O_PICDEST+4(a4),a3
            adda.l  d3,a3
            move.l  a3,O_DEST1(a4)
            movea.l O_PICDEST+8(a4),a3
            adda.l  d3,a3
            move.l  a3,O_DEST2(a4)

            ; get_quantizer_scale
            bsr.w   do_qscale

            ; skip intra_slice / extra data
.si_extra:
            tst.l   d0
            bpl.s   .si_mba_init
            lsl.l   #8,d0
            add.l   d0,d0
            moveq   #9,d4
            add.l   d4,d1
            NB_M
            bra.s   .si_extra

.si_mba_init:
            moveq   #0,d3               ; offset = 0
.si_mba_loop:
            cmpi.l  #$08000000,d0
            blo.s   .si_mba_11
            move.l  d0,d4
            moveq   #26,d5
            lsr.l   d5,d4
            subq.l  #2,d4
            add.l   d4,d4
            lea     _MBA_5,a5
            adda.l  d4,a5
            bra.s   .si_mba_got
.si_mba_11:
            cmpi.l  #$01800000,d0
            blo.s   .si_mba_esc
            move.l  d0,d4
            moveq   #20,d5
            lsr.l   d5,d4
            subi.l  #24,d4
            add.l   d4,d4
            lea     _MBA_11,a5
            adda.l  d4,a5
            bra.s   .si_mba_got
.si_mba_esc:
            move.l  d0,d4
            moveq   #20,d5
            lsr.l   d5,d4
            cmpi.l  #8,d4
            bne.w   .slice_exit         ; error/stuffing -> exit
            addi.l  #33,d3
            moveq   #11,d5
            lsl.l   d5,d0
            add.l   d5,d1
            NB_M
            bra.s   .si_mba_loop

.si_mba_got:
            moveq   #0,d5
            move.b  1(a5),d5            ; mba->len
            addq.l  #1,d5
            lsl.l   d5,d0
            add.l   d5,d1
            moveq   #0,d4
            move.b  (a5),d4             ; mba->mba
            add.l   d4,d3
            lsl.l   #4,d3
            move.l  d3,O_OFFSET(a4)

.si_wrap:
            move.l  O_WIDTH(a4),d4
            cmp.l   d4,d3
            blt.s   .si_check_y
            sub.l   d4,d3
            move.l  d3,O_OFFSET(a4)
            move.l  O_SLSTRIDE(a4),d5
            add.l   d5,O_DEST0(a4)
            move.l  O_SLUVSTR(a4),d5
            add.l   d5,O_DEST1(a4)
            add.l   d5,O_DEST2(a4)
            moveq   #16,d5
            add.l   d5,O_VOFFSET(a4)
            bra.s   .si_wrap
.si_check_y:
            move.l  O_VOFFSET(a4),d4
            cmp.l   O_LIMITY(a4),d4
            bhi.w   .slice_exit

; =========================================================================
; Main Macroblock Loop
; =========================================================================
.mb_loop:
            NB_M

            ; get_macroblock_modes (fpfd==1, pic_struct==3, ctype in 1..3)
            move.l  O_CTYPE(a4),d4
            subq.l  #2,d4
            bmi.w   .mb_i
            beq.w   .mb_p
            ; B_TYPE: UBITS(bit_buf, 6) * 2
            move.l  d0,d4
            rol.l   #7,d4
            andi.l  #$7E,d4
            lea     _MB_B,a5
            adda.l  d4,a5
            moveq   #0,d5
            move.b  1(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1
            moveq   #0,d2
            move.b  (a5),d2             ; macroblock_modes
            tst.l   O_FPFD(a4)
            bne.s   .mb_b_prog
            btst    #0,d2               ; MACROBLOCK_INTRA?
            bne.s   .mb_b_dct
            NB_M
            move.l  d0,d4
            rol.l   #2,d4
            andi.l  #3,d4               ; motion_type (2 bits)
            lsl.l   #6,d4
            or.w    d4,d2
            lsl.l   #2,d0
            addq.l  #2,d1
            btst    #1,d2               ; MACROBLOCK_PATTERN?
            beq.w   .mb_modes_ok
.mb_b_dct:
            NB_M
            tst.l   d0
            bpl.s   .mb_b_dct0
            ori.w   #32,d2              ; DCT_TYPE_INTERLACED
.mb_b_dct0:
            add.l   d0,d0
            addq.l  #1,d1
            bra.w   .mb_modes_ok
.mb_b_prog:
            ori.w   #128,d2             ; MC_FRAME (bit 7)
            bra.w   .mb_modes_ok
.mb_i:
            move.l  d0,d4
            rol.l   #2,d4
            andi.l  #2,d4
            lea     _MB_I,a5
            adda.l  d4,a5
            moveq   #0,d5
            move.b  1(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1
            moveq   #0,d2
            move.b  (a5),d2
            tst.l   O_FPFD(a4)
            bne.w   .mb_modes_ok
            tst.l   d0
            bpl.s   .mb_i_dct0
            ori.w   #32,d2              ; DCT_TYPE_INTERLACED
.mb_i_dct0:
            add.l   d0,d0
            addq.l  #1,d1
            bra.w   .mb_modes_ok
.mb_p:
            move.l  d0,d4
            rol.l   #6,d4
            andi.l  #$3E,d4
            lea     _MB_P,a5
            adda.l  d4,a5
            moveq   #0,d5
            move.b  1(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1
            moveq   #0,d2
            move.b  (a5),d2
            tst.l   O_FPFD(a4)
            bne.s   .mb_p_prog
            btst    #3,d2               ; MACROBLOCK_MOTION_FORWARD?
            beq.w   .mb_p_il_dct
            NB_M
            move.l  d0,d4
            rol.l   #2,d4
            andi.l  #3,d4               ; motion_type (2 bits)
            lsl.l   #6,d4
            or.w    d4,d2
            lsl.l   #2,d0
            addq.l  #2,d1
.mb_p_il_dct:
            move.w  d2,d4
            andi.w  #3,d4               ; MB_INTRA | MB_PATTERN?
            beq.w   .mb_p_il_done
            NB_M
            tst.l   d0
            bpl.s   .mb_p_dct0
            ori.w   #32,d2              ; DCT_TYPE_INTERLACED
.mb_p_dct0:
            add.l   d0,d0
            addq.l  #1,d1
.mb_p_il_done:
            ori.w   #MB_FWD,d2
            bra.s   .mb_modes_ok
.mb_p_prog:
            btst    #3,d2               ; MACROBLOCK_MOTION_FORWARD already set?
            beq.w   .mb_p_zero
            ori.w   #128,d2             ; MC_FRAME (bit 7)
.mb_p_zero:
            ori.w   #MB_FWD,d2

.mb_modes_ok:
            btst    #4,d2               ; MACROBLOCK_QUANT?
            beq.s   .no_quant
            bsr.w   do_qscale
.no_quant:
            btst    #0,d2               ; MACROBLOCK_INTRA?
            beq.w   .non_intra_mb

; ---- INTRA MACROBLOCK ----
            clr.l   O_FMOTION+M_PMV00(a4)
            clr.l   O_FMOTION+M_PMV01(a4)
            clr.l   O_FMOTION+M_PMV10(a4)
            clr.l   O_FMOTION+M_PMV11(a4)
            clr.l   O_BMOTION+M_PMV00(a4)
            clr.l   O_BMOTION+M_PMV01(a4)
            clr.l   O_BMOTION+M_PMV10(a4)
            clr.l   O_BMOTION+M_PMV11(a4)

            move.l  O_OFFSET(a4),d3
            move.l  O_STRIDE(a4),d4
            btst    #5,d2               ; DCT_TYPE_INTERLACED?
            beq.s   .intra_prog_str
            add.l   d4,d4               ; DCT_stride = stride * 2
.intra_prog_str:
            move.l  d4,-(sp)            ; save DCT_stride at (sp)
            movea.l O_DEST0(a4),a3
            adda.l  d3,a3               ; dest_y

            ; Y0..Y3 share qmat = O_QMAT(a4)
            move.l  a3,-(sp)            ; (sp) = dest_y
            movea.l O_QMAT(a4),a3
            moveq   #0,d3               ; cc = 0
            bsr.w   do_intra_dct
            ; Y1
            addq.l  #8,(sp)
            moveq   #0,d3
            bsr.w   do_intra_dct
            ; Y2 (d2 was clobbered by do_intra_dct; compare DCT_stride vs O_STRIDE!)
            move.l  4(sp),d4            ; DCT_stride
            move.l  O_STRIDE(a4),d5
            cmp.l   d5,d4               ; interlaced iff DCT_stride != stride
            beq.s   .intra_y2_prog
            move.l  d5,d4               ; DCT_offset = stride
            bra.s   .intra_y2_add
.intra_y2_prog:
            lsl.l   #3,d4               ; DCT_offset = stride * 8
.intra_y2_add:
            subq.l  #8,d4
            add.l   d4,(sp)
            moveq   #0,d3
            bsr.w   do_intra_dct
            ; Y3
            addq.l  #8,(sp)
            moveq   #0,d3
            bsr.w   do_intra_dct

            ; U, V use uv_stride and share qmat = O_QMAT+8(a4)
            move.l  O_UVSTRIDE(a4),4(sp)
            movea.l O_QMAT+8(a4),a3
            move.l  O_OFFSET(a4),d3
            lsr.l   #1,d3
            ; U
            movea.l O_DEST1(a4),a5
            adda.l  d3,a5
            move.l  a5,(sp)
            moveq   #1,d3
            bsr.w   do_intra_dct
            ; V
            move.l  O_OFFSET(a4),d3
            lsr.l   #1,d3
            movea.l O_DEST2(a4),a5
            adda.l  d3,a5
            move.l  a5,(sp)
            moveq   #2,d3
            bsr.w   do_intra_dct

            addq.l  #8,sp
            bra.w   .next_mb

; ---- NON-INTRA MACROBLOCK ----
.non_intra_mb:
            move.w  d2,d4
            andi.w  #$C0,d4             ; motion_type << 6 (0=zero, 64=FIELD, 128=FRAME, 192=DMV)
            cmpi.w  #128,d4
            beq.s   .ni_mc_frame
            cmpi.w  #64,d4
            beq.s   .ni_mc_field
            ; motion_zero_420: reset pmv & copy ref[0]
            move.l  d2,-(sp)
            clr.l   O_FMOTION+M_PMV00(a4)
            clr.l   O_FMOTION+M_PMV01(a4)
            clr.l   O_FMOTION+M_PMV10(a4)
            clr.l   O_FMOTION+M_PMV11(a4)
            lea     O_FMOTION(a4),a3
            ifd     DIRECT_REG
            lea     _mc_reg_table,a5
            else
            lea     _mpeg2_mc,a5
            endc
            bsr.w   do_motion_zero
            move.l  (sp)+,d2
            bra.s   .no_bwd_mv
.ni_mc_field:
            btst    #3,d2               ; MACROBLOCK_MOTION_FORWARD?
            beq.s   .no_fwd_mv_f
            move.l  d2,-(sp)
            lea     O_FMOTION(a4),a3
            ifd     DIRECT_REG
            lea     _mc_reg_table,a5
            else
            lea     _mpeg2_mc,a5
            endc
            bsr.w   do_motion_fr_field
            move.l  (sp)+,d2
.no_fwd_mv_f:
            btst    #2,d2               ; MACROBLOCK_MOTION_BACKWARD?
            beq.s   .no_bwd_mv
            move.l  d2,-(sp)
            lea     O_BMOTION(a4),a3
            ifd     DIRECT_REG
            lea     _mc_reg_table,a5
            else
            lea     _mpeg2_mc,a5
            endc
            btst    #3,d2
            beq.s   .bwd_put_f
            lea     32(a5),a5           ; avg table
.bwd_put_f:
            bsr.w   do_motion_fr_field
            move.l  (sp)+,d2
            bra.s   .no_bwd_mv
.ni_mc_frame:
            btst    #3,d2               ; MACROBLOCK_MOTION_FORWARD?
            beq.s   .no_fwd_mv
            move.l  d2,-(sp)
            lea     O_FMOTION(a4),a3
            ifd     DIRECT_REG
            lea     _mc_reg_table,a5
            else
            lea     _mpeg2_mc,a5        ; put table (offset 0)
            endc
            bsr.w   do_motion_frame
            move.l  (sp)+,d2
.no_fwd_mv:
            btst    #2,d2               ; MACROBLOCK_MOTION_BACKWARD?
            beq.s   .no_bwd_mv
            move.l  d2,-(sp)
            lea     O_BMOTION(a4),a3
            ifd     DIRECT_REG
            lea     _mc_reg_table,a5
            else
            lea     _mpeg2_mc,a5
            endc
            btst    #3,d2
            beq.s   .bwd_put
            lea     32(a5),a5           ; avg table (offset 32)
.bwd_put:
            bsr.w   do_motion_frame
            move.l  (sp)+,d2
.no_bwd_mv:
            btst    #1,d2               ; MACROBLOCK_PATTERN?
            beq.w   .non_intra_done_dc

            ; get_coded_block_pattern
            NB_M
            cmpi.l  #$20000000,d0
            blo.s   .cbp9
            move.l  d0,d4
            rol.l   #8,d4
            andi.l  #$FE,d4
            subi.l  #32,d4
            lea     _CBP_7,a5
            adda.l  d4,a5
            bra.s   .cbp_got
.cbp9:
            move.l  d0,d4
            moveq   #23,d5
            lsr.l   d5,d4
            add.l   d4,d4
            lea     _CBP_9,a5
            adda.l  d4,a5
.cbp_got:
            moveq   #0,d5
            move.b  1(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1
            move.l  d2,-(sp)            ; save macroblock_modes for .skip_b_loop!
            moveq   #0,d2
            move.b  (a5),d2             ; d2 = cbp

            move.l  O_OFFSET(a4),d3
            move.l  O_STRIDE(a4),d4
            move.l  (sp),d5             ; macroblock_modes (saved above)
            btst    #5,d5               ; DCT_TYPE_INTERLACED?
            beq.s   .ni_prog_str
            add.l   d4,d4               ; DCT_stride = stride * 2
.ni_prog_str:
            move.l  d4,-(sp)            ; 4(sp) = DCT_stride
            movea.l O_DEST0(a4),a3
            adda.l  d3,a3
            move.l  a3,-(sp)            ; (sp) = dest_y

            movea.l O_QMAT+4(a4),a3     ; load luma non-intra qmat ONCE for Y0..Y3
            btst    #0,d2
            beq.s   .ni_no0
            bsr.w   do_non_intra_dct
.ni_no0:
            addq.l  #8,(sp)             ; dest_y + 8
            btst    #1,d2
            beq.s   .ni_no1
            bsr.w   do_non_intra_dct
.ni_no1:
            move.l  4(sp),d4
            move.l  8(sp),d5            ; macroblock_modes
            btst    #5,d5               ; DCT_TYPE_INTERLACED?
            beq.s   .ni_y2_prog
            move.l  O_STRIDE(a4),d4     ; DCT_offset = stride
            bra.s   .ni_y2_add
.ni_y2_prog:
            lsl.l   #3,d4               ; DCT_offset = stride * 8
.ni_y2_add:
            subq.l  #8,d4
            add.l   d4,(sp)             ; dest_y + DCT_offset
            btst    #2,d2
            beq.s   .ni_no2
            bsr.w   do_non_intra_dct
.ni_no2:
            addq.l  #8,(sp)             ; dest_y + stride*8 + 8
            btst    #3,d2
            beq.s   .ni_no3
            bsr.w   do_non_intra_dct
.ni_no3:
            move.l  O_UVSTRIDE(a4),4(sp)
            move.l  O_QMAT+12(a4),a3    ; load chroma non-intra qmat ONCE for U, V
            btst    #4,d2
            beq.s   .ni_no4
            move.l  O_OFFSET(a4),d3
            lsr.l   #1,d3
            movea.l O_DEST1(a4),a5
            adda.l  d3,a5
            move.l  a5,(sp)
            bsr.w   do_non_intra_dct
.ni_no4:
            btst    #5,d2
            beq.s   .ni_no5
            move.l  O_OFFSET(a4),d3
            lsr.l   #1,d3
            movea.l O_DEST2(a4),a5
            adda.l  d3,a5
            move.l  a5,(sp)
            bsr.w   do_non_intra_dct
.ni_no5:
            addq.l  #8,sp
            move.l  (sp)+,d2            ; restore macroblock_modes!

.non_intra_done_dc:
            move.w  #16384,d4
            move.w  d4,O_DCPRED(a4)
            move.w  d4,O_DCPRED+2(a4)
            move.w  d4,O_DCPRED+4(a4)

; ---- NEXT_MACROBLOCK (inlined fastpath: 44/45 MBs skip bsr/rts/tst/bne!) ----
.next_mb:
            move.l  O_OFFSET(a4),d4
            addi.l  #16,d4
            move.l  d4,O_OFFSET(a4)
            cmp.l   O_WIDTH(a4),d4
            bne.s   .nmb_fast_ok
            bsr.w   do_next_mb_row
            tst.l   d4
            bne.w   .slice_exit
.nmb_fast_ok:

            ; mba_inc loop
            NB_M
            moveq   #0,d3               ; mba_inc = 0
.mba_loop:
            cmpi.l  #$10000000,d0
            blo.s   .mba_11
            move.l  d0,d4
            rol.l   #6,d4
            andi.l  #$3E,d4
            subq.l  #4,d4
            lea     _MBA_5,a5
            adda.l  d4,a5
            bra.s   .mba_got
.mba_11:
            cmpi.l  #$03000000,d0
            blo.s   .mba_esc
            move.l  d0,d4
            moveq   #21,d5
            lsr.l   d5,d4
            subi.l  #24,d4
            add.l   d4,d4
            lea     _MBA_11,a5
            adda.l  d4,a5
            bra.s   .mba_got
.mba_esc:
            move.l  d0,d4
            moveq   #21,d5
            lsr.l   d5,d4
            cmpi.l  #8,d4
            bne.w   .slice_exit
            addi.l  #33,d3
            moveq   #11,d5
            lsl.l   d5,d0
            add.l   d5,d1
            NB_M
            bra.s   .mba_loop

.mba_got:
            moveq   #0,d5
            move.b  1(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1
            moveq   #0,d4
            move.b  (a5),d4
            add.l   d4,d3               ; mba_inc
            beq.w   .mb_loop

            ; Skipped macroblocks!
            move.w  #16384,d4
            move.w  d4,O_DCPRED(a4)
            move.w  d4,O_DCPRED+2(a4)
            move.w  d4,O_DCPRED+4(a4)

            cmpi.l  #2,O_CTYPE(a4)      ; P_TYPE?
            bne.w   .skip_b_loop

.skip_p_loop:
            clr.l   O_FMOTION+M_PMV00(a4)
            clr.l   O_FMOTION+M_PMV01(a4)
            clr.l   O_FMOTION+M_PMV10(a4)
            clr.l   O_FMOTION+M_PMV11(a4)
            ; Row-batched P-skip (DIRECT_REG): compute muls.l ONCE per row run!
            ifd     DIRECT_REG
            ; k = min(d3, (width - offset) >> 4)
            move.l  O_WIDTH(a4),d4
            sub.l   O_OFFSET(a4),d4
            lsr.l   #4,d4               ; MBs remaining in this row (>= 1)
            cmp.l   d3,d4
            bls.s   .sp_k_ok
            move.l  d3,d4               ; k = d3
.sp_k_ok:
            sub.l   d4,d3               ; remaining skips after this row run
            move.l  d3,-(sp)            ; save remaining skips
            move.l  d2,-(sp)            ; save macroblock_modes
            move.l  d4,-(sp)            ; save k (for offset advance)
            move.l  d4,d2
            subq.l  #1,d2               ; d2 = dbra count = k - 1
            movem.l d0-d1/a0/a3,-(sp)

            lea     O_FMOTION(a4),a3
            move.l  O_OFFSET(a4),d4
            move.l  O_VOFFSET(a4),d5
            move.l  O_STRIDE(a4),d0
            muls.l  d0,d5               ; d5 = v_offset * stride (ONCE for entire run!)
            move.l  d5,d6
            add.l   d4,d5               ; Y offset
            lsr.l   #2,d6               ; (v_offset * stride) >> 2 (UV base row offset)
            move.l  d4,d3
            lsr.l   #1,d3               ; offset >> 1
            add.l   d3,d6               ; UV full ref offset
            move.l  O_UVSTRIDE(a4),d7   ; cache uv_stride in d7

            ; Pre-load base pointers into a2(refY)/a5(dstY) — wait, save a2!
            move.l  a2,-(sp)
            move.l  d2,-(sp)            ; save k-1 on stack
            movea.l M_REF0(a3),a2
            adda.l  d5,a2               ; refY
            movea.l O_DEST0(a4),a5
            adda.l  d4,a5               ; dstY
            move.l  d0,d4               ; save stride in d4
.sp_y_lp:
            movea.l a5,a0
            movea.l a2,a1
            move.l  d4,d0
            moveq   #15,d1
            bsr.w   _mc_put_o_16_reg
            lea     16(a2),a2
            lea     16(a5),a5
            subq.l  #1,(sp)
            bpl.s   .sp_y_lp

            ; U plane (k blocks of 8x8)
            move.l  24(sp),d2           ; k (24 = 4(k-1)+4(a2)+16(d0-d1/a0/a3))
            subq.l  #1,d2
            move.l  d2,(sp)
            move.l  O_OFFSET(a4),d4
            lsr.l   #1,d4
            movea.l M_REF0+4(a3),a2
            adda.l  d6,a2               ; refU
            movea.l O_DEST1(a4),a5
            adda.l  d4,a5               ; dstU
.sp_u_lp:
            movea.l a5,a0
            movea.l a2,a1
            move.l  d7,d0               ; uv_stride
            moveq   #7,d1
            bsr.w   _mc_put_o_8_reg
            lea     8(a2),a2
            lea     8(a5),a5
            subq.l  #1,(sp)
            bpl.s   .sp_u_lp

            ; V plane (k blocks of 8x8)
            move.l  24(sp),d2           ; k
            subq.l  #1,d2
            move.l  d2,(sp)
            movea.l M_REF0+8(a3),a2
            adda.l  d6,a2               ; refV
            movea.l O_DEST2(a4),a5
            adda.l  d4,a5               ; dstV
.sp_v_lp:
            movea.l a5,a0
            movea.l a2,a1
            move.l  d7,d0               ; uv_stride
            moveq   #7,d1
            bsr.w   _mc_put_o_8_reg
            lea     8(a2),a2
            lea     8(a5),a5
            subq.l  #1,(sp)
            bpl.s   .sp_v_lp

            addq.l  #4,sp               ; pop k-1
            movea.l (sp)+,a2            ; restore scan ptr
            movem.l (sp)+,d0-d1/a0/a3
            lea     O_DCTBLK(a4),a1     ; restore DCTblock ptr
            moveq   #64,d7              ; restore d7 = 64
            move.l  (sp)+,d4            ; k
            move.l  (sp)+,d2            ; restore macroblock_modes
            move.l  (sp)+,d3            ; remaining skips

            ; Advance offset by k * 16 (and wrap row if at end)
            lsl.l   #4,d4
            add.l   O_OFFSET(a4),d4
            move.l  d4,O_OFFSET(a4)
            cmp.l   O_WIDTH(a4),d4
            bne.s   .sp_nowrap
            move.l  O_SLSTRIDE(a4),d4
            add.l   d4,O_DEST0(a4)
            move.l  O_SLUVSTR(a4),d4
            add.l   d4,O_DEST1(a4)
            add.l   d4,O_DEST2(a4)
            move.l  O_VOFFSET(a4),d4
            addi.l  #16,d4
            move.l  d4,O_VOFFSET(a4)
            cmp.l   O_LIMITY(a4),d4
            bhi.w   .slice_exit
            clr.l   O_OFFSET(a4)
.sp_nowrap:
            tst.l   d3
            bne.w   .skip_p_loop
            bra.w   .mb_loop
            else
            move.l  d3,-(sp)
            lea     O_FMOTION(a4),a3
            lea     _mpeg2_mc,a5
            bsr.w   do_motion_zero
            bsr.w   do_next_mb
            move.l  (sp)+,d3
            tst.l   d4
            bne.w   .slice_exit
            subq.l  #1,d3
            bne.s   .skip_p_loop
            bra.w   .mb_loop
            endc

.skip_b_loop:
            ifd     DIRECT_REG
            ; k = min(d3, (width - offset) >> 4)
            move.l  O_WIDTH(a4),d4
            sub.l   O_OFFSET(a4),d4
            lsr.l   #4,d4
            cmp.l   d3,d4
            bls.s   .sb_k_ok
            move.l  d3,d4
.sb_k_ok:
            sub.l   d4,d3               ; remaining skips after this row run
            move.l  d3,-(sp)            ; save remaining skips
            move.l  d2,-(sp)            ; save macroblock_modes
            move.l  d4,-(sp)            ; save k

            btst    #3,d2
            beq.s   .sb_nofwd
            lea     O_FMOTION(a4),a3
            lea     _mc_reg_table,a5
            move.l  (sp),d4             ; k
            bsr.w   do_motion_reuse_batch
.sb_nofwd:
            move.l  4(sp),d2            ; macroblock_modes
            btst    #2,d2
            beq.s   .sb_nobwd
            lea     O_BMOTION(a4),a3
            lea     _mc_reg_table,a5
            btst    #3,d2
            beq.s   .sb_bput
            lea     32(a5),a5
.sb_bput:
            move.l  (sp),d4             ; k
            bsr.w   do_motion_reuse_batch
.sb_nobwd:
            move.l  (sp)+,d4            ; k
            move.l  (sp)+,d2            ; macroblock_modes
            move.l  (sp)+,d3            ; remaining skips
            lsl.l   #4,d4
            add.l   O_OFFSET(a4),d4
            move.l  d4,O_OFFSET(a4)
            cmp.l   O_WIDTH(a4),d4
            bne.s   .sb_nowrap
            move.l  O_SLSTRIDE(a4),d4
            add.l   d4,O_DEST0(a4)
            move.l  O_SLUVSTR(a4),d4
            add.l   d4,O_DEST1(a4)
            add.l   d4,O_DEST2(a4)
            move.l  O_VOFFSET(a4),d4
            addi.l  #16,d4
            move.l  d4,O_VOFFSET(a4)
            cmp.l   O_LIMITY(a4),d4
            bhi.w   .slice_exit
            clr.l   O_OFFSET(a4)
.sb_nowrap:
            tst.l   d3
            bne.w   .skip_b_loop
            bra.w   .mb_loop
            else
            move.l  d3,-(sp)
            move.l  d2,-(sp)
            btst    #3,d2
            beq.s   .sb_nofwd
            lea     O_FMOTION(a4),a3
            lea     _mpeg2_mc,a5
            bsr.w   do_motion_reuse
.sb_nofwd:
            move.l  (sp),d2
            btst    #2,d2
            beq.s   .sb_nobwd
            lea     O_BMOTION(a4),a3
            lea     _mpeg2_mc,a5
            btst    #3,d2
            beq.s   .sb_bput
            lea     32(a5),a5
.sb_bput:
            bsr.w   do_motion_reuse
.sb_nobwd:
            bsr.w   do_next_mb
            move.l  (sp)+,d2
            move.l  (sp)+,d3
            tst.l   d4
            bne.w   .slice_exit
            subq.l  #1,d3
            bne.s   .skip_b_loop
            bra.w   .mb_loop
            endc

.slice_exit:
            movem.l (sp)+,d2-d7/a2-a6
            rts

; =========================================================================
; Helper: do_qscale (d0/d1/a0 updated, a4=decoder, clobbers d4,d5,a5)
; =========================================================================
do_qscale:
            move.l  d0,d4
            moveq   #27,d5
            lsr.l   d5,d4               ; qscale_code (0..31)
            lsl.l   #5,d0
            addq.l  #5,d1
            lsl.l   #7,d4               ; qscale_code * 128 (sizeof(uint16_t[64]))
            lea     O_QPRESC(a4),a5
            adda.l  d4,a5
            move.l  a5,O_QMAT(a4)       ; [0][q]
            lea     4096(a5),a5
            move.l  a5,O_QMAT+4(a4)     ; [1][q]
            movea.l O_CHRQ(a4),a5
            adda.l  d4,a5
            move.l  a5,O_QMAT+8(a4)     ; chroma[0][q]
            movea.l O_CHRQ+4(a4),a5
            adda.l  d4,a5
            move.l  a5,O_QMAT+12(a4)    ; chroma[1][q]
            rts

; =========================================================================
; Helper: do_next_mb -> d4=0 continue, d4=1 end of picture
; =========================================================================
do_next_mb_row:
            move.l  O_SLSTRIDE(a4),d4
            add.l   d4,O_DEST0(a4)
            move.l  O_SLUVSTR(a4),d4
            add.l   d4,O_DEST1(a4)
            add.l   d4,O_DEST2(a4)
            move.l  O_VOFFSET(a4),d4
            addi.l  #16,d4
            move.l  d4,O_VOFFSET(a4)
            cmp.l   O_LIMITY(a4),d4
            bhi.s   .nmbr_end
            clr.l   O_OFFSET(a4)
            moveq   #0,d4
            rts
.nmbr_end:
            moveq   #1,d4
            rts

do_next_mb:
            move.l  O_OFFSET(a4),d4
            addi.l  #16,d4
            move.l  d4,O_OFFSET(a4)
            cmp.l   O_WIDTH(a4),d4
            bne.s   .nmb_ok
            bra.s   do_next_mb_row
.nmb_ok:
            moveq   #0,d4
            rts

; =========================================================================
; Helper: do_intra_dct
; Stack at entry: (sp)=ret, 4(sp)=dest, 8(sp)=stride
; d3 = cc (0, 1, 2), d0/d1/a0=bitstream, a1=DCTblock, a2=scan, a4=decoder, d7=64
; =========================================================================
do_intra_dct:
            NB_M
            tst.l   d3
            bne.s   .idc_chroma
            ; get_luma_dc_dct_diff
            cmpi.l  #$F8000000,d0
            bhs.s   .idc_lum_long
            move.l  d0,d4
            rol.l   #6,d4
            andi.l  #$3E,d4
            lea     _DC_lum_5,a5
            adda.l  d4,a5
            moveq   #0,d4
            move.b  (a5),d4             ; size
            beq.s   .idc_lum_zero
            moveq   #0,d5
            move.b  1(a5),d5            ; len
            lsl.l   d5,d0
            add.l   d5,d1
            bra.w   .idc_diff
.idc_lum_zero:
            lsl.l   #3,d0
            addq.l  #3,d1
            move.w  O_DCPRED(a4),(a1)   ; cc==0 known: skip add/writeback!
            bra.w   .idc_vlc
.idc_lum_long:
            move.l  d0,d4
            moveq   #23,d5
            lsr.l   d5,d4
            subi.l  #$1E0,d4
            add.l   d4,d4
            lea     _DC_long,a5
            adda.l  d4,a5
            moveq   #0,d4
            move.b  (a5),d4
            moveq   #0,d5
            move.b  1(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1
            move.l  d4,-(sp)
            NB_M
            move.l  (sp)+,d4
            bra.s   .idc_diff

.idc_chroma:
            cmpi.l  #$F8000000,d0
            bhs.s   .idc_chr_long
            move.l  d0,d4
            rol.l   #6,d4
            andi.l  #$3E,d4
            lea     _DC_chrom_5,a5
            adda.l  d4,a5
            moveq   #0,d4
            move.b  (a5),d4
            beq.s   .idc_chr_zero
            moveq   #0,d5
            move.b  1(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1
            bra.s   .idc_diff
.idc_chr_zero:
            add.l   d0,d0
            add.l   d0,d0
            addq.l  #2,d1
            move.l  d3,d4
            add.l   d4,d4
            move.w  O_DCPRED(a4,d4.l),(a1) ; skip add/writeback!
            bra.s   .idc_vlc
.idc_chr_long:
            move.l  d0,d4
            moveq   #22,d5
            lsr.l   d5,d4
            subi.l  #$3E0,d4
            add.l   d4,d4
            lea     _DC_long,a5
            adda.l  d4,a5
            moveq   #0,d4
            move.b  (a5),d4
            moveq   #0,d5
            move.b  1(a5),d5
            addq.l  #1,d5
            lsl.l   d5,d0
            add.l   d5,d1
            move.l  d4,-(sp)
            NB_M
            move.l  (sp)+,d4

.idc_diff:
            move.l  d0,d5
            moveq   #32,d6
            sub.l   d4,d6
            lsr.l   d6,d5               ; UBITS(bit_buf, size)
            tst.l   d0
            bmi.s   .idc_pos
            moveq   #1,d6
            lsl.l   d4,d6
            subq.l  #1,d6
            sub.l   d6,d5
.idc_pos:
            lsl.l   d4,d0
            add.l   d4,d1
            move.l  O_DCPREC(a4),d6
            lsl.l   d6,d5

.idc_add_dc:
            move.l  d3,d4
            add.l   d4,d4
            lea     O_DCPRED(a4,d4.l),a5
            add.w   (a5),d5
            move.w  d5,(a5)
            move.w  d5,(a1)
.idc_vlc:

            ; a3 = quant_matrix (already loaded by caller!)
            tst.l   O_IVLC(a4)
            beq.s   .idc_b14
            bsr.w   _vlc_b15_reg
            bra.s   .idc_idct
.idc_b14:
            bsr.w   _vlc_b14_reg

.idc_idct:
            ifd     DIRECT_REG
            move.l  d0,d5
            move.l  d1,d6
            movea.l a0,a5
            movea.l a1,a0               ; a0 = DCTblock
            movea.l 4(sp),a1            ; a1 = dest
            move.l  8(sp),d0            ; d0 = stride
            bsr.w   _idct_copy_reg
            move.l  d5,d0
            move.l  d6,d1
            movea.l a5,a0
            lea     O_DCTBLK(a4),a1
            rts
            else
            movem.l d0-d1/a0,-(sp)
            ; 12B pushed -> ret=12(sp), dest=16(sp), stride=20(sp)
            move.l  20(sp),-(sp)        ; stride
            move.l  20(sp),-(sp)        ; dest
            move.l  a1,-(sp)            ; block = DCTblock
            movea.l _mpeg2_idct_copy,a5
            jsr     (a5)
            lea     12(sp),sp
            movem.l (sp)+,d0-d1/a0
            lea     O_DCTBLK(a4),a1
            rts
            endc

; =========================================================================
; Helper: do_non_intra_dct
; Stack at entry: (sp)=ret, 4(sp)=dest, 8(sp)=stride
; a3 = quant_matrix, d0/d1/a0=bitstream, a1=DCTblock, a2=scan, a4=decoder, d7=64
; =========================================================================
do_non_intra_dct:
            move.l  d2,-(sp)
            bsr.w   _vlc_non_intra_reg  ; returns last in d2
            move.l  d2,d3               ; save last in d3
            move.l  (sp)+,d2

            ifd     DIRECT_REG
            move.l  d0,d5
            move.l  d1,d6
            movea.l a0,a5
            movea.l a1,a0               ; a0 = DCTblock
            movea.l 4(sp),a1            ; a1 = dest
            move.l  8(sp),d0            ; d0 = stride
            move.l  d3,d1               ; d1 = last
            bsr.w   _idct_add_reg
            move.l  d5,d0
            move.l  d6,d1
            movea.l a5,a0
            lea     O_DCTBLK(a4),a1
            rts
            else
            movem.l d0-d1/a0,-(sp)
            ; 12B pushed -> ret=12(sp), dest=16(sp), stride=20(sp)
            move.l  20(sp),-(sp)        ; stride
            move.l  20(sp),-(sp)        ; dest
            move.l  a1,-(sp)            ; block
            move.l  d3,-(sp)            ; last
            movea.l _mpeg2_idct_add,a5
            jsr     (a5)
            lea     16(sp),sp
            movem.l (sp)+,d0-d1/a0
            lea     O_DCTBLK(a4),a1
            rts
            endc

; =========================================================================
; Helper: get_motion_delta (d3=f_code, d0/d1/a0=bitstream) -> d4=delta
; Clobbers: d5, d6, a5
; =========================================================================
do_mv_delta:
            tst.l   d0
            bpl.s   .mvd_nz
            add.l   d0,d0
            addq.l  #1,d1
            moveq   #0,d4
            rts
.mvd_nz:
            cmpi.l  #$0C000000,d0
            blo.s   .mvd_10
            move.l  d0,d4
            rol.l   #5,d4
            andi.l  #$1E,d4
            lea     _MV_4,a5
            adda.l  d4,a5
            moveq   #0,d4
            move.b  (a5),d4             ; tab->delta
            lsl.l   d3,d4
            addq.l  #1,d4
            moveq   #0,d5
            move.b  1(a5),d5            ; tab->len
            lsl.l   d5,d0
            add.l   d5,d1
            add.l   d3,d1
            addq.l  #1,d1
            move.l  d0,d6               ; sign in MSB
            add.l   d0,d0
            tst.l   d3
            beq.s   .mvd_sign
            move.l  d0,d5
            moveq   #32,d2
            sub.l   d3,d2
            lsr.l   d2,d5
            add.l   d5,d4
            lsl.l   d3,d0
            bra.s   .mvd_sign
.mvd_10:
            move.l  d0,d4
            moveq   #22,d5
            lsr.l   d5,d4
            add.l   d4,d4
            lea     _MV_10,a5
            adda.l  d4,a5
            moveq   #0,d4
            move.b  (a5),d4
            lsl.l   d3,d4
            addq.l  #1,d4
            moveq   #0,d5
            move.b  1(a5),d5
            lsl.l   d5,d0
            add.l   d5,d1
            addq.l  #1,d1
            move.l  d0,d6
            add.l   d0,d0
            tst.l   d3
            beq.s   .mvd_sign
            move.l  d4,-(sp)
            move.l  d6,-(sp)
            NB_M
            move.l  (sp)+,d6
            move.l  (sp)+,d4
            move.l  d0,d5
            moveq   #32,d2
            sub.l   d3,d2
            lsr.l   d2,d5
            add.l   d5,d4
            lsl.l   d3,d0
            add.l   d3,d1
.mvd_sign:
            tst.l   d6
            bpl.s   .mvd_done
            neg.l   d4
.mvd_done:
            rts

; =========================================================================
; Helper: do_motion_frame (a3=motion_t*, a5=mc_table*, a4=decoder, d0/d1/a0=bitstream)
; =========================================================================
do_motion_frame:
            movem.l d2-d3/a6,-(sp)
            movea.l a5,a6               ; a6 = mc_table

            ; motion_x
            NB_M
            move.l  M_FCODE0(a3),d3
            bsr.w   do_mv_delta
            add.l   M_PMV00(a3),d4
            moveq   #27,d5
            sub.l   d3,d5
            lsl.l   d5,d4
            asr.l   d5,d4
            move.l  d4,M_PMV00(a3)
            move.l  d4,M_PMV10(a3)
            move.l  d4,-(sp)            ; save motion_x (do_mv_delta clobbers d2)

            ; motion_y
            NB_M
            move.l  M_FCODE1(a3),d3
            bsr.w   do_mv_delta
            add.l   M_PMV01(a3),d4
            moveq   #27,d5
            sub.l   d3,d5
            lsl.l   d5,d4
            asr.l   d5,d4
            move.l  d4,M_PMV01(a3)
            move.l  d4,M_PMV11(a3)
            move.l  d4,d3               ; d3 = motion_y
            move.l  (sp)+,d2            ; d2 = motion_x

            bsr.w   emit_mc_420_16
            movem.l (sp)+,d2-d3/a6
            rts

do_motion_reuse:
            movem.l d2-d3/a6,-(sp)
            movea.l a5,a6
            move.l  M_PMV00(a3),d2
            move.l  M_PMV01(a3),d3
            bsr.w   emit_mc_420_16
            movem.l (sp)+,d2-d3/a6
            rts

; Batched unclamped B-skip MC: a3=motion_t*, a5=mc_table*, a4=decoder, d4=k (>=1)
; Preserves: d0, d1, d7, a0, a1, a2, a4
            ifd     DIRECT_REG
do_motion_reuse_batch:
            movem.l d0-d7/a0-a3/a6,-(sp)
            movea.l a5,a6               ; a6 = mc_table
            move.l  d4,d7               ; d7 = k (>= 1)
            move.l  M_PMV00(a3),d2      ; mx
            move.l  M_PMV01(a3),d3      ; my

            ; Check if ALL k MBs in this row are completely unclamped!
            move.l  O_VOFFSET(a4),d5
            add.l   d5,d5
            add.l   d3,d5               ; pos_y = 2*v_offset + my
            cmp.l   O_LIMITY16(a4),d5
            bhi.w   .mrb_fallback

            move.l  O_OFFSET(a4),d4
            add.l   d4,d4
            add.l   d2,d4               ; pos_x_start = 2*offset + mx
            cmp.l   O_LIMITX(a4),d4
            bhi.w   .mrb_fallback

            move.l  d7,d6
            subq.l  #1,d6
            lsl.l   #5,d6               ; (k-1) * 32 (half-pel)
            add.l   d4,d6               ; pos_x_end
            cmp.l   O_LIMITX(a4),d6
            bhi.w   .mrb_fallback

            ; Unclamped fast path! Compute Y kernel + base ptrs ONCE.
            move.l  d5,d6
            andi.l  #1,d6
            add.l   d6,d6
            move.l  d4,d0
            andi.l  #1,d0
            or.l    d0,d6
            lsl.l   #2,d6
            movea.l (a6,d6.l),a5        ; y_fn

            lsr.l   #1,d4
            lsr.l   #1,d5
            move.l  O_STRIDE(a4),d0
            muls.l  d0,d5
            add.l   d4,d5
            movea.l M_REF0(a3),a2
            adda.l  d5,a2               ; refY
            move.l  a3,-(sp)            ; save motion_t*
            movea.l O_DEST0(a4),a3
            adda.l  O_OFFSET(a4),a3     ; dstY
            move.l  d0,d4               ; stride in d4
            move.l  d7,d6
            subq.l  #1,d6               ; k-1
            move.l  a5,-(sp)            ; save y_fn
.mrb_y_lp:
            movea.l a3,a0
            movea.l a2,a1
            move.l  d4,d0
            moveq   #15,d1
            movea.l (sp),a5
            jsr     (a5)
            lea     16(a2),a2
            lea     16(a3),a3
            dbra    d6,.mrb_y_lp
            addq.l  #4,sp               ; pop y_fn
            movea.l (sp)+,a3            ; restore motion_t*

            ; Chroma motion_x /= 2, motion_y /= 2 (round toward zero)
            tst.l   d2
            bpl.s   .mrb_mxp
            addq.l  #1,d2
.mrb_mxp:
            asr.l   #1,d2
            tst.l   d3
            bpl.s   .mrb_myp
            addq.l  #1,d3
.mrb_myp:
            asr.l   #1,d3

            move.l  d3,d6
            andi.l  #1,d6
            add.l   d6,d6
            move.l  d2,d0
            andi.l  #1,d0
            or.l    d0,d6
            lsl.l   #2,d6
            addi.l  #16,d6
            movea.l (a6,d6.l),a5        ; uv_fn
            move.l  a5,-(sp)            ; (sp) = uv_fn

            move.l  O_OFFSET(a4),d4
            add.l   d2,d4
            asr.l   #1,d4
            move.l  O_VOFFSET(a4),d5
            add.l   d3,d5
            asr.l   #1,d5
            move.l  O_UVSTRIDE(a4),d2   ; d2 = uv_stride
            muls.l  d2,d5
            add.l   d4,d5               ; d5 = chroma ref offset
            move.l  O_OFFSET(a4),d3
            lsr.l   #1,d3               ; d3 = chroma dest offset

            ; U run (k blocks of 8x8)
            movea.l M_REF0+4(a3),a2
            adda.l  d5,a2
            movea.l O_DEST1(a4),a6
            adda.l  d3,a6
            move.l  d7,d6
            subq.l  #1,d6
.mrb_u_lp:
            movea.l a6,a0
            movea.l a2,a1
            move.l  d2,d0
            moveq   #7,d1
            movea.l (sp),a5
            jsr     (a5)
            lea     8(a2),a2
            lea     8(a6),a6
            dbra    d6,.mrb_u_lp

            ; V run (k blocks of 8x8)
            movea.l M_REF0+8(a3),a2
            adda.l  d5,a2
            movea.l O_DEST2(a4),a6
            adda.l  d3,a6
            move.l  d7,d6
            subq.l  #1,d6
.mrb_v_lp:
            movea.l a6,a0
            movea.l a2,a1
            move.l  d2,d0
            moveq   #7,d1
            movea.l (sp),a5
            jsr     (a5)
            lea     8(a2),a2
            lea     8(a6),a6
            dbra    d6,.mrb_v_lp

            addq.l  #4,sp               ; pop uv_fn
            movem.l (sp)+,d0-d7/a0-a3/a6
            rts

.mrb_fallback:
            ; Rare edge-clamped run: fall back to 1-MB-at-a-time emit_mc_420_16
            move.l  O_OFFSET(a4),-(sp)  ; save original offset
            subq.l  #1,d7
.mrb_fb_lp:
            move.l  M_PMV00(a3),d2
            move.l  M_PMV01(a3),d3
            bsr.w   emit_mc_420_16
            addi.l  #16,O_OFFSET(a4)
            dbra    d7,.mrb_fb_lp
            move.l  (sp)+,O_OFFSET(a4)  ; restore original offset
            movem.l (sp)+,d0-d7/a0-a3/a6
            rts
            endc

; Common 16x16 + 8x8 + 8x8 MC emitter
; d2=motion_x, d3=motion_y, a3=motion_t*, a6=mc_table*, a4=decoder
emit_mc_420_16:
            movem.l d0-d1/a0,-(sp)

            ; pos_x = 2*offset + motion_x
            move.l  O_OFFSET(a4),d4
            add.l   d4,d4
            add.l   d2,d4
            move.l  O_LIMITX(a4),d5
            cmp.l   d5,d4
            bls.s   .em_xok
            tst.l   d4
            bpl.s   .em_xmax
            moveq   #0,d4
            bra.s   .em_xcl
.em_xmax:
            move.l  d5,d4
.em_xcl:
            move.l  O_OFFSET(a4),d2
            add.l   d2,d2
            sub.l   d4,d2
            neg.l   d2                  ; motion_x = pos_x - 2*offset
.em_xok:
            ; pos_y = 2*v_offset + motion_y
            move.l  O_VOFFSET(a4),d5
            add.l   d5,d5
            add.l   d3,d5
            move.l  O_LIMITY16(a4),d6
            cmp.l   d6,d5
            bls.s   .em_yok
            tst.l   d5
            bpl.s   .em_ymax
            moveq   #0,d5
            bra.s   .em_ycl
.em_ymax:
            move.l  d6,d5
.em_ycl:
            move.l  O_VOFFSET(a4),d3
            add.l   d3,d3
            sub.l   d5,d3
            neg.l   d3                  ; motion_y = pos_y - 2*v_offset
.em_yok:
            ; xy_half = ((pos_y & 1) << 1) | (pos_x & 1)
            move.l  d5,d6
            andi.l  #1,d6
            add.l   d6,d6
            move.l  d4,d0
            andi.l  #1,d0
            or.l    d0,d6
            lsl.l   #2,d6               ; table index * 4

            ; ref_y = ref[0] + (pos_x >> 1) + (pos_y >> 1) * stride
            lsr.l   #1,d4
            lsr.l   #1,d5
            move.l  O_STRIDE(a4),d0
            muls.l  d0,d5
            add.l   d4,d5
            movea.l M_REF0(a3),a1
            adda.l  d5,a1
            movea.l O_DEST0(a4),a0
            adda.l  O_OFFSET(a4),a0

            ifd     DIRECT_REG
            moveq   #15,d1              ; height - 1
            movea.l (a6,d6.l),a5
            jsr     (a5)
            else
            moveq   #16,d1
            move.l  d1,-(sp)            ; height=16
            move.l  d0,-(sp)            ; stride
            move.l  a1,-(sp)            ; ref
            move.l  a0,-(sp)            ; dest
            movea.l (a6,d6.l),a5
            jsr     (a5)
            lea     16(sp),sp
            endc

            ; chroma motion_x /= 2, motion_y /= 2 (round toward zero!)
            tst.l   d2
            bpl.s   .em_mxp
            addq.l  #1,d2
.em_mxp:
            asr.l   #1,d2
            tst.l   d3
            bpl.s   .em_myp
            addq.l  #1,d3
.em_myp:
            asr.l   #1,d3

            ; xy_half = ((motion_y & 1) << 1) | (motion_x & 1)
            move.l  d3,d6
            andi.l  #1,d6
            add.l   d6,d6
            move.l  d2,d0
            andi.l  #1,d0
            or.l    d0,d6
            lsl.l   #2,d6
            addi.l  #16,d6              ; table[4 + xy_half]

            ; offset = ((decoder->offset + motion_x) >> 1) +
            ;          ((decoder->v_offset + motion_y) >> 1) * uv_stride
            move.l  O_OFFSET(a4),d4
            add.l   d2,d4
            asr.l   #1,d4
            move.l  O_VOFFSET(a4),d5
            add.l   d3,d5
            asr.l   #1,d5
            move.l  O_UVSTRIDE(a4),d0
            muls.l  d0,d5
            add.l   d4,d5               ; d5 = chroma ref offset

            move.l  O_OFFSET(a4),d4
            lsr.l   #1,d4               ; d4 = chroma dest offset

            ; U block (8x8)
            movea.l M_REF0+4(a3),a1
            adda.l  d5,a1
            movea.l O_DEST1(a4),a0
            adda.l  d4,a0
            ifd     DIRECT_REG
            move.l  d0,d2               ; save uv_stride
            move.l  d4,d3               ; save chroma dest offset
            moveq   #7,d1               ; height - 1
            movea.l (a6,d6.l),a5
            jsr     (a5)
            ; V block (8x8)
            move.l  d2,d0               ; restore uv_stride
            movea.l M_REF0+8(a3),a1
            adda.l  d5,a1
            movea.l O_DEST2(a4),a0
            adda.l  d3,a0
            moveq   #7,d1
            movea.l (a6,d6.l),a5
            jsr     (a5)
            else
            moveq   #8,d1
            move.l  d1,-(sp)
            move.l  d0,-(sp)
            move.l  a1,-(sp)
            move.l  a0,-(sp)
            movea.l (a6,d6.l),a5
            jsr     (a5)
            lea     16(sp),sp

            ; V block (8x8)
            movea.l M_REF0+8(a3),a1
            adda.l  d5,a1
            movea.l O_DEST2(a4),a0
            adda.l  d4,a0
            moveq   #8,d1
            move.l  d1,-(sp)
            move.l  d0,-(sp)
            move.l  a1,-(sp)
            move.l  a0,-(sp)
            movea.l (a6,d6.l),a5
            jsr     (a5)
            lea     16(sp),sp
            endc

            movem.l (sp)+,d0-d1/a0
            lea     O_DCTBLK(a4),a1
            rts

; =========================================================================
; Helper: do_motion_fr_field (a3=motion_t*, a5=mc_table*, a4=decoder, d0/d1/a0=bitstream)
; Exact port of libmpeg2 motion_fr_field_420()
; =========================================================================
do_motion_fr_field:
            movem.l d2-d3/a6,-(sp)
            movea.l a5,a6               ; a6 = mc_table

            ; ---- Field 0 (dest_field = 0) ----
            NB_M
            moveq   #0,d4
            tst.l   d0
            bpl.s   .mff_s0
            moveq   #1,d4
.mff_s0:
            add.l   d0,d0
            addq.l  #1,d1
            move.l  d4,-(sp)            ; save src_field0

            ; motion_x0
            NB_M
            move.l  M_FCODE0(a3),d3
            bsr.w   do_mv_delta
            add.l   M_PMV00(a3),d4
            moveq   #27,d5
            sub.l   d3,d5
            lsl.l   d5,d4
            asr.l   d5,d4
            move.l  d4,M_PMV00(a3)
            move.l  d4,-(sp)            ; save motion_x0

            ; motion_y0 = (pmv[0][1] >> 1) + delta
            NB_M
            move.l  M_FCODE1(a3),d3
            bsr.w   do_mv_delta
            move.l  M_PMV01(a3),d5
            asr.l   #1,d5
            add.l   d5,d4
            move.l  d4,d3               ; d3 = motion_y0
            add.l   d4,d4
            move.l  d4,M_PMV01(a3)      ; pmv[0][1] = motion_y0 << 1
            move.l  (sp)+,d2            ; d2 = motion_x0
            move.l  (sp)+,d4            ; d4 = src_field0
            moveq   #0,d5               ; d5 = dest_field0 = 0
            bsr.s   emit_mc_field_420

            ; ---- Field 1 (dest_field = 1) ----
            NB_M
            moveq   #0,d4
            tst.l   d0
            bpl.s   .mff_s1
            moveq   #1,d4
.mff_s1:
            add.l   d0,d0
            addq.l  #1,d1
            move.l  d4,-(sp)            ; save src_field1

            ; motion_x1
            NB_M
            move.l  M_FCODE0(a3),d3
            bsr.w   do_mv_delta
            add.l   M_PMV10(a3),d4
            moveq   #27,d5
            sub.l   d3,d5
            lsl.l   d5,d4
            asr.l   d5,d4
            move.l  d4,M_PMV10(a3)
            move.l  d4,-(sp)            ; save motion_x1

            ; motion_y1 = (pmv[1][1] >> 1) + delta
            NB_M
            move.l  M_FCODE1(a3),d3
            bsr.w   do_mv_delta
            move.l  M_PMV11(a3),d5
            asr.l   #1,d5
            add.l   d5,d4
            move.l  d4,d3               ; d3 = motion_y1
            add.l   d4,d4
            move.l  d4,M_PMV11(a3)      ; pmv[1][1] = motion_y1 << 1
            move.l  (sp)+,d2            ; d2 = motion_x1
            move.l  (sp)+,d4            ; d4 = src_field1
            moveq   #1,d5               ; d5 = dest_field1 = 1
            bsr.s   emit_mc_field_420

            movem.l (sp)+,d2-d3/a6
            rts

; d2=motion_x, d3=motion_y, d4=src_field, d5=dest_field, a3=motion_t*, a6=mc_table*, a4=decoder
emit_mc_field_420:
            movem.l d0-d1/a0,-(sp)
            move.l  d4,-(sp)            ; 4(sp) = src_field
            move.l  d5,-(sp)            ; (sp)  = dest_field

            ; pos_x = 2*offset + motion_x
            move.l  O_OFFSET(a4),d4
            add.l   d4,d4
            add.l   d2,d4
            move.l  O_LIMITX(a4),d5
            cmp.l   d5,d4
            bls.s   .ef_xok
            tst.l   d4
            bpl.s   .ef_xmax
            moveq   #0,d4
            bra.s   .ef_xcl
.ef_xmax:
            move.l  d5,d4
.ef_xcl:
            move.l  O_OFFSET(a4),d2
            add.l   d2,d2
            sub.l   d4,d2
            neg.l   d2
.ef_xok:
            ; pos_y = v_offset + motion_y (clamped to O_LIMITY!)
            move.l  O_VOFFSET(a4),d5
            add.l   d3,d5
            move.l  O_LIMITY(a4),d6
            cmp.l   d6,d5
            bls.s   .ef_yok
            tst.l   d5
            bpl.s   .ef_ymax
            moveq   #0,d5
            bra.s   .ef_ycl
.ef_ymax:
            move.l  d6,d5
.ef_ycl:
            move.l  O_VOFFSET(a4),d3
            sub.l   d5,d3
            neg.l   d3
.ef_yok:
            ; xy_half = ((pos_y & 1) << 1) | (pos_x & 1)
            move.l  d5,d6
            andi.l  #1,d6
            add.l   d6,d6
            move.l  d4,d0
            andi.l  #1,d0
            or.l    d0,d6
            lsl.l   #2,d6

            ; ref_y = ref[0] + (pos_x >> 1) + ((pos_y & ~1) + src_field) * stride
            lsr.l   #1,d4
            andi.l  #-2,d5
            add.l   4(sp),d5            ; + src_field
            move.l  O_STRIDE(a4),d0
            muls.l  d0,d5
            add.l   d4,d5
            movea.l M_REF0(a3),a1
            adda.l  d5,a1

            ; dest_y = dest[0] + dest_field * stride + offset
            movea.l O_DEST0(a4),a0
            adda.l  O_OFFSET(a4),a0
            tst.l   (sp)                ; dest_field != 0?
            beq.s   .ef_dy0
            adda.l  d0,a0
.ef_dy0:
            add.l   d0,d0               ; 2 * stride
            ifd     DIRECT_REG
            moveq   #7,d1               ; height = 8 (8 - 1 = 7)
            movea.l (a6,d6.l),a5
            jsr     (a5)
            else
            moveq   #8,d1
            move.l  d1,-(sp)
            move.l  d0,-(sp)
            move.l  a1,-(sp)
            move.l  a0,-(sp)
            movea.l (a6,d6.l),a5
            jsr     (a5)
            lea     16(sp),sp
            endc

            ; chroma motion_x /= 2, motion_y /= 2 (round toward zero)
            tst.l   d2
            bpl.s   .ef_mxp
            addq.l  #1,d2
.ef_mxp:
            asr.l   #1,d2
            tst.l   d3
            bpl.s   .ef_myp
            addq.l  #1,d3
.ef_myp:
            asr.l   #1,d3

            ; xy_half = ((motion_y & 1) << 1) | (motion_x & 1)
            move.l  d3,d6
            andi.l  #1,d6
            add.l   d6,d6
            move.l  d2,d0
            andi.l  #1,d0
            or.l    d0,d6
            lsl.l   #2,d6
            addi.l  #16,d6              ; table[4 + xy_half]

            ; offset = ((offset + motion_x) >> 1) +
            ;          ((v_offset >> 1) + (motion_y & ~1) + src_field) * uv_stride
            move.l  O_OFFSET(a4),d4
            add.l   d2,d4
            asr.l   #1,d4
            move.l  O_VOFFSET(a4),d5
            asr.l   #1,d5
            andi.l  #-2,d3
            add.l   d3,d5
            add.l   4(sp),d5            ; + src_field
            move.l  O_UVSTRIDE(a4),d0
            muls.l  d0,d5
            add.l   d4,d5               ; d5 = chroma ref offset

            move.l  O_OFFSET(a4),d4
            lsr.l   #1,d4               ; d4 = chroma dest offset
            tst.l   (sp)                ; dest_field != 0?
            beq.s   .ef_duv0
            add.l   d0,d4
.ef_duv0:
            add.l   d0,d0               ; 2 * uv_stride
            addq.l  #8,sp               ; pop dest_field, src_field

            ; U block (height=4)
            movea.l M_REF0+4(a3),a1
            adda.l  d5,a1
            movea.l O_DEST1(a4),a0
            adda.l  d4,a0
            ifd     DIRECT_REG
            move.l  d0,d2
            move.l  d4,d3
            moveq   #3,d1               ; height = 4 (4 - 1 = 3)
            movea.l (a6,d6.l),a5
            jsr     (a5)
            ; V block (height=4)
            move.l  d2,d0
            movea.l M_REF0+8(a3),a1
            adda.l  d5,a1
            movea.l O_DEST2(a4),a0
            adda.l  d3,a0
            moveq   #3,d1
            movea.l (a6,d6.l),a5
            jsr     (a5)
            else
            moveq   #4,d1
            move.l  d1,-(sp)
            move.l  d0,-(sp)
            move.l  a1,-(sp)
            move.l  a0,-(sp)
            movea.l (a6,d6.l),a5
            jsr     (a5)
            lea     16(sp),sp
            ; V block (height=4)
            movea.l M_REF0+8(a3),a1
            adda.l  d5,a1
            movea.l O_DEST2(a4),a0
            adda.l  d4,a0
            moveq   #4,d1
            move.l  d1,-(sp)
            move.l  d0,-(sp)
            move.l  a1,-(sp)
            move.l  a0,-(sp)
            movea.l (a6,d6.l),a5
            jsr     (a5)
            lea     16(sp),sp
            endc

            movem.l (sp)+,d0-d1/a0
            lea     O_DCTBLK(a4),a1
            rts

; =========================================================================
; Helper: do_motion_zero (a3=motion_t*, a5=mc_table*, a4=decoder)
; =========================================================================
do_motion_zero:
            movem.l d0-d1/a0/a6,-(sp)
            movea.l a5,a6
            move.l  O_OFFSET(a4),d4
            move.l  O_VOFFSET(a4),d5
            move.l  O_STRIDE(a4),d0
            muls.l  d0,d5               ; d5 = v_offset * stride (save for UV!)
            move.l  d5,d6
            add.l   d4,d5               ; Y offset = v_offset*stride + offset

            movea.l M_REF0(a3),a1
            adda.l  d5,a1
            movea.l O_DEST0(a4),a0
            adda.l  d4,a0
            ifd     DIRECT_REG
            moveq   #15,d1
            bsr.w   _mc_put_o_16_reg
            else
            moveq   #16,d1
            move.l  d1,-(sp)
            move.l  d0,-(sp)
            move.l  a1,-(sp)
            move.l  a0,-(sp)
            movea.l (a6),a5             ; table[0]
            jsr     (a5)
            lea     16(sp),sp
            endc

            ; Reuse d6 = v_offset*stride -> UV_offset = (v_offset*stride)>>2 + (offset>>1)
            move.l  O_OFFSET(a4),d4
            lsr.l   #1,d4
            move.l  d6,d5
            lsr.l   #2,d5
            add.l   d4,d5
            move.l  O_UVSTRIDE(a4),d0

            movea.l M_REF0+4(a3),a1
            adda.l  d5,a1
            movea.l O_DEST1(a4),a0
            adda.l  d4,a0
            ifd     DIRECT_REG
            move.l  d0,d6               ; save uv_stride in d6 (zero stack!)
            moveq   #7,d1
            bsr.w   _mc_put_o_8_reg
            move.l  d6,d0
            movea.l M_REF0+8(a3),a1
            adda.l  d5,a1
            movea.l O_DEST2(a4),a0
            adda.l  d4,a0
            moveq   #7,d1
            bsr.w   _mc_put_o_8_reg
            else
            moveq   #8,d1
            move.l  d1,-(sp)
            move.l  d0,-(sp)
            move.l  a1,-(sp)
            move.l  a0,-(sp)
            movea.l 16(a6),a5           ; table[4]
            jsr     (a5)
            lea     16(sp),sp

            movea.l M_REF0+8(a3),a1
            adda.l  d5,a1
            movea.l O_DEST2(a4),a0
            adda.l  d4,a0
            moveq   #8,d1
            move.l  d1,-(sp)
            move.l  d0,-(sp)
            move.l  a1,-(sp)
            move.l  a0,-(sp)
            movea.l 16(a6),a5           ; table[4]
            jsr     (a5)
            lea     16(sp),sp
            endc

            movem.l (sp)+,d0-d1/a0/a6
            lea     O_DCTBLK(a4),a1
            rts
