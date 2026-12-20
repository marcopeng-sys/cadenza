/* P3-R1 BUG-04: bounded OpusHead reader (Ogg page -> OpusHead packet).
 * Ogg page header: "OggS"(4) + version(1) + header_type(1) + granule(8) +
 * serial(4) + seqno(4) + checksum(4) + page_segments(1) + segment table.
 * First packet payload begins after the segment table: "OpusHead"(8) +
 * version(1) + channels(1) + preskip(2 LE) + input rate(4 LE, hint).
 * Reads at most 512 bytes; never scans the file. */
#include "tp_opusinfo.h"
#include <stdio.h>
#include <string.h>

static uint32_t le32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1]<<8) | ((uint32_t)p[2]<<16) | ((uint32_t)p[3]<<24); }
static uint16_t le16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1]<<8)); }

int tp_opusinfo_read(const char *path, TPOpusInfo *out) {
    if (!out) return 0;
    memset(out, 0, sizeof(*out));
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    uint8_t b[512];
    size_t n = fread(b, 1, sizeof(b), f);
    fclose(f);
    if (n < 4 || memcmp(b, "OggS", 4) != 0) return 0;
    if (n < 27) return 0;
    int segs = b[26];
    size_t table = 27 + (size_t)segs;
    if (table + 8 + 4 > n) return 0;
    const uint8_t *oh = b + table;
    if (memcmp(oh, "OpusHead", 8) != 0) return 0;
    if (oh[8] != 1) return 0;              /* version must be 1 */
    int ch = oh[9];
    if (ch < 1 || ch > 8) return 0;
    out->channels = ch;
    out->preSkip = le16(oh + 10);
    out->inputSampleRateHint = (int)le32(oh + 12);
    return 1;
}
