#import <UIKit/UIKit.h>

typedef enum {
    TPIconPlay = 0,
    TPIconPause,
    TPIconNext,
    TPIconPrev,
    TPIconShuffle,
    TPIconRepeat,
    TPIconRepeatOne,
    TPIconChevronDown,
    TPIconChevronLeft,
    TPIconChevronRight,
    TPIconNote,
    TPIconTabAlbums,
    TPIconTabArtists,
    TPIconTabSongs,
    TPIconTabSettings,
    TPIconSearch,
    TPIconQueue,
    TPIconCheck,
    TPIconLyrics
} TPIcon;

// Every colour a theme defines (the table is in TPThemeData.h). Add new ones before TPColorCount.
typedef enum {
    TPCBackground = 0, TPCSurface, TPCSurfaceHighlight, TPCSeparator,
    TPCTextPrimary, TPCTextSecondary, TPCTextTertiary, TPCAccent,
    TPCTabBar, TPCSectionHeader, TPCEmptyArt,
    TPCHairline, TPCPressed, TPCTrack, TPCScrubTrack,         // translucent fills that sit on any background
    TPCInk, TPCInk75, TPCInk60, TPCInk55, TPCInk50,           // text / icons drawn over the tinted Now Playing backdrop
    TPCPlaceholderA, TPCPlaceholderB, TPCPlaceholderGlyph,    // cover placeholder
    TPCArtistA, TPCArtistB, TPCArtistGlyph,                   // artist placeholder
    TPColorCount
} TPColorID;

// Optional "glass" styling a theme can switch on (TPThemeDef.gloss). All of it is pre-rendered into small cached bitmaps
// the first time it is needed, so drawing only blits them; themes with gloss = 0 never touch any of it.
enum {
    TPGlossButtons = 1,     // Play / Shuffle pills and the header buttons: glossy glass buttons
    TPGlossBars    = 2,     // tab bar, mini player, section headers: glass gradient; selected tab gets a glow
    TPGlossTracks  = 4,     // progress bars and the scrubber: glossy tubes with an orb knob
    TPGlossOrbs    = 8,     // play / pause as a glossy orb (mini player, Now Playing), prev / next as silver orbs
    TPGlossCovers  = 16,    // album covers and artist pictures get a glass shine and an outline
    TPGlossHeaders = 32     // sky-blue glass band behind page titles, capsule search field, glass sort bar / top bar / sheets
};

// Posted (main thread) after the active theme changed. TPRootController rebuilds the whole interface in response, so
// views never have to re-colour themselves: they read the colours once when they are built, as they always did.
extern NSString *const TPThemeDidChangeNotification;

// Colours, fonts and pre-rendered vector icons. Everything is cached so the
// drawing code on the scrolling path never allocates.
@interface TPTheme : NSObject
+ (UIColor *)background;
+ (UIColor *)surface;
+ (UIColor *)surfaceHighlight;
+ (UIColor *)separator;
+ (UIColor *)textPrimary;
+ (UIColor *)textSecondary;
+ (UIColor *)textTertiary;
+ (UIColor *)accent;
+ (UIColor *)tabBar;
+ (UIColor *)sectionHeader;
+ (UIColor *)emptyArt;            // tile shown while a cover is still loading
+ (UIColor *)hairline;
+ (UIColor *)pressedFill;
+ (UIColor *)trackFill;           // progress bar track
+ (UIColor *)scrubTrack;          // Now Playing scrubber track
+ (UIColor *)ink;                 // primary text/icons over the Now Playing backdrop (white in dark themes)
+ (UIColor *)ink75;
+ (UIColor *)ink60;
+ (UIColor *)ink55;
+ (UIColor *)ink50;
+ (UIColor *)color:(TPColorID)c;

