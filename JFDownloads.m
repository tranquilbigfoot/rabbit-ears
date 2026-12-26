#import "JFDownloads.h"
#import "JFClient.h"
#import "JFLocalServer.h"
#import "JFPrefs.h"
#import "JFDownloadStream.h"

NSString *const JFDownloadsChanged = @"JFDownloadsChanged";

static const unsigned long long kKeepFree = 300ULL * 1024 * 1024;

// Local folder names are capabilities, not server-supplied path components.
static NSString *JFNewLocalIdentifier(void) {
    CFUUIDRef uuid = CFUUIDCreate(NULL);
    NSString *result = (__bridge_transfer NSString *)CFUUIDCreateString(NULL, uuid);
    CFRelease(uuid);
    return result;
}

static NSString *JFEncodePathComponent(NSString *component) {
    return CFBridgingRelease(CFURLCreateStringByAddingPercentEscapes(
        NULL, (__bridge CFStringRef)component, NULL, CFSTR("/?#[]@!$&'()*+,;="), kCFStringEncodingUTF8));
}

static NSString *const JFDownloadGetErrorDomain = @"JFDownloadGet";

static NSInteger JFDownloadPort(NSURL *url) {
    if ([url port]) return [[url port] intValue];
    return [[[url scheme] lowercaseString] isEqualToString:@"https"] ? 443 : 80;
}

static BOOL JFDownloadSameOrigin(NSURL *first, NSURL *second) {
    if (!first || !second) return NO;
    NSString *firstScheme = [[first scheme] lowercaseString];
    NSString *secondScheme = [[second scheme] lowercaseString];
    if ((![firstScheme isEqualToString:@"http"] && ![firstScheme isEqualToString:@"https"])
        || ![firstScheme isEqualToString:secondScheme]) return NO;
    NSString *firstHost = [[first host] lowercaseString];
    NSString *secondHost = [[second host] lowercaseString];
    return [firstHost length] && [firstHost isEqualToString:secondHost]
        && JFDownloadPort(first) == JFDownloadPort(second);
}

static NSError *JFDownloadGetError(NSString *message) {
    return [NSError errorWithDomain:JFDownloadGetErrorDomain code:-1
                           userInfo:[NSDictionary dictionaryWithObject:message
                                                                forKey:NSLocalizedDescriptionKey]];
}

@class JFDownloadGetConnection;
typedef void (^JFDownloadGetCompletion)(JFDownloadGetConnection *connection, NSData *data,
                                        NSURLResponse *response, NSError *error);

// A main-run-loop connection whose redirect delegate can reject a request before it is sent.
@interface JFDownloadGetConnection : NSObject <NSURLConnectionDataDelegate> {
    NSURLConnection *_connection;
    NSMutableData *_data;
    NSURLResponse *_response;
    NSURL *_origin;
    JFDownloadGetCompletion _completion;
    BOOL _finished;
}
- (id)initWithURL:(NSURL *)url completion:(JFDownloadGetCompletion)completion;
- (void)start;
- (void)cancel;
- (void)finishWithData:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error;
@end

@implementation JFDownloadGetConnection

- (id)initWithURL:(NSURL *)url completion:(JFDownloadGetCompletion)completion {
    self = [super init];
    if (!self) return nil;
    if (!JFDownloadSameOrigin(url, url) || !completion) return nil;
    _origin = [url copy];
    _data = [[NSMutableData alloc] init];
    _completion = [completion copy];
    return self;
}

- (void)start {
    if (_finished || _connection) return;
    NSURLRequest *request = [NSURLRequest requestWithURL:_origin
                                             cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                         timeoutInterval:90];
    _connection = [[NSURLConnection alloc] initWithRequest:request delegate:self startImmediately:YES];
    if (!_connection) [self finishWithData:nil response:nil error:JFDownloadGetError(@"Could not start the request.")];
}

- (void)cancel {
    [self finishWithData:nil response:nil
                   error:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]];
}

- (void)finishWithData:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error {
    if (_finished) return;
    _finished = YES;
    JFDownloadGetCompletion done = _completion;
    _completion = nil;
    NSURLConnection *connection = _connection;
    _connection = nil;
    [connection cancel];
    if (done) done(self, data, response, error);
}

