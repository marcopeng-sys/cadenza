#import <Foundation/Foundation.h>
#import "TPBuildConfig.h"
#if TP_IS_TEST_BUILD
NSString *TPMusicTrashRelativePath(NSString *livePath);
NSArray *TPMusicTrashEntries(void);
NSString *TPMusicTrashMove(NSString *relative, unsigned long long size, double mtime);
NSString *TPMusicTrashMoveCurrent(NSString *relative, unsigned long long size, double mtime);
NSString *TPMusicTrashTransfer(NSString *relative, BOOL restoring); // nil on success
NSDictionary *TPMusicTrashDeletionSnapshot(NSString *relative);
NSString *TPMusicTrashDeleteConfirmed(NSString *relative, NSDictionary *snapshot);
NSUInteger TPMusicTrashDeleteBatchConfirmed(NSArray *snapshots);
NSUInteger TPMusicTrashRestoreBatchConfirmed(NSArray *snapshots);
NSInteger TPMusicTrashRetentionDays(void);
NSString *TPMusicTrashRetentionLabel(void);
void TPMusicTrashSetRetentionDays(NSInteger days);
void TPMusicTrashExpireOnForeground(void);
#endif
