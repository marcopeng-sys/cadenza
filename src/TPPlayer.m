#import "TPPlayer.h"
#import "TPLibrary.h"
#import "TPIPC.h"
#import "TPBuildConfig.h"
#if TP_IS_TEST_BUILD
#import "TPHistory.h"
#endif
#import <math.h>

NSString *const TPPlayerTrackChangedNotification = @"TPPlayerTrackChanged";
NSString *const TPPlayerStateChangedNotification = @"TPPlayerStateChanged";
NSString *const TPPlayerQueueChangedNotification = @"TPPlayerQueueChanged";

#if TP_MARCO_STANDALONE
static NSString *const kDaemonPlist = @"/Library/LaunchDaemons/com.marcopeng.cadenza-preview.player.plist";
#else
static NSString *const kDaemonPlist = @"/Library/LaunchDaemons/com.ios4music.tempod.plist";
#endif

@interface TPPlayer ()
- (NSDictionary *)run:(NSDictionary *)cmd;
- (void)applyState:(NSDictionary *)s;
- (void)pollTick;
- (void)playTracks:(NSArray *)tracks startIndex:(int)index resumeSelectedTrack:(BOOL)resume;
#if TP_IS_TEST_BUILD
- (BOOL)adoptTestServiceState:(NSDictionary *)s;
#endif
@end

@implementation TPPlayer
@synthesize usingBackgroundService = remote;
@synthesize serviceUnavailable;

+ (TPPlayer *)shared {
    static TPPlayer *p = nil;
    if (!p) p = [[TPPlayer alloc] init];
    return p;
}

+ (BOOL)serviceInstalled {
    return [[NSFileManager defaultManager] fileExistsAtPath:kDaemonPlist];
}

+ (BOOL)backgroundPlaybackEnabled {
#if TP_MARCO_STANDALONE
    return YES;   // the bundled service always owns playback on iPod touch 2G
#endif
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    return [ud objectForKey:@"TPBackground"] ? [ud boolForKey:@"TPBackground"] : YES;
}
+ (void)setBackgroundPlaybackEnabled:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"TPBackground"];
}

- (id)init {
    if ((self = [super init])) {
        queue = [[NSMutableArray alloc] init];
        lastTrackRev = lastQueueRev = lastStateRev = -1;

        NSDictionary *probe = nil;
        if ([TPPlayer backgroundPlaybackEnabled]) {
            BOOL expected = [[NSFileManager defaultManager] fileExistsAtPath:kDaemonPlist];
            for (int i = 0; i < (expected ? 4 : 1) && !probe; i++) {
                probe = TPIPCRequest([NSDictionary dictionaryWithObject:@"ping" forKey:@"cmd"], 0.6);
                if (!probe && expected) [NSThread sleepForTimeInterval:0.4];
            }
        }
        if (probe) {
#if TP_IS_TEST_BUILD
            serviceUnavailable = ![self adoptTestServiceState:[probe objectForKey:@"state"]];
#else
            remote = YES;
            NSDictionary *s = [probe objectForKey:@"state"];
            [self applyState:s];
            if ([[s objectForKey:@"qcount"] intValue] > 0) [self syncMirrorFromService];   // adopt what is playing
#endif
            poll = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(pollTick) userInfo:nil repeats:YES];
        } else {
#if TP_IS_TEST_BUILD
            // Remote-only test build: NEVER create a local decoder and NEVER
            // send pause. The daemon is the sole authority; if IPC is down we
            // stay in a clearly-available=NO state and poll lightly for recovery.
            remote = NO;
            serviceUnavailable = YES;
            poll = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(pollTick) userInfo:nil repeats:YES];
#else
            local = [[TPPlayerCore alloc] init];
            local.delegate = self;
            // the user switched the service off: make sure it is not still playing in the background
            TPIPCRequest([NSDictionary dictionaryWithObject:@"pause" forKey:@"cmd"], 0.3);
#endif
        }
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(libraryUpdated)
                                                     name:TPLibraryDidUpdateNotification object:nil];
#if !TP_IS_TEST_BUILD
        [self applyEqualizer];
#endif
    }
    return self;
}

