#ifndef STREAM_PS_H
#define STREAM_PS_H

#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include "demux_ps.h"

#define PS_RAW_BUF_SIZE  (256u * 1024u)
#define PS_VID_FIFO_SIZE (1024u * 1024u)
#define PS_AUD_FIFO_SIZE (2048u * 1024u)
#define PS_VID_CHUNK_MAX (128u * 1024u)

typedef struct {
    FILE           *fp;
    uint64_t        file_size;
    int             eof;
    int             is_ps;

    /* Sliding raw file buffer */
    uint8_t        *raw_buf;
    size_t          raw_pos;
    size_t          raw_len;

    /* Circular video ES FIFO */
    uint8_t        *vid_buf;
    size_t          vid_rd;
    size_t          vid_wr;
    size_t          vid_cnt;

    /* Circular audio ES FIFO */
    uint8_t        *aud_buf;
    size_t          aud_rd;
    size_t          aud_wr;
    size_t          aud_cnt;

    /* Track info & sync metadata */
    uint32_t        packs;
    uint64_t        video_bytes;
    uint64_t        audio_bytes;
    ps_audio_type_t audio_type;
    uint8_t         audio_id;
    uint8_t         best_ac3_id;
    int             ac3_synced;
    int             has_video_pts;
    int             has_audio_pts;
    uint64_t        first_video_pts;
    uint64_t        first_audio_pts;
    int32_t         av_offset_ms;
    uint8_t         ac3_sync_prev;
    int             ac3_have_prev;
    int             aud_eof_sent;
} ps_stream_t;

int  ps_stream_open(ps_stream_t *s, const char *path);
void ps_stream_close(ps_stream_t *s);
int  ps_stream_read_video(ps_stream_t *s, uint8_t *dst, size_t max_len);
int  ps_stream_read_audio(ps_stream_t *s, uint8_t *dst, size_t max_len);
int  ps_stream_pump(ps_stream_t *s, int target_vid);

#endif
