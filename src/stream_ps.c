#include "stream_ps.h"
#include <stdlib.h>
#include <string.h>

static uint64_t st_parse_pts(const uint8_t *p) {
    uint64_t b0 = (uint64_t)(p[0] & 0x0E) << 29;
    uint64_t b1 = (uint64_t)p[1] << 22;
    uint64_t b2 = (uint64_t)(p[2] & 0xFE) << 14;
    uint64_t b3 = (uint64_t)p[3] << 7;
    uint64_t b4 = (uint64_t)(p[4] >> 1);
    return b0 | b1 | b2 | b3 | b4;
}

static void fifo_push(uint8_t *buf, size_t cap, size_t *wr, size_t *cnt,
                      const uint8_t *src, size_t n) {
    if (n > cap - *cnt) n = cap - *cnt;
    size_t first = cap - *wr;
    if (first > n) first = n;
    memcpy(buf + *wr, src, first);
    if (n > first) memcpy(buf, src + first, n - first);
    *wr = (*wr + n) % cap;
    *cnt += n;
}

static size_t fifo_pop(uint8_t *buf, size_t cap, size_t *rd, size_t *cnt,
                       uint8_t *dst, size_t n) {
    if (n > *cnt) n = *cnt;
    if (n == 0) return 0;
    size_t first = cap - *rd;
    if (first > n) first = n;
    memcpy(dst, buf + *rd, first);
    if (n > first) memcpy(dst + first, buf, n - first);
    *rd = (*rd + n) % cap;
    *cnt -= n;
    return n;
}

static void refill_raw(ps_stream_t *s) {
    if (s->eof) return;
    size_t rem = s->raw_len - s->raw_pos;
    if (rem >= 65536u) return;
    if (rem > 0 && s->raw_pos > 0) {
        memmove(s->raw_buf, s->raw_buf + s->raw_pos, rem);
    }
    s->raw_pos = 0;
    s->raw_len = rem;
    size_t space = PS_RAW_BUF_SIZE - s->raw_len;
    if (space > 0) {
        size_t got = fread(s->raw_buf + s->raw_len, 1, space, s->fp);
        s->raw_len += got;
        if (got == 0) s->eof = 1;
    }
}

static void push_ac3_synced(ps_stream_t *s, const uint8_t *data, size_t n) {
    if (n == 0) return;
    if (s->ac3_synced) {
        fifo_push(s->aud_buf, PS_AUD_FIFO_SIZE, &s->aud_wr, &s->aud_cnt, data, n);
        s->audio_bytes += n;
        return;
    }
    /* Scan for first 0x0B77 AC-3 syncword (handles mid-GOP VOB cuts & pack splits) */
    for (size_t i = 0; i < n; i++) {
        uint8_t b = data[i];
        if (s->ac3_have_prev && s->ac3_sync_prev == 0x0B && b == 0x77) {
            uint8_t sync[2] = { 0x0B, 0x77 };
            s->ac3_synced = 1;
            fifo_push(s->aud_buf, PS_AUD_FIFO_SIZE, &s->aud_wr, &s->aud_cnt, sync, 2);
            s->audio_bytes += 2;
            if (i + 1 < n) {
                size_t tail = n - (i + 1);
                fifo_push(s->aud_buf, PS_AUD_FIFO_SIZE, &s->aud_wr, &s->aud_cnt, data + i + 1, tail);
                s->audio_bytes += tail;
            }
            return;
        }
        s->ac3_sync_prev = b;
        s->ac3_have_prev = 1;
    }
}

