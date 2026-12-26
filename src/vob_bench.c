#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>

#ifdef __amigaos__
#include <proto/exec.h>
#include <proto/timer.h>
#include <devices/timer.h>
#else
#include <sys/time.h>
#endif

#include "config.h"
#include "attributes.h"
#include "mpeg2.h"
#include "mpeg2_internal.h"
#include "mpeg2_prof.h"
#include "saga_display.h"

static uint64_t get_time_us(void) {
#ifdef __amigaos__
    struct MsgPort *mp = CreateMsgPort();
    struct timerequest *tr = (struct timerequest *)CreateIORequest(mp, sizeof(struct timerequest));
    uint64_t us = 0;
    if (tr && OpenDevice((CONST_STRPTR)TIMERNAME, UNIT_MICROHZ, (struct IORequest *)tr, 0) == 0) {
        struct Device *TimerBase = tr->tr_node.io_Device;
        struct timeval tv;
        GetSysTime(&tv);
        us = (uint64_t)tv.tv_secs * 1000000ULL + (uint64_t)tv.tv_micro;
        CloseDevice((struct IORequest *)tr);
    }
    if (tr) DeleteIORequest((struct IORequest *)tr);
    if (mp) DeleteMsgPort(mp);
    return us;
#else
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (uint64_t)tv.tv_sec * 1000000ULL + (uint64_t)tv.tv_usec;
#endif
}

static uint32_t fnv1a_update(uint32_t h, const uint8_t *data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        h ^= data[i];
        h *= 16777619u;
    }
    return h;
}

#ifdef MPEG2_PROFILE
uint64_t g_prof_ticks[PROF_COUNT];
uint32_t g_prof_calls[PROF_COUNT];
#endif

extern void (*mpeg2_idct_copy)(int16_t *block, uint8_t *dest, int stride);
extern void (*mpeg2_idct_add)(int last, int16_t *block, uint8_t *dest, int stride);
extern mpeg2_mc_t mpeg2_mc;

#ifdef __m68k__
extern void mpeg2_idct_copy_ammx(int16_t *block, uint8_t *dest, int stride);
extern void mpeg2_idct_add_ammx(int last, int16_t *block, uint8_t *dest, int stride);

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
#endif

#ifdef MPEG2_PROFILE
static void (*orig_idct_copy)(int16_t *block, uint8_t *dest, int stride) = NULL;
static void (*orig_idct_add)(int last, int16_t *block, uint8_t *dest, int stride) = NULL;
static mpeg2_mc_t orig_mc;

static void prof_idct_copy(int16_t *block, uint8_t *dest, int stride) {
    PROF_START(t0);
    orig_idct_copy(block, dest, stride);
    PROF_STOP(PROF_IDCT, t0);
}

static void prof_idct_add(int last, int16_t *block, uint8_t *dest, int stride) {
    PROF_START(t0);
    orig_idct_add(last, block, dest, stride);
    PROF_STOP(PROF_IDCT, t0);
}

#define DEFINE_MC_WRAPPER(kind, idx) \
static void prof_mc_##kind##_##idx(uint8_t *dest, const uint8_t *ref, int stride, int height) { \
    PROF_START(t0); \
    orig_mc.kind[idx](dest, ref, stride, height); \
    PROF_STOP(PROF_MC, t0); \
}

DEFINE_MC_WRAPPER(put, 0) DEFINE_MC_WRAPPER(put, 1) DEFINE_MC_WRAPPER(put, 2) DEFINE_MC_WRAPPER(put, 3)
DEFINE_MC_WRAPPER(put, 4) DEFINE_MC_WRAPPER(put, 5) DEFINE_MC_WRAPPER(put, 6) DEFINE_MC_WRAPPER(put, 7)
DEFINE_MC_WRAPPER(avg, 0) DEFINE_MC_WRAPPER(avg, 1) DEFINE_MC_WRAPPER(avg, 2) DEFINE_MC_WRAPPER(avg, 3)
DEFINE_MC_WRAPPER(avg, 4) DEFINE_MC_WRAPPER(avg, 5) DEFINE_MC_WRAPPER(avg, 6) DEFINE_MC_WRAPPER(avg, 7)

