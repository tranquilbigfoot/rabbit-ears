#import "LoginViewController.h"
#import "JFClient.h"
#import "ItemListViewController.h"
#import "NowPlayingViewController.h"   // for the walnut

enum { kFieldSection, kSignInSection, kQuickSection };

@implementation LoginViewController {
    UITableView *_table;
    UITextField *_server, *_user, *_pass;
    UILabel *_status;
    UIActivityIndicatorView *_spinner;
    NSString *_code;          // the Quick Connect code being waited on, if any
    NSString *_secret;
    NSTimer *_poll;
    NSUInteger _attempt;      // replies to a cancelled attempt are ignored
    BOOL _busy;
}

- (UITextField *)fieldWithPlaceholder:(NSString *)placeholder {
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectZero];
    f.placeholder = placeholder;
    f.font = [UIFont systemFontOfSize:17];
    f.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.returnKeyType = UIReturnKeyNext;
    f.delegate = self;
    return f;
}

// White lettering on the wood.
- (UILabel *)labelWithFrame:(CGRect)frame font:(UIFont *)font {
    UILabel *label = [[UILabel alloc] initWithFrame:frame];
    label.font = font;
    label.textColor = [UIColor whiteColor];
    label.shadowColor = [UIColor colorWithWhite:0 alpha:0.8];
    label.shadowOffset = CGSizeMake(0, -1);
    label.backgroundColor = [UIColor clearColor];
    label.textAlignment = (NSTextAlignment)1;  // centred, using the iOS 5 value
    label.numberOfLines = 0;
    return label;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Sign In";
    self.view.backgroundColor = [UIColor blackColor];
    CGSize size = self.view.bounds.size;

    UIImageView *wood = [[UIImageView alloc] initWithImage:JFWood()];
    wood.frame = self.view.bounds;
    wood.contentMode = UIViewContentModeScaleAspectFill;
    wood.clipsToBounds = YES;
    wood.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:wood];

    _server = [self fieldWithPlaceholder:@"192.168.1.10:8096"];
    _server.keyboardType = UIKeyboardTypeURL;
    _user = [self fieldWithPlaceholder:@"Username"];
    _pass = [self fieldWithPlaceholder:@"Password"];
    _pass.secureTextEntry = YES;
    _pass.returnKeyType = UIReturnKeyGo;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    _server.text = [d stringForKey:@"jf_server"];
    _user.text = [d stringForKey:@"jf_username"];

    // A narrow column down the middle, in either orientation.
    CGFloat width = 520;
    _table = [[UITableView alloc] initWithFrame:CGRectMake(floorf((size.width - width) / 2), 0, width, size.height)
                                          style:UITableViewStyleGrouped];
    _table.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
        | UIViewAutoresizingFlexibleHeight;
    _table.backgroundView = nil;
    _table.backgroundColor = [UIColor clearColor];
    _table.showsVerticalScrollIndicator = NO;
    _table.dataSource = self;
    _table.delegate = self;
    [self.view addSubview:_table];

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 220)];
    UIImageView *logo = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"Logo.png"]];
    logo.frame = CGRectMake((width - 128) / 2, 32, 128, 128);
    [header addSubview:logo];
    UILabel *name = [self labelWithFrame:CGRectMake(0, 168, width, 40) font:[UIFont boldSystemFontOfSize:32]];
    name.text = @"Rabbit Ears";
    [header addSubview:name];
    _table.tableHeaderView = header;

    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 110)];
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _spinner.center = CGPointMake(width / 2, 16);
    [footer addSubview:_spinner];
    _status = [self labelWithFrame:CGRectMake(30, 32, width - 60, 66) font:[UIFont boldSystemFontOfSize:15]];
    [footer addSubview:_status];
    _table.tableFooterView = footer;

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(keyboardShown:) name:UIKeyboardDidShowNotification object:nil];
    [center addObserver:self selector:@selector(keyboardHidden:) name:UIKeyboardWillHideNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self cancelQuickConnect];
}

