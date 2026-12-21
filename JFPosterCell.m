#import "JFPosterCell.h"
#import <QuartzCore/QuartzCore.h>

static const CGFloat kPosterWidth = 130, kPosterHeight = 195;

// The colour behind the posters.
static UIColor *JFDark(void) {
    return [UIColor colorWithWhite:0.063 alpha:1];
}

// Jellyfin's accent blue.
static UIColor *JFBlue(void) {
    return [UIColor colorWithRed:0 green:0.64 blue:0.86 alpha:1];
}

@implementation JFPosterTile {
    UIView *_frame;          // the picture and what is laid over it
    UIImageView *_image;
    UILabel *_title;
    UILabel *_check;
    UILabel *_badge;
    UIView *_track;
    UIView *_fill;
    UILabel *_subtitle;
    CGSize _size;
}

- (UILabel *)labelWithFont:(UIFont *)font {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.font = font;
    label.textColor = [UIColor whiteColor];
    label.backgroundColor = [UIColor clearColor];
    label.textAlignment = (NSTextAlignment)1;  // centred, using the iOS 5 value
    return label;
}

// A round glossy-rimmed marker, like the iOS 5 app badges.
- (UILabel *)markerWithColor:(UIColor *)color {
    UILabel *marker = [self labelWithFont:[UIFont boldSystemFontOfSize:15]];
    marker.layer.backgroundColor = color.CGColor;
    marker.layer.cornerRadius = 13;
    marker.layer.borderWidth = 2;
    marker.layer.borderColor = [UIColor whiteColor].CGColor;
    [self addSubview:marker];
    return marker;
}

- (id)initWithFrame:(CGRect)rect {
    return [self initWithPictureSize:CGSizeMake(kPosterWidth, kPosterHeight)];
}

- (id)initWithPictureSize:(CGSize)size {
    self = [super initWithFrame:CGRectMake(0, 0, size.width, size.height + 42)];
    if (!self) return nil;
    _size = size;

    CGRect picture = CGRectMake(0, 0, size.width, size.height);
    _frame = [[UIView alloc] initWithFrame:picture];
    _frame.userInteractionEnabled = NO;
    [self addSubview:_frame];

    _image = [[UIImageView alloc] initWithFrame:picture];
    _image.contentMode = UIViewContentModeScaleAspectFill;
    _image.clipsToBounds = YES;
    _image.backgroundColor = [UIColor colorWithWhite:0.3 alpha:1];
    [_frame addSubview:_image];

    _track = [[UIView alloc] initWithFrame:CGRectMake(0, size.height - 7, size.width, 7)];
    _track.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    _fill = [[UIView alloc] initWithFrame:CGRectZero];
    _fill.backgroundColor = JFBlue();
    [_track addSubview:_fill];
    [_frame addSubview:_track];

    _title = [self labelWithFont:[UIFont boldSystemFontOfSize:13]];
    _title.frame = CGRectMake(-8, size.height + 8, size.width + 16, 34);
    _title.numberOfLines = 2;
    _title.backgroundColor = JFDark();
    [self addSubview:_title];

    _subtitle = [self labelWithFont:[UIFont systemFontOfSize:12]];
    _subtitle.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    _subtitle.frame = CGRectMake(-8, size.height + 26, size.width + 16, 16);
    _subtitle.hidden = YES;
    _subtitle.backgroundColor = JFDark();
    [self addSubview:_subtitle];

    _check = [self markerWithColor:[UIColor colorWithRed:0.16 green:0.6 blue:0.2 alpha:1]];
    _check.text = @"✓";
    _check.frame = CGRectMake(size.width - 18, -8, 26, 26);
    _badge = [self markerWithColor:[UIColor colorWithRed:0.82 green:0.08 blue:0.08 alpha:1]];
    return self;
}

- (void)setSubtitle:(NSString *)subtitle {
    _subtitle.text = subtitle;
    _subtitle.hidden = !subtitle;
    _title.numberOfLines = subtitle ? 1 : 2;
    _title.frame = CGRectMake(-8, _size.height + 8, _size.width + 16, subtitle ? 17 : 34);
}

- (void)setTitle:(NSString *)title image:(UIImage *)image watched:(BOOL)watched
         percent:(CGFloat)percent badge:(int)badge {
    _title.text = title;
    _image.image = image;
    self.accessibilityLabel = title;
    _check.hidden = !watched || percent > 0;
    _track.hidden = percent <= 0;
    _fill.frame = CGRectMake(0, 0, _size.width * MIN(percent, 100) / 100, 7);
    _badge.hidden = badge <= 0;
    if (badge > 0) {
        _badge.text = [NSString stringWithFormat:@"%d", badge];
        CGFloat w = MAX(26, [_badge.text sizeWithFont:_badge.font].width + 14);
        _badge.frame = CGRectMake(_size.width + 8 - w, -8, w, 26);
    }
}

