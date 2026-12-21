#import <UIKit/UIKit.h>

// Asks which audio track and subtitles to use (and where to start) before playing or downloading.
@interface JFOptionsViewController : UITableViewController

// Is there anything to choose between in this media source?
+ (BOOL)hasChoicesInSource:(NSDictionary *)source;

// resume is a label such as @"Resume from 12:34", or nil. done gets the extra stream parameters,
// the index of a text subtitle for the app to draw (or -1) and whether to resume.
// It isn't called if the user cancels.
- (id)initWithSource:(NSDictionary *)source action:(NSString *)action resume:(NSString *)resume
                done:(void (^)(NSString *params, NSInteger textSubtitle, BOOL resume))done;

// Without showing anything: passes the preferred tracks straight to done.
- (void)useDefaults;

// Presents it as a small sheet over the given screen.
- (void)presentFrom:(UIViewController *)presenter;

@end
