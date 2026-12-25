import os, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
PROJ = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT  = os.path.join(HERE, "build")
CC   = "/home/papa/Vampire_V4/ApolloCrossDev/Compilers/GCC-6.50-Dev/bin/m68k-amigaos-gcc"

os.makedirs(OUT, exist_ok=True)

# 1. Build saga_display_prof.c (measures yuv420_to_yuv422_ammx vs CacheClearE separately!)
saga_src = open(f"{PROJ}/src/saga_display.c").read()
saga_hdr = """
#include <stdint.h>
uint64_t g_sp_yuv_ccc = 0;
uint64_t g_sp_cache_ccc = 0;
uint32_t g_sp_yuv_cnt = 0;
static inline uint32_t sp_ccc(void) {
    uint32_t v;
    __asm__ volatile (".word 0x4e7a, 0x0809\\n\\tmove.l %%d0, %0" : "=d"(v) : : "d0");
    return v;
}
"""
saga_src = saga_hdr + saga_src
saga_src = saga_src.replace(
    "    if ((width & 15) == 0 && (height & 1) == 0) {\n        yuv420_to_yuv422_ammx(y, u, v, dst_buf, width, height);\n",
    "    uint32_t _t0 = sp_ccc();\n    if ((width & 15) == 0 && (height & 1) == 0) {\n        yuv420_to_yuv422_ammx(y, u, v, dst_buf, width, height);\n",
    1
)
saga_src = saga_src.replace(
    "    /* Flush 68080 D-cache to DDR3 before SAGA reads it (exact Hurrican rule!) */\n    CacheClearE(dst_buf, (ULONG)width * height * 2UL, CACRF_ClearD);",
    "    uint32_t _t1 = sp_ccc();\n    g_sp_yuv_ccc += (uint32_t)(_t1 - _t0);\n    CacheClearE(dst_buf, (ULONG)width * height * 2UL, CACRF_ClearD);\n    g_sp_cache_ccc += (uint32_t)(sp_ccc() - _t1);\n    g_sp_yuv_cnt++;",
    1
)
open(f"{OUT}/saga_display_prof.c", "w").write(saga_src)

# 2. Build audio_arne_prof.c (measures interleave vs CacheClearE vs Wait separately!)
arne_src = open(f"{PROJ}/src/audio_arne.c").read()
arne_hdr = """
#include <stdint.h>
uint64_t g_ap_interleave_ccc = 0;
uint64_t g_ap_cache_ccc = 0;
uint64_t g_ap_wait_ccc = 0;
uint32_t g_ap_chunks = 0;
uint32_t g_ap_waits = 0;
static inline uint32_t ap_ccc(void) {
    uint32_t v;
    __asm__ volatile (".word 0x4e7a, 0x0809\\n\\tmove.l %%d0, %0" : "=d"(v) : : "d0");
    return v;
}
"""
arne_src = arne_hdr + arne_src
arne_src = arne_src.replace(
    "    CacheClearE(pcm_buf[buf_idx], CHUNK_BYTES, CACRF_ClearD);",
    "    uint32_t _tc = ap_ccc();\n    CacheClearE(pcm_buf[buf_idx], CHUNK_BYTES, CACRF_ClearD);\n    g_ap_cache_ccc += (uint32_t)(ap_ccc() - _tc);\n    g_ap_chunks++;",
    1
)
arne_src = arne_src.replace(
    "        if (need_wait_for_free) {\n            Wait(audio_sig_mask | SIGBREAKF_CTRL_C);\n            need_wait_for_free = 0;",
    "        if (need_wait_for_free) {\n            uint32_t _tw = ap_ccc();\n            Wait(audio_sig_mask | SIGBREAKF_CTRL_C);\n            g_ap_wait_ccc += (uint32_t)(ap_ccc() - _tw); g_ap_waits++;\n            need_wait_for_free = 0;",
    1
)
arne_src = arne_src.replace(
    "        for (int i = 0; i < take; i++) {\n            dst[0] = l[pos + i];\n            dst[1] = r[pos + i];\n            dst += 2;\n        }",
    "        uint32_t _ti = ap_ccc();\n        for (int i = 0; i < take; i++) {\n            dst[0] = l[pos + i];\n            dst[1] = r[pos + i];\n            dst += 2;\n        }\n        g_ap_interleave_ccc += (uint32_t)(ap_ccc() - _ti);",
    1
)
open(f"{OUT}/audio_arne_prof.c", "w").write(arne_src)