// The equalizer is global state of the engines (tp_eq.c): in the app's own process when it plays itself, in tempod when
// the service does. Settings live in NSUserDefaults (TPEQOn / TPEQBands / TPEQGains), written by the equalizer page.
- (void)applyEqualizer {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    int bands = (int)[ud integerForKey:@"TPEQBands"] == 10 ? 10 : 5;
    [self applyEqualizerOn:[ud boolForKey:@"TPEQOn"] bands:bands gains:[ud arrayForKey:@"TPEQGains"]];
}

- (void)applyEqualizerOn:(BOOL)on bands:(int)bands gains:(NSArray *)g {
#if TP_IS_TEST_BUILD && !TP_MARCO_STANDALONE
    return;   // the internal test app must not change the original daemon EQ
#endif
    bands = (bands == 10) ? 10 : 5;
    NSMutableArray *gains = [NSMutableArray arrayWithCapacity:(NSUInteger)bands];
    for (int i = 0; i < bands; i++)
        [gains addObject:(i < (int)[g count] && [[g objectAtIndex:(NSUInteger)i] isKindOfClass:[NSNumber class]])
                         ? [g objectAtIndex:(NSUInteger)i] : [NSNumber numberWithFloat:0]];
    if (local) {                                   // this process plays: the setting is just a lock and a counter
        TPEQConfig cfg;
        memset(&cfg, 0, sizeof(cfg));
        cfg.enabled = on;
        cfg.bands = bands;
        for (int i = 0; i < bands; i++) cfg.gains[i] = [[gains objectAtIndex:(NSUInteger)i] floatValue];
        TPEQSetConfig(&cfg);
        return;
    }
    // The service answers on ITS main thread, which on a 2G is busy decoding: never wait for it here (that made dragging a
    // slider lag by most of a second). A sender thread posts the newest command; commands that pile up meanwhile are dropped.
    NSDictionary *cmd = [NSDictionary dictionaryWithObjectsAndKeys:@"setEQ", @"cmd", [NSNumber numberWithBool:on], @"on",
                         [NSNumber numberWithInt:bands], @"bands", gains, @"gains", nil];
    if (!eqLock) eqLock = [[NSLock alloc] init];
    [eqLock lock];
    [eqPending release];
    eqPending = [cmd retain];
    BOOL start = !eqSending;
    eqSending = YES;
    [eqLock unlock];
    if (start) [NSThread detachNewThreadSelector:@selector(eqSendLoop) toTarget:self withObject:nil];
}

- (void)eqSendLoop {
    for (;;) {
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        [eqLock lock];
        NSDictionary *c = eqPending;                  // ownership moves to us
        eqPending = nil;
        if (!c) eqSending = NO;
        [eqLock unlock];
        if (!c) { [pool drain]; return; }
        TPIPCRequest(c, 2.0);
        [c release];
        [pool drain];
    }
}

- (NSArray *)queue { return queue; }

#pragma mark - helpers

static TPTrack *TPTrackForPath(NSString *path) {
    TPTrack *t = [[TPLibrary shared] trackForPath:path];
    if (t) return t;
    t = [[[TPTrack alloc] init] autorelease];     // file the library does not know (yet)
    t.path = path;
    [t finalizeTags];
    return t;
}

- (NSArray *)pathsOf:(NSArray *)tracks {
    NSMutableArray *p = [NSMutableArray arrayWithCapacity:[tracks count]];
    for (TPTrack *t in tracks) [p addObject:t.path];
    return p;
}

- (NSDictionary *)snap { return local ? [local state] : state; }

- (double)num:(NSString *)key {
    return [[[self snap] objectForKey:key] doubleValue];
}

#pragma mark - service plumbing

- (NSDictionary *)run:(NSDictionary *)cmd {
    NSDictionary *r;
    if (local) {
        r = [local handleCommand:cmd];               // same dispatcher, no socket
    } else {
        r = TPIPCRequest(cmd, 2.0);
        if (!r) {
            failures++;
#if TP_IS_TEST_BUILD
            serviceUnavailable = YES;    // never fall back to a local decoder
#else
            if (failures >= 2) [self fallBackToLocal];
#endif
            return nil;
        }
        failures = 0;
#if TP_IS_TEST_BUILD
        if (![self adoptTestServiceState:[r objectForKey:@"state"]]) serviceUnavailable = YES;
#else
        serviceUnavailable = NO;
        [self applyState:[r objectForKey:@"state"]];
#endif
    }
    return r;
}

