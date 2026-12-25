#include "demux_ps.h"
#include <stdlib.h>
#include <string.h>

static uint64_t parse_pts(const uint8_t *p) {
    /* 33-bit PTS encoded across 5 bytes (90 kHz clock) */
    uint64_t b0 = (uint64_t)(p[0] & 0x0E) << 29;
    uint64_t b1 = (uint64_t)p[1] << 22;
    uint64_t b2 = (uint64_t)(p[2] & 0xFE) << 14;
    uint64_t b3 = (uint64_t)p[3] << 7;
    uint64_t b4 = (uint64_t)(p[4] >> 1);
    return b0 | b1 | b2 | b3 | b4;
}

int demux_ps_memory(const uint8_t *in, size_t in_len, ps_demux_result_t *out) {
    memset(out, 0, sizeof(*out));
    if (!in || in_len < 4) return -1;

    /* Check if raw MPEG-2 ES instead of PS */
    if (!(in[0] == 0x00 && in[1] == 0x00 && in[2] == 0x01 && in[3] == 0xBA)) {
        out->video_buf = (uint8_t *)malloc(in_len);
        if (!out->video_buf) return -2;
        memcpy(out->video_buf, in, in_len);
        out->video_len = in_len;
        return 0;
    }

    out->video_buf = (uint8_t *)malloc(in_len);
    out->audio_buf = (uint8_t *)malloc(in_len);
    if (!out->video_buf || !out->audio_buf) {
        demux_ps_free(out);
        return -2;
    }

    uint8_t target_audio_id = 0;
    size_t pos = 0;
    while (pos + 6 <= in_len) {
        if (in[pos] == 0x00 && in[pos + 1] == 0x00 && in[pos + 2] == 0x01) {
            uint8_t sid = in[pos + 3];
            if (sid == 0xBA) {
                out->packs++;
                if (pos + 14 <= in_len && (in[pos + 4] & 0xC0) == 0x40) {
                    /* MPEG-2 pack header */
                    uint8_t stuff = in[pos + 13] & 0x07;
                    pos += 14 + stuff;
                } else {
                    /* MPEG-1 pack header */
                    pos += 12;
                }
                continue;
            }
            if (sid == 0xB9) break; /* program_end_code */
            if (sid >= 0xBB) {
                uint16_t plen = ((uint16_t)in[pos + 4] << 8) | in[pos + 5];
                size_t next = pos + 6 + plen;
                if (next > in_len) next = in_len;

                if (sid == 0xBB || sid == 0xBC || sid == 0xBE || sid == 0xBF) {
                    pos = next;
                    continue;
                }

                if (pos + 9 <= next && (in[pos + 6] & 0xC0) == 0x80) {
                    /* MPEG-2 PES header */
                    uint8_t pts_dts = (in[pos + 7] >> 6) & 0x03;
                    uint8_t hdr_len = in[pos + 8];
                    size_t payload = pos + 9 + hdr_len;
                    int has_pts = (pts_dts >= 2 && pos + 14 <= next);
                    uint64_t pts = has_pts ? parse_pts(in + pos + 9) : 0;

                    if (payload < next) {
                        if (sid >= 0xE0 && sid <= 0xEF) {
                            /* Video ES */
                            if (has_pts && !out->has_video_pts) {
                                out->has_video_pts = 1;
                                out->first_video_pts = pts;
                            }
                            memcpy(out->video_buf + out->video_len, in + payload, next - payload);
                            out->video_len += next - payload;
                        } else if (sid >= 0xC0 && sid <= 0xDF) {
                            /* MPEG-1/2 Audio (MP2) */
                            if (out->audio_type == PS_AUDIO_NONE) {
                                out->audio_type = PS_AUDIO_MP2;
                                target_audio_id = sid;
                                out->audio_id = sid;
                            }
                            if (sid == target_audio_id) {
                                if (has_pts && !out->has_audio_pts) {
                                    out->has_audio_pts = 1;
                                    out->first_audio_pts = pts;
                                }
                                memcpy(out->audio_buf + out->audio_len, in + payload, next - payload);
                                out->audio_len += next - payload;
                            }
                        } else if (sid == 0xBD && payload + 4 <= next) {
                            /* DVD Private Stream 1 (AC-3 0x80..0x87, LPCM 0xA0..0xA7) */
                            uint8_t sub_id = in[payload];
                            if (sub_id >= 0x80 && sub_id <= 0x87) {
                                if (out->audio_type == PS_AUDIO_NONE) {
                                    out->audio_type = PS_AUDIO_AC3;
                                    target_audio_id = sub_id;
                                    out->audio_id = sub_id;
                                }
                                if (sub_id == target_audio_id) {
                                    if (has_pts && !out->has_audio_pts) {
                                        out->has_audio_pts = 1;
                                        out->first_audio_pts = pts;
                                    }
                                    size_t a_off = payload + 4;
                                    if (a_off < next) {
                                        memcpy(out->audio_buf + out->audio_len, in + a_off, next - a_off);
                                        out->audio_len += next - a_off;
                                    }
                                }
                            } else if (sub_id >= 0xA0 && sub_id <= 0xA7 && payload + 7 <= next) {
                                if (out->audio_type == PS_AUDIO_NONE) {
                                    out->audio_type = PS_AUDIO_LPCM;
                                    target_audio_id = sub_id;
                                    out->audio_id = sub_id;
                                }
                                if (sub_id == target_audio_id) {
                                    if (has_pts && !out->has_audio_pts) {
                                        out->has_audio_pts = 1;
                                        out->first_audio_pts = pts;
                                    }
                                    size_t a_off = payload + 7;
                                    if (a_off < next) {
                                        memcpy(out->audio_buf + out->audio_len, in + a_off, next - a_off);
                                        out->audio_len += next - a_off;
                                    }
                                }
                            }
                        }
                    }
                }
                pos = next;
                continue;
            }
        }
        pos++;
    }

    if (out->has_video_pts && out->has_audio_pts) {
        int64_t diff = (int64_t)out->first_audio_pts - (int64_t)out->first_video_pts;
        out->av_offset_ms = (int32_t)(diff / 90);
    }
    return 0;
}

void demux_ps_free(ps_demux_result_t *out) {
    if (out->video_buf) { free(out->video_buf); out->video_buf = NULL; }
    if (out->audio_buf) { free(out->audio_buf); out->audio_buf = NULL; }
    out->video_len = 0;
    out->audio_len = 0;
}

const char *demux_ps_audio_name(ps_audio_type_t t) {
    switch (t) {
        case PS_AUDIO_AC3:  return "AC-3";
        case PS_AUDIO_MP2:  return "MP2";
        case PS_AUDIO_LPCM: return "LPCM";
        default:            return "NONE";
    }
}