# 3. Build vob_play_prof.c (splits PREDECODE vs LIVE PLAYBACK, measures exact CCC & wall time per stage)
vp_src = open(f"{PROJ}/src/vob_play.c").read()
vp_hdr = """
extern uint64_t g_sp_yuv_ccc, g_sp_cache_ccc;
extern uint32_t g_sp_yuv_cnt;
extern uint64_t g_ap_interleave_ccc, g_ap_cache_ccc, g_ap_wait_ccc;
extern uint32_t g_ap_chunks, g_ap_waits;

static inline uint32_t vp_ccc(void) {
    uint32_t v;
    __asm__ volatile (".word 0x4e7a, 0x0809\\n\\tmove.l %%d0, %0" : "=d"(v) : : "d0");
    return v;
}

typedef struct {
    uint64_t parse_ccc;
    uint64_t parse_i_ccc, parse_p_ccc, parse_b_ccc, parse_skip_ccc;
    uint32_t cnt_i, cnt_p, cnt_b, cnt_skip;
    uint64_t yuv_total_ccc;
    uint64_t audio_dec_ccc;
    uint64_t audio_wr_ccc;
    uint64_t flip_ccc;
    uint64_t sync_wait_ccc;
    uint32_t yuv_calls, audio_dec_calls, flip_calls;
} vp_prof_t;

static vp_prof_t g_vp[2]; /* 0 = predecode, 1 = live playback */
"""
vp_src = vp_src.replace('#include "audio_arne.h"', '#include "audio_arne.h"\n' + vp_hdr, 1)

# Measure demux time
vp_src = vp_src.replace(
    "    ps_demux_result_t ps;\n    if (demux_ps_memory(raw, (size_t)fsize, &ps) != 0) {",
    "    ps_demux_result_t ps;\n    uint64_t _t_dm0 = get_time_us();\n    if (demux_ps_memory(raw, (size_t)fsize, &ps) != 0) {",
    1
)
vp_src = vp_src.replace(
    "    free(raw);\n\n    printf(\"PS Demux:",
    "    uint64_t _t_dm_us = get_time_us() - _t_dm0;\n    free(raw);\n    printf(\"PROF_DEMUX: %lu.%02lu ms\\n\", (unsigned long)(_t_dm_us/1000), (unsigned long)((_t_dm_us%1000)/10));\n\n    printf(\"PS Demux:",
    1
)

# Add phase + pic_type tracking vars right before while (running)
vp_src = vp_src.replace(
    "    while (running) {",
    "    uint64_t _t_pre0 = get_time_us(), _t_pre_us = 0;\n    uint64_t _sp_yuv_pre = 0, _sp_cache_pre = 0;\n    uint32_t _sp_cnt_pre = 0;\n    int _cur_pic_type = 0;\n    memset(g_vp, 0, sizeof(g_vp));\n    while (running) {",
    1
)

