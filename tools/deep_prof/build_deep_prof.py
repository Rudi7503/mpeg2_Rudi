import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
PROJ = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT  = os.path.join(HERE, "build")
CC   = "/home/papa/Vampire_V4/ApolloCrossDev/Compilers/GCC-6.50-Dev/bin/m68k-amigaos-gcc"
AS   = "/home/papa/Vampire_V4/ApolloCrossDev/Compilers/GCC-6.50-Dev/bin/vasmm68k_mot"

os.makedirs(OUT, exist_ok=True)

# Bucket IDs (0..31)
# 0: TOTAL_PARSE
# 1: COPY_CHUNK
# 2: SKIP_CHUNK
# 3: SLICE_TOTAL
# 4: VLC_NI
# 5: VLC_B15
# 6: VLC_B14
# 7: IDCT_COPY_DC
# 8: IDCT_COPY_R2Z
# 9: IDCT_COPY_FULL
# 10: IDCT_ADD_DC
# 11: IDCT_ADD_R2Z
# 12: IDCT_ADD_FULL
# 13: MC_FRAME_FN    (do_motion_frame total)
# 14: MC_FIELD_FN    (do_motion_fr_field total)
# 15: MC_ZERO_FN     (do_motion_zero total)
# 16: MC_REUSE_FN    (do_motion_reuse total)
# 17: MV_DELTA       (do_mv_delta total)
# 18: INTRA_DCT_FN   (do_intra_dct total)
# 19: NON_INTRA_FN   (do_non_intra_dct total)
# 20: QSCALE         (do_qscale total)
# 21: NEXT_MB        (do_next_mb total)
# 22..37: MC kernels 0..15 (put_o/x/y/xy_16, put_o/x/y/xy_8, avg_o/x/y/xy_16, avg_o/x/y/xy_8)
# Sub-counters (0..15):
# 0: VLC_NI_COEFFS, 1: VLC_NI_REFILL, 2: VLC_NI_ESC, 3: VLC_NI_LT02
# 4: VLC_B15_COEFFS, 5: VLC_B15_REFILL, 6: VLC_B15_ESC, 7: VLC_B15_LT02
# 8: VLC_B14_COEFFS, 9: VLC_B14_REFILL, 10: VLC_B14_ESC, 11: VLC_B14_LT02
# 12: MB_TOTAL, 13: MB_INTRA, 14: MB_NON_INTRA, 15: MB_SKIPPED

DPROF_MACROS = """
            xref    _g_dp_t0
            xref    _g_dp_ccc
            xref    _g_dp_cnt
            xref    _g_dp_sub

DP_START    macro
            move.l  d0,-(sp)
            dc.w    $4E7A,$0809
            move.l  d0,_g_dp_t0+((\\1)*4)
            move.l  (sp)+,d0
            endm

DP_STOP     macro
            move.l  d0,-(sp)
            dc.w    $4E7A,$0809
            sub.l   _g_dp_t0+((\\1)*4),d0
            add.l   d0,_g_dp_ccc+((\\1)*4)
            addq.l  #1,_g_dp_cnt+((\\1)*4)
            move.l  (sp)+,d0
            endm

DP_INC      macro
            addq.l  #1,_g_dp_sub+((\\1)*4)
            endm
"""

def soften_short_branches(asm_text):
    # Convert .s branches to .w where needed to avoid out-of-range / vasm 2.0f odd-offset bug
    # Only convert bcc.s / bra.s / bsr.s (not dbra)
    return re.sub(r'\b(bra|bsr|beq|bne|bge|blt|bgt|ble|bhi|bls|bhs|blo|bmi|bpl|bcc|bcs)\.s\b', r'\1.w', asm_text)

# 1. Generate slice_deep.s
s_slice = open(f"{PROJ}/asm/slice_68080.s").read()
s_slice = soften_short_branches(s_slice)
s_slice = s_slice.replace("section code,code", "section code,code\n" + DPROF_MACROS, 1)

# Instrument _mpeg2_slice fastpath entry/exit (bucket 3)
s_slice = s_slice.replace(".fastpath:\n", ".fastpath:\n            DP_START 3\n", 1)
s_slice = s_slice.replace(".slice_exit:\n", ".slice_exit:\n            DP_STOP 3\n", 1)

# Instrument MB counters
s_slice = s_slice.replace(".mb_loop:\n", ".mb_loop:\n            DP_INC 12\n", 1)
s_slice = s_slice.replace("; ---- INTRA MACROBLOCK ----\n", "; ---- INTRA MACROBLOCK ----\n            DP_INC 13\n", 1)
s_slice = s_slice.replace(".non_intra_mb:\n", ".non_intra_mb:\n            DP_INC 14\n", 1)

# Instrument helper entry/exit:
# do_qscale (bucket 20)
s_slice = s_slice.replace("do_qscale:\n", "do_qscale:\n            DP_START 20\n", 1)
# Find rts of do_qscale (first rts after do_qscale:)
def wrap_func_rts(txt, label, bucket):
    idx = txt.find(label + ":\n")
    assert idx != -1, f"missing {label}"
    # Find next helper comment or end
    nxt = txt.find("\n; ==", idx + len(label) + 2)
    if nxt == -1: nxt = len(txt)
    body = txt[idx:nxt]
    body_new = body.replace("\n            rts", f"\n            DP_STOP {bucket}\n            rts")
    assert body_new != body, f"no rts in {label}"
    return txt[:idx] + body_new + txt[nxt:]

