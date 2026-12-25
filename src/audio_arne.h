#ifndef AUDIO_ARNE_H
#define AUDIO_ARNE_H

#include <stdint.h>

int  arne_open(int sample_rate);
int  arne_can_write(void);
void arne_write_stereo(const int16_t *l, const int16_t *r, int n_samples);
void arne_close(void);

#endif /* AUDIO_ARNE_H */
