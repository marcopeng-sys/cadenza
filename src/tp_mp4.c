#include "tp_mp4.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define FOURCC(a, b, c, d) (((uint32_t)(a) << 24) | ((uint32_t)(b) << 16) | ((uint32_t)(c) << 8) | (uint32_t)(d))

static uint32_t be32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]; }
static uint64_t be64(const uint8_t *p) { return ((uint64_t)be32(p) << 32) | be32(p + 4); }

typedef struct { int64_t pos, payload, end; uint32_t type; } Box;

// Reads the box header at `pos`; a box that claims to run past `limit` is cut there (truncated files).
static int ReadBox(FILE *f, int64_t pos, int64_t limit, Box *b) {
    uint8_t h[16];
    if (pos + 8 > limit) return 0;
    if (fseeko(f, (off_t)pos, SEEK_SET) != 0 || fread(h, 1, 8, f) != 8) return 0;
    uint64_t size = be32(h);
    int64_t hl = 8;
    b->type = be32(h + 4);
    if (size == 1) {
        if (pos + 16 > limit || fread(h + 8, 1, 8, f) != 8) return 0;
        size = be64(h + 8);
        hl = 16;
    } else if (size == 0) {
        size = (uint64_t)(limit - pos);
    }
    if (size < (uint64_t)hl) return 0;
    b->pos = pos;
    b->payload = pos + hl;
    b->end = (size > (uint64_t)(limit - pos)) ? limit : pos + (int64_t)size;
    return 1;
}

static char *StrDup(const uint8_t *s, size_t n) {
    while (n && (s[n - 1] == 0 || s[n - 1] == ' ' || s[n - 1] == '\n')) n--;
    if (!n) return NULL;
    char *r = (char *)malloc(n + 1);
    if (!r) return NULL;
    memcpy(r, s, n);
    r[n] = 0;
    return r;
}

static void SetStr(char **dst, char *v) {
    if (!v) return;
    free(*dst);
    *dst = v;
}

// One ilst item: its first 'data' box carries the value.
static void ReadItem(FILE *f, const Box *item, TPMp4Info *t) {
    Box d;
    int64_t p = item->payload;
    int found = 0;
    while (ReadBox(f, p, item->end, &d)) {
        if (d.type == FOURCC('d', 'a', 't', 'a')) { found = 1; break; }
        p = d.end;
    }
    if (!found || d.end - d.payload < 8) return;
    int64_t vlen = d.end - d.payload - 8;
    if (item->type == FOURCC('c', 'o', 'v', 'r')) {
        if (vlen > 0 && !t->hasPicture) { t->hasPicture = 1; t->coverOff = d.payload + 8; t->coverLen = vlen; }
        return;
    }
    if (item->type == FOURCC(0xA9, 'l', 'y', 'r')) {
        if (vlen > 0 && !t->lyricsLen) { t->lyricsOff = d.payload + 8; t->lyricsLen = vlen; }
        return;
    }
    if (vlen <= 0 || vlen > 4096) return;
    uint8_t buf[4096];
    if (fseeko(f, (off_t)(d.payload + 8), SEEK_SET) != 0 || fread(buf, 1, (size_t)vlen, f) != (size_t)vlen) return;

    switch (item->type) {
    case FOURCC(0xA9, 'n', 'a', 'm'): SetStr(&t->title, StrDup(buf, (size_t)vlen)); break;
    case FOURCC(0xA9, 'A', 'R', 'T'): SetStr(&t->artist, StrDup(buf, (size_t)vlen)); break;
    case FOURCC('a', 'A', 'R', 'T'):  SetStr(&t->albumArtist, StrDup(buf, (size_t)vlen)); break;
    case FOURCC(0xA9, 'a', 'l', 'b'): SetStr(&t->album, StrDup(buf, (size_t)vlen)); break;
    case FOURCC(0xA9, 'd', 'a', 'y'):
        if (vlen >= 4 && buf[0] >= '0' && buf[0] <= '9')
            t->year = (buf[0] - '0') * 1000 + (buf[1] - '0') * 100 + (buf[2] - '0') * 10 + (buf[3] - '0');
        break;
    case FOURCC('t', 'r', 'k', 'n'):
        if (vlen >= 4) t->track = (buf[2] << 8) | buf[3];
        break;
    case FOURCC('d', 'i', 's', 'k'):
        if (vlen >= 4) t->disc = (buf[2] << 8) | buf[3];
        break;
    default: break;
    }
}