// The service stopped answering: carry on in-process from where we were.
- (void)fallBackToLocal {
#if TP_IS_TEST_BUILD
    return;   // remote-only: a local decoder must never be created
#endif
    if (local) return;
    double t = [self currentTime];
    int qi = [self currentQueueIndex];
    remote = NO;
    [poll invalidate];
    poll = nil;
    local = [[TPPlayerCore alloc] init];
    local.delegate = self;
    if ([queue count]) {
        [local setQueuePaths:[self pathsOf:queue] index:qi < 0 ? 0 : qi play:NO time:t shuffled:NO];
        [local setShuffle:[[NSUserDefaults standardUserDefaults] boolForKey:@"TPShuffle"]];
        [local setRepeat:(int)[[NSUserDefaults standardUserDefaults] integerForKey:@"TPRepeat"]];
    }
    [self applyState:[local state]];
    [self applyEqualizer];                 // the global filter settings of this process
}

- (void)syncMirrorFromService {
    NSDictionary *r = TPIPCRequest([NSDictionary dictionaryWithObject:@"queue" forKey:@"cmd"], 3.0);
    NSArray *paths = [r objectForKey:@"paths"];
    if (!paths) return;
    [queue removeAllObjects];
    for (NSString *p in paths) [queue addObject:TPTrackForPath(p)];
    restoredOnce = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:TPPlayerQueueChangedNotification object:self];
}

- (void)coreDidChange {        // local mode: the core changed something on its own (auto-advance, interruptions)
    [self applyState:[local state]];
}

#if TP_IS_TEST_BUILD
static BOOL TPTestStateShape(NSDictionary *s) {
    if (![s isKindOfClass:[NSDictionary class]]) return NO;
    for (NSString *key in [NSArray arrayWithObjects:@"qcount", @"qindex", @"queueRev", @"trackRev",
                           @"stateRev", @"playing", @"time", @"shuffle", @"repeat", nil]) {
        if (![[s objectForKey:key] isKindOfClass:[NSNumber class]]) return NO;
    }
    int count = [[s objectForKey:@"qcount"] intValue], index = [[s objectForKey:@"qindex"] intValue];
    if (count < 0 || index < -1 || index >= count) return NO;
    if (index < 0) return ![[s objectForKey:@"playing"] boolValue];
    id path = [s objectForKey:@"path"];
    return [path isKindOfClass:[NSString class]] && [path length] > 0;
}

- (BOOL)adoptTestServiceState:(NSDictionary *)s {
    if (!TPTestStateShape(s)) return NO;
    int index = [[s objectForKey:@"qindex"] intValue];
    BOOL refresh = !remote || serviceUnavailable ||
        [[s objectForKey:@"queueRev"] intValue] != lastQueueRev ||
        [[s objectForKey:@"qcount"] intValue] != (int)[queue count] ||
        (index >= 0 && ![((TPTrack *)[queue objectAtIndex:index]).path isEqualToString:[s objectForKey:@"path"]]);
    if (refresh) {
        // The existing "queue" reply contains paths AND state from one daemon dispatch.
        // Do not pair its paths with an earlier ping/state/command reply.
        NSDictionary *reply = TPIPCRequest([NSDictionary dictionaryWithObject:@"queue" forKey:@"cmd"], 1.5);
        NSArray *paths = [reply objectForKey:@"paths"];
        s = [reply objectForKey:@"state"];
        if (![[reply objectForKey:@"ok"] boolValue] || !TPTestStateShape(s) ||
            ![paths isKindOfClass:[NSArray class]] ||
            [paths count] != (NSUInteger)[[s objectForKey:@"qcount"] intValue]) return NO;
        for (id path in paths) if (![path isKindOfClass:[NSString class]] || ![path length]) return NO;
        index = [[s objectForKey:@"qindex"] intValue];
        if (index >= 0 && ![[paths objectAtIndex:index] isEqualToString:[s objectForKey:@"path"]]) return NO;
        [queue removeAllObjects];
        for (NSString *path in paths) [queue addObject:TPTrackForPath(path)];
    }
    #if TP_MARCO_STANDALONE
    BOOL serviceReconnected = !remote || serviceUnavailable;
    #endif
    BOOL notifyQueue = refresh && [[s objectForKey:@"queueRev"] intValue] == lastQueueRev;
    remote = YES;
    serviceUnavailable = NO;
    [self applyState:s];
    if (notifyQueue) [[NSNotificationCenter defaultCenter] postNotificationName:TPPlayerQueueChangedNotification object:self];
#if TP_MARCO_STANDALONE
    if (serviceReconnected) [self applyEqualizer];
#endif
    return YES;
}
#endif