static void prof_install_hooks(void) {
    if (!orig_idct_copy) {
        orig_idct_copy = mpeg2_idct_copy;
        orig_idct_add  = mpeg2_idct_add;
        mpeg2_idct_copy = prof_idct_copy;
        mpeg2_idct_add  = prof_idct_add;

        orig_mc = mpeg2_mc;
        mpeg2_mc.put[0] = prof_mc_put_0; mpeg2_mc.put[1] = prof_mc_put_1;
        mpeg2_mc.put[2] = prof_mc_put_2; mpeg2_mc.put[3] = prof_mc_put_3;
        mpeg2_mc.put[4] = prof_mc_put_4; mpeg2_mc.put[5] = prof_mc_put_5;
        mpeg2_mc.put[6] = prof_mc_put_6; mpeg2_mc.put[7] = prof_mc_put_7;
        mpeg2_mc.avg[0] = prof_mc_avg_0; mpeg2_mc.avg[1] = prof_mc_avg_1;
        mpeg2_mc.avg[2] = prof_mc_avg_2; mpeg2_mc.avg[3] = prof_mc_avg_3;
        mpeg2_mc.avg[4] = prof_mc_avg_4; mpeg2_mc.avg[5] = prof_mc_avg_5;
        mpeg2_mc.avg[6] = prof_mc_avg_6; mpeg2_mc.avg[7] = prof_mc_avg_7;
    }
}

void __real_mpeg2_slice(mpeg2_decoder_t * const decoder, const int code, const uint8_t * const buffer);
void __wrap_mpeg2_slice(mpeg2_decoder_t * const decoder, const int code, const uint8_t * const buffer) {
    PROF_START(t0);
    __real_mpeg2_slice(decoder, code, buffer);
    PROF_STOP(PROF_SLICE, t0);
}
#endif

/* Minimal MPEG-2 Program Stream (.VOB) video (0xE0) extractor if input is PS */
static size_t extract_video_es_if_ps(const uint8_t *in, size_t in_len, uint8_t **out_buf) {
    if (in_len >= 4 && in[0] == 0x00 && in[1] == 0x00 && in[2] == 0x01 && in[3] == 0xBA) {
        uint8_t *es = (uint8_t *)malloc(in_len);
        if (!es) return 0;
        size_t es_len = 0;
        size_t pos = 0;
        while (pos + 6 <= in_len) {
            if (in[pos] == 0x00 && in[pos+1] == 0x00 && in[pos+2] == 0x01) {
                uint8_t sid = in[pos+3];
                if (sid == 0xBA) {
                    if (pos + 14 > in_len) break;
                    uint8_t stuff = in[pos+13] & 0x07;
                    pos += 14 + stuff;
                    continue;
                } else if (sid == 0xB9) {
                    break;
                } else if (sid >= 0xBB) {
                    uint16_t plen = ((uint16_t)in[pos+4] << 8) | in[pos+5];
                    size_t next = pos + 6 + plen;
                    if (next > in_len) next = in_len;
                    if (sid == 0xE0 && pos + 9 <= next) {
                        uint8_t hdr_len = in[pos+8];
                        size_t payload = pos + 9 + hdr_len;
                        if (payload < next) {
                            memcpy(es + es_len, in + payload, next - payload);
                            es_len += next - payload;
                        }
                    }
                    pos = next;
                    continue;
                }
            }
            pos++;
        }
        *out_buf = es;
        return es_len;
    }
    *out_buf = NULL;
    return 0;
}

int main(int argc, char **argv) {
    if (argc >= 2 && strcmp(argv[1], "--test-yuv") == 0) {
        return saga_display_test_ammx();
    }
    if (argc < 2) {
        printf("Usage: %s <stream.m2v|stream.vob> [--dump <out.yuv>] [--verify <ref.yuv>] [--no-crc] [--display] [--loops N]\n", argv[0]);
        return 1;
    }

    const char *in_path = argv[1];
    const char *dump_path = NULL;
    const char *verify_path = NULL;
    int no_crc = 0;
#ifdef __m68k__
extern void mc_set_fast_mode(int fast);
extern void idct_set_fast_mode(int fast);
extern void vlc_set_fast_mode(int fast);
#endif
    int use_display = 0;
    int fast_mode = 0;
    int loops = 1;

    for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--dump") == 0 && i + 1 < argc) dump_path = argv[++i];
        else if (strcmp(argv[i], "--verify") == 0 && i + 1 < argc) verify_path = argv[++i];
        else if (strcmp(argv[i], "--no-crc") == 0) no_crc = 1;
        else if (strcmp(argv[i], "--display") == 0) use_display = 1;
        else if (strcmp(argv[i], "--fast") == 0) fast_mode = 1;
        else if (strcmp(argv[i], "--loops") == 0 && i + 1 < argc) loops = atoi(argv[++i]);
    }
    if (loops < 1) loops = 1;
#ifdef __m68k__
    mc_set_fast_mode(fast_mode);
    idct_set_fast_mode(fast_mode);
    vlc_set_fast_mode(fast_mode);