int ps_stream_open(ps_stream_t *s, const char *path) {
    memset(s, 0, sizeof(*s));
    s->best_ac3_id = 0xFF;

    s->fp = fopen(path, "rb");
    if (!s->fp) return -1;
    fseek(s->fp, 0, SEEK_END);
    long sz = ftell(s->fp);
    fseek(s->fp, 0, SEEK_SET);
    s->file_size = (sz > 0) ? (uint64_t)sz : 0;

    s->raw_buf = (uint8_t *)malloc(PS_RAW_BUF_SIZE);
    s->vid_buf = (uint8_t *)malloc(PS_VID_FIFO_SIZE);
    s->aud_buf = (uint8_t *)malloc(PS_AUD_FIFO_SIZE);
    if (!s->raw_buf || !s->vid_buf || !s->aud_buf) {
        ps_stream_close(s);
        return -2;
    }

    refill_raw(s);
    if (s->raw_len < 4) {
        ps_stream_close(s);
        return -3;
    }

    s->is_ps = (s->raw_buf[0] == 0x00 && s->raw_buf[1] == 0x00 &&
                s->raw_buf[2] == 0x01 && s->raw_buf[3] == 0xBA);

    if (s->is_ps) {
        /* Pre-scan initial 256 KB to prefer AC-3 main track 0x80 over e.g. 0x83 */
        for (size_t sp = 0; sp + 14 <= s->raw_len; sp++) {
            if (s->raw_buf[sp] == 0x00 && s->raw_buf[sp + 1] == 0x00 &&
                s->raw_buf[sp + 2] == 0x01 && s->raw_buf[sp + 3] == 0xBD) {
                if ((s->raw_buf[sp + 6] & 0xC0) == 0x80) {
                    size_t sp_pay = sp + 9 + s->raw_buf[sp + 8];
                    if (sp_pay < s->raw_len &&
                        s->raw_buf[sp_pay] >= 0x80 && s->raw_buf[sp_pay] <= 0x87) {
                        if (s->raw_buf[sp_pay] < s->best_ac3_id) {
                            s->best_ac3_id = s->raw_buf[sp_pay];
                            if (s->best_ac3_id == 0x80) break;
                        }
                    }
                }
            }
        }
        /* Pre-pump initial packs so audio header & first video headers are ready */
        ps_stream_pump(s, 0);
        if (s->has_video_pts && s->has_audio_pts) {
            int64_t diff = (int64_t)s->first_audio_pts - (int64_t)s->first_video_pts;
            s->av_offset_ms = (int32_t)(diff / 90);
        }
    } else {
        s->ac3_synced = 1;
        ps_stream_pump(s, 1);
    }
    return 0;
}

void ps_stream_close(ps_stream_t *s) {
    if (s->fp) { fclose(s->fp); s->fp = NULL; }
    if (s->raw_buf) { free(s->raw_buf); s->raw_buf = NULL; }
    if (s->vid_buf) { free(s->vid_buf); s->vid_buf = NULL; }
    if (s->aud_buf) { free(s->aud_buf); s->aud_buf = NULL; }
}

/* Pumps PS packs into vid_buf & aud_buf while free space permits.
 * target_vid=1: caller needs video bytes; target_vid=0: caller needs audio bytes. */