- (void)pollTick {
#if TP_IS_TEST_BUILD
    NSDictionary *r = TPIPCRequest([NSDictionary dictionaryWithObject:@"state" forKey:@"cmd"], 1.5);
    if (![self adoptTestServiceState:[r objectForKey:@"state"]]) {
        serviceUnavailable = YES;   // keep prior display; never persist it as a fresh checkpoint
        return;
    }
    failures = 0;
#else
    if (!remote) return;
    NSDictionary *r = TPIPCRequest([NSDictionary dictionaryWithObject:@"state" forKey:@"cmd"], 1.5);
    if (!r) {
        if (++failures >= 3) [self fallBackToLocal];
        return;
    }
    failures = 0;
    NSDictionary *s = [r objectForKey:@"state"];
    // the queue changed behind our back (another client): re-sync
    if ([[s objectForKey:@"qcount"] intValue] != (int)[queue count]) [self syncMirrorFromService];
    [self applyState:s];
#endif
}

- (void)applyState:(NSDictionary *)s {
    if (!s) return;
    BOOL oldPlaying = [[state objectForKey:@"playing"] boolValue];
    if (local) { [state release]; state = nil; }
    else if (state != s) { [state release]; state = [s retain]; }
    stateAt = CFAbsoluteTimeGetCurrent();
    int tr = [[s objectForKey:@"trackRev"] intValue];
    int qr = [[s objectForKey:@"queueRev"] intValue];
    int sr = [[s objectForKey:@"stateRev"] intValue];
    BOOL playing = [[s objectForKey:@"playing"] boolValue];
    BOOL tChanged = (tr != lastTrackRev), qChanged = (qr != lastQueueRev);
    BOOL sChanged = (sr != lastStateRev) || (playing != lastPlaying) || (playing != oldPlaying && !local);
    lastTrackRev = tr; lastQueueRev = qr; lastStateRev = sr; lastPlaying = playing;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    if (tChanged) [nc postNotificationName:TPPlayerTrackChangedNotification object:self];
    if (qChanged) [nc postNotificationName:TPPlayerQueueChangedNotification object:self];
    if (sChanged || tChanged) [nc postNotificationName:TPPlayerStateChangedNotification object:self];
}

#pragma mark - state accessors

- (TPTrack *)currentTrack {
    int qi = [self currentQueueIndex];
    return (qi >= 0 && qi < (int)[queue count]) ? [queue objectAtIndex:qi] : nil;
}

- (int)currentQueueIndex {
    NSNumber *n = [[self snap] objectForKey:@"qindex"];
    return n ? [n intValue] : -1;
}

- (BOOL)isPlaying { return [[[self snap] objectForKey:@"playing"] boolValue]; }

- (NSTimeInterval)currentTime {
    double t = [self num:@"time"];
    if (!local && [self isPlaying]) {
        t += CFAbsoluteTimeGetCurrent() - stateAt;
        double d = [self num:@"duration"];
        if (d > 0 && t > d) t = d;
    }
    return t;
}

- (NSTimeInterval)duration {
    double d = [self num:@"duration"];
    if (d <= 0) d = [[self currentTrack] duration];
    return d;
}

- (BOOL)shuffle { return [[[self snap] objectForKey:@"shuffle"] boolValue]; }
- (TPRepeatMode)repeatMode { return (TPRepeatMode)[[[self snap] objectForKey:@"repeat"] intValue]; }

- (void)setShuffle:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"TPShuffle"];
    [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"setShuffle", @"cmd", [NSNumber numberWithBool:on], @"value", nil]];
}
- (void)setRepeatMode:(TPRepeatMode)m {
    [[NSUserDefaults standardUserDefaults] setInteger:m forKey:@"TPRepeat"];
    [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"setRepeat", @"cmd", [NSNumber numberWithInt:m], @"value", nil]];
}
- (void)toggleShuffle { [self setShuffle:![self shuffle]]; }
- (void)cycleRepeatMode { [self setRepeatMode:(TPRepeatMode)((self.repeatMode + 1) % 3)]; }

- (NSArray *)upcomingTracks {
    NSDictionary *r = [self run:[NSDictionary dictionaryWithObject:@"upcoming" forKey:@"cmd"]];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *p in [r objectForKey:@"paths"]) [out addObject:TPTrackForPath(p)];
    return out;
}

