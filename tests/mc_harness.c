#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>

#include "config.h"
#include "attributes.h"
#include "mpeg2.h"
#include "mpeg2_internal.h"
#include "mpeg2_prof.h"

extern mpeg2_mc_t mpeg2_mc;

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

static mpeg2_mc_t mc_ammx = {
    { MC_put_o_16_ammx, MC_put_x_16_ammx, MC_put_y_16_ammx, MC_put_xy_16_ammx,
      MC_put_o_8_ammx,  MC_put_x_8_ammx,  MC_put_y_8_ammx,  MC_put_xy_8_ammx },
    { MC_avg_o_16_ammx, MC_avg_x_16_ammx, MC_avg_y_16_ammx, MC_avg_xy_16_ammx,
      MC_avg_o_8_ammx,  MC_avg_x_8_ammx,  MC_avg_y_8_ammx,  MC_avg_xy_8_ammx }
};

static uint32_t rng = 0xCAFEBABEu;
static uint32_t rnd32(void) {
    rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
    return rng;
}

static uint8_t ref_buf[20 * 720] __attribute__((aligned(16)));
static uint8_t dst_c[20 * 720]   __attribute__((aligned(16)));
static uint8_t dst_a[20 * 720]   __attribute__((aligned(16)));

int main(void) {
    mpeg2_mc_init(0);

    for (size_t i = 0; i < sizeof(ref_buf); i++) ref_buf[i] = (uint8_t)(rnd32() & 0xFF);

    const char *names[16] = {
        "put_o_16", "put_x_16", "put_y_16", "put_xy_16",
        "put_o_8",  "put_x_8",  "put_y_8",  "put_xy_8",
        "avg_o_16", "avg_x_16", "avg_y_16", "avg_xy_16",
        "avg_o_8",  "avg_x_8",  "avg_y_8",  "avg_xy_8"
    };

    int total_fails = 0;
    const int stride = 720;

    for (int idx = 0; idx < 16; idx++) {
        int is_avg = idx >= 8;
        int sub = idx & 7;
        int w = (sub < 4) ? 16 : 8;
        int h = (sub < 4) ? 16 : 8;
        mpeg2_mc_fct *fn_c = is_avg ? mpeg2_mc.avg[sub] : mpeg2_mc.put[sub];
        mpeg2_mc_fct *fn_a = is_avg ? mc_ammx.avg[sub]  : mc_ammx.put[sub];

        int errs = 0;
        for (int off = 0; off < 8; off++) {
            for (size_t i = 0; i < sizeof(dst_c); i++) {
                uint8_t v = (uint8_t)(rnd32() & 0xFF);
                dst_c[i] = v;
                dst_a[i] = v;
            }
            fn_c(dst_c + off, ref_buf + off, stride, h);
            fn_a(dst_a + off, ref_buf + off, stride, h);
            for (int r = 0; r < h; r++) {
                if (memcmp(dst_c + off + r * stride, dst_a + off + r * stride, w) != 0) {
                    errs++;
                }
            }
        }
        if (errs > 0) total_fails++;
        printf("  %-10s : %s\n", names[idx], errs == 0 ? "PASS memcmp==0" : "FAIL");
    }

    printf("\nMC Speed (A6000 CCC/call, 5000 iters, stride=720):\n");
    const int ITERS = 5000;
    for (int idx = 0; idx < 16; idx++) {
        int is_avg = idx >= 8;
        int sub = idx & 7;
        int h = (sub < 4) ? 16 : 8;
        mpeg2_mc_fct *fn_c = is_avg ? mpeg2_mc.avg[sub] : mpeg2_mc.put[sub];
        mpeg2_mc_fct *fn_a = is_avg ? mc_ammx.avg[sub]  : mc_ammx.put[sub];

        uint32_t t0 = prof_ccc_now();
        for (int i = 0; i < ITERS; i++) fn_c(dst_c, ref_buf + 3, stride, h);
        uint32_t t1 = prof_ccc_now();
        uint32_t c_ccc = (t1 - t0) / ITERS;

        t0 = prof_ccc_now();
        for (int i = 0; i < ITERS; i++) fn_a(dst_a, ref_buf + 3, stride, h);
        t1 = prof_ccc_now();
        uint32_t a_ccc = (t1 - t0) / ITERS;

        printf("  %-10s : %4lu -> %4lu CCC (%.2fx)\n",
               names[idx], (unsigned long)c_ccc, (unsigned long)a_ccc,
               a_ccc ? (double)c_ccc / a_ccc : 0.0);
    }

    return total_fails ? 1 : 0;
}
