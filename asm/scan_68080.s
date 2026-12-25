; asm/scan_68080.s
; Apollo 68080 fast 4-byte SWAR MPEG-2 startcode scanner (0x00 0x00 0x01 XX)
;
; uint8_t *scan_startcode_68080(const uint8_t *start, const uint8_t *limit, uint32_t *shift_io);
;   Returns pointer right AFTER the startcode byte XX if found, else NULL.
;   Updates *shift_io to 0xFFFFFF00 on match, or to the trailing shift on miss.
;
; Assemble: vasmm68k_mot -Fhunk -m68080 -opt-speed

            section code,code

            xdef    _scan_startcode_68080

            cnop    0,16
_scan_startcode_68080:
            movem.l d2-d5/d6-d7/a2,-(sp)
            ; 7 regs = 28B + 4B ret = 32(sp)
            movea.l 32(sp),a0           ; a0 = current = start
            movea.l 36(sp),a1           ; a1 = limit
            movea.l 40(sp),a2           ; a2 = shift_io
            move.l  (a2),d0             ; d0 = shift

            cmpa.l  a1,a0
            bhs.w   .not_found

            move.l  #$01010101,d7
            move.l  #$80808080,d6
            movea.l a1,a2
            subq.l  #4,a2               ; a2 = limit - 4 (safe if a0 <= a2)

            cmpi.l  #$00000100,d0
            beq.w   .byte_loop
            tst.w   d0
            bne.w   .swar_loop
            bra.w   .byte_loop

.swar_loop:
            cmpa.l  a2,a0
            bhi.w   .byte_loop          ; fewer than 4 bytes remaining
            move.l  (a0)+,d2
            move.l  d2,d3
            sub.l   d7,d3
            not.l   d2
            and.l   d2,d3
            and.l   d6,d3
            beq.w   .swar_loop

            ; At least one 0x00 byte in the 4 bytes just read
            subq.l  #4,a0
            cmpa.l  32(sp),a0           ; still at start?
            beq.w   .recheck_4          ; d0 is already exact input shift
            moveq   #0,d0
            move.b  -3(a0),d0
            lsl.l   #8,d0
            move.b  -2(a0),d0
            lsl.l   #8,d0
            move.b  -1(a0),d0
            lsl.l   #8,d0

.recheck_4:
            moveq   #3,d5               ; scan all 4 bytes (guaranteed a0 + 4 <= limit)
.byte_loop_4:
            moveq   #0,d1
            move.b  (a0)+,d1
            cmpi.l  #$00000100,d0
            beq.w   .found
            or.l    d1,d0
            lsl.l   #8,d0
            dbra    d5,.byte_loop_4
            cmpi.l  #$00000100,d0
            beq.w   .byte_loop
            tst.w   d0
            bne.w   .swar_loop

.byte_loop:
            cmpa.l  a1,a0
            bhs.w   .not_found
            moveq   #0,d1
            move.b  (a0)+,d1
            cmpi.l  #$00000100,d0
            beq.w   .found
            or.l    d1,d0
            lsl.l   #8,d0
            cmpi.l  #$00000100,d0
            beq.w   .byte_loop
            tst.w   d0
            beq.w   .byte_loop
            bra.w   .swar_loop

.found:
            movea.l 40(sp),a2
            move.l  #$FFFFFF00,(a2)
            move.l  a0,d0
            movem.l (sp)+,d2-d5/d6-d7/a2
            rts

.not_found:
            movea.l 40(sp),a2
            move.l  d0,(a2)
            moveq   #0,d0
            movem.l (sp)+,d2-d5/d6-d7/a2
            rts
