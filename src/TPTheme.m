#import "TPTheme.h"
#import "TPThemeData.h"

NSString *const TPThemeDidChangeNotification = @"TPThemeDidChange";

void TPAddRoundedRect(CGContextRef ctx, CGRect r, CGFloat radius) {
    CGFloat minx = CGRectGetMinX(r), midx = CGRectGetMidX(r), maxx = CGRectGetMaxX(r);
    CGFloat miny = CGRectGetMinY(r), midy = CGRectGetMidY(r), maxy = CGRectGetMaxY(r);
    CGContextMoveToPoint(ctx, minx, midy);
    CGContextAddArcToPoint(ctx, minx, miny, midx, miny, radius);
    CGContextAddArcToPoint(ctx, maxx, miny, maxx, midy, radius);
    CGContextAddArcToPoint(ctx, maxx, maxy, midx, maxy, radius);
    CGContextAddArcToPoint(ctx, minx, maxy, minx, midy, radius);
    CGContextClosePath(ctx);
}

static NSMutableDictionary *sIconCache = nil;
static NSRecursiveLock *sIconLock = nil;           // icons and placeholder art are drawn by the main thread and the artwork worker
static NSMutableDictionary *sGlossCache = nil;      // glass images, main thread only

// Each theme's UIColors are built the first time it is selected and then kept for good (a handful of small objects),
// so switching is one pointer assignment and worker threads that are mid-render never hold a freed colour.
static UIColor **sPalettes[kThemeCount];
static UIColor **sColors = NULL;        // the active theme's palette, indexed by TPColorID
static int sCurrent = 0;
static NSInteger sGeneration = 0;

static NSString *const kThemeDefaultsKey = @"TPThemeID";

static UIColor **TPPaletteFor(int idx) {
    if (!sPalettes[idx]) {
        UIColor **p = (UIColor **)calloc(TPColorCount, sizeof(UIColor *));
        for (int i = 0; i < TPColorCount; i++) {
            const TPColorSpec *c = &kThemes[idx].c[i];
            p[i] = [[UIColor colorWithRed:c->r / 255.0f green:c->g / 255.0f blue:c->b / 255.0f alpha:c->a] retain];
        }
        sPalettes[idx] = p;
    }
    return sPalettes[idx];
}

// r,g,b,a (0..1) of a colour of the active theme, for gradients and raw CGContext colour calls.
static void TPComps(TPColorID id, CGFloat out[4]) {
    const TPColorSpec *c = &kThemes[sCurrent].c[id];
    out[0] = c->r / 255.0f; out[1] = c->g / 255.0f; out[2] = c->b / 255.0f; out[3] = c->a;
}

@implementation TPTheme

+ (UIImage *)trashIconWithColor:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24, 24), NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGContextSetStrokeColorWithColor(ctx, color.CGColor);
        CGContextSetLineWidth(ctx, 1.75);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        CGContextMoveToPoint(ctx, 3.5, 6.5);
        CGContextAddLineToPoint(ctx, 20.5, 6.5);
        CGContextMoveToPoint(ctx, 9, 6.5);
        CGContextAddLineToPoint(ctx, 9, 3.5);
        CGContextAddLineToPoint(ctx, 15, 3.5);
        CGContextAddLineToPoint(ctx, 15, 6.5);
        CGContextMoveToPoint(ctx, 5.5, 6.5);
        CGContextAddLineToPoint(ctx, 6.7, 20.5);
        CGContextAddLineToPoint(ctx, 17.3, 20.5);
        CGContextAddLineToPoint(ctx, 18.5, 6.5);
        CGContextMoveToPoint(ctx, 10, 10);
        CGContextAddLineToPoint(ctx, 10, 17);
        CGContextMoveToPoint(ctx, 14, 10);
        CGContextAddLineToPoint(ctx, 14, 17);
        CGContextStrokePath(ctx);
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

+ (UIImage *)favoriteIconWithColor:(UIColor *)color filled:(BOOL)filled {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGContextSetStrokeColorWithColor(ctx, color.CGColor);
        CGContextSetFillColorWithColor(ctx, color.CGColor);
        CGContextSetLineWidth(ctx, 1.65);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        CGContextMoveToPoint(ctx, 11, 19);
        CGContextAddCurveToPoint(ctx, 9, 17, 1.5, 12.5, 1.5, 7.8);
        CGContextAddCurveToPoint(ctx, 1.5, 2.5, 8.2, 1, 11, 6.2);
        CGContextAddCurveToPoint(ctx, 13.8, 1, 20.5, 2.5, 20.5, 7.8);
        CGContextAddCurveToPoint(ctx, 20.5, 12.5, 13, 17, 11, 19);
        CGContextClosePath(ctx);
        if (filled) CGContextFillPath(ctx);
        else CGContextStrokePath(ctx);
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

+ (void)initialize {
    if (self != [TPTheme class]) return;
    sIconCache = [[NSMutableDictionary alloc] init];
    sIconLock = [[NSRecursiveLock alloc] init];
    sGlossCache = [[NSMutableDictionary alloc] init];
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:kThemeDefaultsKey];
    sCurrent = 0;
    if (saved) {
        for (int i = 0; i < kThemeCount; i++)
            if (strcmp(kThemes[i].ident, [saved UTF8String]) == 0) { sCurrent = i; break; }
    }
    sColors = TPPaletteFor(sCurrent);
}

