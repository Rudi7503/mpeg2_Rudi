#ifndef SAGA_DISPLAY_H
#define SAGA_DISPLAY_H

#include <stdint.h>

int  saga_display_open(uint32_t width, uint32_t height);
void saga_display_show_yuv420(const uint8_t *y, const uint8_t *u, const uint8_t *v,
                                uint32_t width, uint32_t height);
void saga_display_convert_yuv420(const uint8_t *y, const uint8_t *u, const uint8_t *v,
                                   uint8_t *dst_buf, uint32_t width, uint32_t height);
void saga_display_flip_yuv422(const uint8_t *buf);
uint32_t saga_display_get_vbl_count(void);
int  saga_display_test_ammx(void);
void saga_display_close(void);

#endif /* SAGA_DISPLAY_H */
