#import "JFGuideView.h"

static const CGFloat kNamesWidth = 104;
static const CGFloat kRulerHeight = 30;
static const CGFloat kRowHeight = 66;
static const CGFloat kPointsPerMinute = 5;  // half an hour is 150 points

static NSDate *JFGuideDate(id text) {  // "2026-12-22T07:29:58.0000000Z"
    static NSDateFormatter *parse;
    if (!parse) {
        parse = [[NSDateFormatter alloc] init];
        parse.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        parse.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        parse.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss";
    }
    return [text isKindOfClass:[NSString class]] && [text length] >= 19
        ? [parse dateFromString:[text substringToIndex:19]] : nil;
}

static UIColor *JFGuideGrey(CGFloat white) { return [UIColor colorWithWhite:white alpha:1]; }

// One programme, drawn in a single flat layer: a view per label and a rounded mask per block made
// scrolling stutter on the iPad 1.
@interface JFGuideBlock : UIControl
@property (nonatomic, copy) NSString *time, *title;
@property (nonatomic) double progress;  // 0...1 while it is on now, otherwise -1
@property (nonatomic, copy) NSString *artId;   // the programme whose picture goes behind the text, if it has one
@property (nonatomic, strong) UIImage *art;
@property (nonatomic) BOOL artRequested;
@end

@implementation JFGuideBlock

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.opaque = YES;
    self.backgroundColor = JFGuideGrey(0.05);  // shows in the corners and the gaps
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGRect box = self.bounds;
    CGContextRef c = UIGraphicsGetCurrentContext();
    [JFGuideGrey(0.05) setFill];
    CGContextFillRect(c, box);
    UIBezierPath *shape = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:4];
    [shape addClip];
    UIColor *fill = self.progress >= 0 ? [UIColor colorWithRed:0.12 green:0.3 blue:0.55 alpha:1] : JFGuideGrey(0.2);
    if (self.highlighted) fill = [UIColor colorWithWhite:0.45 alpha:1];
    [fill setFill];
    CGContextFillRect(c, box);
    CGFloat w = box.size.width;
    if (self.art && self.art.size.width > 0 && self.art.size.height > 0) {
        // The picture fills the block, dimmed so the lettering stays easy to read.
        CGFloat scale = MAX(w / self.art.size.width, box.size.height / self.art.size.height);
        CGSize drawn = CGSizeMake(self.art.size.width * scale, self.art.size.height * scale);
        [self.art drawInRect:CGRectMake((w - drawn.width) / 2, (box.size.height - drawn.height) / 2,
                                        drawn.width, drawn.height)];
        [(self.progress >= 0 ? [UIColor colorWithRed:0.05 green:0.15 blue:0.35 alpha:0.55]
                             : [UIColor colorWithWhite:0 alpha:0.58]) setFill];
        CGContextFillRect(c, box);
        if (self.highlighted) {
            [[UIColor colorWithWhite:1 alpha:0.25] setFill];
            CGContextFillRect(c, box);
        }
    }
    [JFGuideGrey(0.7) set];
    [self.time drawInRect:CGRectMake(8, 6, w - 12, 15) withFont:[UIFont systemFontOfSize:11]
            lineBreakMode:(NSLineBreakMode)4];
    [[UIColor whiteColor] set];
    [self.title drawInRect:CGRectMake(8, 22, w - 12, 34) withFont:[UIFont boldSystemFontOfSize:13]
             lineBreakMode:(NSLineBreakMode)4];
    if (self.progress >= 0) {
        [[UIColor colorWithWhite:1 alpha:0.2] setFill];
        CGContextFillRect(c, CGRectMake(0, box.size.height - 4, w, 4));
        [[UIColor colorWithWhite:1 alpha:0.9] setFill];
        CGContextFillRect(c, CGRectMake(0, box.size.height - 4, w * self.progress, 4));
    }
}

@end

@implementation JFGuideView {
    UIScrollView *_scroll;
    UIView *_content;    // the blocks, grid lines and the line for now
    UIView *_names;      // channel names, kept at the left edge
    UIView *_ruler;      // times, kept at the top
    UIView *_corner;
    NSMutableArray *_channels, *_programs;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = JFGuideGrey(0.05);
    _scroll = [[UIScrollView alloc] initWithFrame:self.bounds];
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _scroll.backgroundColor = JFGuideGrey(0.05);
    _scroll.delegate = self;
    _scroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    _scroll.directionalLockEnabled = NO;
    [self addSubview:_scroll];
    _content = [[UIView alloc] initWithFrame:CGRectZero];
    _names = [[UIView alloc] initWithFrame:CGRectZero];
    _names.backgroundColor = JFGuideGrey(0.1);
    _ruler = [[UIView alloc] initWithFrame:CGRectZero];
    _ruler.backgroundColor = JFGuideGrey(0.1);
    _corner = [[UIView alloc] initWithFrame:CGRectZero];
    _corner.backgroundColor = JFGuideGrey(0.1);
    for (UIView *v in [NSArray arrayWithObjects:_content, _names, _ruler, _corner, nil]) [_scroll addSubview:v];
    return self;
}

