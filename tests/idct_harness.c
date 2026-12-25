#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>

#include "config.h"
#include "attributes.h"
#include "mpeg2.h"
#include "mpeg2_internal.h"
#include "mpeg2_prof.h"

extern void (*mpeg2_idct_copy)(int16_t *block, uint8_t *dest, int stride);
extern void (*mpeg2_idct_add)(int last, int16_t *block, uint8_t *dest, int stride);

extern void mpeg2_idct_copy_ammx(int16_t *block, uint8_t *dest, int stride);
extern void mpeg2_idct_add_ammx(int last, int16_t *block, uint8_t *dest, int stride);

static uint32_t rng_state = 0x12345678u;
static uint32_t xorshift32(void) {
    uint32_t x = rng_state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    rng_state = x;
    return x;
}

static int16_t blk_ref[64] __attribute__((aligned(64)));
static int16_t blk_ammx[64] __attribute__((aligned(64)));
static uint8_t dst_ref[8 * 720] __attribute__((aligned(16)));
static uint8_t dst_ammx[8 * 720] __attribute__((aligned(16)));

int main(void) {
    mpeg2_idct_init(0);

    int max_err_copy = 0, max_err_add = 0, max_err_dc = 0;
    uint64_t sq_copy = 0, sq_add = 0;
    int zero_err = 0;
    const int N = 2000;

    for (int t = 0; t < N; t++) {
        memset(blk_ref, 0, sizeof(blk_ref));
        blk_ref[0] = (int16_t)((int32_t)(xorshift32() % 4080) - 2040);
        for (int k = 1; k < 64; k++) {
            if ((xorshift32() % 10) < 3) {
                blk_ref[k] = (int16_t)((int32_t)(xorshift32() % 512) - 256);
            }
        }
        memcpy(blk_ammx, blk_ref, sizeof(blk_ref));

        /* Test idct_copy */
        memset(dst_ref, 0xAA, 64 * 8);
        memset(dst_ammx, 0xAA, 64 * 8);
        mpeg2_idct_copy(blk_ref, dst_ref, 16);
        mpeg2_idct_copy_ammx(blk_ammx, dst_ammx, 16);

        for (int i = 0; i < 64; i++) {
            if (blk_ammx[i] != 0) zero_err++;
        }
        for (int r = 0; r < 8; r++) {
            for (int c = 0; c < 8; c++) {
                int e = abs((int)dst_ref[r * 16 + c] - (int)dst_ammx[r * 16 + c]);
                if (e > max_err_copy) max_err_copy = e;
                sq_copy += (uint64_t)(e * e);
            }
        }

        /* Test idct_add */
        memset(blk_ref, 0, sizeof(blk_ref));
        blk_ref[0] = (int16_t)((int32_t)(xorshift32() % 4080) - 2040);
        for (int k = 1; k < 64; k++) {
            if ((xorshift32() % 10) < 3) {
                blk_ref[k] = (int16_t)((int32_t)(xorshift32() % 512) - 256);
            }
        }
        memcpy(blk_ammx, blk_ref, sizeof(blk_ref));
        for (int r = 0; r < 8; r++) {
            for (int c = 0; c < 8; c++) {
                uint8_t v = (uint8_t)(xorshift32() & 0xFF);
                dst_ref[r * 16 + c] = v;
                dst_ammx[r * 16 + c] = v;
            }
        }
        mpeg2_idct_add(64, blk_ref, dst_ref, 16);
        mpeg2_idct_add_ammx(64, blk_ammx, dst_ammx, 16);
        for (int i = 0; i < 64; i++) {
            if (blk_ammx[i] != 0) zero_err++;
        }
        for (int r = 0; r < 8; r++) {
            for (int c = 0; c < 8; c++) {
                int e = abs((int)dst_ref[r * 16 + c] - (int)dst_ammx[r * 16 + c]);
                if (e > max_err_add) max_err_add = e;
                sq_add += (uint64_t)(e * e);
            }
        }

        /* Test idct_add DC-only fastpath (last == 129) */
        memset(blk_ref, 0, sizeof(blk_ref));
        blk_ref[0] = (int16_t)((int32_t)(xorshift32() % 4080) - 2040);
        if ((blk_ref[0] & 0x70) == 0x40) blk_ref[0] += 16;
        blk_ref[63] = 1;
        memcpy(blk_ammx, blk_ref, sizeof(blk_ref));
        for (int r = 0; r < 8; r++) {
            for (int c = 0; c < 8; c++) {
                uint8_t v = (uint8_t)(xorshift32() & 0xFF);
                dst_ref[r * 16 + c] = v;
                dst_ammx[r * 16 + c] = v;
            }
        }
        mpeg2_idct_add(129, blk_ref, dst_ref, 16);
        mpeg2_idct_add_ammx(129, blk_ammx, dst_ammx, 16);
        if (blk_ammx[0] != 0 || blk_ammx[63] != 0) zero_err++;
        for (int r = 0; r < 8; r++) {
            for (int c = 0; c < 8; c++) {
                int e = abs((int)dst_ref[r * 16 + c] - (int)dst_ammx[r * 16 + c]);
                if (e > max_err_dc) max_err_dc = e;
            }
        }
    }

    printf("IDCT Accuracy (%d blocks):\n", N);
    printf("  copy   : max_err=%d MSE=%.5f\n", max_err_copy, (double)sq_copy / (N * 64));
    printf("  add    : max_err=%d MSE=%.5f\n", max_err_add,  (double)sq_add / (N * 64));
    printf("  add_dc : max_err=%d (%s)\n", max_err_dc, max_err_dc == 0 ? "PASS memcmp==0" : "FAIL");
    printf("  zero_clr_errs=%d\n", zero_err);

    /* CCC Benchmark */
    const int ITERS = 10000;
    uint32_t t0, t1;

    t0 = prof_ccc_now();
    for (int i = 0; i < ITERS; i++) {
        blk_ref[0] = 1024; blk_ref[1] = 100; blk_ref[9] = -50;
        mpeg2_idct_copy(blk_ref, dst_ref, 720);
    }
    t1 = prof_ccc_now();
    uint32_t ccc_copy_c = (t1 - t0) / ITERS;

    t0 = prof_ccc_now();
    for (int i = 0; i < ITERS; i++) {
        blk_ammx[0] = 1024; blk_ammx[1] = 100; blk_ammx[9] = -50;
        mpeg2_idct_copy_ammx(blk_ammx, dst_ammx, 720);
    }
    t1 = prof_ccc_now();
    uint32_t ccc_copy_ammx = (t1 - t0) / ITERS;

    t0 = prof_ccc_now();
    for (int i = 0; i < ITERS; i++) {
        blk_ref[0] = 1024; blk_ref[1] = 100; blk_ref[9] = -50;
        mpeg2_idct_add(64, blk_ref, dst_ref, 720);
    }
    t1 = prof_ccc_now();
    uint32_t ccc_add_c = (t1 - t0) / ITERS;

    t0 = prof_ccc_now();
    for (int i = 0; i < ITERS; i++) {
        blk_ammx[0] = 1024; blk_ammx[1] = 100; blk_ammx[9] = -50;
        mpeg2_idct_add_ammx(64, blk_ammx, dst_ammx, 720);
    }
    t1 = prof_ccc_now();
    uint32_t ccc_add_ammx = (t1 - t0) / ITERS;

    printf("\nIDCT Speed (A6000 CCC/block, %d iters):\n", ITERS);
    printf("  copy_c   : %lu CCC/blk  -> copy_ammx : %lu CCC/blk (%.2fx)\n",
           (unsigned long)ccc_copy_c, (unsigned long)ccc_copy_ammx,
           ccc_copy_ammx ? (double)ccc_copy_c / ccc_copy_ammx : 0.0);
    printf("  add_c    : %lu CCC/blk  -> add_ammx  : %lu CCC/blk (%.2fx)\n",
           (unsigned long)ccc_add_c, (unsigned long)ccc_add_ammx,
           ccc_add_ammx ? (double)ccc_add_c / ccc_add_ammx : 0.0);

    return (max_err_copy > 1 || max_err_add > 1 || max_err_dc > 0 || zero_err > 0) ? 1 : 0;
}
