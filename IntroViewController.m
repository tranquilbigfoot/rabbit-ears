#import "IntroViewController.h"
#import "LoginViewController.h"
#import "NowPlayingViewController.h"   // for the walnut

static NSString *const kSeenKey = @"jf_seen_intro";

@implementation IntroViewController {
    UIScrollView *_scroll;
    NSMutableArray *_pages;       // one card view per page
    NSArray *_titles, *_bodies;
    UIImageView *_logo;           // on the first page
    UIPageControl *_dots;
    UIButton *_next, *_skip;
}

+ (BOOL)needed {
    return ![[NSUserDefaults standardUserDefaults] boolForKey:kSeenKey];
}

- (UILabel *)labelWithFont:(UIFont *)font {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.font = font;
    label.textColor = [UIColor whiteColor];
    label.shadowColor = [UIColor colorWithWhite:0 alpha:0.8];
    label.shadowOffset = CGSizeMake(0, -1);
    label.backgroundColor = [UIColor clearColor];
    label.textAlignment = (NSTextAlignment)1;  // centred, using the iOS 5 value
    label.numberOfLines = 0;
    return label;
}

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    b.showsTouchWhenHighlighted = YES;
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    UIImageView *wood = [[UIImageView alloc] initWithImage:JFWood()];
    wood.frame = self.view.bounds;
    wood.contentMode = UIViewContentModeScaleAspectFill;
    wood.clipsToBounds = YES;
    wood.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:wood];

    _titles = [NSArray arrayWithObjects:@"Rabbit Ears", @"Watch", @"Listen", @"Before you start", nil];
    _bodies = [NSArray arrayWithObjects:
        @"Jellyfin on the original iPad.\nA small, native client for your own media server.",
        @"Movies and TV shows, picking up where you left off, with your choice of audio and subtitles. "
        @"Your next episode can start by itself. If your server has Live TV, there are channels and a guide.",
        @"Your music, playing on with the iPad locked, with playlists, shuffle and repeat. "
        @"Save videos and songs to the iPad to enjoy without a connection.",
        @"You'll need the address of your Jellyfin server, such as 192.168.1.10:8096, and to be on the same "
        @"network. The connection is plain HTTP, because iOS 5 can't do modern encryption, so keep it to home. "
        @"You can sign in with your password or with Quick Connect.", nil];

    _scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _scroll.pagingEnabled = YES;
    _scroll.showsHorizontalScrollIndicator = NO;
    _scroll.delegate = self;
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_scroll];

    _pages = [NSMutableArray array];
    for (NSUInteger i = 0; i < [_titles count]; i++) {
        UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
        card.backgroundColor = [UIColor colorWithWhite:0 alpha:0.38];
        card.layer.cornerRadius = 14;
        UILabel *title = [self labelWithFont:[UIFont boldSystemFontOfSize:(i == 0 ? 38 : 32)]];
        title.text = [_titles objectAtIndex:i];
        title.tag = 1;
        UILabel *body = [self labelWithFont:[UIFont systemFontOfSize:20]];
        body.text = [_bodies objectAtIndex:i];
        body.tag = 2;
        [card addSubview:title];
        [card addSubview:body];
        [_scroll addSubview:card];
        [_pages addObject:card];
    }
    _logo = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"Logo.png"]];
    _logo.contentMode = UIViewContentModeScaleAspectFit;
    [[_pages objectAtIndex:0] addSubview:_logo];

    _dots = [[UIPageControl alloc] initWithFrame:CGRectZero];
    _dots.numberOfPages = [_titles count];
    _dots.userInteractionEnabled = NO;
    [self.view addSubview:_dots];

    _next = [self buttonWithTitle:@"Next" action:@selector(next)];
    _next.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1];
    [_next setTitleColor:[UIColor colorWithRed:0.2 green:0.28 blue:0.5 alpha:1] forState:UIControlStateNormal];
    _next.layer.cornerRadius = 10;
    [self.view addSubview:_next];

    _skip = [self buttonWithTitle:@"Skip" action:@selector(finish)];
    _skip.titleLabel.font = [UIFont systemFontOfSize:17];
    [self.view addSubview:_skip];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];
}

- (NSInteger)currentPage {
    CGFloat w = _scroll.bounds.size.width;
    return w > 0 ? MAX(0, MIN((NSInteger)[_pages count] - 1, (NSInteger)floorf(_scroll.contentOffset.x / w + 0.5f))) : 0;
}

// Laid out by hand, as iOS 5 has no Auto Layout. Runs again after a rotation.
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    NSInteger page = _scroll.contentSize.width > 0 ? [self currentPage] : 0;
    CGSize size = self.view.bounds.size;
    _scroll.frame = self.view.bounds;
    _scroll.contentSize = CGSizeMake(size.width * [_pages count], size.height);
    CGFloat cardWidth = MIN(540, size.width - 60), inner = cardWidth - 56;
    for (NSUInteger i = 0; i < [_pages count]; i++) {
        UIView *card = [_pages objectAtIndex:i];
        UILabel *title = (UILabel *)[card viewWithTag:1], *body = (UILabel *)[card viewWithTag:2];
        CGFloat y = 28;
        if (i == 0) {
            _logo.frame = CGRectMake(floorf((cardWidth - 128) / 2), y, 128, 128);
            y += 128 + 14;
        }
        CGSize t = [title.text sizeWithFont:title.font constrainedToSize:CGSizeMake(inner, 200) lineBreakMode:(NSLineBreakMode)0];
        title.frame = CGRectMake(28, y, inner, t.height);
        y += t.height + 14;
        CGSize b = [body.text sizeWithFont:body.font constrainedToSize:CGSizeMake(inner, 600) lineBreakMode:(NSLineBreakMode)0];
        body.frame = CGRectMake(28, y, inner, b.height);
        y += b.height + 30;
        CGFloat top = MAX(30, floorf((size.height - y) / 2) - 40);
        card.frame = CGRectMake(i * size.width + floorf((size.width - cardWidth) / 2), top, cardWidth, y);
    }
    _scroll.contentOffset = CGPointMake(page * size.width, 0);
    _dots.frame = CGRectMake(0, size.height - 130, size.width, 24);
    _next.frame = CGRectMake(floorf((size.width - 240) / 2), size.height - 88, 240, 48);
    _skip.frame = CGRectMake(size.width - 100, 14, 90, 40);
    [self updateControls];
}

- (void)updateControls {
    NSInteger page = [self currentPage];
    _dots.currentPage = page;
    BOOL last = page == (NSInteger)[_pages count] - 1;
    [_next setTitle:(last ? @"Get Started" : @"Next") forState:UIControlStateNormal];
    _skip.hidden = last;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    [self updateControls];
}

- (void)next {
    NSInteger page = [self currentPage];
    if (page >= (NSInteger)[_pages count] - 1) {
        [self finish];
        return;
    }
    [_scroll setContentOffset:CGPointMake((page + 1) * _scroll.bounds.size.width, 0) animated:YES];
}

// Seen once, never again; the sign-in screen takes this one's place.
- (void)finish {
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kSeenKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    UINavigationController *nav = self.navigationController;
    [nav setNavigationBarHidden:NO animated:YES];
    [nav setViewControllers:[NSArray arrayWithObject:[[LoginViewController alloc] init]] animated:YES];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {
    return YES;
}

@end
