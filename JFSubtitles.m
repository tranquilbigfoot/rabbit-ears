#import "JFSubtitles.h"

@implementation JFSubtitles {
    NSMutableArray *_cues;   // dictionaries of start, end, text; in order of start
}

static double JFSeconds(NSString *stamp) {
    int h = 0, m = 0, s = 0, ms = 0;
    if (sscanf([stamp UTF8String], " %d:%d:%d%*[,.]%d", &h, &m, &s, &ms) < 3) return -1;
    return h * 3600 + m * 60 + s + ms / 1000.0;
}

// Removes <i>-style and {\an8}-style markup.
static NSString *JFPlain(NSString *line) {
    NSRegularExpression *tags = [NSRegularExpression regularExpressionWithPattern:@"<[^>]*>|\\{\\\\[^}]*\\}"
                                                                          options:0 error:NULL];
    return [tags stringByReplacingMatchesInString:line options:0
                                            range:NSMakeRange(0, [line length]) withTemplate:@""];
}

- (id)initWithData:(NSData *)data {
    self = [super init];
    if (!self) return nil;
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    text = [text stringByReplacingOccurrencesOfString:@"\r" withString:@""];
    _cues = [NSMutableArray array];
    for (NSString *block in [text componentsSeparatedByString:@"\n\n"]) {
        NSNumber *start = nil, *end = nil;
        NSMutableArray *lines = [NSMutableArray array];
        for (NSString *line in [block componentsSeparatedByString:@"\n"]) {
            NSRange arrow = [line rangeOfString:@"-->"];
            if (arrow.location != NSNotFound) {
                start = [NSNumber numberWithDouble:JFSeconds([line substringToIndex:arrow.location])];
                end = [NSNumber numberWithDouble:JFSeconds([line substringFromIndex:NSMaxRange(arrow)])];
            } else if (start) {  // anything before the times is just the cue number
                NSString *plain = JFPlain(line);
                if ([plain length]) [lines addObject:plain];
            }
        }
        if (start && [lines count]) {
            [_cues addObject:[NSDictionary dictionaryWithObjectsAndKeys:start, @"start", end, @"end",
                              [lines componentsJoinedByString:@"\n"], @"text", nil]];
        }
    }
    [_cues sortUsingDescriptors:[NSArray arrayWithObject:
        [NSSortDescriptor sortDescriptorWithKey:@"start" ascending:YES]]];
    return [_cues count] ? self : nil;
}

- (NSString *)textAtTime:(NSTimeInterval)seconds {
    // Find the first line starting after now, then look back a few for ones still showing.
    NSUInteger low = 0, high = [_cues count];
    while (low < high) {
        NSUInteger mid = (low + high) / 2;
        if ([[[_cues objectAtIndex:mid] objectForKey:@"start"] doubleValue] <= seconds) low = mid + 1;
        else high = mid;
    }
    NSMutableArray *showing = [NSMutableArray array];
    for (NSUInteger i = low; i > 0 && low - i < 8; i--) {
        NSDictionary *cue = [_cues objectAtIndex:i - 1];
        NSString *text = [cue objectForKey:@"text"];
        if ([[cue objectForKey:@"end"] doubleValue] > seconds && ![showing containsObject:text]) {
            [showing insertObject:text atIndex:0];
        }
    }
    return [showing componentsJoinedByString:@"\n"];
}

@end
