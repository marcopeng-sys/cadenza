#import "TPArtistImages.h"
#import "TPBuildConfig.h"
#import "TPArtwork.h"
#import "TPDeezer.h"
#import "TPTheme.h"
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>

NSString *const TPArtistImageDidChangeNotification = @"TPArtistImageDidChange";
NSString *const TPArtistListImageDidLoadNotification = @"TPArtistListImageDidLoad";

// The artist page shows the picture 150 pt wide, so the stored square is 150 px * screen scale (150 / 300 / 450): that is also
// the biggest Deezer picture needed, 250 px (picture_medium) on a non-retina iPod touch, 500 px (picture_big) on retina screens,
// which keeps the download small on the slow devices.
// "Deezer had nothing" marker. Renamed from ".nf2" (the misses of the previous source): old markers are deleted at start.
static NSString *const kNoneExt = @"nf3";
static int gPicPx = 300;
static const int kListPx = 128;      // the small copy list rows read (44 pt = 88 px on a retina iPod)
static NSString *const kDownloadsKey = @"TPArtistDownloads";
static const NSTimeInterval kNoneMaxAge = 30.0 * 86400.0;   // re-ask for an artist Deezer had no picture for after a month
static const NSTimeInterval kRetryAfter = 600.0;            // after a network failure
static const NSTimeInterval kMinGap = 0.5;                  // between API calls (Deezer allows 50 per 5 s)

#pragma mark - helpers

static NSString *TPKey(NSString *name) { return [name lowercaseString]; }

NSString *TPMD5Hex(NSString *s) {
    const char *c = [s UTF8String];
    unsigned char d[CC_MD5_DIGEST_LENGTH];
    CC_MD5(c, (CC_LONG)strlen(c), d);
    char out[33];
    for (int i = 0; i < 16; i++) sprintf(out + 2 * i, "%02x", d[i]);
    return [NSString stringWithUTF8String:out];
}

// Value of a JSON string field ("key":"...") inside `seg`, escapes decoded. nil when absent or null.
NSString *TPJSONField(NSString *seg, NSString *key) {
    NSRange r = [seg rangeOfString:[NSString stringWithFormat:@"\"%@\":\"", key]];
    if (r.location == NSNotFound) return nil;
    NSUInteger i = NSMaxRange(r), n = [seg length], o = 0;
    unichar *buf = (unichar *)malloc(sizeof(unichar) * (n - i + 1));   // decoded text is never longer than the source
    if (!buf) return nil;
    BOOL closed = NO;
    while (i < n) {
        unichar c = [seg characterAtIndex:i++];
        if (c == '"') { closed = YES; break; }
        if (c != '\\') { buf[o++] = c; continue; }
        if (i >= n) break;
        c = [seg characterAtIndex:i++];
        if (c == 'n') buf[o++] = '\n';
        else if (c == 't') buf[o++] = '\t';
        else if (c == 'r') buf[o++] = '\r';
        else if (c == 'u' && i + 4 <= n) {
            unsigned v = 0;
            for (int k = 0; k < 4; k++) {
                unichar h = [seg characterAtIndex:i++];
                v <<= 4;
                if (h >= '0' && h <= '9') v |= h - '0';
                else if (h >= 'a' && h <= 'f') v |= h - 'a' + 10;
                else if (h >= 'A' && h <= 'F') v |= h - 'A' + 10;
            }
            buf[o++] = (unichar)v;
        } else buf[o++] = c;                 // \" \\ \/ and anything else: the character itself
    }
    NSString *out = closed ? [NSString stringWithCharacters:buf length:o] : nil;
    free(buf);
    return [out length] ? out : nil;
}

// Typographic quotes / apostrophes -> the plain ' that Deezer uses (tags often carry U+2019: Guns N' Roses).
NSString *TPFoldQuotes(NSString *s) {
    NSString *quotes = @"\u2018\u2019\u201B\u02BC\u2032\u00B4`";
    NSMutableString *m = nil;
    for (NSUInteger i = 0; i < [s length]; i++) {
        if ([quotes rangeOfString:[s substringWithRange:NSMakeRange(i, 1)]].location != NSNotFound) {
            if (!m) m = [NSMutableString stringWithString:s];
            [m replaceCharactersInRange:NSMakeRange(i, 1) withString:@"'"];
        }
    }
    return m ? m : s;
}

