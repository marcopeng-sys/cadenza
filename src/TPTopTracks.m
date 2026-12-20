#import "TPTopTracks.h"
#import "TPBuildConfig.h"
#import <math.h>
#import "TPArtistImages.h"
#import "TPModels.h"
#import "TPDeezer.h"
#import "TPHistory.h"

NSString *const TPTopTracksDidLoadNotification = @"TPTopTracksDidLoad";

static const NSTimeInterval kEmptyAge = 7.0 * 86400.0;      // an artist Deezer knew nothing about is asked again after a week
static const NSTimeInterval kRetryAfter = 600.0;            // after a network failure
static const int kMinLibraryTracks = 6;                     // fewer songs than this: a "top songs" list says nothing
static const int kMinMatches = 3;

#pragma mark - title keys

// Comparable forms of a song title. `full` = every letter and digit, case/accents/width folded ("Don't Stop (Live)" ->
// "dontstoplive"). `core` = the same without bracketed parts and without a " - Remastered 2011" tail ("dontstop").
// `versioned` = the dropped parts say live / demo / acoustic / remix ...: that is a different recording, so such a library
// track only matches Deezer's title when the full keys are equal.
static void TPTitleKeys(NSString *title, NSString **fullOut, NSString **coreOut, BOOL *versioned) {
    static NSCharacterSet *alnum = nil;
    if (!alnum) alnum = [[NSCharacterSet alphanumericCharacterSet] retain];
    NSMutableString *m = [NSMutableString stringWithString:title ? title : @""];
    CFStringFold((CFMutableStringRef)m, kCFCompareCaseInsensitive | kCFCompareDiacriticInsensitive | kCFCompareWidthInsensitive, NULL);
    NSUInteger n = [m length];
    unichar *full = (unichar *)malloc(sizeof(unichar) * (n + 1));
    unichar *core = (unichar *)malloc(sizeof(unichar) * (n + 1));
    unichar *ext = (unichar *)malloc(sizeof(unichar) * (n + 1));
    NSString *f = @"", *c = @"";
    BOOL ver = NO;
    if (full && core && ext) {
        NSUInteger fo = 0, co = 0, eo = 0;
        int depth = 0;
        BOOL tail = NO;
        for (NSUInteger i = 0; i < n; i++) {
            unichar ch = [m characterAtIndex:i];
            if (ch == '(' || ch == '[') { depth++; if (eo < n) ext[eo++] = ' '; continue; }
            if ((ch == ')' || ch == ']') && depth > 0) { depth--; if (eo < n) ext[eo++] = ' '; continue; }
            if (!tail && depth == 0 && ch == '-' && i > 0 && i + 1 < n &&
                [m characterAtIndex:i - 1] == ' ' && [m characterAtIndex:i + 1] == ' ') tail = YES;
            BOOL an = [alnum characterIsMember:ch];
            if (an) full[fo++] = ch;
            if (depth > 0 || tail) { if (eo < n) ext[eo++] = an ? ch : ' '; }
            else if (an) core[co++] = ch;
        }
        f = [NSString stringWithCharacters:full length:fo];
        c = co ? [NSString stringWithCharacters:core length:co] : f;
        if (eo) {
            NSString *e = [NSString stringWithFormat:@" %@ ", [NSString stringWithCharacters:ext length:eo]];
            NSArray *words = [NSArray arrayWithObjects:@" live ", @" demo ", @" acoustic ", @" remix ", @" mix ", @" instrumental ",
                              @" karaoke ", @" session ", @" sessions ", @" unplugged ", @" edit ", nil];
            for (NSString *w in words)
                if ([e rangeOfString:w].location != NSNotFound) { ver = YES; break; }
        }
    }
    free(full); free(core); free(ext);
    *fullOut = f; *coreOut = c; *versioned = ver;
}

static BOOL TPSkipArtist(NSString *name) {
    return ![name length] || TPNamesMatch(name, @"Various Artists") || TPNamesMatch(name, @"Unknown Artist");
}

