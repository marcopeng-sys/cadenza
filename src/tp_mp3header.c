/* P3-R1: self-contained pure-C MPEG Layer III frame-header reader.
 * Bounded read, no decode. BUG-01: correct Xing/Info VBR average bitrate.
 * BUG-02: strict Layer III validation + consecutive-frame check.
 * The original duration reader in TPID3.m is untouched (release behaviour). */
#include "tp_mp3header.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint32_t be32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]; }

/* MPEG1 Layer III bitrates (kbps) by bitrate index; index 0/15 invalid. */
static const int kBitsL3[16] = {0,32,40,48,56,64,80,96,112,128,160,192,224,256,320,0};
/* MPEG2/2.5 Layer III bitrates (kbps). */
static const int kBitsL3V2[16] = {0,8,16,24,32,40,48,56,64,80,96,112,128,144,160,0};
static const int kSr1[3] = {44100,48000,32000};   /* MPEG1 */
/* MPEG2 = half, MPEG2.5 = quarter */

typedef struct { int major, flags; uint64_t tagEnd; } TagH;
static int read_tag_header(FILE *f, TagH *h) {
    uint8_t b[10];
    fseek(f, 0, SEEK_SET);
    if (fread(b, 1, 10, f) != 10) return 0;
    if (memcmp(b, "ID3", 3) != 0) return 0;
    if (b[3] < 2 || b[3] > 4) return 0;
    h->major = b[3]; h->flags = b[5];
    h->tagEnd = 10 + (((uint32_t)(b[6]&0x7F)<<21)|((uint32_t)(b[7]&0x7F)<<14)|
                      ((uint32_t)(b[8]&0x7F)<<7)|(b[9]&0x7F));
    return 1;
}

size_t TPMP3AudioStart(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    TagH h; size_t start = 0;
    if (read_tag_header(f, &h)) {
        start = (size_t)h.tagEnd;
        /* ID3v2.4 footer flag (0x10) adds 10 bytes */
        if (h.major == 4 && (h.flags & 0x10)) start += 10;
    }
    fclose(f);
    return start;
}

/* Parse one candidate Layer III header at buf[i]. Returns frame length in
 * bytes (>0) and fills params, or 0 if the header is not a valid Layer III
 * frame. Strict: version, layer, sample rate, bitrate index, frame length. */
static int parse_l3_frame(const uint8_t *buf, size_t n, size_t i,
                          int *sr, int *spf, int *kbps, int *ch, int *mpeg1,
                          int *crc, int *side, size_t *frameLen) {
    if (i + 4 > n) return 0;
    if (buf[i] != 0xFF || (buf[i+1] & 0xE0) != 0xE0) return 0;  /* 11 sync bits */
    int ver = (buf[i+1] >> 3) & 3;      /* 0=MPEG2.5, 1=reserved, 2=MPEG2, 3=MPEG1 */
    int layer = (buf[i+1] >> 1) & 3;    /* 1=Layer III, 2=II, 3=I, 0=reserved */
    int protection = buf[i+1] & 1;      /* 0 = CRC present */
    int bri = (buf[i+2] >> 4) & 15;
    int sri = (buf[i+2] >> 2) & 3;      /* 3 = reserved */
    int padding = (buf[i+2] >> 1) & 1;
    int mode = (buf[i+3] >> 6) & 3;     /* 3 = mono */
    if (ver == 1 || layer != 1 || sri == 3 || bri == 0 || bri == 15) return 0;

    int m1 = (ver == 3);
    int sampleRate = kSr1[sri] >> (m1 ? 0 : (ver == 2 ? 1 : 2));
    if (sampleRate < 8000) return 0;
    int samplesPerFrame = m1 ? 1152 : 576;
    int bitrate = m1 ? kBitsL3[bri] : kBitsL3V2[bri];
    if (bitrate <= 0) return 0;
    /* Layer III frame length: floor(spf/8 * bitrate*1000 / sr) + padding */
    size_t flen = (size_t)((double)samplesPerFrame / 8.0 * (double)bitrate * 1000.0 / (double)sampleRate);
    flen += (size_t)padding;
    if (flen < 24 || flen > 4096) return 0;   /* sane Layer III frame bounds */

    int crcPresent = protection ? 0 : 1;
    int sideInfo = m1 ? (mode == 3 ? 17 : 32) : (mode == 3 ? 9 : 17);
    *sr = sampleRate; *spf = samplesPerFrame; *kbps = bitrate;
    *ch = (mode == 3) ? 1 : 2; *mpeg1 = m1; *crc = crcPresent;
    *side = sideInfo; *frameLen = flen;
    return 1;
}