// Names compare ignoring case, accents, width and apostrophes ("Guns N' Roses" == "Guns N Roses").
static NSString *TPLooseName(NSString *s) {
    return [TPFoldQuotes(s) stringByReplacingOccurrencesOfString:@"'" withString:@""];
}

NSString *TPLooseNameKey(NSString *name) { return [TPLooseName(name) lowercaseString]; }

BOOL TPNamesMatch(NSString *a, NSString *b) {
    if (![a length] || ![b length]) return NO;
    return [TPLooseName(a) compare:TPLooseName(b)
                           options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch]
           == NSOrderedSame;
}

// A picture URL from the Deezer API: on Deezer's CDN, and not the placeholder it hands out for artists without a picture
// (https://cdn-images.dzcdn.net/images/artist//250x250-...: the image hash is empty).
static BOOL TPUsablePictureURL(NSString *u) {
    if (![u hasPrefix:@"https://"] && ![u hasPrefix:@"http://"]) return NO;
    if ([u rangeOfString:@"/artist//"].location != NSNotFound) return NO;
    NSString *host = [[[NSURL URLWithString:u] host] lowercaseString];
    return host && ([host isEqualToString:@"dzcdn.net"] || [host hasSuffix:@".dzcdn.net"] ||
                    [host isEqualToString:@"deezer.com"] || [host hasSuffix:@".deezer.com"]);
}

// Synchronous GET (worker thread only). *status is 0 when the request itself failed (offline, TLS, timeout).
NSData *TPHTTPGet(NSString *urlStr, int *status) {
    *status = 0;
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) return nil;
    NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:url
                                                      cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                  timeoutInterval:20];
    [rq setValue:@"Cadenza" forHTTPHeaderField:@"User-Agent"];
    NSURLResponse *resp = nil;
    NSData *d = [NSURLConnection sendSynchronousRequest:rq returningResponse:&resp error:NULL];
    if (!d || ![resp isKindOfClass:[NSHTTPURLResponse class]]) return nil;
    *status = (int)[(NSHTTPURLResponse *)resp statusCode];
    if (*status != 200 || [d length] > 4 * 1024 * 1024) return nil;
    return d;
}

static BOOL TPWriteJPEG(CGImageRef cg, NSString *path) {
    NSMutableData *out = [NSMutableData data];
    CGImageDestinationRef dst = CGImageDestinationCreateWithData((CFMutableDataRef)out, CFSTR("public.jpeg"), 1, NULL);
    if (!dst) return NO;
    NSDictionary *props = [NSDictionary dictionaryWithObject:[NSNumber numberWithFloat:0.85f]
                                                      forKey:(id)kCGImageDestinationLossyCompressionQuality];
    CGImageDestinationAddImage(dst, cg, (CFDictionaryRef)props);
    BOOL ok = CGImageDestinationFinalize(dst) && [out writeToFile:path atomically:YES];
    CFRelease(dst);
    return ok;
}

// Modification time as nanoseconds, 0 when the file is missing. (stat: NSFileManager's attributes build a dictionary and look
// up the owner's name, a lot for something asked per list row.)
static long long TPMTime(NSString *path) {
    struct stat st;
    if (stat([path fileSystemRepresentation], &st) != 0) return 0;
    return (long long)st.st_mtimespec.tv_sec * 1000000000LL + st.st_mtimespec.tv_nsec;
}

