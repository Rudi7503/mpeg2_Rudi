#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>

#ifdef __amigaos__
#include <exec/types.h>
#include <exec/memory.h>
#include <proto/exec.h>
#include <proto/dos.h>
#include <proto/timer.h>
#include <devices/timer.h>
#include <utility/hooks.h>
#include "libraries/mpega.h"
#else
#include <sys/time.h>
#endif

#include "config.h"
#include "attributes.h"
#include "mpeg2.h"
#include "mpeg2_internal.h"
#include "demux_ps.h"
#include "stream_ps.h"
#include "saga_display.h"
#include "audio_arne.h"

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

struct Library *MPEGABase = NULL;
#define MAX_RING_SLOTS 256
#define MPEGA_open(name, ctrl) \
    LP2(30, MPEGA_STREAM *, MPEGA_open, char *, name, a0, MPEGA_CTRL *, ctrl, a1, struct Library *, MPEGABase)
#define MPEGA_close(ms) \
    LP1NR(36, MPEGA_close, MPEGA_STREAM *, ms, a0, struct Library *, MPEGABase)
#define MPEGA_decode_frame(ms, pcm) \
    LP2(42, LONG, MPEGA_decode_frame, MPEGA_STREAM *, ms, a0, WORD **, pcm, a1, struct Library *, MPEGABase)
#endif

#ifdef __amigaos__
static struct MsgPort *g_timer_mp = NULL;
static struct timerequest *g_timer_tr = NULL;
static struct Device *g_TimerBase = NULL;
static uint32_t g_eclock_freq = 0;

static ps_stream_t g_ps_stream;

static ULONG mpega_bs_hook_func(struct Hook *hook __asm("a0"),
                                APTR handle __asm("a2"),
                                MPEGA_ACCESS *acc __asm("a1")) {
    (void)hook;
    (void)handle;
    switch (acc->func) {
        case MPEGA_BSFUNC_OPEN:
            acc->data.open.stream_size = 0;
            return (ULONG)&g_ps_stream;
        case MPEGA_BSFUNC_CLOSE:
            return 0;
        case MPEGA_BSFUNC_READ:
            return (ULONG)ps_stream_read_audio(&g_ps_stream,
                                               (uint8_t *)acc->data.read.buffer,
                                               (size_t)acc->data.read.num_bytes);
        case MPEGA_BSFUNC_SEEK:
            return 1; /* streaming FIFO does not seek backwards */
        default:
            return 0;
    }
}

static struct Hook g_bs_hook = {
    { NULL, NULL },
    (ULONG (*)())mpega_bs_hook_func,
    NULL,
    NULL
};

static void timer_init(void) {
    if (g_TimerBase) return;
    g_timer_mp = CreateMsgPort();
    g_timer_tr = g_timer_mp ? (struct timerequest *)CreateIORequest(g_timer_mp, sizeof(struct timerequest)) : NULL;
    if (g_timer_tr && OpenDevice((CONST_STRPTR)TIMERNAME, UNIT_ECLOCK, (struct IORequest *)g_timer_tr, 0) == 0) {
        struct Device *TimerBase = g_timer_tr->tr_node.io_Device;
        g_TimerBase = TimerBase;
        struct EClockVal ev;
        g_eclock_freq = ReadEClock(&ev);
    }
}

static void timer_cleanup(void) {
    if (g_TimerBase) {
        CloseDevice((struct IORequest *)g_timer_tr);
        g_TimerBase = NULL;
    }
    if (g_timer_tr) { DeleteIORequest((struct IORequest *)g_timer_tr); g_timer_tr = NULL; }
    if (g_timer_mp) { DeleteMsgPort(g_timer_mp); g_timer_mp = NULL; }
}
#else
static void timer_init(void) {}
static void timer_cleanup(void) {}
#endif

