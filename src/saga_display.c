#include "saga_display.h"
#include <stdio.h>
#include <stdlib.h>

#ifdef __amigaos__
#include <proto/exec.h>
#include <proto/intuition.h>
#include <intuition/intuition.h>
#include <exec/interrupts.h>
#include <hardware/intbits.h>
#include <string.h>

/* Apollo SAGA PiP1 hardware registers (from ApolloCrossDev_Defines.h) */
#define SAGA_PIP1_X_START  (*(volatile int16_t *)0xDFF3D0)
#define SAGA_PIP1_Y_START  (*(volatile int16_t *)0xDFF3D2)
#define SAGA_PIP1_X_STOP   (*(volatile int16_t *)0xDFF3D4)
#define SAGA_PIP1_Y_STOP   (*(volatile int16_t *)0xDFF3D6)
#define SAGA_PIP1_POINTER  (*(volatile uint32_t *)0xDFF3D8)
#define SAGA_PIP1_GFXMODE  (*(volatile int16_t *)0xDFF3DC)
#define SAGA_PIP1_MODULO   (*(volatile int16_t *)0xDFF3DE)
#define SAGA_PIP1_CLRKEY   (*(volatile int16_t *)0xDFF3E0)
#define SAGA_PIP1_DMAROWS  (*(volatile int16_t *)0xDFF3E2)

#define SAGA_FMT_YUV422    0x0006

struct IntuitionBase *IntuitionBase = NULL;

static struct Window *g_win = NULL;
static uint8_t *g_pip_alloc[2] = {NULL, NULL};
static uint8_t *g_pip_buf[2] = {NULL, NULL};
static int g_cur_buf = 0;
static uint32_t g_w = 0, g_h = 0;

/* VBL Interrupt Server (exact pattern from Hurricane/src/hurrican.s):
 * Atomically applies pending SAGA_PIP1_POINTER inside Vertical Blank
 * so every frame switch is 100% tearing-free! */
static struct Interrupt g_vbl_int;
static int g_vbl_active = 0;
static volatile uint32_t g_vbl_count = 0;
static volatile uint32_t g_vbl_pending_ptr = 0;

/* Lock-free VBL Ring Flip queue (single producer: main thread, single consumer: INTB_VERTB) */
static uint8_t * const *g_vbl_ring = NULL;
static volatile int g_vbl_ring_size = 0;
static volatile int g_vbl_ring_rd = 0;
static volatile int g_vbl_ring_wr = 0;
static volatile uint32_t g_vbl_frames_shown = 0;
static volatile uint32_t g_vbl_step_num = 25000;
static volatile uint32_t g_vbl_step_den = 50000;
static volatile uint32_t g_vbl_accum = 0;
static volatile int g_vbl_ring_active = 0;

static int saga_vbl_server(void) {
    g_vbl_count++;
    if (g_vbl_ring_active && g_vbl_ring && g_vbl_ring_size > 0) {
        g_vbl_accum += g_vbl_step_num;
        if (g_vbl_accum >= g_vbl_step_den) {
            g_vbl_accum -= g_vbl_step_den;
            int rd = g_vbl_ring_rd;
            if (rd != g_vbl_ring_wr) {
                uint8_t *ptr = g_vbl_ring[rd];
                if (ptr) SAGA_PIP1_POINTER = (uint32_t)ptr;
                rd++;
                if (rd >= g_vbl_ring_size) rd = 0;
                g_vbl_ring_rd = rd;
                g_vbl_frames_shown++;
            }
        }
    } else {
        uint32_t ptr = g_vbl_pending_ptr;
        if (ptr) {
            SAGA_PIP1_POINTER = ptr;
            g_vbl_pending_ptr = 0;
        }
    }
    return 0; /* Z flag set -> chain continues */
}