static UIImage *TPLoadSquare(NSString *path, int px) {
    CGImageSourceRef src = CGImageSourceCreateWithURL((CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!src) return nil;
    CGImageRef raw = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    CFRelease(src);
    if (!raw) return nil;
    CGImageRef sq = TPCreateSquareImage(raw, px);           // also forces the decode
    CGImageRelease(raw);
    if (!sq) return nil;
    UIImage *img = [UIImage imageWithCGImage:sq];
    CGImageRelease(sq);
    return img;
}

// Downloaded bytes -> 320 px square, or NULL if it is not an image.
static CGImageRef TPCreateSquareFromData(NSData *data) {
    CGImageSourceRef src = CGImageSourceCreateWithData((CFDataRef)data, NULL);
    if (!src) return NULL;
    CGImageRef cg = TPCreateThumbFromSource(src, gPicPx);
    CFRelease(src);
    return cg;
}

#pragma mark - store

@implementation TPArtistImages

+ (TPArtistImages *)shared {
    static TPArtistImages *s = nil;
    if (!s) s = [[TPArtistImages alloc] init];
    return s;
}

+ (BOOL)downloadsEnabled {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    return [ud objectForKey:kDownloadsKey] ? [ud boolForKey:kDownloadsKey] : YES;
}
+ (void)setDownloadsEnabled:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kDownloadsKey];
    [[TPArtistImages shared] forgetLookups];
}

- (id)init {
    if ((self = [super init])) {
        cache = [[NSCache alloc] init];
        [cache setCountLimit:6];
        listCache = [[NSCache alloc] init];
        [listCache setCountLimit:140];
        listStack = [[NSMutableArray alloc] init];
        hashCache = [[NSMutableDictionary alloc] init];
        scale = [[UIScreen mainScreen] scale];
        if (scale < 1.0f) scale = 1.0f;
        gPicPx = (int)ceilf(150.0f * scale);
        stack = [[NSMutableArray alloc] init];
        pending = [[NSMutableSet alloc] init];
        settled = [[NSMutableSet alloc] init];
        failed = [[NSMutableDictionary alloc] init];
        cond = [[NSCondition alloc] init];
        NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
        NSString *base = [dirs count] ? [dirs objectAtIndex:0] : NSTemporaryDirectory();
        dir = [[[base stringByAppendingPathComponent:@TP_SUPPORT_DIR] stringByAppendingPathComponent:@"artists"] retain];
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        for (NSString *n in [fm contentsOfDirectoryAtPath:dir error:NULL])
            if ([[n pathExtension] isEqualToString:@"none"] || [[n pathExtension] isEqualToString:@"nf2"])
                [fm removeItemAtPath:[dir stringByAppendingPathComponent:n] error:NULL];
    }
    return self;
}

- (void)dealloc {
    [cache release]; [listCache release]; [listStack release]; [onDisk release]; [hashCache release]; [listSuffix release]; [stack release]; [pending release]; [settled release]; [failed release]; [cond release]; [dir release];
    [super dealloc];
}

- (NSString *)pathFor:(NSString *)lk ext:(NSString *)ext {
    return [dir stringByAppendingPathComponent:[TPMD5Hex(lk) stringByAppendingPathExtension:ext]];
}

// Marker files next to the picture: .user (chosen by the user, never auto-replaced or cleared),
// .hide (removed by the user: do not download again), .none (Deezer had nothing; asked again after a month).
- (BOOL)exists:(NSString *)p { return [[NSFileManager defaultManager] fileExistsAtPath:p]; }
- (void)touch:(NSString *)p { [@"" writeToFile:p atomically:NO encoding:NSUTF8StringEncoding error:NULL]; }
- (void)drop:(NSString *)p { [[NSFileManager defaultManager] removeItemAtPath:p error:NULL]; }

#pragma mark - public

- (void)enqueueLocked:(NSDictionary *)req {
    [pending addObject:TPKey([req objectForKey:@"name"])];
    [stack addObject:req];
    while ([stack count] > 12) {
        [pending removeObject:TPKey([[stack objectAtIndex:0] objectForKey:@"name"])];
        [stack removeObjectAtIndex:0];
    }
    if (!started) {
        started = YES;
        [NSThread detachNewThreadSelector:@selector(workerMain) toTarget:self withObject:nil];
    }
    [cond signal];
}

- (UIImage *)imageForArtist:(NSString *)name {
    if (![name length]) return nil;
    NSString *lk = TPKey(name);
    UIImage *img = [cache objectForKey:lk];
    if (img) return img;
    [cond lock];
    BOOL skip = [pending containsObject:lk] || [settled containsObject:lk];
    NSDate *f = [failed objectForKey:lk];
    if (f && -[f timeIntervalSinceNow] < kRetryAfter) skip = YES;
    if (!skip) [self enqueueLocked:[NSDictionary dictionaryWithObject:name forKey:@"name"]];
    [cond unlock];
    return nil;
}