- (NSURLRequest *)connection:(NSURLConnection *)connection
             willSendRequest:(NSURLRequest *)request
            redirectResponse:(NSURLResponse *)redirectResponse {
    if (!JFDownloadSameOrigin(_origin, [request URL])) {
        [self finishWithData:nil response:nil
                       error:JFDownloadGetError(@"The server redirected the download to another origin.")];
        return nil;
    }
    return request;
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if (_finished) return;
    if (!JFDownloadSameOrigin(_origin, [response URL])) {
        [self finishWithData:nil response:nil
                       error:JFDownloadGetError(@"The server returned a response from another origin.")];
        return;
    }
    _response = response;
    [_data setLength:0];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    if (!_finished) [_data appendData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    [self finishWithData:_data response:_response error:nil];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    [self finishWithData:nil response:nil error:error];
}

- (void)dealloc {
    [_connection cancel];
}

@end

@interface JFDownloads ()
- (BOOL)isSafePathComponent:(NSString *)component;
- (NSString *)folderForRecord:(NSDictionary *)record;
- (BOOL)recordBelongsToActiveAccount:(NSDictionary *)record;
- (void)sessionChanged;
- (void)get:(NSURL *)url record:(NSMutableDictionary *)record then:(void (^)(NSData *data))then;
- (void)get:(NSURL *)url record:(NSMutableDictionary *)record
      final:(void (^)(NSData *data, NSURL *finalURL))final;
- (void)cancelGetConnections;
- (NSString *)manifestIdentifierForURL:(NSURL *)url;
- (BOOL)removeHLSFilesForRecord:(NSMutableDictionary *)record;
- (void)cancelDirectStream;
- (void)startDirectURL:(NSURL *)url name:(NSString *)name record:(NSMutableDictionary *)record;
@end

// Each record is a mutable dictionary: item, owner, localId, state (queued / done / failed / deleting),
// done, total, file, size, error, dirty. Records from other accounts stay on disk but are never exposed.
@implementation JFDownloads {
    NSMutableArray *_records;
    NSMutableSet *_connections;
    NSString *_folder;
    NSString *_accountKey;
    NSMutableDictionary *_active;   // the record being downloaded
    JFDownloadStream *_directStream;
    NSMutableDictionary *_directRecord;
    NSUInteger _generation;         // invalidates callbacks from an earlier download attempt
    NSUInteger _sessionGeneration;  // invalidates progress replies from an earlier account session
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
    _accountKey = [[[JFClient shared] accountKey] copy];
    NSData *data = [NSData dataWithContentsOfFile:[self indexPath]];
    _records = [NSMutableArray array];
    _connections = [NSMutableSet set];
    if (data) {
        id saved = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers
                                                   error:NULL];
        if ([saved isKindOfClass:[NSArray class]]) {
            for (id record in saved) {
                if ([record isKindOfClass:[NSDictionary class]]) {
                    [_records addObject:[record mutableCopy]];
                }
            }
        }
    }

    // Version 0.3 had no owner or localId. Claim legacy records only for the account saved at upgrade;
    // if logged out, leave them quarantined rather than exposing them to the next account that signs in.
    BOOL changed = NO;
    for (NSMutableDictionary *record in _records) {
        id owner = [record objectForKey:@"owner"];
        if (![owner isKindOfClass:[NSString class]]) {
            [record setObject:(_accountKey ? _accountKey : @"") forKey:@"owner"];
            changed = YES;
        }
        if (![record objectForKey:@"localId"]) {
            id item = [record objectForKey:@"item"];
            NSString *itemId = [item isKindOfClass:[NSDictionary class]] ? [item objectForKey:@"Id"] : nil;
            if ([self isSafePathComponent:itemId]) {
                // Keep existing GUID/named folders usable. The local URL/server encodes and confines them.
                [record setObject:itemId forKey:@"localId"];
            } else {
                [record setObject:JFNewLocalIdentifier() forKey:@"localId"];
                if ([[record objectForKey:@"state"] isEqual:@"done"]) {
                    [record setObject:@"failed" forKey:@"state"];
                    [record setObject:@"The legacy folder name was unsafe; download this item again."
                             forKey:@"error"];
                    [record removeObjectForKey:@"file"];
                }
            }
            changed = YES;
        }
    }

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(enteredBackground)
                   name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(start)
                   name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:self selector:@selector(sessionChanged)
                   name:JFClientSessionChanged object:nil];
    if (changed) [self save];

    for (NSMutableDictionary *record in [_records copy]) {
        if ([[record objectForKey:@"state"] isEqual:@"deleting"]) {
            [self deleteFilesFor:record];  // the app was closed before it finished
        } else if (![record objectForKey:@"size"] && [self recordBelongsToActiveAccount:record]) {
            [self measure:record];
        }
    }
    return self;
}

