#import "JFPlaylistPicker.h"
#import "JFClient.h"

@interface JFPlaylistPicker () <UIAlertViewDelegate>
@end

@implementation JFPlaylistPicker {
    NSDictionary *_item;
    NSString *_mediaType;    // "Audio" or "Video"
    NSArray *_playlists;
    BOOL _busy;
}

- (id)initWithItem:(NSDictionary *)item {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        _item = item;
        NSString *type = [item objectForKey:@"Type"];
        _mediaType = ([type isEqualToString:@"Audio"] || [type isEqualToString:@"MusicAlbum"])
            ? @"Audio" : @"Video";
        self.title = @"Add to Playlist";
    }
    return self;
}

+ (void)addItem:(NSDictionary *)item from:(UIViewController *)host {
    JFPlaylistPicker *picker = [[JFPlaylistPicker alloc] initWithItem:item];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [host presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    [[JFClient shared] fetchPlaylistsWithCompletion:^(id result, NSError *error) {
        if (error) {
            [self showError:error];
            return;
        }
        // Music goes in music playlists and video in video ones.
        NSString *other = [_mediaType isEqualToString:@"Audio"] ? @"Video" : @"Audio";
        NSMutableArray *fitting = [NSMutableArray array];
        for (NSDictionary *playlist in result) {
            if (![[playlist objectForKey:@"MediaType"] isEqual:other]) [fitting addObject:playlist];
        }
        _playlists = fitting;
        [self.tableView reloadData];
    }];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)showError:(NSError *)error {
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"Problem" message:[error localizedDescription]
                                               delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil];
    [a show];
}

- (void)finished:(NSError *)error {
    _busy = NO;
    if (error) [self showError:error];
    else [self close];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 1 : [_playlists count];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"Playlist"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                             reuseIdentifier:@"Playlist"];
    cell.textLabel.text = ip.section == 0 ? @"New Playlist…"
        : [[_playlists objectAtIndex:ip.row] objectForKey:@"Name"];
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (_busy) return;
    if (ip.section == 0) {
        UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"New Playlist" message:nil delegate:self
                                          cancelButtonTitle:@"Cancel" otherButtonTitles:@"Create", nil];
        a.alertViewStyle = UIAlertViewStylePlainTextInput;
        [a textFieldAtIndex:0].placeholder = @"Name";
        [a show];
        return;
    }
    _busy = YES;
    [[JFClient shared] addItemId:[_item objectForKey:@"Id"]
                      toPlaylist:[[_playlists objectAtIndex:ip.row] objectForKey:@"Id"]
                      completion:^(id result, NSError *error) { [self finished:error]; }];
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    if (index == alert.cancelButtonIndex || _busy) return;
    NSString *name = [[alert textFieldAtIndex:0].text stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceCharacterSet]];
    if (![name length]) return;
    _busy = YES;
    [[JFClient shared] createPlaylistNamed:name itemId:[_item objectForKey:@"Id"] mediaType:_mediaType
                                completion:^(id result, NSError *error) { [self finished:error]; }];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o { return YES; }

@end