- (void)rebuildOnDisk {
    [onDisk release];
    onDisk = [[NSMutableSet alloc] init];
    for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL])
        if ([[n pathExtension] isEqualToString:@"jpg"]) [onDisk addObject:[n stringByDeletingPathExtension]];
}

// md5 of a lower-case name, remembered: list rows ask on every draw and MD5 + hex is not free on an ARM11. Main thread only.
- (NSString *)hashForKey:(NSString *)lk {
    NSString *h = [hashCache objectForKey:lk];
    if (!h) {
        if ([hashCache count] > 4000) [hashCache removeAllObjects];
        h = TPMD5Hex(lk);
        [hashCache setObject:h forKey:lk];
    }
    return h;
}

- (UIImage *)listImageForArtist:(NSString *)name size:(CGFloat)size {
    if (![name length]) return nil;
    NSString *lk = TPKey(name);
    int sz = (int)size;
    if (!listSuffix || sz != listSuffixSize) {
        [listSuffix release];
        listSuffix = [[NSString stringWithFormat:@"|%d", sz] retain];
        listSuffixSize = sz;
        BOOL known = NO;
        for (int i = 0; i < listSizeCount; i++) if (listSizes[i] == sz) known = YES;
        if (!known && listSizeCount < 8) listSizes[listSizeCount++] = sz;
    }
    NSString *key = [lk stringByAppendingString:listSuffix];
    UIImage *img = [listCache objectForKey:key];
    if (img) return img;
    if (!onDisk) [self rebuildOnDisk];
    if (![onDisk containsObject:[self hashForKey:lk]]) return nil;          // nothing downloaded: no work at all
    [cond lock];
    if (![pending containsObject:key]) {
        [pending addObject:key];
        [listStack addObject:[NSDictionary dictionaryWithObjectsAndKeys:name, @"name", key, @"pkey",
                              [NSNumber numberWithFloat:(float)size], @"listSize", nil]];
        while ([listStack count] > 24) {                              // a fast flick: forget what scrolled away
            [pending removeObject:[[listStack objectAtIndex:0] objectForKey:@"pkey"]];
            [listStack removeObjectAtIndex:0];
        }
        if (!started) {
            started = YES;
            [NSThread detachNewThreadSelector:@selector(workerMain) toTarget:self withObject:nil];
        }
        [cond signal];
    }
    [cond unlock];
    return nil;
}

- (BOOL)hasDiskPictureForArtist:(NSString *)name {
    if (![name length]) return NO;
    if (!onDisk) [self rebuildOnDisk];
    return [onDisk containsObject:[self hashForKey:TPKey(name)]];
}

- (void)setListLoadingPaused:(BOOL)paused {
    [cond lock];
    listPaused = paused;
    if (!paused) [cond signal];
    [cond unlock];
}

// main thread: one artist's picture changed (or the whole set, name nil), so its baked circles must be made again. Only that
// artist's: the others on screen keep theirs instead of all being baked again at once.
- (void)picturesChanged:(NSString *)name found:(BOOL)found {
    if ([name length]) {
        NSString *lk = TPKey(name);
        for (int i = 0; i < listSizeCount; i++) [listCache removeObjectForKey:[lk stringByAppendingFormat:@"|%d", listSizes[i]]];
        if (found && onDisk) [onDisk addObject:[self hashForKey:lk]];     // (a removal updates onDisk itself)
    } else {
        [listCache removeAllObjects];
    }
}

- (BOOL)hasPictureForArtist:(NSString *)name {
    if (![name length]) return NO;
    NSString *lk = TPKey(name);
    return [cache objectForKey:lk] != nil || [self exists:[self pathFor:lk ext:@"jpg"]];
}

- (UIImage *)imageForArtistNow:(NSString *)name {
    if (![name length]) return nil;
    NSString *lk = TPKey(name);
    UIImage *img = [cache objectForKey:lk];
    if (img) return img;
    if (![self hasDiskPictureForArtist:name]) return nil;
    img = TPLoadSquare([self pathFor:lk ext:@"jpg"], gPicPx);
    if (img) [cache setObject:img forKey:lk];
    return img;
}

