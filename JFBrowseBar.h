#import <UIKit/UIKit.h>

// Sort, Genre, Year and Unwatched, above the Movies and TV posters. Keeps the choices and
// calls changed when one is made.
@interface JFBrowseBar : UIView
@property (nonatomic, copy) void (^changed)(void);
@property (nonatomic, readonly) NSString *sortBy;    // for the server
@property (nonatomic, readonly) BOOL descending;
@property (nonatomic, readonly) NSString *genre;     // nil = all
@property (nonatomic, readonly) NSString *year;      // nil = all
@property (nonatomic, readonly) BOOL unwatched;
- (BOOL)isFiltering;
// types is @"Movie", @"Series"...; viewId limits the genre and year lists to one library.
- (void)showTypes:(NSString *)types viewId:(NSString *)viewId;
- (void)setControlHidden:(BOOL)hidden;
- (void)dismiss;
@end
