/* P3-R1 BUG-03: bounded FLAC STREAMINFO reader (no decoder, no allocation).
 * FLAC file layout: "fLaC" (4) + metadata block header (4) + STREAMINFO (34).
 * Metadata block header: 1 byte (last-block flag + type), 3 bytes BE length.
 * STREAMINFO: min/max blocksize (2+2), min/max framesize (3+3), then 8 bytes:
 *   sample_rate (20 bits) | channels-1 (3) | bps-1 (5) | total_samples (36) | md5(128)
 */
#include "tp_flacinfo.h"
#include <stdio.h>
#include <string.h>

static uint32_t be32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]; }

int tp_flacinfo_read(const char *path, TPFlacInfo *out) {
    if (!out) return 0;
    memset(out, 0, sizeof(*out));
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    uint8_t h[4 + 4 + 34];
    if (fread(h, 1, sizeof(h), f) != sizeof(h)) { fclose(f); return 0; }
    fclose(f);

    if (memcmp(h, "fLaC", 4) != 0) return 0;
    uint8_t type = h[4] & 0x7F;
    uint32_t blockLen = be32(h + 5) >> 8;    /* 3-byte BE length */
    if (type != 0 || blockLen < 34) return 0; /* STREAMINFO = type 0, exactly 34 */
    const uint8_t *s = h + 8;

    /* 8 packed bytes after min/max blocksize (2+2) and min/max framesize
     * (3+3) = 10 bytes: s[10..17] */
    uint64_t packed = 0;
    for (int i = 0; i < 8; i++) packed = (packed << 8) | (uint64_t)s[10 + i];

    int sr = (int)((packed >> 44) & 0xFFFFF);        /* top 20 bits */
    int ch = (int)((packed >> 41) & 0x7) + 1;        /* 3 bits */
    int bps = (int)((packed >> 36) & 0x1F) + 1;      /* 5 bits */
    uint64_t total = packed & 0xFFFFFFFFFULL;        /* low 36 bits */

    if (sr < 8000 || sr > 192000) return 0;
    if (ch < 1 || ch > 8) return 0;
    if (bps < 4 || bps > 32) return 0;
    out->sampleRate = sr;
    out->channels = ch;
    out->bitsPerSample = bps;
    out->totalSamples = total;
    return 1;
}