- (void)setUserImage:(UIImage *)image forArtist:(NSString *)name {
    if (!image || ![name length]) return;
    [cond lock];
    [settled removeObject:TPKey(name)];
    [self enqueueLocked:[NSDictionary dictionaryWithObjectsAndKeys:name, @"name", image, @"image", nil]];
    [cond unlock];
}

- (void)redownloadPictureForArtist:(NSString *)name {
    if (![name length]) return;
    NSString *lk = TPKey(name);
    [cond lock];
    [settled removeObject:lk];
    [failed removeObjectForKey:lk];
    [self enqueueLocked:[NSDictionary dictionaryWithObjectsAndKeys:name, @"name", [NSNumber numberWithBool:YES], @"force", nil]];
    [cond unlock];
}

- (void)removePictureForArtist:(NSString *)name {
    if (![name length]) return;
    NSString *lk = TPKey(name);
    [self drop:[self pathFor:lk ext:@"jpg"]];
    [self drop:[self pathFor:lk ext:@"thm"]];
    [self drop:[self pathFor:lk ext:@"user"]];
    [self drop:[self pathFor:lk ext:kNoneExt]];
    [self touch:[self pathFor:lk ext:@"hide"]];
    [cache removeObjectForKey:lk];
    [onDisk removeObject:[self hashForKey:lk]];
    [cond lock];
    [settled addObject:lk];
    [cond unlock];
    [self postChange:name];
}

- (void)forgetLookups {
    [cond lock];
    [settled removeAllObjects];
    [failed removeAllObjects];
    [cond unlock];
}

- (void)purgeMemory { [cache removeAllObjects]; [listCache removeAllObjects]; }
- (void)themeChanged { [listCache removeAllObjects]; }

- (void)clearDownloaded {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *n in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
        NSString *ext = [n pathExtension];
        NSString *p = [dir stringByAppendingPathComponent:n];
        if ([ext isEqualToString:kNoneExt] || [ext isEqualToString:@"none"]) {
            [fm removeItemAtPath:p error:NULL];
        } else if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"thm"]) {   // thm = small copy for list rows
            NSString *user = [[p stringByDeletingPathExtension] stringByAppendingPathExtension:@"user"];
            if (![fm fileExistsAtPath:user]) [fm removeItemAtPath:p error:NULL];
        }
    }
    [cache removeAllObjects];
    [listCache removeAllObjects];
    [onDisk release]; onDisk = nil;                  // listed again on demand
    [self forgetLookups];
    [[NSNotificationCenter defaultCenter] postNotificationName:TPArtistImageDidChangeNotification object:self userInfo:nil];
}

- (unsigned long long)downloadedSize {
    unsigned long long total = 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *n in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
        if (![[n pathExtension] isEqualToString:@"jpg"]) continue;
        NSString *p = [dir stringByAppendingPathComponent:n];
        if ([fm fileExistsAtPath:[[p stringByDeletingPathExtension] stringByAppendingPathExtension:@"user"]]) continue;
        total += [[[fm attributesOfItemAtPath:p error:NULL] objectForKey:NSFileSize] unsignedLongLongValue];
    }
    return total;
}

#pragma mark - worker

- (void)workerMain {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    [NSThread setThreadPriority:0.3];
    for (;;) {
        NSAutoreleasePool *p2 = [[NSAutoreleasePool alloc] init];
        [cond lock];
        while ([stack count] == 0 && ([listStack count] == 0 || listPaused)) [cond wait];
        NSMutableArray *from = [stack count] ? stack : listStack;       // explicit requests first, then list pictures
        NSDictionary *req = [[from lastObject] retain];
        [from removeLastObject];
        [cond unlock];
        if ([req objectForKey:@"listSize"]) [self processList:req]; else [self process:req];
        [req release];
        [p2 drain];
    }
    [pool drain];
}

typedef enum { TPLookupFound, TPLookupNothing, TPLookupSkipped, TPLookupNetworkFailed } TPLookupResult;

- (void)finish:(NSString *)name result:(TPLookupResult)res {
    [self finish:name result:res forced:NO];
}

