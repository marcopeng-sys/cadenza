/* FLAC reader: thin wrapper around dr_flac (third_party/dr_flac, public domain). Plain C so it can be tested on the
 * host. Output is always interleaved 16-bit (dr_flac shifts deeper samples down). Mono and stereo only. */
#ifndef TP_FLAC_H
#define TP_FLAC_H

#include <stdint.h>
#include <stddef.h>
#include "tp_opusfile.h"        /* TPOpusTags: the Vorbis-comment tag set is shared */

typedef struct TPFlac TPFlac;

/* Opens the file and reads its metadata (tags; embedded pictures are only flagged). NULL if it is not a FLAC file we
 * can play. */
TPFlac *tp_flac_open(const char *path);
void tp_flac_close(TPFlac *f);

int tp_flac_channels(const TPFlac *f);
int tp_flac_sample_rate(const TPFlac *f);
int tp_flac_bits_per_sample(const TPFlac *f);   /* from STREAMINFO, 0 if unknown */
int64_t tp_flac_total_frames(const TPFlac *f);          /* 0 if the header does not say */
const TPOpusTags *tp_flac_tags(const TPFlac *f);

/* Decodes up to maxFrames interleaved frames; returns the number decoded, 0 at the end. */
int tp_flac_read(TPFlac *f, int16_t *dst, int maxFrames);
/* Returns 1 on success. */
int tp_flac_seek(TPFlac *f, int64_t frame);

/* Cover art (prefers the front cover). malloc'd, caller frees. NULL if none. */
uint8_t *tp_flac_read_picture(const char *path, size_t *outLen);

#endif