# Instrument sync-wait audio & wait loop
vp_src = vp_src.replace(
    "            if (use_sync && now < next_t) {\n                /* Wait precisely while keeping audio buffer topped up */\n#ifdef __amigaos__\n                if (ms) {\n                    uint64_t elapsed_a = now - t0;\n                    uint64_t target_a = (elapsed_a + 220000ULL) * (uint64_t)ms->frequency / 1000000ULL;\n                    if (arne_can_write() && audio_samples < target_a) {\n                        LONG n = MPEGA_decode_frame(ms, pcm);\n                        if (n > 0) {\n                            arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);\n                            audio_frames++;\n                            audio_samples += (uint32_t)n;\n                        }\n                    }\n                }\n#endif\n                continue;\n            }",
    "            if (use_sync && now < next_t) {\n                uint32_t _tw0 = vp_ccc();\n                uint32_t _ta_sub = 0;\n#ifdef __amigaos__\n                if (ms) {\n                    uint64_t elapsed_a = now - t0;\n                    uint64_t target_a = (elapsed_a + 220000ULL) * (uint64_t)ms->frequency / 1000000ULL;\n                    if (arne_can_write() && audio_samples < target_a) {\n                        uint32_t _tad = vp_ccc();\n                        LONG n = MPEGA_decode_frame(ms, pcm);\n                        uint32_t _tad1 = vp_ccc();\n                        uint32_t _d1 = (uint32_t)(_tad1 - _tad);\n                        g_vp[1].audio_dec_ccc += _d1; g_vp[1].audio_dec_calls++; _ta_sub += _d1;\n                        if (n > 0) {\n                            arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);\n                            uint32_t _d2 = (uint32_t)(vp_ccc() - _tad1);\n                            g_vp[1].audio_wr_ccc += _d2; _ta_sub += _d2;\n                            audio_frames++;\n                            audio_samples += (uint32_t)n;\n                        }\n                    }\n                }\n#endif\n                uint32_t _dt = (uint32_t)(vp_ccc() - _tw0);\n                if (_dt > _ta_sub) g_vp[1].sync_wait_ccc += (_dt - _ta_sub);\n                continue;\n            }",
    1
)

# Instrument flips
vp_src = vp_src.replace(
    "            if (display_opened) saga_display_flip_yuv422(ring_buf[ring_rd]);",
    "            if (display_opened) { uint32_t _tf = vp_ccc(); saga_display_flip_yuv422(ring_buf[ring_rd]); g_vp[started?1:0].flip_ccc += (uint32_t)(vp_ccc()-_tf); g_vp[started?1:0].flip_calls++; }"
)
vp_src = vp_src.replace(
    "                if (display_opened) saga_display_flip_yuv422(ring_buf[ring_rd]);",
    "                if (display_opened) { uint32_t _tf = vp_ccc(); saga_display_flip_yuv422(ring_buf[ring_rd]); g_vp[started?1:0].flip_ccc += (uint32_t)(vp_ccc()-_tf); g_vp[started?1:0].flip_calls++; }"
)

# Instrument mpeg2_parse
vp_src = vp_src.replace(
    "        mpeg2_state_t st = mpeg2_parse(dec);",
    "        uint32_t _tp0 = vp_ccc();\n        mpeg2_state_t st = mpeg2_parse(dec);\n        uint32_t _tp_dt = (uint32_t)(vp_ccc() - _tp0);\n        { int _ph = started ? 1 : 0; g_vp[_ph].parse_ccc += _tp_dt;\n          if (skip_this_pic) g_vp[_ph].parse_skip_ccc += _tp_dt;\n          else if (_cur_pic_type == PIC_FLAG_CODING_TYPE_I) g_vp[_ph].parse_i_ccc += _tp_dt;\n          else if (_cur_pic_type == PIC_FLAG_CODING_TYPE_P) g_vp[_ph].parse_p_ccc += _tp_dt;\n          else if (_cur_pic_type == PIC_FLAG_CODING_TYPE_B) g_vp[_ph].parse_b_ccc += _tp_dt; }",
    1
)

# Track pic type at STATE_PICTURE
vp_src = vp_src.replace(
    "                got_frame = 0;\n                skip_this_pic = 0;",
    "                got_frame = 0;\n                skip_this_pic = 0;\n                _cur_pic_type = info->current_picture ? (info->current_picture->flags & PIC_MASK_CODING_TYPE) : 0;",
    1
)
vp_src = vp_src.replace(
    "                    mpeg2_skip(dec, 0);\n                }",
    "                    mpeg2_skip(dec, 0);\n                }\n                { int _ph = started ? 1 : 0;\n                  if (skip_this_pic) g_vp[_ph].cnt_skip++;\n                  else if (_cur_pic_type == PIC_FLAG_CODING_TYPE_I) g_vp[_ph].cnt_i++;\n                  else if (_cur_pic_type == PIC_FLAG_CODING_TYPE_P) g_vp[_ph].cnt_p++;\n                  else if (_cur_pic_type == PIC_FLAG_CODING_TYPE_B) g_vp[_ph].cnt_b++; }",
    1
)

