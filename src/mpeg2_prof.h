#ifndef MPEG2_PROF_H
#define MPEG2_PROF_H

#include <stdint.h>

enum {
    PROF_TOTAL = 0,
    PROF_SLICE,
    PROF_IDCT,
    PROF_MC,
    PROF_COUNT
};

static inline uint32_t prof_ccc_now(void) {
#if defined(__m68k__)
    uint32_t v;
    /* 68080 user-mode readable Clock Cycle Counter: movec.l CCC, d0 */
    __asm__ volatile (
        ".word 0x4e7a, 0x0809\n\t"
        "move.l %%d0, %0"
        : "=d"(v)
        :
        : "d0"
    );
    return v;
#else
    return 0;
#endif
}

#ifdef MPEG2_PROFILE
extern uint64_t g_prof_ticks[PROF_COUNT];
extern uint32_t g_prof_calls[PROF_COUNT];

#define PROF_START(var) uint32_t var = prof_ccc_now()
#define PROF_STOP(id, var) do { \
    g_prof_ticks[id] += (uint32_t)(prof_ccc_now() - (var)); \
    g_prof_calls[id]++; \
} while (0)
#else
#define PROF_START(var) do {} while (0)
#define PROF_STOP(id, var) do {} while (0)
#endif

#endif /* MPEG2_PROF_H */
