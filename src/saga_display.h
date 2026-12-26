#ifndef SAGA_DISPLAY_H
#define SAGA_DISPLAY_H

#include <stdint.h>

int  saga_display_open(uint32_t width, uint32_t height);
void saga_display_show_yuv420(const uint8_t *y, const uint8_t *u, const uint8_t *v,
                                uint32_t width, uint32_t height);
void saga_display_convert_yuv420(const uint8_t *y, const uint8_t *u, const uint8_t *v,
                                   uint8_t *dst_buf, uint32_t width, uint32_t height);
void saga_display_flip_yuv422(const uint8_t *buf);
void saga_display_vbl_ring_start(uint8_t * const *ring_buf, int ring_size,
                                 uint32_t target_fps_x1000, uint32_t vbl_hz_x1000,
                                 int initial_rd, int initial_wr);
void saga_display_vbl_ring_set_wr(int wr);
int  saga_display_vbl_ring_get_rd(void);
uint32_t saga_display_vbl_ring_get_shown(void);
void saga_display_vbl_ring_stop(void);
uint32_t saga_display_get_vbl_count(void);
int  saga_display_test_ammx(void);
void saga_display_close(void);

#endif /* SAGA_DISPLAY_H */