s_slice = wrap_func_rts(s_slice, "do_qscale", 20)

# do_next_mb (bucket 21)
s_slice = s_slice.replace("do_next_mb:\n", "do_next_mb:\n            DP_START 21\n", 1)
s_slice = wrap_func_rts(s_slice, "do_next_mb", 21)

# do_intra_dct (bucket 18)
s_slice = s_slice.replace("do_intra_dct:\n", "do_intra_dct:\n            DP_START 18\n", 1)
s_slice = wrap_func_rts(s_slice, "do_intra_dct", 18)

# do_non_intra_dct (bucket 19)
s_slice = s_slice.replace("do_non_intra_dct:\n", "do_non_intra_dct:\n            DP_START 19\n", 1)
s_slice = wrap_func_rts(s_slice, "do_non_intra_dct", 19)

# do_mv_delta (bucket 17)
s_slice = s_slice.replace("do_mv_delta:\n", "do_mv_delta:\n            DP_START 17\n", 1)
s_slice = wrap_func_rts(s_slice, "do_mv_delta", 17)

# do_motion_frame (bucket 13), do_motion_reuse (bucket 16), do_motion_fr_field (bucket 14), do_motion_zero (bucket 15)
s_slice = s_slice.replace("do_motion_frame:\n", "do_motion_frame:\n            DP_START 13\n", 1)
# do_motion_frame ends before do_motion_reuse:
i1 = s_slice.find("do_motion_frame:\n")
i2 = s_slice.find("do_motion_reuse:\n")
b = s_slice[i1:i2].replace("\n            rts", "\n            DP_STOP 13\n            rts")
s_slice = s_slice[:i1] + b + s_slice[i2:]

s_slice = s_slice.replace("do_motion_reuse:\n", "do_motion_reuse:\n            DP_START 16\n", 1)
i1 = s_slice.find("do_motion_reuse:\n")
i2 = s_slice.find("emit_mc_420_16:\n")
b = s_slice[i1:i2].replace("\n            rts", "\n            DP_STOP 16\n            rts")
s_slice = s_slice[:i1] + b + s_slice[i2:]

s_slice = s_slice.replace("do_motion_fr_field:\n", "do_motion_fr_field:\n            DP_START 14\n", 1)
i1 = s_slice.find("do_motion_fr_field:\n")
i2 = s_slice.find("emit_mc_field_420:\n")
b = s_slice[i1:i2].replace("\n            rts", "\n            DP_STOP 14\n            rts")
s_slice = s_slice[:i1] + b + s_slice[i2:]

s_slice = s_slice.replace("do_motion_zero:\n", "do_motion_zero:\n            DP_START 15\n", 1)
s_slice = wrap_func_rts(s_slice, "do_motion_zero", 15)

# Also count skipped MBs in .skip_p_loop / .skip_b_loop
s_slice = s_slice.replace(".skip_p_loop:\n", ".skip_p_loop:\n            DP_INC 15\n", 1)
s_slice = s_slice.replace(".skip_b_loop:\n", ".skip_b_loop:\n            DP_INC 15\n", 1)

open(f"{OUT}/slice_deep.s", "w").write(s_slice)

# 2. Generate vlc_deep.s (exact CCC for VLC_NI=4, VLC_B15=5, VLC_B14=6 + coeff/refill/esc/lt02 counters)
s_vlc = open(f"{PROJ}/asm/vlc_68080.s").read()
s_vlc = soften_short_branches(s_vlc)
s_vlc = s_vlc.replace('include "asm/vlc_fast_lut.inc"', f'include "{PROJ}/asm/vlc_fast_lut.inc"')
s_vlc = s_vlc.replace("section code,code", "section code,code\n" + DPROF_MACROS, 1)

s_vlc = s_vlc.replace("_vlc_non_intra_reg:\n", "_vlc_non_intra_reg:\n            DP_START 4\n", 1)
s_vlc = s_vlc.replace("_vlc_b15_reg:\n", "_vlc_b15_reg:\n            DP_START 5\n", 1)
s_vlc = s_vlc.replace("_vlc_b14_reg:\n", "_vlc_b14_reg:\n            DP_START 6\n", 1)

# Wrap the 3 rts of .done, .b15_done, .b14_done
for lbl, bkt in [(".done:\n", 4), (".b15_done:\n", 5), (".b14_done:\n", 6)]:
    p = s_vlc.find(lbl)
    assert p != -1, f"missing {lbl}"
    r = s_vlc.find("            rts", p)
    assert r != -1
    s_vlc = s_vlc[:r] + f"            DP_STOP {bkt}\n            rts" + s_vlc[r+len("            rts"):]

# Coeff, refill, escape, lt_0200 counters (note: DP_INC changes CC! Place ONLY where CC is dead!)
# .normal_code / .b15_normal / .b14_normal: CC is dead right at label!
s_vlc = s_vlc.replace(".normal_code:\n", ".normal_code:\n            DP_INC 0\n", 1)
s_vlc = s_vlc.replace(".b15_normal:\n",  ".b15_normal:\n            DP_INC 4\n", 1)
s_vlc = s_vlc.replace(".b14_normal:\n",  ".b14_normal:\n            DP_INC 8\n", 1)

