; asm/yuv2saga_ammx.s
; Apollo 68080 AMMX YUV420p -> SAGA PiP1 YUV422 (0x0006, Y0 U0 Y1 V0)
; Sequential single-row 64-byte DDR3 burst streaming (32 pixels = 64 bytes/iter + 16px tail).
; void yuv420_to_yuv422_ammx(const uint8_t *y, const uint8_t *u, const uint8_t *v,
;                            uint8_t *dst, uint32_t width, uint32_t height);
;
; Requires width % 16 == 0, height % 2 == 0.
; Assemble: vasmm68k_mot -Fhunk -m68080 -opt-speed

            section code,code

            xdef    _yuv420_to_yuv422_ammx

_yuv420_to_yuv422_ammx:
            movem.l d2-d4/a2-a3,-(sp)
            ; 5 regs = 20B + 4B ret = 24(sp)
            ; 24:y, 28:u, 32:v, 36:dst, 40:width, 44:height
            movea.l 24(sp),a0           ; a0 = y
            movea.l 28(sp),a1           ; a1 = u
            movea.l 32(sp),a2           ; a2 = v
            movea.l 36(sp),a3           ; a3 = dst
            move.l  40(sp),d0           ; d0 = width
            move.l  44(sp),d1           ; d1 = height
            beq.w   .done
            move.l  d0,d3
            lsr.l   #1,d3               ; d3 = uv_stride = width / 2
            lsr.l   #4,d0               ; d0 = width / 16
            beq.w   .done
            move.l  d0,d4
            andi.l  #1,d4               ; d4 = 1 if odd 16px tail exists
            lsr.l   #1,d0               ; d0 = width / 32 (64B bursts per row)
            subq.l  #1,d1               ; row loop count - 1 (odd->even->...->0)

.row_loop:
            move.l  d0,d2
            beq.w   .tail_check
            subq.l  #1,d2
.col32_loop:
            ; First 16 pixels (32 bytes)
            load    (a1),E4             ; u0..u7
            load    (a2),E5             ; v0..v7
            load    (a0),E0             ; y0..y7
            load    8(a0),E7            ; y8..y15
            vperm   #$08192A3B,E4,E5,E1 ; u0 v0 u1 v1 u2 v2 u3 v3
            vperm   #$4C5D6E7F,E4,E5,E6 ; u4 v4 u5 v5 u6 v6 u7 v7
            vperm   #$08192A3B,E0,E1,E2
            vperm   #$4C5D6E7F,E0,E1,E3
            store   E2,(a3)
            store   E3,8(a3)
            vperm   #$08192A3B,E7,E6,E2
            vperm   #$4C5D6E7F,E7,E6,E3
            store   E2,16(a3)
            store   E3,24(a3)

            ; Second 16 pixels (32 bytes -> completes 64-byte DDR3 burst)
            load    8(a1),E4            ; u8..u15
            load    8(a2),E5            ; v8..v15
            load    16(a0),E0           ; y16..y23
            load    24(a0),E7           ; y24..y31
            vperm   #$08192A3B,E4,E5,E1
            vperm   #$4C5D6E7F,E4,E5,E6
            vperm   #$08192A3B,E0,E1,E2
            vperm   #$4C5D6E7F,E0,E1,E3
            store   E2,32(a3)
            store   E3,40(a3)
            vperm   #$08192A3B,E7,E6,E2
            vperm   #$4C5D6E7F,E7,E6,E3
            store   E2,48(a3)
            store   E3,56(a3)

            adda.w  #16,a1
            adda.w  #16,a2
            adda.w  #32,a0
            adda.w  #64,a3
            dbra    d2,.col32_loop

.tail_check:
            tst.l   d4
            beq.s   .row_end
            ; Odd 16px tail (e.g. 720px = 22*32 + 16)
            load    (a1),E4
            addq.l  #8,a1
            load    (a2),E5
            addq.l  #8,a2
            load    (a0),E0
            load    8(a0),E7
            adda.w  #16,a0
            vperm   #$08192A3B,E4,E5,E1
            vperm   #$4C5D6E7F,E4,E5,E6
            vperm   #$08192A3B,E0,E1,E2
            vperm   #$4C5D6E7F,E0,E1,E3
            store   E2,(a3)
            store   E3,8(a3)
            vperm   #$08192A3B,E7,E6,E2
            vperm   #$4C5D6E7F,E7,E6,E3
            store   E2,16(a3)
            store   E3,24(a3)
            adda.w  #32,a3

.row_end:
            btst    #0,d1
            beq.s   .next_row
            suba.l  d3,a1
            suba.l  d3,a2
.next_row:
            dbra    d1,.row_loop

.done:
            movem.l (sp)+,d2-d4/a2-a3
            rts
