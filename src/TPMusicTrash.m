#import "TPMusicTrash.h"
#if TP_IS_TEST_BUILD
#import "TPLibrary.h"
#import "TPIPC.h"
#include <sys/stat.h>
#include <unistd.h>
#include <stdlib.h>
#include <errno.h>
#include <limits.h>
#include <fcntl.h>
#include <string.h>
#include <stdio.h>
#include <sys/sysctl.h>
#import <QuartzCore/QuartzCore.h>

static NSString *const TPMusicRoot = @"/var/mobile/Media/Music";
static NSString *const TPTrashName = @".cadenza-trash";

static BOOL TPValidTrashRelative(NSString *relative) {
    if (![relative length] || [relative isAbsolutePath] ||
        !TPIsSupportedExtension([relative pathExtension])) return NO;
    NSArray *parts = [relative componentsSeparatedByString:@"/"];
    if ([parts count] > 13) return NO;
    for (NSString *part in parts)
        if (![part length] || [part hasPrefix:@"."]) return NO;
    return YES;
}

NSString *TPMusicTrashRelativePath(NSString *path) {
    if ([path hasPrefix:@"/private/var/"]) path = [path substringFromIndex:8];
    NSString *prefix = [TPMusicRoot stringByAppendingString:@"/"];
    if (![path hasPrefix:prefix]) return nil;
    NSString *relative = [path substringFromIndex:[prefix length]];
    return TPValidTrashRelative(relative) ? relative : nil;
}

// No redirected, group-writable or different-owner directory in either path.
static BOOL TPVerifiedMusicDir(NSString *path, struct stat *st) {
    if (lstat([path fileSystemRepresentation], st) != 0 || !S_ISDIR(st->st_mode) ||

        (st->st_mode & S_IWOTH)) return NO;
    // For Trash itself and descendants never trust a shared/foreign folder.
    if ([path hasPrefix:[TPMusicRoot stringByAppendingFormat:@"/%@", TPTrashName]] &&
        (st->st_uid != geteuid() || (st->st_mode & (S_IWGRP | S_IWOTH)))) return NO;
    char resolved[PATH_MAX];
    if (!realpath([path fileSystemRepresentation], resolved)) return NO;
    NSString *actual = [NSString stringWithUTF8String:resolved];
    return [actual isEqualToString:path] ||
           [actual isEqualToString:[@"/private" stringByAppendingString:path]];
}

static BOOL TPSameMusicFile(const struct stat *a, const struct stat *b) {
    return S_ISREG(b->st_mode) && a->st_dev == b->st_dev && a->st_ino == b->st_ino &&
           a->st_size == b->st_size && a->st_mtime == b->st_mtime;
}

static NSString *TPDirectoryForRelative(NSString *base, NSString *relative, dev_t device,
                                        BOOL create, struct stat *info) {
    if (create && mkdir([base fileSystemRepresentation], 0700) != 0 && errno != EEXIST) return nil;
    if (!TPVerifiedMusicDir(base, info) || info->st_dev != device) return nil;
    NSArray *parts = [relative componentsSeparatedByString:@"/"];
    NSString *dir = base;
    for (NSUInteger i = 0; i + 1 < [parts count]; i++) {
        dir = [dir stringByAppendingPathComponent:[parts objectAtIndex:i]];
        if (create && mkdir([dir fileSystemRepresentation], 0700) != 0 && errno != EEXIST) return nil;
        if (!TPVerifiedMusicDir(dir, info) || info->st_dev != device) return nil;
    }
    return dir;
}

static void TPCollectMusicTrash(NSString *dir, NSString *prefix, NSMutableArray *out, int depth, dev_t device) {
    if (depth > 12) return;
    struct stat state;
    if (!TPVerifiedMusicDir(dir, &state) || state.st_dev != device) return;
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
        if ([name hasPrefix:@"."]) continue;
        NSString *full = [dir stringByAppendingPathComponent:name];
        if (lstat([full fileSystemRepresentation], &state) != 0 || state.st_dev != device) continue;
        NSString *relative = [prefix length] ? [prefix stringByAppendingPathComponent:name] : name;
        if (S_ISDIR(state.st_mode)) TPCollectMusicTrash(full, relative, out, depth + 1, device);
        else if (S_ISREG(state.st_mode) && TPValidTrashRelative(relative)) [out addObject:relative];
    }
}

