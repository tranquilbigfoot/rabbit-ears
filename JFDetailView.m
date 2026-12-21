#import "JFDetailView.h"
#import "JFClient.h"
#import <QuartzCore/QuartzCore.h>

// nil for anything missing or null in the server's reply.
static id JFValue(NSDictionary *item, NSString *key, Class kind) {
    id value = [item objectForKey:key];
    return [value isKindOfClass:kind] ? value : nil;
}

@implementation JFDetailView {
    UIImageView *_backdrop, *_poster;
    UILabel *_title, *_facts, *_genres, *_overview, *_director, *_cast;
    BOOL _askedForBackdrop, _askedForPoster;
    UIScrollView *_seasonStrip;
    NSArray *_seasonTitles;
    NSMutableArray *_seasonButtons;
    NSInteger _season;
    BOOL _revealSeason;              // bring the marked button into view once it has a place
}

- (UILabel *)labelWithFont:(UIFont *)font white:(CGFloat)white {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.font = font;
    label.textColor = [UIColor colorWithWhite:white alpha:1];
    label.backgroundColor = [UIColor clearColor];
    label.numberOfLines = 0;
    [self addSubview:label];
    return label;
}

- (UIButton *)button {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    b.hidden = YES;
    [self addSubview:b];
    return b;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.063 alpha:1];
        _backdrop = [[UIImageView alloc] initWithFrame:CGRectZero];
        _backdrop.contentMode = UIViewContentModeScaleAspectFill;
        _backdrop.clipsToBounds = YES;
        [self addSubview:_backdrop];
        _poster = [[UIImageView alloc] initWithFrame:CGRectZero];
        _poster.backgroundColor = [UIColor colorWithWhite:0.2 alpha:1];
        _poster.contentMode = UIViewContentModeScaleAspectFill;
        _poster.clipsToBounds = YES;
        _poster.layer.borderColor = [UIColor colorWithWhite:0.35 alpha:1].CGColor;
        _poster.layer.borderWidth = 1;
        [self addSubview:_poster];
        _title = [self labelWithFont:[UIFont boldSystemFontOfSize:28] white:1];
        _facts = [self labelWithFont:[UIFont systemFontOfSize:15] white:0.75];
        _genres = [self labelWithFont:[UIFont systemFontOfSize:15] white:0.55];
        _overview = [self labelWithFont:[UIFont systemFontOfSize:16] white:0.9];
        _director = [self labelWithFont:[UIFont systemFontOfSize:15] white:0.65];
        _cast = [self labelWithFont:[UIFont systemFontOfSize:15] white:0.65];
        _playButton = [self button];
        _downloadButton = [self button];
        _watchedButton = [self button];
        _favoriteButton = [self button];
        _playlistButton = [self button];
    }
    return self;
}

- (void)showItem:(NSDictionary *)item {
    _title.text = JFValue(item, @"Name", [NSString class]);

    NSMutableArray *facts = [NSMutableArray array];
    NSNumber *year = JFValue(item, @"ProductionYear", [NSNumber class]);
    if (year) [facts addObject:[year stringValue]];
    int minutes = (int)([JFValue(item, @"RunTimeTicks", [NSNumber class]) longLongValue] / 600000000LL);
    if (minutes && ![[item objectForKey:@"Type"] isEqual:@"Series"]) {
        [facts addObject:(minutes >= 60 ? [NSString stringWithFormat:@"%d h %d min", minutes / 60, minutes % 60]
                                        : [NSString stringWithFormat:@"%d min", minutes])];
    }
    NSString *certificate = JFValue(item, @"OfficialRating", [NSString class]);
    if (certificate) [facts addObject:certificate];
    NSNumber *score = JFValue(item, @"CommunityRating", [NSNumber class]);
    if (score) [facts addObject:[NSString stringWithFormat:@"★ %.1f", [score doubleValue]]];
    _facts.text = [facts componentsJoinedByString:@"  ·  "];

    _genres.text = [JFValue(item, @"Genres", [NSArray class]) componentsJoinedByString:@", "];
    _overview.text = JFValue(item, @"Overview", [NSString class]);

    NSMutableArray *directors = [NSMutableArray array], *actors = [NSMutableArray array];
    for (NSDictionary *person in JFValue(item, @"People", [NSArray class])) {
        NSString *name = JFValue(person, @"Name", [NSString class]);
        if (!name) continue;
        if ([[person objectForKey:@"Type"] isEqual:@"Director"]) [directors addObject:name];
        if ([[person objectForKey:@"Type"] isEqual:@"Actor"] && [actors count] < 10) {
            NSString *role = JFValue(person, @"Role", [NSString class]);
            [actors addObject:[role length] ? [NSString stringWithFormat:@"%@ (%@)", name, role] : name];
        }
    }
    _director.text = [directors count]
        ? [@"Director: " stringByAppendingString:[directors componentsJoinedByString:@", "]] : nil;
    _cast.text = [actors count]
        ? [@"Cast: " stringByAppendingString:[actors componentsJoinedByString:@", "]] : nil;

    NSString *itemId = [item objectForKey:@"Id"];
    if (!_askedForPoster) {
        _askedForPoster = YES;
        [[JFClient shared] loadImageOfType:@"Primary" itemId:itemId maxWidth:360 maxHeight:540
                                completion:^(UIImage *image) { if (image) _poster.image = image; }];
    }
    if (!_askedForBackdrop && [JFValue(item, @"BackdropImageTags", [NSArray class]) count]) {
        _askedForBackdrop = YES;
        [[JFClient shared] loadImageOfType:@"Backdrop" itemId:itemId maxWidth:1024 maxHeight:576
                                completion:^(UIImage *image) { if (image) _backdrop.image = image; }];
    }
}