- (UILabel *)labelAt:(CGRect)frame size:(CGFloat)size bold:(BOOL)bold white:(CGFloat)white {
    UILabel *l = [[UILabel alloc] initWithFrame:frame];
    l.backgroundColor = [UIColor clearColor];
    l.font = bold ? [UIFont boldSystemFontOfSize:size] : [UIFont systemFontOfSize:size];
    l.textColor = [UIColor colorWithWhite:white alpha:1];
    return l;
}

- (void)showRows:(NSArray *)rows {
    CGPoint keep = _scroll.contentOffset;  // a refresh shouldn't send you back to the start
    for (UIView *v in [_content.subviews copy]) [v removeFromSuperview];
    for (UIView *v in [_names.subviews copy]) [v removeFromSuperview];
    for (UIView *v in [_ruler.subviews copy]) [v removeFromSuperview];
    _channels = [NSMutableArray array];
    _programs = [NSMutableArray array];

    NSDate *now = [NSDate date];
    NSTimeInterval start = floor([now timeIntervalSince1970] / 1800) * 1800;
    NSTimeInterval end = start + 2 * 3600;
    for (NSDictionary *row in rows) {
        NSDate *to = JFGuideDate([row objectForKey:@"EndDate"]);
        if (to && [to timeIntervalSince1970] > end) end = MIN([to timeIntervalSince1970], start + 13 * 3600);
    }
    end = ceil(end / 1800) * 1800;
    CGFloat span = (end - start) / 60 * kPointsPerMinute;
    int channelCount = 0;
    for (NSDictionary *row in rows) if ([row objectForKey:@"JFGuideHeader"]) channelCount++;
    CGFloat width = kNamesWidth + span, height = kRulerHeight + channelCount * kRowHeight;

    NSDateFormatter *clock = [[NSDateFormatter alloc] init];
    clock.timeStyle = NSDateFormatterShortStyle;
    clock.dateStyle = NSDateFormatterNoStyle;

    // Half-hour lines and the times above them.
    for (NSTimeInterval t = start; t < end; t += 1800) {
        CGFloat x = kNamesWidth + (t - start) / 60 * kPointsPerMinute;
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(x, kRulerHeight, 1, height - kRulerHeight)];
        line.backgroundColor = JFGuideGrey(0.14);
        [_content addSubview:line];
        UILabel *time = [self labelAt:CGRectMake(x + 5, 6, 140, 18) size:13 bold:YES white:0.85];
        time.text = [clock stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
        [_ruler addSubview:time];
        UIView *tick = [[UIView alloc] initWithFrame:CGRectMake(x, 14, 1, 16)];
        tick.backgroundColor = JFGuideGrey(0.4);
        [_ruler addSubview:tick];
    }

    int index = -1;
    NSDictionary *channel = nil;
    for (NSDictionary *row in rows) {
        if ([row objectForKey:@"JFGuideHeader"]) {
            index++;
            channel = row;
            [_channels addObject:row];
            CGFloat y = kRulerHeight + index * kRowHeight;
            UIButton *name = [UIButton buttonWithType:UIButtonTypeCustom];
            name.frame = CGRectMake(0, y, kNamesWidth, kRowHeight);
            name.tag = index;
            name.titleLabel.numberOfLines = 2;
            name.titleLabel.textAlignment = (NSTextAlignment)1;
            name.titleLabel.font = [UIFont boldSystemFontOfSize:14];
            name.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 6);
            id number = [row objectForKey:@"Number"];
            NSString *title = [row objectForKey:@"Name"];
            if ([number isKindOfClass:[NSString class]] && [number length]) {
                title = [NSString stringWithFormat:@"%@\n%@", number, title];
            }
            [name setTitle:title forState:UIControlStateNormal];
            [name addTarget:self action:@selector(channelTapped:) forControlEvents:UIControlEventTouchUpInside];
            [_names addSubview:name];
            UIView *rule = [[UIView alloc] initWithFrame:CGRectMake(0, y + kRowHeight - 1, kNamesWidth, 1)];
            rule.backgroundColor = JFGuideGrey(0.05);
            [_names addSubview:rule];
            continue;
        }
        if (!channel) continue;
        NSDate *from = JFGuideDate([row objectForKey:@"StartDate"]);
        NSDate *to = JFGuideDate([row objectForKey:@"EndDate"]);
        if (!from || !to) continue;
        NSTimeInterval a = MAX([from timeIntervalSince1970], start), b = MIN([to timeIntervalSince1970], end);
        if (b <= a) continue;
        CGFloat x = kNamesWidth + (a - start) / 60 * kPointsPerMinute;
        CGFloat w = (b - a) / 60 * kPointsPerMinute - 3;
        if (w < 6) continue;
        CGRect frame = CGRectMake(x, kRulerHeight + index * kRowHeight + 3, w, kRowHeight - 6);
        BOOL onNow = [from compare:now] != NSOrderedDescending && [to compare:now] == NSOrderedDescending;

        double done = [now timeIntervalSinceDate:from] / MAX(1, [to timeIntervalSinceDate:from]);
        JFGuideBlock *block = [[JFGuideBlock alloc] initWithFrame:frame];
        block.tag = [_programs count];
        block.time = [clock stringFromDate:from];
        block.title = [row objectForKey:@"Name"];
        block.progress = onNow ? MIN(1, MAX(0, done)) : -1;
        if ([[row objectForKey:@"ImageTags"] objectForKey:@"Primary"]) block.artId = [row objectForKey:@"Id"];
        [block addTarget:self action:@selector(programTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_programs addObject:row];
        [_content addSubview:block];
    }

    // The line for now.
    CGFloat nowX = kNamesWidth + ([now timeIntervalSince1970] - start) / 60 * kPointsPerMinute;
    UIView *marker = [[UIView alloc] initWithFrame:CGRectMake(nowX - 1, kRulerHeight, 2, height - kRulerHeight)];
    marker.backgroundColor = [UIColor colorWithRed:0.95 green:0.25 blue:0.25 alpha:1];
    marker.userInteractionEnabled = NO;
    [_content addSubview:marker];

    _content.frame = CGRectMake(0, 0, width, height);
    for (UIView *v in [NSArray arrayWithObjects:_names, _ruler, _corner, nil]) [_scroll bringSubviewToFront:v];
    _scroll.contentSize = CGSizeMake(width + 10, height + 10);
    CGSize room = _scroll.bounds.size;
    keep.x = MAX(0, MIN(keep.x, _scroll.contentSize.width - room.width));
    keep.y = MAX(0, MIN(keep.y, _scroll.contentSize.height - room.height));
    _scroll.contentOffset = keep;
    [self scrollViewDidScroll:_scroll];
    [self loadVisibleArt];
}

