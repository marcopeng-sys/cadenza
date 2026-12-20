#import "TPNowPlaying.h"
#import "TPPlayer.h"
#import "TPTheme.h"
#import "TPArtwork.h"
#import "TPModels.h"
#import "TPLyrics.h"
#import "TPArtistImages.h"
#import "TPAudioInfo.h"
#import "TPBuildConfig.h"
#import "TPFavorites.h"
#import "TPMusicTrash.h"
#import "TPLibrary.h"
#import <QuartzCore/QuartzCore.h>
#include <sys/stat.h>
#include <math.h>

#if TP_IS_TEST_BUILD
@interface TPNowPlayingController ()
- (void)clearTransportHold;
- (void)updateFavoriteButton;
- (void)toggleFavorite;
- (void)transportHold:(UILongPressGestureRecognizer *)g;
- (void)repeatTransportHoldIfDue;
- (void)transportWillResignActive:(NSNotification *)note;
@end
#endif

@implementation TPNowPlayingController
@synthesize delegate, sheetSize, bottomInset, volumeSliderOn;

- (void)viewDidUnload {
#if TP_IS_TEST_BUILD
    [self clearTransportHold];
#endif
    // iOS 4 may unload an off-screen controller's view under memory pressure.
    // These ivars are non-owning pointers into that view hierarchy.
    [timer invalidate];
    timer = nil;
    [lyricsTimer invalidate];
    lyricsTimer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];

    backdrop = nil;
    artView = nil;
    artGloss = nil;
    titleLabel = nil;
    artistLabel = nil;
    albumLabel = nil;
    audioInfoLabel = nil;       // non-owning pointer into the unloaded view
    elapsedLabel = nil;
    remainingLabel = nil;
    scrubber = nil;
    volumeView = nil;           // non-owning pointer into the unloaded view hierarchy
    playButton = nil;
    prevButton = nil;
    nextButton = nil;
    shuffleButton = nil;
    repeatButton = nil;
    closeButton = nil;
    queueButton = nil;
    lyricsButton = nil;
    favoriteButton = nil;
    trashCurrentButton = nil;
    lyricsView = nil;
    miniArt = nil;
    miniTitle = nil;
    miniArtist = nil;
    queueTable = nil;

    [super viewDidUnload];
}

- (void)dealloc {
#if TP_IS_TEST_BUILD
    [self clearTransportHold];
#endif
    [pendingCurrentTrash release];
    [queueRows release];
    [timer invalidate];
    [lyricsTimer invalidate];
    lyricsView.delegate = nil;
    [lyricsPath release];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [shownKey release];
    [artShownKey release];
    [super dealloc];
}

static UILabel *TPLabel(CGRect f, UIFont *font, UIColor *color, UITextAlignment al) {
    UILabel *l = [[[UILabel alloc] initWithFrame:f] autorelease];
    l.font = font;
    l.textColor = color;
    l.textAlignment = al;
    l.backgroundColor = [UIColor clearColor];
    return l;
}

static UIButton *TPIconButton(CGRect f, SEL sel, id target) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = f;
    b.showsTouchWhenHighlighted = NO;       // pressed = dimmed picture (TPSetDimButtonImage), not the white glow
    [b addTarget:target action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

// P3-R1: opt-in on-screen volume slider. Default OFF (Marco's broken hardware
// keys are the exception, not the rule). NSUserDefaults is bundle-scoped, so
// the test build and release build keep independent settings.
+ (BOOL)volumeSliderEnabled {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud objectForKey:@"TPShowVolumeSlider"] == nil) return NO;
    return [ud boolForKey:@"TPShowVolumeSlider"];
}