// Style of the active theme.
+ (BOOL)glossButtons;
+ (BOOL)glossBars;
+ (BOOL)glossTracks;
+ (BOOL)glossOrbs;
+ (BOOL)glossCovers;
+ (BOOL)glossHeaders;
+ (CGFloat)pillRadius;                          // corner radius of the Play / Shuffle pills on album pages
// Cached, main thread only (UIKit drawing contexts are used with the screen scale).
+ (UIImage *)glossImageSize:(CGSize)size radius:(CGFloat)radius color:(UIColor *)base pressed:(BOOL)pressed;   // glass button / orb
+ (UIImage *)glassBarSize:(CGSize)size color:(UIColor *)base;                                                  // opaque bar, lit from above
+ (UIImage *)tubeWidth:(CGFloat)w height:(CGFloat)h fill:(BOOL)fill;                                           // progress track / fill
+ (UIImage *)orbIcon:(TPIcon)icon diameter:(CGFloat)d iconSize:(CGFloat)s;                                     // glossy accent orb with a white icon
+ (UIImage *)orbIcon:(TPIcon)icon diameter:(CGFloat)d iconSize:(CGFloat)s silver:(BOOL)silver;                  // silver = pale glass orb, dark icon
+ (UIImage *)bandHeight:(CGFloat)h;                      // 4 pt wide tiling strip: glass blue at the top fading to the page colour
+ (UIImage *)fieldStripHeight:(CGFloat)h;                // 4 pt wide tiling strip for the inset search field
+ (UIImage *)fieldCapsuleHeight:(CGFloat)h;              // the whole inset capsule (glass + blue outline), stretchable, for the search field
+ (UIImage *)selectionSize:(CGSize)size;                 // opaque row highlight: blue glass
+ (UIImage *)coverGlossSize:(CGSize)size radius:(CGFloat)radius;     // transparent shine + outline to lay over a cover
// The same shine drawn straight into the current context (used while baking covers on worker threads).
+ (void)drawCoverGlossInRect:(CGRect)r radius:(CGFloat)radius circle:(BOOL)circle;

// Themes. Switching is only done from Settings; everything else just reads the colours above (an array lookup).
+ (NSUInteger)themeCount;
+ (NSString *)themeNameAtIndex:(NSUInteger)i;
+ (NSUInteger)currentThemeIndex;
+ (void)selectThemeAtIndex:(NSUInteger)i;       // saves the choice and posts TPThemeDidChangeNotification
+ (NSInteger)generation;                         // bumped on every switch (worker threads use it to drop stale renders)
+ (UIStatusBarStyle)statusBarStyle;
+ (UIScrollViewIndicatorStyle)indicatorStyle;
+ (UIKeyboardAppearance)keyboardAppearance;
// Backdrop behind Now Playing / album pages: the cover's average colour made to suit the theme (darkened or pastel).
+ (UIColor *)glowTopColorForTint:(UIColor *)tint;

+ (UIFont *)font:(CGFloat)size;
+ (UIFont *)boldFont:(CGFloat)size;
+ (UIFont *)lightFont:(CGFloat)size;

+ (UIImage *)icon:(TPIcon)icon size:(CGFloat)size color:(UIColor *)color;
+ (UIImage *)trashIconWithColor:(UIColor *)color;
+ (UIImage *)favoriteIconWithColor:(UIColor *)color filled:(BOOL)filled;
+ (UIImage *)placeholderArtOfSize:(CGFloat)size;      // dark tile with a note
// Blank artist portrait: a circle with a person silhouette. badge = small "+" marker (tap to add a picture).
// Pre-rendered at `size` points (transparent outside the circle). Safe on a worker thread.
+ (UIImage *)placeholderArtistOfSize:(CGFloat)size scale:(CGFloat)scale badge:(BOOL)badge;
// Soft coloured glow for behind an artist picture: the picture box-blurred on a ~64 px bitmap, darkened and faded to
// black at the top and bottom. Meant to be stretched to `size` by an image view (bilinear = smooth). Drawn once.
+ (UIImage *)blurredBackdropFromImage:(UIImage *)art size:(CGSize)size;
+ (UIImage *)backgroundGradientWithColor:(UIColor *)tint size:(CGSize)size;

// Cover scaled once into a transparent-cornered bitmap (circle or rounded rect) so lists only have to blit it.
// Safe on a worker thread.
+ (UIImage *)bakedArt:(UIImage *)art size:(CGFloat)pt circle:(BOOL)circle radius:(CGFloat)radius scale:(CGFloat)scale;

// Draws the rounded-rect artwork used by lists and grids.
+ (void)drawArt:(UIImage *)img inRect:(CGRect)r radius:(CGFloat)radius;
@end

// Fills a rect with a rounded-rect path.
void TPAddRoundedRect(CGContextRef ctx, CGRect r, CGFloat radius);