#pragma mark - commands

#if TP_IS_TEST_BUILD
static NSString *const kTPTrackBookmarks = @"TPTrackBookmarksV1";
static const NSUInteger kTPTrackBookmarkLimit = 128;

// Explicit selection only. One fresh, read-only sample of the song being left.
- (double)bookmarkStartForTrack:(TPTrack *)target {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSArray *saved = [ud arrayForKey:kTPTrackBookmarks];
    NSDictionary *reply = TPIPCRequest([NSDictionary dictionaryWithObject:@"state" forKey:@"cmd"], 0.6);
    NSDictionary *sample = [reply objectForKey:@"state"];
    if (TPTestStateShape(sample) && [[sample objectForKey:@"qindex"] intValue] >= 0 &&
        ![sample objectForKey:@"error"]) {
        NSString *path = [sample objectForKey:@"path"];
        double time = [[sample objectForKey:@"time"] doubleValue];
        double duration = [[sample objectForKey:@"duration"] doubleValue];
        if (isfinite(time) && time >= 0) {
            NSMutableArray *updated = [NSMutableArray array];
            if (time > 0 && (!isfinite(duration) || duration <= 0 || time < duration - 2.0)) {
                [updated addObject:[NSDictionary dictionaryWithObjectsAndKeys:path, @"path",
                                    [NSNumber numberWithDouble:time], @"time", nil]];
            }
            for (id entry in saved) {
                if ([updated count] >= kTPTrackBookmarkLimit) break;
                if (![entry isKindOfClass:[NSDictionary class]] || [[entry objectForKey:@"path"] isEqual:path]) continue;
                [updated addObject:entry];
            }
            [ud setObject:updated forKey:kTPTrackBookmarks];
            [ud synchronize];
            saved = updated;
        }
    }
    NSUInteger checked = 0;
    for (id entry in saved) {
        if (checked++ >= kTPTrackBookmarkLimit) break;
        if (![entry isKindOfClass:[NSDictionary class]] ||
            ![[entry objectForKey:@"path"] isEqual:target.path]) continue;
        id value = [entry objectForKey:@"time"];
        if (![value isKindOfClass:[NSNumber class]]) return 0;
        double time = [value doubleValue], duration = target.duration;
        return (isfinite(time) && time > 0 && (duration <= 0 || time < duration - 2.0)) ? time : 0;
    }
    return 0;
}
#endif

- (void)simple:(NSString *)cmd { [self run:[NSDictionary dictionaryWithObject:cmd forKey:@"cmd"]]; }

- (void)playTracks:(NSArray *)tracks startIndex:(int)index {
    [self playTracks:tracks startIndex:index resumeSelectedTrack:NO];
}

- (void)playSelectedTrackIn:(NSArray *)tracks atIndex:(int)index {
    [self playTracks:tracks startIndex:index resumeSelectedTrack:YES];
}

- (void)playTracks:(NSArray *)tracks startIndex:(int)index resumeSelectedTrack:(BOOL)resume {
    if ([tracks count] == 0) return;
    if (index < 0 || index >= (int)[tracks count]) index = 0;
    double start = 0;
#if TP_IS_TEST_BUILD
    if (resume) start = [self bookmarkStartForTrack:[tracks objectAtIndex:index]];
#else
    (void)resume;
#endif
    [queue setArray:tracks];
    restoredOnce = YES;
    // Tapping a song/album plays it in order: a Shuffle button only shuffles the queue it started.
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"TPShuffle"];
    [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"setQueue", @"cmd", [self pathsOf:tracks], @"paths",
               [NSNumber numberWithInt:index], @"index", [NSNumber numberWithBool:YES], @"play",
               [NSNumber numberWithDouble:start], @"time", [NSNumber numberWithBool:NO], @"shuffle", nil]];
    [self saveState];
}