+ (UIColor *)color:(TPColorID)c { return sColors[c]; }
+ (UIColor *)background { return sColors[TPCBackground]; }
+ (UIColor *)surface { return sColors[TPCSurface]; }
+ (UIColor *)surfaceHighlight { return sColors[TPCSurfaceHighlight]; }
+ (UIColor *)separator { return sColors[TPCSeparator]; }
+ (UIColor *)textPrimary { return sColors[TPCTextPrimary]; }
+ (UIColor *)textSecondary { return sColors[TPCTextSecondary]; }
+ (UIColor *)textTertiary { return sColors[TPCTextTertiary]; }
+ (UIColor *)accent { return sColors[TPCAccent]; }
+ (UIColor *)tabBar { return sColors[TPCTabBar]; }
+ (UIColor *)sectionHeader { return sColors[TPCSectionHeader]; }
+ (UIColor *)emptyArt { return sColors[TPCEmptyArt]; }
+ (UIColor *)hairline { return sColors[TPCHairline]; }
+ (UIColor *)pressedFill { return sColors[TPCPressed]; }
+ (UIColor *)trackFill { return sColors[TPCTrack]; }
+ (UIColor *)scrubTrack { return sColors[TPCScrubTrack]; }
+ (UIColor *)ink { return sColors[TPCInk]; }
+ (UIColor *)ink75 { return sColors[TPCInk75]; }
+ (UIColor *)ink60 { return sColors[TPCInk60]; }
+ (UIColor *)ink55 { return sColors[TPCInk55]; }
+ (UIColor *)ink50 { return sColors[TPCInk50]; }

#pragma mark - glass styling

static void TPRGBOf(UIColor *col, CGFloat out[3]) {
    const CGFloat *cc = CGColorGetComponents(col.CGColor);
    size_t n = CGColorGetNumberOfComponents(col.CGColor);
    out[0] = cc[0]; out[1] = n >= 3 ? cc[1] : cc[0]; out[2] = n >= 3 ? cc[2] : cc[0];
}
// c moved t of the way towards `target` (1 = white, 0 = black)
static void TPMix(const CGFloat c[3], CGFloat t, CGFloat target, CGFloat out[3]) {
    for (int i = 0; i < 3; i++) out[i] = c[i] + (target - c[i]) * t;
}
static void TPVGradient(CGContextRef ctx, CGRect r, CGFloat r1, CGFloat g1, CGFloat b1, CGFloat a1,
                        CGFloat r2, CGFloat g2, CGFloat b2, CGFloat a2) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8] = {r1, g1, b1, a1, r2, g2, b2, a2};
    CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, r);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, CGRectGetMinY(r)), CGPointMake(0, CGRectGetMaxY(r)), 0);
    CGContextRestoreGState(ctx);
    CGGradientRelease(g);
    CGColorSpaceRelease(cs);
}

+ (BOOL)glossButtons { return (kThemes[sCurrent].gloss & TPGlossButtons) != 0; }
+ (BOOL)glossBars { return (kThemes[sCurrent].gloss & TPGlossBars) != 0; }
+ (BOOL)glossTracks { return (kThemes[sCurrent].gloss & TPGlossTracks) != 0; }
+ (BOOL)glossOrbs { return (kThemes[sCurrent].gloss & TPGlossOrbs) != 0; }
+ (BOOL)glossCovers { return (kThemes[sCurrent].gloss & TPGlossCovers) != 0; }
+ (BOOL)glossHeaders { return (kThemes[sCurrent].gloss & TPGlossHeaders) != 0; }
+ (CGFloat)pillRadius { return kThemes[sCurrent].pillRadius; }

// Glass button / orb: light-to-dark body, soft glow along the bottom, a bright gloss over the top half, a dark outline
// and a white inner line. radius >= half the height gives a capsule (or a circle when the image is square).
+ (UIImage *)glossImageSize:(CGSize)sz radius:(CGFloat)r color:(UIColor *)base pressed:(BOOL)down {
    CGFloat b[3];
    TPRGBOf(base, b);
    NSString *key = [NSString stringWithFormat:@"b%d-%.0fx%.0f-%.0f-%.3f,%.3f,%.3f", down, sz.width, sz.height, r, b[0], b[1], b[2]];
    UIImage *img = [sGlossCache objectForKey:key];
    if (img) return img;
    CGFloat w = sz.width, h = sz.height;
    if (r > h / 2) r = h / 2;
    if (r > w / 2) r = w / 2;
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect all = CGRectMake(0, 0, w, h);
    CGFloat t[3], u[3], line[3];
    TPMix(b, 0.28f, 1.0f, t);
    TPMix(b, 0.14f, 0.0f, u);
    if (down) { TPMix(t, 0.22f, 0.0f, t); TPMix(u, 0.22f, 0.0f, u); }
    CGContextSaveGState(c);
    TPAddRoundedRect(c, CGRectInset(all, 0.5f, 0.5f), r - 0.5f);
    CGContextClip(c);
    TPVGradient(c, all, t[0], t[1], t[2], 1, u[0], u[1], u[2], 1);
    TPVGradient(c, CGRectMake(0, h * 0.60f, w, h * 0.40f), 1, 1, 1, 0, 1, 1, 1, down ? 0.10f : 0.30f);   // bottom glow
    CGContextRestoreGState(c);
    CGRect gr = CGRectMake(1.5f, 1.5f, w - 3, h * 0.5f - 1.5f);                                                // gloss
    CGContextSaveGState(c);
    TPAddRoundedRect(c, gr, MIN(r - 1.5f, gr.size.height / 2));
    CGContextClip(c);
    TPVGradient(c, gr, 1, 1, 1, down ? 0.30f : 0.68f, 1, 1, 1, down ? 0.06f : 0.16f);
    CGContextRestoreGState(c);
    CGContextSetLineWidth(c, 1);
    TPMix(b, 0.50f, 0.0f, line);
    CGContextSetRGBStrokeColor(c, line[0], line[1], line[2], 0.95f);
    TPAddRoundedRect(c, CGRectInset(all, 0.5f, 0.5f), r - 0.5f);
    CGContextStrokePath(c);
    CGContextSetRGBStrokeColor(c, 1, 1, 1, down ? 0.20f : 0.45f);
    TPAddRoundedRect(c, CGRectInset(all, 1.5f, 1.5f), MAX(r - 1.5f, 0));
    CGContextStrokePath(c);
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img) [sGlossCache setObject:img forKey:key];
    return img;
}