# Instrument STATE_PICTURE audio decode
vp_src = vp_src.replace(
    "                    while (arne_can_write() && audio_samples < target_a) {\n                        LONG n = MPEGA_decode_frame(ms, pcm);\n                        if (n <= 0) break;\n                        arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);\n                        audio_frames++;\n                        audio_samples += (uint32_t)n;\n                    }",
    "                    while (arne_can_write() && audio_samples < target_a) {\n                        uint32_t _ta0 = vp_ccc();\n                        LONG n = MPEGA_decode_frame(ms, pcm);\n                        uint32_t _ta1 = vp_ccc();\n                        g_vp[1].audio_dec_ccc += (uint32_t)(_ta1 - _ta0); g_vp[1].audio_dec_calls++;\n                        if (n <= 0) break;\n                        arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);\n                        g_vp[1].audio_wr_ccc += (uint32_t)(vp_ccc() - _ta1);\n                        audio_frames++;\n                        audio_samples += (uint32_t)n;\n                    }",
    2
)

# Instrument YUV420->YUV422 conversion
vp_src = vp_src.replace(
    "                    if (display_opened) {\n                        saga_display_convert_yuv420(info->display_fbuf->buf[0],\n                                                    info->display_fbuf->buf[1],\n                                                    info->display_fbuf->buf[2],\n                                                    ring_buf[ring_wr],\n                                                    width, height);\n                    }",
    "                    if (display_opened) {\n                        uint32_t _ty0 = vp_ccc();\n                        saga_display_convert_yuv420(info->display_fbuf->buf[0],\n                                                    info->display_fbuf->buf[1],\n                                                    info->display_fbuf->buf[2],\n                                                    ring_buf[ring_wr],\n                                                    width, height);\n                        g_vp[started?1:0].yuv_total_ccc += (uint32_t)(vp_ccc() - _ty0);\n                        g_vp[started?1:0].yuv_calls++;\n                    }",
    1
)

# Snapshot predecode stats right at started = 1
vp_src = vp_src.replace(
    "                        t0 = get_time_us();\n                        started = 1;",
    "                        t0 = get_time_us();\n                        _t_pre_us = t0 - _t_pre0;\n                        _sp_yuv_pre = g_sp_yuv_ccc; _sp_cache_pre = g_sp_cache_ccc; _sp_cnt_pre = g_sp_yuv_cnt;\n                        started = 1;",
    1
)

# Instrument prime audio
vp_src = vp_src.replace(
    "                            while (arne_can_write()) {\n                                LONG n = MPEGA_decode_frame(ms, pcm);\n                                if (n <= 0) break;\n                                arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);\n                                audio_frames++;\n                                audio_samples += (uint32_t)n;\n                            }",
    "                            while (arne_can_write()) {\n                                uint32_t _ta0 = vp_ccc();\n                                LONG n = MPEGA_decode_frame(ms, pcm);\n                                uint32_t _ta1 = vp_ccc();\n                                g_vp[1].audio_dec_ccc += (uint32_t)(_ta1 - _ta0); g_vp[1].audio_dec_calls++;\n                                if (n <= 0) break;\n                                arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);\n                                g_vp[1].audio_wr_ccc += (uint32_t)(vp_ccc() - _ta1);\n                                audio_frames++;\n                                audio_samples += (uint32_t)n;\n                            }",
    1
)

# Instrument drain pacing wait
vp_src = vp_src.replace(
    "            while (get_time_us() < target) { /* pace */ }",
    "            uint32_t _tdw = vp_ccc(); while (get_time_us() < target) { /* pace */ } g_vp[1].sync_wait_ccc += (uint32_t)(vp_ccc() - _tdw);",
    1
)

# Fix ring_alloc cleanup leak (16 -> 64) and print detailed player profile
vp_src = vp_src.replace("for (int i = 0; i < 16; i++)", "for (int i = 0; i < 64; i++)", 1)