#if TP_IS_TEST_BUILD
static UIImage *TPNowPlayingTrashIcon(UIColor *color) {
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

static UIImage *TPFavoriteHeart(UIColor *color, BOOL filled) {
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
#endif

- (void)loadView {
    CGSize sz = sheetSize;
    if (sz.width < 1 || sz.height < 1) sz = [[UIScreen mainScreen] applicationFrame].size;
    CGFloat W = sz.width, H = sz.height;
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, H)];
    v.backgroundColor = [TPTheme background];
    v.clipsToBounds = YES;
    self.view = v;
    [v release];

    backdrop = [[UIImageView alloc] initWithFrame:v.bounds];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [v addSubview:backdrop];
    [backdrop release];

    // ---- layout, anchored from the bottom so taller screens just get more air
    // P3-R1: the volume slider strip exists only when the user opted in
    // (TPShowVolumeSlider, default OFF). ON reserves 18 pt below the transport
    // row (playCY = H-62); OFF restores the original control space and gives
    // the artwork back the 32 pt. No control overlaps either way.
    volumeSliderOn = [[self class] volumeSliderEnabled];
    // P3-R2 BUG-02: OFF must keep the 72pt play button fully inside the view.
    // play button half-height is 36; 30 left the bottom 6pt clipped on 320x480.
    CGFloat playCY = H - (volumeSliderOn ? 62 : 40) - bottomInset;
    CGFloat timesY = playCY - 58;
    CGFloat scrubY = timesY - 22;
    // P3: lift the title/artist/album block by 16 pt to make one line for the
    // audio-source info row between the album name and the progress bar.
    // scrubY/playCY stay anchored to the bottom, so no control is squeezed.
    CGFloat artistY = scrubY - 62;
    CGFloat albumY = artistY + 22;
    CGFloat titleY = artistY - 28;
    CGFloat topPad = 44;
    artSize = titleY - 10 - topPad;
    if (artSize > W - 56) artSize = W - 56;
    if (artSize < 120) artSize = 120;
    CGFloat artY = topPad + (titleY - 10 - topPad - artSize) / 2;

    closeButton = TPIconButton(CGRectMake((W - 80) / 2, 4, 80, 38), @selector(close), self);
    TPSetDimButtonImage(closeButton, [TPTheme icon:TPIconChevronDown size:28 color:[TPTheme ink75]]);
    closeButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [v addSubview:closeButton];

    queueButton = TPIconButton(CGRectMake(W - 64, 4, 56, 38), @selector(toggleQueue), self);
    queueButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    TPSetDimButtonImage(queueButton, [TPTheme icon:TPIconQueue size:24 color:[TPTheme ink75]]);
    [v addSubview:queueButton];
#if TP_IS_TEST_BUILD
    favoriteButton = TPIconButton(CGRectMake(W - 110, 0, 44, 42), @selector(toggleFavorite), self);
    favoriteButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [favoriteButton setImage:TPFavoriteHeart([TPTheme ink75], NO) forState:UIControlStateNormal];
    [favoriteButton setImage:TPFavoriteHeart([TPTheme accent], YES) forState:UIControlStateSelected];
    [v addSubview:favoriteButton];
    CGFloat trashWidth = MIN(54.0, MAX(0.0, CGRectGetMinX(closeButton.frame) - 64.0));
    trashCurrentButton = TPIconButton(CGRectMake(64, 3, trashWidth, 39), @selector(confirmTrashCurrent), self);
    TPSetDimButtonImage(trashCurrentButton, TPNowPlayingTrashIcon([TPTheme accent]));
    [trashCurrentButton setImage:TPNowPlayingTrashIcon([TPTheme ink50]) forState:UIControlStateDisabled];
    trashCurrentButton.accessibilityLabel = @"Move current song to Trash";
    [v addSubview:trashCurrentButton];
#endif

    lyricsButton = TPIconButton(CGRectMake(8, 4, 56, 38), @selector(toggleLyrics), self);
    [v addSubview:lyricsButton];

    queueTable = [[TPTouchTableView alloc] initWithFrame:CGRectMake(0, topPad - 2, W, titleY - 8 - (topPad - 2)) style:UITableViewStylePlain];
    queueTable.backgroundColor = [UIColor clearColor];
    queueTable.separatorStyle = UITableViewCellSeparatorStyleNone;
    queueTable.indicatorStyle = [TPTheme indicatorStyle];
    queueTable.dataSource = self;
    queueTable.delegate = self;
    queueTable.hidden = YES;
    [v addSubview:queueTable];
    [queueTable release];

    // lyrics page: a small cover + title / artist row, then the lyrics down to the scrubber
    CGFloat headY = topPad;
    miniArt = [[UIImageView alloc] initWithFrame:CGRectMake(24, headY, 40, 40)];
    miniArt.layer.cornerRadius = 5;
    miniArt.layer.masksToBounds = YES;
    miniArt.hidden = YES;
    [v addSubview:miniArt];
    [miniArt release];
    miniTitle = TPLabel(CGRectMake(74, headY + 1, W - 74 - 24, 20), [TPTheme boldFont:16], [TPTheme ink], UITextAlignmentLeft);
    miniTitle.hidden = YES;
    [v addSubview:miniTitle];
    miniArtist = TPLabel(CGRectMake(74, headY + 21, W - 74 - 24, 18), [TPTheme font:14], [TPTheme accent], UITextAlignmentLeft);
    miniArtist.hidden = YES;
    [v addSubview:miniArtist];
    CGFloat lyricsTop = headY + 46;
    CGFloat lyricsH = scrubY - 2 - lyricsTop;
    if (lyricsH < 80) lyricsH = 80;
    lyricsView = [[TPLyricsView alloc] initWithFrame:CGRectMake(0, lyricsTop, W, lyricsH)];
    lyricsView.delegate = self;
    lyricsView.hidden = YES;
    [v addSubview:lyricsView];
    [lyricsView release];

    artView = [[UIImageView alloc] initWithFrame:CGRectMake((W - artSize) / 2, artY, artSize, artSize)];
    artView.layer.cornerRadius = 8;
    artView.layer.masksToBounds = YES;
    artView.layer.shouldRasterize = YES;
    artView.layer.rasterizationScale = [[UIScreen mainScreen] scale];
    artView.userInteractionEnabled = YES;
    UITapGestureRecognizer *artTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(artTapped)];
    [artView addGestureRecognizer:artTap];
    [artTap release];
    [v addSubview:artView];
    [artView release];
    if ([TPTheme glossCovers]) {
        artGloss = [[UIImageView alloc] initWithImage:[TPTheme coverGlossSize:CGSizeMake(artSize, artSize) radius:8]];
        artGloss.frame = artView.frame;
        [v addSubview:artGloss];
        [artGloss release];
    }

    titleLabel = TPLabel(CGRectMake(24, titleY, W - 48, 26), [TPTheme boldFont:21], [TPTheme ink], UITextAlignmentCenter);
    [v addSubview:titleLabel];
    artistLabel = TPLabel(CGRectMake(24, artistY, W - 48, 22), [TPTheme font:17], [TPTheme accent], UITextAlignmentCenter);
    artistLabel.userInteractionEnabled = YES;
    UITapGestureRecognizer *artistTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(artistTapped)];
    [artistLabel addGestureRecognizer:artistTap];
    [artistTap release];
    [v addSubview:artistLabel];
    albumLabel = TPLabel(CGRectMake(24, albumY, W - 48, 18), [TPTheme font:13], [TPTheme ink50], UITextAlignmentCenter);
    [v addSubview:albumLabel];

    // P3: audio-source info (FLAC · 44.1 kHz · 16-bit · 2ch, ...). Empty by
    // default; filled on track change only when a reliable value is parsed.
    audioInfoLabel = TPLabel(CGRectMake(16, albumY + 18, W - 32, 16), [TPTheme font:11], [TPTheme ink50], UITextAlignmentCenter);
    audioInfoLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [v addSubview:audioInfoLabel];

    scrubber = [[TPScrubber alloc] initWithFrame:CGRectMake(14, scrubY, W - 28, 30)];
    [scrubber addTarget:self action:@selector(scrubMoved) forControlEvents:UIControlEventValueChanged];
    [scrubber addTarget:self action:@selector(scrubEnded)
       forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [v addSubview:scrubber];
    [scrubber release];

    UIFont *tf = [TPTheme font:11];
    UIColor *tc = [TPTheme ink55];
    elapsedLabel = TPLabel(CGRectMake(24, timesY, 80, 14), tf, tc, UITextAlignmentLeft);
    elapsedLabel.text = @"0:00";
    [v addSubview:elapsedLabel];
    remainingLabel = TPLabel(CGRectMake(W - 24 - 80, timesY, 80, 14), tf, tc, UITextAlignmentRight);
    remainingLabel.text = @"-0:00";
    [v addSubview:remainingLabel];

    playButton = TPIconButton(CGRectMake((W - 72) / 2, playCY - 36, 72, 72), @selector(togglePlay), self);
    [v addSubview:playButton];
    prevButton = TPIconButton(CGRectMake(W / 2 - 36 - 74, playCY - 26, 68, 52), @selector(prevTapped), self);
    if ([TPTheme glossOrbs])
        TPSetDimButtonImage(prevButton, [TPTheme orbIcon:TPIconPrev diameter:50 iconSize:28 silver:YES]);
    else
        TPSetDimButtonImage(prevButton, [TPTheme icon:TPIconPrev size:34 color:[TPTheme ink]]);
    [v addSubview:prevButton];
    nextButton = TPIconButton(CGRectMake(W / 2 + 36 + 6, playCY - 26, 68, 52), @selector(nextTapped), self);
    if ([TPTheme glossOrbs])
        TPSetDimButtonImage(nextButton, [TPTheme orbIcon:TPIconNext diameter:50 iconSize:28 silver:YES]);
    else
        TPSetDimButtonImage(nextButton, [TPTheme icon:TPIconNext size:34 color:[TPTheme ink]]);
    [v addSubview:nextButton];
#if TP_IS_TEST_BUILD
    for (UIButton *button in [NSArray arrayWithObjects:prevButton, nextButton, nil]) {
        button.exclusiveTouch = YES;
        UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(transportHold:)];
        hold.minimumPressDuration = 0.5;
        hold.cancelsTouchesInView = YES;   // a recognized hold is never also a touch-up tap
        [button addGestureRecognizer:hold];
        [hold release];                   // owned by the button's view
    }
    prevButton.accessibilityHint = NSLocalizedString(@"Hold to go back 10 seconds", nil);
    nextButton.accessibilityHint = NSLocalizedString(@"Hold to go forward 10 seconds", nil);
