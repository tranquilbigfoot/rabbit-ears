#import "JFDownloads.h"
#import "JFClient.h"
#import "JFLocalServer.h"
#import "JFPrefs.h"

NSString *const JFDownloadsChanged = @"JFDownloadsChanged";

static const unsigned long long kKeepFree = 300ULL * 1024 * 1024;

// Each record is a mutable dictionary: item, state (queued / done / failed / deleting), done, total,
// file, size, error, dirty.
@implementation JFDownloads {
    NSMutableArray *_records;
    NSString *_folder;
    NSMutableDictionary *_active;   // the record being downloaded
    UIBackgroundTaskIdentifier _task;
}

+ (JFDownloads *)shared {
    static JFDownloads *downloads = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ downloads = [[JFDownloads alloc] init]; });
    return downloads;
}

- (id)init {
    self = [super init];
    if (!self) return nil;
    _task = UIBackgroundTaskInvalid;
    NSString *documents = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)
                           objectAtIndex:0];
    _folder = [documents stringByAppendingPathComponent:@"JellyOld"];
    [[NSFileManager defaultManager] createDirectoryAtPath:_folder withIntermediateDirectories:YES
                                               attributes:nil error:NULL];
    NSData *data = [NSData dataWithContentsOfFile:[self indexPath]];
    // Copied into a new array: iOS 5 returns an immutable one for "[]" despite MutableContainers.
    _records = [NSMutableArray array];
    if (data) {
        NSArray *saved = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers
                                                           error:NULL];
        if (saved) [_records addObjectsFromArray:saved];
    }

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(enteredBackground)
                   name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(start)
                   name:UIApplicationDidBecomeActiveNotification object:nil];

    for (NSMutableDictionary *record in [_records copy]) {
        if ([[record objectForKey:@"state"] isEqual:@"deleting"]) {
            [self deleteFilesFor:record];  // the app was closed before it finished
        } else if (![record objectForKey:@"size"]) {
            [self measure:record];
        }
    }
    return self;
}

- (NSString *)indexPath {
    return [_folder stringByAppendingPathComponent:@"index.json"];
}

- (NSString *)folderForId:(NSString *)itemId {
    return [_folder stringByAppendingPathComponent:itemId];
}

- (void)save {
    NSData *data = [NSJSONSerialization dataWithJSONObject:_records options:0 error:NULL];
    [data writeToFile:[self indexPath] atomically:YES];
    [[NSNotificationCenter defaultCenter] postNotificationName:JFDownloadsChanged object:self];
}

- (NSMutableDictionary *)recordForId:(NSString *)itemId {
    for (NSMutableDictionary *record in _records) {
        if ([[[record objectForKey:@"item"] objectForKey:@"Id"] isEqual:itemId]) return record;
    }
    return nil;
}

#pragma mark - The list

- (NSArray *)items {
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *record in _records) [items addObject:[record objectForKey:@"item"]];
    return items;
}

- (BOOL)hasItemId:(NSString *)itemId {
    return [self recordForId:itemId] != nil;
}

- (BOOL)isCompleteItemId:(NSString *)itemId {
    return [[[self recordForId:itemId] objectForKey:@"state"] isEqual:@"done"];
}

- (BOOL)isDeletingItemId:(NSString *)itemId {
    return [[[self recordForId:itemId] objectForKey:@"state"] isEqual:@"deleting"];
}

- (unsigned long long)sizeForItemId:(NSString *)itemId {
    return [[[self recordForId:itemId] objectForKey:@"size"] unsignedLongLongValue];
}

- (unsigned long long)totalSize {
    unsigned long long total = 0;
    for (NSDictionary *record in _records) total += [[record objectForKey:@"size"] unsignedLongLongValue];
    return total;
}

- (unsigned long long)volumeAttribute:(NSString *)key {
    return [[[[NSFileManager defaultManager] attributesOfFileSystemForPath:_folder error:NULL]
             objectForKey:key] unsignedLongLongValue];
}

