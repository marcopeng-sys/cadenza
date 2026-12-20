#import "TPArtwork.h"
#import "TPBuildConfig.h"
#import "TPLibrary.h"
#import "TPTags.h"
#import "TPViews.h"
#import "TPTheme.h"
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>

NSString *const TPArtworkDidLoadNotification = @"TPArtworkDidLoad";

static const CGFloat kThumbPoints = 160.0f;
static const CGFloat kLargePoints = 300.0f;

static NSString *TPMD5(NSString *s) {
    const char *c = [s UTF8String];
    unsigned char d[CC_MD5_DIGEST_LENGTH];
    CC_MD5(c, (CC_LONG)strlen(c), d);
    char out[33];
    for (int i = 0; i < 16; i++) sprintf(out + 2 * i, "%02x", d[i]);
    return [NSString stringWithUTF8String:out];
}

// Draws `src` aspect-filled into a fresh px x px opaque BGRA bitmap and wraps it as a UIImage.
CGImageRef TPCreateSquareImage(CGImageRef src, int px) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, px, px, 8, 0, cs, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGFloat w = (CGFloat)CGImageGetWidth(src), h = (CGFloat)CGImageGetHeight(src);
    CGFloat s = (CGFloat)px / (w < h ? w : h);
    CGFloat dw = w * s, dh = h * s;
    CGContextDrawImage(ctx, CGRectMake(((CGFloat)px - dw) / 2, ((CGFloat)px - dh) / 2, dw, dh), src);
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return out;
}

CGImageRef TPCreateThumbFromSource(CGImageSourceRef src, int px) {
    if (!src) return NULL;
    NSDictionary *opts = [NSDictionary dictionaryWithObjectsAndKeys:
                          (id)kCFBooleanTrue, (id)kCGImageSourceCreateThumbnailFromImageAlways,
                          (id)kCFBooleanTrue, (id)kCGImageSourceCreateThumbnailWithTransform,
                          [NSNumber numberWithInt:px], (id)kCGImageSourceThumbnailMaxPixelSize,
                          nil];
    CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, (CFDictionaryRef)opts);
    if (!thumb) return NULL;
    CGImageRef sq = TPCreateSquareImage(thumb, px);
    CGImageRelease(thumb);
    return sq;
}

@implementation TPArtworkStore

+ (TPArtworkStore *)shared {
    static TPArtworkStore *s = nil;
    if (!s) s = [[TPArtworkStore alloc] init];
    return s;
}

