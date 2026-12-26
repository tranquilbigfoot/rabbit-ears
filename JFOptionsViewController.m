#import "JFOptionsViewController.h"
#import "JFPrefs.h"

// The last choice is remembered by language (see JFPrefs), so the next episode is already set up.

static BOOL JFNumberLike(id value) {
    return [value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSString class]];
}

static BOOL JFValidStreamNumbers(NSDictionary *stream) {
    NSArray *keys = [NSArray arrayWithObjects:@"Index", @"SampleRate", @"BitDepth",
                      @"IsTextSubtitleStream", nil];
    for (NSString *key in keys) {
        id value = [stream objectForKey:key];
        if (value && !JFNumberLike(value)) return NO;
    }
    return YES;
}

static NSArray *JFStreams(NSDictionary *source, NSString *type) {
    NSMutableArray *found = [NSMutableArray array];
    if (![source isKindOfClass:[NSDictionary class]]) return found;
    id streams = [source objectForKey:@"MediaStreams"];
    if (![streams isKindOfClass:[NSArray class]]) return found;
    for (id stream in streams) {
        if (![stream isKindOfClass:[NSDictionary class]] || !JFValidStreamNumbers(stream)) continue;
        if ([[stream objectForKey:@"Type"] isEqual:type]) [found addObject:stream];
    }
    return found;
}

// Files use either of two codes for some languages; settle on one.
static NSString *JFLanguage(NSDictionary *stream) {
    id language = [stream objectForKey:@"Language"];
    if (![language isKindOfClass:[NSString class]]) return @"";
    if ([language isEqual:@"fre"]) return @"fra";
    if ([language isEqual:@"ger"]) return @"deu";
    if ([language isEqual:@"chi"]) return @"zho";
    return language;
}

// Position of the stream to tick: the remembered language, else the server's default, else -1.
static NSInteger JFPick(NSArray *streams, NSString *language, id serverDefault) {
    NSInteger fallback = -1, i = 0;
    for (NSDictionary *stream in streams) {
        BOOL isDefault = [serverDefault isKindOfClass:[NSNumber class]]
            && [[stream objectForKey:@"Index"] isEqual:serverDefault];
        if ([language length] && [JFLanguage(stream) isEqual:language]) {
            // Prefer the server's default among several tracks in that language.
            if (isDefault || fallback < 0 || ![JFLanguage([streams objectAtIndex:fallback]) isEqual:language]) {
                fallback = i;
            }
        } else if (isDefault && fallback < 0) {
            fallback = i;
        }
        i++;
    }
    return fallback;
}

@implementation JFOptionsViewController {
    NSArray *_audio;
    NSArray *_subtitles;
    NSString *_resumeLabel;
    void (^_done)(NSString *, NSInteger, BOOL);
    NSInteger _audioRow;
    NSInteger _subtitleRow;   // 0 is "Off"
    NSInteger _startRow;      // 0 is resume
}

+ (BOOL)hasChoicesInSource:(NSDictionary *)source {
    return [JFStreams(source, @"Audio") count] > 1 || [JFStreams(source, @"Subtitle") count] > 0;
}

- (id)initWithSource:(NSDictionary *)source action:(NSString *)action resume:(NSString *)resume
                done:(void (^)(NSString *, NSInteger, BOOL))done {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (!self) return nil;
    if (![source isKindOfClass:[NSDictionary class]]) source = nil;
    _audio = JFStreams(source, @"Audio");
    _subtitles = JFStreams(source, @"Subtitle");
    _resumeLabel = [resume copy];
    _done = [done copy];
    self.title = @"Playback Options";

    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    _audioRow = MAX(0, JFPick(_audio, [d stringForKey:JFAudioLanguageKey],
                              [source objectForKey:@"DefaultAudioStreamIndex"]));
    NSString *language = [d stringForKey:JFSubtitleLanguageKey];
    _subtitleRow = [language isEqual:@"off"] ? 0
        : JFPick(_subtitles, language, [source objectForKey:@"DefaultSubtitleStreamIndex"]) + 1;

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:action style:UIBarButtonItemStyleDone target:self action:@selector(confirm)];
    return self;
}

- (void)presentFrom:(UIViewController *)presenter {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:self];
    nav.navigationBar.barStyle = UIBarStyleBlack;
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [presenter presentViewController:nav animated:YES completion:nil];
}