# Refill counters: right after ble.w .loop / .b15_loop / .b14_loop (CC is dead!)
s_vlc = s_vlc.replace("ble.w   .loop               ; 1 taken branch when bits <= 0!\n",
                      "ble.w   .loop               ; 1 taken branch when bits <= 0!\n            DP_INC 1\n", 1)
s_vlc = s_vlc.replace("ble.w   .b15_loop           ; 1 taken branch when bits <= 0!\n",
                      "ble.w   .b15_loop           ; 1 taken branch when bits <= 0!\n            DP_INC 5\n", 1)
s_vlc = s_vlc.replace("ble.w   .b14_loop           ; 1 taken branch when bits <= 0!\n",
                      "ble.w   .b14_loop           ; 1 taken branch when bits <= 0!\n            DP_INC 9\n", 1)

# lt_0200 counters: right at .lt_0200 / .b15_lt_0200 / .b14_lt_0200
s_vlc = s_vlc.replace(".lt_0200:\n",     ".lt_0200:\n            DP_INC 3\n", 1)
s_vlc = s_vlc.replace(".b15_lt_0200:\n", ".b15_lt_0200:\n            DP_INC 7\n", 1)
s_vlc = s_vlc.replace(".b14_lt_0200:\n", ".b14_lt_0200:\n            DP_INC 11\n", 1)

# Escape counters (only real escapes, AFTER bge.w .done checks so B15 EOB isn't counted!):
s_vlc = s_vlc.replace("            cmp.l   d7,d2\n            bge.w   .done\n\n            lsl.l   #8,d0\n",
                      "            cmp.l   d7,d2\n            bge.w   .done\n            DP_INC 2\n\n            lsl.l   #8,d0\n", 1)
s_vlc = s_vlc.replace("            cmp.l   d7,d2\n            bge.w   .b15_done\n\n            lsl.l   #8,d0\n",
                      "            cmp.l   d7,d2\n            bge.w   .b15_done\n            DP_INC 6\n\n            lsl.l   #8,d0\n", 1)
s_vlc = s_vlc.replace("            cmp.l   d7,d2\n            bge.w   .b14_done\n\n            lsl.l   #8,d0\n",
                      "            cmp.l   d7,d2\n            bge.w   .b14_done\n            DP_INC 10\n\n            lsl.l   #8,d0\n", 1)

# Add ASM probe calibration routines at end of slice_deep.s
CAL_ASM = """
            xdef    _dp_cal_probe
            xdef    _dp_cal_inc
_dp_cal_probe:
            move.l  4(sp),d1
            subq.l  #1,d1
            dc.w    $4E7A,$0809
            move.l  d0,a0
.cp_lp:
            DP_START 39
            DP_STOP  39
            dbra    d1,.cp_lp
            dc.w    $4E7A,$0809
            sub.l   a0,d0
            rts

_dp_cal_inc:
            move.l  4(sp),d1
            subq.l  #1,d1
            dc.w    $4E7A,$0809
            move.l  d0,a0
.ci_lp:
            DP_INC  15
            dbra    d1,.ci_lp
            dc.w    $4E7A,$0809
            sub.l   a0,d0
            rts
"""
s_slice = open(f"{OUT}/slice_deep.s").read()
# Also count C fallbacks in sub[11]? No, sub[11] is B14_LT02! Add g_dp_fallback or reuse g_dp_cnt[39]
s_slice = s_slice.replace(".fallback:\n            jmp     _mpeg2_slice_c",
                          ".fallback:\n            addq.l  #1,_g_dp_cnt+(39*4)\n            jmp     _mpeg2_slice_c", 1)
s_slice += CAL_ASM
open(f"{OUT}/slice_deep.s", "w").write(s_slice)

open(f"{OUT}/vlc_deep.s", "w").write(s_vlc)

# 3. Generate idct_deep.s (exact CCC split by DC-only vs R2-zero vs Full for copy and add!)
s_idct = open(f"{PROJ}/asm/idct_ammx.s").read()
s_idct = soften_short_branches(s_idct)
s_idct = s_idct.replace("section code,code", "section code,code\n" + DPROF_MACROS, 1)

# _idct_copy_reg: starts bucket 7 (DC), 8 (R2Z), 9 (FULL) — record single start in bucket 7,
# then stop into bucket 7 (DC-only), 8 (R2Z), or 9 (FULL)!
# Need shared t0: just use DP_START 7 at _idct_copy_reg, and copy _g_dp_t0+7*4 into 8*4 and 9*4 or use custom stop!
IDCT_EXTRA = """
DP_STOP_FROM macro          ; \1=src_t0_bucket, \2=dst_bucket
            move.l  d0,-(sp)
            dc.w    $4E7A,$0809
            sub.l   _g_dp_t0+((\\1)*4),d0
            add.l   d0,_g_dp_ccc+((\\2)*4)
            addq.l  #1,_g_dp_cnt+((\\2)*4)
            move.l  (sp)+,d0
            endm
"""
s_idct = s_idct.replace("section code,code\n", "section code,code\n" + IDCT_EXTRA, 1)

s_idct = s_idct.replace("_idct_copy_reg:\n", "_idct_copy_reg:\n            DP_START 7\n", 1)
# In _idct_copy_reg:
# - DC-only ends right after last store E0,(a1) before .full_copy_r2z:
s_idct = s_idct.replace("            store   E0,(a1)\n            rts\n\n.full_copy_r2z:",
                        "            store   E0,(a1)\n            DP_STOP_FROM 7,7\n            rts\n\n.full_copy_r2z:", 1)