NSArray *TPMusicTrashEntries(void) {
    NSMutableArray *out = [NSMutableArray array];
    struct stat root;
    if (TPVerifiedMusicDir(TPMusicRoot, &root)) {
        TPCollectMusicTrash([TPMusicRoot stringByAppendingPathComponent:TPTrashName], @"", out, 0, root.st_dev);
        [out sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    }
    return out;
}

static BOOL TPTrashQueuePathMatches(NSString *path, NSString *live, NSString *canonicalLive,
                                    const struct stat *file) {
    if ([path caseInsensitiveCompare:live] == NSOrderedSame ||
        [[path stringByResolvingSymlinksInPath] caseInsensitiveCompare:canonicalLive] == NSOrderedSame)
        return YES;
    struct stat queued;
    return stat([path fileSystemRepresentation], &queued) == 0 &&
        queued.st_dev == file->st_dev && queued.st_ino == file->st_ino;
}

static NSString *TPMusicTrashQueueGuard(NSString *live, const struct stat *file, BOOL allowQueueEdit, BOOL allowCurrent) {
    NSDictionary *reply = TPIPCRequest([NSDictionary dictionaryWithObject:@"queue" forKey:@"cmd"], 0.75);
    if (![reply isKindOfClass:[NSDictionary class]]) return @"Cannot verify the playback queue.";
    id ok = [reply objectForKey:@"ok"];
    id state = [reply objectForKey:@"state"];
    id paths = [reply objectForKey:@"paths"];
    if (![ok isKindOfClass:[NSNumber class]] || ![ok boolValue] ||
        ![state isKindOfClass:[NSDictionary class]] || ![paths isKindOfClass:[NSArray class]])
        return @"Cannot verify the playback queue.";
    id count = [state objectForKey:@"qcount"], index = [state objectForKey:@"qindex"];
    id playing = [state objectForKey:@"playing"];
    if (![count isKindOfClass:[NSNumber class]] || ![index isKindOfClass:[NSNumber class]] ||
        ![playing isKindOfClass:[NSNumber class]] || [count intValue] != (int)[paths count])
        return @"Cannot verify the playback queue.";
    int current = [index intValue];
    if (current < -1 || current >= [count intValue] || (current < 0 && [playing boolValue]))
        return @"Cannot verify the playback queue.";
    id currentPath = [state objectForKey:@"path"];
    if (current >= 0 && (![currentPath isKindOfClass:[NSString class]] ||
        ![currentPath isEqual:[paths objectAtIndex:(NSUInteger)current]]))
        return @"Cannot verify the current song.";
    NSString *canonicalLive = [live stringByResolvingSymlinksInPath];
    if (allowCurrent && (current < 0 ||
        !TPTrashQueuePathMatches(currentPath, live, canonicalLive, file)))
        return @"The current song changed. Nothing was moved.";
    NSUInteger i = 0;
    int adjusted = -1;
    NSMutableArray *kept = nil;
    for (id path in paths) {
        if (![path isKindOfClass:[NSString class]] || ![path isAbsolutePath])
            return @"Cannot verify the playback queue.";
        if (TPTrashQueuePathMatches(path, live, canonicalLive, file)) {
            if ((int)i == current && !allowCurrent) return @"This is the current song. Use Trash on Now Playing.";
            if (!allowQueueEdit) return @"The playback queue changed. No file was moved.";
            // The original daemon can replace a queue, but cannot edit one in place.
            // Replacing it reloads audio, so do this only while already paused.
            if ([playing boolValue] && !allowCurrent) return @"Pause playback to move other songs in the queue.";
            if (!kept) {
                kept = [NSMutableArray arrayWithArray:[paths subarrayWithRange:NSMakeRange(0, i)]];
                if (current >= 0 && current < (int)i) adjusted = current;
            }
        } else if (kept) {
            if ((int)i == current) adjusted = (int)[kept count];
            [kept addObject:path];
        }
        i++;
    }
    if (!kept) return allowCurrent ? @"The current file could not be matched. Nothing was moved." : nil;
    id time = [state objectForKey:@"time"], shuffle = [state objectForKey:@"shuffle"];
    NSString *wantedPath = currentPath;
    NSNumber *wantedPlaying = [NSNumber numberWithBool:NO];
    if (allowCurrent) {
        NSDictionary *nextReply = TPIPCRequest([NSDictionary dictionaryWithObject:@"upcoming" forKey:@"cmd"], 0.75);
        NSArray *upcoming = [nextReply objectForKey:@"paths"];
        NSDictionary *nextState = [nextReply objectForKey:@"state"];
        if (![upcoming isKindOfClass:[NSArray class]] ||
            ![[nextState objectForKey:@"queueRev"] isEqual:[state objectForKey:@"queueRev"]] ||
            ![[nextState objectForKey:@"trackRev"] isEqual:[state objectForKey:@"trackRev"]])
            return @"The playback queue changed. Nothing was moved.";
        NSUInteger nextAt = NSNotFound;
        for (id candidate in upcoming) {
            nextAt = [kept indexOfObject:candidate];
            if (nextAt != NSNotFound) break;
        }
        if (![kept count]) {
            // A one-song queue needs another existing track before the service can release its decoder.
            for (TPTrack *track in [[TPLibrary shared] tracks]) {
                NSString *candidate = track.path;
                struct stat alternate;
                if ([candidate length] && !TPTrashQueuePathMatches(candidate, live, canonicalLive, file) &&
                    lstat([candidate fileSystemRepresentation], &alternate) == 0 && S_ISREG(alternate.st_mode)) {
                    [kept addObject:candidate];
                    break;
                }
            }
        }
        if (![kept count]) return @"No other playable song was found. Nothing was moved.";
        adjusted = nextAt == NSNotFound ? 0 : (int)nextAt;
        wantedPath = [kept objectAtIndex:(NSUInteger)adjusted];
        wantedPlaying = playing;
        time = [NSNumber numberWithDouble:0];
    }
    if (adjusted < 0 || ![time isKindOfClass:[NSNumber class]] || ![shuffle isKindOfClass:[NSNumber class]])
        return @"Cannot safely update the current song.";
    // Do not replace a queue that has changed since the snapshot.
    NSDictionary *latest = [TPIPCRequest([NSDictionary dictionaryWithObject:@"state" forKey:@"cmd"], 0.75) objectForKey:@"state"];
    if (![latest isKindOfClass:[NSDictionary class]] || ![[latest objectForKey:@"playing"] isEqual:playing] ||
        ![[latest objectForKey:@"path"] isEqual:currentPath] ||
        ![[latest objectForKey:@"qindex"] isEqual:index] ||
        ![[latest objectForKey:@"queueRev"] isEqual:[state objectForKey:@"queueRev"]] ||
        ![[latest objectForKey:@"trackRev"] isEqual:[state objectForKey:@"trackRev"]] ||
        ![[latest objectForKey:@"stateRev"] isEqual:[state objectForKey:@"stateRev"]])
        return @"Playback changed. No file was moved.";
    NSDictionary *changed = TPIPCRequest([NSDictionary dictionaryWithObjectsAndKeys:
        @"setQueue", @"cmd", kept, @"paths", [NSNumber numberWithInt:adjusted], @"index",
        wantedPlaying, @"play", time, @"time", shuffle, @"shuffle", nil], 4.0);
    NSDictionary *verify = TPIPCRequest([NSDictionary dictionaryWithObject:@"queue" forKey:@"cmd"], 1.0);
    NSDictionary *after = [verify objectForKey:@"state"];
    if (![[changed objectForKey:@"ok"] isEqual:[NSNumber numberWithBool:YES]] ||
        ![[verify objectForKey:@"ok"] isEqual:[NSNumber numberWithBool:YES]] ||
        ![[verify objectForKey:@"paths"] isEqual:kept] ||
        ![[after objectForKey:@"qindex"] isEqual:[NSNumber numberWithInt:adjusted]] ||
        ![[after objectForKey:@"path"] isEqual:wantedPath] ||
        ![[after objectForKey:@"playing"] isEqual:wantedPlaying] ||
        [after objectForKey:@"error"])
        return @"Could not confirm the updated queue. No file was moved.";
    return nil;
}


// Fallback when a readable root-owned file can't be hard-linked. Stream to an
// app-owned hidden temp, compare its bytes against the still-open source, then
// publish without replacing any path. Keep source on every uncertain outcome.
static BOOL TPCopyToTrashSafely(const char *src, const char *dst, NSString *dir,
                                const struct stat *expected) {
    NSString *pattern = [dir stringByAppendingPathComponent:@".trash-copy-XXXXXX"];
    char temp[PATH_MAX];
    const char *bytes = [pattern fileSystemRepresentation];
    if (!bytes || strlen(bytes) >= sizeof(temp)) { errno = ENAMETOOLONG; return NO; }
    strcpy(temp, bytes);
    int in = open(src, O_RDONLY | O_NOFOLLOW);
    if (in < 0) return NO;
    struct stat st, copied, tempStat;
    int out = -1, code = EIO;
    BOOL published = NO;
    unsigned char buf[8192], check[8192];
    off_t length = 0;
    ssize_t n;
    if (fstat(in, &st) != 0 || !TPSameMusicFile(expected, &st)) goto finish;
    out = mkstemp(temp);
    if (out < 0) { code = errno; goto finish; }
    if (fstat(out, &tempStat) != 0) goto finish;
    for (;;) {
        n = read(in, buf, sizeof(buf));
        if (n < 0 && errno == EINTR) continue;
        if (n < 0) { code = errno; goto finish; }
        if (!n) break;
        if (length > expected->st_size - n) goto finish;
        for (ssize_t sent = 0; sent < n;) {
            ssize_t w = write(out, buf + sent, (size_t)(n - sent));
            if (w < 0 && errno == EINTR) continue;
            if (w <= 0) { code = errno; goto finish; }
            sent += w;
        }
        length += n;
    }
    if (length != expected->st_size || fsync(out) != 0 ||
        lseek(in, 0, SEEK_SET) != 0 || lseek(out, 0, SEEK_SET) != 0) goto finish;
    for (off_t readback = 0; readback < length;) {
        n = read(in, buf, sizeof(buf));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0 || readback > length - n) goto finish;
        for (ssize_t got = 0; got < n;) {
            ssize_t m = read(out, check + got, (size_t)(n - got));
            if (m < 0 && errno == EINTR) continue;
            if (m <= 0) goto finish;
            got += m;
        }
        if (memcmp(buf, check, (size_t)n) != 0) goto finish;
        readback += n;
    }
    if (fstat(in, &st) != 0 || !TPSameMusicFile(expected, &st) ||
        st.st_ctime != expected->st_ctime || st.st_nlink != 1 ||
        lstat(src, &st) != 0 || !TPSameMusicFile(expected, &st) ||
        lstat(temp, &copied) != 0 || copied.st_ino != tempStat.st_ino || copied.st_dev != tempStat.st_dev ||
        fstat(out, &copied) != 0 || copied.st_size != expected->st_size) goto finish;
    if (link(temp, dst) != 0) { code = errno; goto finish; }
    if (lstat(dst, &st) != 0 || !TPSameMusicFile(&copied, &st)) goto finish;
    published = YES;
finish:
    close(in);
    if (out >= 0) {
        close(out);
        unlink(temp); // private hidden file created by this attempt
    }
    if (!published) errno = code;
    return published;
}