report_code = r"""
    {
        double live_ms = ms_tot;
        double live_ccc_est = live_ms * 99000.0; /* 99 MHz 68080 */
        double pre_ms = (double)_t_pre_us / 1000.0;
        uint64_t live_yuv_ammx  = g_sp_yuv_ccc - _sp_yuv_pre;
        uint64_t live_yuv_cache = g_sp_cache_ccc - _sp_cache_pre;
        uint32_t live_yuv_cnt   = g_sp_yuv_cnt - _sp_cnt_pre;
        printf("=== VOB_PLAY PROFILE (99 MHz CCC) ===\n");
        printf("PREDECODE (%lu frames: I=%lu P=%lu B=%lu skip=%lu) wall=%.1f ms:\n",
               (unsigned long)g_vp[0].yuv_calls, (unsigned long)g_vp[0].cnt_i,
               (unsigned long)g_vp[0].cnt_p, (unsigned long)g_vp[0].cnt_b, (unsigned long)g_vp[0].cnt_skip, pre_ms);
        printf("  video_parse : %7.1f ms  (I=%.1f P=%.1f B=%.1f skip=%.1f)\n",
               (double)g_vp[0].parse_ccc/99000.0,
               (double)g_vp[0].parse_i_ccc/99000.0, (double)g_vp[0].parse_p_ccc/99000.0,
               (double)g_vp[0].parse_b_ccc/99000.0, (double)g_vp[0].parse_skip_ccc/99000.0);
        printf("  yuv422_tot  : %7.1f ms  (ammx=%.1f ms [%.2f ms/f], CacheClearE=%.1f ms [%.2f ms/f])\n",
               (double)g_vp[0].yuv_total_ccc/99000.0,
               (double)_sp_yuv_pre/99000.0, _sp_cnt_pre ? (double)_sp_yuv_pre/99000.0/_sp_cnt_pre : 0.0,
               (double)_sp_cache_pre/99000.0, _sp_cnt_pre ? (double)_sp_cache_pre/99000.0/_sp_cnt_pre : 0.0);

        printf("LIVE PLAYBACK (wall=%.1f ms, shown=%lu, decoded_live: I=%lu P=%lu B=%lu skipB=%lu):\n",
               live_ms, (unsigned long)frames,
               (unsigned long)g_vp[1].cnt_i, (unsigned long)g_vp[1].cnt_p,
               (unsigned long)g_vp[1].cnt_b, (unsigned long)g_vp[1].cnt_skip);
        double p_ms  = (double)g_vp[1].parse_ccc / 99000.0;
        double y_ms  = (double)g_vp[1].yuv_total_ccc / 99000.0;
        double ya_ms = (double)live_yuv_ammx / 99000.0;
        double yc_ms = (double)live_yuv_cache / 99000.0;
        double ad_ms = (double)g_vp[1].audio_dec_ccc / 99000.0;
        double aw_ms = (double)g_vp[1].audio_wr_ccc / 99000.0;
        double fl_ms = (double)g_vp[1].flip_ccc / 99000.0;
        double sw_ms = (double)g_vp[1].sync_wait_ccc / 99000.0;
        double sum_ms = p_ms + y_ms + ad_ms + aw_ms + fl_ms + sw_ms;
        double oth_ms = (live_ms > sum_ms) ? (live_ms - sum_ms) : 0.0;
        double pct = (live_ms > 0.0) ? (100.0 / live_ms) : 0.0;
        printf("  video_parse : %7.1f ms (%5.1f%%)  [I=%.1f(%.1f/f) P=%.1f(%.1f/f) B=%.1f(%.1f/f) skip=%.1f(%.2f/f)]\n",
               p_ms, p_ms*pct,
               (double)g_vp[1].parse_i_ccc/99000.0, g_vp[1].cnt_i ? (double)g_vp[1].parse_i_ccc/99000.0/g_vp[1].cnt_i : 0.0,
               (double)g_vp[1].parse_p_ccc/99000.0, g_vp[1].cnt_p ? (double)g_vp[1].parse_p_ccc/99000.0/g_vp[1].cnt_p : 0.0,
               (double)g_vp[1].parse_b_ccc/99000.0, g_vp[1].cnt_b ? (double)g_vp[1].parse_b_ccc/99000.0/g_vp[1].cnt_b : 0.0,
               (double)g_vp[1].parse_skip_ccc/99000.0, g_vp[1].cnt_skip ? (double)g_vp[1].parse_skip_ccc/99000.0/g_vp[1].cnt_skip : 0.0);
        printf("  yuv422_tot  : %7.1f ms (%5.1f%%)  [ammx=%.1f(%.2f/f) CacheClearE=%.1f(%.2f/f) n=%lu]\n",
               y_ms, y_ms*pct,
               ya_ms, live_yuv_cnt ? ya_ms/live_yuv_cnt : 0.0,
               yc_ms, live_yuv_cnt ? yc_ms/live_yuv_cnt : 0.0, (unsigned long)live_yuv_cnt);
        printf("  audio_dec   : %7.1f ms (%5.1f%%)  [calls=%lu avg=%.2f ms/frame]\n",
               ad_ms, ad_ms*pct, (unsigned long)g_vp[1].audio_dec_calls,
               g_vp[1].audio_dec_calls ? ad_ms / g_vp[1].audio_dec_calls : 0.0);
        printf("  audio_arne  : %7.1f ms (%5.1f%%)  [interleave=%.1f cache=%.1f wait=%.1f chunks=%lu waits=%lu]\n",
               aw_ms, aw_ms*pct,
               (double)g_ap_interleave_ccc/99000.0, (double)g_ap_cache_ccc/99000.0,
               (double)g_ap_wait_ccc/99000.0, (unsigned long)g_ap_chunks, (unsigned long)g_ap_waits);
        printf("  pip_flip    : %7.1f ms (%5.1f%%)  [calls=%lu]\n", fl_ms, fl_ms*pct, (unsigned long)g_vp[1].flip_calls);
        printf("  sync_wait   : %7.1f ms (%5.1f%%)\n", sw_ms, sw_ms*pct);
        printf("  other/IRQ   : %7.1f ms (%5.1f%%)\n", oth_ms, oth_ms*pct);
        (void)live_ccc_est;
    }
"""
vp_src = vp_src.replace(
    "    if (dt_cnt > 0) {",
    report_code + "\n    if (dt_cnt > 0) {",
    1
)
open(f"{OUT}/vob_play_prof.c", "w").write(vp_src)

