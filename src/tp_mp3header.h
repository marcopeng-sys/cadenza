/* P3: pure-C MPEG audio frame-header info, shared by TPID3 (ObjC) and the
 * host-side parser test. Bounded read, no decoding, no full-file load. */
#ifndef TP_MP3HEADER_H
#define TP_MP3HEADER_H
#include <stddef.h>
#include <stdint.h>

typedef struct {
    int sampleRate;        // Hz, e.g. 44100
    int channels;          // 1 (mono) or 2
    int bitrateKbps;       // first-frame bitrate; Xing/VBRI average when isVBR
    int isVBR;             // 0=CBR/Info, 1=Xing VBR (bytes known),
                           // 2=approximate average (bytes field missing)
    // P3-R2 BUG-03: 1 only when a whole-file average rate was derived from a
    // Xing/Info header. 0 means no reliable whole-song rate (e.g. a no-Xing
    // VBR where bitrateKbps is merely the first frame - must not be shown).
    int rateReliable;
    int layer;             // 1=L3, 2=L2, 3=L1
    int mpeg1;             // 1 = MPEG1, 0 = MPEG2/2.5
} TPMP3Header;

int TPReadMP3Header(const char *path, size_t audioStart, uint64_t fileSize, TPMP3Header *out);
size_t TPMP3AudioStart(const char *path);

#endif