int saga_display_open(uint32_t width, uint32_t height) {
    IntuitionBase = (struct IntuitionBase *)OpenLibrary((CONST_STRPTR)"intuition.library", 36);
    if (!IntuitionBase) {
        fprintf(stderr, "OpenLibrary(intuition.library) failed\n");
        return -1;
    }

    g_win = OpenWindowTags(NULL,
        WA_Left, 40,
        WA_Top, 40,
        WA_InnerWidth, width,
        WA_InnerHeight, height,
        WA_Title, (ULONG)"MPEG-2 Video (SAGA PiP1 YUV)",
        WA_DragBar, TRUE,
        WA_DepthGadget, TRUE,
        WA_Activate, TRUE,
        WA_SimpleRefresh, TRUE,
        TAG_DONE
    );
    if (!g_win) {
        fprintf(stderr, "OpenWindowTags(%lu,%lu) failed\n", (unsigned long)width, (unsigned long)height);
        saga_display_close();
        return -2;
    }

    /* Dual 32-byte aligned YUV422 buffers (2 bytes per pixel) in FastRAM for tearing-free double-buffering */
    for (int i = 0; i < 2; i++) {
        g_pip_alloc[i] = (uint8_t *)calloc(1, (size_t)width * height * 2 + 64);
        if (!g_pip_alloc[i]) {
            fprintf(stderr, "calloc pip_buf[%d] failed\n", i);
            saga_display_close();
            return -3;
        }
        g_pip_buf[i] = (uint8_t *)(((uintptr_t)g_pip_alloc[i] + 31) & ~(uintptr_t)31);
    }
    g_cur_buf = 0;
    g_w = width;
    g_h = height;

    int16_t wx = (int16_t)(g_win->LeftEdge + g_win->BorderLeft);
    int16_t wy = (int16_t)(g_win->TopEdge + g_win->BorderTop);

    SAGA_PIP1_POINTER = (uint32_t)g_pip_buf[0];
    SAGA_PIP1_X_START = wx + 16;
    SAGA_PIP1_X_STOP  = wx + (int16_t)width + 16;
    SAGA_PIP1_Y_START = wy - 1;
    SAGA_PIP1_Y_STOP  = wy + (int16_t)height - 1;
    SAGA_PIP1_GFXMODE = SAGA_FMT_YUV422;
    SAGA_PIP1_MODULO  = 0;
    SAGA_PIP1_CLRKEY  = 0x0000;
    SAGA_PIP1_DMAROWS = (int16_t)(width * 2);

    /* Install INTB_VERTB VBL server for tearing-free pointer flips */
    g_vbl_count = 0;
    g_vbl_pending_ptr = 0;
    memset(&g_vbl_int, 0, sizeof(g_vbl_int));
    g_vbl_int.is_Node.ln_Type = NT_INTERRUPT;
    g_vbl_int.is_Node.ln_Pri  = 0;
    g_vbl_int.is_Node.ln_Name = "VOBPlay_VBL";
    g_vbl_int.is_Data         = NULL;
    g_vbl_int.is_Code         = (void (*)())saga_vbl_server;
    AddIntServer(INTB_VERTB, &g_vbl_int);
    g_vbl_active = 1;

    return 0;
}

extern void yuv420_to_yuv422_ammx(const uint8_t *y, const uint8_t *u, const uint8_t *v,
                                  uint8_t *dst, uint32_t width, uint32_t height);

void saga_display_convert_yuv420(const uint8_t *y, const uint8_t *u, const uint8_t *v,
                                   uint8_t *dst_buf, uint32_t width, uint32_t height) {
    if (!dst_buf) return;
    if ((width & 15) == 0 && (height & 1) == 0) {
        yuv420_to_yuv422_ammx(y, u, v, dst_buf, width, height);
    } else {
        uint32_t uv_w = width >> 1;
        for (uint32_t row = 0; row < height; row++) {
            const uint8_t *yp = y + row * width;
            const uint8_t *up = u + (row >> 1) * uv_w;
            const uint8_t *vp = v + (row >> 1) * uv_w;
            uint32_t *dst32 = (uint32_t *)(dst_buf + row * width * 2);
            const uint16_t *yp16 = (const uint16_t *)yp;

            for (uint32_t col2 = 0; col2 < uv_w; col2++) {
                uint16_t yy = yp16[col2];
                uint32_t y0 = yy >> 8;
                uint32_t y1 = yy & 0xFF;
                dst32[col2] = (y0 << 24) | ((uint32_t)up[col2] << 16) | (y1 << 8) | (uint32_t)vp[col2];
            }
        }
    }
    /* Flush 68080 D-cache to DDR3 before SAGA reads it (exact Hurrican rule!) */
    CacheClearE(dst_buf, (ULONG)width * height * 2UL, CACRF_ClearD);
}

void saga_display_flip_yuv422(const uint8_t *buf) {
    if (!buf) return;
    if (g_vbl_active) {
        g_vbl_pending_ptr = (uint32_t)buf;
    } else {
        SAGA_PIP1_POINTER = (uint32_t)buf;
    }
}

uint32_t saga_display_get_vbl_count(void) {
    return g_vbl_count;
}