- (id)init {
    if ((self = [super init])) {
        thumbCache = [[NSCache alloc] init];
        [thumbCache setCountLimit:90];
        largeCache = [[NSCache alloc] init];
        [largeCache setCountLimit:3];
        smallCache = [[NSCache alloc] init];
        [smallCache setCountLimit:160];
        cardCache = [[NSCache alloc] init];
        [cardCache setCountLimit:96];
        stack = [[NSMutableArray alloc] init];
        lowStack = [[NSMutableArray alloc] init];
        pending = [[NSMutableSet alloc] init];
        dropped = [[NSMutableSet alloc] init];
        missing = [[NSMutableSet alloc] init];
        cond = [[NSCondition alloc] init];
        scale = [[UIScreen mainScreen] scale];
        if (scale < 1.0f) scale = 1.0f;
        NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
        NSString *base = [dirs count] ? [dirs objectAtIndex:0] : NSTemporaryDirectory();
        dir = [[[base stringByAppendingPathComponent:@TP_SUPPORT_DIR] stringByAppendingPathComponent:@"art"] retain];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    return self;
}

- (void)dealloc {
    [thumbCache release]; [largeCache release]; [cardCache release]; [smallCache release]; [stack release]; [lowStack release]; [pending release]; [dropped release];
    [missing release]; [cond release]; [dir release];
    [super dealloc];
}

#pragma mark - public

// Queues a request (cond must be held). Only the newest requests matter: a fast flick through the list would
// otherwise leave the worker busy with covers that scrolled away long ago, so the oldest ones are dropped. A dropped
// request is remembered: once the worker has caught up, the views showing that album are told to redraw, which asks
// again for whatever is still on screen. (Without this, the first start after the app was closed - empty caches, the
// shelves alone want ~60 covers - left whole rows blank until something happened to redraw them.)
- (void)enqueueLocked:(NSDictionary *)req { [self enqueueLocked:req background:NO]; }

// Starts the loader thread on the first request (cond must be held).
- (void)startWorkersLocked {
    if (started) return;
    started = YES;
    [NSThread detachNewThreadSelector:@selector(workerMain) toTarget:self withObject:nil];
}

- (void)enqueueLocked:(NSDictionary *)req background:(BOOL)bg {
    [pending addObject:[req objectForKey:@"key"]];
    if (bg) {
        [lowStack addObject:req];
        while ([lowStack count] > 120) {
            NSDictionary *old = [lowStack objectAtIndex:0];
            [pending removeObject:[old objectForKey:@"key"]];
            NSString *ak = [old objectForKey:@"album"];
            if (ak) [dropped addObject:ak];
            [lowStack removeObjectAtIndex:0];
        }
        [self startWorkersLocked];
        [cond signal];
        return;
    }
    [stack addObject:req];
    while ([stack count] > 24) {
        NSDictionary *old = [stack objectAtIndex:0];
        [pending removeObject:[old objectForKey:@"key"]];
        NSString *ak = [old objectForKey:@"album"];
        if (ak) [dropped addObject:ak];
        [stack removeObjectAtIndex:0];
    }
    [self startWorkersLocked];
    [cond signal];
}

- (UIImage *)cachedForAlbum:(TPAlbum *)album large:(BOOL)large {
    if (!album) return nil;
    NSString *key = [album.key stringByAppendingString:(large ? @"|l" : @"|t")];
    UIImage *img = [(large ? largeCache : thumbCache) objectForKey:key];
    if (img) return img;
    if ([missing containsObject:album.key]) return nil;
    [cond lock];
    BOOL already = [pending containsObject:key];
    if (!already) {
        TPTrack *t = [album artworkTrack];
        if (t) {
            [self enqueueLocked:[NSDictionary dictionaryWithObjectsAndKeys:
                                 key, @"key",
                                 album.key, @"album",
                                 t.path, @"path",
                                 [NSNumber numberWithBool:t.hasArtwork], @"embedded",
                                 [NSNumber numberWithBool:large], @"large", nil]];
        }
    }
    [cond unlock];
    return nil;
}

static NSString *TPSmallSuffix(int size, BOOL circle) {
    static NSMutableDictionary *cache = nil;         // main thread only
    if (!cache) cache = [[NSMutableDictionary alloc] init];
    NSNumber *k = [NSNumber numberWithInt:size * 2 + (circle ? 1 : 0)];
    NSString *s = [cache objectForKey:k];
    if (!s) {
        s = [NSString stringWithFormat:@"|s%d%@", size, circle ? @"c" : @""];
        [cache setObject:s forKey:k];
    }
    return s;
}

- (UIImage *)smallForAlbum:(TPAlbum *)album size:(CGFloat)size circle:(BOOL)circle {
    return [self smallForAlbum:album size:size circle:circle background:NO];
}

- (UIImage *)smallForAlbum:(TPAlbum *)album size:(CGFloat)size circle:(BOOL)circle background:(BOOL)background {
    if (!album) return nil;
    NSString *key = [album.key stringByAppendingString:TPSmallSuffix((int)size, circle)];
    UIImage *img = [smallCache objectForKey:key];
    if (img) return img;
    [cond lock];
    if ([pending containsObject:key]) {
        if (!background) {
            // asked for again while visible, but still waiting in the background queue: move it to the front
            for (NSUInteger i = 0; i < [lowStack count]; i++) {
                NSDictionary *r = [lowStack objectAtIndex:i];
                if ([[r objectForKey:@"key"] isEqualToString:key]) {
                    [r retain];
                    [lowStack removeObjectAtIndex:i];
                    [stack addObject:r];
                    [r release];
                    [cond signal];
                    break;
                }
            }
        }
    } else {
        TPTrack *t = [album artworkTrack];
        if (t) {
            [self enqueueLocked:[NSDictionary dictionaryWithObjectsAndKeys:
                                 key, @"key",
                                 album.key, @"album",
                                 t.path, @"path",
                                 [NSNumber numberWithBool:t.hasArtwork], @"embedded",
                                 [NSNumber numberWithBool:NO], @"large",
                                 [NSNumber numberWithBool:YES], @"small",
                                 [NSNumber numberWithFloat:(float)size], @"side",
                                 [NSNumber numberWithBool:circle], @"circle", nil]
                       background:background];
        }
    }
    [cond unlock];
    return nil;
}

- (UIImage *)cardForAlbum:(TPAlbum *)album side:(CGFloat)side {
    return [self cardForAlbum:album side:side caption:nil];
}

- (UIImage *)cardForAlbum:(TPAlbum *)album side:(CGFloat)side caption:(NSString *)caption {
    return [self cardForAlbum:album side:side caption:caption background:NO];
}

- (UIImage *)cardForAlbum:(TPAlbum *)album side:(CGFloat)side caption:(NSString *)caption background:(BOOL)background {
    if (!album) return nil;
    // one card per album, size and caption: the grid, the artist page's shelf and its year captions all differ
    NSString *cardKey = [NSString stringWithFormat:@"%@|c%d%@", album.key, (int)side, caption ? @"y" : @""];
    UIImage *img = [cardCache objectForKey:cardKey];
    if (img) return img;
    NSString *key = [cardKey stringByAppendingString:@"|p"];                                   // key in `pending`
    [cond lock];
    if ([pending containsObject:key]) {
        if (!background) {
            for (NSUInteger i = 0; i < [lowStack count]; i++) {                                // visible now: out of the background lane
                NSDictionary *r = [lowStack objectAtIndex:i];
                if ([[r objectForKey:@"key"] isEqualToString:key]) {
                    [r retain];
                    [lowStack removeObjectAtIndex:i];
                    [stack addObject:r];
                    [r release];
                    [cond signal];
                    break;
                }
            }
        }
    } else {
        TPTrack *t = [album artworkTrack];
        if (t) {
            [self enqueueLocked:[NSDictionary dictionaryWithObjectsAndKeys:
                                 key, @"key",
                                 album.key, @"album",
                                 t.path, @"path",
                                 [NSNumber numberWithBool:t.hasArtwork], @"embedded",
                                 [NSNumber numberWithBool:NO], @"large",
                                 [NSNumber numberWithBool:YES], @"card",
                                 [NSNumber numberWithFloat:(float)side], @"side",
                                 album.title ? album.title : @"", @"title",
                                 caption ? caption : (album.artist ? album.artist : @""), @"artist",
                                 cardKey, @"cardKey", nil]
                       background:background];
        }
    }
    [cond unlock];
    return nil;
}

- (UIImage *)thumbForAlbum:(TPAlbum *)album { return [self cachedForAlbum:album large:NO]; }
- (UIImage *)largeForAlbum:(TPAlbum *)album { return [self cachedForAlbum:album large:YES]; }

- (BOOL)albumHasNoArtwork:(TPAlbum *)album {
    return album && [missing containsObject:album.key];
}

- (void)setBackgroundPaused:(BOOL)paused {
    [cond lock];
    bgPaused = paused;
    if (!paused) [cond signal];
    [cond unlock];
}

- (void)purgeMemory {
    [thumbCache removeAllObjects];
    [largeCache removeAllObjects];
    [cardCache removeAllObjects];
    [smallCache removeAllObjects];
}

- (void)themeChanged {
    [cardCache removeAllObjects];
    [smallCache removeAllObjects];
}

- (void)clearDiskCache {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *n in [fm contentsOfDirectoryAtPath:dir error:NULL])
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:n] error:NULL];
    [missing removeAllObjects];
    [self purgeMemory];
}

