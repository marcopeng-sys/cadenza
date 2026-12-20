#import "TPFavorites.h"
#if TP_IS_TEST_BUILD
#import "TPLibrary.h"
#import "TPMusicTrash.h"
#include <sys/stat.h>

static NSString *const kTPFavoritePathsKey = @"TPFavoritePathsV1";
NSString *const TPFavoritesDidChangeNotification = @"TPFavoritesDidChangeNotification";
static NSMutableArray *favoritePaths;
static NSMutableSet *favoritePathSet;

static void TPReadFavoritePaths(void) {
    if (favoritePaths) return;
    favoritePaths = [[NSMutableArray alloc] init];
    favoritePathSet = [[NSMutableSet alloc] init];
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kTPFavoritePathsKey];
    for (id path in saved) {
        if (![path isKindOfClass:[NSString class]] || ![path length] ||
            [favoritePathSet containsObject:path]) continue;
        [favoritePaths addObject:path];
        [favoritePathSet addObject:path];
    }
}

BOOL TPFavoriteContainsPath(NSString *path) {
    if (![path length]) return NO;
    TPReadFavoritePaths();
    return [favoritePathSet containsObject:path];
}

void TPFavoriteTogglePath(NSString *path) {
    if (![path length]) return;
    TPReadFavoritePaths();
    if ([favoritePathSet containsObject:path]) {
        [favoritePathSet removeObject:path];
        [favoritePaths removeObject:path];
    } else {
        [favoritePaths addObject:path];
        [favoritePathSet addObject:path];
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:[NSArray arrayWithArray:favoritePaths] forKey:kTPFavoritePathsKey];
    [defaults synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:TPFavoritesDidChangeNotification object:nil];
}

NSArray *TPFavoriteTracks(void) {
    TPReadFavoritePaths();
    TPLibrary *library = [TPLibrary shared];
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:[favoritePaths count]];
    for (NSString *path in favoritePaths) {
        TPTrack *track = [library trackForPath:path];
        // A rescan may briefly omit a song. Hide unresolved items, but never
        // discard a saved favorite merely because the library changed.
        if (track) [result addObject:track];
    }
    return result;
}
NSUInteger TPFavoriteAddTracks(NSArray *tracks) {
    TPReadFavoritePaths();
    NSUInteger added = 0;
    for (TPTrack *track in tracks) {
        NSString *path = track.path;
        if (![path length] || [favoritePathSet containsObject:path]) continue;
        [favoritePaths addObject:path];
        [favoritePathSet addObject:path];
        added++;
    }
    if (added) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        [ud setObject:[NSArray arrayWithArray:favoritePaths] forKey:kTPFavoritePathsKey];
        [ud synchronize];
        [[NSNotificationCenter defaultCenter] postNotificationName:TPFavoritesDidChangeNotification object:nil];
    }
    return added;
}

static NSString *const TPUserPlaylistsKey = @"TPCadenzaPlaylistsV1";
NSArray *TPUserPlaylists(void) {
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:TPUserPlaylistsKey];
    NSMutableArray *valid = [NSMutableArray array];
    for (id item in saved) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        id name = [item objectForKey:@"name"], paths = [item objectForKey:@"paths"];
        if ([name isKindOfClass:[NSString class]] && [name length] && [paths isKindOfClass:[NSArray class]])
            [valid addObject:item];
    }
    return valid;
}

NSString *TPCreateUserPlaylist(NSString *title, NSArray *tracks) {
    NSString *name = [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![name length] || [name length] > 64) return @"Enter a playlist name of 1–64 characters.";
    NSMutableArray *saved = [NSMutableArray arrayWithArray:TPUserPlaylists()];
    for (NSDictionary *existing in saved)
        if ([[existing objectForKey:@"name"] caseInsensitiveCompare:name] == NSOrderedSame)
            return @"A playlist with this name already exists.";
    NSMutableArray *paths = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (TPTrack *t in tracks) {
        NSString *p = t.path;
        if (![p length] || [seen containsObject:p]) continue;
        [seen addObject:p];
        [paths addObject:p];
    }
    if (![paths count]) return @"Select at least one song.";
    [saved addObject:[NSDictionary dictionaryWithObjectsAndKeys:name, @"name", paths, @"paths", nil]];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:saved forKey:TPUserPlaylistsKey];
    [ud synchronize];
    return nil;
}