- (unsigned long long)freeSpace { return [self volumeAttribute:NSFileSystemFreeSize]; }
- (unsigned long long)capacity  { return [self volumeAttribute:NSFileSystemSize]; }

// Adds up a download's files, away from the main thread: a film has thousands.
- (void)measure:(NSMutableDictionary *)record {
    NSString *folder = [self folderForId:[[record objectForKey:@"item"] objectForKey:@"Id"]];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        NSFileManager *files = [[NSFileManager alloc] init];
        unsigned long long size = 0;
        for (NSString *name in [files contentsOfDirectoryAtPath:folder error:NULL]) {
            size += [[files attributesOfItemAtPath:[folder stringByAppendingPathComponent:name] error:NULL]
                     fileSize];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [record setObject:[NSNumber numberWithUnsignedLongLong:size] forKey:@"size"];
            [self save];
        });
    });
}

- (NSString *)statusForItemId:(NSString *)itemId {
    NSDictionary *record = [self recordForId:itemId];
    NSString *state = [record objectForKey:@"state"];
    if (!record || [state isEqual:@"done"]) return nil;
    if ([state isEqual:@"deleting"]) return @"Deleting…";
    if ([state isEqual:@"failed"]) {
        return [NSString stringWithFormat:@"Failed: %@ Tap to retry.", [record objectForKey:@"error"]];
    }
    if (record != _active) return @"Waiting";
    int total = [[record objectForKey:@"total"] intValue];
    if (total <= 1) return @"Downloading…";
    return [NSString stringWithFormat:@"Downloading %d%%", [[record objectForKey:@"done"] intValue] * 100 / total];
}

- (UIImage *)artworkForItemId:(NSString *)itemId {
    return [UIImage imageWithContentsOfFile:[[self folderForId:itemId] stringByAppendingPathComponent:@"art.jpg"]];
}

- (void)addItem:(NSDictionary *)item {
    NSString *itemId = [item objectForKey:@"Id"];
    if (![itemId length] || [self recordForId:itemId]) return;
    NSMutableDictionary *saved = [item mutableCopy];
    [saved setObject:[NSNumber numberWithInteger:
                      [JFPrefs integerFor:JFDownloadQualityKey fallback:JFDefaultQuality]] forKey:@"JFQuality"];
    NSString *rateKey = [[item objectForKey:@"Type"] isEqual:@"Audio"] ? JFMusicRateKey : JFVideoAudioRateKey;
    [saved setObject:[NSNumber numberWithInteger:[JFPrefs integerFor:rateKey fallback:JFDefaultAudioRate]]
              forKey:@"JFAudioRate"];
    [_records addObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:
                         saved, @"item", @"queued", @"state", nil]];
    [[NSFileManager defaultManager] createDirectoryAtPath:[self folderForId:itemId]
                              withIntermediateDirectories:YES attributes:nil error:NULL];
    [self save];
    [self saveArtworkFor:item];
    [self start];
}

// A copy of the cover, so the list and player have it offline.
- (void)saveArtworkFor:(NSDictionary *)item {
    NSString *itemId = [item objectForKey:@"Id"];
    id imageId = [item objectForKey:@"SeriesId"];
    if (![imageId isKindOfClass:[NSString class]]) imageId = [item objectForKey:@"AlbumId"];
    if (![imageId isKindOfClass:[NSString class]]) imageId = itemId;
    [[JFClient shared] loadImageForItemId:imageId size:500 completion:^(UIImage *image) {
        if (!image || ![self recordForId:itemId]) return;
        [UIImageJPEGRepresentation(image, 0.85)
            writeToFile:[[self folderForId:itemId] stringByAppendingPathComponent:@"art.jpg"] atomically:YES];
        [[NSNotificationCenter defaultCenter] postNotificationName:JFDownloadsChanged object:self];
    }];
}

// The entry stays, marked, until its files are gone.
- (void)removeItemId:(NSString *)itemId {
    NSMutableDictionary *record = [self recordForId:itemId];
    if (!record || [self isDeletingItemId:itemId]) return;
    [record setObject:@"deleting" forKey:@"state"];
    if (record == _active) _active = nil;  // its next reply is ignored
    [self save];
    [self deleteFilesFor:record];
    [self start];
}

