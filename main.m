#import <UIKit/UIKit.h>
#import "AppDelegate.h"
#import "JFPlayer.h"

// Catches headphone and lock screen buttons whichever screen is showing.
@interface JFApplication : UIApplication
@end

@implementation JFApplication
- (void)sendEvent:(UIEvent *)event {
    if (event.type == UIEventTypeRemoteControl) [[JFPlayer shared] handleRemoteControl:event];
    else [super sendEvent:event];
}
@end

// Saves the reason for a crash, which the iOS 5 crash report leaves out.
static void JFLogException(NSException *e) {
    NSString *text = [NSString stringWithFormat:@"%@: %@\n%@\n", [e name], [e reason], [e callStackSymbols]];
    [text writeToFile:[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/jellyold-crash.txt"]
           atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        NSSetUncaughtExceptionHandler(&JFLogException);
        return UIApplicationMain(argc, argv, NSStringFromClass([JFApplication class]), NSStringFromClass([AppDelegate class]));
    }
}