#endif
    shuffleButton = TPIconButton(CGRectMake(6, playCY - 22, 48, 44), @selector(shuffleTapped), self);
    [v addSubview:shuffleButton];
    repeatButton = TPIconButton(CGRectMake(W - 54, playCY - 22, 48, 44), @selector(repeatTapped), self);
    [v addSubview:repeatButton];

    // P3-R1: system volume slider is OPT-IN (TPShowVolumeSlider, default OFF).
    // MPVolumeView controls system media volume directly - no PCM gain, no
    // change to the decode/output chain, no coupling to tempod. OFF leaves no
    // empty strip; the transport row moves down and the artwork grows.
    if (volumeSliderOn) {
        volumeView = [[MPVolumeView alloc] initWithFrame:CGRectMake(20, H - 24 - bottomInset, W - 40, 18)];
        volumeView.showsRouteButton = NO;   // NS_AVAILABLE_IPHONE(4_2)
        volumeView.showsVolumeSlider = YES;
        [v addSubview:volumeView];
        [volumeView release];               // same ownership pattern as buttons
    } else {
        volumeView = nil;
    }

    UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(close)];
    sw.direction = UISwipeGestureRecognizerDirectionDown;
    sw.delegate = self;
    [v addGestureRecognizer:sw];
    [sw release];

    showingLyrics = [[NSUserDefaults standardUserDefaults] boolForKey:@"TPLyricsShown"];
    [self applyMode];
}