#pragma mark - Deezer

// Titles of the /artist/<id>/top response in Deezer's order. A track object starts {"id":N,"readable":..,"title":".."; the nested
// album / artist objects (also {"id":) are cut off by the split, and only pieces that start like a track are read.
static NSArray *TPParseTitles(NSString *body) {
    NSMutableArray *out = [NSMutableArray array];
    NSArray *segs = [body componentsSeparatedByString:@"{\"id\":"];
    for (NSUInteger i = 1; i < [segs count] && [out count] < 100; i++) {
        NSString *seg = [segs objectAtIndex:i];
        NSRange r = [seg rangeOfString:@"\"readable\":"];
        if (r.location == NSNotFound || r.location > 24) continue;
        NSString *t = TPJSONField(seg, @"title_short");
        if (!t) t = TPJSONField(seg, @"title");
        if (t) [out addObject:t];
    }
    return out;
}

static NSArray *TPAlbumKeys(TPArtist *a) {
    NSMutableArray *k = [NSMutableArray array];
    for (TPAlbum *al in a.albums) if ([al.key length]) [k addObject:al.key];
    return k;
}

#pragma mark - store

@implementation TPTopTracks

+ (TPTopTracks *)shared {
    static TPTopTracks *s = nil;
    if (!s) s = [[TPTopTracks alloc] init];
    return s;
}