- (void)deleteFilesFor:(NSMutableDictionary *)record {
    NSString *folder = [self folderForId:[[record objectForKey:@"item"] objectForKey:@"Id"]];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [[[NSFileManager alloc] init] removeItemAtPath:folder error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_records removeObjectIdenticalTo:record];
            [self save];
        });
    });
}

- (void)retryItemId:(NSString *)itemId {
    if ([self isDeletingItemId:itemId]) return;
    [[self recordForId:itemId] setObject:@"queued" forKey:@"state"];
    [self save];
    [self start];
}

#pragma mark - Downloading

- (void)start {
    if (_active || ![[JFClient shared] isLoggedIn]) return;
    for (NSMutableDictionary *record in _records) {
        if ([[record objectForKey:@"state"] isEqual:@"queued"]) {
            _active = record;
            break;
        }
    }
    // Keep the screen awake while there is work: a locked iPad suspends the app.
    [UIApplication sharedApplication].idleTimerDisabled = (_active != nil);
    if (!_active) {
        [self endBackgroundTask];
        return;
    }

    NSDictionary *item = [_active objectForKey:@"item"];
    // A chosen text subtitle is saved first, so the download is complete with it.
    NSURL *subtitle = [[JFClient shared] subtitleURLForItem:item];
    if (subtitle && ![self subtitleDataForItemId:[item objectForKey:@"Id"]]) {
        NSMutableDictionary *wanting = _active;
        [self get:subtitle record:wanting then:^(NSData *data) {
            if (![self write:data name:@"subtitles.srt" record:wanting]) return;
            _active = nil;
            [self start];  // picks the same record up again, now for the video
        }];
        return;
    }
    NSString *type = [item objectForKey:@"Type"];
    if (![item objectForKey:@"JFQuality"]) {  // saved before there was a choice
        NSMutableDictionary *older = [item mutableCopy];
        [older setObject:[NSNumber numberWithInt:JFDefaultQuality] forKey:@"JFQuality"];
        if (![older objectForKey:@"JFAudioRate"]) {
            [older setObject:[NSNumber numberWithInt:JFDefaultAudioRate] forKey:@"JFAudioRate"];
        }
        item = older;
    }
    JFClient *client = [JFClient shared];
    NSURL *url = [type isEqual:@"Audio"]
        ? [client audioURLForTrack:item]
        : [client streamURLForItem:item playSessionId:
           [NSString stringWithFormat:@"jellyolddl%lld", (long long)([[NSDate date] timeIntervalSince1970] * 1000)]];
    // Its own device id, so that watching something doesn't cancel the server's work on this.
    url = [NSURL URLWithString:[[url absoluteString]
           stringByReplacingOccurrencesOfString:@"DeviceId=jellyold-ipad1" withString:@"DeviceId=jellyold-ipad1-dl"]];

    NSMutableDictionary *record = _active;
    if ([[url path] hasSuffix:@".m3u8"]) {
        [self fetchPlaylist:url record:record];
    } else {
        // The original file (music the iPad can play as it is).
        NSString *name = [@"media." stringByAppendingString:[[url path] pathExtension]];
        [self get:url record:record then:^(NSData *data) {
            if (![self write:data name:name record:record]) return;
            [record setObject:name forKey:@"file"];
            [self finish:record];
        }];
    }
    [self save];
}