- (void)playTracksShuffled:(NSArray *)tracks {
    if ([tracks count] == 0) return;
    NSArray *firstPool = tracks;
#if TP_IS_TEST_BUILD
    // tempod already shuffles a queue and appends without interrupting audio.
    // Start with the fresh subset, then tack a few recent songs on the tail.
    // This preserves the Shuffle indicator and keeps all tracks in each normal round.
    NSMutableArray *later = [NSMutableArray array];
    if ([tracks count] > 1) {
        NSMutableSet *available = [NSMutableSet setWithArray:[self pathsOf:tracks]];
        NSMutableSet *avoid = [NSMutableSet set];
        NSUInteger cap = MIN((NSUInteger)5, MAX((NSUInteger)1, [tracks count] / 3));
        NSString *playingPath = [[self currentTrack] path];
        if (playingPath && [available containsObject:playingPath]) [avoid addObject:playingPath];
        for (NSDictionary *event in [[TPHistory shared] recentTrackEvents]) {
            if ([avoid count] >= cap) break;
            NSString *path = [event objectForKey:@"path"];
            if (path && [available containsObject:path]) [avoid addObject:path];
        }
        NSMutableArray *fresh = [NSMutableArray arrayWithCapacity:[tracks count]];
        for (TPTrack *track in tracks) {
            if ([avoid containsObject:track.path]) [later addObject:track];
            else [fresh addObject:track];
        }
        if ([fresh count] && [later count] <= cap) firstPool = fresh;
        else [later removeAllObjects]; // avoid crowding a tiny or duplicated queue
        for (NSUInteger i = [later count]; i > 1; i--)
            [later exchangeObjectAtIndex:i - 1 withObjectAtIndex:(NSUInteger)(arc4random() % (uint32_t)i)];
    }
#endif
    [queue setArray:firstPool];
    restoredOnce = YES;
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"TPShuffle"];
    NSDictionary *reply = [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"setQueue", @"cmd", [self pathsOf:firstPool], @"paths",
               [NSNumber numberWithInt:0], @"index", [NSNumber numberWithBool:YES], @"play",
               [NSNumber numberWithBool:YES], @"shuffled", [NSNumber numberWithDouble:0], @"time", nil]];
#if TP_IS_TEST_BUILD
    if ([[reply objectForKey:@"ok"] boolValue] && !serviceUnavailable) {
        for (TPTrack *track in later) {
            NSDictionary *added = [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"append", @"cmd", track.path, @"path", nil]];
            // Appending is not idempotent: never retry an ambiguous response.
            if (![[added objectForKey:@"ok"] boolValue] || serviceUnavailable) break;
        }
    }
#else
    (void)reply;
#endif
    [self saveState];
}

- (void)togglePlayPause { [self simple:@"toggle"]; [self saveState]; }
- (void)play { [self simple:@"play"]; }
- (void)pause { [self simple:@"pause"]; [self saveState]; }
- (void)next { [self simple:@"next"]; [self saveState]; }
- (void)previous { [self simple:@"prev"]; [self saveState]; }

- (void)seekToTime:(NSTimeInterval)t {
    [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"seek", @"cmd", [NSNumber numberWithDouble:t], @"time", nil]];
}

- (void)jumpToQueueIndex:(int)index {
    [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"jump", @"cmd", [NSNumber numberWithInt:index], @"index", nil]];
    [self saveState];
}

- (void)appendTrack:(TPTrack *)t {
    if (!t) return;
    [queue addObject:t];
    [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"append", @"cmd", t.path, @"path", nil]];
}

- (void)insertNext:(TPTrack *)t {
    if (!t) return;
    int at = [self currentQueueIndex] + 1;
    if (at < 0 || at > (int)[queue count]) at = (int)[queue count];
    [queue insertObject:t atIndex:at];
    [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"insertNext", @"cmd", t.path, @"path", nil]];
}

- (void)handleRemoteEvent:(UIEvent *)event {
    if (event.type != UIEventTypeRemoteControl) return;
    switch (event.subtype) {
        case UIEventSubtypeRemoteControlTogglePlayPause: [self togglePlayPause]; break;
        case UIEventSubtypeRemoteControlPlay: [self play]; break;
        case UIEventSubtypeRemoteControlPause: [self pause]; break;
        case UIEventSubtypeRemoteControlStop: [self pause]; break;
        case UIEventSubtypeRemoteControlNextTrack: [self next]; break;
        case UIEventSubtypeRemoteControlPreviousTrack: [self previous]; break;
        default: break;
    }
}

#pragma mark - persistence