static NSString *TPMusicTrashAct(NSString *relative, BOOL restoring, unsigned long long bytes, double mtime, BOOL nowPlaying) {
    if (!TPValidTrashRelative(relative)) return @"Only ordinary audio files in the Music folder are supported.";
    TPLibrary *library = [TPLibrary shared];
    if (library.scanning) return @"Wait for the library scan to finish, then try again.";
    struct stat root, liveDirStat, trashDirStat, original, sourceNow, linked, check;
    if (!TPVerifiedMusicDir(TPMusicRoot, &root)) return @"Cannot verify the Music directory.";
    NSString *trashBase = [TPMusicRoot stringByAppendingPathComponent:TPTrashName];
    NSString *liveDir = TPDirectoryForRelative(TPMusicRoot, relative, root.st_dev, NO, &liveDirStat);
    if (!liveDir) return @"Cannot verify the original folder; no file was moved.";
    NSString *live = [TPMusicRoot stringByAppendingPathComponent:relative];
    NSString *held = [trashBase stringByAppendingPathComponent:relative];
    NSString *trashDir = restoring ? TPDirectoryForRelative(trashBase, relative, root.st_dev, NO, &trashDirStat) : nil;
    if (restoring && !trashDir) return @"Cannot verify the trash directory.";
    const char *src = [(restoring ? held : live) fileSystemRepresentation];
    const char *dst = [(restoring ? live : held) fileSystemRepresentation];
    if (lstat(src, &original) != 0) {
        if (errno == ENOENT) return @"The source file was not found. Rescan the library.";
        return [NSString stringWithFormat:@"Cannot inspect the song (errno %d).", errno];
    }
    if (!S_ISREG(original.st_mode)) return @"The source is not a regular audio file.";
    if (original.st_nlink != 1) return @"The file has multiple hard links; it was not moved.";
    if (original.st_size <= 0 || original.st_dev != root.st_dev) return @"Unsupported source file or volume.";
    // A root-owned import with directory write permission can still be moved.
    // Do not chown it or require the source file to be writable.
    if (!restoring && ((unsigned long long)original.st_size != bytes || (double)original.st_mtime != mtime))
        return @"Song file changed after the library scan. Rescan before moving it.";
    NSString *guard = TPMusicTrashQueueGuard(live, &original, !restoring, nowPlaying);
    if (guard) return guard;
    if (!restoring) {
        trashDir = TPDirectoryForRelative(trashBase, relative, root.st_dev, YES, &trashDirStat);
        if (!trashDir) return @"Could not create a safe trash folder; the original remains.";
    }
    if (!TPVerifiedMusicDir(liveDir, &check) || check.st_dev != liveDirStat.st_dev || check.st_ino != liveDirStat.st_ino ||
        !TPVerifiedMusicDir(trashDir, &check) || check.st_dev != trashDirStat.st_dev || check.st_ino != trashDirStat.st_ino ||
        lstat(src, &sourceNow) != 0 || sourceNow.st_nlink != 1 || !TPSameMusicFile(&original, &sourceNow))
        return @"A source or folder changed while checking. No file was moved.";
    // Atomically add the second name without replacing anything. If a later
    // check fails, keep both names rather than risking the last copy.
    BOOL copied = NO;
    if (link(src, dst) != 0) {
        int reason = errno;
        if (reason == EPERM || reason == EACCES) {
            copied = TPCopyToTrashSafely(src, dst, restoring ? liveDir : trashDir, &original);
            if (!copied) reason = errno;
        }
        if (!copied) {
            if (reason == EEXIST) return @"A same-named file already exists. Nothing was overwritten.";
            if (reason == EPERM || reason == EACCES) return @"No permission to move this song. The source was kept.";
            return [NSString stringWithFormat:@"Could not move the song (errno %d). Source kept.", reason];
        }
    }
    if (lstat(src, &sourceNow) != 0 || lstat(dst, &linked) != 0 ||
        !TPSameMusicFile(&original, &sourceNow) ||
        (copied ? (!S_ISREG(linked.st_mode) || linked.st_size != original.st_size ||
                    sourceNow.st_nlink != 1 || linked.st_nlink != 1 || sourceNow.st_ctime != original.st_ctime)
                : (!TPSameMusicFile(&original, &linked) || sourceNow.st_nlink != 2 || linked.st_nlink != 2)))
        return @"Could not verify both paths. No source unlink was attempted.";
    if (unlink(src) != 0) return @"The source could not be removed. Both paths were kept.";
    return nil;
}
static NSString *const TPKeepKey = @"TPTrashRetentionDaysV1";
static NSString *const TPClockKey = @"TPTrashClockConfirmationV1";
static NSString *const TPEntriesKey = @"TPTrashExpiryEntriesV1";

