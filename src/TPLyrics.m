#import "TPLyrics.h"
#import "TPBuildConfig.h"
#import "TPArtistImages.h"
#import "TPDeezer.h"
#import "TPID3.h"
#import "TPTags.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

NSString *const TPLyricsDidLoadNotification = @"TPLyricsDidLoad";

static const NSUInteger kMaxFileBytes = 512 * 1024;
static const NSTimeInterval kMissingAge = 7.0 * 86400.0;     // lrclib had nothing: ask again after a week
static const NSTimeInterval kRetryAfter = 600.0;             // after a network failure
static const double kLengthTolerance = 3.0;                   // seconds a lrclib entry may differ from the file

#pragma mark - LRC parsing

// "mm:ss", "mm:ss.xx", "mm:ss:xx" (the inside of a [..] or <..> tag) -> seconds.
static BOOL TPStampValue(NSString *s, double *out) {
    NSUInteger n = [s length], i = 0;
    if (n < 3 || n > 14) return NO;
    int mins = 0, secs = 0, d = 0;
    unichar c;
    while (i < n && (c = [s characterAtIndex:i]) >= '0' && c <= '9') { mins = mins * 10 + (c - '0'); i++; d++; }
    if (d == 0 || d > 4 || i >= n || [s characterAtIndex:i] != ':') return NO;
    i++;
    d = 0;
    while (i < n && (c = [s characterAtIndex:i]) >= '0' && c <= '9') { secs = secs * 10 + (c - '0'); i++; d++; }
    if (d == 0 || d > 2) return NO;
    double frac = 0;
    if (i < n) {
        c = [s characterAtIndex:i];
        if (c != '.' && c != ':') return NO;
        i++;
        double scale = 0.1;
        d = 0;
        while (i < n && (c = [s characterAtIndex:i]) >= '0' && c <= '9') { frac += (c - '0') * scale; scale /= 10; i++; d++; }
        if (d == 0 || i != n) return NO;
    }
    *out = mins * 60.0 + secs + frac;
    return YES;
}

static BOOL TPIsMetaKey(NSString *k) {
    static NSSet *keys = nil;
    if (!keys) keys = [[NSSet alloc] initWithObjects:@"ar", @"ti", @"al", @"au", @"by", @"offset", @"re", @"ve", @"length",
                       @"la", @"lr", @"id", @"tool", @"#", @"language", @"x-trans", nil];
    return [keys containsObject:[k lowercaseString]];
}

// Drops enhanced-LRC word stamps ("<00:12.34>") from a line.
static NSString *TPStripWordStamps(NSString *s) {
    if ([s rangeOfString:@"<"].location == NSNotFound) return s;
    NSMutableString *out = [NSMutableString string];
    NSUInteger n = [s length], i = 0;
    while (i < n) {
        unichar c = [s characterAtIndex:i];
        if (c == '<') {
            NSRange close = [s rangeOfString:@">" options:0 range:NSMakeRange(i, MIN((NSUInteger)16, n - i))];
            double t;
            if (close.location != NSNotFound && TPStampValue([s substringWithRange:NSMakeRange(i + 1, close.location - i - 1)], &t)) {
                i = close.location + 1;
                continue;
            }
        }
        [out appendFormat:@"%C", c];
        i++;
    }
    return out;
}

static NSInteger TPCompareEntries(id a, id b, void *ctx) {
    double ta = [[a objectForKey:@"t"] doubleValue], tb = [[b objectForKey:@"t"] doubleValue];
    if (ta < tb) return NSOrderedAscending;
    if (ta > tb) return NSOrderedDescending;
    int ia = [[a objectForKey:@"i"] intValue], ib = [[b objectForKey:@"i"] intValue];
    return ia < ib ? NSOrderedAscending : (ia > ib ? NSOrderedDescending : NSOrderedSame);
}

@implementation TPLyrics
@synthesize lines, synced;

- (id)initWithLines:(NSArray *)l times:(double *)t count:(NSUInteger)n {
    if ((self = [super init])) {
        lines = [l retain];
        if (t && n) {
            times = (double *)malloc(sizeof(double) * n);
            if (times) { memcpy(times, t, sizeof(double) * n); synced = YES; }
        }
    }
    return self;
}
- (void)dealloc {
    [lines release];
    free(times);
    [super dealloc];
}