static uint64_t get_time_us(void) {
#ifdef __amigaos__
    if (!g_TimerBase || g_eclock_freq == 0) return 0;
    struct Device *TimerBase = g_TimerBase;
    struct EClockVal ev;
    ReadEClock(&ev);
    uint64_t ticks = ((uint64_t)ev.ev_hi << 32) | (uint64_t)ev.ev_lo;
    return (ticks * 1000000ULL) / (uint64_t)g_eclock_freq;
#else
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (uint64_t)tv.tv_sec * 1000000ULL + (uint64_t)tv.tv_usec;
#endif
}

int main(int argc, char **argv) {
    if (argc < 2) {
        printf("Usage: %s <file.vob|file.m2v> [--no-display] [--no-audio] [--no-sync] [--fast-b] [--predecode N]\n", argv[0]);
        return 1;
    }

    timer_init();

#ifdef __m68k__
extern void mc_set_fast_mode(int fast);
extern void vlc_set_fast_mode(int fast);
#endif
    const char *path = argv[1];
    int use_display = 1, use_audio = 1, use_sync = 1, fast_b = 0, fast_mode = 0;
    int predecode_target = 50;
    for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--no-display") == 0) use_display = 0;
        else if (strcmp(argv[i], "--no-audio") == 0) use_audio = 0;
        else if (strcmp(argv[i], "--no-sync") == 0) use_sync = 0;
        else if (strcmp(argv[i], "--fast-b") == 0) fast_b = 1;
        else if (strcmp(argv[i], "--fast") == 0) fast_mode = 1;
        else if (strcmp(argv[i], "--predecode") == 0 && i + 1 < argc) {
            predecode_target = atoi(argv[++i]);
            if (predecode_target < 1) predecode_target = 1;
            if (predecode_target > MAX_RING_SLOTS - 2) predecode_target = MAX_RING_SLOTS - 2;
        }
    }
#ifdef __m68k__
    mc_set_fast_mode(fast_mode);
    vlc_set_fast_mode(fast_mode);
#endif

    if (ps_stream_open(&g_ps_stream, path) != 0) {
        fprintf(stderr, "Failed to open %s\n", path);
        timer_cleanup();
        return 1;
    }

    printf("PS Stream: size=%lu B audio=%s (0x%02X) (constant ~1.8 MB I/O RAM)\n",
           (unsigned long)g_ps_stream.file_size,
           demux_ps_audio_name(g_ps_stream.audio_type),
           (unsigned)g_ps_stream.audio_id);
    if (g_ps_stream.has_video_pts || g_ps_stream.has_audio_pts) {
        printf("PTS: video=%lu audio=%lu (90kHz) -> A/V offset=%ld ms\n",
               (unsigned long)g_ps_stream.first_video_pts,
               (unsigned long)g_ps_stream.first_audio_pts,
               (long)g_ps_stream.av_offset_ms);
    }

#ifdef __amigaos__
    /* Streaming mpega.library v2.7 hook: ZERO temp file, ZERO RAM growth on 2-hour DVDs! */
    MPEGA_STREAM *ms = NULL;
    if (use_audio && (g_ps_stream.audio_type == PS_AUDIO_AC3 || g_ps_stream.audio_type == PS_AUDIO_MP2)) {
        MPEGABase = OpenLibrary((CONST_STRPTR)"LIBS:mpega.library", 2);
        if (MPEGABase) {
            MPEGA_CTRL ctrl;
            memset(&ctrl, 0, sizeof(ctrl));
            ctrl.bs_access = &g_bs_hook;
            ctrl.stream_buffer_size = 16384;
            ms = MPEGA_open((char *)"stream://vob", &ctrl);
            if (ms) {
                printf("Audio: mpega.library v%d.%d opened %s stream (%ld Hz, %d ch, %d kbps)\n",
                       (int)MPEGABase->lib_Version, (int)MPEGABase->lib_Revision,
                       demux_ps_audio_name(g_ps_stream.audio_type),
                       (long)ms->frequency, (int)ms->channels, (int)ms->bitrate);
                if (arne_open((int)ms->frequency) == 0) {
                    printf("Audio: SAGA Arne DMA opened @ %ld Hz\n", (long)ms->frequency);
                } else {
                    printf("Audio: SAGA Arne DMA open failed (silent decode)\n");
                }
            } else {
                printf("Audio: MPEGA_open failed for %s\n", demux_ps_audio_name(g_ps_stream.audio_type));
            }
        } else {
            printf("Audio: LIBS:mpega.library v2+ not available\n");
        }
    }