NSInteger TPMusicTrashRetentionDays(void) {
    return [[NSUserDefaults standardUserDefaults] integerForKey:TPKeepKey];
}

static NSString *TPCurrentBoot(void) {
    struct timeval boot;
    size_t size = sizeof(boot);
    int mib[2] = {CTL_KERN, KERN_BOOTTIME};
    if (sysctl(mib, 2, &boot, &size, NULL, 0) != 0 || !boot.tv_sec) return nil;
    return [NSString stringWithFormat:@"%lld.%ld", (long long)boot.tv_sec, (long)boot.tv_usec];
}

static BOOL TPConfirmedTrashClock(void) {
    NSDictionary *a = [[NSUserDefaults standardUserDefaults] dictionaryForKey:TPClockKey];
    NSString *boot = TPCurrentBoot();
    if (!boot || ![boot isEqual:[a objectForKey:@"boot"]]) return NO;
    double wall = [[NSDate date] timeIntervalSince1970], ticks = CACurrentMediaTime();
    double elapsed = ticks - [[a objectForKey:@"tick"] doubleValue];
    double measured = wall - [[a objectForKey:@"wall"] doubleValue];
    double drift = measured - elapsed;
    // Invalid wall dates, reboot, or a clock jump all pause cleanup.
    return wall >= 1735689600 && elapsed >= 0 && measured >= 0 && drift >= -300 && drift <= 300;
}