- (NSString *)indexPath {
    return [_folder stringByAppendingPathComponent:@"index.json"];
}

- (BOOL)isSafePathComponent:(NSString *)component {
    if (![component isKindOfClass:[NSString class]] || ![component length]
        || [component isEqualToString:@"."] || [component isEqualToString:@".."]
        || [component rangeOfString:@"/"].location != NSNotFound
        || [component rangeOfString:@"\\"].location != NSNotFound
        || [component rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location != NSNotFound) {
        return NO;
    }
    return YES;
}

- (NSString *)folderForRecord:(NSDictionary *)record {
    NSString *localId = [record objectForKey:@"localId"];
    if (![self isSafePathComponent:localId]) return nil;
    NSString *root = [[_folder stringByStandardizingPath] stringByResolvingSymlinksInPath];
    NSString *folder = [[[_folder stringByAppendingPathComponent:localId] stringByStandardizingPath]
                        stringByResolvingSymlinksInPath];
    return [folder hasPrefix:[root stringByAppendingString:@"/"]] ? folder : nil;
}

- (BOOL)recordBelongsToActiveAccount:(NSDictionary *)record {
    id owner = [record objectForKey:@"owner"];
    return [_accountKey length] && [owner isKindOfClass:[NSString class]]
        && [owner isEqualToString:_accountKey];
}

- (void)cancelGetConnections {
    for (JFDownloadGetConnection *connection in [_connections copy]) [connection cancel];
}

- (void)cancelDirectStream {
    [_directStream cancel];
    _directStream = nil;
    _directRecord = nil;
}

- (void)sessionChanged {
    _generation++;
    _sessionGeneration++;
    [self cancelGetConnections];
    [self cancelDirectStream];
    _active = nil;
    _accountKey = [[[JFClient shared] accountKey] copy];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(start) object:nil];
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    [self endBackgroundTask];
    for (NSMutableDictionary *record in _records) {
        if (![record objectForKey:@"size"] && [self recordBelongsToActiveAccount:record]) {
            [self measure:record];
        }
    }
    [self save];
    [self start];
}

- (void)save {
    NSData *data = [NSJSONSerialization dataWithJSONObject:_records options:0 error:NULL];
    [data writeToFile:[self indexPath] atomically:YES];
    [[NSNotificationCenter defaultCenter] postNotificationName:JFDownloadsChanged object:self];
}

- (NSMutableDictionary *)recordForId:(NSString *)itemId {
    if (![itemId isKindOfClass:[NSString class]]) return nil;
    for (NSMutableDictionary *record in _records) {
        id item = [record objectForKey:@"item"];
        id recordId = [item isKindOfClass:[NSDictionary class]] ? [item objectForKey:@"Id"] : nil;
        if ([self recordBelongsToActiveAccount:record]
            && [recordId isKindOfClass:[NSString class]] && [recordId isEqualToString:itemId]) return record;
    }
    return nil;
}

#pragma mark - The list

- (NSArray *)items {
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *record in _records) {
        id item = [record objectForKey:@"item"];
        if ([self recordBelongsToActiveAccount:record] && [item isKindOfClass:[NSDictionary class]]) {
            [items addObject:item];
        }
    }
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
    for (NSDictionary *record in _records) {
        if ([self recordBelongsToActiveAccount:record]) {
            total += [[record objectForKey:@"size"] unsignedLongLongValue];
        }
    }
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
    NSString *folder = [self folderForRecord:record];
    if (!folder) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        NSFileManager *files = [[NSFileManager alloc] init];
        unsigned long long size = 0;
        for (NSString *name in [files contentsOfDirectoryAtPath:folder error:NULL]) {
            size += [[files attributesOfItemAtPath:[folder stringByAppendingPathComponent:name] error:NULL]
                     fileSize];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([_records indexOfObjectIdenticalTo:record] == NSNotFound) return;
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
    NSDictionary *record = [self recordForId:itemId];
    NSString *folder = record ? [self folderForRecord:record] : nil;
    return folder ? [UIImage imageWithContentsOfFile:[folder stringByAppendingPathComponent:@"art.jpg"]] : nil;
}

