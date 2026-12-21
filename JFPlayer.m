#import "JFPlayer.h"
#import "JFClient.h"
#import "JFDownloads.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>

NSString *const JFPlayerChanged = @"JFPlayerChanged";

@implementation JFPlayer {
    AVPlayer *_player;
    NSArray *_tracks;       // in playing order
    NSArray *_inOrder;      // as they were queued
    NSUInteger _index;
    NSTimer *_timer;
    UIBackgroundTaskIdentifier _task;
}

+ (JFPlayer *)shared {
    static JFPlayer *player = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ player = [[JFPlayer alloc] init]; });
    return player;
}

- (id)init {
    self = [super init];
    if (self) {
        _task = UIBackgroundTaskInvalid;
        _shuffle = [[NSUserDefaults standardUserDefaults] boolForKey:@"jf_shuffle"];
        _repeat = (JFRepeat)[[NSUserDefaults standardUserDefaults] integerForKey:@"jf_repeat"];
    }
    return self;
}

- (NSDictionary *)currentTrack {
    return _index < [_tracks count] ? [_tracks objectAtIndex:_index] : nil;
}

- (void)playTracks:(NSArray *)tracks startingAt:(NSUInteger)index {
    _inOrder = [tracks copy];
    _tracks = _inOrder;
    if (_shuffle && index < [tracks count]) {
        _tracks = [self shuffled:_inOrder startingWith:index];
        index = 0;
    }
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback error:NULL];
    [session setActive:YES error:NULL];
    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
    [self loadTrack:index];
}

// The chosen track, then all the others in random order.
- (NSArray *)shuffled:(NSArray *)tracks startingWith:(NSUInteger)first {
    NSMutableArray *rest = [tracks mutableCopy];
    [rest removeObjectAtIndex:first];
    for (NSUInteger i = [rest count]; i > 1; i--) {
        [rest exchangeObjectAtIndex:i - 1 withObjectAtIndex:arc4random_uniform((uint32_t)i)];
    }
    [rest insertObject:[tracks objectAtIndex:first] atIndex:0];
    return rest;
}

- (void)setShuffle:(BOOL)shuffle {
    _shuffle = shuffle;
    [[NSUserDefaults standardUserDefaults] setBool:shuffle forKey:@"jf_shuffle"];
    NSDictionary *current = self.currentTrack;
    if (!current) return;
    if (shuffle) {
        _tracks = [self shuffled:_inOrder startingWith:[_inOrder indexOfObjectIdenticalTo:current]];
        _index = 0;
    } else {
        _tracks = _inOrder;
        _index = [_inOrder indexOfObjectIdenticalTo:current];
    }
    [self changed];
}

- (void)setRepeat:(JFRepeat)repeat {
    _repeat = repeat;
    [[NSUserDefaults standardUserDefaults] setInteger:repeat forKey:@"jf_repeat"];
    [self changed];
}

- (void)releasePlayer {
    if (_player.currentItem) {
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                        name:AVPlayerItemDidPlayToEndTimeNotification
                                                      object:_player.currentItem];
    }
    [_player pause];
    _player = nil;
    [_timer invalidate];
    _timer = nil;
}

- (void)endBackgroundTask {
    if (_task != UIBackgroundTaskInvalid) {
        [[UIApplication sharedApplication] endBackgroundTask:_task];
        _task = UIBackgroundTaskInvalid;
    }
}

- (void)loadTrack:(NSUInteger)index {
    // Keeps the app alive in the background during the silent gap between tracks.
    [self endBackgroundTask];
    _task = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
        [self endBackgroundTask];
    }];

    [self releasePlayer];
    _index = index;
    _errorMessage = nil;
    _artwork = nil;

    NSDictionary *track = self.currentTrack;
    NSString *trackId = [track objectForKey:@"Id"];
    NSURL *url = [[JFDownloads shared] playbackURLForItemId:trackId];  // the saved copy, if any
    if (!url) url = [[JFClient shared] audioURLForTrack:track];
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(trackEnded:)
                                                 name:AVPlayerItemDidPlayToEndTimeNotification
                                               object:item];
    _player = [AVPlayer playerWithPlayerItem:item];
    [_player play];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self
                                            selector:@selector(tick) userInfo:nil repeats:YES];
    [self changed];

    _artwork = [[JFDownloads shared] artworkForItemId:trackId];
    if (_artwork) {
        [self changed];
        return;
    }
    NSString *imageId = [track objectForKey:@"AlbumId"];
    if (![imageId isKindOfClass:[NSString class]]) imageId = [track objectForKey:@"Id"];
    [[JFClient shared] loadImageForItemId:imageId size:500 completion:^(UIImage *image) {
        if (image && self.currentTrack == track) {
            _artwork = image;
            [self changed];
        }
    }];
}

