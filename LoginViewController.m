#import "LoginViewController.h"
#import "JFClient.h"
#import "ItemListViewController.h"

@implementation LoginViewController {
    UITextField *_server;
    UITextField *_user;
    UITextField *_pass;
    UIButton *_button;
    UIActivityIndicatorView *_spinner;
    UILabel *_status;
}

- (UITextField *)fieldWithPlaceholder:(NSString *)placeholder y:(CGFloat)y {
    CGFloat w = 420;
    CGFloat x = (self.view.bounds.size.width - w) / 2;
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(x, y, w, 44)];
    f.borderStyle = UITextBorderStyleRoundedRect;
    f.placeholder = placeholder;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.delegate = self;
    f.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.view addSubview:f];
    return f;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Connect to Jellyfin";
    self.view.backgroundColor = [UIColor groupTableViewBackgroundColor];

    _server = [self fieldWithPlaceholder:@"Server, e.g. 192.168.1.10:8096" y:60];
    _server.keyboardType = UIKeyboardTypeURL;
    _server.returnKeyType = UIReturnKeyNext;

    _user = [self fieldWithPlaceholder:@"Username" y:116];
    _user.returnKeyType = UIReturnKeyNext;

    _pass = [self fieldWithPlaceholder:@"Password" y:172];
    _pass.secureTextEntry = YES;
    _pass.returnKeyType = UIReturnKeyGo;

    CGFloat w = 420;
    CGFloat x = (self.view.bounds.size.width - w) / 2;

    _button = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    _button.frame = CGRectMake(x, 232, w, 44);
    [_button setTitle:@"Sign in" forState:UIControlStateNormal];
    [_button addTarget:self action:@selector(signIn) forControlEvents:UIControlEventTouchUpInside];
    _button.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.view addSubview:_button];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    _spinner.center = CGPointMake(self.view.bounds.size.width / 2, 310);
    _spinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.view addSubview:_spinner];

    _status = [[UILabel alloc] initWithFrame:CGRectMake(x, 330, w, 60)];
    _status.backgroundColor = [UIColor clearColor];
    _status.textColor = [UIColor colorWithRed:0.7 green:0.1 blue:0.1 alpha:1];
    _status.textAlignment = (NSTextAlignment)1; // UITextAlignmentCenter on iOS 5 (the enum values changed in iOS 6)
    _status.numberOfLines = 0;
    _status.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.view addSubview:_status];

    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    _server.text = [d stringForKey:@"jf_server"];
    _user.text = [d stringForKey:@"jf_username"];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    if (field == _server) {
        [_user becomeFirstResponder];
    } else if (field == _user) {
        [_pass becomeFirstResponder];
    } else {
        [self signIn];
    }
    return NO;
}

- (void)signIn {
    if (![_server.text length] || ![_user.text length]) {
        _status.text = @"Enter the server address and a username.";
        return;
    }
    [self.view endEditing:YES];
    _status.text = @"";
    _button.enabled = NO;
    [_spinner startAnimating];

    [[JFClient shared] loginWithServer:_server.text
                                  user:_user.text
                              password:_pass.text
                            completion:^(id result, NSError *error) {
        [_spinner stopAnimating];
        _button.enabled = YES;
        if (error) {
            _status.text = [error localizedDescription];
            return;
        }
        ItemListViewController *lib = [[ItemListViewController alloc] initForLibrary];
        [self.navigationController setViewControllers:[NSArray arrayWithObject:lib] animated:YES];
    }];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {
    return YES;
}

@end