- (NSTimeInterval)timeOfLine:(NSInteger)i {
    return (times && i >= 0 && i < (NSInteger)[lines count]) ? times[i] : 0;
}

- (NSInteger)lineIndexAtTime:(double)t {
    if (!times) return -1;
    NSInteger lo = 0, hi = (NSInteger)[lines count] - 1, best = -1;
    while (lo <= hi) {
        NSInteger mid = (lo + hi) / 2;
        if (times[mid] <= t) { best = mid; lo = mid + 1; }
        else hi = mid - 1;
    }
    return best;
}

+ (NSString *)stringFromFileData:(NSData *)data {
    NSUInteger n = [data length];
    if (n == 0 || n > kMaxFileBytes) return nil;
    const unsigned char *b = (const unsigned char *)[data bytes];
    NSString *s = nil;
    if (n >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
        s = [[NSString alloc] initWithBytes:b + 2 length:n - 2 encoding:NSUTF16LittleEndianStringEncoding];
    } else if (n >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
        s = [[NSString alloc] initWithBytes:b + 2 length:n - 2 encoding:NSUTF16BigEndianStringEncoding];
    } else {
        if (n >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) { b += 3; n -= 3; }
        s = [[NSString alloc] initWithBytes:b length:n encoding:NSUTF8StringEncoding];
        if (!s) s = [[NSString alloc] initWithBytes:b length:n encoding:NSISOLatin1StringEncoding];
    }
    return [s autorelease];
}

+ (TPLyrics *)lyricsFromString:(NSString *)text {
    if (![text length]) return nil;
    NSMutableString *norm = [NSMutableString stringWithString:text];
    [norm replaceOccurrencesOfString:@"\r\n" withString:@"\n" options:0 range:NSMakeRange(0, [norm length])];
    [norm replaceOccurrencesOfString:@"\r" withString:@"\n" options:0 range:NSMakeRange(0, [norm length])];
    NSArray *raw = [norm componentsSeparatedByString:@"\n"];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];

    NSMutableArray *timed = [NSMutableArray array];       // {t, s, i}
    NSMutableArray *plain = [NSMutableArray array];
    double offset = 0;                                     // [offset:+250] = lyrics show 250 ms sooner
    int serial = 0;

    for (NSString *rawLine in raw) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:ws];
        NSUInteger n = [line length], i = 0;
        double stamps[24];
        int ns = 0;
        BOOL meta = NO;
        while (i < n && [line characterAtIndex:i] == '[') {
            NSRange close = [line rangeOfString:@"]" options:0 range:NSMakeRange(i, n - i)];
            if (close.location == NSNotFound) break;
            NSString *inner = [line substringWithRange:NSMakeRange(i + 1, close.location - i - 1)];
            double t;
            if (TPStampValue(inner, &t)) {
                if (ns < 24) stamps[ns++] = t;
                i = close.location + 1;
                continue;
            }
            NSRange colon = [inner rangeOfString:@":"];
            if (colon.location != NSNotFound && ns == 0 && TPIsMetaKey([inner substringToIndex:colon.location])) {
                NSString *key = [[inner substringToIndex:colon.location] lowercaseString];
                if ([key isEqualToString:@"offset"]) offset = [[inner substringFromIndex:colon.location + 1] doubleValue] / 1000.0;
                meta = YES;
                i = close.location + 1;
                continue;
            }
            break;                                         // "[Chorus]" and the like: part of the words
        }
        NSString *rest = TPStripWordStamps([[line substringFromIndex:i] stringByTrimmingCharactersInSet:ws]);
        rest = [rest stringByTrimmingCharactersInSet:ws];
        if (ns > 0) {
            for (int k = 0; k < ns; k++)
                [timed addObject:[NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithDouble:stamps[k]], @"t",
                                  rest, @"s", [NSNumber numberWithInt:serial++], @"i", nil]];
        } else if (meta && ![rest length]) {
            continue;
        } else {
            [plain addObject:rest];
        }
        if ([timed count] > 4000 || [plain count] > 4000) break;
    }

    if ([timed count]) {
        NSArray *sorted = [timed sortedArrayUsingFunction:TPCompareEntries context:NULL];
        NSMutableArray *texts = [NSMutableArray array];
        double *ts = (double *)malloc(sizeof(double) * [sorted count]);
        if (!ts) return nil;
        NSUInteger c = 0;
        for (NSDictionary *e in sorted) {
            NSString *s = [e objectForKey:@"s"];
            if (![s length]) continue;                     // a stamp without words marks a pause: the line before just ends
            double t = [[e objectForKey:@"t"] doubleValue] - offset;
            ts[c++] = t < 0 ? 0 : t;
            [texts addObject:s];
        }
        TPLyrics *ly = nil;
        if (c) ly = [[[TPLyrics alloc] initWithLines:texts times:ts count:c] autorelease];
        free(ts);
        return (ly && ly.synced) ? ly : nil;
    }

    // plain: no leading / trailing gaps, never two gaps in a row
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *s in plain) {
        if (![s length] && (![out count] || ![[out lastObject] length])) continue;
        [out addObject:s];
    }
    while ([out count] && ![[out lastObject] length]) [out removeLastObject];
    if (![out count]) return nil;
    return [[[TPLyrics alloc] initWithLines:out times:NULL count:0] autorelease];
}

