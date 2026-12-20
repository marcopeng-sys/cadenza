/* P3-R1 BUG-03: pure-C FLAC STREAMINFO reader. Reads only the file header +
 * the 34-byte STREAMINFO block. No decoder init, no tag parsing, no big
 * buffer, no cover/lyrics. Host-testable; ARMv6-safe. */
#ifndef TP_FLACINFO_H
#define TP_FLACINFO_H
#include <stdint.h>

typedef struct {
    int sampleRate;          /* Hz, 0 if unknown */
    int channels;            /* 1..8, 0 if unknown */
    int bitsPerSample;       /* 4..32, 0 if unknown */
    uint64_t totalSamples;   /* 0 if unknown */
} TPFlacInfo;

/* Returns 1 on a valid FLAC header + STREAMINFO, 0 otherwise. */
int tp_flacinfo_read(const char *path, TPFlacInfo *out);

#endif