#endif

    mpeg2dec_t *dec = mpeg2_init();
    if (!dec) { ps_stream_close(&g_ps_stream); timer_cleanup(); return 1; }
#ifdef __m68k__
    mpeg2_idct_copy = mpeg2_idct_copy_ammx;
    mpeg2_idct_add  = mpeg2_idct_add_ammx;
    mpeg2_mc        = mpeg2_mc_ammx;
#endif
    const mpeg2_info_t *info = mpeg2_info(dec);
    uint8_t *vid_chunk = (uint8_t *)malloc(PS_VID_CHUNK_MAX);
    if (!vid_chunk) { mpeg2_close(dec); ps_stream_close(&g_ps_stream); timer_cleanup(); return 1; }
    {
        int n0 = ps_stream_read_video(&g_ps_stream, vid_chunk, PS_VID_CHUNK_MAX);
        if (n0 > 0) mpeg2_buffer(dec, vid_chunk, vid_chunk + n0);
    }

    uint32_t width = 0, height = 0, frames = 0, skipped_b = 0;
    uint32_t frame_us = 40000; /* default 25fps PAL */
    int display_opened = 0;
    int running = 1, flushed = 0;
    int skip_b_frames = 1;
    int got_frame = 0;
    int skip_this_pic = 0;
    static uint8_t seq_end[4] = {0x00, 0x00, 0x01, 0xB7};

    /* Telemetry for frame pacing diagnosis */
    uint64_t last_flip_us = 0;
    uint32_t dt_min = 0xFFFFFFFFu, dt_max = 0, dt_gt60 = 0, dt_cnt = 0;
    uint64_t dt_sum = 0;
    int ring_min = 999;

    /* Pre-decoded YUV422 ring buffer (64-byte aligned FastRAM) */
    int ring_size = (predecode_target > 12) ? (predecode_target + 2) : 12;
    if (ring_size > MAX_RING_SLOTS) ring_size = MAX_RING_SLOTS;
    uint8_t *ring_alloc[MAX_RING_SLOTS];
    uint8_t *ring_buf[MAX_RING_SLOTS];
    uint8_t *ring_disp[MAX_RING_SLOTS];
    memset(ring_alloc, 0, sizeof(ring_alloc));
    memset(ring_buf, 0, sizeof(ring_buf));
    memset(ring_disp, 0, sizeof(ring_disp));
    int ring_rd = 0, ring_wr = 0, ring_count = 0;
    int started = 0;
    int vbl_ring_on = 0;
    int rff_half = 0; /* 3:2 pulldown: accumulates extra half-frames from nb_fields == 3 */
    uint64_t t0 = 0;
    uint64_t vbl_t0 = get_time_us();
    uint32_t vbl_c0 = saga_display_get_vbl_count();

#ifdef __amigaos__
    static WORD pcm_l[MPEGA_PCM_SIZE], pcm_r[MPEGA_PCM_SIZE];
    WORD *pcm[MPEGA_MAX_CHANNELS] = { pcm_l, pcm_r };
    uint32_t audio_frames = 0, audio_samples = 0;
    uint64_t audio_us = 0;
    int audio_eof = 0;
    uint64_t yuv_us = 0;
    uint32_t yuv_frames = 0;
