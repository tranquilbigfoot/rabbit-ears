#import "NowPlayingViewController.h"
#import "JFPlayer.h"
#import "JFPrefs.h"
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>

static const CGFloat kPanelHeight = 180;

static void JFGradient(CGRect r, UIColor *top, UIColor *bottom) {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    NSArray *colors = [NSArray arrayWithObjects:(__bridge id)top.CGColor, (__bridge id)bottom.CGColor, nil];
    CGGradientRef g = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
    CGContextSaveGState(c);
    CGContextClipToRect(c, r);
    CGContextDrawLinearGradient(c, g, CGPointMake(0, CGRectGetMinY(r)), CGPointMake(0, CGRectGetMaxY(r)), 0);
    CGContextRestoreGState(c);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
}

static UIColor *JFGray(CGFloat white, CGFloat alpha) {
    return [UIColor colorWithWhite:white alpha:alpha];
}

// A walnut panel, darker towards the bottom.
static UIImage *JFWood(void) {
    CGRect all = CGRectMake(0, 0, 1024, 1024);
    UIGraphicsBeginImageContextWithOptions(all.size, YES, 1);
    JFGradient(all, [UIColor colorWithRed:0.40 green:0.23 blue:0.12 alpha:1],
                    [UIColor colorWithRed:0.17 green:0.08 blue:0.04 alpha:1]);
    srand48(7);  // same grain every time
    for (int i = 0; i < 220; i++) {
        CGFloat y = drand48() * 1060 - 18, wave = drand48() * 30 - 15;
        UIBezierPath *grain = [UIBezierPath bezierPath];
        [grain moveToPoint:CGPointMake(-10, y)];
        [grain addCurveToPoint:CGPointMake(1034, y + drand48() * 16 - 8)
                 controlPoint1:CGPointMake(300, y + wave) controlPoint2:CGPointMake(720, y - wave)];
        grain.lineWidth = 1 + drand48() * 4;
        [(i % 3 ? [UIColor colorWithRed:0.08 green:0.03 blue:0 alpha:0.30]
                : [UIColor colorWithRed:0.85 green:0.58 blue:0.33 alpha:0.14]) setStroke];
        [grain stroke];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

enum { JFBackWalnut, JFBackBlack, JFBackLinen, JFBackSteel, JFBackFelt, JFBackArt };

// One of the other backdrops, in the order of +[JFPrefs backgroundNames]. cover is only for Album Art.
static UIImage *JFBackdrop(NSInteger kind, UIImage *cover) {
    if (kind == JFBackBlack) return nil;  // the view behind is already black
    if (kind == JFBackArt && cover) {
        // Shrinking the cover to a few pixels and stretching it back blurs it.
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), YES, 1);
        [cover drawInRect:CGRectMake(0, 0, 16, 16)];
        UIImage *tiny = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(256, 256), YES, 1);
        CGContextSetInterpolationQuality(UIGraphicsGetCurrentContext(), kCGInterpolationHigh);
        [tiny drawInRect:CGRectMake(-8, -8, 272, 272)];
        [JFGray(0, 0.5) setFill];  // keep the lettering readable
        UIRectFillUsingBlendMode(CGRectMake(0, 0, 256, 256), kCGBlendModeNormal);
        UIImage *blurred = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        return blurred;
    }
    if (kind != JFBackLinen && kind != JFBackSteel && kind != JFBackFelt) return JFWood();

    CGRect all = CGRectMake(0, 0, 1024, 1024);
    UIGraphicsBeginImageContextWithOptions(all.size, YES, 1);
    srand48(11);  // same texture every time
    if (kind == JFBackLinen) {
        JFGradient(all, [UIColor colorWithRed:0.27 green:0.29 blue:0.33 alpha:1],
                        [UIColor colorWithRed:0.14 green:0.15 blue:0.18 alpha:1]);
        // Short threads, across and down.
        for (int i = 0; i < 9000; i++) {
            [JFGray(i % 2, 0.02 + drand48() * 0.06) setFill];
            CGFloat x = drand48() * 1024, y = drand48() * 1024, length = 20 + drand48() * 90;
            CGRect thread = (i % 3) ? CGRectMake(x, y, 1, length) : CGRectMake(x, y, length, 1);
            UIRectFillUsingBlendMode(thread, kCGBlendModeNormal);
        }
    } else if (kind == JFBackSteel) {
        JFGradient(CGRectMake(0, 0, 1024, 512), JFGray(0.30, 1), JFGray(0.52, 1));
        JFGradient(CGRectMake(0, 512, 1024, 512), JFGray(0.52, 1), JFGray(0.24, 1));
        for (int i = 0; i < 5000; i++) {
            [JFGray(i % 2, 0.03 + drand48() * 0.09) setFill];
            UIRectFillUsingBlendMode(CGRectMake(drand48() * 1200 - 200, drand48() * 1024,
                                                80 + drand48() * 320, 1), kCGBlendModeNormal);
        }
    } else {
        JFGradient(all, [UIColor colorWithRed:0.10 green:0.38 blue:0.20 alpha:1],
                        [UIColor colorWithRed:0.03 green:0.18 blue:0.09 alpha:1]);
        for (int i = 0; i < 24000; i++) {
            [JFGray(i % 2, 0.05 + drand48() * 0.10) setFill];
            UIRectFillUsingBlendMode(CGRectMake(drand48() * 1024, drand48() * 1024, 2, 2), kCGBlendModeNormal);
        }
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// The black glass strip the controls sit on.
static UIImage *JFPanel(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, kPanelHeight), NO, 0);
    JFGradient(CGRectMake(0, 0, 1, 56), JFGray(0.27, 0.97), JFGray(0.13, 0.97));
    JFGradient(CGRectMake(0, 56, 1, kPanelHeight - 56), JFGray(0.06, 0.97), JFGray(0.02, 0.97));
    [JFGray(0, 1) setFill];
    UIRectFill(CGRectMake(0, 0, 1, 1));
    [JFGray(0.5, 1) setFill];
    UIRectFill(CGRectMake(0, 1, 1, 1));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static UIImage *JFKnob(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(26, 28), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect r = CGRectMake(2, 1, 22, 22);
    CGContextSetShadowWithColor(c, CGSizeMake(0, 2), 3, JFGray(0, 0.8).CGColor);
    [JFGray(0.6, 1) setFill];
    CGContextFillEllipseInRect(c, r);
    CGContextSetShadowWithColor(c, CGSizeZero, 0, NULL);
    CGContextSaveGState(c);
    CGContextAddEllipseInRect(c, r);
    CGContextClip(c);
    JFGradient(r, JFGray(1, 1), JFGray(0.55, 1));
    CGContextRestoreGState(c);
    CGContextSaveGState(c);
    CGContextAddEllipseInRect(c, CGRectInset(r, 5, 5));
    CGContextClip(c);
    JFGradient(CGRectInset(r, 5, 5), JFGray(0.6, 1), JFGray(0.95, 1));
    CGContextRestoreGState(c);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// Half of the slider groove; stretched to any width.
static UIImage *JFTrack(UIColor *top, UIColor *bottom) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(13, 10), NO, 0);
    UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 13, 10) cornerRadius:5];
    [pill addClip];
    JFGradient(CGRectMake(0, 0, 13, 10), top, bottom);
    [JFGray(0, 0.7) setStroke];
    [pill stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image resizableImageWithCapInsets:UIEdgeInsetsMake(0, 6, 0, 6)];
}

