#import "AppDelegate.h"
#import "JFClient.h"
#import "LoginViewController.h"
#import "IntroViewController.h"
#import "ItemListViewController.h"
#import "JFDownloads.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];

    [[JFClient shared] loadSaved];
    UIViewController *root;
    if ([[JFClient shared] isLoggedIn]) {
        root = [[ItemListViewController alloc] initForLibrary];
    } else if ([IntroViewController needed]) {
        root = [[IntroViewController alloc] init];  // the very first time
    } else {
        root = [[LoginViewController alloc] init];
    }

    self.nav = [[UINavigationController alloc] initWithRootViewController:root];
    self.nav.navigationBar.barStyle = UIBarStyleBlack;
    self.window.rootViewController = self.nav;
    [self.window makeKeyAndVisible];
    [[JFDownloads shared] start];
    [[JFDownloads shared] syncProgress];
    return YES;
}

@end