void saga_display_vbl_ring_start(uint8_t * const *ring_buf, int ring_size,
                                 uint32_t target_fps_x1000, uint32_t vbl_hz_x1000,
                                 int initial_rd, int initial_wr) {
    g_vbl_ring_active = 0;
    g_vbl_ring = ring_buf;
    g_vbl_ring_size = ring_size;
    g_vbl_ring_rd = initial_rd;
    g_vbl_ring_wr = initial_wr;
    g_vbl_frames_shown = 0;
    g_vbl_step_num = target_fps_x1000 ? target_fps_x1000 : 25000U;
    g_vbl_step_den = (vbl_hz_x1000 >= 20000U && vbl_hz_x1000 <= 240000U) ? vbl_hz_x1000 : 50000U;
    g_vbl_accum = g_vbl_step_den; /* flip immediately on very next VBL */
    g_vbl_ring_active = 1;
}

void saga_display_vbl_ring_set_wr(int wr) {
    g_vbl_ring_wr = wr;
}

int saga_display_vbl_ring_get_rd(void) {
    return g_vbl_ring_rd;
}

uint32_t saga_display_vbl_ring_get_shown(void) {
    return g_vbl_frames_shown;
}

void saga_display_vbl_ring_stop(void) {
    g_vbl_ring_active = 0;
    g_vbl_ring = NULL;
    g_vbl_ring_size = 0;
}

void saga_display_show_yuv420(const uint8_t *y, const uint8_t *u, const uint8_t *v,
                                uint32_t width, uint32_t height) {
    uint8_t *dst_buf = g_pip_buf[g_cur_buf];
    if (!dst_buf) return;
    saga_display_convert_yuv420(y, u, v, dst_buf, width, height);
    SAGA_PIP1_POINTER = (uint32_t)dst_buf;
    g_cur_buf ^= 1;
}

int saga_display_test_ammx(void) {
#ifdef __amigaos__
    const uint32_t w = 720, h = 480;
    uint8_t *y = (uint8_t *)malloc(w * h);
    uint8_t *u = (uint8_t *)malloc((w >> 1) * (h >> 1));
    uint8_t *v = (uint8_t *)malloc((w >> 1) * (h >> 1));
    uint8_t *dst_c = (uint8_t *)malloc(w * h * 2);
    uint8_t *dst_a = (uint8_t *)malloc(w * h * 2);
    for (uint32_t i = 0; i < w * h; i++) y[i] = (uint8_t)((i * 7 + 13) & 0xFF);
    for (uint32_t i = 0; i < (w >> 1) * (h >> 1); i++) {
        u[i] = (uint8_t)((i * 11 + 3) & 0xFF);
        v[i] = (uint8_t)((i * 17 + 5) & 0xFF);
    }
    memset(dst_c, 0, w * h * 2);
    memset(dst_a, 0, w * h * 2);

    uint32_t uv_w = w >> 1;
    for (uint32_t row = 0; row < h; row++) {
        const uint8_t *yp = y + row * w;
        const uint8_t *up = u + (row >> 1) * uv_w;
        const uint8_t *vp = v + (row >> 1) * uv_w;
        uint32_t *dst32 = (uint32_t *)(dst_c + row * w * 2);
        const uint16_t *yp16 = (const uint16_t *)yp;
        for (uint32_t col2 = 0; col2 < uv_w; col2++) {
            uint16_t yy = yp16[col2];
            uint32_t y0 = yy >> 8;
            uint32_t y1 = yy & 0xFF;
            dst32[col2] = (y0 << 24) | ((uint32_t)up[col2] << 16) | (y1 << 8) | (uint32_t)vp[col2];
        }
    }
    yuv420_to_yuv422_ammx(y, u, v, dst_a, w, h);

    int cmp = memcmp(dst_c, dst_a, w * h * 2);
    if (cmp == 0) {
        printf("YUV422 AMMX test: PASS memcmp==0\n");
    } else {
        size_t errs = 0;
        size_t first = 0;
        for (size_t i = 0; i < w * h * 2; i++) {
            if (dst_c[i] != dst_a[i]) {
                if (errs == 0) first = i;
                errs++;
            }
        }
        printf("YUV422 AMMX test: FAIL errs=%lu first=%lu (c=%02X a=%02X)\n",
               (unsigned long)errs, (unsigned long)first, dst_c[first], dst_a[first]);
        printf("  c[0..15]: ");
        for (int i = 0; i < 16; i++) printf("%02X ", dst_c[i]);
        printf("\n  a[0..15]: ");
        for (int i = 0; i < 16; i++) printf("%02X ", dst_a[i]);
        printf("\n");
    }
    free(y); free(u); free(v); free(dst_c); free(dst_a);
    return cmp ? 1 : 0;
#else
    return 0;
#endif
}

