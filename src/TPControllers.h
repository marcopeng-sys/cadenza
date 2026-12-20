#import <UIKit/UIKit.h>
#import "TPModels.h"
#import "TPViews.h"

// Shared base for the library tabs: a dark plain table, empty/scanning state,
// and the observers that keep it in sync with the library and the player.
@interface TPBaseController : UIViewController <UITableViewDataSource, UITableViewDelegate> {
    UITableView *table;
    TPEmptyView *emptyView;
    TPTitleHeader *header;
    BOOL needsReload;
}
- (NSString *)screenTitle;
- (BOOL)isEmpty;
- (void)libraryChanged;          // override: rebuild model, then call [super]
- (void)playerChanged;
- (void)updateEmptyState;
- (void)reloadIfVisible;
- (void)scanProgressChanged;
- (void)openSearch;              // pushes the global search page (the search bars on the tabs just call this)
@end

@interface TPSongsController : TPBaseController <UIAlertViewDelegate> {
    NSString *pendingTrashPath;
    unsigned long long pendingTrashBytes;
    double pendingTrashMtime;
    NSArray *letters;
    NSArray *sections;
    TPSearchField *search;
    NSMutableDictionary *headerCache;
}
@end

// Albums: discovery shelves (recently played / added, discover, heavy rotation, throwback) on top, then the
// whole library as a cover grid (default) or indexed list; sort by title / artist / recently added / year.
@interface TPAlbumsController : TPBaseController <TPAlbumGridDelegate> {
    NSArray *ordered;            // every album, in the current sort order
    NSArray *sectionTitles;      // one per section
    NSArray *sections;           // arrays of TPAlbum
    NSArray *indexTitles;        // right-hand strip: letters (A-Z) or decades (Year); nil = no strip
    NSArray *indexTargets;       // section number behind each strip entry
    NSDictionary *albumByKey;
    NSArray *shelfSpecs;         // dictionaries: title, albums, reroll
    NSArray *discoverPick;       // random picks, kept until the library changes or the user rerolls
    NSArray *throwbackPick;
    NSString *throwbackTitle;
    int sortMode;
    BOOL gridMode;
    UIView *headerView;          // title + search only (fixed height, so the keyboard never drops)
    UIView *shelvesView;         // all discovery shelves, shown as table section 0
    UIView *controlsView;        // "All Albums", Grid/List toggle, sort bar: table section 1
    NSString *shelfSig;          // which albums the shelves show (rebuild views only when it changes)
    TPSearchField *search;
    TPSegmentBar *sortBar;
    UILabel *libLabel;
    UIButton *viewToggle;
    NSMutableDictionary *headerCache;
}
@end

@interface TPArtistsController : TPBaseController {
    NSArray *letters;
    NSArray *sections;
    NSMutableDictionary *headerCache;
}
@end

@interface TPAlbumDetailController : UIViewController <UITableViewDataSource, UITableViewDelegate> {
    TPAlbum *album;
    NSString *backTitle;
    UITableView *table;
    TPAlbumHeaderView *headerView;   // cover + texts + Play/Shuffle, one flat view (owned by the table)
    TPTopBar *topBar;                // takes the colour at the top of the cover glow (owned by the view)
    UIView *topFill;                 // sits above the header inside the table: the glow colour shows when you pull past the top
    BOOL needsReload;
    NSArray *discGroups;      // array of track arrays, one per disc (nil for single-disc albums)
    NSArray *discTitles;
    NSMutableDictionary *headerCache;
}
- (id)initWithAlbum:(TPAlbum *)a backTitle:(NSString *)bt;
@end

