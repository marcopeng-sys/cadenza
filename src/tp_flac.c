#define DR_FLAC_IMPLEMENTATION
#define DR_FLAC_NO_OGG          /* .flac files only */
#define DR_FLAC_NO_WCHAR
#define DR_FLAC_NO_SIMD         /* no NEON/SSE paths: the armv6 slice cannot use them and the build is ARM mode only */
#include "dr_flac.h"
#include "tp_flac.h"
#include <stdlib.h>
#include <string.h>

struct TPFlac {
    drflac *dr;
    TPOpusTags tags;
    int wantPicture;
    uint8_t *pic;
    size_t picLen;
    uint32_t picType;
};

static void on_meta(void *ud, drflac_metadata *m) {
    TPFlac *f = (TPFlac *)ud;
    if (m->type == DRFLAC_METADATA_BLOCK_TYPE_VORBIS_COMMENT) {
        drflac_vorbis_comment_iterator it;
        drflac_init_vorbis_comment_iterator(&it, m->data.vorbis_comment.commentCount, m->data.vorbis_comment.pComments);
        drflac_uint32 len = 0;
        const char *c;
        while ((c = drflac_next_vorbis_comment(&it, &len)) != NULL) tp_vorbis_comment(&f->tags, (const uint8_t *)c, len);
    } else if (m->type == DRFLAC_METADATA_BLOCK_TYPE_PICTURE) {
        f->tags.hasPicture = 1;
        if (f->wantPicture && m->data.picture.pPictureData && m->data.picture.pictureDataSize > 0 &&
            (!f->pic || (m->data.picture.type == 3 && f->picType != 3))) {
            uint8_t *nd = (uint8_t *)malloc(m->data.picture.pictureDataSize);
            if (nd) {
                memcpy(nd, m->data.picture.pPictureData, m->data.picture.pictureDataSize);
                free(f->pic);
                f->pic = nd;
                f->picLen = m->data.picture.pictureDataSize;
                f->picType = m->data.picture.type;
            }
        }
    }
}

static TPFlac *open_internal(const char *path, int wantPicture) {
    TPFlac *f = (TPFlac *)calloc(1, sizeof(*f));
    if (!f) return NULL;
    f->wantPicture = wantPicture;
    f->dr = drflac_open_file_with_metadata(path, on_meta, f, NULL);
    if (!f->dr || f->dr->channels < 1 || f->dr->channels > 2 || f->dr->sampleRate < 8000) {
        tp_flac_close(f);
        return NULL;
    }
    return f;
}

TPFlac *tp_flac_open(const char *path) { return open_internal(path, 0); }

void tp_flac_close(TPFlac *f) {
    if (!f) return;
    if (f->dr) drflac_close(f->dr);
    tp_opus_tags_free(&f->tags);
    free(f->pic);
    free(f);
}

int tp_flac_channels(const TPFlac *f) { return (int)f->dr->channels; }
int tp_flac_sample_rate(const TPFlac *f) { return (int)f->dr->sampleRate; }
int tp_flac_bits_per_sample(const TPFlac *f) { return (int)f->dr->bitsPerSample; }
int64_t tp_flac_total_frames(const TPFlac *f) { return (int64_t)f->dr->totalPCMFrameCount; }
const TPOpusTags *tp_flac_tags(const TPFlac *f) { return &f->tags; }

int tp_flac_read(TPFlac *f, int16_t *dst, int maxFrames) {
    return (int)drflac_read_pcm_frames_s16(f->dr, (drflac_uint64)maxFrames, dst);
}

int tp_flac_seek(TPFlac *f, int64_t frame) {
    return drflac_seek_to_pcm_frame(f->dr, (drflac_uint64)frame) ? 1 : 0;
}

uint8_t *tp_flac_read_picture(const char *path, size_t *outLen) {
    TPFlac *f = open_internal(path, 1);
    if (!f) return NULL;
    uint8_t *p = f->pic;
    *outLen = f->picLen;
    f->pic = NULL;
    tp_flac_close(f);
    return p;
}