// Scrolling the lyrics downwards must not close the sheet.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (showingLyrics && [touch.view isDescendantOfView:lyricsView]) return NO;
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
#if TP_IS_TEST_BUILD
    [nc addObserver:self selector:@selector(transportWillResignActive:) name:UIApplicationWillResignActiveNotification object:nil];
#endif
    [nc addObserver:self selector:@selector(trackChanged) name:TPPlayerTrackChangedNotification object:nil];
    [nc addObserver:self selector:@selector(stateChanged) name:TPPlayerStateChangedNotification object:nil];
    [nc addObserver:self selector:@selector(artLoaded:) name:TPArtworkDidLoadNotification object:nil];
    [nc addObserver:self selector:@selector(queueChanged) name:TPPlayerQueueChangedNotification object:nil];
    [nc addObserver:self selector:@selector(lyricsLoaded:) name:TPLyricsDidLoadNotification object:nil];
    [self trackChanged];
    [self stateChanged];
}

#pragma mark - updates

- (void)close { [delegate nowPlayingRequestsDismiss]; }

- (void)willShow {
    // P3-R2: volume-slider setting changes are handled by the owner
    // (TPRootController) BEFORE the view is added to the hierarchy. This
    // controller no longer swaps its own view here - doing so after
    // addSubview left the old view in the hierarchy and a stale frame pointer.
    shown = YES;
    [self trackChanged];
    [self stateChanged];
    [self tick];
    [self lyricsTick];
}

// Nothing may change on screen while the sheet slides (it is drawn as one flat bitmap then), so the timer waits.
- (void)beginUpdates {
    [timer invalidate];
    timer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    updating = YES;
    [self updateLyricsTimer];
    [self tick];
}

- (void)didHide {
#if TP_IS_TEST_BUILD
    [self clearTransportHold];
#endif
    [timer invalidate];
    timer = nil;
    shown = NO;
    updating = NO;
    [self updateLyricsTimer];
}