NSString *TPMusicTrashRetentionLabel(void) {
    NSInteger days = TPMusicTrashRetentionDays();
    if (days <= 0) return @"Never";
    return TPConfirmedTrashClock() ? [NSString stringWithFormat:@"%ld days", (long)days] : @"Check clock";
}

void TPMusicTrashSetRetentionDays(NSInteger days) {
    if (days != 0 && days != 3 && days != 7 && days != 14 && days != 30) return;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:days forKey:TPKeepKey];
    NSString *boot = TPCurrentBoot();
    if (days > 0 && boot) {
        [ud setObject:[NSDictionary dictionaryWithObjectsAndKeys:boot, @"boot",
            [NSNumber numberWithDouble:[[NSDate date] timeIntervalSince1970]], @"wall",
            [NSNumber numberWithDouble:CACurrentMediaTime()], @"tick", nil] forKey:TPClockKey];
    } else [ud removeObjectForKey:TPClockKey];
    [ud synchronize];
}

static NSMutableDictionary *TPTrashExpiryEntries(void) {
    NSDictionary *entries = [[NSUserDefaults standardUserDefaults] dictionaryForKey:TPEntriesKey];
    return entries ? [NSMutableDictionary dictionaryWithDictionary:entries] : [NSMutableDictionary dictionary];
}