// Opaque glass bar: lighter at the top with a gloss over the upper half, a separator line and a bright line below it.
+ (UIImage *)glassBarSize:(CGSize)sz color:(UIColor *)base {
    CGFloat b[3];
    TPRGBOf(base, b);
    NSString *key = [NSString stringWithFormat:@"bar-%.0fx%.0f-%.3f,%.3f,%.3f", sz.width, sz.height, b[0], b[1], b[2]];
    UIImage *img = [sGlossCache objectForKey:key];
    if (img) return img;
    UIGraphicsBeginImageContextWithOptions(sz, YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGFloat w = sz.width, h = sz.height, t[3], u[3];
    TPMix(b, 0.45f, 1.0f, t);
    TPMix(b, 0.06f, 0.0f, u);
    TPVGradient(c, CGRectMake(0, 0, w, h), t[0], t[1], t[2], 1, u[0], u[1], u[2], 1);
    TPVGradient(c, CGRectMake(0, 0, w, h * 0.5f), 1, 1, 1, 0.34f, 1, 1, 1, 0.06f);
    TPComps(TPCSeparator, u);
    CGContextSetRGBFillColor(c, u[0], u[1], u[2], 1);
    CGContextFillRect(c, CGRectMake(0, 0, w, 1));
    CGContextSetRGBFillColor(c, 1, 1, 1, 0.75f);
    CGContextFillRect(c, CGRectMake(0, 1, w, 1));
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img) [sGlossCache setObject:img forKey:key];
    return img;
}

// Progress tube (the caller clips it to a capsule): the track is shaded darker at the top, the fill is the accent colour
// with a gloss. Also used 4 pt wide as a tiling pattern for UIView backgrounds.
+ (UIImage *)tubeWidth:(CGFloat)w height:(CGFloat)h fill:(BOOL)fill {
    NSString *key = [NSString stringWithFormat:@"tube%d-%.0fx%.0f-%d", fill, w, h, sCurrent];
    UIImage *img = [sGlossCache objectForKey:key];
    if (img) return img;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(w, h), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect all = CGRectMake(0, 0, w, h);
    if (fill) {
        CGFloat b[3], t[3], u[3];
        TPRGBOf([TPTheme accent], b);
        TPMix(b, 0.30f, 1.0f, t);
        TPMix(b, 0.10f, 0.0f, u);
        TPVGradient(c, all, t[0], t[1], t[2], 1, u[0], u[1], u[2], 1);
        TPVGradient(c, CGRectMake(0, 0, w, h * 0.5f), 1, 1, 1, 0.50f, 1, 1, 1, 0.08f);
    } else {
        CGFloat k[4];
        TPComps(TPCScrubTrack, k);
        CGFloat a = k[3] * 1.5f > 1 ? 1 : k[3] * 1.5f;
        TPVGradient(c, all, k[0], k[1], k[2], a, k[0], k[1], k[2], k[3] * 0.6f);
    }
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img) [sGlossCache setObject:img forKey:key];
    return img;
}

+ (UIImage *)orbIcon:(TPIcon)icon diameter:(CGFloat)d iconSize:(CGFloat)s {
    return [TPTheme orbIcon:icon diameter:d iconSize:s silver:NO];
}

+ (UIImage *)orbIcon:(TPIcon)icon diameter:(CGFloat)d iconSize:(CGFloat)s silver:(BOOL)silver {
    NSString *key = [NSString stringWithFormat:@"orb%d-%.0f-%.0f-%d-%d", (int)icon, d, s, silver, sCurrent];
    UIImage *img = [sGlossCache objectForKey:key];
    if (img) return img;
    UIImage *orb = [TPTheme glossImageSize:CGSizeMake(d, d) radius:d / 2
                                     color:(silver ? [TPTheme surfaceHighlight] : [TPTheme accent]) pressed:NO];
    UIImage *glyph = [TPTheme icon:icon size:s color:(silver ? [TPTheme ink] : [UIColor whiteColor])];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(d, d), NO, 0);
    [orb drawAtPoint:CGPointZero];
    // Optical centring: a triangle's weight sits towards its base, so the box centre looks off. Play / next point right
    // (weight on the left): push right; previous is the mirror image: push left.
    CGFloat nudge = 0;
    if (icon == TPIconPlay) nudge = s * 0.04f;
    else if (icon == TPIconNext) nudge = s * 0.06f;
    else if (icon == TPIconPrev) nudge = -s * 0.06f;
    [glyph drawAtPoint:CGPointMake((d - s) / 2 + nudge, (d - s) / 2)];
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img) [sGlossCache setObject:img forKey:key];
    return img;
}

// Sky band behind page titles: glass blue at the top, a soft gloss, fading into the page colour.
+ (UIImage *)bandHeight:(CGFloat)h {
    NSString *key = [NSString stringWithFormat:@"band-%.0f-%d", h, sCurrent];
    UIImage *img = [sGlossCache objectForKey:key];
    if (img) return img;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(4, h), YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGFloat t[4], b[4];
    TPComps(TPCTabBar, t);
    TPComps(TPCBackground, b);
    TPVGradient(c, CGRectMake(0, 0, 4, h), t[0], t[1], t[2], 1, b[0], b[1], b[2], 1);
    TPVGradient(c, CGRectMake(0, 0, 4, h * 0.55f), 1, 1, 1, 0.45f, 1, 1, 1, 0.0f);
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img) [sGlossCache setObject:img forKey:key];
    return img;
}

// Inset field: a touch darker at the top, bright at the bottom.
+ (UIImage *)fieldStripHeight:(CGFloat)h {
    NSString *key = [NSString stringWithFormat:@"field-%.0f-%d", h, sCurrent];
    UIImage *img = [sGlossCache objectForKey:key];
    if (img) return img;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(4, h), YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGFloat s[3], t[3], u[3];
    TPRGBOf([TPTheme surface], s);
    TPMix(s, 0.10f, 0.0f, t);
    TPMix(s, 0.65f, 1.0f, u);
    TPVGradient(c, CGRectMake(0, 0, 4, h), t[0], t[1], t[2], 1, u[0], u[1], u[2], 1);
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img) [sGlossCache setObject:img forKey:key];
    return img;
}

