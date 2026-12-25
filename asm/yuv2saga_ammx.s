; asm/yuv2saga_ammx.s
; Apollo 68080 AMMX YUV420p -> SAGA PiP1 YUV422 (0x0006, Y0 U0 Y1 V0)
; 2-row fused 64-byte DDR3 burst streaming:
;   - Reads U and V ONCE per row-pair (saves 172.8 KB reads/frame on 720x480!)
;   - Computes UV interleaves ONCE per row-pair (saves 33% of all vperm!)
;   - Uses E0..E15 cleanly to eliminate register hazards
; void yuv420_to_yuv422_ammx(const uint8_t *y, const uint8_t *u, const uint8_t *v,
;                            uint8_t *dst, uint32_t width, uint32_t height);
;
; Requires width % 16 == 0, height % 2 == 0.
; Assemble: vasmm68k_mot -Fhunk -m68080 -opt-speed

            section code,code

            xdef    _yuv420_to_yuv422_ammx

_yuv420_to_yuv422_ammx:
            movem.l d2-d5/a2-a5,-(sp)
            ; 8 regs = 32B + 4B ret = 36(sp)
            ; 36:y, 40:u, 44:v, 48:dst, 52:width, 56:height
            movea.l 36(sp),a0           ; a0 = y_even
            movea.l 40(sp),a1           ; a1 = u
            movea.l 44(sp),a2           ; a2 = v
            movea.l 48(sp),a3           ; a3 = dst_even
            move.l  52(sp),d0           ; d0 = width
            move.l  56(sp),d1           ; d1 = height
            beq.w   .done

            lea     (a0,d0.l),a4        ; a4 = y_odd = y + width
            move.l  d0,d3
            add.l   d3,d3               ; d3 = dst_stride = width * 2
            lea     (a3,d3.l),a5        ; a5 = dst_odd = dst + width * 2

            move.l  d0,d5               ; d5 = width (row-end advance)
            lsr.l   #4,d0               ; d0 = width / 16
            beq.w   .done
            move.l  d0,d4
            andi.l  #1,d4               ; d4 = 1 if odd 16px tail exists
            lsr.l   #1,d0               ; d0 = width / 32 (64B bursts per row)
            lsr.l   #1,d1               ; d1 = height / 2 (row-pairs!)
            beq.w   .done
            subq.l  #1,d1

.row_loop:
            move.l  d0,d2
            beq.w   .tail_check
            subq.l  #1,d2
.col32_loop:
            ; --- First 16 pixels (32 bytes per row, BOTH rows share UV!) ---
            load    (a1),E4             ; u0..u7
            load    (a2),E5             ; v0..v7
            load    (a0),E0             ; ye0..ye7
            load    8(a0),E7            ; ye8..ye15
            load    (a4),E8             ; yo0..yo7
            load    8(a4),E9            ; yo8..yo15

            vperm   #$08192A3B,E4,E5,E1 ; uv0..3
            vperm   #$4C5D6E7F,E4,E5,E6 ; uv4..7

            ; Even row (0..31)
            vperm   #$08192A3B,E0,E1,E2
            vperm   #$4C5D6E7F,E0,E1,E3
            vperm   #$08192A3B,E7,E6,E10
            vperm   #$4C5D6E7F,E7,E6,E11
            store   E2,(a3)
            store   E3,8(a3)
            store   E10,16(a3)
            store   E11,24(a3)

            ; Odd row (0..31) — reuses E1, E6!
            vperm   #$08192A3B,E8,E1,E12
            vperm   #$4C5D6E7F,E8,E1,E13
            vperm   #$08192A3B,E9,E6,E14
            vperm   #$4C5D6E7F,E9,E6,E15
            store   E12,(a5)
            store   E13,8(a5)
            store   E14,16(a5)
            store   E15,24(a5)

            ; --- Second 16 pixels (completes 64B burst on BOTH rows!) ---
            load    8(a1),E4            ; u8..u15
            load    8(a2),E5            ; v8..v15
            load    16(a0),E0           ; ye16..ye23
            load    24(a0),E7           ; ye24..ye31
            load    16(a4),E8           ; yo16..yo23
            load    24(a4),E9           ; yo24..yo31

            vperm   #$08192A3B,E4,E5,E1
            vperm   #$4C5D6E7F,E4,E5,E6

            ; Even row (32..63)
            vperm   #$08192A3B,E0,E1,E2
            vperm   #$4C5D6E7F,E0,E1,E3
            vperm   #$08192A3B,E7,E6,E10
            vperm   #$4C5D6E7F,E7,E6,E11
            store   E2,32(a3)
            store   E3,40(a3)
            store   E10,48(a3)
            store   E11,56(a3)

            ; Odd row (32..63) — reuses E1, E6!
            vperm   #$08192A3B,E8,E1,E12
            vperm   #$4C5D6E7F,E8,E1,E13
            vperm   #$08192A3B,E9,E6,E14
            vperm   #$4C5D6E7F,E9,E6,E15
            store   E12,32(a5)
            store   E13,40(a5)
            store   E14,48(a5)
            store   E15,56(a5)

            adda.w  #16,a1
            adda.w  #16,a2
            adda.w  #32,a0
            adda.w  #32,a4
            adda.w  #64,a3
            adda.w  #64,a5
            dbra    d2,.col32_loop

.tail_check:
            tst.l   d4
            beq.w   .row_end
            ; Odd 16px tail (e.g. 720px = 22*32 + 16)
            load    (a1),E4
            addq.l  #8,a1
            load    (a2),E5
            addq.l  #8,a2
            load    (a0),E0
            load    8(a0),E7
            load    (a4),E8
            load    8(a4),E9
            adda.w  #16,a0
            adda.w  #16,a4

            vperm   #$08192A3B,E4,E5,E1
            vperm   #$4C5D6E7F,E4,E5,E6

            vperm   #$08192A3B,E0,E1,E2
            vperm   #$4C5D6E7F,E0,E1,E3
            vperm   #$08192A3B,E7,E6,E10
            vperm   #$4C5D6E7F,E7,E6,E11
            store   E2,(a3)
            store   E3,8(a3)
            store   E10,16(a3)
            store   E11,24(a3)

            vperm   #$08192A3B,E8,E1,E12
            vperm   #$4C5D6E7F,E8,E1,E13
            vperm   #$08192A3B,E9,E6,E14
            vperm   #$4C5D6E7F,E9,E6,E15
            store   E12,(a5)
            store   E13,8(a5)
            store   E14,16(a5)
            store   E15,24(a5)

            adda.w  #32,a3
            adda.w  #32,a5

.row_end:
            adda.l  d5,a0               ; skip odd y row
            adda.l  d5,a4               ; advance to next odd y row
            adda.l  d3,a3               ; skip odd dst row
            adda.l  d3,a5               ; advance to next odd dst row
            dbra    d1,.row_loop

.done:
            movem.l (sp)+,d2-d5/a2-a5
            rts
