// ID3v1 / ID3v2 (2.2, 2.3, 2.4) tag and MP3 header reader.
// Written from scratch so scanning stays cheap on slow hardware: it walks the
// tag frame by frame with fseek and never reads picture data while scanning.
#import <Foundation/Foundation.h>
#include "tp_mp3header.h"

@interface TPID3Info : NSObject {
    NSString *title;
    NSString *artist;
    NSString *albumArtist;
    NSString *album;
    int trackNumber;
    int discNumber;
    int year;
    double duration;
    BOOL hasArtwork;
}
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *albumArtist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, assign) int trackNumber;
@property (nonatomic, assign) int discNumber;
@property (nonatomic, assign) int year;
@property (nonatomic, assign) double duration;
@property (nonatomic, assign) BOOL hasArtwork;

// Returns nil only if the file cannot be opened.
+ (TPID3Info *)readFileAtPath:(NSString *)path fileSize:(unsigned long long)fileSize;
// Raw image bytes (JPEG/PNG) of the front cover, or nil.
+ (NSData *)artworkDataForFileAtPath:(NSString *)path;
// Text of the first USLT (unsynchronised lyrics) frame, or nil. Read on demand, never while scanning.
+ (NSString *)lyricsForFileAtPath:(NSString *)path;
@end