// The search field's capsule drawn once as a stretchable picture: rounded ends, the strip's gradient inside, a thin blue
// outline. (A pattern-colour background with layer.cornerRadius was not clipped on iOS 4: square corners showed.)
+ (UIImage *)fieldCapsuleHeight:(CGFloat)h {
    NSString *key = [NSString stringWithFormat:@"capsule-%.0f-%d", h, sCurrent];
    UIImage *img = [sGlossCache objectForKey:key];
    if (img) return img;
    CGFloat r = floorf(h / 2), w = 2 * r + 1;             // two round ends and one column that stretches
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(w, h), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGFloat s[3], t[3], u[3];
    TPRGBOf([TPTheme surface], s);
    TPMix(s, 0.10f, 0.0f, t);
    TPMix(s, 0.65f, 1.0f, u);
    CGContextSaveGState(c);
    TPAddRoundedRect(c, CGRectMake(0, 0, w, h), r);
    CGContextClip(c);
    TPVGradient(c, CGRectMake(0, 0, w, h), t[0], t[1], t[2], 1, u[0], u[1], u[2], 1);
    CGContextRestoreGState(c);
    CGContextSetStrokeColorWithColor(c, [[[TPTheme accent] colorWithAlphaComponent:0.45f] CGColor]);
    CGContextSetLineWidth(c, 1);
    TPAddRoundedRect(c, CGRectMake(0.5f, 0.5f, w - 1, h - 1), r - 0.5f);
    CGContextStrokePath(c);
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    img = [img stretchableImageWithLeftCapWidth:(NSInteger)r topCapHeight:0];
    if (img) [sGlossCache setObject:img forKey:key];
    return img;
}

// Pressed list row: accent glass over the page colour (opaque, so the row can still be drawn without blending).
+ (UIImage *)selectionSize:(CGSize)sz {
    NSString *key = [NSString stringWithFormat:@"sel-%.0fx%.0f-%d", sz.width, sz.height, sCurrent];
    UIImage *img = [sGlossCache objectForKey:key];
    if (img) return img;
    UIGraphicsBeginImageContextWithOptions(sz, YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGFloat a[3], bg[4];
    TPRGBOf([TPTheme accent], a);
    TPComps(TPCBackground, bg);
    CGContextSetRGBFillColor(c, bg[0], bg[1], bg[2], 1);
    CGContextFillRect(c, CGRectMake(0, 0, sz.width, sz.height));
    TPVGradient(c, CGRectMake(0, 0, sz.width, sz.height), a[0], a[1], a[2], 0.34f, a[0], a[1], a[2], 0.16f);
    TPVGradient(c, CGRectMake(0, 0, sz.width, sz.height * 0.5f), 1, 1, 1, 0.40f, 1, 1, 1, 0.04f);
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img) [sGlossCache setObject:img forKey:key];
    return img;
}

// Glass shine on a cover, in the style of the TheAudioDB tiles: a white haze over the top right that is cut off by a big
// curved edge sweeping down from the top middle (so the cover looks like it sits under a pane of glass), plus a dark
// outline and a white line inside it. The haze is the cover rectangle minus a large ellipse on the left, strongest at
// the top and fading out by about the middle (so no edge is left lower down).
+ (void)drawCoverGlossInRect:(CGRect)r radius:(CGFloat)rad circle:(BOOL)circle {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGFloat w = r.size.width, h = r.size.height;
    CGRect dome = CGRectMake(r.origin.x - 1.015f * w, r.origin.y - 0.27f * h, 1.70f * w, 1.70f * h);   // centre (-0.165, 0.58), radius 0.85
    CGContextSaveGState(c);
    if (circle) CGContextAddEllipseInRect(c, r); else TPAddRoundedRect(c, r, rad);
    CGContextClip(c);
    CGContextSaveGState(c);
    CGContextAddRect(c, r);
    CGContextAddEllipseInRect(c, dome);
    CGContextEOClip(c);                                           // only what lies outside the ellipse
    TPVGradient(c, CGRectMake(r.origin.x, r.origin.y, w, h * 0.55f), 1, 1, 1, 0.34f, 1, 1, 1, 0.0f);
    CGContextRestoreGState(c);
    CGContextRestoreGState(c);
    CGContextSetLineWidth(c, 1);
    CGContextSetRGBStrokeColor(c, 0, 0, 0, 0.30f);
    if (circle) CGContextAddEllipseInRect(c, CGRectInset(r, 0.5f, 0.5f)); else TPAddRoundedRect(c, CGRectInset(r, 0.5f, 0.5f), rad);
    CGContextStrokePath(c);
    CGContextSetRGBStrokeColor(c, 1, 1, 1, 0.35f);
    if (circle) CGContextAddEllipseInRect(c, CGRectInset(r, 1.5f, 1.5f)); else TPAddRoundedRect(c, CGRectInset(r, 1.5f, 1.5f), MAX(rad - 1, 0));
    CGContextStrokePath(c);
}

+ (UIImage *)coverGlossSize:(CGSize)sz radius:(CGFloat)rad {
    NSString *key = [NSString stringWithFormat:@"shine-%.0fx%.0f-%.0f", sz.width, sz.height, rad];
    UIImage *img = [sGlossCache objectForKey:key];
    if (img) return img;
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0);
    [TPTheme drawCoverGlossInRect:CGRectMake(0, 0, sz.width, sz.height) radius:rad circle:NO];
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img) [sGlossCache setObject:img forKey:key];
    return img;
}

#pragma mark - theme selection