# - For .full_copy_r2z vs .full_copy: save flag in d1? d1 is 0 for r2z, !=0 for full!
#   Use a dedicated label .full_copy_r2z_do vs .full_copy_do? Even simpler: store path flag in _g_dp_t0+39*4!
s_idct = s_idct.replace(".full_copy_r2z:\n            moveq   #0,d1\n.full_copy:\n",
                        ".full_copy_r2z:\n            moveq   #0,d1\n            clr.l   _g_dp_t0+(39*4)\n            bra.w   .full_copy_go\n.full_copy:\n            move.l  #1,_g_dp_t0+(39*4)\n.full_copy_go:\n", 1)
s_idct = s_idct.replace("            STORE_COPY_ROW E1,E9            ; row 7\n            rts",
                        "            STORE_COPY_ROW E1,E9            ; row 7\n            tst.l   _g_dp_t0+(39*4)\n            beq.w   .fc_stop_r2z\n            DP_STOP_FROM 7,9\n            rts\n.fc_stop_r2z:\n            DP_STOP_FROM 7,8\n            rts", 1)

# _idct_add_reg: start in bucket 10
s_idct = s_idct.replace("_idct_add_reg:\n", "_idct_add_reg:\n            DP_START 10\n", 1)
# DC pos rts & DC neg rts -> bucket 10
s_idct = s_idct.replace("            dbra    d1,.dc_pos_loop\n            rts",
                        "            dbra    d1,.dc_pos_loop\n            DP_STOP_FROM 10,10\n            rts", 1)
s_idct = s_idct.replace("            dbra    d1,.dc_neg_loop\n            rts",
                        "            dbra    d1,.dc_neg_loop\n            DP_STOP_FROM 10,10\n            rts", 1)
# Full add vs r2z add: d1 holds rows 4..7 OR right at `tst.l d1; beq.w .add_r2_zero` (actually check right after `.add_r2_zero` vs `load 64(a0)`)
s_idct = s_idct.replace("            tst.l   d1\n            beq.w   .add_r2_zero\n",
                        "            move.l  d1,_g_dp_t0+(38*4)\n            tst.l   d1\n            beq.w   .add_r2_zero\n", 1)
s_idct = s_idct.replace("            STORE_ADD_ROW E1,E9             ; row 7\n            rts",
                        "            STORE_ADD_ROW E1,E9             ; row 7\n            tst.l   _g_dp_t0+(38*4)\n            beq.w   .fa_stop_r2z\n            DP_STOP_FROM 10,12\n            rts\n.fa_stop_r2z:\n            DP_STOP_FROM 10,11\n            rts", 1)

open(f"{OUT}/idct_deep.s", "w").write(s_idct)

# 4. Generate mc_deep.s (exact CCC + call count for EACH of the 16 MC kernels: buckets 22..37)
s_mc = open(f"{PROJ}/asm/mc_ammx.s").read()
s_mc = soften_short_branches(s_mc)
s_mc = s_mc.replace("section code,code", "section code,code\n" + DPROF_MACROS, 1)

mc_names = [
    "_mc_put_o_16_reg", "_mc_put_x_16_reg", "_mc_put_y_16_reg", "_mc_put_xy_16_reg",
    "_mc_put_o_8_reg",  "_mc_put_x_8_reg",  "_mc_put_y_8_reg",  "_mc_put_xy_8_reg",
    "_mc_avg_o_16_reg", "_mc_avg_x_16_reg", "_mc_avg_y_16_reg", "_mc_avg_xy_16_reg",
    "_mc_avg_o_8_reg",  "_mc_avg_x_8_reg",  "_mc_avg_y_8_reg",  "_mc_avg_xy_8_reg",
]
for idx_k, name in enumerate(mc_names):
    bkt = 22 + idx_k
    p = s_mc.find(name + ":\n")
    assert p != -1, f"missing {name}"
    r = s_mc.find("\n            rts", p)
    assert r != -1, f"missing rts for {name}"
    s_mc = (s_mc[:p]
            + f"{name}:\n            DP_START {bkt}\n"
            + s_mc[p + len(name) + 2 : r]
            + f"\n            DP_STOP {bkt}\n            rts"
            + s_mc[r + len("\n            rts"):])

open(f"{OUT}/mc_deep.s", "w").write(s_mc)

# 5. Generate decode_deep.c (instrument copy_chunk=1, skip_chunk=2)
s_dec = open(f"{PROJ}/third_party/libmpeg2/libmpeg2/decode.c").read()
dec_hdr = """
#include <stdint.h>
extern uint32_t g_dp_ccc[40];
extern uint32_t g_dp_cnt[40];
static inline uint32_t dp_ccc_now(void) {
    uint32_t v;
    __asm__ volatile (".word 0x4e7a, 0x0809\\n\\tmove.l %%d0, %0" : "=d"(v) : : "d0");
    return v;
}
"""
s_dec = dec_hdr + s_dec
s_dec = s_dec.replace("static inline int copy_chunk (mpeg2dec_t * mpeg2dec, int bytes)\n{",
                      "static inline int copy_chunk_inner (mpeg2dec_t * mpeg2dec, int bytes)\n{", 1)
