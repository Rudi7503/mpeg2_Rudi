#include "audio_arne.h"
#include <string.h>

#ifdef __amigaos__
#include <exec/types.h>
#include <exec/memory.h>
#include <exec/interrupts.h>
#include <hardware/intbits.h>
#include <proto/exec.h>
#include <proto/dos.h>

/* Exact proven pattern from mp3_decoder/src/audio_arne.c:
 * Arne/Paula DMA has ONE active + ONE queued shadow register pair (LC/LEN).
 * Double-buffering with large 18432-sample chunks (~384 ms @ 48 kHz) ensures
 * gapless interrupt-driven playback without ever overwriting the shadow register!
 */
#define CHUNK_FRAMES   16
#define CHUNK_SAMPLES  (1152 * CHUNK_FRAMES)   /* 18432 stereo samples */
#define CHUNK_BYTES    (CHUNK_SAMPLES * 4)     /* 73728 bytes */

static int16_t *pcm_buf[2] = {NULL, NULL};
static void    *raw_pcm_buf[2] = {NULL, NULL};
static int      cur_fill_buf = 0;
static uint32_t cur_fill_samples = 0;
static int      audio_sr = 48000;

static struct Task     *main_task = NULL;
static uint32_t         audio_sig_mask = 0;
static int8_t           sig_bit = -1;
static uint16_t         aud_int_bit = 0;
static int              active_ch = -1;
static struct Interrupt audio_int_node;
static int              int_installed = 0;
static int              dma_started = 0;
static int              need_wait_for_free = 0;
static int16_t          dummy_buf[4] = {0, 0, 0, 0};

static int audio_isr(void) {
    *((volatile uint16_t *)0xDFF09C) = aud_int_bit;
    Signal(main_task, audio_sig_mask);
    return 0;
}

static void queue_dma_buffer(int buf_idx) {
    uint32_t base = 0xDFF400 + (uint32_t)(active_ch * 0x10);
    uint32_t hw_len = CHUNK_BYTES / 8; /* Stereo 16-bit: 8 bytes per unit */
    CacheClearE(pcm_buf[buf_idx], CHUNK_BYTES, CACRF_ClearD);

    if (!dma_started) {
        uint16_t per = (uint16_t)(3546895 / audio_sr);
        *((volatile uint16_t *)(base + 0x08)) = 0xFFFF; /* Vol */
        *((volatile uint16_t *)(base + 0x0A)) = 0x0004; /* 16-bit Stereo Interleaved */
        *((volatile uint16_t *)(base + 0x0C)) = per;

        CacheClearE(dummy_buf, sizeof(dummy_buf), CACRF_ClearD);
        *((volatile uint32_t *)(base + 0x00)) = (uint32_t)dummy_buf;
        *((volatile uint32_t *)(base + 0x04)) = 1;

        *((volatile uint16_t *)0xDFF09C) = aud_int_bit;
        *((volatile uint16_t *)0xDFF09A) = (uint16_t)(0xC000 | aud_int_bit);
        *((volatile uint16_t *)0xDFF096) = (uint16_t)(0x8000 | (1 << active_ch));

        *((volatile uint32_t *)(base + 0x00)) = (uint32_t)pcm_buf[buf_idx];
        *((volatile uint32_t *)(base + 0x04)) = hw_len;
        dma_started = 1;
    } else {
        *((volatile uint32_t *)(base + 0x00)) = (uint32_t)pcm_buf[buf_idx];
        *((volatile uint32_t *)(base + 0x04)) = hw_len;
    }
}