@end

#pragma mark - JSON (just what lrclib sends)

typedef struct {
    const unsigned char *p, *end;
    NSSet *keep;            // object keys whose values are built; every other value is only skipped (the responses carry a big
                            // "lyricsfile" field nobody here needs)
    int err;
} TPJP;

static void jp_ws(TPJP *j) {
    while (j->p < j->end && (*j->p == ' ' || *j->p == '\n' || *j->p == '\r' || *j->p == '\t')) j->p++;
}

static int jp_hex4(const unsigned char *p) {
    int v = 0;
    for (int i = 0; i < 4; i++) {
        int c = p[i];
        v <<= 4;
        if (c >= '0' && c <= '9') v |= c - '0';
        else if (c >= 'a' && c <= 'f') v |= c - 'a' + 10;
        else if (c >= 'A' && c <= 'F') v |= c - 'A' + 10;
        else return -1;
    }
    return v;
}

static int jp_put_utf8(unsigned char *o, unsigned cp) {
    if (cp < 0x80) { o[0] = (unsigned char)cp; return 1; }
    if (cp < 0x800) { o[0] = (unsigned char)(0xC0 | (cp >> 6)); o[1] = (unsigned char)(0x80 | (cp & 0x3F)); return 2; }
    if (cp < 0x10000) {
        o[0] = (unsigned char)(0xE0 | (cp >> 12)); o[1] = (unsigned char)(0x80 | ((cp >> 6) & 0x3F)); o[2] = (unsigned char)(0x80 | (cp & 0x3F));
        return 3;
    }
    o[0] = (unsigned char)(0xF0 | (cp >> 18)); o[1] = (unsigned char)(0x80 | ((cp >> 12) & 0x3F));
    o[2] = (unsigned char)(0x80 | ((cp >> 6) & 0x3F)); o[3] = (unsigned char)(0x80 | (cp & 0x3F));
    return 4;
}

// At the opening quote. make NO = only step over it.
static NSString *jp_string(TPJP *j, BOOL make) {
    j->p++;
    const unsigned char *s = j->p, *q = s;
    BOOL esc = NO;
    while (q < j->end && *q != '"') {
        if (*q == '\\') { esc = YES; q++; if (q >= j->end) break; }
        q++;
    }
    if (q >= j->end) { j->err = 1; return nil; }
    j->p = q + 1;
    if (!make) return (NSString *)[NSNull null];
    if (!esc) return [[[NSString alloc] initWithBytes:s length:(NSUInteger)(q - s) encoding:NSUTF8StringEncoding] autorelease];
    unsigned char *buf = (unsigned char *)malloc((size_t)(q - s) + 8);
    if (!buf) { j->err = 1; return nil; }
    unsigned char *o = buf;
    for (const unsigned char *r = s; r < q; ) {
        if (*r != '\\') { *o++ = *r++; continue; }
        r++;
        if (r >= q) break;
        unsigned char c = *r++;
        switch (c) {
            case 'n': *o++ = '\n'; break;
            case 't': *o++ = '\t'; break;
            case 'r': *o++ = '\r'; break;
            case 'b': *o++ = '\b'; break;
            case 'f': *o++ = '\f'; break;
            case 'u': {
                int cp = (r + 4 <= q) ? jp_hex4(r) : -1;
                if (cp < 0) break;
                r += 4;
                if (cp >= 0xD800 && cp < 0xDC00 && r + 6 <= q && r[0] == '\\' && r[1] == 'u') {
                    int lo = jp_hex4(r + 2);
                    if (lo >= 0xDC00 && lo < 0xE000) { cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00); r += 6; }
                }
                if (cp >= 0xD800 && cp < 0xE000) cp = 0xFFFD;
                o += jp_put_utf8(o, (unsigned)cp);
                break;
            }
            default: *o++ = c; break;                      // \" \\ \/
        }
    }
    NSString *str = [[[NSString alloc] initWithBytes:buf length:(NSUInteger)(o - buf) encoding:NSUTF8StringEncoding] autorelease];
    free(buf);
    return str;
}