- (void)tick {
#if TP_IS_TEST_BUILD
    [self repeatTransportHoldIfDue];
#endif
    TPPlayer *p = [TPPlayer shared];
#if TP_IS_TEST_BUILD
    // Make a missing service obvious; restore the album label when it returns.
#if TP_MARCO_STANDALONE
    NSString *unavailable = @"Playback service unavailable";
#else
    NSString *unavailable = @"服务不可用 · tempod 未连接";
#endif
    if ([p serviceUnavailable]) {
        albumLabel.text = unavailable;
    } else if ([albumLabel.text isEqualToString:unavailable]) {
        NSString *a = [[p currentTrack] album];
        albumLabel.text = a ? a : @"";
    }
#endif
    double d = [p duration];
    double t = [p currentTime];
    scrubber.duration = d;
    scrubber.elapsed = t;
    if (!scrubber.dragging) {
        elapsedLabel.text = TPFormatTime(t);
        remainingLabel.text = [@"-" stringByAppendingString:TPFormatTime(d > t ? d - t : 0)];
    }
}

- (void)scrubMoved {
#if TP_IS_TEST_BUILD
    [self clearTransportHold];
#endif
    double t = scrubber.dragTime, d = scrubber.duration;
    elapsedLabel.text = TPFormatTime(t);
    remainingLabel.text = [@"-" stringByAppendingString:TPFormatTime(d > t ? d - t : 0)];
}
- (void)scrubEnded {
    [[TPPlayer shared] seekToTime:scrubber.dragTime];
}

- (void)updateArtForTrack:(TPTrack *)t {
    if (!artView) return;       // artwork may finish after the view hierarchy was unloaded
    TPAlbum *al = t.albumRef;
    UIImage *img = al ? [[TPArtworkStore shared] largeForAlbum:al] : nil;
    UIImage *thumb = al ? [[TPArtworkStore shared] thumbForAlbum:al] : nil;
    UIImage *show = img ? img : thumb;
    // Same cover as already shown (and no better picture has arrived since): nothing to rebuild. The backdrop gradient
    // is a bitmap the GPU would have to upload again, which is exactly what we do not want at the moment of the slide.
    NSString *k = al.key ? al.key : @"";
    if (artShownKey && [artShownKey isEqualToString:k] && artShownLarge == (img != nil) && artView.image) return;
    [artShownKey release];
    artShownKey = [k copy];
    artShownLarge = (img != nil);
    if (!show) show = [TPTheme placeholderArtOfSize:artSize];
    artView.image = show;
    miniArt.image = show;
    UIColor *tint = [TPArtworkStore averageColorOfImage:(thumb ? thumb : img)];
    backdrop.image = [TPTheme backgroundGradientWithColor:tint size:CGSizeMake(64, 480)];
}

- (void)reloadQueue {
    TPPlayer *p = [TPPlayer shared];
    NSMutableArray *rows = [NSMutableArray array];
    if ([p currentTrack]) [rows addObject:[p currentTrack]];
    [rows addObjectsFromArray:[p upcomingTracks]];
    [queueRows release];
    queueRows = [rows retain];
    [queueTable reloadData];
}

- (void)queueChanged { if (showingQueue) [self reloadQueue]; }

- (void)toggleQueue {
    showingQueue = !showingQueue;
    if (showingQueue && showingLyrics) {
        showingLyrics = NO;
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"TPLyricsShown"];
        [self updateLyricsTimer];
    }
    [self applyMode];
    if (showingQueue) {
        [self reloadQueue];
        [queueTable setContentOffset:CGPointZero animated:NO];
    }
}

// Which of cover / queue / lyrics is on screen. Cover is the default; the queue and the lyrics replace it (never both).
- (void)applyMode {
    BOOL cover = !showingQueue && !showingLyrics;
    artView.hidden = !cover;
    artGloss.hidden = !cover;
    queueTable.hidden = !showingQueue;
    lyricsView.hidden = !showingLyrics;
    miniArt.hidden = !showingLyrics;
    miniTitle.hidden = !showingLyrics;
    miniArtist.hidden = !showingLyrics;
    titleLabel.hidden = showingLyrics;
    artistLabel.hidden = showingLyrics;
    albumLabel.hidden = showingLyrics;
    audioInfoLabel.hidden = showingLyrics;
    TPSetDimButtonImage(queueButton, [TPTheme icon:TPIconQueue size:24 color:showingQueue ? [TPTheme accent] : [TPTheme ink75]]);
    TPSetDimButtonImage(lyricsButton, [TPTheme icon:TPIconLyrics size:24 color:showingLyrics ? [TPTheme accent] : [TPTheme ink75]]);
}