- (void)addItem:(NSDictionary *)item {
    if (![item isKindOfClass:[NSDictionary class]]) return;
    NSString *itemId = [item objectForKey:@"Id"];
    if (![itemId isKindOfClass:[NSString class]] || ![itemId length]
        || !_accountKey.length || ![[JFClient shared] isLoggedIn]
        || [self recordForId:itemId]) return;
    NSMutableDictionary *saved = [item mutableCopy];
    [saved setObject:[NSNumber numberWithInteger:
                      [JFPrefs integerFor:JFDownloadQualityKey fallback:JFDefaultQuality]] forKey:@"JFQuality"];
    NSString *rateKey = [[item objectForKey:@"Type"] isEqual:@"Audio"] ? JFMusicRateKey : JFVideoAudioRateKey;
    [saved setObject:[NSNumber numberWithInteger:[JFPrefs integerFor:rateKey fallback:JFDefaultAudioRate]]
              forKey:@"JFAudioRate"];
    NSString *localId = JFNewLocalIdentifier();
    if (!localId) return;
    NSMutableDictionary *record = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                                   saved, @"item", @"queued", @"state",
                                   _accountKey, @"owner", localId, @"localId", nil];
    [_records addObject:record];
    NSString *folder = [self folderForRecord:record];
    NSError *error = nil;
    if (!folder || ![[NSFileManager defaultManager] createDirectoryAtPath:folder
                              withIntermediateDirectories:YES attributes:nil error:&error]) {
        [record setObject:@"failed" forKey:@"state"];
        [record setObject:@"Could not create a safe download folder." forKey:@"error"];
        [self save];
        [self start];
        return;
    }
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
    if (![imageId isKindOfClass:[NSString class]]) return;
    NSMutableDictionary *record = [self recordForId:itemId];
    NSString *account = [_accountKey copy];
    NSUInteger sessionGeneration = _sessionGeneration;
    [[JFClient shared] loadImageForItemId:imageId size:500 completion:^(UIImage *image) {
        // Do not let an old account's image land in a newer account's matching item ID.
        if (!image || !record || sessionGeneration != _sessionGeneration
            || ![_accountKey isEqualToString:account] || [self recordForId:itemId] != record) return;
        NSString *folder = [self folderForRecord:record];
        if (!folder) return;
        [UIImageJPEGRepresentation(image, 0.85)
            writeToFile:[folder stringByAppendingPathComponent:@"art.jpg"] atomically:YES];
        [[NSNotificationCenter defaultCenter] postNotificationName:JFDownloadsChanged object:self];
    }];
}

// The entry stays, marked, until its files are gone.
- (void)removeItemId:(NSString *)itemId {
    NSMutableDictionary *record = [self recordForId:itemId];
    if (!record || [self isDeletingItemId:itemId]) return;
    [record setObject:@"deleting" forKey:@"state"];
    if (record == _directRecord) [self cancelDirectStream];
    if (record == _active) {
        _generation++;
        [self cancelGetConnections];
        _active = nil;  // its next reply is ignored
    }
    [self save];
    [self deleteFilesFor:record];
    [self start];
}

- (void)deleteFilesFor:(NSMutableDictionary *)record {
    NSString *folder = [self folderForRecord:record];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        NSFileManager *files = [[NSFileManager alloc] init];
        BOOL removed = folder && (![files fileExistsAtPath:folder]
                                 || [files removeItemAtPath:folder error:&error]);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!removed) {
                // Keep the record so a permanent filesystem error cannot orphan untracked media.
                [record setObject:@"failed" forKey:@"state"];
                [record setObject:@"Could not delete the download files. Try again." forKey:@"error"];
                [self save];
                return;
            }
            [_records removeObjectIdenticalTo:record];
            [self save];
        });
    });
}

- (void)retryItemId:(NSString *)itemId {
    NSMutableDictionary *record = [self recordForId:itemId];
    if (!record || [self isDeletingItemId:itemId]) return;
    if (record == _directRecord) [self cancelDirectStream];
    if (record == _active) {
        _generation++;
        [self cancelGetConnections];
        _active = nil;
    }
    [record setObject:@"queued" forKey:@"state"];
    [record removeObjectForKey:@"error"];
    [self save];
    [self start];
}

