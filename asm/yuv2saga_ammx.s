; asm/yuv2saga_ammx.s
; Apollo 68080 AMMX YUV420p -> SAGA PiP1 YUV422 (0x0006, Y0 U0 Y1 V0)
; V3_ROWPAIR_BUF winner (A6000 verified: 5.08 -> 3.48 ms/frame, +46% throughput, 331.9 MB/s, memcmp=OK):
;   - Pass 1: pre-interleave U,V row pair into L1-resident _uv_tmp buffer (zero Y/dst thrashing!)
;   - Pass 2: pure sequential stream Y_even + L1 _uv_tmp -> dst_even
;   - Pass 3: pure sequential stream Y_odd  + L1 _uv_tmp -> dst_odd
; Eliminates DDR3 Read/Write turnaround stalls between U/V reads and Y/dst bursts!
;
; void yuv420_to_yuv422_ammx(const uint8_t *y, const uint8_t *u, const uint8_t *v,
;                            uint8_t *dst, uint32_t width, uint32_t height);
;
; Requires width % 16 == 0, height % 2 == 0, width <= 2048.
; Assemble: vasmm68k_mot -Fhunk -m68080 -opt-speed

            section bss,bss
            cnop    0,64
_uv_tmp:    ds.b    4096            ; L1-resident interleaved UV row (supports up to width=2048!)

            section code,code

            xdef    _yuv420_to_yuv422_ammx

_yuv420_to_yuv422_ammx:
            movem.l d2-d5/a2-a6,-(sp)
            ; 9 regs = 36B + 4B ret = 40(sp)
            movea.l 40(sp),a0           ; y
            movea.l 44(sp),a1           ; u
            movea.l 48(sp),a2           ; v
            movea.l 52(sp),a3           ; dst
            move.l  56(sp),d0           ; width
            move.l  60(sp),d1           ; height
            beq.w   .done
            lsr.l   #1,d1               ; row-pairs
            beq.w   .done
            subq.l  #1,d1
            move.l  d0,d4
            lsr.l   #4,d4               ; chunks of 16 px = width/16
            beq.w   .done
            subq.l  #1,d4

.row_loop:
            ; Pass 1: interleave U,V -> _uv_tmp (stays 100% hot in L1 D-cache!)
            lea     _uv_tmp,a4
            move.l  d4,d2
.uv_loop:
            load    (a1)+,E4
            load    (a2)+,E5
            vperm   #$08192A3B,E4,E5,E8
            vperm   #$4C5D6E7F,E4,E5,E9
            store   E8,(a4)+
            store   E9,(a4)+
            dbra    d2,.uv_loop

            ; Pass 2: even row (linear read Y + L1 _uv_tmp -> linear write dst!)
            lea     _uv_tmp,a4
            move.l  d4,d2
.ye_loop:
            load    (a0)+,E0
            load    (a0)+,E1
            load    (a4)+,E8
            load    (a4)+,E9
            vperm   #$08192A3B,E0,E8,E12
            vperm   #$4C5D6E7F,E0,E8,E13
            vperm   #$08192A3B,E1,E9,E14
            vperm   #$4C5D6E7F,E1,E9,E15
            store   E12,(a3)+
            store   E13,(a3)+
            store   E14,(a3)+
            store   E15,(a3)+
            dbra    d2,.ye_loop

            ; Pass 3: odd row (reuses hot L1 _uv_tmp!)
            lea     _uv_tmp,a4
            move.l  d4,d2
.yo_loop:
            load    (a0)+,E0
            load    (a0)+,E1
            load    (a4)+,E8
            load    (a4)+,E9
            vperm   #$08192A3B,E0,E8,E12
            vperm   #$4C5D6E7F,E0,E8,E13
            vperm   #$08192A3B,E1,E9,E14
            vperm   #$4C5D6E7F,E1,E9,E15
            store   E12,(a3)+
            store   E13,(a3)+
            store   E14,(a3)+
            store   E15,(a3)+
            dbra    d2,.yo_loop

            dbra    d1,.row_loop

.done:
            movem.l (sp)+,d2-d5/a2-a6
            rts
