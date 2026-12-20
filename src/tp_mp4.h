/* Minimal MP4 / M4A (ISO base media) metadata reader: duration, iTunes-style tags (moov/udta/meta/ilst) and the
 * position of the cover picture. Plain C so it can be tested on the host. Decoding (AAC, ALAC) is left to the OS. */
#ifndef TP_MP4_H
#define TP_MP4_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    char *title, *artist, *albumArtist, *album;
    int track, disc, year;
    int hasPicture;
    double duration;                /* seconds, 0 if unknown */
    int audioCodec;                 /* 1 = AAC (mp4a), 2 = Apple Lossless (alac), 0 unknown */
    int sampleRate;                 /* Hz from the audio sample entry, 0 if unknown */
    int channels;                   /* channelcount from the audio sample entry, 0 if unknown */
    int bitsPerSample;              /* sample size, 0 if unknown */
    int aacProfile;                 /* 0 unknown, 1=AAC-LC, 2=HE-AAC, 3=HE-AACv2, 4=ALAC */
    int64_t coverOff, coverLen;     /* where the picture bytes are in the file */
    int64_t lyricsOff, lyricsLen;   /* the (c)lyr text; read on demand with tp_mp4_read_lyrics, never while scanning */
} TPMp4Info;

/* Returns 1 if the file is an MP4 with a moov box (tags may all be empty), 0 otherwise. Free with tp_mp4_free. */
int tp_mp4_read(const char *path, TPMp4Info *out);
void tp_mp4_free(TPMp4Info *t);

/* The embedded lyrics (UTF-8, NUL terminated, up to 256 KB) as a malloc'd string, or NULL. */
char *tp_mp4_read_lyrics(const char *path);

/* The embedded cover (JPEG / PNG bytes) as a malloc'd buffer, or NULL. */
uint8_t *tp_mp4_read_cover(const char *path, size_t *len);

#endif