int ps_stream_pump(ps_stream_t *s, int target_vid) {
    int pumped = 0;

    if (!s->is_ps) {
        while (s->vid_cnt < PS_VID_FIFO_SIZE - 4096u) {
            refill_raw(s);
            size_t avail = s->raw_len - s->raw_pos;
            if (avail == 0) break;
            size_t space = PS_VID_FIFO_SIZE - s->vid_cnt;
            size_t take = (avail < space) ? avail : space;
            fifo_push(s->vid_buf, PS_VID_FIFO_SIZE, &s->vid_wr, &s->vid_cnt,
                      s->raw_buf + s->raw_pos, take);
            s->raw_pos += take;
            s->video_bytes += take;
            pumped++;
        }
        return pumped;
    }

    for (;;) {
        size_t v_free = PS_VID_FIFO_SIZE - s->vid_cnt;
        size_t a_free = PS_AUD_FIFO_SIZE - s->aud_cnt;
        if (target_vid) {
            if (v_free < 16384u) break;
            if (s->audio_type != PS_AUDIO_NONE && a_free < 16384u && s->vid_cnt > 0) break;
        } else {
            if (a_free < 16384u) break;
            if (v_free < 16384u && s->aud_cnt > 0) break;
        }

        refill_raw(s);
        if (s->raw_pos + 6 > s->raw_len) break;

        const uint8_t *in = s->raw_buf;
        size_t pos = s->raw_pos;
        size_t len = s->raw_len;

        if (in[pos] == 0x00 && in[pos + 1] == 0x00 && in[pos + 2] == 0x01) {
            uint8_t sid = in[pos + 3];
            if (sid == 0xBA) {
                s->packs++;
                if (pos + 14 <= len && (in[pos + 4] & 0xC0) == 0x40) {
                    uint8_t stuff = in[pos + 13] & 0x07;
                    if (pos + 14 + stuff > len) {
                        if (s->eof) { s->raw_pos = len; break; }
                        break;
                    }
                    s->raw_pos = pos + 14 + stuff;
                } else {
                    if (pos + 12 > len) {
                        if (s->eof) { s->raw_pos = len; break; }
                        break;
                    }
                    s->raw_pos = pos + 12;
                }
                continue;
            }
            if (sid == 0xB9) {
                s->raw_pos = len;
                s->eof = 1;
                break;
            }
            if (sid >= 0xBB) {
                uint16_t plen = ((uint16_t)in[pos + 4] << 8) | in[pos + 5];
                size_t next = pos + 6 + plen;
                if (next > len) {
                    if (!s->eof && (6u + plen) <= PS_RAW_BUF_SIZE) {
                        /* Wait for next refill */
                        refill_raw(s);
                        if (s->raw_pos + 6 + plen > s->raw_len) {
                            if (s->eof) next = s->raw_len;
                            else break;
                        } else {
                            in = s->raw_buf;
                            pos = s->raw_pos;
                            len = s->raw_len;
                            next = pos + 6 + plen;
                        }
                    } else {
                        next = len;
                    }
                }

                if (sid == 0xBB || sid == 0xBC || sid == 0xBE || sid == 0xBF) {
                    s->raw_pos = next;
                    continue;
                }

                size_t payload = 0;
                int has_pts = 0;
                uint64_t pts = 0;

                if (pos + 9 <= next && (in[pos + 6] & 0xC0) == 0x80) {
                    uint8_t pts_dts = (in[pos + 7] >> 6) & 0x03;
                    uint8_t hdr_len = in[pos + 8];
                    payload = pos + 9 + hdr_len;
                    has_pts = (pts_dts >= 2 && pos + 14 <= next);
                    pts = has_pts ? st_parse_pts(in + pos + 9) : 0;
                } else if (pos + 7 <= next) {
                    size_t p = pos + 6;
                    while (p < next && in[p] == 0xFF) p++;
                    if (p < next && (in[p] & 0xC0) == 0x40) p += 2;
                    if (p < next) {
                        uint8_t m = in[p];
                        if ((m & 0xF0) == 0x20 && p + 5 <= next) {
                            has_pts = 1;
                            pts = st_parse_pts(in + p);
                            p += 5;
                        } else if ((m & 0xF0) == 0x30 && p + 10 <= next) {
                            has_pts = 1;
                            pts = st_parse_pts(in + p);
                            p += 10;
                        } else if (m == 0x0F) {
                            p += 1;
                        }
                    }
                    payload = p;
                }

                if (payload > 0 && payload < next) {
                    size_t n = next - payload;
                    if (sid >= 0xE0 && sid <= 0xEF) {
                        if (has_pts && !s->has_video_pts) {
                            s->has_video_pts = 1;
                            s->first_video_pts = pts;
                        }
                        fifo_push(s->vid_buf, PS_VID_FIFO_SIZE, &s->vid_wr, &s->vid_cnt,
                                  in + payload, n);
                        s->video_bytes += n;
                        pumped++;
                    } else if (sid >= 0xC0 && sid <= 0xDF) {
                        if (s->audio_type == PS_AUDIO_NONE) {
                            s->audio_type = PS_AUDIO_MP2;
                            s->audio_id = sid;
                        }
                        if (sid == s->audio_id) {
                            if (has_pts && !s->has_audio_pts) {
                                s->has_audio_pts = 1;
                                s->first_audio_pts = pts;
                            }
                            fifo_push(s->aud_buf, PS_AUD_FIFO_SIZE, &s->aud_wr, &s->aud_cnt,
                                      in + payload, n);
                            s->audio_bytes += n;
                            pumped++;
                        }
                    } else if (sid == 0xBD && payload + 4 <= next) {
                        uint8_t sub_id = in[payload];
                        if (sub_id >= 0x80 && sub_id <= 0x87) {
                            if (s->best_ac3_id == 0xFF || sub_id == s->best_ac3_id) {
                                if (s->audio_type == PS_AUDIO_NONE) {
                                    s->audio_type = PS_AUDIO_AC3;
                                    s->audio_id = sub_id;
                                }
                                if (sub_id == s->audio_id) {
                                    if (has_pts && !s->has_audio_pts) {
                                        s->has_audio_pts = 1;
                                        s->first_audio_pts = pts;
                                    }
                                    size_t a_off = payload + 4;
                                    if (a_off < next) {
                                        push_ac3_synced(s, in + a_off, next - a_off);
                                        pumped++;
                                    }
                                }
                            }
                        }
                    }
                }
                s->raw_pos = next;
                continue;
            }
        }
        s->raw_pos++;
    }
    return pumped;
}

int ps_stream_read_video(ps_stream_t *s, uint8_t *dst, size_t max_len) {
    if (s->vid_cnt < max_len) ps_stream_pump(s, 1);
    return (int)fifo_pop(s->vid_buf, PS_VID_FIFO_SIZE, &s->vid_rd, &s->vid_cnt, dst, max_len);
}

int ps_stream_read_audio(ps_stream_t *s, uint8_t *dst, size_t max_len) {
    if (s->aud_cnt < max_len) ps_stream_pump(s, 0);
    return (int)fifo_pop(s->aud_buf, PS_AUD_FIFO_SIZE, &s->aud_rd, &s->aud_cnt, dst, max_len);
}
