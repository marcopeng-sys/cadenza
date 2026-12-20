#import <Foundation/Foundation.h>
#import "TPBuildConfig.h"

#if TP_IS_TEST_BUILD
extern NSString *const TPFavoritesDidChangeNotification;

// UI-thread only. Persist ordered unique song paths, never audio or track objects.
BOOL TPFavoriteContainsPath(NSString *path);
void TPFavoriteTogglePath(NSString *path);
NSArray *TPFavoriteTracks(void);
NSUInteger TPFavoriteAddTracks(NSArray *tracks);
NSArray *TPUserPlaylists(void);
NSArray *TPImportPlaylists(void);
BOOL TPDeleteUserPlaylist(NSDictionary *playlist);
NSString *TPCreateUserPlaylist(NSString *title, NSArray *tracks); // nil on success
NSArray *TPUserPlaylistTracks(NSDictionary *playlist);
#endif