- (unsigned long long)diskCacheSize {
    unsigned long long total = 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *n in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
        NSDictionary *a = [fm attributesOfItemAtPath:[dir stringByAppendingPathComponent:n] error:NULL];
        total += [[a objectForKey:NSFileSize] unsignedLongLongValue];
    }
    return total;
}

#pragma mark - worker

- (void)workerMain {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    [NSThread setThreadPriority:0.35];
    for (;;) {
        NSAutoreleasePool *p2 = [[NSAutoreleasePool alloc] init];
        [cond lock];
        while ([stack count] == 0 && ([lowStack count] == 0 || bgPaused)) [cond wait];
        // what is on screen first; covers nobody can see yet (offscreen shelf tiles) only when nothing else is waiting
        NSMutableArray *from = [stack count] ? stack : lowStack;
        NSDictionary *req = [[from lastObject] retain];
        [from removeLastObject];
        [cond unlock];
        [NSThread setThreadPriority:from == lowStack ? 0.1 : 0.35];      // work nobody waits for yields to the main thread
        [self process:req];
        [req release];
        // caught up: let the views whose requests were dropped ask again (they only do if they are still on screen)
        NSArray *redo = nil;
        [cond lock];
        if ([stack count] == 0 && [lowStack count] == 0 && [dropped count]) {
            redo = [[dropped allObjects] retain];
            [dropped removeAllObjects];
        }
        [cond unlock];
        if (redo) {
            for (NSString *ak in redo) [self performSelectorOnMainThread:@selector(postLoaded:) withObject:ak waitUntilDone:NO];
            [redo release];
        }
        [p2 drain];
    }
    [pool drain];
}