// The bottom of the cover, flipped and fading out.
static UIImage *JFReflection(UIImage *art) {
    CGSize size = CGSizeMake(art.size.width, art.size.height * 0.16);
    UIGraphicsBeginImageContextWithOptions(size, NO, 1);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSaveGState(c);
    CGContextScaleCTM(c, 1, -1);
    [art drawInRect:CGRectMake(0, -art.size.height, art.size.width, art.size.height)];
    CGContextRestoreGState(c);
    CGContextSetBlendMode(c, kCGBlendModeDestinationIn);
    JFGradient(CGRectMake(0, 0, size.width, size.height), JFGray(0, 0.4), JFGray(0, 0));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// Shown until the cover arrives, or if the album has none.
static UIImage *JFNoCover(void) {
    CGRect all = CGRectMake(0, 0, 500, 500);
    UIGraphicsBeginImageContextWithOptions(all.size, YES, 1);
    JFGradient(all, JFGray(0.35, 1), JFGray(0.12, 1));
    [JFGray(0.6, 1) set];
    [@"\u266B" drawInRect:CGRectMake(0, 120, 500, 260) withFont:[UIFont systemFontOfSize:220]
           lineBreakMode:0 alignment:1];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@interface NowPlayingViewController () <UIActionSheetDelegate>
@end

@implementation NowPlayingViewController {
    NSInteger _backdropKind;      // what _wood is showing, or -1
    UIImage *_backdropCover;
    UIActionSheet *_backdropSheet;
    UIImageView *_wood;
    UIImageView *_art;
    UIImageView *_reflection;
    UIImageView *_panel;
    UIImage *_shown;        // cover currently on screen
    UIImage *_noCover;
    UILabel *_name;
    UILabel *_detail;
    UILabel *_elapsed;
    UILabel *_remaining;
    UISlider *_slider;
    MPVolumeView *_volume;
    UIButton *_previousButton;
    UIButton *_playButton;
    UIButton *_nextButton;
    UIButton *_shuffleButton;
    UIButton *_repeatButton;
    NSArray *_shuffleIcons;  // off, on
    NSArray *_repeatIcons;   // off, all, one
    UIImage *_playIcon;
    UIImage *_pauseIcon;
    NSTimer *_timer;
}

// White lettering with a shadow. Alignment uses the iOS 5 values: 0 left, 1 centre, 2 right.
- (UILabel *)labelWithFont:(UIFont *)font alignment:(int)alignment {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.font = font;
    label.backgroundColor = [UIColor clearColor];
    label.textColor = [UIColor whiteColor];
    label.shadowColor = JFGray(0, 0.85);
    label.shadowOffset = CGSizeMake(0, -1);
    label.textAlignment = (NSTextAlignment)alignment;
    [self.view addSubview:label];
    return label;
}

// Fills a triangle pointing right (width > 0) or left (width < 0), with its flat side at x.
static void JFTriangle(CGFloat x, CGFloat width) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(x, 12)];
    [path addLineToPoint:CGPointMake(x + width, 32)];
    [path addLineToPoint:CGPointMake(x, 52)];
    [path closePath];
    [path fill];
}