- (void)cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

// The stream parameters for the ticked rows, and the text subtitle the app should draw (or -1).
- (NSString *)paramsWithTextSubtitle:(NSInteger *)textSubtitle {
    NSMutableString *params = [NSMutableString string];
    *textSubtitle = -1;
    if (_audioRow < (NSInteger)[_audio count]) {
        NSDictionary *stream = [_audio objectAtIndex:_audioRow];
        id index = [stream objectForKey:@"Index"];
        if (JFNumberLike(index)) [params appendFormat:@"&AudioStreamIndex=%d", [index intValue]];
    }
    if (_subtitleRow > 0) {
        NSDictionary *stream = [_subtitles objectAtIndex:_subtitleRow - 1];
        id indexValue = [stream objectForKey:@"Index"];
        id textValue = [stream objectForKey:@"IsTextSubtitleStream"];
        if (!JFNumberLike(indexValue) || (textValue && !JFNumberLike(textValue))) {
            [params appendString:@"&SubtitleStreamIndex=-1"];
            return params;
        }
        int index = [indexValue intValue];
        // Text is drawn by the app; only picture-based subtitles have to be burned in by the server.
        if ([textValue boolValue]) {
            *textSubtitle = index;
            [params appendString:@"&SubtitleStreamIndex=-1"];
        } else {
            [params appendFormat:@"&SubtitleStreamIndex=%d&SubtitleMethod=Encode", index];
        }
    } else {
        [params appendString:@"&SubtitleStreamIndex=-1"];
    }
    return params;
}

- (void)useDefaults {
    NSInteger textSubtitle;
    NSString *params = [self paramsWithTextSubtitle:&textSubtitle];
    _done(params, textSubtitle, NO);
}

- (void)confirm {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (_audioRow < (NSInteger)[_audio count]) {
        [d setObject:JFLanguage([_audio objectAtIndex:_audioRow]) forKey:JFAudioLanguageKey];
    }
    if (_subtitleRow > 0) {
        [d setObject:JFLanguage([_subtitles objectAtIndex:_subtitleRow - 1]) forKey:JFSubtitleLanguageKey];
    } else if ([_subtitles count]) {
        [d setObject:@"off" forKey:JFSubtitleLanguageKey];
    }
    [d synchronize];

    NSInteger textSubtitle;
    NSString *params = [self paramsWithTextSubtitle:&textSubtitle];
    void (^done)(NSString *, NSInteger, BOOL) = _done;
    BOOL resume = _resumeLabel && _startRow == 0;
    // The player can only be presented once this sheet has gone.
    [self dismissViewControllerAnimated:YES completion:^{ done(params, textSubtitle, resume); }];
}

#pragma mark - Table

// Sections: start position (only when resumable), audio, subtitles.
- (NSInteger)kindOfSection:(NSInteger)section {
    return _resumeLabel ? section : section + 1;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return _resumeLabel ? 3 : 2;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    NSInteger kind = [self kindOfSection:section];
    return kind == 0 ? @"Start" : (kind == 1 ? @"Audio" : @"Subtitles");
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    NSInteger kind = [self kindOfSection:section];
    return kind == 0 ? 2 : (kind == 1 ? [_audio count] : [_subtitles count] + 1);
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"Option"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Option"];
    }
    NSInteger kind = [self kindOfSection:ip.section], selected;
    NSString *text;
    if (kind == 0) {
        text = ip.row == 0 ? _resumeLabel : @"Start from beginning";
        selected = _startRow;
    } else {
        NSDictionary *stream = nil;
        if (kind == 1) stream = [_audio objectAtIndex:ip.row];
        else if (ip.row > 0) stream = [_subtitles objectAtIndex:ip.row - 1];
        text = stream ? [stream objectForKey:@"DisplayTitle"] : @"Off";
        selected = kind == 1 ? _audioRow : _subtitleRow;
    }
    cell.textLabel.text = [text isKindOfClass:[NSString class]] ? text : @"Unnamed track";
    cell.accessoryType = ip.row == selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSInteger kind = [self kindOfSection:ip.section];
    if (kind == 0) _startRow = ip.row;
    else if (kind == 1) _audioRow = ip.row;
    else _subtitleRow = ip.row;
    [tv reloadData];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {
    return YES;
}

@end