#pragma mark - Downloading

- (void)startDirectURL:(NSURL *)url name:(NSString *)name record:(NSMutableDictionary *)record {
    NSString *folder = [self folderForRecord:record];
    if (!folder || ![self isSafePathComponent:name]) {
        [self fail:record message:@"The download file name is not safe."];
        return;
    }
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfFileSystemForPath:_folder error:NULL];
    unsigned long long free = [[attributes objectForKey:NSFileSystemFreeSize] unsignedLongLongValue];
    if (free <= kKeepFree) {
        [self fail:record message:@"Not enough space on the iPad."];
        return;
    }
    [self cancelDirectStream];
    _generation++;
    NSUInteger generation = _generation;
    NSString *destination = [folder stringByAppendingPathComponent:name];
    JFDownloadStream *stream = [[JFDownloadStream alloc] initWithURL:url destinationPath:destination
        completion:^(NSError *error) {
            if (generation != _generation || record != _active) return;
            _directStream = nil;
            _directRecord = nil;
            if (error) {
                NSString *message = [error localizedDescription];
                if (!message) message = @"The download failed.";
                if ([[error domain] isEqualToString:@"JFDownloadStream"]
                    || [error code] == NSURLErrorUserCancelledAuthentication) {
                    [self fail:record message:message];
                } else {
                    // Transport interruptions are retried like the data-based HLS requests.
                    _generation++;
                    _active = nil;
                    [UIApplication sharedApplication].idleTimerDisabled = NO;
                    [self save];
                    [self performSelector:@selector(start) withObject:nil afterDelay:15];
                }
                return;
            }
            [record setObject:name forKey:@"file"];
            [self finish:record];
            [self measure:record];
        }];
    if (!stream) {
        [self fail:record message:@"Could not create the download file."];
        return;
    }
    stream.maximumBytes = free - kKeepFree;
    _directStream = stream;
    _directRecord = record;
    if (![stream start]) {
        [self cancelDirectStream];
        [self fail:record message:@"Could not start the download."];
    }
}