static id jp_value(TPJP *j, BOOL make, int depth);

static id jp_object(TPJP *j, BOOL make, int depth) {
    j->p++;
    NSMutableDictionary *d = make ? [NSMutableDictionary dictionary] : nil;
    jp_ws(j);
    if (j->p < j->end && *j->p == '}') { j->p++; return d ? (id)d : (id)[NSNull null]; }
    while (!j->err) {
        jp_ws(j);
        if (j->p >= j->end || *j->p != '"') { j->err = 1; break; }
        NSString *key = jp_string(j, YES);
        if (j->err) break;
        jp_ws(j);
        if (j->p >= j->end || *j->p != ':') { j->err = 1; break; }
        j->p++;
        BOOL want = make && (!j->keep || [j->keep containsObject:key]);
        id v = jp_value(j, want, depth + 1);
        if (j->err) break;
        if (want && v) [d setObject:v forKey:key];
        jp_ws(j);
        if (j->p < j->end && *j->p == ',') { j->p++; continue; }
        if (j->p < j->end && *j->p == '}') { j->p++; break; }
        j->err = 1;
    }
    return d ? (id)d : (id)[NSNull null];
}

static id jp_array(TPJP *j, BOOL make, int depth) {
    j->p++;
    NSMutableArray *a = make ? [NSMutableArray array] : nil;
    jp_ws(j);
    if (j->p < j->end && *j->p == ']') { j->p++; return a ? (id)a : (id)[NSNull null]; }
    while (!j->err) {
        id v = jp_value(j, make, depth + 1);
        if (j->err) break;
        if (make && v) [a addObject:v];
        jp_ws(j);
        if (j->p < j->end && *j->p == ',') { j->p++; continue; }
        if (j->p < j->end && *j->p == ']') { j->p++; break; }
        j->err = 1;
    }
    return a ? (id)a : (id)[NSNull null];
}

static id jp_value(TPJP *j, BOOL make, int depth) {
    jp_ws(j);
    if (j->p >= j->end || depth > 24) { j->err = 1; return nil; }
    unsigned char c = *j->p;
    if (c == '{') return jp_object(j, make, depth);
    if (c == '[') return jp_array(j, make, depth);
    if (c == '"') return jp_string(j, make);
    if (c == 't' && j->end - j->p >= 4 && !memcmp(j->p, "true", 4)) { j->p += 4; return [NSNumber numberWithBool:YES]; }
    if (c == 'f' && j->end - j->p >= 5 && !memcmp(j->p, "false", 5)) { j->p += 5; return [NSNumber numberWithBool:NO]; }
    if (c == 'n' && j->end - j->p >= 4 && !memcmp(j->p, "null", 4)) { j->p += 4; return [NSNull null]; }
    if (c == '-' || (c >= '0' && c <= '9')) {
        char buf[40];
        size_t n = 0;
        while (j->p < j->end && n < sizeof(buf) - 1 && *j->p && strchr("+-0123456789.eE", *j->p)) buf[n++] = (char)*j->p++;
        buf[n] = 0;
        return [NSNumber numberWithDouble:strtod(buf, NULL)];
    }
    j->err = 1;
    return nil;
}

static id TPJSONParse(NSData *data, NSSet *keep) {
    if (![data length]) return nil;
    TPJP j = { (const unsigned char *)[data bytes], (const unsigned char *)[data bytes] + [data length], keep, 0 };
    id v = jp_value(&j, YES, 0);
    return j.err ? nil : v;
}

#pragma mark - lrclib