- (id)init {
    if ((self = [super init])) {
        memory = [[NSMutableDictionary alloc] init];
        pending = [[NSMutableSet alloc] init];
        failed = [[NSMutableDictionary alloc] init];
        epoch = [[NSMutableDictionary alloc] init];
        queue = [[NSOperationQueue alloc] init];
        [queue setMaxConcurrentOperationCount:1];
        NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
        NSString *base = [dirs count] ? [dirs objectAtIndex:0] : NSTemporaryDirectory();
        dir = [[[base stringByAppendingPathComponent:@TP_SUPPORT_DIR] stringByAppendingPathComponent:@"toptracks"] retain];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    return self;
}

- (NSString *)pathForKey:(NSString *)lk {
    return [dir stringByAppendingPathComponent:[TPMD5Hex(lk) stringByAppendingPathExtension:@"plist"]];
}

- (NSArray *)titlesForArtist:(TPArtist *)artist {
    NSString *name = artist.name;
    if (TPSkipArtist(name)) return nil;
    NSString *lk = [name lowercaseString];
    NSDictionary *entry = [memory objectForKey:lk];
    if (!entry) {
        entry = [NSDictionary dictionaryWithContentsOfFile:[self pathForKey:lk]];
        if (entry) [memory setObject:entry forKey:lk];
    }
    NSArray *titles = [entry objectForKey:@"titles"];
    if (![titles isKindOfClass:[NSArray class]]) titles = nil;
    NSArray *seen = [entry objectForKey:@"albums"];
    NSArray *now = TPAlbumKeys(artist);

    BOOL fetch = NO;
    if (!entry) {
        fetch = YES;                                              // never asked
    } else if (![seen isKindOfClass:[NSArray class]]) {
        // saved before albums were recorded: trust it, and start watching for new albums from now on
        entry = [NSDictionary dictionaryWithObjectsAndKeys:titles ? titles : [NSArray array], @"titles",
                 [entry objectForKey:@"date"] ? [entry objectForKey:@"date"] : [NSDate date], @"date", now, @"albums", nil];
        [entry writeToFile:[self pathForKey:lk] atomically:YES];
        [memory setObject:entry forKey:lk];
    } else {
        NSSet *known = [NSSet setWithArray:seen];
        for (NSString *k in now) if (![known containsObject:k]) { fetch = YES; break; }   // a new album: the ranking may have changed
        if (!fetch && ![titles count]) {                                                // Deezer knew nothing: look again after a week
            NSDate *d = [entry objectForKey:@"date"];
            if (![d isKindOfClass:[NSDate class]] || -[d timeIntervalSinceNow] > kEmptyAge) fetch = YES;
        }
    }
    if (fetch && [TPArtistImages downloadsEnabled] && ![pending containsObject:lk]) {
        NSDate *f = [failed objectForKey:lk];
        if (!f || -[f timeIntervalSinceNow] > kRetryAfter) {
            [pending addObject:lk];
            NSInvocationOperation *op = [[NSInvocationOperation alloc] initWithTarget:self selector:@selector(fetch:)
                                                                               object:[NSDictionary dictionaryWithObjectsAndKeys:name, @"name", now, @"albums",
                                                                                       [epoch objectForKey:lk] ? [epoch objectForKey:lk] : [NSNumber numberWithInt:0], @"epoch", nil]];
            [queue addOperation:op];
            [op release];
        }
    }
    return [titles count] ? titles : nil;
}

// worker thread. Result goes to -fetched: on the main thread: "titles" absent = network failure.
- (void)fetch:(NSDictionary *)req {
    NSString *name = [req objectForKey:@"name"];
    NSArray *titles = nil;
    int status = 0;
    NSDictionary *info = TPDeezerFindArtist(name, &status);        // shared with the artist picture: one search per artist
    if (info) {
        NSData *d = TPDeezerGet([NSString stringWithFormat:@"/artist/%lld/top?limit=100", [[info objectForKey:@"id"] longLongValue]], &status);
        NSString *top = d ? [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease] : nil;
        if (top) titles = TPParseTitles(top);
    } else if (status != 0) {
        titles = [NSArray array];                                   // Deezer does not know this artist
    }
    NSMutableDictionary *res = [NSMutableDictionary dictionaryWithObjectsAndKeys:name, @"name", [req objectForKey:@"epoch"], @"epoch", nil];
    if (titles)
        [res setObject:[NSDictionary dictionaryWithObjectsAndKeys:titles, @"titles", [NSDate date], @"date",
                        [req objectForKey:@"albums"], @"albums", nil] forKey:@"entry"];
    [self performSelectorOnMainThread:@selector(fetched:) withObject:res waitUntilDone:NO];
}

- (void)fetched:(NSDictionary *)res {
    NSString *name = [res objectForKey:@"name"];
    NSString *lk = [name lowercaseString];
    NSDictionary *entry = [res objectForKey:@"entry"];
    NSNumber *ep = [epoch objectForKey:lk];
    if ((ep ? [ep intValue] : 0) != [[res objectForKey:@"epoch"] intValue]) return;       // forgotten while it was running: stale
    [pending removeObject:lk];
    if (!entry) { [failed setObject:[NSDate date] forKey:lk]; return; }
    [failed removeObjectForKey:lk];
    [entry writeToFile:[self pathForKey:lk] atomically:YES];
    [memory setObject:entry forKey:lk];
    if ([[entry objectForKey:@"titles"] count])
        [[NSNotificationCenter defaultCenter] postNotificationName:TPTopTracksDidLoadNotification object:self
                                                          userInfo:[NSDictionary dictionaryWithObject:name forKey:@"name"]];
}

// The saved ranking of this artist is dropped (the user chose another Deezer artist): the next -titlesForArtist: asks again.
- (void)forgetArtist:(NSString *)name {
    NSString *lk = [name lowercaseString];
    [[NSFileManager defaultManager] removeItemAtPath:[self pathForKey:lk] error:NULL];
    [memory removeObjectForKey:lk];
    [failed removeObjectForKey:lk];
    [pending removeObject:lk];
    [epoch setObject:[NSNumber numberWithInt:[[epoch objectForKey:lk] intValue] + 1] forKey:lk];
}

- (void)clearCache {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *n in [fm contentsOfDirectoryAtPath:dir error:NULL])
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:n] error:NULL];
    [memory removeAllObjects];
    [failed removeAllObjects];
}

#pragma mark - most played