# Insert wrapper right before void mpeg2_buffer
wrap_cc = """
static inline int copy_chunk (mpeg2dec_t * mpeg2dec, int bytes)
{
    uint32_t t0 = dp_ccc_now();
    int r = copy_chunk_inner(mpeg2dec, bytes);
    g_dp_ccc[1] += (uint32_t)(dp_ccc_now() - t0);
    g_dp_cnt[1]++;
    return r;
}
"""
s_dec = s_dec.replace("void mpeg2_buffer (", wrap_cc + "\nvoid mpeg2_buffer (", 1)

s_dec = s_dec.replace("static inline int skip_chunk (mpeg2dec_t * mpeg2dec, int bytes)\n{",
                      "static inline int skip_chunk_inner (mpeg2dec_t * mpeg2dec, int bytes)\n{", 1)
wrap_sc = """
static inline int skip_chunk (mpeg2dec_t * mpeg2dec, int bytes)
{
    uint32_t t0 = dp_ccc_now();
    int r = skip_chunk_inner(mpeg2dec, bytes);
    g_dp_ccc[2] += (uint32_t)(dp_ccc_now() - t0);
    g_dp_cnt[2]++;
    return r;
}
"""
s_dec = s_dec.replace("static inline int copy_chunk_inner (", wrap_sc + "\nstatic inline int copy_chunk_inner (", 1)
open(f"{OUT}/decode_deep.c", "w").write(s_dec)