+ (NSUInteger)themeCount { return (NSUInteger)kThemeCount; }
+ (NSString *)themeNameAtIndex:(NSUInteger)i {
    if (i >= (NSUInteger)kThemeCount) return @"";
    return [NSString stringWithUTF8String:kThemes[i].name];
}
+ (NSUInteger)currentThemeIndex { return (NSUInteger)sCurrent; }
+ (NSInteger)generation { return sGeneration; }
+ (UIStatusBarStyle)statusBarStyle { return (UIStatusBarStyle)kThemes[sCurrent].statusBar; }
+ (UIScrollViewIndicatorStyle)indicatorStyle { return (UIScrollViewIndicatorStyle)kThemes[sCurrent].indicator; }
+ (UIKeyboardAppearance)keyboardAppearance { return (UIKeyboardAppearance)kThemes[sCurrent].keyboard; }

+ (void)selectThemeAtIndex:(NSUInteger)i {
    if (i >= (NSUInteger)kThemeCount || (int)i == sCurrent) return;
    sCurrent = (int)i;
    sColors = TPPaletteFor(sCurrent);
    sGeneration++;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setObject:[NSString stringWithUTF8String:kThemes[i].ident] forKey:kThemeDefaultsKey];
    [d synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:TPThemeDidChangeNotification object:nil];
}

+ (UIFont *)font:(CGFloat)size {
    UIFont *f = [UIFont fontWithName:@"HelveticaNeue" size:size];
    return f ? f : [UIFont systemFontOfSize:size];
}
+ (UIFont *)boldFont:(CGFloat)size {
    UIFont *f = [UIFont fontWithName:@"HelveticaNeue-Bold" size:size];
    return f ? f : [UIFont boldSystemFontOfSize:size];
}
+ (UIFont *)lightFont:(CGFloat)size {
    UIFont *f = [UIFont fontWithName:@"HelveticaNeue-Light" size:size];
    return f ? f : [UIFont systemFontOfSize:size];
}

#pragma mark - icons

static void TPTriangle(CGContextRef c, CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2, CGFloat x3, CGFloat y3) {
    CGContextMoveToPoint(c, x1, y1);
    CGContextAddLineToPoint(c, x2, y2);
    CGContextAddLineToPoint(c, x3, y3);
    CGContextClosePath(c);
}

