#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// Posted when the track, the play/pause state or the artwork changes.
extern NSString *const JFPlayerChanged;

// Plays a list of audio tracks, independently of whatever screen is showing.
@interface JFPlayer : NSObject

@property (nonatomic, readonly) NSDictionary *currentTrack;   // nil when nothing is queued
@property (nonatomic, readonly) UIImage *artwork;
@property (nonatomic, readonly) NSString *errorMessage;

+ (JFPlayer *)shared;

// Both are remembered. Shuffle reorders what is queued, keeping the current track playing.
typedef enum { JFRepeatOff, JFRepeatAll, JFRepeatOne } JFRepeat;
@property (nonatomic) BOOL shuffle;
@property (nonatomic) JFRepeat repeat;

- (void)playTracks:(NSArray *)tracks startingAt:(NSUInteger)index;
- (void)play;
- (void)pause;
- (void)togglePlayPause;
- (void)next;
- (void)previous;
- (void)stop;
- (void)seekTo:(NSTimeInterval)seconds;

- (BOOL)isPlaying;
- (NSTimeInterval)position;
- (NSTimeInterval)duration;

// Lock screen, multitasking bar and headphone buttons.
- (void)handleRemoteControl:(UIEvent *)event;

@end
