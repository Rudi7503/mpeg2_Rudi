#ifndef DEMUX_PS_H
#define DEMUX_PS_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    PS_AUDIO_NONE = 0,
    PS_AUDIO_AC3,
    PS_AUDIO_MP2,
    PS_AUDIO_LPCM
} ps_audio_type_t;

typedef struct {
    uint8_t *video_buf;
    size_t   video_len;

    uint8_t *audio_buf;
    size_t   audio_len;
    ps_audio_type_t audio_type;
    uint8_t  audio_id;

    uint32_t packs;
    int      has_video_pts;
    uint64_t first_video_pts; /* 90 kHz ticks */
    int      has_audio_pts;
    uint64_t first_audio_pts; /* 90 kHz ticks */
    int32_t  av_offset_ms;    /* audio_pts - video_pts in ms */
} ps_demux_result_t;

int  demux_ps_memory(const uint8_t *in, size_t in_len, ps_demux_result_t *out);
void demux_ps_free(ps_demux_result_t *out);
const char *demux_ps_audio_name(ps_audio_type_t t);

#endif /* DEMUX_PS_H */
