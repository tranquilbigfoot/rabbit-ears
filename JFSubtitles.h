#import <Foundation/Foundation.h>

// Text subtitles in SubRip form, drawn by the app because iOS 5's player can't show them.
@interface JFSubtitles : NSObject
- (id)initWithData:(NSData *)data;          // nil if there is nothing to show
- (NSString *)textAtTime:(NSTimeInterval)seconds;   // @"" between lines
@end