- (void)setImage:(UIImage *)image {
    _image.image = image;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    _image.alpha = highlighted ? 0.6f : 1;
}

@end

@implementation JFPosterCell {
    CGSize _size;
}

+ (CGFloat)rowHeightForPictureSize:(CGSize)size {
    return size.height + 62;
}

- (id)initWithColumns:(NSUInteger)columns pictureSize:(CGSize)size reuseIdentifier:(NSString *)identifier
               target:(id)target tap:(SEL)tap hold:(SEL)hold {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _size = size;
    // Flattened into one picture, redrawn only when something on the row changes, so that scrolling
    // doesn't composite every poster, label and badge on every frame.
    self.backgroundColor = JFDark();
    self.contentView.backgroundColor = JFDark();
    self.layer.shouldRasterize = YES;
    self.layer.rasterizationScale = [UIScreen mainScreen].scale;
    NSMutableArray *tiles = [NSMutableArray array];
    for (NSUInteger i = 0; i < columns; i++) {
        JFPosterTile *tile = [[JFPosterTile alloc] initWithPictureSize:size];
        [tile addTarget:target action:tap forControlEvents:UIControlEventTouchUpInside];
        [tile addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:target action:hold]];
        [self.contentView addSubview:tile];
        [tiles addObject:tile];
    }
    _tiles = tiles;
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat column = self.contentView.bounds.size.width / [_tiles count];
    NSUInteger i = 0;
    for (JFPosterTile *tile in _tiles) {
        tile.frame = CGRectMake(floorf(column * i++ + (column - _size.width) / 2), 16,
                                _size.width, _size.height + 42);
    }
}

@end

// Lets a sideways drag that starts on a picture still scroll the row.
@interface JFShelfScroller : UIScrollView
@end

@implementation JFShelfScroller
- (BOOL)touchesShouldCancelInContentView:(UIView *)view {
    return YES;
}
@end

static const CGFloat kHeadingHeight = 40, kGap = 20;

@implementation JFShelfCell {
    UILabel *_heading;
    JFShelfScroller *_scroller;
    NSMutableArray *_tiles;
    CGSize _size;
    id __weak _target;
    SEL _tap, _hold;
}

+ (CGFloat)rowHeightForPictureSize:(CGSize)size {
    return kHeadingHeight + size.height + 58;
}

- (id)initWithReuseIdentifier:(NSString *)identifier pictureSize:(CGSize)size
                       target:(id)target tap:(SEL)tap hold:(SEL)hold {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _size = size;
    _target = target;
    _tap = tap;
    _hold = hold;
    _tiles = [NSMutableArray array];

    _heading = [[UILabel alloc] initWithFrame:CGRectZero];
    _heading.font = [UIFont boldSystemFontOfSize:20];
    _heading.textColor = [UIColor whiteColor];
    _heading.backgroundColor = [UIColor clearColor];
    [self.contentView addSubview:_heading];

    _scroller = [[JFShelfScroller alloc] initWithFrame:CGRectZero];
    _scroller.showsHorizontalScrollIndicator = NO;
    _scroller.scrollsToTop = NO;  // so tapping the status bar still scrolls the page
    [self.contentView addSubview:_scroller];
    return self;
}

- (NSArray *)tiles {
    return _tiles;
}

- (NSArray *)tilesWithHeading:(NSString *)heading count:(NSUInteger)count {
    _heading.text = heading;
    while ([_tiles count] < count) {
        JFPosterTile *tile = [[JFPosterTile alloc] initWithPictureSize:_size];
        [tile addTarget:_target action:_tap forControlEvents:UIControlEventTouchUpInside];
        [tile addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:_target action:_hold]];
        [_scroller addSubview:tile];
        [_tiles addObject:tile];
    }
    while ([_tiles count] > count) {
        [[_tiles lastObject] removeFromSuperview];
        [_tiles removeLastObject];
    }
    NSUInteger i = 0;
    for (JFPosterTile *tile in _tiles) {
        tile.frame = CGRectMake(kGap + i++ * (_size.width + kGap), 10, _size.width, _size.height + 42);
    }
    _scroller.contentSize = CGSizeMake(kGap + count * (_size.width + kGap), _size.height + 58);
    return _tiles;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    _heading.frame = CGRectMake(kGap, 12, w - 2 * kGap, 26);
    _scroller.frame = CGRectMake(0, kHeadingHeight, w, _size.height + 58);
}

@end