// Runs one request, and drops the reply if the download was removed meanwhile.
- (void)get:(NSURL *)url record:(NSMutableDictionary *)record then:(void (^)(NSData *data))then {
    NSURLRequest *request = [NSURLRequest requestWithURL:url
                                             cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                         timeoutInterval:90];
    [NSURLConnection sendAsynchronousRequest:request queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        if (record != _active) return;
        NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? [(NSHTTPURLResponse *)response statusCode] : 0;
        // The network dropping or the iPad sleeping isn't a failure: try again shortly.
        // (iOS 5 reports a refused sign-in as an error too; that one is permanent.)
        if (error && [error code] != NSURLErrorUserCancelledAuthentication) {
            _active = nil;
            [UIApplication sharedApplication].idleTimerDisabled = NO;
            [self save];
            [self performSelector:@selector(start) withObject:nil afterDelay:15];
            return;
        }
        if (error || code != 200 || ![data length]) {
            [self fail:record message:(error ? @"The server rejected the sign-in."
                : [NSString stringWithFormat:@"Server returned HTTP %d.", (int)code])];
            return;
        }
        then(data);
    }];
}

- (NSArray *)linesIn:(NSData *)data {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
}

// The master playlist names one other playlist, which lists the segments.
- (void)fetchPlaylist:(NSURL *)master record:(NSMutableDictionary *)record {
    [self get:master record:record then:^(NSData *data) {
        NSURL *list = nil;
        for (NSString *line in [self linesIn:data]) {
            if ([line length] && ![line hasPrefix:@"#"]) {
                list = [NSURL URLWithString:line relativeToURL:master];
                break;
            }
        }
        if (!list) {
            [self fail:record message:@"The server sent no stream."];
            return;
        }
        [self get:list record:record then:^(NSData *listData) {
            // Keep a local copy of the playlist that points at our own file names.
            NSMutableString *local = [NSMutableString string];
            NSMutableArray *remote = [NSMutableArray array];
            for (NSString *line in [self linesIn:listData]) {
                if (![line length]) continue;
                if ([line hasPrefix:@"#"]) {
                    [local appendFormat:@"%@\n", line];
                } else {
                    [local appendFormat:@"%u.ts\n", (unsigned)[remote count]];
                    [remote addObject:[NSURL URLWithString:line relativeToURL:list]];
                }
            }
            if (![remote count] || [local rangeOfString:@"#EXT-X-ENDLIST"].location == NSNotFound) {
                [self fail:record message:@"The server's playlist was incomplete."];
                return;
            }
            if (![self write:[local dataUsingEncoding:NSUTF8StringEncoding] name:@"index.m3u8" record:record]) return;
            [record setObject:[NSNumber numberWithUnsignedInteger:[remote count]] forKey:@"total"];
            [self fetchSegment:0 of:remote record:record];
        }];
    }];
}

- (void)fetchSegment:(NSUInteger)index of:(NSArray *)remote record:(NSMutableDictionary *)record {
    NSString *folder = [self folderForId:[[record objectForKey:@"item"] objectForKey:@"Id"]];
    // Segments already saved by an earlier attempt are kept.
    while (index < [remote count] && [[NSFileManager defaultManager] fileExistsAtPath:
            [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"%u.ts", (unsigned)index]]]) {
        index++;
    }
    [record setObject:[NSNumber numberWithUnsignedInteger:index] forKey:@"done"];
    if (index == [remote count]) {
        [record setObject:@"index.m3u8" forKey:@"file"];
        [self finish:record];
        return;
    }
    [self get:[remote objectAtIndex:index] record:record then:^(NSData *data) {
        NSString *name = [NSString stringWithFormat:@"%u.ts", (unsigned)index];
        if (![self write:data name:name record:record]) return;
        // The percentage is only worth redrawing now and then.
        if (index % 5 == 0) {
            [record setObject:[NSNumber numberWithUnsignedInteger:index + 1] forKey:@"done"];
            [self save];
        }
        [self fetchSegment:index + 1 of:remote record:record];
    }];
}

- (BOOL)write:(NSData *)data name:(NSString *)name record:(NSMutableDictionary *)record {
    NSFileManager *files = [NSFileManager defaultManager];
    unsigned long long free = [[[files attributesOfFileSystemForPath:_folder error:NULL]
                                objectForKey:NSFileSystemFreeSize] unsignedLongLongValue];
    NSString *path = [[self folderForId:[[record objectForKey:@"item"] objectForKey:@"Id"]]
                      stringByAppendingPathComponent:name];
    // Atomic, so an interrupted write never looks like a finished segment.
    if (free > kKeepFree + [data length] && [data writeToFile:path atomically:YES]) {
        unsigned long long size = [[record objectForKey:@"size"] unsignedLongLongValue] + [data length];
        [record setObject:[NSNumber numberWithUnsignedLongLong:size] forKey:@"size"];
        return YES;
    }
    [self fail:record message:@"Not enough space on the iPad."];
    return NO;
}