# 6. Write vob_deep_prof.c (runner + overhead calibrator + clean table report)
vob_c = r"""
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include "config.h"
#include "attributes.h"
#include "mpeg2.h"
#include "mpeg2_internal.h"

uint32_t g_dp_t0[40];
uint32_t g_dp_ccc[40];
uint32_t g_dp_cnt[40];
uint32_t g_dp_sub[16];

extern uint32_t dp_cal_probe(uint32_t n);
extern uint32_t dp_cal_inc(uint32_t n);

extern void (*mpeg2_idct_copy)(int16_t *block, uint8_t *dest, int stride);
extern void (*mpeg2_idct_add)(int last, int16_t *block, uint8_t *dest, int stride);
extern mpeg2_mc_t mpeg2_mc;
extern void mpeg2_idct_copy_ammx(int16_t *, uint8_t *, int);
extern void mpeg2_idct_add_ammx(int, int16_t *, uint8_t *, int);
extern void MC_put_o_16_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_put_x_16_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_put_y_16_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_put_xy_16_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_put_o_8_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_put_x_8_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_put_y_8_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_put_xy_8_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_avg_o_16_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_avg_x_16_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_avg_y_16_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_avg_xy_16_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_avg_o_8_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_avg_x_8_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_avg_y_8_ammx(uint8_t *, const uint8_t *, int, int);
extern void MC_avg_xy_8_ammx(uint8_t *, const uint8_t *, int, int);

static const mpeg2_mc_t mpeg2_mc_ammx = {
    { MC_put_o_16_ammx, MC_put_x_16_ammx, MC_put_y_16_ammx, MC_put_xy_16_ammx,
      MC_put_o_8_ammx,  MC_put_x_8_ammx,  MC_put_y_8_ammx,  MC_put_xy_8_ammx },
    { MC_avg_o_16_ammx, MC_avg_x_16_ammx, MC_avg_y_16_ammx, MC_avg_xy_16_ammx,
      MC_avg_o_8_ammx,  MC_avg_x_8_ammx,  MC_avg_y_8_ammx,  MC_avg_xy_8_ammx }
};

static inline uint32_t ccc_now(void) {
    uint32_t v;
    __asm__ volatile (".word 0x4e7a, 0x0809\n\tmove.l %%d0, %0" : "=d"(v) : : "d0");
    return v;
}

static size_t extract_video_es_if_ps(const uint8_t *in, size_t in_len, uint8_t **out_buf) {
    if (in_len >= 4 && in[0] == 0x00 && in[1] == 0x00 && in[2] == 0x01 && in[3] == 0xBA) {
        uint8_t *es = (uint8_t *)malloc(in_len);
        if (!es) return 0;
        size_t es_len = 0, pos = 0;
        while (pos + 6 <= in_len) {
            if (in[pos] == 0x00 && in[pos+1] == 0x00 && in[pos+2] == 0x01) {
                uint8_t sid = in[pos+3];
                if (sid == 0xBA) { if (pos + 14 > in_len) break; pos += 14 + (in[pos+13] & 7); continue; }
                else if (sid == 0xB9) break;
                else if (sid >= 0xBB) {
                    uint16_t plen = ((uint16_t)in[pos+4] << 8) | in[pos+5];
                    size_t next = pos + 6 + plen; if (next > in_len) next = in_len;
                    if (sid == 0xE0 && pos + 9 <= next) {
                        size_t payload = pos + 9 + in[pos+8];
                        if (payload < next) { memcpy(es + es_len, in + payload, next - payload); es_len += next - payload; }
                    }
                    pos = next; continue;
                }
            }
            pos++;
        }
        *out_buf = es; return es_len;
    }
    *out_buf = NULL; return 0;
}

static uint32_t fnv1a_update(uint32_t h, const uint8_t *d, size_t n) {
    for (size_t i = 0; i < n; i++) { h ^= d[i]; h *= 16777619u; }
    return h;
}

static void pr_row(const char *name, uint32_t ccc, uint32_t cnt, uint32_t frames, uint32_t tot) {
    uint32_t per_f = frames ? (ccc / frames) : 0;
    uint32_t pct10 = tot ? (uint32_t)(((unsigned long long)ccc * 1000ULL + tot/2) / tot) : 0;
    uint32_t per_c = cnt ? (ccc / cnt) : 0;
    printf("  %-22s %10lu CCC/f (%3lu.%lu%%)  calls=%-9lu avg=%lu CCC/call\n",
           name, (unsigned long)per_f, (unsigned long)(pct10/10), (unsigned long)(pct10%10),
           (unsigned long)cnt, (unsigned long)per_c);
}

int main(int argc, char **argv) {
    if (argc < 2) { printf("Usage: %s <clip> [--crc]\n", argv[0]); return 1; }
    int do_crc = (argc >= 3 && strcmp(argv[2], "--crc") == 0);

    FILE *f = fopen(argv[1], "rb");
    if (!f) { printf("open failed\n"); return 1; }
    fseek(f, 0, SEEK_END); long fsz = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *raw = (uint8_t *)malloc((size_t)fsz);
    fread(raw, 1, (size_t)fsz, f); fclose(f);

    uint8_t *es_alloc = NULL;
    const uint8_t *es_buf = raw; size_t es_size = (size_t)fsz;
    size_t ex = extract_video_es_if_ps(raw, (size_t)fsz, &es_alloc);
    if (es_alloc) { es_buf = es_alloc; es_size = ex; free(raw); raw = NULL; }

    /* Calibrate exact ASM DP_START+DP_STOP and DP_INC overhead (10000 iters) */
    uint32_t cal_p = dp_cal_probe(10000);
    uint32_t cal_i = dp_cal_inc(10000);
    uint32_t probe_cost10 = (cal_p + 500) / 1000; /* 10x CCC per pair */
    uint32_t inc_cost10   = (cal_i + 500) / 1000; /* 10x CCC per inc  */
    uint32_t probe_self   = (g_dp_ccc[39] + 5000) / 10000; /* inner measured cost */

    memset(g_dp_t0, 0, sizeof(g_dp_t0));
    memset(g_dp_ccc, 0, sizeof(g_dp_ccc));
    memset(g_dp_cnt, 0, sizeof(g_dp_cnt));
    memset(g_dp_sub, 0, sizeof(g_dp_sub));

    mpeg2dec_t *dec = mpeg2_init();
    mpeg2_idct_copy = mpeg2_idct_copy_ammx;
    mpeg2_idct_add  = mpeg2_idct_add_ammx;
    mpeg2_mc        = mpeg2_mc_ammx;
    const mpeg2_info_t *info = mpeg2_info(dec);
    mpeg2_buffer(dec, (uint8_t *)es_buf, (uint8_t *)es_buf + es_size);

    uint32_t frames = 0, w = 0, h = 0, fnv = 2166136261u;
    uint32_t cnt_i = 0, cnt_p = 0, cnt_b = 0;
    int running = 1, flushed = 0;
    static uint8_t seq_end[4] = {0,0,1,0xB7};

    while (running) {
        uint32_t t0 = ccc_now();
        mpeg2_state_t st = mpeg2_parse(dec);
        g_dp_ccc[0] += (uint32_t)(ccc_now() - t0);
        g_dp_cnt[0]++;
        if (st == STATE_BUFFER) {
            if (!flushed) { flushed = 1; mpeg2_buffer(dec, seq_end, seq_end + 4); }
            else running = 0;
        } else if (st == STATE_SEQUENCE) {
            w = info->sequence->width; h = info->sequence->height;
        } else if (st == STATE_PICTURE) {
            if (info->current_picture) {
                int ct = info->current_picture->flags & PIC_MASK_CODING_TYPE;
                if (ct == PIC_FLAG_CODING_TYPE_I) cnt_i++;
                else if (ct == PIC_FLAG_CODING_TYPE_P) cnt_p++;
                else if (ct == PIC_FLAG_CODING_TYPE_B) cnt_b++;
            }
        } else if (st == STATE_SLICE || st == STATE_END || st == STATE_INVALID_END) {
            if (info->display_fbuf) {
                if (do_crc) {
                    fnv = fnv1a_update(fnv, info->display_fbuf->buf[0], w * h);
                    fnv = fnv1a_update(fnv, info->display_fbuf->buf[1], (w>>1)*(h>>1));
                    fnv = fnv1a_update(fnv, info->display_fbuf->buf[2], (w>>1)*(h>>1));
                }
                frames++;
            }
            if (st == STATE_END) running = 0;
        }
    }
    mpeg2_close(dec);

    uint32_t tot = g_dp_ccc[0];
    uint32_t slc = g_dp_ccc[3];
    uint32_t vlc_tot = g_dp_ccc[4] + g_dp_ccc[5] + g_dp_ccc[6];
    uint32_t idct_copy_tot = g_dp_ccc[7] + g_dp_ccc[8] + g_dp_ccc[9];
    uint32_t idct_add_tot  = g_dp_ccc[10] + g_dp_ccc[11] + g_dp_ccc[12];
    uint32_t idct_tot = idct_copy_tot + idct_add_tot;
    uint32_t mc_kern_tot = 0, mc_kern_cnt = 0;
    for (int k = 22; k < 38; k++) { mc_kern_tot += g_dp_ccc[k]; mc_kern_cnt += g_dp_cnt[k]; }
    uint32_t mc_all_tot = g_dp_ccc[13] + g_dp_ccc[14] + g_dp_ccc[15] + g_dp_ccc[16];
    uint32_t mc_setup_mv   = (mc_all_tot > mc_kern_tot) ? (mc_all_tot - mc_kern_tot) : 0;
    uint32_t mc_setup_pure = (mc_setup_mv > g_dp_ccc[17]) ? (mc_setup_mv - g_dp_ccc[17]) : 0;
    uint32_t intra_dc_only = (g_dp_ccc[18] > g_dp_ccc[5] + g_dp_ccc[6] + idct_copy_tot) ?
                             (g_dp_ccc[18] - g_dp_ccc[5] - g_dp_ccc[6] - idct_copy_tot) : 0;
    uint32_t ni_glue_only  = (g_dp_ccc[19] > g_dp_ccc[4] + idct_add_tot) ?
                             (g_dp_ccc[19] - g_dp_ccc[4] - idct_add_tot) : 0;
    uint32_t accounted_slc = vlc_tot + idct_tot + mc_all_tot + intra_dc_only + ni_glue_only + g_dp_ccc[20] + g_dp_ccc[21];
    uint32_t mb_ctrl_rem   = (slc > accounted_slc) ? (slc - accounted_slc) : 0;
    uint32_t hdr_rem       = (tot > slc + g_dp_ccc[1] + g_dp_ccc[2]) ? (tot - slc - g_dp_ccc[1] - g_dp_ccc[2]) : 0;

    printf("=== DEEP 68080 CCC PROFILE: %s (%lu frames: I=%lu P=%lu B=%lu, %lux%lu, c_fb=%lu) ===\n",
           argv[1], (unsigned long)frames, (unsigned long)cnt_i, (unsigned long)cnt_p, (unsigned long)cnt_b,
           (unsigned long)w, (unsigned long)h, (unsigned long)g_dp_cnt[39]);
    printf("Calibration: DP_START+STOP=%lu.%lu CCC (self=%lu CCC), DP_INC=%lu.%lu CCC\n",
           (unsigned long)(probe_cost10/10), (unsigned long)(probe_cost10%10), (unsigned long)probe_self,
           (unsigned long)(inc_cost10/10), (unsigned long)(inc_cost10%10));
    if (do_crc) printf("FNV1a=0x%08lX\n", (unsigned long)fnv);
    printf("--- TOP-LEVEL BREAKDOWN (raw measured CCC) ---\n");
    pr_row("TOTAL mpeg2_parse",    tot, g_dp_cnt[0], frames, tot);
    pr_row("  copy_chunk (decode)",g_dp_ccc[1], g_dp_cnt[1], frames, tot);
    pr_row("  skip_chunk (decode)",g_dp_ccc[2], g_dp_cnt[2], frames, tot);
    pr_row("  Header/decode other",hdr_rem, 0, frames, tot);
    pr_row("  SLICE TOTAL",        slc, g_dp_cnt[3], frames, tot);

    printf("--- INSIDE SLICE (DIRECT_REG=1, raw measured CCC) ---\n");
    pr_row("  VLC_NON_INTRA",      g_dp_ccc[4], g_dp_cnt[4], frames, tot);
    pr_row("  VLC_B15 (intra)",    g_dp_ccc[5], g_dp_cnt[5], frames, tot);
    pr_row("  VLC_B14 (intra)",    g_dp_ccc[6], g_dp_cnt[6], frames, tot);
    pr_row("  IDCT_COPY dc-only",  g_dp_ccc[7], g_dp_cnt[7], frames, tot);
    pr_row("  IDCT_COPY r2=0",     g_dp_ccc[8], g_dp_cnt[8], frames, tot);
    pr_row("  IDCT_COPY full 8x8", g_dp_ccc[9], g_dp_cnt[9], frames, tot);
    pr_row("  IDCT_ADD  dc-only",  g_dp_ccc[10], g_dp_cnt[10], frames, tot);
    pr_row("  IDCT_ADD  r2=0",     g_dp_ccc[11], g_dp_cnt[11], frames, tot);
    pr_row("  IDCT_ADD  full 8x8", g_dp_ccc[12], g_dp_cnt[12], frames, tot);
    pr_row("  MC kernels (16)",    mc_kern_tot, mc_kern_cnt, frames, tot);
    pr_row("  MC pure setup+clamp",mc_setup_pure, g_dp_cnt[13]+g_dp_cnt[14]+g_dp_cnt[15]+g_dp_cnt[16], frames, tot);
    pr_row("    mc_frame_fn",      g_dp_ccc[13], g_dp_cnt[13], frames, tot);
    pr_row("    mc_field_fn",      g_dp_ccc[14], g_dp_cnt[14], frames, tot);
    pr_row("    mc_zero_fn",       g_dp_ccc[15], g_dp_cnt[15], frames, tot);
    pr_row("    mc_reuse_fn",      g_dp_ccc[16], g_dp_cnt[16], frames, tot);
    pr_row("  MV_DELTA",           g_dp_ccc[17], g_dp_cnt[17], frames, tot);
    pr_row("  Intra DC+call glue", intra_dc_only, g_dp_cnt[18], frames, tot);
    pr_row("  Non-Intra glue",     ni_glue_only, g_dp_cnt[19], frames, tot);
    pr_row("  do_qscale",          g_dp_ccc[20], g_dp_cnt[20], frames, tot);
    pr_row("  do_next_mb",         g_dp_ccc[21], g_dp_cnt[21], frames, tot);
    pr_row("  MB modes/CBP/MBA",   mb_ctrl_rem, g_dp_sub[12], frames, tot);

    printf("--- VLC MICRO-STATS ---\n");
    printf("  MBs: total=%lu intra=%lu non_intra=%lu skipped=%lu\n",
           (unsigned long)g_dp_sub[12], (unsigned long)g_dp_sub[13], (unsigned long)g_dp_sub[14], (unsigned long)g_dp_sub[15]);
    if (g_dp_sub[0])
        printf("  VLC_NI : coeffs=%lu (%lu CCC/coeff) refills=%lu esc=%lu lt02=%lu\n",
               (unsigned long)g_dp_sub[0], (unsigned long)(g_dp_ccc[4]/g_dp_sub[0]),
               (unsigned long)g_dp_sub[1], (unsigned long)g_dp_sub[2], (unsigned long)g_dp_sub[3]);
    if (g_dp_sub[4])
        printf("  VLC_B15: coeffs=%lu (%lu CCC/coeff) refills=%lu esc=%lu lt02=%lu\n",
               (unsigned long)g_dp_sub[4], (unsigned long)(g_dp_ccc[5]/g_dp_sub[4]),
               (unsigned long)g_dp_sub[5], (unsigned long)g_dp_sub[6], (unsigned long)g_dp_sub[7]);
    if (g_dp_sub[8])
        printf("  VLC_B14: coeffs=%lu (%lu CCC/coeff) refills=%lu esc=%lu lt02=%lu\n",
               (unsigned long)g_dp_sub[8], (unsigned long)(g_dp_ccc[6]/g_dp_sub[8]),
               (unsigned long)g_dp_sub[9], (unsigned long)g_dp_sub[10], (unsigned long)g_dp_sub[11]);

    printf("--- MC KERNEL BREAKDOWN (top used) ---\n");
    static const char *mcn[16] = {
        "put_o_16","put_x_16","put_y_16","put_xy_16",
        "put_o_8", "put_x_8", "put_y_8", "put_xy_8",
        "avg_o_16","avg_x_16","avg_y_16","avg_xy_16",
        "avg_o_8", "avg_x_8", "avg_y_8", "avg_xy_8"
    };
    for (int k = 0; k < 16; k++) {
        if (g_dp_cnt[22+k]) pr_row(mcn[k], g_dp_ccc[22+k], g_dp_cnt[22+k], frames, tot);
    }

    free(raw); free(es_alloc);
    return 0;
}
"""
open(f"{OUT}/vob_deep_prof.c", "w").write(vob_c)