#endif

    FILE *f = fopen(in_path, "rb");
    if (!f) {
        fprintf(stderr, "Failed to open %s\n", in_path);
        return 1;
    }
    fseek(f, 0, SEEK_END);
    long fsize = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *raw_buf = (uint8_t *)malloc((size_t)fsize);
    if (!raw_buf || (long)fread(raw_buf, 1, (size_t)fsize, f) != fsize) {
        fprintf(stderr, "Failed to read %s\n", in_path);
        fclose(f);
        free(raw_buf);
        return 1;
    }
    fclose(f);

    uint8_t *es_alloc = NULL;
    const uint8_t *es_buf = raw_buf;
    size_t es_size = (size_t)fsize;
    size_t extracted = extract_video_es_if_ps(raw_buf, (size_t)fsize, &es_alloc);
    if (es_alloc) {
        es_buf = es_alloc;
        es_size = extracted;
        free(raw_buf);
        raw_buf = NULL;
        printf("PS demuxed: %lu bytes video ES\n", (unsigned long)es_size);
    }

    uint8_t *ref_buf = NULL;
    size_t ref_size = 0;
    if (verify_path) {
        FILE *rf = fopen(verify_path, "rb");
        if (!rf) {
            fprintf(stderr, "Failed to open ref %s\n", verify_path);
            free(raw_buf); free(es_alloc);
            return 1;
        }
        fseek(rf, 0, SEEK_END);
        long rsz = ftell(rf);
        fseek(rf, 0, SEEK_SET);
        ref_buf = (uint8_t *)malloc((size_t)rsz);
        if (!ref_buf || (long)fread(ref_buf, 1, (size_t)rsz, rf) != rsz) {
            fprintf(stderr, "Failed to read ref %s\n", verify_path);
            fclose(rf); free(ref_buf); free(raw_buf); free(es_alloc);
            return 1;
        }
        ref_size = (size_t)rsz;
        fclose(rf);
    }

    FILE *df = NULL;
    if (dump_path) {
        df = fopen(dump_path, "wb");
        if (!df) {
            fprintf(stderr, "Failed to open dump %s\n", dump_path);
            free(ref_buf); free(raw_buf); free(es_alloc);
            return 1;
        }
    }

    uint32_t total_frames = 0;
    uint32_t width = 0, height = 0;
    uint32_t fnv = 2166136261u;
    size_t mismatch_frames = 0;
    size_t mismatch_bytes = 0;
    size_t ref_offset = 0;
    int display_opened = 0;

    uint64_t t_start = get_time_us();

    for (int lp = 0; lp < loops; lp++) {
        mpeg2dec_t *dec = mpeg2_init();
        if (!dec) {
            fprintf(stderr, "mpeg2_init failed\n");
            return 1;
        }
#ifdef __m68k__
        mpeg2_idct_copy = mpeg2_idct_copy_ammx;
        mpeg2_idct_add  = mpeg2_idct_add_ammx;
        mpeg2_mc        = mpeg2_mc_ammx;
#endif
#ifdef MPEG2_PROFILE
        prof_install_hooks();
#endif
        const mpeg2_info_t *info = mpeg2_info(dec);
        mpeg2_buffer(dec, (uint8_t *)es_buf, (uint8_t *)es_buf + es_size);

        int running = 1;
        int flushed = 0;
        static uint8_t seq_end[4] = {0x00, 0x00, 0x01, 0xB7};
        while (running) {
            PROF_START(t_parse);
            mpeg2_state_t state = mpeg2_parse(dec);
            PROF_STOP(PROF_TOTAL, t_parse);

            switch (state) {
                case STATE_BUFFER:
                    if (!flushed) {
                        flushed = 1;
                        mpeg2_buffer(dec, seq_end, seq_end + 4);
                    } else {
                        running = 0;
                    }
                    break;
                case STATE_SEQUENCE:
                    width  = info->sequence->width;
                    height = info->sequence->height;
                    if (use_display && !display_opened) {
                        if (saga_display_open(width, height) == 0) {
                            display_opened = 1;
                        } else {
                            fprintf(stderr, "saga_display_open(%lu,%lu) failed\n", (unsigned long)width, (unsigned long)height);
                            use_display = 0;
                        }
                    }
                    break;
                case STATE_SLICE:
                case STATE_END:
                case STATE_INVALID_END:
                    if (info->display_fbuf) {
                        uint32_t y_size  = width * height;
                        uint32_t uv_size = (width >> 1) * (height >> 1);
                        const uint8_t *y  = info->display_fbuf->buf[0];
                        const uint8_t *u  = info->display_fbuf->buf[1];
                        const uint8_t *v  = info->display_fbuf->buf[2];

                        if (display_opened) {
                            saga_display_show_yuv420(y, u, v, width, height);
                        }

                        if (!no_crc) {
                            fnv = fnv1a_update(fnv, y, y_size);
                            fnv = fnv1a_update(fnv, u, uv_size);
                            fnv = fnv1a_update(fnv, v, uv_size);
                        }
                        if (df && lp == 0) {
                            fwrite(y, 1, y_size, df);
                            fwrite(u, 1, uv_size, df);
                            fwrite(v, 1, uv_size, df);
                        }
                        if (ref_buf && lp == 0) {
                            size_t frame_bytes = y_size + 2 * uv_size;
                            if (ref_offset + frame_bytes <= ref_size) {
                                int err = 0;
                                if (memcmp(y, ref_buf + ref_offset, y_size) != 0) err = 1;
                                if (memcmp(u, ref_buf + ref_offset + y_size, uv_size) != 0) err = 1;
                                if (memcmp(v, ref_buf + ref_offset + y_size + uv_size, uv_size) != 0) err = 1;
                                if (err) {
                                    mismatch_frames++;
                                    for (size_t k = 0; k < y_size; k++)
                                        if (y[k] != ref_buf[ref_offset + k]) mismatch_bytes++;
                                    for (size_t k = 0; k < uv_size; k++)
                                        if (u[k] != ref_buf[ref_offset + y_size + k]) mismatch_bytes++;
                                    for (size_t k = 0; k < uv_size; k++)
                                        if (v[k] != ref_buf[ref_offset + y_size + uv_size + k]) mismatch_bytes++;
                                }
                            }
                            ref_offset += frame_bytes;
                        }
                        total_frames++;
                    }
                    if (state == STATE_END) running = 0;
                    break;
                default:
                    break;
            }
        }
        mpeg2_close(dec);
    }

    uint64_t t_end = get_time_us();
    double elapsed_ms = (double)(t_end - t_start) / 1000.0;
    double fps = (elapsed_ms > 0.0) ? ((double)total_frames * 1000.0 / elapsed_ms) : 0.0;
    double pal_x = fps / 25.0;

    printf("Decoded %lu frames (%lux%lu) in %.2f ms -> %.2f fps (%.2fx PAL 25fps)\n",
           (unsigned long)total_frames, (unsigned long)width, (unsigned long)height,
           elapsed_ms, fps, pal_x);
    if (!no_crc) {
        printf("FNV1a=0x%08lX\n", (unsigned long)fnv);
    }
    if (ref_buf) {
        printf("VERIFY: mismatch_frames=%lu mismatch_bytes=%lu (%s)\n",
               (unsigned long)mismatch_frames, (unsigned long)mismatch_bytes,
               (mismatch_frames == 0 && total_frames > 0) ? "PASS memcmp==0" : "FAIL");
    }