// Artist page: picture (Deezer or the user's own, tap to change) over a coloured blur, then the albums.
@interface TPArtistDetailController : UIViewController <UITableViewDataSource, UITableViewDelegate,
                                                         TPChoiceSheetDelegate, UIImagePickerControllerDelegate,
                                                         UINavigationControllerDelegate, TPAlbumGridDelegate> {
    TPArtist *artist;
    NSString *backTitle;
    UITableView *table;
    TPArtistHeaderView *headerView;   // owned by the table
    TPSegmentBar *tabBar;             // Home | Songs | Albums: the table's one section header, so it sticks under the top bar
    TPSegmentBar *sortBar;            // Songs page: Popular | Most Played | A-Z (a row at the top of that page)
    UIScrollView *shelf;              // Home page: the albums shelf (kept, so its scroll position survives reloads)
    int page;                         // 0 Home, 1 Songs, 2 Albums
    int songSort;                     // 0 Popular (Deezer), 1 Most Played, 2 A-Z; saved in NSUserDefaults
    NSArray *allTracks;               // every library track of the artist
    NSArray *deezerTitles;            // Deezer's ranking, nil = none known yet
    NSArray *topTracks;               // Home "Top Songs": Deezer's most popular (else most played, else A-Z) library tracks, ten
    BOOL topIsLocal;                  // topTracks is the local most-played list (no Deezer ranking yet / offline / downloads off)
    BOOL topIsPlaceholder;            // nothing played yet: the artist's songs A-Z stand in (headed "Songs")
    NSArray *songList;                // the Songs page in the current order; nil = rebuild on next use
    NSArray *homeRows;                // Home page rows, NSNumber = kind * 1000 + index
    BOOL didAppearOnce;
    BOOL scrollPaused;                // the artwork store's background lane is paused while the user scrolls this page
    BOOL albumsGrid;                  // Albums page: cover grid (YES) or list, from Settings -> Interface
}
- (id)initWithArtist:(TPArtist *)a backTitle:(NSString *)bt;
@end

// Artist page -> picture -> "Choose Deezer Artist": Deezer's search results for the artist's name, the one in use ticked. Picking one
// is remembered for that name (TPDeezerSetPickedID) and used for the picture and the top songs from then on.
@interface TPDeezerArtistController : UIViewController <UITableViewDataSource, UITableViewDelegate> {
    NSString *artistName;
    NSString *backTitle;
    UITableView *table;
    NSArray *results;               // nil while searching (or when Deezer could not be reached)
    NSString *message;              // what the single row says when there are no results
    long long currentID;            // the Deezer artist in use
}
- (id)initWithArtistName:(NSString *)name backTitle:(NSString *)bt;
@end

// Settings -> Theme: one row per built-in theme (the list is TPThemeData.h), the current one ticked.
@interface TPThemeController : UIViewController <UITableViewDataSource, UITableViewDelegate> {
    NSString *backTitle;
    UITableView *table;
}
- (id)initWithBackTitle:(NSString *)bt;
@end

// Settings: a sticky Overview | Playback | Interface | Other tab bar over one list; `rows` is the page that tab shows.
@interface TPSettingsController : TPBaseController {
    NSMutableArray *rows;
    NSMutableDictionary *headerCache;
    TPSegmentBar *tabBar;
    int tab;                          // 0 Overview, 1 Playback, 2 Interface, 3 Other; saved in NSUserDefaults (TPSettingsTab)
}
@end

// Global search: opened by tapping the search bar on Albums / Artists / Songs. Its own field + Cancel on top, then the
// matches grouped under "Artists", "Albums" and "Songs" headers (a few rows each, "Show all N" expands a group).
// Every word typed must match (title / artist / album); matches starting with the first word come first.
@interface TPSearchController : TPBaseController <UITextFieldDelegate> {
    TPSearchField *search;
    NSMutableDictionary *headerCache;
    NSString *lastQuery;         // lower-cased, trimmed query the results belong to
    unsigned queryGen;           // counts the searches asked for; a result is shown only if it is for the latest
    NSArray *artistHits;
    NSArray *albumHits;
    NSArray *songHits;
    NSMutableArray *kinds;       // the non-empty groups, in order: 0 artists, 1 albums, 2 songs
    unsigned expanded;           // bit per kind: its whole list is shown
    BOOL focused;                // keyboard was raised once (not again when coming back from an album page)
}
+ (void)searchFinished:(NSDictionary *)result;      // from the search thread, on the main thread
@end
