#import "JFSettingsViewController.h"
#import "JFPrefs.h"
#import "JFClient.h"
#import "JFDownloads.h"
#import "JFPlayer.h"
#import "LoginViewController.h"

static NSString *JFSizeText(unsigned long long bytes) {
    if (bytes >= 1000000000ULL) return [NSString stringWithFormat:@"%.1f GB", bytes / 1e9];
    return [NSString stringWithFormat:@"%.0f MB", bytes / 1e6];
}

// A list of choices with a tick beside the current one.
@interface JFChoiceViewController : UITableViewController
- (id)initWithTitle:(NSString *)title names:(NSArray *)names selected:(NSInteger)selected
             footer:(NSString *)footer done:(void (^)(NSInteger index))done;
@end

@implementation JFChoiceViewController {
    NSArray *_names;
    NSInteger _selected;
    NSString *_footer;
    void (^_done)(NSInteger);
}

- (id)initWithTitle:(NSString *)title names:(NSArray *)names selected:(NSInteger)selected
             footer:(NSString *)footer done:(void (^)(NSInteger))done {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = title;
        _names = names;
        _selected = selected;
        _footer = [footer copy];
        _done = [done copy];
    }
    return self;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section { return [_names count]; }

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)section { return _footer; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"Choice"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Choice"];
    cell.textLabel.text = [_names objectAtIndex:ip.row];
    cell.accessoryType = ip.row == _selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    _done(ip.row);
    [self.navigationController popViewControllerAnimated:YES];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o { return YES; }

@end

enum { kQualitySection, kRateSection, kTrackSection, kDownloadSection, kAccountSection, kSectionCount };
enum { kConfirmDeleteWatched = 1, kConfirmDeleteAll, kConfirmSignOut };

@interface JFSettingsViewController () <UIAlertViewDelegate>
@end

@implementation JFSettingsViewController {
    NSString *_serverVersion;
}

- (id)init {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) self.title = @"Settings";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self.tableView selector:@selector(reloadData)
                                                 name:JFDownloadsChanged object:nil];
    [[JFClient shared] fetchServerVersionWithCompletion:^(id version, NSError *error) {
        _serverVersion = version ? version : @"Not reachable";
        [self.tableView reloadData];
    }];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

#pragma mark - Languages

- (NSArray *)languageCodes {
    return [NSArray arrayWithObjects:@"eng", @"jpn", @"spa", @"fra", @"deu", @"ita", @"por",
            @"kor", @"zho", @"rus", @"ara", @"pol", nil];
}

- (NSArray *)languageNames {
    return [NSArray arrayWithObjects:@"English", @"Japanese", @"Spanish", @"French", @"German", @"Italian",
            @"Portuguese", @"Korean", @"Chinese", @"Russian", @"Arabic", @"Polish", nil];
}

// extra entries come before the languages; their codes are stored as given (nil = remove the key).
- (void)chooseLanguageFor:(NSString *)key title:(NSString *)title extraNames:(NSArray *)extraNames
               extraCodes:(NSArray *)extraCodes {
    NSArray *names = [extraNames arrayByAddingObjectsFromArray:[self languageNames]];
    NSArray *codes = [extraCodes arrayByAddingObjectsFromArray:[self languageCodes]];
    NSString *current = [[NSUserDefaults standardUserDefaults] stringForKey:key];
    NSUInteger selected = [codes indexOfObject:(current ? current : @"")];
    JFChoiceViewController *list = [[JFChoiceViewController alloc]
        initWithTitle:title names:names selected:(selected == NSNotFound ? 0 : (NSInteger)selected)
               footer:@"Picking a track when playing something also updates this."
                 done:^(NSInteger index) {
        NSString *code = [codes objectAtIndex:index];
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        if ([code length]) [d setObject:code forKey:key];
        else [d removeObjectForKey:key];
        [d synchronize];
    }];
    [self.navigationController pushViewController:list animated:YES];
}