static NSString *TPEscape(NSString *s) {
    CFStringRef esc = CFURLCreateStringByAddingPercentEscapes(NULL, (CFStringRef)s, NULL, CFSTR("!*'();:@&=+$,/?#[]%"),
                                                              kCFStringEncodingUTF8);
    NSString *r = esc ? [NSString stringWithString:(NSString *)esc] : @"";
    if (esc) CFRelease(esc);
    return r;
}

// Comparable form of a title: case / accents folded, bracketed parts and a " - Remastered" tail dropped, letters and digits only.
static NSString *TPTitleKey(NSString *s) {
    static NSCharacterSet *alnum = nil;
    if (!alnum) alnum = [[NSCharacterSet alphanumericCharacterSet] retain];
    NSMutableString *m = [NSMutableString stringWithString:s ? s : @""];
    CFStringFold((CFMutableStringRef)m, kCFCompareCaseInsensitive | kCFCompareDiacriticInsensitive | kCFCompareWidthInsensitive, NULL);
    NSMutableString *out = [NSMutableString string];
    int depth = 0;
    NSUInteger n = [m length];
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [m characterAtIndex:i];
        if (c == '(' || c == '[') { depth++; continue; }
        if ((c == ')' || c == ']') && depth > 0) { depth--; continue; }
        if (depth) continue;
        if (c == '-' && i > 0 && i + 1 < n && [m characterAtIndex:i - 1] == ' ' && [m characterAtIndex:i + 1] == ' ') break;
        if ([alnum characterIsMember:c]) [out appendFormat:@"%C", c];
    }
    return out;
}

// The main artist of "A feat. B", "A & B", "A, B": what lrclib's entries and library tags tend to agree on.
static NSString *TPPrimaryArtistRaw(NSString *s) {
    NSString *l = [TPFoldQuotes(s ? s : @"") lowercaseString];
    NSArray *seps = [NSArray arrayWithObjects:@" feat", @" ft.", @" ft ", @" featuring", @" & ", @",", @";", @" and ", @" with ", @" x ", @" / ", nil];
    NSUInteger cut = [l length];
    for (NSString *sep in seps) {
        NSRange r = [l rangeOfString:sep];
        if (r.location != NSNotFound && r.location > 0 && r.location < cut) cut = r.location;
    }
    return [l substringToIndex:cut];
}
static NSString *TPPrimaryArtist(NSString *s) { return TPTitleKey(TPPrimaryArtistRaw(s)); }

static BOOL TPItemMatches(NSDictionary *it, NSString *title, NSString *artist, double dur) {
    NSString *tn = [it objectForKey:@"trackName"];
    if (![tn isKindOfClass:[NSString class]]) tn = [it objectForKey:@"name"];
    NSString *an = [it objectForKey:@"artistName"];
    if (![tn isKindOfClass:[NSString class]] || ![an isKindOfClass:[NSString class]]) return NO;
    NSString *k1 = TPTitleKey(title), *k2 = TPTitleKey(tn);
    if (![k1 length] || ![k1 isEqualToString:k2]) return NO;
    if (![TPPrimaryArtist(artist) isEqualToString:TPPrimaryArtist(an)] &&
        ![TPTitleKey(artist) isEqualToString:TPTitleKey(an)]) return NO;
    id d = [it objectForKey:@"duration"];
    if (dur > 0 && [d isKindOfClass:[NSNumber class]] && [d doubleValue] > 0 && fabs([d doubleValue] - dur) > kLengthTolerance) return NO;
    return YES;
}

static NSString *TPItemText(NSDictionary *it, NSString *field) {
    id v = [it objectForKey:field];
    return ([v isKindOfClass:[NSString class]] && [[(NSString *)v stringByTrimmingCharactersInSet:
                                                    [NSCharacterSet whitespaceAndNewlineCharacterSet]] length]) ? v : nil;
}

// The best matching entry (closest in length) that has `field` filled in.
static NSDictionary *TPPick(NSArray *items, NSString *title, NSString *artist, double dur, NSString *field) {
    NSDictionary *best = nil;
    double bestDiff = 1e9;
    for (id it in items) {
        if (![it isKindOfClass:[NSDictionary class]]) continue;
        if (!TPItemMatches(it, title, artist, dur)) continue;
        if (field && !TPItemText(it, field)) continue;
        id d = [it objectForKey:@"duration"];
        double diff = (dur > 0 && [d isKindOfClass:[NSNumber class]]) ? fabs([d doubleValue] - dur) : 0;
        if (diff < bestDiff) { bestDiff = diff; best = it; }
    }
    return best;
}