static void ReadIlst(FILE *f, const Box *ilst, TPMp4Info *t) {
    Box it;
    int64_t p = ilst->payload;
    int n = 0;
    while (n++ < 400 && ReadBox(f, p, ilst->end, &it)) {
        ReadItem(f, &it, t);
        p = it.end;
    }
}

// 'meta' is a full box (4 version/flags bytes) in iTunes files and a plain box in old QuickTime ones: tell them apart by
// where its first child ('hdlr') starts.
static void ReadMeta(FILE *f, const Box *meta, TPMp4Info *t) {
    uint8_t h[12];
    int64_t start = meta->payload;
    if (meta->end - start < 12 || fseeko(f, (off_t)start, SEEK_SET) != 0 || fread(h, 1, 12, f) != 12) return;
    if (be32(h + 4) != FOURCC('h', 'd', 'l', 'r')) start += 4;
    Box c;
    int64_t p = start;
    while (ReadBox(f, p, meta->end, &c)) {
        if (c.type == FOURCC('i', 'l', 's', 't')) ReadIlst(f, &c, t);
        p = c.end;
    }
}

static void ReadMvhd(FILE *f, const Box *b, TPMp4Info *t) {
    uint8_t h[32];
    if (fseeko(f, (off_t)b->payload, SEEK_SET) != 0) return;
    size_t want = (size_t)(b->end - b->payload);
    if (want > sizeof(h)) want = sizeof(h);
    if (fread(h, 1, want, f) != want || want < 20) return;
    uint32_t scale;
    uint64_t dur;
    if (h[0] == 1) {
        if (want < 32) return;
        scale = be32(h + 20);
        dur = be64(h + 24);
    } else {
        scale = be32(h + 12);
        dur = be32(h + 16);
    }
    if (scale) t->duration = (double)dur / (double)scale;
}