/* Check that a second valid Layer III frame follows at i+frameLen. */
static int has_next_frame(const uint8_t *buf, size_t n, size_t at) {
    int sr,spf,kbps,ch,m1,crc,side; size_t fl;
    if (at + 4 > n) return 0;
    if (!parse_l3_frame(buf, n, at, &sr,&spf,&kbps,&ch,&m1,&crc,&side,&fl)) return 0;
    return 1;
}

int TPReadMP3Header(const char *path, size_t audioStart, uint64_t fileSize, TPMP3Header *out) {
    if (!out) return 0;
    memset(out, 0, sizeof(*out));
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    uint8_t buf[8192];
    if (audioStart > fileSize || fseek(f, (long)audioStart, SEEK_SET) != 0) { fclose(f); return 0; }
    size_t n = fread(buf, 1, sizeof(buf), f);
    fclose(f);
    if (n < 8 || audioStart >= fileSize) return 0;
    uint64_t audioBytesAvail = fileSize - audioStart;

    for (size_t i = 0; i + 4 < n; i++) {
        int sr,spf,kbps,ch,m1,crc,side; size_t fl;
        if (!parse_l3_frame(buf, n, i, &sr,&spf,&kbps,&ch,&m1,&crc,&side,&fl)) continue;
        /* BUG-02: require a second consecutive valid frame. */
        if (!has_next_frame(buf, n, i + fl)) continue;
        /* Reject a frame that claims more bytes than the file holds. */
        if ((uint64_t)fl > audioBytesAvail) continue;

        out->sampleRate = sr; out->channels = ch;
        out->bitrateKbps = kbps; out->layer = 1; out->mpeg1 = m1;

        /* Xing/Info lives after the side info (after optional 2-byte CRC). */
        size_t xo = i + 4 + (crc ? 2 : 0) + side;
        if (xo + 16 <= n && (!memcmp(buf + xo, "Xing", 4) || !memcmp(buf + xo, "Info", 4))) {
            int isXing = !memcmp(buf + xo, "Xing", 4);
            uint32_t flags = be32(buf + xo + 4);
            size_t q = xo + 8;
            uint32_t frames = 0, streamBytes = 0;
            if (flags & 0x1) {                       /* frames field present */
                if (q + 4 > n) return 0;
                frames = be32(buf + q); q += 4;
            }
            if (flags & 0x2) {                       /* bytes field present */
                if (q + 4 > n) return 0;
                streamBytes = be32(buf + q);
            }
            if (frames > 0 && sr > 0) {
                double duration = (double)frames * (double)spf / (double)sr;
                if (duration > 0 && duration < 100000.0) {
                    double bytes = (double)streamBytes;
                    if (bytes <= 0) {
                        /* BUG-01: no reliable byte count -> bounded estimate
                         * from remaining audio data; mark as approximate. */
                        bytes = (double)audioBytesAvail;
                        out->isVBR = isXing ? 2 : 0;   /* 2 = approximate */
                    } else {
                        out->isVBR = isXing ? 1 : 0;   /* Info is not VBR */
                    }
                    if (bytes > 0 && bytes <= (double)audioBytesAvail * 1.5 + 4096) {
                        double avg = bytes * 8.0 / duration / 1000.0;
                        if (avg > 0 && avg <= 320.0 * 1.5) {
                            out->bitrateKbps = (int)(avg + 0.5);
                            out->rateReliable = 1;   /* derived from frames+bytes, whole song */
                            if (!out->isVBR) out->isVBR = 0;   /* Info uses avg=CBR, not VBR */
                        }
                    }
                }
            }
        }
        return 1;
    }
    return 0;
}