def run(cmd):
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True)
    if r.returncode != 0:
        print("CMD FAILED:", cmd)
        print(r.stdout)
        print(r.stderr)
        sys.exit(1)

CFLAGS = f"-O2 -I{PROJ}/src -I{PROJ}/third_party/libmpeg2/include -I{PROJ}/third_party/libmpeg2/libmpeg2 -I{PROJ}/../mpega_rudi_combo/src -m68020 -m68881 -ffast-math -fomit-frame-pointer -noixemul -fno-builtin"
run(f"{CC} {CFLAGS} -c {OUT}/saga_display_prof.c -o {OUT}/saga_display_prof.o")
run(f"{CC} {CFLAGS} -c {OUT}/audio_arne_prof.c   -o {OUT}/audio_arne_prof.o")
run(f"{CC} {CFLAGS} -c {OUT}/vob_play_prof.c     -o {OUT}/vob_play_prof.o")

LINK_OBJS = " ".join([
    f"{PROJ}/third_party/libmpeg2/libmpeg2/alloc.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/cpu_accel.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/cpu_state.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/decode.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/header.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/idct.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/motion_comp.amiga.o",
    f"{PROJ}/third_party/libmpeg2/libmpeg2/slice.amiga.o",
    f"{PROJ}/src/demux_ps.amiga.o",
    f"{OUT}/saga_display_prof.o",
    f"{OUT}/audio_arne_prof.o",
    f"{OUT}/vob_play_prof.o",
    f"{PROJ}/asm/idct_ammx.o",
    f"{PROJ}/asm/mc_ammx.o",
    f"{PROJ}/asm/yuv2saga_ammx.o",
    f"{PROJ}/asm/vlc_68080.o",
    f"{PROJ}/asm/slice_68080_fast.o",
])
run(f"{CC} {CFLAGS} -o {OUT}/vob_play_prof {LINK_OBJS} -noixemul -lm")
print("BUILT:", f"{OUT}/vob_play_prof")