#ifdef MPEG2_PROFILE
    if (total_frames > 0) {
        uint64_t tot = g_prof_ticks[PROF_TOTAL];
        uint64_t slc = g_prof_ticks[PROF_SLICE];
        uint64_t idc = g_prof_ticks[PROF_IDCT];
        uint64_t mc  = g_prof_ticks[PROF_MC];
        uint64_t vlc_dq = (slc > idc + mc) ? (slc - idc - mc) : 0;
        uint64_t hdr = (tot > slc) ? (tot - slc) : 0;
        double d_tot = (tot > 0) ? (double)tot : 1.0;

        printf("\n=== 68080 CCC Stage Profile (per frame avg, %lu frames) ===\n", (unsigned long)total_frames);
        printf("Total mpeg2_parse : %10lu CCC/frame (100.0%%)\n", (unsigned long)(tot / total_frames));
        printf("  VLC + Dequant   : %10lu CCC/frame (%5.1f%%)\n", (unsigned long)(vlc_dq / total_frames), 100.0 * (double)vlc_dq / d_tot);
        printf("  IDCT            : %10lu CCC/frame (%5.1f%%) [%lu calls]\n", (unsigned long)(idc / total_frames), 100.0 * (double)idc / d_tot, (unsigned long)g_prof_calls[PROF_IDCT]);
        printf("  Motion Comp     : %10lu CCC/frame (%5.1f%%) [%lu calls]\n", (unsigned long)(mc / total_frames), 100.0 * (double)mc / d_tot, (unsigned long)g_prof_calls[PROF_MC]);
        printf("  Header/Other    : %10lu CCC/frame (%5.1f%%)\n", (unsigned long)(hdr / total_frames), 100.0 * (double)hdr / d_tot);
    }
#endif

    if (display_opened) saga_display_close();
    if (df) fclose(df);
    free(ref_buf);
    free(raw_buf);
    free(es_alloc);
    return (ref_buf && mismatch_frames > 0) ? 2 : 0;
}