- (void)tick {
    if (_player.currentItem.status == AVPlayerItemStatusFailed) {
        NSString *reason = [_player.currentItem.error localizedDescription];
        _errorMessage = reason ? reason : @"This track couldn't be played.";
        [_timer invalidate];
        _timer = nil;
        [self endBackgroundTask];
        [self changed];
    } else if ([self position] > 0) {
        [self endBackgroundTask];
    }
}

- (void)trackEnded:(NSNotification *)n {
    if (_repeat == JFRepeatOne) {
        [self seekTo:0];
        [self play];
    } else if (_index + 1 < [_tracks count]) {
        [self loadTrack:_index + 1];
    } else if (_repeat == JFRepeatAll && [_tracks count] > 1) {
        [self loadTrack:0];
    } else if (_repeat == JFRepeatAll) {
        [self seekTo:0];
        [self play];
    } else {
        [_player pause];
        [self seekTo:0];
    }
}

- (BOOL)isPlaying {
    return _player.rate > 0;
}

- (NSTimeInterval)position {
    NSTimeInterval t = CMTimeGetSeconds([_player currentTime]);
    return t > 0 ? t : 0;  // also turns NaN into 0
}

// From the library metadata, which is known before the stream has loaded.
- (NSTimeInterval)duration {
    return [[self.currentTrack objectForKey:@"RunTimeTicks"] longLongValue] / 10000000.0;
}

- (void)play {
    [_player play];
    [self changed];
}

- (void)pause {
    [_player pause];
    [self changed];
}

- (void)togglePlayPause {
    if ([self isPlaying]) [self pause];
    else [self play];
}

- (void)next {
    if (_index + 1 < [_tracks count]) [self loadTrack:_index + 1];
    else if (_repeat == JFRepeatAll && [_tracks count]) [self loadTrack:0];
}

// Restarts the track, or goes back one if it has only just begun.
- (void)previous {
    BOOL justBegun = [self position] < 3;
    if (justBegun && _index > 0) [self loadTrack:_index - 1];
    else if (justBegun && _repeat == JFRepeatAll && [_tracks count] > 1) [self loadTrack:[_tracks count] - 1];
    else [self seekTo:0];
}

- (void)seekTo:(NSTimeInterval)seconds {
    [_player seekToTime:CMTimeMakeWithSeconds(seconds, 600)];
    [self updateNowPlayingAt:seconds];
}

- (void)stop {
    if (!_tracks) return;
    [self releasePlayer];
    [self endBackgroundTask];
    _tracks = nil;
    _inOrder = nil;
    _artwork = nil;
    [[MPNowPlayingInfoCenter defaultCenter] setNowPlayingInfo:nil];
    [[UIApplication sharedApplication] endReceivingRemoteControlEvents];
    [[NSNotificationCenter defaultCenter] postNotificationName:JFPlayerChanged object:self];
}

- (void)changed {
    [self updateNowPlayingAt:[self position]];
    [[NSNotificationCenter defaultCenter] postNotificationName:JFPlayerChanged object:self];
}

- (void)updateNowPlayingAt:(NSTimeInterval)position {
    NSDictionary *track = self.currentTrack;
    if (!track) return;
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    id name = [track objectForKey:@"Name"];
    id artist = [track objectForKey:@"AlbumArtist"];
    id album = [track objectForKey:@"Album"];
    if ([name isKindOfClass:[NSString class]]) [info setObject:name forKey:MPMediaItemPropertyTitle];
    if ([artist isKindOfClass:[NSString class]]) [info setObject:artist forKey:MPMediaItemPropertyArtist];
    if ([album isKindOfClass:[NSString class]]) [info setObject:album forKey:MPMediaItemPropertyAlbumTitle];
    [info setObject:[NSNumber numberWithDouble:[self duration]] forKey:MPMediaItemPropertyPlaybackDuration];
    [info setObject:[NSNumber numberWithDouble:position] forKey:MPNowPlayingInfoPropertyElapsedPlaybackTime];
    [info setObject:[NSNumber numberWithDouble:([self isPlaying] ? 1.0 : 0.0)]
             forKey:MPNowPlayingInfoPropertyPlaybackRate];
    if (_artwork) {
        [info setObject:[[MPMediaItemArtwork alloc] initWithImage:_artwork] forKey:MPMediaItemPropertyArtwork];
    }
    [[MPNowPlayingInfoCenter defaultCenter] setNowPlayingInfo:info];
}

- (void)handleRemoteControl:(UIEvent *)event {
    switch (event.subtype) {
        case UIEventSubtypeRemoteControlTogglePlayPause: [self togglePlayPause]; break;
        case UIEventSubtypeRemoteControlPlay:            [self play]; break;
        case UIEventSubtypeRemoteControlPause:
        case UIEventSubtypeRemoteControlStop:            [self pause]; break;
        case UIEventSubtypeRemoteControlNextTrack:       [self next]; break;
        case UIEventSubtypeRemoteControlPreviousTrack:   [self previous]; break;
        default: break;
    }
}

@end