#pragma mark - lyrics

- (void)toggleLyrics {
    showingLyrics = !showingLyrics;
    [[NSUserDefaults standardUserDefaults] setBool:showingLyrics forKey:@"TPLyricsShown"];
    if (showingLyrics) showingQueue = NO;
    [self applyMode];
    if (showingLyrics) [self loadLyrics];
    [self updateLyricsTimer];
}

- (void)updateLyricsTimer {
    if (updating && showingLyrics) {
        if (!lyricsTimer) lyricsTimer = [NSTimer scheduledTimerWithTimeInterval:0.15 target:self selector:@selector(lyricsTick) userInfo:nil repeats:YES];
    } else if (lyricsTimer) {
        [lyricsTimer invalidate];
        lyricsTimer = nil;
    }
}

- (void)loadLyrics {
    TPTrack *t = [[TPPlayer shared] currentTrack];
    [lyricsPath release];
    lyricsPath = [t.path copy];
    seekTargetAt = 0;
    if (!t) { [lyricsView showMessage:@""]; return; }
    TPLyricsState st = TPLyricsLoading;
    TPLyrics *ly = [[TPLyricsStore shared] lyricsForTrack:t state:&st];
    switch (st) {
        case TPLyricsReady:
            if (ly != lyricsView.lyrics) [lyricsView showLyrics:ly];
            [self lyricsTick];
            break;
        case TPLyricsMissing:
            [lyricsView showMessage:[TPArtistImages downloadsEnabled] ? @"No lyrics found"
                : @"No lyrics found\n\nTurn on Download Metadata in Settings to look for them online"];
            break;
        case TPLyricsOffline:
            [lyricsView showMessage:@"Couldn't reach lrclib.net"];
            break;
        case TPLyricsInstrumental:
            [lyricsView showMessage:@"Instrumental"];
            break;
        default:
            [lyricsView showMessage:@""];       // looking: local files answer in a blink, so no "searching" flash
            break;
    }
}

- (void)lyricsLoaded:(NSNotification *)n {
    NSString *p = [[n userInfo] objectForKey:@"path"];
    if (showingLyrics && shown && lyricsPath && [p isEqualToString:lyricsPath]) [self loadLyrics];
}

- (void)lyricsTick {
    if (!showingLyrics || !lyricsView.lyrics.synced) return;
    TPPlayer *p = [TPPlayer shared];
    double t = [p currentTime];
    if (seekTargetAt > 0) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - seekTargetAt < 1.6 && fabs(t - seekTarget) > 1.6) t = seekTarget + ([p isPlaying] ? now - seekTargetAt : 0);
        else seekTargetAt = 0;
    }
    [lyricsView updateTime:t animated:updating];
}

- (void)lyricsView:(TPLyricsView *)view didSelectTime:(NSTimeInterval)time {
    seekTarget = time;
    seekTargetAt = CFAbsoluteTimeGetCurrent();
    [[TPPlayer shared] seekToTime:time];
    [self lyricsTick];
}