static void TPSaveTrashExpiry(NSMutableDictionary *entries) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:entries forKey:TPEntriesKey];
    [ud synchronize];
}

static void TPTrackTrashExpiry(NSString *relative, BOOL restoring) {
    NSMutableDictionary *entries = TPTrashExpiryEntries();
    [entries removeObjectForKey:relative];
    NSInteger days = TPMusicTrashRetentionDays();
    if (!restoring && days > 0 && TPConfirmedTrashClock()) {
        NSString *held = [[TPMusicRoot stringByAppendingPathComponent:TPTrashName] stringByAppendingPathComponent:relative];
        struct stat file;
        if (lstat([held fileSystemRepresentation], &file) == 0 && S_ISREG(file.st_mode) && file.st_nlink == 1) {
            [entries setObject:[NSDictionary dictionaryWithObjectsAndKeys:
                [NSNumber numberWithDouble:[[NSDate date] timeIntervalSince1970] + days * 86400.0], @"expires",
                [NSNumber numberWithUnsignedLongLong:file.st_dev], @"dev",
                [NSNumber numberWithUnsignedLongLong:file.st_ino], @"ino",
                [NSNumber numberWithLongLong:file.st_size], @"size",
                [NSNumber numberWithLongLong:file.st_mtime], @"mtime", nil] forKey:relative];
        }
    }
    TPSaveTrashExpiry(entries);
}