static NSSet *TPKeepKeys(void) {
    static NSSet *k = nil;
    if (!k) k = [[NSSet alloc] initWithObjects:@"trackName", @"name", @"artistName", @"albumName", @"duration", @"instrumental",
                 @"plainLyrics", @"syncedLyrics", nil];
    return k;
}

// 1 = found (*text is LRC or plain text), 0 = lrclib has none (*instrumental says whether that is because there is nothing to sing),
// -1 = could not ask. Worker thread.
static int TPLyricsDownload(NSString *title, NSString *artist, NSString *album, double dur, NSString **text, BOOL *instrumental) {
    *text = nil;
    *instrumental = NO;
    BOOL failed = NO;
    NSMutableArray *items = [NSMutableArray array];
    NSString *base = @"https://lrclib.net/api/";
    int st = 0;

    if (dur > 0 && [album length]) {
        NSString *u = [NSString stringWithFormat:@"%@get?track_name=%@&artist_name=%@&album_name=%@&duration=%d", base,
                       TPEscape(title), TPEscape(artist), TPEscape(album), (int)(dur + 0.5)];
        NSData *d = TPDeezerGetURL(u, &st);
        if (d) {
            id o = TPJSONParse(d, TPKeepKeys());
            if ([o isKindOfClass:[NSDictionary class]]) [items addObject:o];
        } else if (st != 404 && st != 400) {
            failed = YES;
        }
        NSDictionary *hit = TPPick(items, title, artist, dur, @"syncedLyrics");
        if (hit) { *text = TPItemText(hit, @"syncedLyrics"); return 1; }
    }

    // not known by this album / length (or no album tag): search, then take the best synchronised entry of any release
    NSString *ftitle = TPFoldQuotes(title), *fartist = TPFoldQuotes(artist);
    NSString *queries[2];
    queries[0] = [NSString stringWithFormat:@"%@search?track_name=%@&artist_name=%@", base, TPEscape(ftitle), TPEscape(fartist)];
    // second try, only when the first found nothing usable: a free-text search on the main artist and the title
    queries[1] = [NSString stringWithFormat:@"%@search?q=%@", base, TPEscape([NSString stringWithFormat:@"%@ %@", TPPrimaryArtistRaw(artist), ftitle])];
    for (int q = 0; q < 2; q++) {
        NSData *d = TPDeezerGetURL(queries[q], &st);
        if (d) {
            id o = TPJSONParse(d, TPKeepKeys());
            if ([o isKindOfClass:[NSArray class]]) [items addObjectsFromArray:o];
            failed = NO;                                   // an answer is an answer, whatever happened before
        } else if (st != 404 && st != 400) {
            failed = YES;
        }
        if (TPPick(items, title, artist, dur, @"syncedLyrics") || TPPick(items, title, artist, dur, @"plainLyrics")) break;
        if (failed) break;
    }
    NSDictionary *hit = TPPick(items, title, artist, dur, @"syncedLyrics");
    if (hit) { *text = TPItemText(hit, @"syncedLyrics"); return 1; }
    hit = TPPick(items, title, artist, dur, @"plainLyrics");     // no synchronised ones anywhere: the plain text will do
    if (hit) { *text = TPItemText(hit, @"plainLyrics"); return 1; }
    if (failed) return -1;
    NSDictionary *ins = TPPick(items, title, artist, dur, nil);
    if (ins && [[ins objectForKey:@"instrumental"] boolValue]) *instrumental = YES;
    return 0;
}

#pragma mark - store

@implementation TPLyricsStore

+ (TPLyricsStore *)shared {
    static TPLyricsStore *s = nil;
    if (!s) s = [[TPLyricsStore alloc] init];
    return s;
}