- (NSData *)folderArtworkForTrackPath:(NSString *)path {
    NSString *d = [path stringByDeletingLastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *names = [fm contentsOfDirectoryAtPath:d error:NULL];
    NSArray *prefixes = [NSArray arrayWithObjects:@"cover", @"folder", @"front", @"album", nil];
    for (NSString *prefix in prefixes) {
        for (NSString *n in names) {
            NSString *l = [n lowercaseString];
            if (![l hasPrefix:prefix]) continue;
            NSString *ext = [l pathExtension];
            if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"] || [ext isEqualToString:@"png"]) {
                NSData *data = [NSData dataWithContentsOfFile:[d stringByAppendingPathComponent:n]];
                if (data) return data;
            }
        }
    }
    return nil;
}

- (void)process:(NSDictionary *)req {
    NSString *key = [req objectForKey:@"key"];
    NSString *albumKey = [req objectForKey:@"album"];
    NSString *path = [req objectForKey:@"path"];
    BOOL large = [[req objectForKey:@"large"] boolValue];
    // a derived image (album-grid card or list-row art) is wanted, built from the thumbnail
    BOOL card = [[req objectForKey:@"card"] boolValue] || [[req objectForKey:@"small"] boolValue];
    int px = (int)((large ? kLargePoints : kThumbPoints) * scale);

    // The thumbnail is already decoded (another request for this album, e.g. its shelf tile and its grid card, got
    // there first): build from it instead of reading and decoding the file again.
    if (card && !large) {
        UIImage *have = [thumbCache objectForKey:[albumKey stringByAppendingString:@"|t"]];
        if (have) {
            [self buildCard:req art:have];
            [self finished:key albumKey:albumKey];
            return;
        }
    }

    NSString *file = [dir stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"%@_%d.jpg", TPMD5(albumKey), px]];
    NSString *noneMarker = [dir stringByAppendingPathComponent:
                            [NSString stringWithFormat:@"%@.none", TPMD5(albumKey)]];
    NSFileManager *fm = [NSFileManager defaultManager];

    CGImageRef cg = NULL;
    BOOL fromDisk = NO;

    if ([fm fileExistsAtPath:file]) {
        NSURL *url = [NSURL fileURLWithPath:file];
        CGImageSourceRef src = CGImageSourceCreateWithURL((CFURLRef)url, NULL);
        if (src) {
            CGImageRef raw = CGImageSourceCreateImageAtIndex(src, 0, NULL);
            if (raw) {
                cg = TPCreateSquareImage(raw, px);   // force decode into a plain bitmap
                CGImageRelease(raw);
                fromDisk = (cg != NULL);
            }
            CFRelease(src);
        }
    } else if ([fm fileExistsAtPath:noneMarker]) {
        if (card) [self buildCard:req art:nil];
        [self finishMissing:key albumKey:albumKey];
        return;
    }

    if (!cg) {
        NSData *data = nil;
        if ([[req objectForKey:@"embedded"] boolValue]) data = TPReadArtworkForPath(path);
        if (!data) data = [self folderArtworkForTrackPath:path];
        if (data) {
            CGImageSourceRef src = CGImageSourceCreateWithData((CFDataRef)data, NULL);
            cg = TPCreateThumbFromSource(src, px);
            if (src) CFRelease(src);
        }
        if (!cg) {
            [@"" writeToFile:noneMarker atomically:NO encoding:NSUTF8StringEncoding error:NULL];
            if (card) [self buildCard:req art:nil];
            [self finishMissing:key albumKey:albumKey];
            return;
        }
    }

    if (!fromDisk) {
        // persist as JPEG so the next launch is a tiny file read
        NSMutableData *out = [NSMutableData data];
        CGImageDestinationRef dst = CGImageDestinationCreateWithData((CFMutableDataRef)out, CFSTR("public.jpeg"), 1, NULL);
        if (dst) {
            NSDictionary *props = [NSDictionary dictionaryWithObject:[NSNumber numberWithFloat:0.82f]
                                                              forKey:(id)kCGImageDestinationLossyCompressionQuality];
            CGImageDestinationAddImage(dst, cg, (CFDictionaryRef)props);
            if (CGImageDestinationFinalize(dst)) [out writeToFile:file atomically:YES];
            CFRelease(dst);
        }
    }

    UIImage *img = [UIImage imageWithCGImage:cg scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    if (card) {
        [thumbCache setObject:img forKey:[albumKey stringByAppendingString:@"|t"]];
        [self buildCard:req art:img];
    } else {
        [(large ? largeCache : thumbCache) setObject:img forKey:key];
    }
    [self finished:key albumKey:albumKey];
}