#endif

    while (running) {
        if (vbl_ring_on) {
            /* VBL interrupt consumes ring_rd hardware-accurately even during 75ms I-frames! */
            int rd = saga_display_vbl_ring_get_rd();
            ring_count = (ring_wr - rd + ring_size) % ring_size;
            if (ring_count < ring_min) ring_min = ring_count;
            ring_rd = rd;
            frames = saga_display_vbl_ring_get_shown();

            /* Pause decoding only when the ring is nearly full; keep audio fed smoothly! */
            while (ring_size > 1 && ring_count >= ring_size - 1) {
#ifdef __amigaos__
                if (ms && !audio_eof) {
                    uint64_t elapsed_a = get_time_us() - t0;
                    uint64_t target_a = (elapsed_a + 600000ULL) * (uint64_t)ms->frequency / 1000000ULL;
                    while (arne_can_write() && audio_samples < target_a) {
                        LONG n;
                        uint64_t ta0 = get_time_us();
                        n = MPEGA_decode_frame(ms, pcm);
                        audio_us += (get_time_us() - ta0);
                        if (n > 0) {
                            arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);
                            audio_frames++;
                            audio_samples += (uint32_t)n;
                        } else { audio_eof = 1; break; }
                    }
                }
#endif
                rd = saga_display_vbl_ring_get_rd();
                ring_count = (ring_wr - rd + ring_size) % ring_size;
                ring_rd = rd;
                frames = saga_display_vbl_ring_get_shown();
            }
        } else {
            /* Fallback pacing when --no-display or --no-sync */
            while (started && ring_size > 1 && ring_count >= ring_size - 1) {
                uint64_t next_t = t0 + (uint64_t)frames * frame_us;
                uint64_t now = get_time_us();
                if (use_sync && now < next_t) {
#ifdef __amigaos__
                    if (ms && !audio_eof) {
                        uint64_t elapsed_a = now - t0;
                        uint64_t target_a = (elapsed_a + 600000ULL) * (uint64_t)ms->frequency / 1000000ULL;
                        while (arne_can_write() && audio_samples < target_a) {
                            LONG n;
                            uint64_t ta0 = get_time_us();
                            n = MPEGA_decode_frame(ms, pcm);
                            audio_us += (get_time_us() - ta0);
                            if (n > 0) {
                                arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);
                                audio_frames++;
                                audio_samples += (uint32_t)n;
                            } else { audio_eof = 1; break; }
                        }
                    }
#endif
                    continue;
                }
                if (display_opened) saga_display_flip_yuv422(ring_buf[ring_rd]);
                if (last_flip_us) {
                    uint32_t dt = (uint32_t)(now - last_flip_us);
                    if (dt < dt_min) dt_min = dt;
                    if (dt > dt_max) dt_max = dt;
                    if (dt > 60000u) dt_gt60++;
                    dt_sum += dt; dt_cnt++;
                }
                last_flip_us = now;
                ring_rd = (ring_rd + 1) % ring_size;
                ring_count--;
                if (ring_count < ring_min) ring_min = ring_count;
                frames++;
            }

            if (started && ring_count > 0) {
                uint64_t now = get_time_us();
                uint64_t next_t = t0 + (uint64_t)frames * frame_us;
                if (!use_sync || now >= next_t) {
                    if (display_opened) saga_display_flip_yuv422(ring_buf[ring_rd]);
                    if (last_flip_us) {
                        uint32_t dt = (uint32_t)(now - last_flip_us);
                        if (dt < dt_min) dt_min = dt;
                        if (dt > dt_max) dt_max = dt;
                        if (dt > 60000u) dt_gt60++;
                        dt_sum += dt; dt_cnt++;
                    }
                    last_flip_us = now;
                    ring_rd = (ring_rd + 1) % ring_size;
                    ring_count--;
                    if (ring_count < ring_min) ring_min = ring_count;
                    frames++;
                }
            }
        }

        mpeg2_state_t st = mpeg2_parse(dec);
        switch (st) {
            case STATE_BUFFER:
                {
                    int n_vid = ps_stream_read_video(&g_ps_stream, vid_chunk, PS_VID_CHUNK_MAX);
                    if (n_vid > 0) {
                        mpeg2_buffer(dec, vid_chunk, vid_chunk + n_vid);
                    } else if (!flushed) {
                        flushed = 1;
                        mpeg2_buffer(dec, seq_end, seq_end + 4);
                    } else {
                        running = 0;
                    }
                }
                break;
            case STATE_SEQUENCE:
                width  = info->sequence->width;
                height = info->sequence->height;
                if (info->sequence->frame_period > 0) {
                    /* libmpeg2 frame_period is in 27 MHz ticks */
                    frame_us = (uint32_t)(info->sequence->frame_period / 27U);
                }
                if (use_display && !display_opened) {
                    display_opened = (saga_display_open(width, height) == 0);
                    vbl_t0 = get_time_us();
                    vbl_c0 = saga_display_get_vbl_count();
                }
                for (int i = 0; i < ring_size; i++) {
                    if (!ring_alloc[i]) {
                        ring_alloc[i] = (uint8_t *)malloc((size_t)width * height * 2 + 128);
                        if (!ring_alloc[i]) {
                            ring_size = i;
                            if (predecode_target > ring_size) predecode_target = ring_size;
                            break;
                        }
                        ring_buf[i] = (uint8_t *)(((uintptr_t)ring_alloc[i] + 63) & ~(uintptr_t)63);
                    }
                }
                break;
            case STATE_PICTURE:
                got_frame = 0;
                skip_this_pic = 0;
                if ((fast_b || (started && use_sync && skip_b_frames)) && info->current_picture &&
                    (info->current_picture->flags & PIC_MASK_CODING_TYPE) == PIC_FLAG_CODING_TYPE_B) {
                    if (fast_b || ring_count <= 2) {
                        mpeg2_skip(dec, 1);
                        skip_this_pic = 1;
                        skipped_b++;
                        if (vbl_ring_on && ring_size > 0 && ring_count < ring_size - 1) {
                            /* 0-copy hold slot: VBL keeps showing previous frame for 1 frame period */
                            ring_disp[ring_wr] = NULL;
                            ring_wr = (ring_wr + 1) % ring_size;
                            if (info->current_picture->nb_fields == 3) {
                                rff_half++;
                                if (rff_half >= 2) {
                                    rff_half -= 2;
                                    int cur_cnt = (ring_wr - saga_display_vbl_ring_get_rd() + ring_size) % ring_size;
                                    if (cur_cnt < ring_size - 1) {
                                        ring_disp[ring_wr] = NULL;
                                        ring_wr = (ring_wr + 1) % ring_size;
                                    }
                                }
                            }
                            saga_display_vbl_ring_set_wr(ring_wr);
                            ring_count = (ring_wr - saga_display_vbl_ring_get_rd() + ring_size) % ring_size;
                        }
                    } else {
                        mpeg2_skip(dec, 0);
                    }
                } else {
                    mpeg2_skip(dec, 0);
                }
#ifdef __amigaos__
                if (started && ms && !audio_eof) {
                    /* Fill pending Arne DMA chunk without blocking; VBL interrupt flips video independently! */
                    uint64_t elapsed_a = get_time_us() - t0;
                    uint64_t target_a = (elapsed_a + 600000ULL) * (uint64_t)ms->frequency / 1000000ULL;
                    while (arne_can_write() && audio_samples < target_a) {
                        LONG n;
                        uint64_t ta0 = get_time_us();
                        n = MPEGA_decode_frame(ms, pcm);
                        audio_us += (get_time_us() - ta0);
                        if (n > 0) {
                            arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);
                            audio_frames++;
                            audio_samples += (uint32_t)n;
                        } else { audio_eof = 1; break; }
                    }
                }
