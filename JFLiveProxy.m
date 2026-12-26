#import "JFLiveProxy.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <sys/time.h>
#import <unistd.h>
#import <errno.h>
#import <math.h>

static const NSUInteger kWindow = 6;  // pieces listed at a time, about 18 seconds
static const NSUInteger kMaxPendingClients = 8;

static NSString *JFUUID(void) {
    CFUUIDRef uuid = CFUUIDCreate(NULL);
    NSString *result = (__bridge_transfer NSString *)CFUUIDCreateString(NULL, uuid);
    CFRelease(uuid);
    return result;
}

@interface JFProxyContext : NSObject
@property (nonatomic, strong) NSURL *master;
@property (nonatomic, strong) NSURL *variant;
@property (nonatomic, strong) NSURL *localURL;
@property (nonatomic, copy) NSString *capability;
@property (nonatomic) int listener;
@property (nonatomic) BOOL acceptOwnsListener;
@property (nonatomic) BOOL cancelled;
@property (nonatomic, strong) NSMutableDictionary *urlsByToken;
@property (nonatomic, strong) NSMutableDictionary *tokensByURL;
@property (nonatomic, strong) NSMutableSet *clients;
@property (nonatomic, strong) NSOperationQueue *acceptQueue;
@property (nonatomic, strong) NSOperationQueue *clientQueue;
@end

@implementation JFProxyContext
- (id)init {
    self = [super init];
    if (self) {
        _listener = -1;
        _capability = [JFUUID() copy];
        _urlsByToken = [NSMutableDictionary dictionary];
        _tokensByURL = [NSMutableDictionary dictionary];
        _clients = [NSMutableSet set];
    }
    return self;
}
- (void)dealloc {
    if (_listener >= 0) {
        shutdown(_listener, SHUT_RDWR);
        close(_listener);
    }
}
@end

static JFProxyContext *gContext = nil;

static BOOL JFContextCancelled(JFProxyContext *context) {
    if (!context) return YES;
    @synchronized (context) {
        return context.cancelled;
    }
}

static void JFCancelContext(JFProxyContext *context) {
    if (!context) return;
    @synchronized (context) {
        if (context.cancelled) return;
        context.cancelled = YES;
        int listener = context.listener;
        if (listener >= 0) {
            shutdown(listener, SHUT_RDWR);
            // The accept operation closes its descriptor after it exits, preventing fd reuse races.
            if (!context.acceptOwnsListener) {
                close(listener);
                context.listener = -1;
            }
        }
        // Active operations close their own descriptors exactly once. Shutdown wakes blocked I/O.
        for (NSNumber *client in context.clients) {
            shutdown([client intValue], SHUT_RDWR);
        }
        [context.urlsByToken removeAllObjects];
        [context.tokensByURL removeAllObjects];
    }
}

static NSInteger JFEffectivePort(NSURL *url) {
    if ([url port]) return [[url port] intValue];
    return [[[url scheme] lowercaseString] isEqualToString:@"https"] ? 443 : 80;
}

// Only the configured Jellyfin origin is fetched. This also rejects redirects to another origin.
static BOOL JFContextAllowsURL(JFProxyContext *context, NSURL *url) {
    if (!context || !url || !context.master) return NO;
    NSString *scheme = [[url scheme] lowercaseString];
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return NO;
    NSString *host = [[url host] lowercaseString];
    NSString *masterHost = [[context.master host] lowercaseString];
    if (![host length] || ![host isEqualToString:masterHost]) return NO;
    if (![scheme isEqualToString:[[context.master scheme] lowercaseString]]) return NO;
    return JFEffectivePort(url) == JFEffectivePort(context.master);
}

@interface JFFetchDelegate : NSObject <NSURLConnectionDataDelegate> {
    JFProxyContext *_context;
    NSMutableData *_data;
    NSURLResponse *_response;
    NSError *_error;
    BOOL _finished;
    BOOL _rejected;
}
- (id)initWithContext:(JFProxyContext *)context;
- (NSData *)data;
- (NSURLResponse *)response;
- (NSError *)error;
- (BOOL)finished;
- (BOOL)rejected;
@end

@implementation JFFetchDelegate

- (id)initWithContext:(JFProxyContext *)context {
    self = [super init];
    if (self) {
        _context = context;
        _data = [[NSMutableData alloc] init];
    }
    return self;
}

- (NSData *)data { return _data; }
- (NSURLResponse *)response { return _response; }
- (NSError *)error { return _error; }
- (BOOL)finished { return _finished; }
- (BOOL)rejected { return _rejected; }

