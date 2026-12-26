#import <Foundation/Foundation.h>

// After an episode ends: finds the one that follows and counts down to it.
@interface JFUpNext : NSObject
// play is called when the countdown ends or "Play Now" is tapped; not if cancelled.
- (void)offerAfter:(NSDictionary *)episode play:(void (^)(NSDictionary *next))play;
// Cancels pending lookups, alerts, timers, and delayed playback; safe to call more than once.
- (void)cancel;
@end
