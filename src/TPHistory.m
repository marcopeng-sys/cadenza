#import "TPHistory.h"
#import "TPBuildConfig.h"
#import <UIKit/UIKit.h>
#import "TPPlayer.h"
#import "TPModels.h"

static NSString *const kCountsKey = @"TPPlayCounts";
static NSString *const kRecentKey = @"TPRecentAlbums";
static const int kMaxRecent = 30;
#if TP_IS_TEST_BUILD
static NSString *const kRecentTracksKey = @"TPCadenzaRecentTrackEventsV1";
NSString *const TPRecentTracksDidChangeNotification = @"TPRecentTracksDidChangeNotification";
static const NSUInteger kMaxRecentTracks = 100;
#endif

static NSString *TPTrackPlaysPath(void) {
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES);
    NSString *base = [dirs count] ? [dirs objectAtIndex:0] : NSTemporaryDirectory();
    NSString *d = [base stringByAppendingPathComponent:@TP_SUPPORT_DIR];
    [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:NULL];
    return [d stringByAppendingPathComponent:@"trackplays.plist"];
}

@implementation TPHistory

+ (TPHistory *)shared {
    static TPHistory *h = nil;
    if (!h) h = [[TPHistory alloc] init];
    return h;
}

- (id)init {
    if ((self = [super init])) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSDictionary *c = [ud dictionaryForKey:kCountsKey];
        NSArray *r = [ud arrayForKey:kRecentKey];
        counts = c ? [c mutableCopy] : [[NSMutableDictionary alloc] init];
        recent = r ? [r mutableCopy] : [[NSMutableArray alloc] init];
        NSDictionary *tp = [NSDictionary dictionaryWithContentsOfFile:TPTrackPlaysPath()];
        trackPlays = tp ? [tp mutableCopy] : [[NSMutableDictionary alloc] init];
#if TP_IS_TEST_BUILD
        recentTrackEvents = [[NSMutableArray alloc] init];
        for (id entry in [ud arrayForKey:kRecentTracksKey]) {
            if (![entry isKindOfClass:[NSDictionary class]] || ![[entry objectForKey:@"path"] isKindOfClass:[NSString class]] ||
                ![[entry objectForKey:@"when"] isKindOfClass:[NSNumber class]]) continue;
            [recentTrackEvents addObject:entry];
            if ([recentTrackEvents count] >= kMaxRecentTracks) break;
        }
#endif
    }
    return self;
}

- (void)start {
    static BOOL started = NO;
    if (started) return;
    started = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(playerChanged) name:TPPlayerTrackChangedNotification object:nil];
    [nc addObserver:self selector:@selector(playerChanged) name:TPPlayerStateChangedNotification object:nil];
    // the 2G quits on Home: do not wait for the delayed write
    [nc addObserver:self selector:@selector(saveNow) name:UIApplicationWillResignActiveNotification object:nil];
    [nc addObserver:self selector:@selector(saveNow) name:UIApplicationWillTerminateNotification object:nil];
}

- (NSDictionary *)counts { return counts; }
- (NSArray *)recentKeys { return recent; }
#if TP_IS_TEST_BUILD
- (NSArray *)recentTrackEvents { return [[recentTrackEvents copy] autorelease]; }
- (void)recordRecentTrack:(NSString *)path {
    [recentTrackEvents insertObject:[NSDictionary dictionaryWithObjectsAndKeys:path, @"path",
        [NSNumber numberWithDouble:[[NSDate date] timeIntervalSince1970]], @"when", nil] atIndex:0];
    while ([recentTrackEvents count] > kMaxRecentTracks) [recentTrackEvents removeLastObject];
    [[NSUserDefaults standardUserDefaults] setObject:recentTrackEvents forKey:kRecentTracksKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:TPRecentTracksDidChangeNotification object:self];
}
#endif
- (int)playsForPath:(NSString *)path { return path ? [[trackPlays objectForKey:path] intValue] : 0; }

// writes are coalesced: a burst of track changes (skipping through a queue) is one file write
- (void)saveTrackPlays {
    [trackPlays writeToFile:TPTrackPlaysPath() atomically:YES];
}
- (void)saveNow {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveTrackPlays) object:nil];
    [self saveTrackPlays];
#if TP_IS_TEST_BUILD
    [[NSUserDefaults standardUserDefaults] synchronize];
#endif
}

// A track counts as played when it is actually playing (restoring the queue at launch does not count).
- (void)playerChanged {
    TPPlayer *p = [TPPlayer shared];
    TPTrack *t = [p currentTrack];
    if (!t || ![p isPlaying] || [t.path length] == 0) return;
    if ([t.path isEqualToString:lastPath]) return;
    [lastPath release];
    lastPath = [t.path copy];
#if TP_IS_TEST_BUILD
    [self recordRecentTrack:lastPath];
#endif
    [trackPlays setObject:[NSNumber numberWithInt:[[trackPlays objectForKey:t.path] intValue] + 1] forKey:t.path];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveTrackPlays) object:nil];
    [self performSelector:@selector(saveTrackPlays) withObject:nil afterDelay:5.0];
    if ([t.albumKey length] == 0) return;
    NSString *key = t.albumKey;
    [counts setObject:[NSNumber numberWithInt:[[counts objectForKey:key] intValue] + 1] forKey:key];
    [recent removeObject:key];
    [recent insertObject:key atIndex:0];
    while ((int)[recent count] > kMaxRecent) [recent removeLastObject];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:counts forKey:kCountsKey];
    [ud setObject:recent forKey:kRecentKey];
}
@end