static void TPDrawIcon(TPIcon icon, CGContextRef c, CGFloat s, UIColor *color) {
    [color setFill];
    [color setStroke];
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    switch (icon) {
        case TPIconPlay:
            CGContextSetLineWidth(c, s * 0.10f);
            TPTriangle(c, s * 0.24f, s * 0.14f, s * 0.24f, s * 0.86f, s * 0.86f, s * 0.5f);
            CGContextDrawPath(c, kCGPathFillStroke);
            break;
        case TPIconPause: {
            CGContextSetLineWidth(c, 1);
            CGRect a = CGRectMake(s * 0.18f, s * 0.14f, s * 0.22f, s * 0.72f);
            CGRect b = CGRectMake(s * 0.60f, s * 0.14f, s * 0.22f, s * 0.72f);
            TPAddRoundedRect(c, a, s * 0.05f);
            TPAddRoundedRect(c, b, s * 0.05f);
            CGContextFillPath(c);
            break;
        }
        case TPIconNext:
        case TPIconPrev: {
            CGContextSetLineWidth(c, s * 0.08f);
            if (icon == TPIconPrev) {
                CGContextTranslateCTM(c, s, 0);
                CGContextScaleCTM(c, -1, 1);
            }
            TPTriangle(c, s * 0.08f, s * 0.2f, s * 0.08f, s * 0.8f, s * 0.50f, s * 0.5f);
            TPTriangle(c, s * 0.48f, s * 0.2f, s * 0.48f, s * 0.8f, s * 0.90f, s * 0.5f);
            CGContextDrawPath(c, kCGPathFillStroke);
            break;
        }
        case TPIconShuffle: {
            CGContextSetLineWidth(c, s * 0.085f);
            CGContextMoveToPoint(c, s * 0.08f, s * 0.30f);
            CGContextAddLineToPoint(c, s * 0.32f, s * 0.30f);
            CGContextAddLineToPoint(c, s * 0.60f, s * 0.70f);
            CGContextAddLineToPoint(c, s * 0.74f, s * 0.70f);
            CGContextMoveToPoint(c, s * 0.08f, s * 0.70f);
            CGContextAddLineToPoint(c, s * 0.32f, s * 0.70f);
            CGContextAddLineToPoint(c, s * 0.60f, s * 0.30f);
            CGContextAddLineToPoint(c, s * 0.74f, s * 0.30f);
            CGContextStrokePath(c);
            TPTriangle(c, s * 0.72f, s * 0.16f, s * 0.94f, s * 0.30f, s * 0.72f, s * 0.44f);
            TPTriangle(c, s * 0.72f, s * 0.56f, s * 0.94f, s * 0.70f, s * 0.72f, s * 0.84f);
            CGContextFillPath(c);
            break;
        }
        case TPIconRepeat:
        case TPIconRepeatOne: {
            CGContextSetLineWidth(c, s * 0.085f);
            CGContextMoveToPoint(c, s * 0.14f, s * 0.56f);
            CGContextAddLineToPoint(c, s * 0.14f, s * 0.42f);
            CGContextAddArcToPoint(c, s * 0.14f, s * 0.28f, s * 0.28f, s * 0.28f, s * 0.13f);
            CGContextAddLineToPoint(c, s * 0.66f, s * 0.28f);
            CGContextMoveToPoint(c, s * 0.86f, s * 0.44f);
            CGContextAddLineToPoint(c, s * 0.86f, s * 0.58f);
            CGContextAddArcToPoint(c, s * 0.86f, s * 0.72f, s * 0.72f, s * 0.72f, s * 0.13f);
            CGContextAddLineToPoint(c, s * 0.34f, s * 0.72f);
            CGContextStrokePath(c);
            TPTriangle(c, s * 0.64f, s * 0.14f, s * 0.88f, s * 0.28f, s * 0.64f, s * 0.42f);
            TPTriangle(c, s * 0.36f, s * 0.58f, s * 0.12f, s * 0.72f, s * 0.36f, s * 0.86f);
            CGContextFillPath(c);
            if (icon == TPIconRepeatOne) {
                CGFloat fs = s * 0.34f;
                UIFont *f = [UIFont boldSystemFontOfSize:fs];
                NSString *one = @"1";
                CGSize sz = [one sizeWithFont:f];
                [one drawAtPoint:CGPointMake((s - sz.width) / 2, (s - sz.height) / 2 - s * 0.01f) withFont:f];
            }
            break;
        }
        case TPIconChevronDown:
            CGContextSetLineWidth(c, s * 0.11f);
            CGContextMoveToPoint(c, s * 0.14f, s * 0.36f);
            CGContextAddLineToPoint(c, s * 0.50f, s * 0.66f);
            CGContextAddLineToPoint(c, s * 0.86f, s * 0.36f);
            CGContextStrokePath(c);
            break;
        case TPIconChevronLeft:
            CGContextSetLineWidth(c, s * 0.11f);
            CGContextMoveToPoint(c, s * 0.64f, s * 0.14f);
            CGContextAddLineToPoint(c, s * 0.32f, s * 0.50f);
            CGContextAddLineToPoint(c, s * 0.64f, s * 0.86f);
            CGContextStrokePath(c);
            break;
        case TPIconChevronRight:
            CGContextSetLineWidth(c, s * 0.11f);
            CGContextMoveToPoint(c, s * 0.36f, s * 0.14f);
            CGContextAddLineToPoint(c, s * 0.68f, s * 0.50f);
            CGContextAddLineToPoint(c, s * 0.36f, s * 0.86f);
            CGContextStrokePath(c);
            break;
        case TPIconNote:
        case TPIconTabSongs: {
            CGContextAddEllipseInRect(c, CGRectMake(s * 0.14f, s * 0.58f, s * 0.36f, s * 0.28f));
            CGContextFillPath(c);
            CGContextFillRect(c, CGRectMake(s * 0.42f, s * 0.16f, s * 0.08f, s * 0.58f));
            CGContextMoveToPoint(c, s * 0.46f, s * 0.14f);
            CGContextAddQuadCurveToPoint(c, s * 0.68f, s * 0.28f, s * 0.80f, s * 0.46f);
            CGContextAddLineToPoint(c, s * 0.80f, s * 0.58f);
            CGContextAddQuadCurveToPoint(c, s * 0.70f, s * 0.42f, s * 0.46f, s * 0.38f);
            CGContextClosePath(c);
            CGContextFillPath(c);
            break;
        }
        case TPIconTabAlbums: {
            CGContextSetLineWidth(c, s * 0.075f);
            TPAddRoundedRect(c, CGRectMake(s * 0.12f, s * 0.12f, s * 0.76f, s * 0.76f), s * 0.12f);
            CGContextStrokePath(c);
            CGContextAddEllipseInRect(c, CGRectMake(s * 0.33f, s * 0.33f, s * 0.34f, s * 0.34f));
            CGContextFillPath(c);
            break;
        }
        case TPIconTabArtists: {
            CGContextAddEllipseInRect(c, CGRectMake(s * 0.33f, s * 0.10f, s * 0.34f, s * 0.34f));
            CGContextFillPath(c);
            CGContextSaveGState(c);
            CGContextClipToRect(c, CGRectMake(0, 0, s, s * 0.90f));
            CGContextAddEllipseInRect(c, CGRectMake(s * 0.14f, s * 0.52f, s * 0.72f, s * 0.72f));
            CGContextFillPath(c);
            CGContextRestoreGState(c);
            break;
        }
        case TPIconTabSettings: {
            CGContextSetLineWidth(c, s * 0.075f);
            CGFloat ys[3] = {0.24f, 0.50f, 0.76f};
            CGFloat xs[3] = {0.66f, 0.34f, 0.60f};
            for (int i = 0; i < 3; i++) {
                CGContextMoveToPoint(c, s * 0.10f, s * ys[i]);
                CGContextAddLineToPoint(c, s * 0.90f, s * ys[i]);
                CGContextStrokePath(c);
            }
            for (int i = 0; i < 3; i++) {
                CGRect k = CGRectMake(s * xs[i] - s * 0.11f, s * ys[i] - s * 0.11f, s * 0.22f, s * 0.22f);
                CGContextSetBlendMode(c, kCGBlendModeClear);
                CGContextFillEllipseInRect(c, CGRectInset(k, -s * 0.05f, -s * 0.05f));
                CGContextSetBlendMode(c, kCGBlendModeNormal);
                CGContextFillEllipseInRect(c, k);
            }
            break;
        }
        case TPIconSearch: {
            CGContextSetLineWidth(c, s * 0.10f);
            CGContextStrokeEllipseInRect(c, CGRectMake(s * 0.14f, s * 0.14f, s * 0.50f, s * 0.50f));
            CGContextMoveToPoint(c, s * 0.58f, s * 0.58f);
            CGContextAddLineToPoint(c, s * 0.86f, s * 0.86f);
            CGContextStrokePath(c);
            break;
        }
        case TPIconCheck:
            CGContextSetLineWidth(c, s * 0.12f);
            CGContextMoveToPoint(c, s * 0.14f, s * 0.54f);
            CGContextAddLineToPoint(c, s * 0.40f, s * 0.78f);
            CGContextAddLineToPoint(c, s * 0.86f, s * 0.22f);
            CGContextStrokePath(c);
            break;
        case TPIconLyrics: {                              // speech bubble with two lines of text
            CGContextSetLineWidth(c, s * 0.075f);
            TPAddRoundedRect(c, CGRectMake(s * 0.10f, s * 0.14f, s * 0.80f, s * 0.54f), s * 0.14f);
            CGContextStrokePath(c);
            TPTriangle(c, s * 0.26f, s * 0.66f, s * 0.26f, s * 0.88f, s * 0.52f, s * 0.66f);
            CGContextFillPath(c);
            CGContextMoveToPoint(c, s * 0.28f, s * 0.34f);
            CGContextAddLineToPoint(c, s * 0.72f, s * 0.34f);
            CGContextMoveToPoint(c, s * 0.28f, s * 0.50f);
            CGContextAddLineToPoint(c, s * 0.56f, s * 0.50f);
            CGContextStrokePath(c);
            break;
        }
        case TPIconQueue: {
            CGContextSetLineWidth(c, s * 0.085f);
            for (int i = 0; i < 3; i++) {
                CGFloat y = s * (0.28f + 0.22f * i);
                CGContextMoveToPoint(c, s * (i == 0 ? 0.14f : 0.14f), y);
                CGContextAddLineToPoint(c, s * (i == 0 ? 0.86f : 0.86f), y);
                CGContextStrokePath(c);
            }
            break;
        }
    }
}

