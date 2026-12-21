#import <UIKit/UIKit.h>

// Posted whenever a download is added, removed or moves forward.
extern NSString *const JFDownloadsChanged;

// Saves videos and tracks for offline use, one at a time, and remembers how far they were watched.
@interface JFDownloads : NSObject

+ (JFDownloads *)shared;

- (void)addItem:(NSDictionary *)item;       // does nothing if already there
- (void)removeItemId:(NSString *)itemId;
- (void)retryItemId:(NSString *)itemId;
- (void)start;                              // carries on with whatever is unfinished

// The saved items, oldest first. Their UserData reflects playback on this iPad.
- (NSArray *)items;
- (BOOL)hasItemId:(NSString *)itemId;
- (BOOL)isCompleteItemId:(NSString *)itemId;
- (BOOL)isDeletingItemId:(NSString *)itemId;
- (unsigned long long)sizeForItemId:(NSString *)itemId;   // bytes saved so far
- (unsigned long long)totalSize;
- (unsigned long long)freeSpace;
- (unsigned long long)capacity;
- (NSString *)statusForItemId:(NSString *)itemId;   // nil once complete
- (UIImage *)artworkForItemId:(NSString *)itemId;

// Where to play a finished download from, or nil.
- (NSURL *)playbackURLForItemId:(NSString *)itemId;

// The saved text subtitle, if the download has one.
- (NSData *)subtitleDataForItemId:(NSString *)itemId;

// Records offline viewing and passes it to the server when it can be reached.
- (void)setPosition:(NSTimeInterval)seconds forItemId:(NSString *)itemId;
- (void)syncProgress;

@end