- (id)init {
    if ((self = [super init])) {
        memory = [[NSMutableDictionary alloc] init];
        pending = [[NSMutableSet alloc] init];
        queue = [[NSOperationQueue alloc] init];
        [queue setMaxConcurrentOperationCount:1];
        NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
        NSString *base = [dirs count] ? [dirs objectAtIndex:0] : NSTemporaryDirectory();
        dir = [[[base stringByAppendingPathComponent:@TP_SUPPORT_DIR] stringByAppendingPathComponent:@"lyrics"] retain];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    return self;
}

- (void)dealloc {
    [memory release]; [pending release]; [queue release]; [dir release];
    [super dealloc];
}

- (TPLyrics *)lyricsForTrack:(TPTrack *)t state:(TPLyricsState *)state {
    NSString *path = t.path;
    if (![path length]) { *state = TPLyricsMissing; return nil; }
    BOOL dl = [TPArtistImages downloadsEnabled];
    NSDictionary *r = [memory objectForKey:path];
    if (r) {
        TPLyricsState st = (TPLyricsState)[[r objectForKey:@"state"] intValue];
        NSTimeInterval age = -[[r objectForKey:@"at"] timeIntervalSinceNow];
        BOOL stale = NO;
        if (st == TPLyricsMissing) stale = age > 120 || (dl && ![[r objectForKey:@"dl"] boolValue]);
        else if (st == TPLyricsOffline) stale = age > kRetryAfter || !dl;
        if (!stale) {
            *state = st;
            return st == TPLyricsReady ? [r objectForKey:@"lyrics"] : nil;
        }
        [memory removeObjectForKey:path];
    }
    *state = TPLyricsLoading;
    if (![pending containsObject:path]) {
        [pending addObject:path];
        NSDictionary *req = [NSDictionary dictionaryWithObjectsAndKeys:path, @"path",
                             t.title ? t.title : @"", @"title",
                             [t.artist length] ? t.artist : (t.albumArtist ? t.albumArtist : @""), @"artist",
                             t.album ? t.album : @"", @"album",
                             [NSNumber numberWithDouble:t.duration], @"duration",
                             [NSNumber numberWithBool:dl], @"dl", nil];
        NSInvocationOperation *op = [[NSInvocationOperation alloc] initWithTarget:self selector:@selector(lookup:) object:req];
        [queue addOperation:op];
        [op release];
    }
    return nil;
}

- (void)purgeMemory { [memory removeAllObjects]; }

#pragma mark worker

- (NSString *)keyForTitle:(NSString *)title artist:(NSString *)artist album:(NSString *)album duration:(double)dur {
    return TPMD5Hex([[NSString stringWithFormat:@"%@\n%@\n%@\n%d", artist, title, album, (int)(dur + 0.5)] lowercaseString]);
}

- (TPLyrics *)lyricsInFile:(NSString *)path {
    NSData *d = [NSData dataWithContentsOfFile:path];
    return [TPLyrics lyricsFromString:[TPLyrics stringFromFileData:d]];
}

// The "name.lrc" and "name.txt" next to a song, any letter case.
- (void)findSidecarsOf:(NSString *)path lrc:(NSString **)lrc txt:(NSString **)txt {
    *lrc = nil; *txt = nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *base = [path stringByDeletingPathExtension];
    NSString *a = [base stringByAppendingPathExtension:@"lrc"], *b = [base stringByAppendingPathExtension:@"txt"];
    if ([fm fileExistsAtPath:a]) *lrc = a;
    if ([fm fileExistsAtPath:b]) *txt = b;
    if (*lrc && *txt) return;
    NSString *folder = [path stringByDeletingLastPathComponent];
    NSString *want = [[[path lastPathComponent] stringByDeletingPathExtension] lowercaseString];
    for (NSString *n in [fm contentsOfDirectoryAtPath:folder error:NULL]) {
        NSString *ext = [[n pathExtension] lowercaseString];
        BOOL isLrc = [ext isEqualToString:@"lrc"], isTxt = [ext isEqualToString:@"txt"];
        if (!isLrc && !isTxt) continue;
        if (![[[n stringByDeletingPathExtension] lowercaseString] isEqualToString:want]) continue;
        if (isLrc && !*lrc) *lrc = [folder stringByAppendingPathComponent:n];
        if (isTxt && !*txt) *txt = [folder stringByAppendingPathComponent:n];
    }
}

// worker thread
- (void)lookup:(NSDictionary *)req {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSString *path = [req objectForKey:@"path"];
    NSString *title = [req objectForKey:@"title"], *artist = [req objectForKey:@"artist"], *album = [req objectForKey:@"album"];
    double dur = [[req objectForKey:@"duration"] doubleValue];
    BOOL dl = [[req objectForKey:@"dl"] boolValue];
    TPLyrics *ly = nil;
    TPLyricsState st = TPLyricsMissing;
    NSFileManager *fm = [NSFileManager defaultManager];

    NSString *lrcPath = nil, *txtPath = nil;
    [self findSidecarsOf:path lrc:&lrcPath txt:&txtPath];
    if (lrcPath) ly = [self lyricsInFile:lrcPath];
    if (!ly) ly = [TPLyrics lyricsFromString:TPReadEmbeddedLyricsForPath(path)];
    if (!ly && txtPath) ly = [self lyricsInFile:txtPath];

    NSString *key = [self keyForTitle:title artist:artist album:album duration:dur];
    NSString *cLrc = [[dir stringByAppendingPathComponent:key] stringByAppendingPathExtension:@"lrc"];
    NSString *cTxt = [[dir stringByAppendingPathComponent:key] stringByAppendingPathExtension:@"txt"];
    NSString *cNone = [[dir stringByAppendingPathComponent:key] stringByAppendingPathExtension:@"none"];
    if (!ly) ly = [fm fileExistsAtPath:cLrc] ? [self lyricsInFile:cLrc] : nil;
    if (!ly) ly = [fm fileExistsAtPath:cTxt] ? [self lyricsInFile:cTxt] : nil;

    if (ly) {
        st = TPLyricsReady;
    } else if (dl && [title length] && [artist length]) {
        BOOL asked = NO;
        if ([fm fileExistsAtPath:cNone]) {
            NSDictionary *at = [fm attributesOfItemAtPath:cNone error:NULL];
            NSDate *m = [at objectForKey:NSFileModificationDate];
            if (m && -[m timeIntervalSinceNow] < kMissingAge) {
                asked = YES;
                NSString *c = [NSString stringWithContentsOfFile:cNone encoding:NSUTF8StringEncoding error:NULL];
                if ([c hasPrefix:@"i"]) st = TPLyricsInstrumental;
            }
        }
        if (!asked) {
            NSString *text = nil;
            BOOL ins = NO;
            int r = TPLyricsDownload(title, artist, album, dur, &text, &ins);
            if (r == 1) {
                ly = [TPLyrics lyricsFromString:text];
                if (ly) {
                    [text writeToFile:ly.synced ? cLrc : cTxt atomically:YES encoding:NSUTF8StringEncoding error:NULL];
                    st = TPLyricsReady;
                }
            }
            if (!ly) {
                if (r == -1) {
                    st = TPLyricsOffline;
                } else {
                    st = ins ? TPLyricsInstrumental : TPLyricsMissing;
                    [(ins ? @"i" : @"n") writeToFile:cNone atomically:YES encoding:NSUTF8StringEncoding error:NULL];
                }
            }
        }
    }
    NSMutableDictionary *res = [NSMutableDictionary dictionaryWithObjectsAndKeys:path, @"path", [NSNumber numberWithInt:(int)st], @"state",
                                [NSDate date], @"at", [NSNumber numberWithBool:dl], @"dl", nil];
    if (ly) [res setObject:ly forKey:@"lyrics"];
    [self performSelectorOnMainThread:@selector(lookedUp:) withObject:res waitUntilDone:NO];
    [pool release];
}

- (void)lookedUp:(NSDictionary *)res {
    NSString *path = [res objectForKey:@"path"];
    [pending removeObject:path];
    if ([memory count] > 24) [memory removeAllObjects];
    [memory setObject:res forKey:path];
    [[NSNotificationCenter defaultCenter] postNotificationName:TPLyricsDidLoadNotification object:self
                                                      userInfo:[NSDictionary dictionaryWithObject:path forKey:@"path"]];
}

#pragma mark cache

- (void)clearDownloaded {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *n in [fm contentsOfDirectoryAtPath:dir error:NULL])
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:n] error:NULL];
    [memory removeAllObjects];
}

- (unsigned long long)downloadedSize {
    unsigned long long total = 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *n in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
        NSDictionary *a = [fm attributesOfItemAtPath:[dir stringByAppendingPathComponent:n] error:NULL];
        total += [[a objectForKey:NSFileSize] unsignedLongLongValue];
    }
    return total;
}

@end
