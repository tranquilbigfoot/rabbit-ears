#import <UIKit/UIKit.h>

// A timeline guide: channel names down the left, the time along the top, and each programme a block
// as wide as it is long. Scrolls both ways, with the names and times kept in view.
@interface JFGuideView : UIView <UIScrollViewDelegate>

@property (nonatomic, copy) void (^watch)(NSDictionary *channel);        // a channel, or a programme on now
@property (nonatomic, copy) void (^showProgram)(NSDictionary *program);  // a programme still to come

// Asked for a programme's picture when its block comes into view; call back with it, on the main thread.
@property (nonatomic, copy) void (^loadArt)(NSString *programId, void (^done)(UIImage *image));

// Channel rows ("JFGuideHeader") each followed by their programmes (each with its "JFChannel").
- (void)showRows:(NSArray *)rows;

@end