typedef enum { JFIconPrevious, JFIconPlay, JFIconPause, JFIconNext } JFIcon;

// The transport symbols, drawn in white on a 64x64 canvas.
- (UIImage *)icon:(JFIcon)icon {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(64, 64), NO, 0);
    CGContextSetShadowWithColor(UIGraphicsGetCurrentContext(), CGSizeMake(0, -1), 2,
                                [UIColor colorWithWhite:0 alpha:0.9].CGColor);
    [[UIColor colorWithWhite:0.92 alpha:1] setFill];
    switch (icon) {
        case JFIconPlay:
            JFTriangle(16, 38);
            break;
        case JFIconPause:
            UIRectFill(CGRectMake(17, 12, 10, 40));
            UIRectFill(CGRectMake(37, 12, 10, 40));
            break;
        case JFIconNext:
            JFTriangle(8, 24);
            JFTriangle(32, 24);
            UIRectFill(CGRectMake(56, 12, 6, 40));
            break;
        case JFIconPrevious:
            UIRectFill(CGRectMake(2, 12, 6, 40));
            JFTriangle(32, -24);
            JFTriangle(56, -24);
            break;
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// Shuffle (crossing arrows) or repeat (a loop, with a 1 for one track). Blue when on.
- (UIImage *)modeIcon:(BOOL)shuffle one:(BOOL)one on:(BOOL)on {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(64, 64), NO, 0);
    CGContextSetShadowWithColor(UIGraphicsGetCurrentContext(), CGSizeMake(0, -1), 2,
                                [UIColor colorWithWhite:0 alpha:0.9].CGColor);
    UIColor *color = on ? [UIColor colorWithRed:0.45 green:0.72 blue:1.0 alpha:1]
                        : [UIColor colorWithWhite:0.55 alpha:1];
    [color set];
    UIBezierPath *line = [UIBezierPath bezierPath];
    line.lineWidth = 4;
    UIBezierPath *heads = [UIBezierPath bezierPath];
    void (^head)(CGFloat, CGFloat, CGFloat) = ^(CGFloat x, CGFloat y, CGFloat length) {
        [heads moveToPoint:CGPointMake(x, y - 8)];
        [heads addLineToPoint:CGPointMake(x + length, y)];
        [heads addLineToPoint:CGPointMake(x, y + 8)];
        [heads closePath];
    };
    if (shuffle) {
        [line moveToPoint:CGPointMake(10, 22)];
        [line addCurveToPoint:CGPointMake(46, 42) controlPoint1:CGPointMake(28, 22)
                controlPoint2:CGPointMake(30, 42)];
        [line moveToPoint:CGPointMake(10, 42)];
        [line addCurveToPoint:CGPointMake(46, 22) controlPoint1:CGPointMake(28, 42)
                controlPoint2:CGPointMake(30, 22)];
        head(44, 22, 12);
        head(44, 42, 12);
    } else {
        [line moveToPoint:CGPointMake(12, 34)];
        [line addCurveToPoint:CGPointMake(24, 20) controlPoint1:CGPointMake(12, 25)
                controlPoint2:CGPointMake(16, 20)];
        [line addLineToPoint:CGPointMake(42, 20)];
        [line moveToPoint:CGPointMake(52, 30)];
        [line addCurveToPoint:CGPointMake(40, 44) controlPoint1:CGPointMake(52, 39)
                controlPoint2:CGPointMake(48, 44)];
        [line addLineToPoint:CGPointMake(22, 44)];
        head(40, 20, 12);
        head(24, 44, -12);
    }
    [line stroke];
    [heads fill];
    if (one) {
        [@"1" drawInRect:CGRectMake(0, 23, 64, 18) withFont:[UIFont boldSystemFontOfSize:15]
           lineBreakMode:(NSLineBreakMode)0 alignment:(NSTextAlignment)1];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (UIButton *)buttonWithIcon:(UIImage *)image label:(NSString *)label action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setImage:image forState:UIControlStateNormal];
    b.accessibilityLabel = label;
    b.showsTouchWhenHighlighted = YES;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:b];
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Now Playing";
    self.view.backgroundColor = [UIColor blackColor];

    _wood = [[UIImageView alloc] initWithFrame:CGRectZero];  // the backdrop, filled in by refresh
    _backdropKind = -1;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Background"
        style:UIBarButtonItemStyleBordered target:self action:@selector(chooseBackground)];
    _wood.contentMode = UIViewContentModeScaleAspectFill;
    _wood.clipsToBounds = YES;
    [self.view addSubview:_wood];

    _noCover = JFNoCover();
    _art = [[UIImageView alloc] initWithFrame:CGRectZero];
    _art.layer.shadowColor = [UIColor blackColor].CGColor;
    _art.layer.shadowOpacity = 0.8f;
    _art.layer.shadowRadius = 14;
    _art.layer.shadowOffset = CGSizeMake(0, 8);
    [self.view addSubview:_art];
    _reflection = [[UIImageView alloc] initWithFrame:CGRectZero];
    [self.view addSubview:_reflection];

    _name = [self labelWithFont:[UIFont boldSystemFontOfSize:24] alignment:1];
    _detail = [self labelWithFont:[UIFont systemFontOfSize:17] alignment:1];
    _detail.textColor = JFGray(0.82, 1);

    _panel = [[UIImageView alloc] initWithImage:JFPanel()];
    [self.view addSubview:_panel];

    _elapsed = [self labelWithFont:[UIFont boldSystemFontOfSize:13] alignment:2];
    _remaining = [self labelWithFont:[UIFont boldSystemFontOfSize:13] alignment:0];

    _slider = [[UISlider alloc] initWithFrame:CGRectZero];
    UIImage *filled = JFTrack([UIColor colorWithRed:0.20 green:0.45 blue:0.85 alpha:1],
                              [UIColor colorWithRed:0.45 green:0.72 blue:1.0 alpha:1]);
    [_slider setMinimumTrackImage:filled forState:UIControlStateNormal];
    [_slider setMaximumTrackImage:JFTrack(JFGray(0.45, 1), JFGray(0.75, 1)) forState:UIControlStateNormal];
    [_slider setThumbImage:JFKnob() forState:UIControlStateNormal];
    [_slider addTarget:self action:@selector(seek)
      forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [self.view addSubview:_slider];

    _playIcon = [self icon:JFIconPlay];
    _pauseIcon = [self icon:JFIconPause];
    _previousButton = [self buttonWithIcon:[self icon:JFIconPrevious] label:@"Previous" action:@selector(previous)];
    _playButton = [self buttonWithIcon:_pauseIcon label:@"Pause" action:@selector(toggle)];
    _nextButton = [self buttonWithIcon:[self icon:JFIconNext] label:@"Next" action:@selector(next)];

    _shuffleIcons = [NSArray arrayWithObjects:
                     [self modeIcon:YES one:NO on:NO], [self modeIcon:YES one:NO on:YES], nil];
    _repeatIcons = [NSArray arrayWithObjects:[self modeIcon:NO one:NO on:NO],
                    [self modeIcon:NO one:NO on:YES], [self modeIcon:NO one:YES on:YES], nil];
    _shuffleButton = [self buttonWithIcon:[_shuffleIcons objectAtIndex:0] label:@"Shuffle"
                                   action:@selector(toggleShuffle)];
    _repeatButton = [self buttonWithIcon:[_repeatIcons objectAtIndex:0] label:@"Repeat"
                                  action:@selector(cycleRepeat)];

    _volume = [[MPVolumeView alloc] initWithFrame:CGRectZero];  // the system volume slider
    [self.view addSubview:_volume];
}