static NSInteger TPComparePlays(id a, id b, void *ctx) {
    TPHistory *h = (TPHistory *)ctx;
    int pa = [h playsForPath:[(TPTrack *)a path]], pb = [h playsForPath:[(TPTrack *)b path]];
    if (pa != pb) return pa > pb ? NSOrderedAscending : NSOrderedDescending;
    return [[(TPTrack *)a sortTitle] compare:[(TPTrack *)b sortTitle]];
}

+ (NSArray *)mostPlayedTracksOfArtist:(TPArtist *)artist limit:(int)limit {
    NSMutableArray *played = [NSMutableArray array];
    if (!artist || artist.trackCount < kMinLibraryTracks) return played;
    TPHistory *h = [TPHistory shared];
    for (TPAlbum *al in artist.albums)
        for (TPTrack *t in al.tracks)
            if ([h playsForPath:t.path] > 0) [played addObject:t];
    if (![played count]) {
        // nothing played yet: a placeholder so the section is not blank, the artist's songs A-Z
        for (TPAlbum *al in artist.albums) [played addObjectsFromArray:al.tracks];
    }
    NSArray *sorted = [played sortedArrayUsingFunction:TPComparePlays context:h];
    return (int)[sorted count] > limit ? [sorted subarrayWithRange:NSMakeRange(0, (NSUInteger)limit)] : sorted;
}

#pragma mark - matching

+ (NSArray *)matchTracksOfArtist:(TPArtist *)artist titles:(NSArray *)titles limit:(int)limit {
    if (!artist || artist.trackCount < kMinLibraryTracks) return [NSArray array];
    NSArray *out = [self rankedTracksOfArtist:artist titles:titles limit:limit];
    return (int)[out count] >= kMinMatches ? out : [NSArray array];
}

+ (NSArray *)rankedTracksOfArtist:(TPArtist *)artist titles:(NSArray *)titles limit:(int)limit {
    NSMutableArray *out = [NSMutableArray array];
    if (!artist || ![titles count] || TPSkipArtist(artist.name)) return out;

    NSMutableDictionary *byFull = [NSMutableDictionary dictionary];     // full key -> tracks
    NSMutableDictionary *byCore = [NSMutableDictionary dictionary];     // core key -> tracks (recordings that are not a live/demo/... version)
    for (TPAlbum *al in artist.albums) {
        for (TPTrack *t in al.tracks) {
            NSString *full, *core;
            BOOL ver;
            TPTitleKeys(t.title, &full, &core, &ver);
            if (![full length]) continue;
            NSMutableArray *a = [byFull objectForKey:full];
            if (!a) { a = [NSMutableArray array]; [byFull setObject:a forKey:full]; }
            [a addObject:t];
            if (!ver) {
                a = [byCore objectForKey:core];
                if (!a) { a = [NSMutableArray array]; [byCore setObject:a forKey:core]; }
                [a addObject:t];
            }
        }
    }

    NSMutableSet *usedCores = [NSMutableSet set];       // one slot per song: "Creep" and "Creep (Acoustic)" do not both appear
    NSMutableSet *usedTracks = [NSMutableSet set];
    for (NSString *title in titles) {
        if ((int)[out count] >= limit) break;
        NSString *full, *core;
        BOOL ver;
        TPTitleKeys(title, &full, &core, &ver);
        if (![full length] || [usedCores containsObject:core]) continue;
        TPTrack *hit = nil;
        for (TPTrack *t in [byFull objectForKey:full]) if (![usedTracks containsObject:t]) { hit = t; break; }
        if (!hit && !ver)
            for (TPTrack *t in [byCore objectForKey:core]) if (![usedTracks containsObject:t]) { hit = t; break; }
        if (!hit) continue;
        [usedTracks addObject:hit];
        [usedCores addObject:core];
        [out addObject:hit];
    }
    return out;
}

static NSInteger TPCompareTitles(id a, id b, void *ctx) {
    return [[(TPTrack *)a sortTitle] compare:[(TPTrack *)b sortTitle]];
}