void TPMusicTrashExpireOnForeground(void) {
    if (TPMusicTrashRetentionDays() <= 0 || !TPConfirmedTrashClock()) return;
    NSMutableDictionary *entries = TPTrashExpiryEntries();
    if (![entries count]) return;
    NSString *base = [TPMusicRoot stringByAppendingPathComponent:TPTrashName];
    double now = [[NSDate date] timeIntervalSince1970];
    struct stat root, dir, file, live;
    if (!TPVerifiedMusicDir(TPMusicRoot, &root)) return;
    NSUInteger removed = 0;
    for (NSString *relative in [entries allKeys]) {
        if (removed >= 12 || !TPConfirmedTrashClock()) break;
        NSDictionary *entry = [entries objectForKey:relative];
        if (!TPValidTrashRelative(relative) || ![entry isKindOfClass:[NSDictionary class]] ||
            ![[entry objectForKey:@"expires"] isKindOfClass:[NSNumber class]] ||
            [[entry objectForKey:@"expires"] doubleValue] > now) continue;
        if (!TPDirectoryForRelative(base, relative, root.st_dev, NO, &dir)) continue;
        NSString *held = [base stringByAppendingPathComponent:relative];
        NSString *original = [TPMusicRoot stringByAppendingPathComponent:relative];
        // A newly uploaded/conflicting original is not evidence that this
        // older copy is expendable. Leave it for manual review.
        if (lstat([original fileSystemRepresentation], &live) == 0 || errno != ENOENT) continue;
        if (lstat([held fileSystemRepresentation], &file) != 0 || !S_ISREG(file.st_mode) ||
            file.st_nlink != 1 || file.st_dev != root.st_dev ||
            (unsigned long long)file.st_dev != [[entry objectForKey:@"dev"] unsignedLongLongValue] ||
            (unsigned long long)file.st_ino != [[entry objectForKey:@"ino"] unsignedLongLongValue] ||
            (long long)file.st_size != [[entry objectForKey:@"size"] longLongValue] ||
            (long long)file.st_mtime != [[entry objectForKey:@"mtime"] longLongValue]) continue;
        if (unlink([held fileSystemRepresentation]) == 0) {
            [entries removeObjectForKey:relative];
            removed++;
        }
    }
    if (removed) TPSaveTrashExpiry(entries);
}