+ (UIImage *)icon:(TPIcon)icon size:(CGFloat)size color:(UIColor *)color {
    const CGFloat *comps = CGColorGetComponents(color.CGColor);
    size_t n = CGColorGetNumberOfComponents(color.CGColor);
    float r = comps[0], g = n >= 3 ? comps[1] : comps[0], b = n >= 3 ? comps[2] : comps[0];
    NSString *key = [NSString stringWithFormat:@"%d-%.0f-%.2f%.2f%.2f", (int)icon, size, r, g, b];
    [sIconLock lock];
    UIImage *img = [sIconCache objectForKey:key];
    if (!img) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
        CGContextRef c = UIGraphicsGetCurrentContext();
        TPDrawIcon(icon, c, size, color);
        img = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (img) [sIconCache setObject:img forKey:key];
    }
    [[img retain] autorelease];
    [sIconLock unlock];
    return img;
}

+ (UIImage *)placeholderArtOfSize:(CGFloat)size {
    NSString *key = [NSString stringWithFormat:@"ph-%d-%.0f", sCurrent, size];   // per theme: the cache is never cleared
    [sIconLock lock];
    UIImage *img = [sIconCache objectForKey:key];
    if (img) { [[img retain] autorelease]; [sIconLock unlock]; return img; }
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8];
    TPComps(TPCPlaceholderA, comps);
    TPComps(TPCPlaceholderB, comps + 4);
    comps[3] = comps[7] = 1.0f;
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
    CGContextDrawLinearGradient(c, grad, CGPointMake(0, 0), CGPointMake(size, size), 0);
    CGGradientRelease(grad);
    CGColorSpaceRelease(cs);
    CGFloat ns = size * 0.5f;
    UIImage *note = [TPTheme icon:TPIconNote size:ns color:[TPTheme color:TPCPlaceholderGlyph]];
    [note drawInRect:CGRectMake((size - ns) / 2, (size - ns) / 2, ns, ns)];
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img) [sIconCache setObject:img forKey:key];
    [[img retain] autorelease];
    [sIconLock unlock];
    return img;
}