- (NSString *)nameOfLanguage:(NSString *)code {
    if (![code length]) return @"Server default";
    if ([code isEqualToString:@"off"]) return @"Off";
    NSUInteger i = [[self languageCodes] indexOfObject:code];
    return i == NSNotFound ? code : [[self languageNames] objectAtIndex:i];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return kSectionCount; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (section == kQualitySection || section == kRateSection) return 2;
    if (section == kTrackSection) return 6;
    if (section == kDownloadSection) return 4;
    return 5;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    NSArray *titles = [NSArray arrayWithObjects:
                       @"Video Quality", @"Audio Bitrate", @"Playback", @"Downloads and Storage", @"Account", nil];
    return [titles objectAtIndex:section];
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)section {
    if (section == kQualitySection) return @"Previously downloaded content keeps the quality it was downloaded with.";
    if (section == kRateSection) {
        return @"Used when the server converts the audio. Music the iPad can play as it is isn't changed.";
    }
    if (section == kTrackSection) return @"With asking off, your preferred languages are used without a prompt.";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    NSString *title = nil, *value = nil;
    BOOL opens = NO, button = NO;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    JFDownloads *downloads = [JFDownloads shared];

    if (ip.section == kQualitySection) {
        NSString *key = ip.row == 0 ? JFStreamQualityKey : JFDownloadQualityKey;
        title = ip.row == 0 ? @"Streaming" : @"Downloads";
        value = [JFPrefs qualityName:[JFPrefs integerFor:key fallback:JFDefaultQuality]];
        opens = YES;
    } else if (ip.section == kRateSection) {
        NSString *key = ip.row == 0 ? JFVideoAudioRateKey : JFMusicRateKey;
        title = ip.row == 0 ? @"Videos" : @"Music";
        value = [NSString stringWithFormat:@"%d kbit/s",
                 (int)[JFPrefs integerFor:key fallback:JFDefaultAudioRate]];
        opens = YES;
    } else if (ip.section == kTrackSection) {
        if (ip.row == 0) {
            title = @"Audio language";
            value = [self nameOfLanguage:[d stringForKey:JFAudioLanguageKey]];
            opens = YES;
        } else if (ip.row == 1) {
            title = @"Subtitles";
            value = [self nameOfLanguage:[d stringForKey:JFSubtitleLanguageKey]];
            opens = YES;
        } else if (ip.row == 2) {
            title = @"Subtitle size";
            value = [[NSArray arrayWithObjects:@"Small", @"Medium", @"Large", nil]
                     objectAtIndex:MIN(2, MAX(0, [JFPrefs integerFor:JFSubtitleSizeKey fallback:1]))];
            opens = YES;
        } else if (ip.row == 5) {
            NSArray *names = [JFPrefs backgroundNames];
            NSInteger chosen = [JFPrefs integerFor:JFBackgroundKey fallback:0];
            title = @"Now Playing background";
            value = [names objectAtIndex:MIN((NSInteger)[names count] - 1, MAX(0, chosen))];
            opens = YES;
        } else if (ip.row == 4) {
            title = @"Autoplay next episode";
            UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
            toggle.on = [JFPrefs autoplaysNext];
            [toggle addTarget:self action:@selector(autoplayChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            title = @"Ask before playing";
            UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
            toggle.on = [JFPrefs asksForTracks];
            [toggle addTarget:self action:@selector(askChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
    } else if (ip.section == kDownloadSection) {
        if (ip.row == 0) {
            title = @"Used by downloads";
            value = [NSString stringWithFormat:@"%@ (%u)", JFSizeText([downloads totalSize]),
                     (unsigned)[[downloads items] count]];
        } else if (ip.row == 1) {
            title = @"Free space";
            value = [NSString stringWithFormat:@"%@ of %@", JFSizeText([downloads freeSpace]),
                     JFSizeText([downloads capacity])];
        } else {
            title = ip.row == 2 ? @"Delete watched downloads" : @"Delete all downloads";
            button = YES;
        }
        if (ip.row < 2) cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        if (ip.row == 0) { title = @"Server"; value = [JFClient shared].baseURL; }
        if (ip.row == 1) { title = @"Signed in as"; value = [d stringForKey:@"jf_username"]; }
        if (ip.row == 2) { title = @"Server version"; value = _serverVersion ? _serverVersion : @"…"; }
        if (ip.row == 3) {
            title = @"Rabbit Ears version";
            value = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        }
        if (ip.row == 4) { title = @"Sign out"; button = YES; }
        if (ip.row < 4) cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }

    cell.textLabel.text = title;
    cell.detailTextLabel.text = value;
    if (opens) cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (button) {
        cell.textLabel.textColor = [UIColor colorWithRed:0.75 green:0.05 blue:0.05 alpha:1];
    }
    return cell;
}

- (void)askChanged:(UISwitch *)toggle {
    [[NSUserDefaults standardUserDefaults] setInteger:(toggle.on ? 1 : 0) forKey:JFAskTracksKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)autoplayChanged:(UISwitch *)toggle {
    [[NSUserDefaults standardUserDefaults] setInteger:(toggle.on ? 1 : 0) forKey:JFAutoplayKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)chooseNumberFor:(NSString *)key title:(NSString *)title names:(NSArray *)names
               fallback:(NSInteger)fallback footer:(NSString *)footer {
    JFChoiceViewController *list = [[JFChoiceViewController alloc]
        initWithTitle:title names:names selected:[JFPrefs integerFor:key fallback:fallback] footer:footer
                 done:^(NSInteger index) {
        [[NSUserDefaults standardUserDefaults] setInteger:index forKey:key];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }];
    [self.navigationController pushViewController:list animated:YES];
}

// The stored value is the rate itself, not the row.
- (void)chooseRateForVideo:(BOOL)video {
    NSString *key = video ? JFVideoAudioRateKey : JFMusicRateKey;
    NSArray *rates = [JFPrefs audioRates];
    NSMutableArray *names = [NSMutableArray array];
    for (NSNumber *rate in rates) {
        [names addObject:[NSString stringWithFormat:@"%@ kbit/s%@", rate,
                          (video && [rate intValue] == 128) ? @"  ·  may scratch on headphones" : @""]];
    }
    NSUInteger selected = [rates indexOfObject:
                           [NSNumber numberWithInteger:[JFPrefs integerFor:key fallback:JFDefaultAudioRate]]];
    JFChoiceViewController *list = [[JFChoiceViewController alloc]
        initWithTitle:(video ? @"Video audio" : @"Music") names:names
             selected:(selected == NSNotFound ? -1 : (NSInteger)selected)
               footer:@"Previously downloaded content keeps the bitrate it was downloaded with."
                 done:^(NSInteger index) {
        [[NSUserDefaults standardUserDefaults] setInteger:[[rates objectAtIndex:index] integerValue] forKey:key];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }];
    [self.navigationController pushViewController:list animated:YES];
}

- (void)confirm:(NSString *)title button:(NSString *)button tag:(int)tag {
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:title message:nil delegate:self
                                      cancelButtonTitle:@"Cancel" otherButtonTitles:button, nil];
    a.tag = tag;
    [a show];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == kQualitySection) {
        NSMutableArray *names = [NSMutableArray array];
        for (int i = 0; i < JFQualityCount; i++) {
            // Video plus audio for an hour, at most: the server may deliver less audio than asked for.
            unsigned long long hour = ([JFPrefs quality:i].videoBitrate + 1000ULL *
                [JFPrefs integerFor:JFVideoAudioRateKey fallback:JFDefaultAudioRate]) / 8 * 3600;
            [names addObject:[NSString stringWithFormat:@"%@  ·  about %@ an hour",
                              [JFPrefs qualityName:i], JFSizeText(hour)]];
        }
        [self chooseNumberFor:(ip.row == 0 ? JFStreamQualityKey : JFDownloadQualityKey)
                        title:(ip.row == 0 ? @"Streaming" : @"Downloads") names:names
                     fallback:JFDefaultQuality footer:@"Higher quality needs a steadier Wi-Fi connection."];
    } else if (ip.section == kRateSection) {
        [self chooseRateForVideo:(ip.row == 0)];
    } else if (ip.section == kTrackSection && ip.row == 0) {
        [self chooseLanguageFor:JFAudioLanguageKey title:@"Audio language"
                     extraNames:[NSArray arrayWithObject:@"Server default"]
                     extraCodes:[NSArray arrayWithObject:@""]];
    } else if (ip.section == kTrackSection && ip.row == 1) {
        [self chooseLanguageFor:JFSubtitleLanguageKey title:@"Subtitles"
                     extraNames:[NSArray arrayWithObjects:@"Server default", @"Off", nil]
                     extraCodes:[NSArray arrayWithObjects:@"", @"off", nil]];
    } else if (ip.section == kTrackSection && ip.row == 2) {
        [self chooseNumberFor:JFSubtitleSizeKey title:@"Subtitle size"
                        names:[NSArray arrayWithObjects:@"Small", @"Medium", @"Large", nil] fallback:1
                       footer:@"For text subtitles. Picture-based ones can't be resized."];
    } else if (ip.section == kTrackSection && ip.row == 5) {
        [self chooseNumberFor:JFBackgroundKey title:@"Now Playing background" names:[JFPrefs backgroundNames]
                     fallback:0 footer:@"Album Art uses a soft blur of the current cover."];
    } else if (ip.section == kDownloadSection && ip.row == 2) {
        [self confirm:@"Delete every download you have watched?" button:@"Delete" tag:kConfirmDeleteWatched];
    } else if (ip.section == kDownloadSection && ip.row == 3) {
        [self confirm:@"Delete all downloads?" button:@"Delete All" tag:kConfirmDeleteAll];
    } else if (ip.section == kAccountSection && ip.row == 4) {
        [self confirm:@"Sign out?" button:@"Sign out" tag:kConfirmSignOut];
    }
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    if (index == alert.cancelButtonIndex) return;
    if (alert.tag == kConfirmSignOut) {
        [[JFPlayer shared] stop];
        [[JFClient shared] logout];
        LoginViewController *login = [[LoginViewController alloc] init];
        [self.navigationController setViewControllers:[NSArray arrayWithObject:login] animated:YES];
        return;
    }
    for (NSDictionary *item in [[JFDownloads shared] items]) {
        id data = [item objectForKey:@"UserData"];
        BOOL watched = [data isKindOfClass:[NSDictionary class]] && [[data objectForKey:@"Played"] boolValue];
        if (alert.tag == kConfirmDeleteAll || watched) {
            [[JFDownloads shared] removeItemId:[item objectForKey:@"Id"]];
        }
    }
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o { return YES; }

@end