NSArray *TPUserPlaylistTracks(NSDictionary *playlist) {
    NSMutableArray *resolved = [NSMutableArray array];
    TPLibrary *lib = [TPLibrary shared];
    for (id path in [playlist objectForKey:@"paths"]) {
        if (![path isKindOfClass:[NSString class]]) continue;
        TPTrack *track = [lib trackForPath:path];
        if (track) [resolved addObject:track];
    }
    return resolved;
}
static NSString *const TPHiddenImportsKey = @"TPCadenzaHiddenImportsV1";

BOOL TPDeleteUserPlaylist(NSDictionary *playlist) {
    if (!playlist) return NO;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSArray *importKeys = [playlist objectForKey:@"importKeys"];
    if ([importKeys count]) {
        NSArray *old = [ud arrayForKey:TPHiddenImportsKey];
        NSMutableSet *hidden = [NSMutableSet setWithArray:(old ?: [NSArray array])];
        [hidden addObjectsFromArray:importKeys];
        [ud setObject:[hidden allObjects] forKey:TPHiddenImportsKey];
    } else {
        NSArray *existing = [TPUserPlaylists() retain];
        NSMutableArray *lists = [NSMutableArray arrayWithArray:existing];
        NSUInteger index = [lists indexOfObject:playlist];
        [existing release];
        if (index == NSNotFound) return NO;
        [lists removeObjectAtIndex:index];
        [ud setObject:lists forKey:TPUserPlaylistsKey];
    }
    return [ud synchronize];
}

static NSInteger TPImportOrder(id a, id b, void *context) {
    long long x = [[a objectForKey:@"time"] longLongValue], y = [[b objectForKey:@"time"] longLongValue];
    if (x < y) return NSOrderedAscending;
    if (x > y) return NSOrderedDescending;
    return [[a objectForKey:@"path"] compare:[b objectForKey:@"path"]];
}

static NSDictionary *TPImportGroup(NSArray *group, NSDateFormatter *formatter) {
    NSMutableArray *paths = [NSMutableArray arrayWithCapacity:[group count]];
    NSMutableArray *keys = [NSMutableArray arrayWithCapacity:[group count]];
    for (NSDictionary *entry in group) {
        [paths addObject:[entry objectForKey:@"path"]];
        [keys addObject:[entry objectForKey:@"importKey"]];
    }
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:[[[group objectAtIndex:0] objectForKey:@"time"] doubleValue]];
    return [NSDictionary dictionaryWithObjectsAndKeys:
        [NSString stringWithFormat:@"Import %@", [formatter stringFromDate:date]], @"name",
        paths, @"paths", keys, @"importKeys", nil];
}

NSArray *TPImportPlaylists(void) {
    // Until the sender supplies a batch ID, infer contiguous uploads from
    // the iPod filesystem's creation time, not the track tags or mtime.
    double now = [[NSDate date] timeIntervalSince1970];
    if (now < 1735689600) return [NSArray array];
    NSArray *old = [[NSUserDefaults standardUserDefaults] arrayForKey:TPHiddenImportsKey];
    NSSet *hidden = [NSSet setWithArray:(old ?: [NSArray array])];
    NSMutableArray *records = [NSMutableArray array];
    for (TPTrack *track in [[TPLibrary shared] tracks]) {
        if (!TPMusicTrashRelativePath(track.path)) continue; // not iTunes or Trash
        struct stat f;
        if (lstat([track.path fileSystemRepresentation], &f) != 0 || !S_ISREG(f.st_mode)) continue;
        long long when = (long long)f.st_birthtimespec.tv_sec;
        if (when < now - 30 * 86400 || when > now + 300) continue;
        NSString *key = [NSString stringWithFormat:@"%lld:%@", when, track.path];
        if ([hidden containsObject:key]) continue;
        [records addObject:[NSDictionary dictionaryWithObjectsAndKeys:
            track.path, @"path", key, @"importKey", [NSNumber numberWithLongLong:when], @"time", nil]];
    }
    [records sortUsingFunction:TPImportOrder context:NULL];
    NSDateFormatter *formatter = [[[NSDateFormatter alloc] init] autorelease];
    formatter.dateFormat = @"MM-dd HH:mm";
    NSMutableArray *groups = [NSMutableArray array], *group = [NSMutableArray array];
    long long previous = 0;
    for (NSDictionary *entry in records) {
        long long when = [[entry objectForKey:@"time"] longLongValue];
        if ([group count] && when - previous >= 300) {
            [groups addObject:TPImportGroup(group, formatter)];
            [group removeAllObjects];
        }
        [group addObject:entry];
        previous = when;
    }
    if ([group count]) [groups addObject:TPImportGroup(group, formatter)];
    return [[groups reverseObjectEnumerator] allObjects];
}
#endif