- (void)finish:(NSString *)name result:(TPLookupResult)res forced:(BOOL)forced {
    NSString *lk = TPKey(name);
    [cond lock];
    [pending removeObject:lk];
    if (res == TPLookupNothing) [settled addObject:lk];
    if (res == TPLookupNetworkFailed) [failed setObject:[NSDate date] forKey:lk];
    else [failed removeObjectForKey:lk];
    [cond unlock];
    if (res == TPLookupFound || forced) {
        NSString *r = res == TPLookupFound ? @"found" : (res == TPLookupNetworkFailed ? @"network" : @"nothing");
        [self performSelectorOnMainThread:@selector(postChangeInfo:)
                               withObject:[NSDictionary dictionaryWithObjectsAndKeys:name, @"name", r, @"result", nil]
                            waitUntilDone:NO];
    }
}

- (void)postChange:(NSString *)name {          // (only used when a picture was removed)
    [self picturesChanged:name found:NO];
    [[NSNotificationCenter defaultCenter] postNotificationName:TPArtistImageDidChangeNotification object:self
                                                      userInfo:[NSDictionary dictionaryWithObject:name forKey:@"name"]];
}
- (void)postListLoaded:(NSString *)name {
    [[NSNotificationCenter defaultCenter] postNotificationName:TPArtistListImageDidLoadNotification object:self
                                                      userInfo:[NSDictionary dictionaryWithObject:name forKey:@"name"]];
}
- (void)postChangeInfo:(NSDictionary *)info {
    [self picturesChanged:[info objectForKey:@"name"] found:[[info objectForKey:@"result"] isEqualToString:@"found"]];
    [[NSNotificationCenter defaultCenter] postNotificationName:TPArtistImageDidChangeNotification object:self userInfo:info];
}

// A list-row picture: read the saved JPEG and bake the circle. Never touches the network.
- (void)processList:(NSDictionary *)req {
    NSString *name = [req objectForKey:@"name"];
    NSString *key = [req objectForKey:@"pkey"];
    NSString *lk = TPKey(name);
    UIImage *sq = [cache objectForKey:lk];                  // the full picture is already decoded: use it
    if (!sq) {
        // The small copy (~5x less to decode on a 2G) is used when it is at least as new as the full picture; otherwise
        // (older pictures, or a replaced one) it is made now, from the full one, for next time.
        NSString *jpg = [self pathFor:lk ext:@"jpg"], *thm = [self pathFor:lk ext:@"thm"];
        long long tj = TPMTime(jpg), tt = TPMTime(thm);
        if (tj && tt && tt >= tj) sq = TPLoadSquare(thm, kListPx);
        if (!sq) {
            UIImage *full = TPLoadSquare(jpg, gPicPx);
            if (full && full.CGImage) {
                CGImageRef small = TPCreateSquareImage(full.CGImage, kListPx);
                if (small) { TPWriteJPEG(small, thm); CGImageRelease(small); }
            }
            sq = full;
        }
    }
    NSInteger gen = [TPTheme generation];                 // a theme switch while baking: drop the result (old gloss)
    UIImage *baked = sq ? [TPTheme bakedArt:sq size:[[req objectForKey:@"listSize"] floatValue] circle:YES radius:0 scale:scale] : nil;
    if (baked && gen == [TPTheme generation]) [listCache setObject:baked forKey:key];
    [cond lock];
    [pending removeObject:key];
    [cond unlock];
    if (baked) [self performSelectorOnMainThread:@selector(postListLoaded:) withObject:name waitUntilDone:NO];
}