// P3: read the first audio sample entry (mp4a/alac) under stbl/stsd.
// AudioSampleEntry layout after the 8-byte box header: 6 reserved + 2 dri +
// 8 reserved + 2 channels + 2 sampleSize + 2 pre_defined + 2 reserved +
// 4 sampleRate (16.16 fixed point). Bounded read; no decoding.
static void ReadStsd(FILE *f, const Box *stsd, TPMp4Info *t) {
    uint8_t h[8 + 8 + 28];
    if (fseeko(f, (off_t)stsd->payload, SEEK_SET) != 0) return;
    if (fread(h, 1, 8 + 8, f) != 8 + 8) return;   // version/flags + entry_count
    Box e;
    int64_t p = stsd->payload + 8;
    while (ReadBox(f, p, stsd->end, &e)) {
        int codec = 0;
        if (e.type == FOURCC('m', 'p', '4', 'a')) codec = 1;
        else if (e.type == FOURCC('a', 'l', 'a', 'c')) codec = 2;
        if (codec) {
            int64_t q = e.payload + 8;   // 6 reserved + 2 data_reference_index
            if (fseeko(f, (off_t)q, SEEK_SET) != 0) break;
            if (fread(h, 1, 20, f) != 20) break;
            // h[0..7] reserved, h[8..9] channels, h[10..11] sample size,
            // h[12..13] pre_defined, h[14..15] reserved, h[16..19] sample rate.
            int ch = (h[8] << 8) | h[9];
            uint32_t sr = be32(h + 16) >> 16;
            if (ch >= 1 && ch <= 8) t->channels = ch;
            if (sr >= 8000 && sr <= 192000) t->sampleRate = (int)sr;
            t->audioCodec = codec;

            // BUG-04: parse child boxes for the real codec configuration.
            // For ALAC, the generic sampleSize is NOT reliable: use the
            // sampleSize byte in the ALAC magic cookie (offset 4).
            // For AAC, read esds ObjectTypeIndication to identify the profile.
            int64_t cp = e.payload + 28;   // 8 sample-entry hdr + 8 reserved/dri + 12 audio fields
            Box c;
            while (cp + 8 <= e.end && ReadBox(f, cp, e.end, &c)) {
                if (codec == 2 && c.type == FOURCC('a', 'l', 'a', 'c')) {
                    /* Inner alac config box is a FullBox: 4-byte version/flags
                     * followed by the fixed 24-byte ALACSpecificConfig
                     * (verified locally against ffmpeg 16-bit/24-bit samples
                     * via tests/inspect_alac.py, box-hierarchy walk):
                     *   frameLength u32BE @0, compatibleVersion u8 @4,
                     *   bitDepth u8 @5, pb @6, mb @7, kb @8, numChannels u8 @9,
                     *   avgBitRate u32BE @16, sampleRate u32BE @20.
                     * This is the standard structure - NO byte scanning. */
                    uint8_t cookie[4 + 24];
                    size_t want = (size_t)(c.end - c.payload);
                    if (want > sizeof(cookie)) want = sizeof(cookie);
                    if (want >= 4 + 24 &&
                        fseeko(f, (off_t)c.payload, SEEK_SET) == 0 &&
                        fread(cookie, 1, want, f) == want) {
                        const uint8_t *cfg = cookie + 4;   /* skip version/flags */
                        int bitDepth = cfg[5];
                        int numCh = cfg[9];
                        uint32_t sr = be32(cfg + 20);
                        if (bitDepth >= 4 && bitDepth <= 32) t->bitsPerSample = bitDepth;
                        if (numCh >= 1 && numCh <= 8) t->channels = numCh;
                        if (sr >= 8000 && sr <= 192000) t->sampleRate = (int)sr;
                        t->aacProfile = 4;                 /* ALAC confirmed by config */
                    }
                    break;
                }
                if (codec == 1 && c.type == FOURCC('e', 's', 'd', 's')) {
                    uint8_t esds[64];
                    size_t want = (size_t)(c.end - c.payload);
                    if (want > sizeof(esds)) want = sizeof(esds);
                    if (fseeko(f, (off_t)c.payload, SEEK_SET) == 0 && fread(esds, 1, want, f) == want) {
                        /* P3-R2 BUG-04: structured MPEG-4 descriptor walk.
                         * esds payload = 4-byte FullBox version/flags, then
                         * ES_Descriptor(0x03) -> DecoderConfigDescriptor(0x04).
                         * The OTI is the FIRST byte of the 0x04 descriptor
                         * payload. Never scan arbitrary bytes (a size byte
                         * could equal 0x40 and be misread as AAC-LC). */
                        uint8_t oti = 0;
                        /* Walk descriptors: read tag + expanded size, return
                         * payload start/size. Uses stdint only. */
                        /* top level: ES_Descriptor (0x03) */
                        size_t p = 4;   /* skip FullBox version/flags */
                        size_t esStart = 0, esEnd = 0;
                        while (p + 2 <= want) {
                            uint8_t tag = esds[p++];
                            size_t sz = 0; int nb = 0; uint8_t sb;
                            do { if (p >= want || nb >= 4) { sz = 0; break; }
                                 sb = esds[p++]; nb++; sz = (sz << 7) | (sb & 0x7F); } while (sb & 0x80);
                            if (sz == 0 || p + sz > want) break;
                            if (tag == 0x03) { esStart = p; esEnd = p + sz; break; }
                            p += sz;
                        }
                        /* inside ES_Descriptor: ES_ID(2) + flags(1), then
                         * DecoderConfigDescriptor (0x04) */
                        if (esStart && esEnd >= esStart + 3) {
                            p = esStart + 3;
                            while (p + 2 <= esEnd) {
                                uint8_t tag = esds[p++];
                                size_t sz = 0; int nb = 0; uint8_t sb;
                                do { if (p >= esEnd || nb >= 4) { sz = 0; break; }
                                     sb = esds[p++]; nb++; sz = (sz << 7) | (sb & 0x7F); } while (sb & 0x80);
                                if (sz == 0 || p + sz > esEnd) break;
                                if (tag == 0x04) { oti = esds[p]; break; }  /* OTI = first payload byte */
                                p += sz;
                            }
                        }
                        if (oti == 0x40 || oti == 0x69) t->aacProfile = 1;      /* AAC-LC */
                        else if (oti == 0x66) t->aacProfile = 2;                 /* HE-AAC */
                        else if (oti == 0x67 || oti == 0x68) t->aacProfile = 3;  /* HE-AACv2 */
                        /* otherwise leave profile unknown -> display generic AAC */
                    }
                    break;
                }
                cp = c.end;
            }
            // ALAC without a readable cookie: do NOT trust generic sampleSize.
            if (codec == 2 && t->aacProfile != 4) t->bitsPerSample = 0;
            break;
        }
        p = e.end;
    }
}

