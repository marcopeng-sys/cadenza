// P3: bounded-header audio source information. All parsing here reuses the
// existing light C readers (dr_flac via tp_flac, the MP3 frame walk in
// TPID3, tp_mp4, tp_opusfile). No second decoder instance, no full-file read,
// no cover/lyrics loading, no persistent per-track fields.
#import "TPAudioInfo.h"
#import "TPTags.h"
#import "TPID3.h"
#import "tp_flac.h"
#import "tp_flacinfo.h"
#import "tp_opusfile.h"
#import "tp_opusinfo.h"
#import "tp_mp4.h"
#include <sys/stat.h>

// Exact kHz rendering: never truncate 22.05 or 11.025 kHz to an integer.
// Uses integer arithmetic (no float) and trims trailing zeros.
static NSString *kHz(int hz) {
    if (hz <= 0) return nil;
    int whole = hz / 1000, frac = hz % 1000;
    if (frac == 0) return [NSString stringWithFormat:@"%d kHz", whole];
    if (frac % 100 == 0) return [NSString stringWithFormat:@"%d.%d kHz", whole, frac / 100];        // 44100 -> 44.1
    if (frac % 10 == 0) return [NSString stringWithFormat:@"%d.%02d kHz", whole, frac / 10];        // 22050 -> 22.05
    return [NSString stringWithFormat:@"%d.%03d kHz", whole, frac];                                   // 11025 -> 11.025
}

static NSString *join(NSArray *parts) {
    NSMutableString *s = [NSMutableString string];
    for (NSString *p in parts) {
        if (![p length]) continue;
        if ([s length]) [s appendString:@" · "];
        [s appendString:p];
    }
    return [s length] ? s : nil;
}

@implementation TPAudioInfo

+ (NSString *)infoForPath:(NSString *)path fileSize:(unsigned long long)fileSize {
    if (![path length]) return nil;
    const char *cpath = [path fileSystemRepresentation];

    // FLAC: BUG-03 - direct STREAMINFO read. No decoder init, no tag parse,
    // no large buffer. Only 42 bytes are read from the file header.
    if (TPPathIsFlac(path)) {
        TPFlacInfo fi;
        if (!tp_flacinfo_read(cpath, &fi)) return nil;
        NSMutableArray *parts = [NSMutableArray arrayWithObject:@"FLAC"];
        NSString *k = kHz(fi.sampleRate); if (k) [parts addObject:k];
        if (fi.bitsPerSample > 0) [parts addObject:[NSString stringWithFormat:@"%d-bit", fi.bitsPerSample]];
        if (fi.channels > 0) [parts addObject:[NSString stringWithFormat:@"%dch", fi.channels]];
        // File-size/duration rate includes container+tag overhead: mark as an
        // approximate average, never present it as the compressed stream rate.
        if (fileSize > 0 && fi.sampleRate > 0 && fi.totalSamples > 0) {
            double dur = (double)fi.totalSamples / (double)fi.sampleRate;
            if (dur > 0) {
                int kbps = (int)(((double)fileSize * 8.0 / dur) / 1000.0 + 0.5);
                if (kbps > 0) [parts addObject:[NSString stringWithFormat:@"~%d kbps", kbps]];
            }
        }
        return join(parts);
    }

    // MP3: reuse the frame-header walk in TPID3 (bounded, ID3v2 skipped).
    NSString *ext = [[path pathExtension] lowercaseString];
    if ([ext isEqualToString:@"mp3"] || [ext isEqualToString:@"mpeg"]) {
        size_t start = TPMP3AudioStart(cpath);
        TPMP3Header h;
        if (!TPReadMP3Header(cpath, start, fileSize, &h)) return nil;
        NSMutableArray *parts = [NSMutableArray arrayWithObject:@"MP3"];
        // P3-R2 BUG-03: only show a whole-song rate when it was derived from
        // a Xing/Info header. A no-Xing VBR's first-frame bitrate is NOT the
        // song average - omit the field rather than show a wrong value.
        if (h.rateReliable && h.bitrateKbps > 0) {
            NSString *rate = h.isVBR
                ? [NSString stringWithFormat:@"~%d kbps", h.bitrateKbps]
                : [NSString stringWithFormat:@"%d kbps", h.bitrateKbps];
            [parts addObject:rate];
        }
        NSString *k = kHz(h.sampleRate); if (k) [parts addObject:k];
        if (h.channels > 0) [parts addObject:[NSString stringWithFormat:@"%dch", h.channels]];
        return join(parts);
    }

    // Opus: BUG-04 - lightweight OpusHead read (no full-file scan for duration).
    // Only the channel count is shown: the 48 kHz decoder clock and the
    // OpusHead input-rate hint are NOT reliable original recording rates.
    if (TPPathIsOpus(path)) {
        TPOpusInfo oi;
        if (!tp_opusinfo_read(cpath, &oi)) return nil;
        NSMutableArray *parts = [NSMutableArray arrayWithObject:@"Opus"];
        if (oi.channels > 0) [parts addObject:[NSString stringWithFormat:@"%dch", oi.channels]];
        return join(parts);
    }

    // M4A / M4B: distinguish AAC (mp4a) from Apple Lossless (alac) by the
    // audio sample entry, not the container extension.
    if (TPPathIsMp4(path)) {
        TPMp4Info m;
        if (!tp_mp4_read(cpath, &m)) return nil;
        NSString *codec = nil;
        // BUG-04: only name a profile the codec config actually confirmed;
        // never infer AAC from the mp4a entry alone.
        if (m.aacProfile == 1) codec = @"AAC-LC";
        else if (m.aacProfile == 2) codec = @"HE-AAC";
        else if (m.aacProfile == 3) codec = @"HE-AACv2";
        else if (m.aacProfile == 4) codec = @"ALAC";
        // Capture scalars before freeing the struct's malloc'd strings.
        int sr = m.sampleRate, bits = m.bitsPerSample, ch = m.channels;
        tp_mp4_free(&m);
        if (!codec) return nil;
        NSMutableArray *parts = [NSMutableArray arrayWithObject:codec];
        NSString *k = kHz(sr); if (k) [parts addObject:k];
        // ALAC bit depth only from the verified magic cookie (0 otherwise).
        if ([codec isEqualToString:@"ALAC"] && bits > 0)
            [parts addObject:[NSString stringWithFormat:@"%d-bit", bits]];
        if (ch > 0) [parts addObject:[NSString stringWithFormat:@"%dch", ch]];
        return join(parts);
    }

    return nil;
}
@end
