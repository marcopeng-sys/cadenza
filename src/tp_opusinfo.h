/* P3-R1 BUG-04: pure-C Ogg Opus head reader. Reads only the first Ogg page
 * enough to obtain OpusHead: version, channel count, pre-skip, input sample
 * rate hint. No full-file scan, no tag parsing, no decoder. */
#ifndef TP_OPUSINFO_H
#define TP_OPUSINFO_H
#include <stdint.h>

typedef struct {
    int channels;            /* 1..8, 0 if unknown */
    int inputSampleRateHint; /* OpusHead original input rate hint, 0 if unknown */
    int preSkip;             /* samples at 48k */
} TPOpusInfo;

/* Returns 1 on a valid OpusHead, 0 otherwise. */
int tp_opusinfo_read(const char *path, TPOpusInfo *out);

#endif