#pragma mark - queue table

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)[queueRows count]; }
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip { return 50; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    TPListCell *cell = (TPListCell *)[tv dequeueReusableCellWithIdentifier:@"qrow"];
    if (!cell) {
        cell = [[[TPListCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"qrow"] autorelease];
        cell.backgroundColor = [UIColor clearColor];
        cell.contentView.backgroundColor = [UIColor clearColor];
        cell.rowView.translucent = YES;
    }
    TPTrack *t = [queueRows objectAtIndex:ip.row];
    cell.rowView.titleColor = nil;
    [cell.rowView configureTitle:t.title subtitle:t.artist
                           right:(t.duration > 0 ? TPFormatTime(t.duration) : nil)
                            left:nil album:t.albumRef showArt:YES circle:NO artSize:38
                         playing:(ip.row == 0) disclosure:NO];
    return cell;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    TPTrack *t = [queueRows objectAtIndex:ip.row];
    NSUInteger qi = [[[TPPlayer shared] queue] indexOfObjectIdenticalTo:t];
    if (qi != NSNotFound && ip.row > 0) [[TPPlayer shared] jumpToQueueIndex:(int)qi];
    [tv deselectRowAtIndexPath:ip animated:YES];
}

- (void)trackChanged {
#if TP_IS_TEST_BUILD
    [self clearTransportHold];
    [self updateFavoriteButton];
    trashCurrentButton.enabled = TPMusicTrashRelativePath([[[TPPlayer shared] currentTrack] path]) != nil;
#endif
    if (showingQueue) [self reloadQueue];
    TPTrack *t = [[TPPlayer shared] currentTrack];
    titleLabel.text = t ? t.title : @"Not Playing";
    artistLabel.text = t ? t.artist : @"";
    albumLabel.text = t ? t.album : @"";
    // P3: parse the current file's bounded header once per track change (not
    // from the 0.5s UI timer). Empty string hides the row when unavailable.
    if (t && [t.path length]) {
        struct stat st;
        unsigned long long sz = 0;
        if (stat([t.path fileSystemRepresentation], &st) == 0 && st.st_size > 0)
            sz = (unsigned long long)st.st_size;
        NSString *info = [TPAudioInfo infoForPath:t.path fileSize:sz];
        audioInfoLabel.text = info ? info : @"";
    } else {
        audioInfoLabel.text = @"";
    }
    miniTitle.text = t ? t.title : @"";
    miniArtist.text = t ? t.artist : @"";
    [self updateArtForTrack:t];
    if (showingLyrics && shown) [self loadLyrics];
    if (t) {
        [shownKey release];
        shownKey = [t.albumKey copy];
    }
    [self tick];
}

- (void)artLoaded:(NSNotification *)n {
    TPTrack *t = [[TPPlayer shared] currentTrack];
    if (t && [[[n userInfo] objectForKey:@"key"] isEqualToString:t.albumKey]) [self updateArtForTrack:t];
}

- (void)stateChanged {
    TPPlayer *p = [TPPlayer shared];
    TPIcon pi = [p isPlaying] ? TPIconPause : TPIconPlay;
    if ([TPTheme glossOrbs])
        TPSetDimButtonImage(playButton, [TPTheme orbIcon:pi diameter:66 iconSize:36]);
    else
        TPSetDimButtonImage(playButton, [TPTheme icon:pi size:48 color:[TPTheme ink]]);
    UIColor *on = [TPTheme accent];
    UIColor *off = [TPTheme ink55];
    TPSetDimButtonImage(shuffleButton, [TPTheme icon:TPIconShuffle size:26 color:p.shuffle ? on : off]);
    TPIcon ri = (p.repeatMode == TPRepeatOne) ? TPIconRepeatOne : TPIconRepeat;
    TPSetDimButtonImage(repeatButton, [TPTheme icon:ri size:26 color:(p.repeatMode == TPRepeatOff) ? off : on]);
}

#pragma mark - actions

- (void)artTapped {
    TPTrack *t = [[TPPlayer shared] currentTrack];
    if (t && t.albumRef) [delegate nowPlayingRequestsAlbum:t.albumRef];
}
- (void)artistTapped {
    TPTrack *t = [[TPPlayer shared] currentTrack];
    NSString *name = [t.albumRef.artist length] ? t.albumRef.artist : t.artist;     // the name the Artists tab groups by
    if ([name length]) [delegate nowPlayingRequestsArtistNamed:name];
}
#if TP_IS_TEST_BUILD
- (void)updateFavoriteButton {
    NSString *path = [[[TPPlayer shared] currentTrack] path];
    favoriteButton.enabled = [path length] > 0;
    favoriteButton.selected = TPFavoriteContainsPath(path);
    favoriteButton.alpha = favoriteButton.enabled ? 1.0 : 0.35;
    favoriteButton.accessibilityLabel = favoriteButton.selected ?
        NSLocalizedString(@"Remove from Favorites", nil) : NSLocalizedString(@"Add to Favorites", nil);
}

- (void)toggleFavorite {
    TPFavoriteTogglePath([[[TPPlayer shared] currentTrack] path]);
    [self updateFavoriteButton];
}

- (void)confirmTrashCurrent {
    if (pendingCurrentTrash) return;
    TPTrack *track = [[TPPlayer shared] currentTrack];
    NSString *relative = TPMusicTrashRelativePath(track.path);
    if (!relative) return;
    pendingCurrentTrash = [relative copy];
    pendingCurrentBytes = track.fileSize;
    pendingCurrentMtime = track.mtime;
    NSString *body = [NSString stringWithFormat:@"%@\n\nSwitch to another song and move this one to Trash? You can restore it later.", track.title ?: [relative lastPathComponent]];
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Move Current Song to Trash?" message:body
        delegate:self cancelButtonTitle:@"Cancel" otherButtonTitles:@"Move to Trash", nil];
    alert.tag = 186;
    [alert show]; [alert release];
}
- (void)alertView:(UIAlertView *)alert didDismissWithButtonIndex:(NSInteger)index {
    if (alert.tag != 186) return;
    NSString *relative = [[pendingCurrentTrash retain] autorelease];
    [pendingCurrentTrash release]; pendingCurrentTrash = nil;
    if (index != 1 || !relative) return;
    NSString *error = TPMusicTrashMoveCurrent(relative, pendingCurrentBytes, pendingCurrentMtime);
    if (error) {
        UIAlertView *failure = [[UIAlertView alloc] initWithTitle:@"Could Not Move Song" message:error delegate:nil
            cancelButtonTitle:@"OK" otherButtonTitles:nil];
        [failure show]; [failure release];
    }
}