- (void)buildCard:(NSDictionary *)req art:(UIImage *)art {
    // A theme switch while this is being drawn would leave a card in the old colours in the cache: drop it instead
    // (the views ask again when the finished-notification redraws them).
    NSInteger gen = [TPTheme generation];
    if ([[req objectForKey:@"small"] boolValue]) {
        UIImage *s = [TPTheme bakedArt:art size:[[req objectForKey:@"side"] floatValue]
                                circle:[[req objectForKey:@"circle"] boolValue]
                                radius:([[req objectForKey:@"side"] floatValue] >= 80 ? 6 : 4) scale:scale];
        if (s && gen == [TPTheme generation]) [smallCache setObject:s forKey:[req objectForKey:@"key"]];
        return;
    }
    UIImage *img = [TPAlbumGridRowView renderCardWithArt:art
                                                   title:[req objectForKey:@"title"]
                                                  artist:[req objectForKey:@"artist"]
                                                    side:[[req objectForKey:@"side"] floatValue]
                                                   scale:scale];
    if (img && gen == [TPTheme generation]) [cardCache setObject:img forKey:[req objectForKey:@"cardKey"]];
}

- (void)finishMissing:(NSString *)key albumKey:(NSString *)albumKey {
    [self performSelectorOnMainThread:@selector(markMissing:) withObject:albumKey waitUntilDone:NO];
    [self finished:key albumKey:albumKey];
}

- (void)markMissing:(NSString *)albumKey {
    [missing addObject:albumKey];
}

- (void)finished:(NSString *)key albumKey:(NSString *)albumKey {
    [cond lock];
    [pending removeObject:key];
    [cond unlock];
    [self performSelectorOnMainThread:@selector(postLoaded:) withObject:albumKey waitUntilDone:NO];
}

- (void)postLoaded:(NSString *)albumKey {
    [[NSNotificationCenter defaultCenter] postNotificationName:TPArtworkDidLoadNotification
                                                        object:self
                                                      userInfo:[NSDictionary dictionaryWithObject:albumKey forKey:@"key"]];
}

#pragma mark - colours

+ (UIColor *)averageColorOfImage:(UIImage *)img {
    if (!img || !img.CGImage) return nil;
    unsigned char px[4] = {0, 0, 0, 0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake(0, 0, 1, 1), img.CGImage);
    CGContextRelease(ctx);
    return [UIColor colorWithRed:px[0] / 255.0f green:px[1] / 255.0f blue:px[2] / 255.0f alpha:1.0f];
}
@end