- (void)start {
    if (_active) return;
    if (!_accountKey.length || ![[JFClient shared] isLoggedIn]) {
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        [self endBackgroundTask];
        return;
    }
    for (NSMutableDictionary *record in _records) {
        if ([self recordBelongsToActiveAccount:record]
            && [[record objectForKey:@"state"] isEqual:@"queued"]) {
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

    NSMutableDictionary *record = _active;
    NSDictionary *item = [record objectForKey:@"item"];
    // A chosen text subtitle is saved first, so the download is complete with it.
    NSURL *subtitle = [[JFClient shared] subtitleURLForItem:item];
    if (subtitle && ![self subtitleDataForItemId:[item objectForKey:@"Id"]]) {
        NSMutableDictionary *wanting = record;
        [self get:subtitle record:wanting then:^(NSData *data) {
            if (![self write:data name:@"subtitles.srt" record:wanting]) return;
            _generation++;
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
    if (!url) {
        [self fail:record message:@"The server sent an invalid stream address."];
        return;
    }

    if ([[url path] hasSuffix:@".m3u8"]) {
        [self fetchPlaylist:url record:record];
    } else {
        // The original file (music the iPad can play as it is), streamed without buffering it all in memory.
        NSString *name = [@"media." stringByAppendingString:[[url path] pathExtension]];
        [self startDirectURL:url name:name record:record];
    }
    [self save];
}

// Runs one request, and drops the reply if the download was removed or its session changed meanwhile.
- (void)get:(NSURL *)url record:(NSMutableDictionary *)record then:(void (^)(NSData *data))then {
    [self get:url record:record final:^(NSData *data, NSURL *finalURL) {
        if (then) then(data);
    }];
}

- (void)get:(NSURL *)url record:(NSMutableDictionary *)record
      final:(void (^)(NSData *data, NSURL *finalURL))final {
    if (!url) {
        [self fail:record message:@"The server sent an invalid stream address."];
        return;
    }
    NSUInteger generation = _generation;
    JFDownloadGetConnection *connection = [[JFDownloadGetConnection alloc] initWithURL:url
        completion:^(JFDownloadGetConnection *finished, NSData *data, NSURLResponse *response, NSError *error) {
        [_connections removeObject:finished];
        if (generation != _generation || record != _active) return;
        NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? [(NSHTTPURLResponse *)response statusCode] : 0;
        BOOL permanent = [[error domain] isEqualToString:JFDownloadGetErrorDomain]
            || [error code] == NSURLErrorUserCancelledAuthentication;
        // The network dropping or the iPad sleeping isn't a failure: try again shortly.
        // Redirect/origin failures and refused sign-in are permanent instead.
        if (error && !permanent) {
            _generation++;
            _active = nil;
            [UIApplication sharedApplication].idleTimerDisabled = NO;
            [self save];
            [self performSelector:@selector(start) withObject:nil afterDelay:15];
            return;
        }
        if (error || code != 200 || ![data length]) {
            NSString *message = nil;
            if ([[error domain] isEqualToString:JFDownloadGetErrorDomain]) message = [error localizedDescription];
            else if (error) message = @"The server rejected the sign-in.";
            else message = [NSString stringWithFormat:@"Server returned HTTP %d.", (int)code];
            [self fail:record message:message];
            return;
        }
        if (final) final(data, [response URL]);
    }];
    if (!connection) {
        [self fail:record message:@"The server sent an invalid stream address."];
        return;
    }
    if (!_connections) _connections = [NSMutableSet set];
    [_connections addObject:connection];
    [connection start];
}

- (NSArray *)linesIn:(NSData *)data {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
}

// Session query values change on every retry; segment paths and all other query values identify the media.
- (NSString *)manifestIdentifierForURL:(NSURL *)url {
    if (!url) return nil;
    NSString *absolute = [url absoluteString];
    NSRange question = [absolute rangeOfString:@"?"];
    if (question.location == NSNotFound) return absolute;
    NSString *base = [absolute substringToIndex:question.location];
    NSString *query = [absolute substringFromIndex:NSMaxRange(question)];
    NSMutableArray *kept = [NSMutableArray array];
    for (NSString *item in [query componentsSeparatedByString:@"&"]) {
        NSString *name = [[item componentsSeparatedByString:@"="] objectAtIndex:0];
        if ([name isEqualToString:@"PlaySessionId"] || [name isEqualToString:@"LiveStreamId"]
            || [name isEqualToString:@"ApiKey"] || [name isEqualToString:@"DeviceId"]) continue;
        [kept addObject:item];
    }
    return [kept count] ? [NSString stringWithFormat:@"%@?%@", base, [kept componentsJoinedByString:@"&"]] : base;
}

- (BOOL)removeHLSFilesForRecord:(NSMutableDictionary *)record {
    NSString *folder = [self folderForRecord:record];
    if (!folder) return NO;
    NSFileManager *files = [[NSFileManager alloc] init];
    NSError *error = nil;
    NSArray *names = [files contentsOfDirectoryAtPath:folder error:&error];
    if (!names) return NO;
    unsigned long long removedBytes = 0;
    BOOL success = YES;
    for (NSString *name in names) {
        if (![name isEqualToString:@"index.m3u8"] && ![[name pathExtension] isEqualToString:@"ts"]) continue;
        NSString *path = [folder stringByAppendingPathComponent:name];
        NSDictionary *attributes = [files attributesOfItemAtPath:path error:&error];
        if (!attributes) {
            success = NO;
            break;
        }
        unsigned long long fileSize = [attributes fileSize];
        if (![files removeItemAtPath:path error:&error]) {
            success = NO;
            break;
        }
        removedBytes += fileSize;
    }
    unsigned long long oldSize = [[record objectForKey:@"size"] unsignedLongLongValue];
    [record setObject:[NSNumber numberWithUnsignedLongLong:(oldSize >= removedBytes ? oldSize - removedBytes : 0)]
             forKey:@"size"];
    if (!success) return NO;
    [record setObject:[NSNumber numberWithUnsignedInteger:0] forKey:@"done"];
    [record setObject:[NSNumber numberWithUnsignedInteger:0] forKey:@"total"];
    [record removeObjectForKey:@"file"];
    return YES;
}

// The master playlist names one other playlist, which lists the segments.
- (void)fetchPlaylist:(NSURL *)master record:(NSMutableDictionary *)record {
    [self get:master record:record final:^(NSData *data, NSURL *masterFinalURL) {
        NSURL *masterBaseURL = masterFinalURL ? masterFinalURL : master;
        NSURL *list = nil;
        for (NSString *line in [self linesIn:data]) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([trimmed length] && ![trimmed hasPrefix:@"#"]) {
                list = [NSURL URLWithString:trimmed relativeToURL:masterBaseURL];
                break;
            }
        }
        if (!list) {
            [self fail:record message:@"The server sent no stream."];
            return;
        }
        if (!JFDownloadSameOrigin(list, masterBaseURL)) {
            [self fail:record message:@"The server sent an invalid stream address."];
            return;
        }
        [self get:list record:record final:^(NSData *listData, NSURL *listFinalURL) {
            NSURL *listBaseURL = listFinalURL ? listFinalURL : list;
            // Keep a local copy of the playlist that points at our own file names. The fingerprint
            // retains the media identity while ignoring per-attempt session query values.
            NSMutableString *local = [NSMutableString string];
            NSMutableString *fingerprint = [NSMutableString string];
            NSMutableArray *remote = [NSMutableArray array];
            BOOL malformed = NO;
            for (NSString *line in [self linesIn:listData]) {
                NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (![trimmed length]) continue;
                if ([trimmed hasPrefix:@"#"]) {
                    [local appendFormat:@"%@\n", trimmed];
                    [fingerprint appendFormat:@"%@\n", trimmed];
                } else {
                    NSURL *remoteURL = [NSURL URLWithString:trimmed relativeToURL:listBaseURL];
                    NSString *identifier = [self manifestIdentifierForURL:remoteURL];
                    NSString *scheme = [[remoteURL scheme] lowercaseString];
                    if (!remoteURL || !identifier || !JFDownloadSameOrigin(remoteURL, listBaseURL)
                        || (! [scheme isEqualToString:@"http"] && ! [scheme isEqualToString:@"https"])) {
                        malformed = YES;
                        break;
                    }
                    [local appendFormat:@"%u.ts\n", (unsigned)[remote count]];
                    [remote addObject:remoteURL];
                    [fingerprint appendFormat:@"%@\n", identifier];
                }
            }
            if (malformed) {
                [self fail:record message:@"The server sent an invalid stream address."];
                return;
            }
            if (![remote count] || [local rangeOfString:@"#EXT-X-ENDLIST"].location == NSNotFound) {
                [self fail:record message:@"The server's playlist was incomplete."];
                return;
            }

            NSString *oldFingerprint = [record objectForKey:@"hlsFingerprint"];
            id oldAttempt = [record objectForKey:@"hlsAttempt"];
            BOOL canResume = [oldFingerprint isKindOfClass:[NSString class]]
                && [oldFingerprint isEqualToString:fingerprint]
                && [oldAttempt isKindOfClass:[NSString class]] && [oldAttempt length];
            if (!canResume) {
                // A fingerprint without its attempt identity cannot prove who wrote the existing files.
                // Clean them before starting either a new transcode or a legacy/partial attempt.
                if (![self removeHLSFilesForRecord:record]) {
                    [self fail:record message:@"Could not remove the previous stream. Download this item again."];
                    return;
                }
                [record setObject:JFNewLocalIdentifier() forKey:@"hlsAttempt"];
            }
            [record setObject:fingerprint forKey:@"hlsFingerprint"];
            [record setObject:[NSNumber numberWithUnsignedInteger:[remote count]] forKey:@"total"];
            [self save];
            if (![self write:[local dataUsingEncoding:NSUTF8StringEncoding] name:@"index.m3u8" record:record]) return;
            [self fetchSegment:0 of:remote record:record];
        }];
    }];
}

- (void)fetchSegment:(NSUInteger)index of:(NSArray *)remote record:(NSMutableDictionary *)record {
    NSString *folder = [self folderForRecord:record];
    if (!folder) {
        [self fail:record message:@"The download folder is not safe."];
        return;
    }
    id attempt = [record objectForKey:@"hlsAttempt"];
    id fingerprint = [record objectForKey:@"hlsFingerprint"];
    if (![attempt isKindOfClass:[NSString class]] || ![attempt length]
        || ![fingerprint isKindOfClass:[NSString class]] || ![fingerprint length]) {
        [self fail:record message:@"The stream identity could not be verified. Download this item again."];
        return;
    }
    // Existing segments are reusable only after fetchPlaylist has verified and committed this attempt.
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
    NSString *folder = [self folderForRecord:record];
    if (!folder || ![self isSafePathComponent:name]) {
        [self fail:record message:@"The download file name is not safe."];
        return NO;
    }
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *path = [folder stringByAppendingPathComponent:name];
    unsigned long long oldSize = [[[files attributesOfItemAtPath:path error:NULL]
                                   objectForKey:NSFileSize] unsignedLongLongValue];
    unsigned long long free = [[[files attributesOfFileSystemForPath:_folder error:NULL]
                                objectForKey:NSFileSystemFreeSize] unsignedLongLongValue];
    // Atomic, so an interrupted write never looks like a finished segment.
    if (free > kKeepFree + [data length] && [data writeToFile:path atomically:YES]) {
        unsigned long long recordedSize = [[record objectForKey:@"size"] unsignedLongLongValue];
        // A matching HLS retry can replace index.m3u8; do not count the old body twice.
        if (recordedSize < oldSize) recordedSize = oldSize;
        unsigned long long size = recordedSize - oldSize + [data length];
        [record setObject:[NSNumber numberWithUnsignedLongLong:size] forKey:@"size"];
        return YES;
    }
    [self fail:record message:@"Not enough space on the iPad."];
    return NO;
}

- (void)finish:(NSMutableDictionary *)record {
    if (record != _active) return;
    [record setObject:@"done" forKey:@"state"];
    _generation++;
    _active = nil;
    [self save];
    [self start];
}

- (void)fail:(NSMutableDictionary *)record message:(NSString *)message {
    if (record != _active) return;
    [record setObject:@"failed" forKey:@"state"];
    [record setObject:message forKey:@"error"];
    _generation++;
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
    NSDictionary *record = [self recordForId:itemId];
    NSString *folder = record ? [self folderForRecord:record] : nil;
    return folder ? [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"subtitles.srt"]] : nil;
}

- (NSURL *)playbackURLForItemId:(NSString *)itemId {
    NSDictionary *record = [self recordForId:itemId];
    if (![[record objectForKey:@"state"] isEqual:@"done"]) return nil;
    NSString *folder = [self folderForRecord:record];
    NSString *file = [record objectForKey:@"file"];
    if (!folder || ![self isSafePathComponent:file]) return nil;
    if (![file hasSuffix:@".m3u8"]) {
        return [NSURL fileURLWithPath:[folder stringByAppendingPathComponent:file]];
    }
    // Serve only this item, never the shared index or another account's downloads.
    int port = [JFLocalServer serveFolder:folder];
    if (!port) return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%d/%@",
                                 port, JFEncodePathComponent(file)]];
}

- (void)setPosition:(NSTimeInterval)seconds forItemId:(NSString *)itemId {
    NSMutableDictionary *record = [self recordForId:itemId];
    if (!record) return;
    id item = [record objectForKey:@"item"];
    if (![item isKindOfClass:[NSDictionary class]]) return;
    if (![item isKindOfClass:[NSMutableDictionary class]]) {
        item = [item mutableCopy];
        [record setObject:item forKey:@"item"];
    }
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
    JFClient *client = [JFClient shared];
    if (!_accountKey.length || ![client isLoggedIn]) return;
    NSUInteger sessionGeneration = _sessionGeneration;
    NSString *account = [_accountKey copy];
    for (NSMutableDictionary *record in _records) {
        if (![self recordBelongsToActiveAccount:record]) continue;
        NSNumber *position = [record objectForKey:@"dirty"];
        if (!position) continue;
        id item = [record objectForKey:@"item"];
        NSString *itemId = [item isKindOfClass:[NSDictionary class]] ? [item objectForKey:@"Id"] : nil;
        if (![itemId isKindOfClass:[NSString class]] || ![itemId length]) continue;
        [client reportPlayback:JFPlaybackStopped itemId:itemId
                            playSessionId:@"jellyold-offline" position:[position doubleValue] paused:NO
                               completion:^(id result, NSError *error) {
            // A reply from an older account/session must never clear the current record's marker.
            if (!error && sessionGeneration == _sessionGeneration && [_accountKey isEqualToString:account]
                && [record objectForKey:@"dirty"] == position) {
                [record removeObjectForKey:@"dirty"];
                [self save];
            }
        }];
    }
}

@end