// Lays everything out for the current orientation.
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    CGFloat mid = floorf(w / 2), top = h - kPanelHeight;

    _wood.frame = self.view.bounds;
    _panel.frame = CGRectMake(0, top, w, kPanelHeight);

    // The cover takes what is left after the reflection and the two lines of text.
    CGFloat side = MIN(500, top - 160);
    CGFloat y = floorf(MAX(20, (top - side * 1.16 - 70) / 2));
    CGSize size = _art.image ? _art.image.size : CGSizeMake(1, 1);
    CGFloat scale = side / MAX(size.width, size.height);
    CGFloat aw = floorf(size.width * scale), ah = floorf(size.height * scale);
    _art.frame = CGRectMake(mid - floorf(aw / 2), y + side - ah, aw, ah);
    _art.layer.shadowPath = [UIBezierPath bezierPathWithRect:_art.bounds].CGPath;
    _reflection.frame = CGRectMake(_art.frame.origin.x, y + side + 2, aw, floorf(ah * 0.16));

    CGFloat textY = y + floorf(side * 1.16) + 8;
    _name.frame = CGRectMake(20, textY, w - 40, 32);
    _detail.frame = CGRectMake(20, textY + 32, w - 40, 24);

    _elapsed.frame = CGRectMake(mid - 320, top + 18, 56, 20);
    _slider.frame = CGRectMake(mid - 256, top + 14, 512, 28);
    _remaining.frame = CGRectMake(mid + 264, top + 18, 56, 20);
    _previousButton.frame = CGRectMake(mid - 190, top + 56, 100, 70);
    _playButton.frame = CGRectMake(mid - 50, top + 56, 100, 70);
    _nextButton.frame = CGRectMake(mid + 90, top + 56, 100, 70);
    _shuffleButton.frame = CGRectMake(mid - 310, top + 56, 80, 70);
    _repeatButton.frame = CGRectMake(mid + 230, top + 56, 80, 70);
    _volume.frame = CGRectMake(mid - 180, top + 138, 360, 30);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh)
                                                 name:JFPlayerChanged object:nil];
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self
                                            selector:@selector(refresh) userInfo:nil repeats:YES];
    [self refresh];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:JFPlayerChanged object:nil];
    [_timer invalidate];
    _timer = nil;
    [_backdropSheet dismissWithClickedButtonIndex:-1 animated:NO];
}