void saga_display_close(void) {
    g_vbl_ring_active = 0;
    g_vbl_ring = NULL;
    if (g_vbl_active) {
        g_vbl_pending_ptr = 0;
        RemIntServer(INTB_VERTB, &g_vbl_int);
        g_vbl_active = 0;
    }
    SAGA_PIP1_DMAROWS = 0;
    for (int i = 0; i < 2; i++) {
        if (g_pip_alloc[i]) { free(g_pip_alloc[i]); g_pip_alloc[i] = NULL; g_pip_buf[i] = NULL; }
    }
    if (g_win) { CloseWindow(g_win); g_win = NULL; }
    if (IntuitionBase) { CloseLibrary((struct Library *)IntuitionBase); IntuitionBase = NULL; }
}
#else
int saga_display_open(uint32_t width, uint32_t height) { (void)width; (void)height; return 0; }
void saga_display_show_yuv420(const uint8_t *y, const uint8_t *u, const uint8_t *v,
                                uint32_t width, uint32_t height) {
    (void)y; (void)u; (void)v; (void)width; (void)height;
}
void saga_display_convert_yuv420(const uint8_t *y, const uint8_t *u, const uint8_t *v,
                                   uint8_t *dst_buf, uint32_t width, uint32_t height) {
    (void)y; (void)u; (void)v; (void)dst_buf; (void)width; (void)height;
}
void saga_display_flip_yuv422(const uint8_t *buf) { (void)buf; }
uint32_t saga_display_get_vbl_count(void) { return 0; }
int saga_display_test_ammx(void) {
#ifdef __amigaos__
    const uint32_t w = 720, h = 480;
    uint8_t *y = (uint8_t *)malloc(w * h);
    uint8_t *u = (uint8_t *)malloc((w >> 1) * (h >> 1));
    uint8_t *v = (uint8_t *)malloc((w >> 1) * (h >> 1));
    uint8_t *dst_c = (uint8_t *)malloc(w * h * 2);
    uint8_t *dst_a = (uint8_t *)malloc(w * h * 2);
    for (uint32_t i = 0; i < w * h; i++) y[i] = (uint8_t)((i * 7 + 13) & 0xFF);
    for (uint32_t i = 0; i < (w >> 1) * (h >> 1); i++) {
        u[i] = (uint8_t)((i * 11 + 3) & 0xFF);
        v[i] = (uint8_t)((i * 17 + 5) & 0xFF);
    }
    memset(dst_c, 0, w * h * 2);
    memset(dst_a, 0, w * h * 2);

    uint32_t uv_w = w >> 1;
    for (uint32_t row = 0; row < h; row++) {
        const uint8_t *yp = y + row * w;
        const uint8_t *up = u + (row >> 1) * uv_w;
        const uint8_t *vp = v + (row >> 1) * uv_w;
        uint32_t *dst32 = (uint32_t *)(dst_c + row * w * 2);
        const uint16_t *yp16 = (const uint16_t *)yp;
        for (uint32_t col2 = 0; col2 < uv_w; col2++) {
            uint16_t yy = yp16[col2];
            uint32_t y0 = yy >> 8;
            uint32_t y1 = yy & 0xFF;
            dst32[col2] = (y0 << 24) | ((uint32_t)up[col2] << 16) | (y1 << 8) | (uint32_t)vp[col2];
        }
    }
    yuv420_to_yuv422_ammx(y, u, v, dst_a, w, h);

    int cmp = memcmp(dst_c, dst_a, w * h * 2);
    if (cmp == 0) {
        printf("YUV422 AMMX test: PASS memcmp==0\n");
    } else {
        size_t errs = 0;
        size_t first = 0;
        for (size_t i = 0; i < w * h * 2; i++) {
            if (dst_c[i] != dst_a[i]) {
                if (errs == 0) first = i;
                errs++;
            }
        }
        printf("YUV422 AMMX test: FAIL errs=%lu first=%lu (c=%02X a=%02X)\n",
               (unsigned long)errs, (unsigned long)first, dst_c[first], dst_a[first]);
        printf("  c[0..15]: ");
        for (int i = 0; i < 16; i++) printf("%02X ", dst_c[i]);
        printf("\n  a[0..15]: ");
        for (int i = 0; i < 16; i++) printf("%02X ", dst_a[i]);
        printf("\n");
    }
    free(y); free(u); free(v); free(dst_c); free(dst_a);
    return cmp ? 1 : 0;
#else
    return 0;
#endif
}

void saga_display_close(void) {}
#endif