# Assemble and verify ZERO odd .s branches!
def run(cmd):
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True)
    if r.returncode != 0:
        print("CMD FAILED:", cmd)
        print(r.stdout)
        print(r.stderr)
        sys.exit(1)
    return r.stdout + r.stderr

for src, extra, obj, lst in [
    (f"{OUT}/slice_deep.s", "-DDIRECT_REG=1", f"{OUT}/slice_deep.o", f"{OUT}/slice_deep.lst"),
    (f"{OUT}/vlc_deep.s",   "",               f"{OUT}/vlc_deep.o",   f"{OUT}/vlc_deep.lst"),
    (f"{OUT}/idct_deep.s",  "",               f"{OUT}/idct_deep.o",  f"{OUT}/idct_deep.lst"),
    (f"{OUT}/mc_deep.s",    "",               f"{OUT}/mc_deep.o",    f"{OUT}/mc_deep.lst"),
]:
    out = run(f"{AS} -Fhunk -m68080 -opt-speed {extra} -L {lst} {src} -o {obj}")
    # Check odd .s branches
    odd = subprocess.run(f"grep -E 'bra\\.s|b[a-z]{{2}}\\.s' {lst} | grep -E ' 6[0-9A-F][0-9A-F]?[13579BDF] '",
                         shell=True, capture_output=True, text=True).stdout.strip()
    if odd:
        print("ODD BRANCH IN", src, ":\n", odd)
        sys.exit(1)
    print(f"ASM OK & CLEAN: {os.path.basename(obj)}")