- (NSString *)timeString:(NSTimeInterval)seconds {
    int t = (int)seconds;
    return [NSString stringWithFormat:@"%d:%02d", t / 60, t % 60];
}

- (void)refresh {
    JFPlayer *player = [JFPlayer shared];
    NSDictionary *track = player.currentTrack;

    UIImage *cover = player.artwork ? player.artwork : _noCover;
    if (cover != _shown) {
        _shown = cover;
        _art.image = cover;
        _reflection.image = JFReflection(cover);
        [self.view setNeedsLayout];
    }

    [self showBackdrop];

    id name = [track objectForKey:@"Name"];
    _name.text = [name isKindOfClass:[NSString class]] ? name : @"";
    NSMutableArray *parts = [NSMutableArray array];
    id artist = [track objectForKey:@"AlbumArtist"];
    id album = [track objectForKey:@"Album"];
    if ([artist isKindOfClass:[NSString class]]) [parts addObject:artist];
    if ([album isKindOfClass:[NSString class]]) [parts addObject:album];
    _detail.text = player.errorMessage ? player.errorMessage : [parts componentsJoinedByString:@" \u2014 "];

    BOOL playing = [player isPlaying];
    [_playButton setImage:(playing ? _pauseIcon : _playIcon) forState:UIControlStateNormal];
    _playButton.accessibilityLabel = playing ? @"Pause" : @"Play";
    [_shuffleButton setImage:[_shuffleIcons objectAtIndex:(player.shuffle ? 1 : 0)]
                    forState:UIControlStateNormal];
    _shuffleButton.accessibilityLabel = player.shuffle ? @"Shuffle on" : @"Shuffle off";
    [_repeatButton setImage:[_repeatIcons objectAtIndex:player.repeat] forState:UIControlStateNormal];
    _repeatButton.accessibilityLabel = player.repeat == JFRepeatOne ? @"Repeat one"
        : (player.repeat == JFRepeatAll ? @"Repeat all" : @"Repeat off");
    _slider.maximumValue = (float)[player duration];
    if (!_slider.tracking) _slider.value = (float)[player position];
    _elapsed.text = [self timeString:[player position]];
    _remaining.text = [@"-" stringByAppendingString:
                       [self timeString:MAX(0, [player duration] - [player position])]];
}