// Only the blocks on screen (and just off it) ask for their pictures.
- (void)loadVisibleArt {
    if (!self.loadArt) return;
    CGRect o = CGRectMake(_scroll.contentOffset.x - 300, _scroll.contentOffset.y - 100,
                          _scroll.bounds.size.width + 600, _scroll.bounds.size.height + 200);
    for (UIView *v in _content.subviews) {
        if (![v isKindOfClass:[JFGuideBlock class]]) continue;
        JFGuideBlock *block = (JFGuideBlock *)v;
        if (block.artRequested || !block.artId || !CGRectIntersectsRect(block.frame, o)) continue;
        block.artRequested = YES;
        JFGuideBlock *__weak weak = block;
        self.loadArt(block.artId, ^(UIImage *image) {
            if (!image || !weak) return;
            weak.art = image;
            [weak setNeedsDisplay];
        });
    }
}

// The names and times stay put while the programmes move under them.
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    CGPoint o = scrollView.contentOffset;
    CGFloat width = MAX(scrollView.contentSize.width, scrollView.bounds.size.width);
    _ruler.frame = CGRectMake(0, o.y, width, kRulerHeight);
    _names.frame = CGRectMake(o.x, 0, kNamesWidth, scrollView.contentSize.height);
    _corner.frame = CGRectMake(o.x, o.y, kNamesWidth, kRulerHeight);
    if (_programs) [self loadVisibleArt];
}

- (void)channelTapped:(UIButton *)b {
    if (self.watch && b.tag < (NSInteger)[_channels count]) self.watch([_channels objectAtIndex:b.tag]);
}

- (void)programTapped:(UIButton *)b {
    if (b.tag >= (NSInteger)[_programs count]) return;
    NSDictionary *program = [_programs objectAtIndex:b.tag];
    NSDate *from = JFGuideDate([program objectForKey:@"StartDate"]);
    NSDate *to = JFGuideDate([program objectForKey:@"EndDate"]);
    NSDate *now = [NSDate date];
    BOOL onNow = from && to && [from compare:now] != NSOrderedDescending && [to compare:now] == NSOrderedDescending;
    if (onNow && self.watch) self.watch([program objectForKey:@"JFChannel"]);
    else if (self.showProgram) self.showProgram(program);
}

@end
