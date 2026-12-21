#import <UIKit/UIKit.h>

// One picture with its title underneath.
@interface JFPosterTile : UIControl
@property (nonatomic, strong) NSDictionary *item;
@property (nonatomic, copy) NSString *imageKey;   // which cached picture belongs here
- (id)initWithPictureSize:(CGSize)size;
// Without a subtitle the title may run to two lines.
- (void)setSubtitle:(NSString *)subtitle;
// percent is how far through a partly watched item is (0 = not started); badge is how many
// episodes are unwatched (0 = none).
- (void)setTitle:(NSString *)title image:(UIImage *)image watched:(BOOL)watched
         percent:(CGFloat)percent badge:(int)badge;
- (void)setImage:(UIImage *)image;
@end

// A table row holding a line of posters. iOS 5 has no collection view.
@interface JFPosterCell : UITableViewCell
@property (nonatomic, readonly) NSArray *tiles;
- (id)initWithColumns:(NSUInteger)columns pictureSize:(CGSize)size reuseIdentifier:(NSString *)identifier
               target:(id)target tap:(SEL)tap hold:(SEL)hold;
+ (CGFloat)rowHeightForPictureSize:(CGSize)size;
@end

// A home page row: a heading above pictures that scroll sideways.
@interface JFShelfCell : UITableViewCell
- (id)initWithReuseIdentifier:(NSString *)identifier pictureSize:(CGSize)size
                       target:(id)target tap:(SEL)tap hold:(SEL)hold;
+ (CGFloat)rowHeightForPictureSize:(CGSize)size;
// Returns exactly count tiles for the caller to fill in.
- (NSArray *)tilesWithHeading:(NSString *)heading count:(NSUInteger)count;
- (NSArray *)tiles;
@end