- (void)clearTransportHold {
    transportHoldGesture = nil;
    transportHoldNextAt = 0;
    [transportHoldPath release];
    transportHoldPath = nil;
}

- (void)transportWillResignActive:(NSNotification *)note {
    [self clearTransportHold];
}

- (void)repeatTransportHoldIfDue {
    UIGestureRecognizer *gesture = transportHoldGesture;
    if (!gesture) return;
    UIView *button = gesture.view;
    TPPlayer *player = [TPPlayer shared];
    UIGestureRecognizerState state = gesture.state;
    if ((state != UIGestureRecognizerStateBegan && state != UIGestureRecognizerStateChanged) ||
        !shown || !button.window || (button != prevButton && button != nextButton) ||
        scrubber.dragging || player.serviceUnavailable ||
        ![transportHoldPath isEqualToString:[[player currentTrack] path]] ||
        !CGRectContainsPoint(button.bounds, [gesture locationInView:button])) {
        [self clearTransportHold];
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (now < transportHoldNextAt) return;

    double elapsed = [player currentTime], duration = [player duration];
    if (!isfinite(elapsed) || !isfinite(duration) || duration <= 0.25) {
        [self clearTransportHold];
        return;
    }
    BOOL backwards = button == prevButton;
    double edge = backwards ? 0.0 : duration - 0.25;
    double target = elapsed + (backwards ? -15.0 : 15.0);
    BOOL reachedEdge = backwards ? target <= edge : target >= edge;
    if (reachedEdge) target = edge;
    if ((backwards ? elapsed - target : target - elapsed) < 0.05) {
        [self clearTransportHold];
        return;
    }
    // One command per tick at most, no catch-up burst and no extra timer.
    // Stop after the first hit on a track edge; never hold the tail in a loop.
    if (reachedEdge) [self clearTransportHold];
    else transportHoldNextAt = now + 0.95;
    [player seekToTime:target];
    if (player.serviceUnavailable) [self clearTransportHold];
    if (showingLyrics) [self lyricsTick];
}

- (void)transportHold:(UILongPressGestureRecognizer *)gesture {
    UIView *button = gesture.view;
    if (!button || (button != prevButton && button != nextButton)) return;
    UIGestureRecognizerState state = gesture.state;
    if (state == UIGestureRecognizerStateBegan) {
        [self clearTransportHold];
        TPPlayer *player = [TPPlayer shared];
        if (!shown || !button.window || scrubber.dragging || player.serviceUnavailable ||
            !CGRectContainsPoint(button.bounds, [gesture locationInView:button])) return;
        transportHoldPath = [[[player currentTrack] path] copy];
        if (![transportHoldPath length]) {
            [self clearTransportHold];
            return;
        }
        transportHoldGesture = gesture;
        [self tick];     // first jump at recognition, not at release
        return;
    }
    if (transportHoldGesture != gesture) return;
    if (state != UIGestureRecognizerStateChanged ||
        !CGRectContainsPoint(button.bounds, [gesture locationInView:button])) {
        [self clearTransportHold]; // an ended/cancelled hold never seeks
    }
}
#endif

- (void)togglePlay { [[TPPlayer shared] togglePlayPause]; }
- (void)prevTapped { [[TPPlayer shared] previous]; }
- (void)nextTapped { [[TPPlayer shared] next]; }
- (void)shuffleTapped { [[TPPlayer shared] toggleShuffle]; }
- (void)repeatTapped { [[TPPlayer shared] cycleRepeatMode]; }

@end
