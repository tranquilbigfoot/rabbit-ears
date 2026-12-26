#import <Foundation/Foundation.h>

// Passes a live channel's stream to the system player through the iPad itself. Jellyfin's live playlist
// only ever grows; the player is handed the usual live form instead, a window of the latest pieces
// that moves along.
@interface JFLiveProxy : NSObject
// Starts relaying the given master playlist and returns the address for the player, or nil on failure.
+ (NSURL *)startWithMasterURL:(NSURL *)master;
// Stops the active relay and closes its listener and accepted sockets.
+ (void)stop;
@end
