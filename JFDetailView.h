#import <UIKit/UIKit.h>

// The top of a movie's or show's page: backdrop, poster, facts, buttons, description and cast.
@interface JFDetailView : UIView
@property (nonatomic, readonly) UIButton *playButton;
@property (nonatomic, readonly) UIButton *downloadButton;
@property (nonatomic, readonly) UIButton *watchedButton;
@property (nonatomic, readonly) UIButton *favoriteButton;
@property (nonatomic, readonly) UIButton *playlistButton;
- (void)showItem:(NSDictionary *)item;       // may be called again with fuller details
// Marks the season being shown.
- (void)selectSeason:(NSInteger)index;
// A row of season buttons at the bottom; each sends action with its index as the tag.
- (void)setSeasonTitles:(NSArray *)titles target:(id)target action:(SEL)action;
- (CGFloat)heightAfterLayoutForWidth:(CGFloat)width;
@end