int arne_open(int sr) {
    audio_sr = (sr > 0) ? sr : 48000;
    cur_fill_buf = 0;
    cur_fill_samples = 0;
    active_ch = -1;
    dma_started = 0;
    need_wait_for_free = 0;
    int_installed = 0;

    for (int i = 0; i < 2; i++) {
        raw_pcm_buf[i] = AllocMem(CHUNK_BYTES + 16, MEMF_ANY | MEMF_CLEAR);
        if (!raw_pcm_buf[i]) { arne_close(); return -1; }
        pcm_buf[i] = (int16_t *)(((uintptr_t)raw_pcm_buf[i] + 7) & ~(uintptr_t)7);
    }
    for (int i = 0; i < 4; i++) {
        if ((*((volatile uint16_t *)0xDFF002) & (1 << i)) == 0) {
            active_ch = i;
            break;
        }
    }
    if (active_ch < 0) { arne_close(); return -2; }

    main_task = FindTask(NULL);
    sig_bit = AllocSignal(-1);
    if (sig_bit < 0) { arne_close(); return -3; }
    audio_sig_mask = 1UL << sig_bit;
    aud_int_bit = (uint16_t)(1U << (7 + active_ch));

    memset(&audio_int_node, 0, sizeof(audio_int_node));
    audio_int_node.is_Node.ln_Type = NT_INTERRUPT;
    audio_int_node.is_Node.ln_Pri  = 10;
    audio_int_node.is_Node.ln_Name = "VOBPlay_Arne";
    audio_int_node.is_Data         = NULL;
    audio_int_node.is_Code         = (void (*)())audio_isr;
    AddIntServer(INTB_AUD0 + active_ch, &audio_int_node);
    int_installed = 1;
    return 0;
}

int arne_can_write(void) {
    if (active_ch < 0 || !pcm_buf[cur_fill_buf]) return 0;
    if (!need_wait_for_free) return 1;
    if (SetSignal(0L, audio_sig_mask) & audio_sig_mask) {
        need_wait_for_free = 0;
        return 1;
    }
    return 0;
}

void arne_write_stereo(const int16_t *l, const int16_t *r, int n) {
    if (active_ch < 0 || !pcm_buf[cur_fill_buf]) return;
    int pos = 0;
    while (pos < n) {
        if (need_wait_for_free) {
            Wait(audio_sig_mask | SIGBREAKF_CTRL_C);
            need_wait_for_free = 0;
            if (SetSignal(0L, 0L) & SIGBREAKF_CTRL_C) return;
        }

        int space = (int)(CHUNK_SAMPLES - cur_fill_samples);
        int take = (n - pos < space) ? (n - pos) : space;
        int16_t *dst = pcm_buf[cur_fill_buf] + (cur_fill_samples * 2);
        for (int i = 0; i < take; i++) {
            dst[0] = l[pos + i];
            dst[1] = r[pos + i];
            dst += 2;
        }
        cur_fill_samples += (uint32_t)take;
        pos += take;

        if (cur_fill_samples >= CHUNK_SAMPLES) {
            queue_dma_buffer(cur_fill_buf);
            cur_fill_buf ^= 1;
            cur_fill_samples = 0;
            need_wait_for_free = 1;
        }
    }
}

void arne_close(void) {
    if (active_ch >= 0) {
        if (cur_fill_samples > 0 && pcm_buf[cur_fill_buf]) {
            if (need_wait_for_free) {
                Wait(audio_sig_mask | SIGBREAKF_CTRL_C);
                need_wait_for_free = 0;
            }
            if (cur_fill_samples < CHUNK_SAMPLES) {
                memset(pcm_buf[cur_fill_buf] + cur_fill_samples * 2, 0,
                       (CHUNK_SAMPLES - cur_fill_samples) * 4);
            }
            queue_dma_buffer(cur_fill_buf);
        }
        if (dma_started && !(SetSignal(0L, 0L) & SIGBREAKF_CTRL_C)) {
            Wait(audio_sig_mask | SIGBREAKF_CTRL_C);
            Wait(audio_sig_mask | SIGBREAKF_CTRL_C);
        }
        *((volatile uint16_t *)0xDFF096) = (uint16_t)(1 << active_ch);
        *((volatile uint16_t *)0xDFF09A) = aud_int_bit;
    }
    if (int_installed) {
        RemIntServer(INTB_AUD0 + active_ch, &audio_int_node);
        int_installed = 0;
    }
    if (sig_bit >= 0) {
        FreeSignal(sig_bit);
        sig_bit = -1;
        audio_sig_mask = 0;
    }
    active_ch = -1;
    dma_started = 0;
    for (int i = 0; i < 2; i++) {
        if (raw_pcm_buf[i]) {
            FreeMem(raw_pcm_buf[i], CHUNK_BYTES + 16);
            raw_pcm_buf[i] = NULL;
            pcm_buf[i] = NULL;
        }
    }
}
#else
int  arne_open(int sr) { (void)sr; return 0; }
int  arne_can_write(void) { return 1; }
void arne_write_stereo(const int16_t *l, const int16_t *r, int n) { (void)l; (void)r; (void)n; }
void arne_close(void) {}
#endif