static void ReadMinf(FILE *f, const Box *minf, TPMp4Info *t) {
    Box c;
    int64_t p = minf->payload;
    while (ReadBox(f, p, minf->end, &c)) {
        if (c.type == FOURCC('s', 't', 'b', 'l')) {
            Box s;
            int64_t q = c.payload;
            while (ReadBox(f, q, c.end, &s)) {
                if (s.type == FOURCC('s', 't', 's', 'd')) { ReadStsd(f, &s, t); break; }
                q = s.end;
            }
            break;
        }
        p = c.end;
    }
}

static void ReadMdia(FILE *f, const Box *mdia, TPMp4Info *t) {
    Box c;
    int64_t p = mdia->payload;
    while (ReadBox(f, p, mdia->end, &c)) {
        if (c.type == FOURCC('m', 'i', 'n', 'f')) { ReadMinf(f, &c, t); break; }
        p = c.end;
    }
}

static void ReadTrak(FILE *f, const Box *trak, TPMp4Info *t) {
    if (t->audioCodec) return;   // first track is usually video; keep looking for audio
    Box c;
    int64_t p = trak->payload;
    while (ReadBox(f, p, trak->end, &c)) {
        if (c.type == FOURCC('m', 'd', 'i', 'a')) { ReadMdia(f, &c, t); break; }
        p = c.end;
    }
}

static void ReadMoov(FILE *f, const Box *moov, TPMp4Info *t) {
    Box c;
    int64_t p = moov->payload;
    while (ReadBox(f, p, moov->end, &c)) {
        if (c.type == FOURCC('m', 'v', 'h', 'd')) {
            ReadMvhd(f, &c, t);
        } else if (c.type == FOURCC('t', 'r', 'a', 'k')) {
            ReadTrak(f, &c, t);
        } else if (c.type == FOURCC('u', 'd', 't', 'a')) {
            Box u;
            int64_t q = c.payload;
            while (ReadBox(f, q, c.end, &u)) {
                if (u.type == FOURCC('m', 'e', 't', 'a')) ReadMeta(f, &u, t);
                q = u.end;
            }
        } else if (c.type == FOURCC('m', 'e', 't', 'a')) {
            ReadMeta(f, &c, t);
        }
        p = c.end;
    }
}

int tp_mp4_read(const char *path, TPMp4Info *t) {
    memset(t, 0, sizeof(*t));
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    if (fseeko(f, 0, SEEK_END) != 0) { fclose(f); return 0; }
    int64_t size = (int64_t)ftello(f);
    Box b;
    int64_t p = 0;
    int ok = 0, n = 0;
    while (n++ < 64 && ReadBox(f, p, size, &b)) {
        if (n == 1 && b.type != FOURCC('f', 't', 'y', 'p') && b.type != FOURCC('m', 'o', 'o', 'v')) break;
        if (b.type == FOURCC('m', 'o', 'o', 'v')) {
            ReadMoov(f, &b, t);
            ok = 1;
            break;
        }
        p = b.end;
    }
    fclose(f);
    if (!ok) tp_mp4_free(t);
    return ok;
}

void tp_mp4_free(TPMp4Info *t) {
    free(t->title); free(t->artist); free(t->albumArtist); free(t->album);
    memset(t, 0, sizeof(*t));
}

uint8_t *tp_mp4_read_cover(const char *path, size_t *len) {
    TPMp4Info t;
    if (!tp_mp4_read(path, &t)) return NULL;
    int64_t off = t.coverOff, n = t.coverLen;
    int has = t.hasPicture;
    tp_mp4_free(&t);
    if (!has || n <= 0 || n > 32 * 1024 * 1024) return NULL;
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    uint8_t *buf = (uint8_t *)malloc((size_t)n);
    if (buf && (fseeko(f, (off_t)off, SEEK_SET) != 0 || fread(buf, 1, (size_t)n, f) != (size_t)n)) {
        free(buf);
        buf = NULL;
    }
    fclose(f);
    if (buf) *len = (size_t)n;
    return buf;
}

char *tp_mp4_read_lyrics(const char *path) {
    TPMp4Info t;
    if (!tp_mp4_read(path, &t)) return NULL;
    int64_t off = t.lyricsOff, n = t.lyricsLen;
    tp_mp4_free(&t);
    if (n <= 0 || n > 256 * 1024) return NULL;
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    char *buf = (char *)malloc((size_t)n + 1);
    if (buf && (fseeko(f, (off_t)off, SEEK_SET) != 0 || fread(buf, 1, (size_t)n, f) != (size_t)n)) {
        free(buf);
        buf = NULL;
    }
    fclose(f);
    if (buf) buf[n] = 0;
    return buf;
}