- (void)keyboardShown:(NSNotification *)n {
    CGRect keys = [[[n userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGFloat height = MIN(keys.size.width, keys.size.height);  // the frame isn't rotated with the screen
    _table.contentInset = UIEdgeInsetsMake(0, 0, height, 0);
    [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:kSignInSection]
                  atScrollPosition:UITableViewScrollPositionBottom animated:YES];
}

- (void)keyboardHidden:(NSNotification *)n {
    _table.contentInset = UIEdgeInsetsZero;
}

#pragma mark - Table

// While a code is showing, it takes the place of the fields.
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (_code) return section == kSignInSection ? 0 : 1;
    return section == kFieldSection ? 3 : 1;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return (_code && ip.section == kFieldSection) ? 110 : 46;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.textAlignment = (NSTextAlignment)1;
    if (ip.section == kFieldSection && _code) {
        cell.textLabel.text = _code;
        cell.textLabel.font = [UIFont boldSystemFontOfSize:56];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (ip.section == kFieldSection) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.textAlignment = (NSTextAlignment)0;
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
        cell.textLabel.text = [[NSArray arrayWithObjects:@"Server", @"Username", @"Password", nil]
                               objectAtIndex:ip.row];
        UITextField *field = ip.row == 0 ? _server : (ip.row == 1 ? _user : _pass);
        field.frame = CGRectMake(130, 0, cell.contentView.bounds.size.width - 140, 46);
        field.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [cell.contentView addSubview:field];
    } else if (ip.section == kSignInSection) {
        cell.textLabel.text = @"Sign In";
        cell.textLabel.textColor = [UIColor colorWithRed:0.20 green:0.31 blue:0.52 alpha:1];
    } else {
        cell.textLabel.text = _code ? @"Cancel" : @"Use Quick Connect";
        cell.textLabel.textColor = [UIColor colorWithRed:0.20 green:0.31 blue:0.52 alpha:1];
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == kSignInSection) {
        [self signIn];
    } else if (ip.section == kQuickSection) {
        if (_code) {
            [self cancelQuickConnect];
            _status.text = @"";
        } else {
            [self startQuickConnect];
        }
    }
}

#pragma mark - Signing in

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    if (field == _server) [_user becomeFirstResponder];
    else if (field == _user) [_pass becomeFirstResponder];
    else [self signIn];
    return NO;
}

- (void)setBusy:(BOOL)busy {
    _busy = busy;
    if (busy) [_spinner startAnimating];
    else [_spinner stopAnimating];
}

- (void)showLibrary {
    ItemListViewController *lib = [[ItemListViewController alloc] initForLibrary];
    [self.navigationController setViewControllers:[NSArray arrayWithObject:lib] animated:YES];
}

- (void)signIn {
    if (_busy) return;
    if (![_server.text length] || ![_user.text length]) {
        _status.text = @"Enter the server address and a username.";
        return;
    }
    [self.view endEditing:YES];
    _status.text = @"";
    [self setBusy:YES];
    NSUInteger attempt = ++_attempt;
    [[JFClient shared] loginWithServer:_server.text user:_user.text password:_pass.text
                            completion:^(id result, NSError *error) {
        if (attempt != _attempt) return;
        [self setBusy:NO];
        if (error) {
            if ([error code] != NSURLErrorCancelled) _status.text = [error localizedDescription];
        } else [self showLibrary];
    }];
}

#pragma mark - Quick Connect

- (void)startQuickConnect {
    if (_busy) return;
    if (![_server.text length]) {
        _status.text = @"Enter the server address first.";
        return;
    }
    [self.view endEditing:YES];
    _status.text = @"";
    [self setBusy:YES];
    NSUInteger attempt = ++_attempt;
    [[JFClient shared] startQuickConnectWithServer:_server.text completion:^(id result, NSError *error) {
        if (attempt != _attempt) return;
        [self setBusy:NO];
        NSString *code = [result objectForKey:@"Code"], *secret = [result objectForKey:@"Secret"];
        if (error || !code || !secret) {
            _status.text = [error code] == 401 ? @"Quick Connect is turned off on this server."
                : (error ? [error localizedDescription] : @"Unexpected response from the server.");
            return;
        }
        _code = code;
        _secret = secret;
        _status.text = @"In Jellyfin on a phone or computer where you're signed in, open your profile, "
                       @"choose Quick Connect and enter this code.";
        [_table reloadData];
        [_spinner startAnimating];
        _poll = [NSTimer scheduledTimerWithTimeInterval:3 target:self selector:@selector(checkCode)
                                               userInfo:nil repeats:YES];
    }];
}

- (void)checkCode {
    if (_busy) return;
    _busy = YES;
    NSUInteger attempt = _attempt;
    [[JFClient shared] checkQuickConnect:_secret completion:^(id approved, NSError *error) {
        if (attempt != _attempt) return;
        if ([error code] == 404) {
            [self cancelQuickConnect];
            _status.text = @"That code has expired. Try again.";
        } else if (error || ![approved boolValue]) {
            _busy = NO;  // not yet, or a passing network fault: ask again
        } else {
            [_poll invalidate];
            _poll = nil;
            [[JFClient shared] loginWithQuickConnect:_secret completion:^(id result, NSError *failure) {
                if (attempt != _attempt) return;
                [self cancelQuickConnect];
                if (failure) _status.text = [failure localizedDescription];
                else [self showLibrary];
            }];
        }
    }];
}

- (void)cancelQuickConnect {
    _attempt++;
    [[JFClient shared] cancelAuthentication];
    [_poll invalidate];
    _poll = nil;
    _code = nil;
    _secret = nil;
    [self setBusy:NO];
    [_table reloadData];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {
    return YES;
}

@end