- (void)finish:(NSMutableDictionary *)record {
    [record setObject:@"done" forKey:@"state"];
    _active = nil;
    [self save];
    [self start];
}

- (void)fail:(NSMutableDictionary *)record message:(NSString *)message {
    [record setObject:@"failed" forKey:@"state"];
    [record setObject:message forKey:@"error"];
    _active = nil;
    [self save];
    [self start];
}

// iOS 5 allows about ten more minutes in the background; after that it resumes on return.
- (void)enteredBackground {
    if (!_active || _task != UIBackgroundTaskInvalid) return;
    _task = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
        [self endBackgroundTask];
    }];
}

- (void)endBackgroundTask {
    if (_task != UIBackgroundTaskInvalid) {
        [[UIApplication sharedApplication] endBackgroundTask:_task];
        _task = UIBackgroundTaskInvalid;
    }
}

#pragma mark - Playback

- (NSData *)subtitleDataForItemId:(NSString *)itemId {
    return [NSData dataWithContentsOfFile:[[self folderForId:itemId] stringByAppendingPathComponent:@"subtitles.srt"]];
}

- (NSURL *)playbackURLForItemId:(NSString *)itemId {
    if (![self isCompleteItemId:itemId]) return nil;
    NSString *file = [[self recordForId:itemId] objectForKey:@"file"];
    if (![file hasSuffix:@".m3u8"]) {
        return [NSURL fileURLWithPath:[[self folderForId:itemId] stringByAppendingPathComponent:file]];
    }
    int port = [JFLocalServer serveFolder:_folder];
    if (!port) return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%d/%@/%@", port, itemId, file]];
}

- (void)setPosition:(NSTimeInterval)seconds forItemId:(NSString *)itemId {
    NSMutableDictionary *record = [self recordForId:itemId];
    if (!record) return;
    NSMutableDictionary *item = [record objectForKey:@"item"];
    double duration = [[item objectForKey:@"RunTimeTicks"] longLongValue] / 10000000.0;
    // The same limits Jellyfin uses by default.
    BOOL finished = duration > 0 && seconds > duration * 0.9;
    if (finished || seconds < duration * 0.05) seconds = 0;

    id old = [item objectForKey:@"UserData"];
    NSMutableDictionary *data = [old isKindOfClass:[NSDictionary class]]
        ? [old mutableCopy] : [NSMutableDictionary dictionary];
    [data setObject:[NSNumber numberWithLongLong:(long long)(seconds * 10000000.0)]
             forKey:@"PlaybackPositionTicks"];
    if (finished) [data setObject:[NSNumber numberWithBool:YES] forKey:@"Played"];
    [item setObject:data forKey:@"UserData"];
    [record setObject:[NSNumber numberWithDouble:(finished ? duration : seconds)] forKey:@"dirty"];
    [self save];
    [self syncProgress];
}

- (void)syncProgress {
    for (NSMutableDictionary *record in _records) {
        NSNumber *position = [record objectForKey:@"dirty"];
        if (!position) continue;
        NSString *itemId = [[record objectForKey:@"item"] objectForKey:@"Id"];
        [[JFClient shared] reportPlayback:JFPlaybackStopped itemId:itemId
                            playSessionId:@"jellyold-offline" position:[position doubleValue] paused:NO
                               completion:^(id result, NSError *error) {
            // Left marked if the server is unreachable, and tried again later.
            if (!error && [record objectForKey:@"dirty"] == position) {
                [record removeObjectForKey:@"dirty"];
                [self save];
            }
        }];
    }
}

@end
