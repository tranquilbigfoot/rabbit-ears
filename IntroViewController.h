#import <UIKit/UIKit.h>

// A few swipeable pages shown once, the first time the app opens before anyone has signed in.
@interface IntroViewController : UIViewController <UIScrollViewDelegate>
+ (BOOL)needed;  // not yet seen on this iPad
@end