+ (NSArray *)popularityOrderOfArtist:(TPArtist *)artist titles:(NSArray *)titles limit:(int)limit {
    NSMutableArray *all = [NSMutableArray array];
    for (TPAlbum *al in artist.albums) [all addObjectsFromArray:al.tracks];
    NSArray *ranked = [self rankedTracksOfArtist:artist titles:titles limit:limit];
    TPHistory *h = [TPHistory shared];
    NSMutableArray *playedOnly = [NSMutableArray array];
    for (TPTrack *t in all) if ([h playsForPath:t.path] > 0) [playedOnly addObject:t];
    NSArray *played = [self sortedByPlays:playedOnly];

    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSUInteger n = MAX([ranked count], [played count]);
    for (NSUInteger i = 0; i < n && (int)[out count] < limit; i++) {          // Deezer's i-th, then the i-th most played
        if (i < [ranked count] && ![seen containsObject:[ranked objectAtIndex:i]]) {
            [seen addObject:[ranked objectAtIndex:i]];
            [out addObject:[ranked objectAtIndex:i]];
        }
        if ((int)[out count] < limit && i < [played count] && ![seen containsObject:[played objectAtIndex:i]]) {
            [seen addObject:[played objectAtIndex:i]];
            [out addObject:[played objectAtIndex:i]];
        }
    }
    if ((int)[out count] < limit) {                                           // not enough: random ones fill the rest
        NSMutableArray *rest = [NSMutableArray array];
        for (TPTrack *t in all) if (![seen containsObject:t]) [rest addObject:t];
        for (int i = (int)[rest count] - 1; i > 0; i--) [rest exchangeObjectAtIndex:i withObjectAtIndex:(int)(arc4random() % (uint32_t)(i + 1))];
        int room = limit - (int)[out count];
        [out addObjectsFromArray:(int)[rest count] > room ? [rest subarrayWithRange:NSMakeRange(0, (NSUInteger)room)] : rest];
    }
    return out;
}

static NSInteger TPCompareKeyDesc(id a, id b, void *ctx) {
    double ka = [[(NSArray *)a objectAtIndex:0] doubleValue], kb = [[(NSArray *)b objectAtIndex:0] doubleValue];
    return ka > kb ? NSOrderedAscending : (ka < kb ? NSOrderedDescending : NSOrderedSame);
}

// Weighted random order without replacement (Efraimidis-Spirakis): each track gets the key ln(u) / w with u uniform in (0,1) and
// w = 1 / (position + 10)^2; sorting by key, largest first, draws every track with probability proportional to its weight at each step.
+ (NSArray *)weightedShuffle:(NSArray *)ranked {
    if ([ranked count] < 2) return ranked;
    NSMutableArray *keyed = [NSMutableArray arrayWithCapacity:[ranked count]];
    for (NSUInteger i = 0; i < [ranked count]; i++) {
        double u = ((double)arc4random() + 1.0) / 4294967297.0;
        double key = log(u) * ((double)i + 10.0) * ((double)i + 10.0);          // log(u) / (1 / (i + 10)^2)
        [keyed addObject:[NSArray arrayWithObjects:[NSNumber numberWithDouble:key], [ranked objectAtIndex:i], nil]];
    }
    NSArray *sorted = [keyed sortedArrayUsingFunction:TPCompareKeyDesc context:NULL];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:[sorted count]];
    for (NSArray *k in sorted) [out addObject:[k objectAtIndex:1]];
    return out;
}

+ (NSArray *)smartShuffleOfArtist:(TPArtist *)artist titles:(NSArray *)titles limit:(int)limit {
    return [self weightedShuffle:[self popularityOrderOfArtist:artist titles:titles limit:limit]];
}

+ (NSArray *)sortedByPlays:(NSArray *)tracks { return [tracks sortedArrayUsingFunction:TPComparePlays context:[TPHistory shared]]; }
+ (NSArray *)sortedByTitle:(NSArray *)tracks { return [tracks sortedArrayUsingFunction:TPCompareTitles context:NULL]; }

@end