CFLAGS = f"-O2 -I{PROJ}/src -I{PROJ}/third_party/libmpeg2/include -I{PROJ}/third_party/libmpeg2/libmpeg2 -m68020 -m68881 -ffast-math -fomit-frame-pointer -noixemul -fno-builtin"
run(f"{CC} {CFLAGS} -c {OUT}/decode_deep.c -o {OUT}/decode_deep.o")
run(f"{CC} {CFLAGS} -c {OUT}/vob_deep_prof.c -o {OUT}/vob_deep_prof.o")

LINK_OBJS = " ".join([
    f"{PROJ}/third_party/libmpeg2/libmpeg2/alloc.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/cpu_accel.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/cpu_state.amiga.o",
    f"{OUT}/decode_deep.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/header.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/idct.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/motion_comp.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/slice.amiga.o",
    f"{OUT}/vob_deep_prof.o",
    f"{OUT}/idct_deep.o",
    f"{OUT}/mc_deep.o",
    f"{OUT}/vlc_deep.o",
    f"{OUT}/slice_deep.o",
    f"{PROJ}/asm/scan_68080.o",
])
run(f"{CC} {CFLAGS} -o {OUT}/vob_deep_prof {LINK_OBJS} -noixemul -lm")
print("BUILT:", f"{OUT}/vob_deep_prof")