#endif
                break;
            case STATE_SLICE:
            case STATE_END:
            case STATE_INVALID_END:
                if (!got_frame && !skip_this_pic && info->display_fbuf && ring_size > 0) {
                    got_frame = 1;
                    if (display_opened) {
                        uint64_t ty0 = get_time_us();
                        saga_display_convert_yuv420(info->display_fbuf->buf[0],
                                                    info->display_fbuf->buf[1],
                                                    info->display_fbuf->buf[2],
                                                    ring_buf[ring_wr],
                                                    width, height);
                        yuv_us += (get_time_us() - ty0);
                        yuv_frames++;
                    }
                    ring_disp[ring_wr] = ring_buf[ring_wr];
                    ring_wr = (ring_wr + 1) % ring_size;
                    if (use_sync && ring_size > 0 && info->display_picture && info->display_picture->nb_fields == 3) {
                        /* 3:2 pulldown (soft-telecine NTSC cinema DVDs): nb_fields==3 means +0.5 frame */
                        rff_half++;
                        if (rff_half >= 2) {
                            rff_half -= 2;
                            int cur_cnt = vbl_ring_on
                                ? ((ring_wr - saga_display_vbl_ring_get_rd() + ring_size) % ring_size)
                                : (ring_count + 1);
                            if (cur_cnt < ring_size - 1) {
                                ring_disp[ring_wr] = NULL;
                                ring_wr = (ring_wr + 1) % ring_size;
                                if (!vbl_ring_on) ring_count++;
                            }
                        }
                    }
                    if (vbl_ring_on) {
                        saga_display_vbl_ring_set_wr(ring_wr);
                        ring_count = (ring_wr - saga_display_vbl_ring_get_rd() + ring_size) % ring_size;
                    } else {
                        ring_count++;
                    }

                    if (!started && ring_count >= predecode_target) {
                        printf("Pre-decoded %d frames into FastRAM ring (%d slots, %.1f MB)\n",
                               ring_count, ring_size,
                               (double)((size_t)ring_size * width * height * 2) / (1024.0 * 1024.0));
                        t0 = get_time_us();
                        started = 1;
                        if (display_opened && use_sync) {
                            uint64_t dt_pre = t0 - vbl_t0;
                            uint32_t dvbl = saga_display_get_vbl_count() - vbl_c0;
                            uint32_t vbl_hz_x1000 = (dt_pre >= 100000ULL && dvbl >= 5)
                                ? (uint32_t)((uint64_t)dvbl * 1000000000ULL / dt_pre)
                                : 50000U;
                            if (vbl_hz_x1000 >= 48000U && vbl_hz_x1000 <= 52000U) vbl_hz_x1000 = 50000U;
                            else if (vbl_hz_x1000 >= 58000U && vbl_hz_x1000 <= 62000U) vbl_hz_x1000 = 60000U;
                            uint32_t fps_x1000 = (frame_us > 0) ? (uint32_t)(1000000000ULL / frame_us) : 25000U;
                            if (vbl_hz_x1000 < fps_x1000) vbl_hz_x1000 = fps_x1000;
                            printf("VBL Ring Flip enabled: %lu.%03lu fps on %lu.%03lu Hz VBL\n",
                                   (unsigned long)(fps_x1000/1000), (unsigned long)(fps_x1000%1000),
                                   (unsigned long)(vbl_hz_x1000/1000), (unsigned long)(vbl_hz_x1000%1000));
                            saga_display_vbl_ring_start(ring_disp, ring_size, fps_x1000, vbl_hz_x1000, ring_rd, ring_wr);
                            vbl_ring_on = 1;
                        }
#ifdef __amigaos__
                        if (ms) {
                            /* Prime first chunk immediately (384 ms) without blocking */
                            while (arne_can_write()) {
                                LONG n;
                                uint64_t ta0 = get_time_us();
                                n = MPEGA_decode_frame(ms, pcm);
                                audio_us += (get_time_us() - ta0);
                                if (n <= 0) break;
                                arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);
                                audio_frames++;
                                audio_samples += (uint32_t)n;
                            }
                        }
#endif
                        if (!vbl_ring_on) {
                            if (display_opened) saga_display_flip_yuv422(ring_buf[ring_rd]);
                            ring_rd = (ring_rd + 1) % ring_size;
                            ring_count--;
                            frames++;
                        }
                    }
                }
                if (st == STATE_END && flushed) running = 0;
                break;
            default:
                break;
        }
    }

    if (!started && ring_count > 0) {
        t0 = get_time_us();
        started = 1;
    }
    /* Drain remaining pre-decoded frames smoothly at nominal frame rate */
    if (vbl_ring_on) {
        while (saga_display_vbl_ring_get_rd() != ring_wr) {
#ifdef __amigaos__
            if (ms && !audio_eof) {
                uint64_t elapsed_a = get_time_us() - t0;
                uint64_t target_a = (elapsed_a + 600000ULL) * (uint64_t)ms->frequency / 1000000ULL;
                while (arne_can_write() && audio_samples < target_a) {
                    LONG n = MPEGA_decode_frame(ms, pcm);
                    if (n > 0) {
                        arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);
                        audio_frames++;
                        audio_samples += (uint32_t)n;
                    } else { audio_eof = 1; break; }
                }
            }
#endif
        }
        frames = saga_display_vbl_ring_get_shown();
        saga_display_vbl_ring_stop();
        vbl_ring_on = 0;
    } else while (ring_count > 0) {
        if (use_sync) {
            uint64_t target = t0 + (uint64_t)frames * frame_us;
            while (get_time_us() < target) { /* pace */ }
        }
        if (display_opened) saga_display_flip_yuv422(ring_buf[ring_rd]);
        ring_rd = (ring_rd + 1) % ring_size;
        ring_count--;
        frames++;
#ifdef __amigaos__
        if (ms) {
            uint64_t elapsed_a = get_time_us() - t0;
            uint64_t target_a = (elapsed_a + 600000ULL) * (uint64_t)ms->frequency / 1000000ULL;
            while (arne_can_write() && audio_samples < target_a) {
                LONG n = MPEGA_decode_frame(ms, pcm);
                if (n > 0) {
                    arne_write_stereo(pcm[0], (ms->channels > 1) ? pcm[1] : pcm[0], (int)n);
                    audio_frames++;
                    audio_samples += (uint32_t)n;
                }
            }
        }
#endif
    }
    uint64_t t1 = get_time_us();
    for (int i = 0; i < MAX_RING_SLOTS; i++) {
        if (ring_alloc[i]) { free(ring_alloc[i]); ring_alloc[i] = NULL; ring_buf[i] = NULL; }
    }
    double ms_tot = (double)(t1 - t0) / 1000.0;
    printf("Played %lu frames (+%lu B-skipped) (%lux%lu, %.2f fps nominal) in %.2f ms -> %.2f fps shown\n",
           (unsigned long)frames, (unsigned long)skipped_b,
           (unsigned long)width, (unsigned long)height,
           1000000.0 / (double)frame_us, ms_tot,
           (ms_tot > 0.0) ? ((double)frames * 1000.0 / ms_tot) : 0.0);
    if (yuv_frames > 0) {
        printf("YUV420->422 AMMX: %.1f ms total (%.2f ms/frame, %lu frames)\n",
               (double)yuv_us / 1000.0,
               (double)yuv_us / 1000.0 / (double)yuv_frames,
               (unsigned long)yuv_frames);
    }
    if (dt_cnt > 0) {
        printf("Pacing: dt_min=%.1f ms dt_avg=%.1f ms dt_max=%.1f ms (>60ms: %lu) ring_min=%d vbls=%lu\n",
               (double)dt_min / 1000.0, (double)dt_sum / (double)dt_cnt / 1000.0,
               (double)dt_max / 1000.0, (unsigned long)dt_gt60, ring_min,
               (unsigned long)saga_display_get_vbl_count());
    } else if (ring_min < 999) {
        printf("Pacing: VBL-Ring ring_min=%d vbls=%lu\n",
               ring_min, (unsigned long)saga_display_get_vbl_count());
    }
#ifdef __amigaos__
    if (ms) {
        arne_close();
        printf("Audio decoded in lockstep: %lu frames, %lu samples (%.1f ms total, %.2f ms/frame)\n",
               (unsigned long)audio_frames, (unsigned long)audio_samples,
               (double)audio_us / 1000.0,
               audio_frames ? ((double)audio_us / 1000.0 / (double)audio_frames) : 0.0);
        MPEGA_close(ms);
    }
    if (MPEGABase) { CloseLibrary(MPEGABase); MPEGABase = NULL; }
#endif
    if (display_opened) saga_display_close();
    mpeg2_close(dec);
    free(vid_chunk);
    ps_stream_close(&g_ps_stream);
    timer_cleanup();
    return 0;
}