- (NSURLRequest *)connection:(NSURLConnection *)connection
             willSendRequest:(NSURLRequest *)request
            redirectResponse:(NSURLResponse *)redirectResponse {
    // This delegate runs before the redirect request is sent.  Rejecting here,
    // rather than checking only the final response, prevents cross-origin fetches.
    if (JFContextCancelled(_context) || !JFContextAllowsURL(_context, [request URL])) {
        _rejected = YES;
        _finished = YES;
        [connection cancel];
        return nil;
    }
    return request;
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if (_finished || _rejected) return;
    if (JFContextCancelled(_context) || !JFContextAllowsURL(_context, [response URL])) {
        _rejected = YES;
        _finished = YES;
        [connection cancel];
        return;
    }
    _response = response;
    [_data setLength:0];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    if (!_finished && !_rejected) [_data appendData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    _finished = YES;
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    if (!_rejected) _error = error;
    _finished = YES;
}

@end

static NSData *JFFetch(JFProxyContext *context, NSURL *url, NSTimeInterval timeout,
                       NSInteger *status, NSURL **finalURL) {
    if (status) *status = 0;
    if (finalURL) *finalURL = nil;
    if (JFContextCancelled(context) || !JFContextAllowsURL(context, url)) return nil;
    NSURLRequest *request = [NSURLRequest requestWithURL:url
                                             cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                         timeoutInterval:timeout];
    JFFetchDelegate *delegate = [[JFFetchDelegate alloc] initWithContext:context];
    NSURLConnection *connection = [[NSURLConnection alloc] initWithRequest:request
                                                                  delegate:delegate
                                                          startImmediately:NO];
    if (!connection) return nil;
    NSRunLoop *runLoop = [NSRunLoop currentRunLoop];
    [connection scheduleInRunLoop:runLoop forMode:NSDefaultRunLoopMode];
    [connection start];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout + 5];
    while (![delegate finished] && !JFContextCancelled(context)
           && [deadline timeIntervalSinceNow] > 0) {
        BOOL ran = [runLoop runMode:NSDefaultRunLoopMode
                         beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        if (!ran) usleep(1000);
    }
    if (![delegate finished]) {
        [connection cancel];
        return nil;
    }
    if (JFContextCancelled(context) || [delegate rejected] || [delegate error]) return nil;
    NSURLResponse *response = [delegate response];
    if (![response isKindOfClass:[NSHTTPURLResponse class]]
        || !JFContextAllowsURL(context, [response URL])) return nil;
    if (status) *status = [(NSHTTPURLResponse *)response statusCode];
    if (finalURL) *finalURL = [response URL];
    return [delegate data];
}

static void JFSendAll(int fd, const void *bytes, size_t length) {
    const char *p = bytes;
    while (length > 0) {
        ssize_t n = send(fd, p, length, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return;
        p += n;
        length -= (size_t)n;
    }
}

static NSString *JFStatusText(int code) {
    if (code == 200) return @"OK";
    if (code == 400) return @"Bad Request";
    if (code == 403) return @"Forbidden";
    if (code == 404) return @"Not Found";
    if (code == 405) return @"Method Not Allowed";
    return @"Bad Gateway";
}

static void JFReply(int fd, int code, NSString *type, NSData *body, BOOL head) {
    if (!body) body = [NSData data];
    NSString *headText = [NSString stringWithFormat:
        @"HTTP/1.1 %d %@\r\nContent-Type: %@\r\nContent-Length: %lu\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        code, JFStatusText(code), type, (unsigned long)[body length]];
    JFSendAll(fd, [headText UTF8String], strlen([headText UTF8String]));
    if (!head) JFSendAll(fd, [body bytes], [body length]);
}

static NSInteger JFReadRequest(int fd, char *buffer, size_t capacity) {
    size_t used = 0;
    while (used + 1 < capacity) {
        ssize_t n = recv(fd, buffer + used, capacity - 1 - used, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return -1;
        used += (size_t)n;
        buffer[used] = 0;
        if (strstr(buffer, "\r\n\r\n")) return (NSInteger)used;
    }
    return -1;
}

// The upstream media playlist, found from the master independently for each channel context.
static NSURL *JFVariantURL(JFProxyContext *context) {
    @synchronized (context) {
        if (context.variant) return context.variant;
    }
    NSInteger status = 0;
    NSURL *masterFinalURL = nil;
    NSData *data = JFFetch(context, context.master, 30, &status, &masterFinalURL);
    NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (status != 200 || !text) return nil;
    NSURL *masterBaseURL = masterFinalURL ? masterFinalURL : context.master;
    BOOL isMediaPlaylist = [text rangeOfString:@"#EXTINF:"].location != NSNotFound
        && [text rangeOfString:@"#EXT-X-STREAM-INF:"].location == NSNotFound;
    NSURL *resolved = isMediaPlaylist ? masterBaseURL : nil;
    if (!resolved) {
        for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([trimmed length] && ![trimmed hasPrefix:@"#"]) {
                resolved = [[NSURL URLWithString:trimmed relativeToURL:masterBaseURL] absoluteURL];
                break;
            }
        }
    }
    if (!JFContextAllowsURL(context, resolved)) return nil;
    @synchronized (context) {
        if (context.cancelled) return nil;
        if (!context.variant) context.variant = resolved;
        return context.variant;
    }
}

static NSString *JFTokenForURL(JFProxyContext *context, NSURL *url) {
    NSString *key = [url absoluteString];
    @synchronized (context) {
        NSString *token = [context.tokensByURL objectForKey:key];
        if (!token) {
            token = JFUUID();
            [context.tokensByURL setObject:token forKey:key];
            [context.urlsByToken setObject:url forKey:token];
        }
        return token;
    }
}

static void JFPruneTokens(JFProxyContext *context, NSArray *segments) {
    NSMutableSet *keep = [NSMutableSet set];
    NSUInteger first = [segments count] > kWindow * 2 ? [segments count] - kWindow * 2 : 0;
    @synchronized (context) {
        for (NSUInteger i = first; i < [segments count]; i++) {
            NSString *key = [[[segments objectAtIndex:i] objectForKey:@"url"] absoluteString];
            NSString *token = [context.tokensByURL objectForKey:key];
            if (token) [keep addObject:token];
        }
        for (NSString *key in [context.tokensByURL allKeys]) {
            NSString *token = [context.tokensByURL objectForKey:key];
            if (![keep containsObject:token]) {
                [context.tokensByURL removeObjectForKey:key];
                [context.urlsByToken removeObjectForKey:token];
            }
        }
    }
}

static void JFAnswerPlaylist(JFProxyContext *context, int fd, BOOL head) {
    NSURL *variant = JFVariantURL(context);
    NSInteger status = 0;
    NSURL *variantFinalURL = nil;
    NSData *data = variant ? JFFetch(context, variant, 90, &status, &variantFinalURL) : nil;  // the server may hold this back
    NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (status != 200 || !text) {
        JFReply(fd, 502, @"text/plain", [NSData data], head);
        return;
    }

    NSURL *variantBaseURL = variantFinalURL ? variantFinalURL : variant;
    NSMutableArray *segments = [NSMutableArray array];
    NSMutableArray *pendingTags = [NSMutableArray array];
    NSMutableArray *globalTags = [NSMutableArray array];
    NSString *pendingExtinf = nil;
    long long sequence = 0, discontinuitySequence = 0;
    NSInteger targetDuration = 0;
    BOOL hasDiscontinuitySequence = NO, endList = NO, malformed = NO, unsupported = NO;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![trimmed length]) continue;
        if ([trimmed hasPrefix:@"#EXT-X-TARGETDURATION:"]) {
            targetDuration = [[trimmed substringFromIndex:[@"#EXT-X-TARGETDURATION:" length]] intValue];
        } else if ([trimmed hasPrefix:@"#EXT-X-MEDIA-SEQUENCE:"]) {
            sequence = [[trimmed substringFromIndex:[@"#EXT-X-MEDIA-SEQUENCE:" length]] longLongValue];
        } else if ([trimmed hasPrefix:@"#EXT-X-DISCONTINUITY-SEQUENCE:"]) {
            discontinuitySequence = [[trimmed substringFromIndex:[@"#EXT-X-DISCONTINUITY-SEQUENCE:" length]] longLongValue];
            hasDiscontinuitySequence = YES;
        } else if ([trimmed isEqualToString:@"#EXT-X-ENDLIST"]) {
            endList = YES;
        } else if ([trimmed hasPrefix:@"#EXT-X-PLAYLIST-TYPE:"]
                   || [trimmed isEqualToString:@"#EXT-X-INDEPENDENT-SEGMENTS"]
                   || [trimmed hasPrefix:@"#EXT-X-ALLOW-CACHE:"]) {
            [globalTags addObject:trimmed];
        } else if ([trimmed hasPrefix:@"#EXT-X-KEY:"]
                   || [trimmed hasPrefix:@"#EXT-X-MAP:"]
                   || [trimmed hasPrefix:@"#EXT-X-BYTERANGE:"]) {
            // Do not emit a playlist with broken encryption, initialization, or byte-range semantics.
            unsupported = YES;
            break;
        } else if ([trimmed hasPrefix:@"#EXT-X-VERSION:"] || [trimmed isEqualToString:@"#EXTM3U"]) {
            continue;  // the header and version 3 are emitted below
        } else if ([trimmed hasPrefix:@"#EXTINF:"]) {
            pendingExtinf = trimmed;
        } else if ([trimmed hasPrefix:@"#"]) {
            [pendingTags addObject:trimmed];
        } else {
            if (!pendingExtinf) {
                malformed = YES;
                break;
            }
            NSURL *piece = [[NSURL URLWithString:trimmed relativeToURL:variantBaseURL] absoluteURL];
            if (!JFContextAllowsURL(context, piece)) {
                malformed = YES;
                break;
            }
            NSString *value = [pendingExtinf substringFromIndex:[@"#EXTINF:" length]];
            NSRange comma = [value rangeOfString:@","];
            if (comma.location != NSNotFound) value = [value substringToIndex:comma.location];
            NSDictionary *segment = [NSDictionary dictionaryWithObjectsAndKeys:
                piece, @"url", pendingExtinf, @"extinf",
                [NSNumber numberWithDouble:[value doubleValue]], @"duration",
                [NSArray arrayWithArray:pendingTags], @"tags",
                [NSNumber numberWithBool:[pendingTags containsObject:@"#EXT-X-DISCONTINUITY"]], @"discontinuity", nil];
            [segments addObject:segment];
            pendingExtinf = nil;
            [pendingTags removeAllObjects];
        }
    }
    if (unsupported || malformed || pendingExtinf || ![segments count]) {
        JFReply(fd, 502, @"text/plain", [NSData data], head);
        return;
    }

    NSUInteger first = [segments count] > kWindow ? [segments count] - kWindow : 0;
    double longest = 0;
    for (NSDictionary *segment in segments) {
        longest = MAX(longest, [[segment objectForKey:@"duration"] doubleValue]);
    }
    NSInteger outputTarget = MAX(targetDuration, (NSInteger)ceil(longest));
    if (outputTarget <= 0) outputTarget = 3;
    NSMutableString *out = [NSMutableString stringWithFormat:@"#EXTM3U\n#EXT-X-VERSION:3\n"];
    for (NSString *tag in globalTags) [out appendFormat:@"%@\n", tag];
    [out appendFormat:@"#EXT-X-TARGETDURATION:%d\n", (int)outputTarget];
    [out appendFormat:@"#EXT-X-MEDIA-SEQUENCE:%lld\n", sequence + (long long)first];
    long long droppedDiscontinuities = 0;
    for (NSUInteger i = 0; i < first; i++) {
        if ([[[segments objectAtIndex:i] objectForKey:@"discontinuity"] boolValue]) droppedDiscontinuities++;
    }
    if (hasDiscontinuitySequence || droppedDiscontinuities) {
        [out appendFormat:@"#EXT-X-DISCONTINUITY-SEQUENCE:%lld\n",
         discontinuitySequence + droppedDiscontinuities];
    }
    for (NSUInteger i = first; i < [segments count]; i++) {
        NSDictionary *segment = [segments objectAtIndex:i];
        for (NSString *tag in [segment objectForKey:@"tags"]) [out appendFormat:@"%@\n", tag];
        [out appendFormat:@"%@\n", [segment objectForKey:@"extinf"]];
        NSString *token = JFTokenForURL(context, [segment objectForKey:@"url"]);
        [out appendFormat:@"/%@/s/%@.ts\n", context.capability, token];
    }
    JFPruneTokens(context, segments);
    if (endList) [out appendString:@"#EXT-X-ENDLIST\n"];
    if (JFContextCancelled(context)) return;
    JFReply(fd, 200, @"application/vnd.apple.mpegurl", [out dataUsingEncoding:NSUTF8StringEncoding], head);
}

static void JFAnswerPiece(JFProxyContext *context, int fd, NSString *token, BOOL head) {
    NSURL *url = nil;
    @synchronized (context) {
        url = [context.urlsByToken objectForKey:token];
    }
    if (!url || JFContextCancelled(context)) {
        JFReply(fd, 404, @"text/plain", [NSData data], head);
        return;
    }
    NSInteger status = 0;
    NSData *data = JFFetch(context, url, 60, &status, NULL);
    if (!data || status != 200) {
        JFReply(fd, 502, @"text/plain", [NSData data], head);
        return;
    }
    JFReply(fd, 200, @"video/mp2t", data, head);
}

static void JFAnswer(JFProxyContext *context, int fd) {
    char buffer[8192];
    if (JFReadRequest(fd, buffer, sizeof(buffer)) < 0) return;
    char method[8], target[4096];
    if (sscanf(buffer, "%7s %4095s", method, target) != 2) {
        JFReply(fd, 400, @"text/plain", [NSData data], NO);
        return;
    }
    BOOL head = strcmp(method, "HEAD") == 0;
    if (strcmp(method, "GET") != 0 && !head) {
        JFReply(fd, 405, @"text/plain", [NSData data], NO);
        return;
    }
    NSString *path = [NSString stringWithUTF8String:target];
    path = [[path componentsSeparatedByString:@"?"] objectAtIndex:0];
    NSString *prefix = [NSString stringWithFormat:@"/%@/", context.capability];
    if (![path hasPrefix:prefix]) {
        JFReply(fd, 404, @"text/plain", [NSData data], head);
        return;
    }
    NSString *route = [path substringFromIndex:[prefix length]];
    if ([route isEqualToString:@"live.m3u8"]) {
        JFAnswerPlaylist(context, fd, head);
    } else if ([route hasPrefix:@"s/"] && [route hasSuffix:@".ts"] && [route length] > 5) {
        NSString *token = [route substringWithRange:NSMakeRange(2, [route length] - 5)];
        JFAnswerPiece(context, fd, token, head);
    } else {
        JFReply(fd, 404, @"text/plain", [NSData data], head);
    }
}

@implementation JFLiveProxy

+ (NSURL *)startWithMasterURL:(NSURL *)master {
    @synchronized (self) {
        JFCancelContext(gContext);
        gContext = nil;
        if (!master) return nil;
        JFProxyContext *context = [[JFProxyContext alloc] init];
        context.master = master;
        if (!JFContextAllowsURL(context, master)) return nil;

        int listener = socket(AF_INET, SOCK_STREAM, 0);
        if (listener < 0) return nil;
        struct sockaddr_in address;
        memset(&address, 0, sizeof(address));
        address.sin_len = sizeof(address);
        address.sin_family = AF_INET;
        address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        socklen_t size = sizeof(address);
        if (bind(listener, (struct sockaddr *)&address, size) != 0 || listen(listener, 8) != 0
            || getsockname(listener, (struct sockaddr *)&address, &size) != 0) {
            close(listener);
            return nil;
        }
        context.listener = listener;
        context.localURL = [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%d/%@/live.m3u8",
                                                 ntohs(address.sin_port), context.capability]];
        context.acceptQueue = [[NSOperationQueue alloc] init];
        [context.acceptQueue setMaxConcurrentOperationCount:1];
        context.clientQueue = [[NSOperationQueue alloc] init];
        [context.clientQueue setMaxConcurrentOperationCount:2];
        context.acceptOwnsListener = YES;
        gContext = context;

        [context.acceptQueue addOperationWithBlock:^{
            for (;;) {
                if (JFContextCancelled(context)) break;
                if ([context.clientQueue operationCount] >= kMaxPendingClients) {
                    usleep(10000);
                    continue;
                }
                int client = accept(listener, NULL, NULL);
                if (client < 0) break;
                int on = 1;
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
                struct timeval timeout;
                timeout.tv_sec = 20;
                timeout.tv_usec = 0;
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
                timeout.tv_sec = 30;
                setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
                NSNumber *clientNumber = [NSNumber numberWithInt:client];
                BOOL registered = NO;
                @synchronized (context) {
                    if (!context.cancelled) {
                        [context.clients addObject:clientNumber];
                        registered = YES;
                    }
                }
                if (!registered) {
                    close(client);
                    if (JFContextCancelled(context)) break;
                    continue;
                }
                [context.clientQueue addOperationWithBlock:^{
                    @autoreleasepool {
                        if (!JFContextCancelled(context)) JFAnswer(context, client);
                        @synchronized (context) {
                            [context.clients removeObject:clientNumber];
                        }
                        close(client);
                    }
                }];
            }
            @synchronized (context) {
                context.listener = -1;
                context.acceptOwnsListener = NO;
            }
            close(listener);
        }];
        return context.localURL;
    }
}

+ (void)stop {
    @synchronized (self) {
        JFCancelContext(gContext);
        gContext = nil;
    }
}

@end