NSDictionary *TPMusicTrashDeletionSnapshot(NSString *relative) {
    if (!TPValidTrashRelative(relative)) return nil;
    struct stat root, folder, file, original;
    if (!TPVerifiedMusicDir(TPMusicRoot, &root)) return nil;
    NSString *base = [TPMusicRoot stringByAppendingPathComponent:TPTrashName];
    if (!TPDirectoryForRelative(base, relative, root.st_dev, NO, &folder)) return nil;
    NSString *held = [base stringByAppendingPathComponent:relative];
    NSString *live = [TPMusicRoot stringByAppendingPathComponent:relative];
    if (lstat([live fileSystemRepresentation], &original) == 0 || errno != ENOENT) return nil;
    if (lstat([held fileSystemRepresentation], &file) != 0 || !S_ISREG(file.st_mode) ||
        file.st_nlink != 1 || file.st_dev != root.st_dev || file.st_size <= 0) return nil;
    return [NSDictionary dictionaryWithObjectsAndKeys:
        relative, @"path",
        [NSNumber numberWithUnsignedLongLong:file.st_dev], @"dev",
        [NSNumber numberWithUnsignedLongLong:folder.st_ino], @"folder",
        [NSNumber numberWithUnsignedLongLong:file.st_ino], @"ino",
        [NSNumber numberWithLongLong:file.st_size], @"size",
        [NSNumber numberWithLongLong:file.st_mtime], @"mtime",
        [NSNumber numberWithLongLong:file.st_ctime], @"ctime", nil];
}

static NSString *TPMusicTrashUnlinkConfirmed(NSString *relative, NSDictionary *snapshot) {
    if (!snapshot || ![TPMusicTrashDeletionSnapshot(relative) isEqualToDictionary:snapshot])
        return @"The Trash entry changed. Nothing was permanently deleted.";
    NSString *base = [TPMusicRoot stringByAppendingPathComponent:TPTrashName];
    NSString *held = [base stringByAppendingPathComponent:relative];
    if (unlink([held fileSystemRepresentation]) != 0)
        return [NSString stringWithFormat:@"Could not permanently delete the song (errno %d).", errno];

    return nil;
}

NSString *TPMusicTrashDeleteConfirmed(NSString *relative, NSDictionary *snapshot) {
    NSString *error = TPMusicTrashUnlinkConfirmed(relative, snapshot);
    if (!error) TPTrackTrashExpiry(relative, YES);
    return error;
}

static NSUInteger TPApplyTrashBatch(NSArray *snapshots, BOOL restoring) {
    NSMutableDictionary *entries = TPTrashExpiryEntries();
    NSUInteger removed = 0;
    BOOL changed = NO;
    for (NSDictionary *snapshot in snapshots) {
        NSString *relative = [snapshot objectForKey:@"path"];
        if (restoring) {
            if (![TPMusicTrashDeletionSnapshot(relative) isEqualToDictionary:snapshot] ||
                TPMusicTrashAct(relative, YES, 0, 0, NO)) continue;
        } else if (TPMusicTrashUnlinkConfirmed(relative, snapshot)) continue;
        if ([entries objectForKey:relative]) {
            [entries removeObjectForKey:relative];
            changed = YES;
        }
        removed++;
    }
    if (changed) TPSaveTrashExpiry(entries);
    return removed;
}

NSUInteger TPMusicTrashDeleteBatchConfirmed(NSArray *snapshots) {
    return TPApplyTrashBatch(snapshots, NO);
}
NSUInteger TPMusicTrashRestoreBatchConfirmed(NSArray *snapshots) {
    return TPApplyTrashBatch(snapshots, YES);
}

NSString *TPMusicTrashMove(NSString *relative, unsigned long long bytes, double mtime) {
    NSString *error = TPMusicTrashAct(relative, NO, bytes, mtime, NO);
    if (!error) TPTrackTrashExpiry(relative, NO);
    return error;
}
NSString *TPMusicTrashMoveCurrent(NSString *relative, unsigned long long bytes, double mtime) {
    NSString *error = TPMusicTrashAct(relative, NO, bytes, mtime, YES);
    if (!error) {
        TPTrackTrashExpiry(relative, NO);
        [[TPLibrary shared] rescan];
    }
    return error;
}

NSString *TPMusicTrashTransfer(NSString *relative, BOOL restoring) {
    if (!restoring) return @"Moving a song requires a confirmed library entry.";
    NSString *error = TPMusicTrashAct(relative, YES, 0, 0, NO);
    if (!error) {
        TPTrackTrashExpiry(relative, YES);
        [[TPLibrary shared] rescan];
    }
    return error;
}
#endif
