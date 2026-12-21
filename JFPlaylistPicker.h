#import <UIKit/UIKit.h>

// A small sheet for adding something to a playlist, or to a new one.
@interface JFPlaylistPicker : UITableViewController
+ (void)addItem:(NSDictionary *)item from:(UIViewController *)host;
@end