- (void)saveState {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    TPTrack *cur = [self currentTrack];
    if (!cur || [queue count] == 0) return;
    int qi = [self currentQueueIndex];
#if TP_IS_TEST_BUILD
    if (!remote || serviceUnavailable || !TPTestStateShape(state) ||
        (int)[queue count] != [[state objectForKey:@"qcount"] intValue] ||
        ![cur.path isEqualToString:[state objectForKey:@"path"]]) return;
    // Use the daemon's sampled position rather than a UI clock extrapolation.
    double checkpointTime = [[state objectForKey:@"time"] doubleValue];
    if (!isfinite(checkpointTime) || checkpointTime < 0) return;
#else
    double checkpointTime = [self currentTime];
#endif
    int limit = (int)[queue count] < 1000 ? (int)[queue count] : 1000;
    int start = 0;
    if ((int)[queue count] > limit) start = qi > limit / 2 ? qi - limit / 2 : 0;
    NSMutableArray *paths = [NSMutableArray array];
    int curIndex = 0;
    for (int i = start; i < start + limit && i < (int)[queue count]; i++) {
        [paths addObject:((TPTrack *)[queue objectAtIndex:i]).path];
        if (i == qi) curIndex = (int)[paths count] - 1;
    }
    NSDictionary *st = [NSDictionary dictionaryWithObjectsAndKeys:
                        paths, @"paths", [NSNumber numberWithInt:curIndex], @"index",
                        [NSNumber numberWithDouble:checkpointTime], @"time", nil];
#if TP_IS_TEST_BUILD
    NSMutableDictionary *checkpoint = [NSMutableDictionary dictionaryWithDictionary:st];
    [checkpoint setObject:[state objectForKey:@"shuffle"] forKey:@"shuffle"];
    [checkpoint setObject:[state objectForKey:@"repeat"] forKey:@"repeat"];
    [ud setObject:checkpoint forKey:@"TPState"];
#else
    [ud setObject:st forKey:@"TPState"];
#endif
    [ud synchronize];
}

// Replace placeholder / stale TPTrack objects with the library's current ones.
- (void)remapMirror {
    TPLibrary *lib = [TPLibrary shared];
    BOOL changed = NO;
    for (int i = 0; i < (int)[queue count]; i++) {
        TPTrack *old = [queue objectAtIndex:i];
        TPTrack *t = [lib trackForPath:old.path];
        if (t && t != old) { [queue replaceObjectAtIndex:i withObject:t]; changed = YES; }
    }
    if (changed) {
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc postNotificationName:TPPlayerTrackChangedNotification object:self];
        [nc postNotificationName:TPPlayerQueueChangedNotification object:self];
    }
}

- (void)libraryUpdated {
    [self restoreStateFromLibrary];
}

- (void)restoreStateFromLibrary {
#if TP_IS_TEST_BUILD
    // The daemon's current queue is authoritative; a test build must not
    // restore its own saved queue over it. Just remap track objects.
    [self remapMirror];
#else
    if ([[TPLibrary shared].tracks count] == 0) return;
    if ([queue count] > 0 || restoredOnce) {      // something is already loaded / playing: just refresh the objects
        [self remapMirror];
        return;
    }
    restoredOnce = YES;
    NSDictionary *st = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"TPState"];
    if (!st) return;
    NSArray *paths = [st objectForKey:@"paths"];
    int idx = [[st objectForKey:@"index"] intValue];
    NSString *curPath = (idx >= 0 && idx < (int)[paths count]) ? [paths objectAtIndex:idx] : nil;
    NSMutableArray *tracks = [NSMutableArray array];
    int newIdx = 0;
    for (NSString *p in paths) {
        TPTrack *t = [[TPLibrary shared] trackForPath:p];
        if (!t) continue;
        if ([p isEqualToString:curPath]) newIdx = (int)[tracks count];
        [tracks addObject:t];
    }
    if ([tracks count] == 0) return;
    [queue setArray:tracks];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"setQueue", @"cmd", [self pathsOf:tracks], @"paths",
               [NSNumber numberWithInt:newIdx], @"index", [NSNumber numberWithBool:NO], @"play",
               [NSNumber numberWithDouble:[[st objectForKey:@"time"] doubleValue]], @"time",
               [NSNumber numberWithBool:[ud boolForKey:@"TPShuffle"]], @"shuffle", nil]];
    [self run:[NSDictionary dictionaryWithObjectsAndKeys:@"setRepeat", @"cmd",
               [NSNumber numberWithInt:(int)[ud integerForKey:@"TPRepeat"]], @"value", nil]];
#endif
}
@end