// Redrawn only when the choice changes, or the cover for Album Art.
- (void)showBackdrop {
    NSInteger kind = [JFPrefs integerFor:JFBackgroundKey fallback:JFBackWalnut];
    UIImage *cover = kind == JFBackArt ? _shown : nil;
    if (kind == _backdropKind && cover == _backdropCover) return;
    _backdropKind = kind;
    _backdropCover = cover;
    _wood.image = JFBackdrop(kind, cover);
}

- (void)chooseBackground {
    if (_backdropSheet.visible) {  // a second tap closes it
        [_backdropSheet dismissWithClickedButtonIndex:-1 animated:YES];
        return;
    }
    _backdropSheet = [[UIActionSheet alloc] initWithTitle:@"Background" delegate:self cancelButtonTitle:nil
                                   destructiveButtonTitle:nil otherButtonTitles:nil];
    NSInteger current = [JFPrefs integerFor:JFBackgroundKey fallback:JFBackWalnut], i = 0;
    for (NSString *name in [JFPrefs backgroundNames]) {
        [_backdropSheet addButtonWithTitle:(i++ == current ? [@"✓ " stringByAppendingString:name] : name)];
    }
    [_backdropSheet showFromBarButtonItem:self.navigationItem.rightBarButtonItem animated:YES];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)[[JFPrefs backgroundNames] count]) return;
    [[NSUserDefaults standardUserDefaults] setInteger:index forKey:JFBackgroundKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self showBackdrop];
}

- (void)seek { [[JFPlayer shared] seekTo:_slider.value]; }
- (void)previous { [[JFPlayer shared] previous]; }
- (void)toggle { [[JFPlayer shared] togglePlayPause]; }
- (void)next { [[JFPlayer shared] next]; }
- (void)toggleShuffle { [JFPlayer shared].shuffle = ![JFPlayer shared].shuffle; }
- (void)cycleRepeat { [JFPlayer shared].repeat = (JFRepeat)(([JFPlayer shared].repeat + 1) % 3); }

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {
    return YES;
}

@end