+ (UIImage *)placeholderArtistOfSize:(CGFloat)size scale:(CGFloat)scale badge:(BOOL)badge {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect all = CGRectMake(0, 0, size, size);
    CGContextSaveGState(c);
    CGContextAddEllipseInRect(c, all);
    CGContextClip(c);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8], glyph[4], bg[4];
    TPComps(TPCArtistA, comps);
    TPComps(TPCArtistB, comps + 4);
    comps[3] = comps[7] = 1.0f;
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
    CGContextDrawLinearGradient(c, grad, CGPointMake(0, 0), CGPointMake(size, size), 0);
    CGGradientRelease(grad);
    CGColorSpaceRelease(cs);
    TPComps(TPCArtistGlyph, glyph);
    CGContextSetRGBFillColor(c, glyph[0], glyph[1], glyph[2], glyph[3]);
    CGFloat hr = size * 0.17f;
    CGContextFillEllipseInRect(c, CGRectMake(size / 2 - hr, size * 0.38f - hr, hr * 2, hr * 2));   // head
    CGContextFillEllipseInRect(c, CGRectMake(size * 0.15f, size * 0.62f, size * 0.70f, size * 0.80f)); // shoulders
    CGContextRestoreGState(c);
    if (badge) {
        CGFloat br = size * 0.12f;
        CGFloat bx = size * 0.5f + size * 0.5f * 0.7071f, by = bx;
        TPComps(TPCBackground, bg);                       // ring in the page colour, so the badge looks cut out
        CGContextSetRGBFillColor(c, bg[0], bg[1], bg[2], 1);
        CGContextFillEllipseInRect(c, CGRectMake(bx - br - 2.5f, by - br - 2.5f, (br + 2.5f) * 2, (br + 2.5f) * 2));
        const CGFloat *ac = CGColorGetComponents([TPTheme accent].CGColor);
        CGContextSetRGBFillColor(c, ac[0], ac[1], ac[2], 1);
        CGContextFillEllipseInRect(c, CGRectMake(bx - br, by - br, br * 2, br * 2));
        CGContextSetRGBStrokeColor(c, 1, 1, 1, 1);
        CGContextSetLineWidth(c, br * 0.24f);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextMoveToPoint(c, bx - br * 0.5f, by); CGContextAddLineToPoint(c, bx + br * 0.5f, by);
        CGContextMoveToPoint(c, bx, by - br * 0.5f); CGContextAddLineToPoint(c, bx, by + br * 0.5f);
        CGContextStrokePath(c);
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

// One pass of a box blur (radius r, edges clamped) over `n` pixels spaced `step` bytes apart, 3 colour channels.
static void TPBoxLine(unsigned char *p, int n, int step, int r, unsigned char *tmp) {
    for (int ch = 0; ch < 3; ch++) {
        int sum = 0;
        for (int i = -r; i <= r; i++) { int k = i < 0 ? 0 : (i >= n ? n - 1 : i); sum += p[k * step + ch]; }
        for (int i = 0; i < n; i++) {
            tmp[i] = (unsigned char)(sum / (2 * r + 1));
            int add = i + r + 1, sub = i - r;
            sum += p[(add >= n ? n - 1 : add) * step + ch] - p[(sub < 0 ? 0 : sub) * step + ch];
        }
        for (int i = 0; i < n; i++) p[i * step + ch] = tmp[i];
    }
}

+ (UIImage *)blurredBackdropFromImage:(UIImage *)art size:(CGSize)size {
    if (!art) art = [TPTheme placeholderArtOfSize:64];
    // A real blur on a small bitmap (~64 px wide); the image view then stretches it with the GPU's bilinear filter,
    // which stays smooth at any size (scaling a tiny bitmap up in Core Graphics shows blocks).
    int w = 64, h = (int)(w * size.height / size.width + 0.5f);
    if (h < 8) h = 8;
    size_t stride = (size_t)w * 4;
    unsigned char *px = (unsigned char *)calloc(stride * h, 1);
    if (!px) return nil;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(px, w, h, 8, stride, cs, kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(cs);
    if (!c) { free(px); return nil; }
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    CGContextDrawImage(c, CGRectMake(0, -(w - h) / 2.0f, w, w), art.CGImage);   // square picture, centred, cropped to the strip
    CGContextRelease(c);

    int m = w > h ? w : h;
    unsigned char *tmp = (unsigned char *)malloc(m);
    if (!tmp) { free(px); return nil; }
    for (int pass = 0; pass < 3; pass++) {
        for (int y = 0; y < h; y++) TPBoxLine(px + y * stride, w, 4, 5, tmp);
        for (int x = 0; x < w; x++) TPBoxLine(px + x * 4, h, (int)stride, 5, tmp);
    }
    free(tmp);

    // Make the picture suit the theme (dark themes: darkened so white text stays readable; light themes: washed out
    // towards white) and fade to the page colour at the top and bottom. out = bg * (1 - f) + (px * scale + add) * f
    const TPThemeDef *th = &kThemes[sCurrent];
    int scaleQ = (int)(th->blurScale * 256.0f), addQ = (int)(th->blurAdd * 255.0f);
    int bgc[3] = { th->c[TPCBackground].r, th->c[TPCBackground].g, th->c[TPCBackground].b };
    for (int y = 0; y < h; y++) {
        float t = (float)y / (float)(h - 1), f;
        if (t < 0.30f) f = t / 0.30f; else if (t > 0.60f) f = (1.0f - t) / 0.40f; else f = 1.0f;
        int fq = (int)(f * 256.0f);
        unsigned char *row = px + y * stride;
        for (int x = 0; x < w; x++)
            for (int ch = 0; ch < 3; ch++) {
                int v = ((row[x * 4 + ch] * scaleQ) >> 8) + addQ;
                if (v > 255) v = 255;
                row[x * 4 + ch] = (unsigned char)((bgc[ch] * (256 - fq) + v * fq) >> 8);
            }
    }

    cs = CGColorSpaceCreateDeviceRGB();
    c = CGBitmapContextCreate(px, w, h, 8, stride, cs, kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(cs);
    CGImageRef cg = c ? CGBitmapContextCreateImage(c) : NULL;      // copies the pixels
    if (c) CGContextRelease(c);
    free(px);
    if (!cg) return nil;
    UIImage *img = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return img;
}

+ (UIImage *)backgroundGradientWithColor:(UIColor *)tint size:(CGSize)size {
    if (!tint) tint = [UIColor colorWithWhite:0.25f alpha:1.0f];
    const CGFloat *cc = CGColorGetComponents(tint.CGColor);
    size_t n = CGColorGetNumberOfComponents(tint.CGColor);
    CGFloat r = cc[0], g = n >= 3 ? cc[1] : cc[0], b = n >= 3 ? cc[2] : cc[0];
    // top: the tint made to suit the theme (dark themes darken it so white text stays readable, light themes make it a
    // pastel); bottom: the page colour
    const TPThemeDef *th = &kThemes[sCurrent];
    CGFloat k = th->glowScale, add = th->glowAdd, bg[4];
    TPComps(TPCBackground, bg);
    UIGraphicsBeginImageContextWithOptions(size, YES, 1.0f);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8] = {r * k + add, g * k + add, b * k + add, 1.0f, bg[0], bg[1], bg[2], 1.0f};
    CGFloat locs[2] = {0.0f, 1.0f};
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
    CGContextDrawLinearGradient(c, grad, CGPointMake(0, 0), CGPointMake(0, size.height), 0);
    CGGradientRelease(grad);
    CGColorSpaceRelease(cs);
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (UIColor *)glowTopColorForTint:(UIColor *)tint {
    const TPThemeDef *th = &kThemes[sCurrent];
    const CGFloat *cc = CGColorGetComponents(tint.CGColor);
    size_t n = CGColorGetNumberOfComponents(tint.CGColor);
    CGFloat r = cc[0], g = n >= 3 ? cc[1] : cc[0], b = n >= 3 ? cc[2] : cc[0];
    return [UIColor colorWithRed:r * th->glowScale + th->glowAdd green:g * th->glowScale + th->glowAdd
                            blue:b * th->glowScale + th->glowAdd alpha:1];
}

+ (UIImage *)bakedArt:(UIImage *)art size:(CGFloat)pt circle:(BOOL)circle radius:(CGFloat)radius scale:(CGFloat)scale {
    if (!art) art = [TPTheme placeholderArtOfSize:pt];       // before our own context is opened
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(pt, pt), NO, scale);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect r = CGRectMake(0, 0, pt, pt);
    CGContextSaveGState(c);
    if (circle) CGContextAddEllipseInRect(c, r);
    else TPAddRoundedRect(c, r, radius);
    CGContextClip(c);
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    [art drawInRect:r];
    CGContextRestoreGState(c);
    if ([TPTheme glossCovers]) [TPTheme drawCoverGlossInRect:r radius:radius circle:circle];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

+ (void)drawArt:(UIImage *)img inRect:(CGRect)r radius:(CGFloat)radius {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSaveGState(c);
    if (radius > 0) {
        TPAddRoundedRect(c, r, radius);
        CGContextClip(c);
    }
    [img drawInRect:r];
    CGContextRestoreGState(c);
}
@end
