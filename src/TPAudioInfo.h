// P3: on-demand audio source technical information for the Now Playing view.
// Reads only bounded file headers (never decodes, never reads the whole file),
// returns a single display string, or nil when no reliable parameter exists.
// No caching into TPTrack, no timers, no threads: callers invoke on track change.
#import <Foundation/Foundation.h>

@interface TPAudioInfo : NSObject
// Display text such as "FLAC · 44.1 kHz · 16-bit · 2ch" or
// "MP3 · 320 kbps · 44.1 kHz". nil when the format is unknown or the file
// cannot be read; callers simply hide the label in that case.
+ (NSString *)infoForPath:(NSString *)path fileSize:(unsigned long long)fileSize;
@end