- (void)process:(NSDictionary *)req {
    NSString *name = [req objectForKey:@"name"];
    NSString *lk = TPKey(name);
    NSString *jpg = [self pathFor:lk ext:@"jpg"];
    NSString *userMark = [self pathFor:lk ext:@"user"];
    NSString *hideMark = [self pathFor:lk ext:@"hide"];
    NSString *noneMark = [self pathFor:lk ext:kNoneExt];

    // 0. explicit "download again": a found picture replaces whatever is there (even the user's own)
    if ([[req objectForKey:@"force"] boolValue]) {
        TPLookupResult r = [self download:name];
        if (r == TPLookupFound) { [self drop:userMark]; [self drop:hideMark]; }
        [self finish:name result:r forced:YES];
        return;
    }

    // 1. the user picked a picture
    UIImage *picked = [req objectForKey:@"image"];
    if (picked) {
        CGSize sz = picked.size;
        if (sz.width < 1 || sz.height < 1) { [self finish:name result:TPLookupSkipped]; return; }
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(gPicPx, gPicPx), YES, 1.0f);
        CGContextSetInterpolationQuality(UIGraphicsGetCurrentContext(), kCGInterpolationHigh);
        CGFloat s = (CGFloat)gPicPx / (sz.width < sz.height ? sz.width : sz.height);
        [picked drawInRect:CGRectMake((gPicPx - sz.width * s) / 2, (gPicPx - sz.height * s) / 2, sz.width * s, sz.height * s)];
        UIImage *sq = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (!sq || !sq.CGImage || !TPWriteJPEG(sq.CGImage, jpg)) { [self finish:name result:TPLookupSkipped]; return; }
        [self touch:userMark];
        [self drop:hideMark];
        [self drop:noneMark];
        [cache setObject:sq forKey:lk];
        [self finish:name result:TPLookupFound];
        return;
    }

    // 2. already on disk (downloaded earlier, or the user's)
    if ([self exists:jpg]) {
        UIImage *img = TPLoadSquare(jpg, gPicPx);
        if (img) {
            [cache setObject:img forKey:lk];
            [self finish:name result:TPLookupFound];
            return;
        }
        [self drop:jpg];                           // unreadable: forget it and look again
    }

    // 3. no download wanted or needed
    if ([self exists:hideMark] || ![TPArtistImages downloadsEnabled]) { [self finish:name result:TPLookupSkipped]; return; }
    if ([self exists:noneMark]) {
        NSDate *m = [[[NSFileManager defaultManager] attributesOfItemAtPath:noneMark error:NULL] objectForKey:NSFileModificationDate];
        if (m && -[m timeIntervalSinceNow] < kNoneMaxAge) { [self finish:name result:TPLookupNothing]; return; }
    }

    // 4. ask Deezer
    [self finish:name result:[self download:name] forced:NO];
}

// Asks Deezer for `name`'s picture and stores it (at most one search per kMinGap). Worker thread.
- (TPLookupResult)download:(NSString *)name {
    NSString *lk = TPKey(name);
    NSString *jpg = [self pathFor:lk ext:@"jpg"];
    NSString *noneMark = [self pathFor:lk ext:kNoneExt];
    NSTimeInterval wait = lastNet + kMinGap - [NSDate timeIntervalSinceReferenceDate];
    if (wait > 0) [NSThread sleepForTimeInterval:wait];
    lastNet = [NSDate timeIntervalSinceReferenceDate];

    int status = 0;
    NSDictionary *info = TPDeezerFindArtist(name, &status);      // shared with the top songs: one search per artist
    if (!info) {
        if (status == 0) return TPLookupNetworkFailed;
        [self touch:noneMark];
        return TPLookupNothing;
    }

    // the picture: the smallest rendition that is sharp at the display size (250 px on a non-retina screen, 500 px on retina),
    // the other one if that one is missing
    BOOL big = scale > 1.0f;
    NSArray *keys = [NSArray arrayWithObjects:big ? @"picture_big" : @"picture_medium", big ? @"picture_medium" : @"picture_big", nil];
    CGImageRef cg = NULL;
    BOOL reached = NO, tried = NO;
    for (NSString *k in keys) {
        NSString *u = [info objectForKey:k];
        if (!TPUsablePictureURL(u)) continue;
        tried = YES;
        NSData *d = TPDeezerGetURL(u, &status);
        if (status != 0) reached = YES;
        if (!d) continue;
        cg = TPCreateSquareFromData(d);
        if (cg) break;
    }
    if (!cg) {
        if (tried && !reached) return TPLookupNetworkFailed;
        [self touch:noneMark];
        return TPLookupNothing;
    }
    BOOL wrote = TPWriteJPEG(cg, jpg);
    UIImage *img = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    if (!wrote) return TPLookupSkipped;
    [self drop:noneMark];
    [cache setObject:img forKey:lk];
    return TPLookupFound;
}

@end