- (void)setSeasonTitles:(NSArray *)titles target:(id)target action:(SEL)action {
    if ([titles isEqualToArray:_seasonTitles]) return;  // keep its scroll position
    _seasonTitles = [titles copy];
    [_seasonStrip removeFromSuperview];
    _seasonStrip = nil;
    _seasonButtons = [NSMutableArray array];
    _revealSeason = YES;
    if ([titles count] < 2) return;  // nothing to pick between

    _seasonStrip = [[UIScrollView alloc] initWithFrame:CGRectZero];
    _seasonStrip.showsHorizontalScrollIndicator = NO;
    _seasonStrip.scrollsToTop = NO;  // so tapping the status bar still scrolls the page
    CGFloat x = 30;
    NSInteger index = 0;
    for (NSString *title in titles) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        b.layer.cornerRadius = 8;
        [b setTitle:title forState:UIControlStateNormal];
        CGFloat w = MAX(90, [title sizeWithFont:b.titleLabel.font].width + 28);
        b.frame = CGRectMake(x, 4, w, 36);
        b.tag = index++;
        [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
        [_seasonStrip addSubview:b];
        [_seasonButtons addObject:b];
        x += w + 10;
    }
    _seasonStrip.contentSize = CGSizeMake(x + 20, 44);
    [self addSubview:_seasonStrip];
}

// The chosen season is white, the others dark.
- (void)selectSeason:(NSInteger)index {
    _season = index;
    for (UIButton *b in _seasonButtons) {
        BOOL chosen = b.tag == index;
        b.backgroundColor = [UIColor colorWithWhite:(chosen ? 0.95 : 0.22) alpha:1];
        [b setTitleColor:(chosen ? [UIColor blackColor] : [UIColor whiteColor]) forState:UIControlStateNormal];
    }
}

// Places a label and returns where the next thing goes; empty labels take no room.
- (CGFloat)place:(UILabel *)label x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    if (![label.text length]) {
        label.frame = CGRectZero;
        return y;
    }
    CGSize fit = [label.text sizeWithFont:label.font constrainedToSize:CGSizeMake(width, 2000)
                            lineBreakMode:(NSLineBreakMode)0];  // word wrap
    label.frame = CGRectMake(x, y, width, fit.height);
    return y + fit.height + 10;
}

- (CGFloat)heightAfterLayoutForWidth:(CGFloat)width {
    CGFloat margin = 30, picture = MIN(floorf(width * 0.42), 340);
    _backdrop.frame = CGRectMake(0, 0, width, picture);

    // The poster overlaps the backdrop's lower edge, with the title beside it.
    _poster.frame = CGRectMake(margin, picture - 90, 180, 270);
    CGFloat x = margin + 180 + 24, column = width - x - margin;
    CGFloat y = [self place:_title x:x y:picture + 14 width:column];
    y = [self place:_facts x:x y:y width:column];
    y = [self place:_genres x:x y:y width:column] + 6;
    CGFloat buttonX = x;
    for (UIButton *b in [NSArray arrayWithObjects:_playButton, _downloadButton, _watchedButton, _favoriteButton, _playlistButton, nil]) {
        if (b.hidden) continue;
        CGFloat w = MAX(100, [[b titleForState:UIControlStateNormal] sizeWithFont:b.titleLabel.font].width + 32);
        if (buttonX + w > width - margin && buttonX > x) {
            buttonX = x;
            y += 48;
        }
        b.frame = CGRectMake(buttonX, y, w, 40);
        buttonX += w + 10;
    }
    y = MAX(y + 40, CGRectGetMaxY(_poster.frame)) + 24;

    y = [self place:_overview x:margin y:y width:width - 2 * margin];
    y = [self place:_director x:margin y:y width:width - 2 * margin];
    y = [self place:_cast x:margin y:y width:width - 2 * margin];
    if (_seasonStrip) {
        _seasonStrip.frame = CGRectMake(0, y, width, 44);
        if (_revealSeason && _season < (NSInteger)[_seasonButtons count]) {
            CGRect frame = [[_seasonButtons objectAtIndex:_season] frame];
            [_seasonStrip scrollRectToVisible:CGRectInset(frame, -30, 0) animated:NO];
            _revealSeason = NO;
        }
        y += 50;
    }
    return y + 14;
}

@end
