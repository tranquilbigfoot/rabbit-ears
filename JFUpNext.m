#import <UIKit/UIKit.h>
#import "JFUpNext.h"
#import "JFClient.h"
#import "JFDownloads.h"

static const int kSeconds = 10;

// Season and episode as one sortable number.
static long JFOrder(NSDictionary *episode) {
    return [[episode objectForKey:@"ParentIndexNumber"] longValue] * 10000
         + [[episode objectForKey:@"IndexNumber"] longValue];
}

@interface JFUpNext () <UIAlertViewDelegate>
@end

@implementation JFUpNext {
    NSDictionary *_next;
    void (^_play)(NSDictionary *);
    UIAlertView *_alert;
    NSTimer *_timer;
    NSUInteger _generation;
    BOOL _cancelled;
    int _left;
}

// The server's list is already in viewing order.
- (NSDictionary *)nextAfter:(NSDictionary *)episode inList:(NSArray *)list {
    BOOL found = NO;
    BOOL special = [[episode objectForKey:@"ParentIndexNumber"] intValue] == 0;
    for (NSDictionary *other in list) {
        if (found) {
            if ([[other objectForKey:@"LocationType"] isEqual:@"Virtual"]) continue;  // no file
            if (!special && [[other objectForKey:@"ParentIndexNumber"] intValue] == 0) continue;
            return other;
        }
        found = [[other objectForKey:@"Id"] isEqual:[episode objectForKey:@"Id"]];
    }
    return nil;
}

// Without the server: the next one saved on the iPad.
- (NSDictionary *)savedEpisodeAfter:(NSDictionary *)episode {
    NSDictionary *best = nil;
    for (NSDictionary *other in [[JFDownloads shared] items]) {
        if (![[other objectForKey:@"SeriesId"] isEqual:[episode objectForKey:@"SeriesId"]]) continue;
        if (![[JFDownloads shared] isCompleteItemId:[other objectForKey:@"Id"]]) continue;
        if (JFOrder(other) <= JFOrder(episode)) continue;
        if (!best || JFOrder(other) < JFOrder(best)) best = other;
    }
    return best;
}

- (void)offerAfter:(NSDictionary *)episode play:(void (^)(NSDictionary *))play {
    _generation++;
    NSUInteger generation = _generation;
    _cancelled = NO;
    _play = nil;
    _next = nil;
    NSString *series = [episode objectForKey:@"SeriesId"];
    if (![[episode objectForKey:@"Type"] isEqual:@"Episode"] || !series) return;
    _play = [play copy];
    [[JFClient shared] fetchEpisodesForSeries:series completion:^(id items, NSError *error) {
        if (generation != _generation || _cancelled) return;
        _next = error ? [self savedEpisodeAfter:episode] : [self nextAfter:episode inList:items];
        // The video player is still sliding away; an alert during that has caused crashes.
        if (_next && !_cancelled) [self performSelector:@selector(ask) withObject:nil afterDelay:1.0];
    }];
}

- (NSString *)message {
    return [NSString stringWithFormat:@"S%d E%d · %@\nStarting in %d",
            [[_next objectForKey:@"ParentIndexNumber"] intValue], [[_next objectForKey:@"IndexNumber"] intValue],
            [_next objectForKey:@"Name"], _left];
}

- (void)ask {
    if (_cancelled || !_next) return;
    _left = kSeconds;
    _alert = [[UIAlertView alloc] initWithTitle:@"Up Next" message:[self message] delegate:self
                              cancelButtonTitle:@"Cancel" otherButtonTitles:@"Play Now", nil];
    [_alert show];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(tick)
                                            userInfo:nil repeats:YES];
}

- (void)tick {
    if (_cancelled) return;
    if (--_left > 0) {
        _alert.message = [self message];
        return;
    }
    [_alert dismissWithClickedButtonIndex:_alert.cancelButtonIndex animated:YES];  // doesn't call the delegate's click
    [self finish:YES];
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    if (_cancelled || alert != _alert) return;
    [self finish:(index != alert.cancelButtonIndex)];
}

- (void)finish:(BOOL)playIt {
    _generation++;
    NSUInteger generation = _generation;
    _cancelled = YES;
    [_timer invalidate];
    _timer = nil;
    _alert.delegate = nil;
    _alert = nil;
    void (^play)(NSDictionary *) = [_play copy];
    NSDictionary *next = _next;
    _play = nil;
    _next = nil;
    if (!playIt || !play || !next) return;
    // Let the alert go first, but do not play if the offer was cancelled during the delay.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation == _generation) play(next);
    });
}

- (void)cancel {
    _generation++;
    _cancelled = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_timer invalidate];
    _timer = nil;
    _alert.delegate = nil;
    [_alert dismissWithClickedButtonIndex:_alert.cancelButtonIndex animated:NO];
    _alert = nil;
    _play = nil;
    _next = nil;
}

@end
