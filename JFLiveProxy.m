#import "JFLiveProxy.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <unistd.h>

static const int kWindow = 6;  // pieces listed at a time, about 18 seconds

static int gListener = -1;
static NSURL *gMaster, *gVariant;

static void JFSendAll(int fd, const void *bytes, size_t length) {
    const char *p = bytes;
    while (length > 0) {
        ssize_t n = send(fd, p, length, 0);
        if (n <= 0) return;
        p += n;
        length -= (size_t)n;
    }
}

static void JFReply(int fd, int code, NSString *type, NSData *body) {
    NSString *head = [NSString stringWithFormat:
        @"HTTP/1.1 %d %@\r\nContent-Type: %@\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
        code, code == 200 ? @"OK" : @"Error", type, (unsigned long)[body length]];
    JFSendAll(fd, [head UTF8String], strlen([head UTF8String]));
    JFSendAll(fd, [body bytes], [body length]);
}

static NSData *JFFetch(NSURL *url, NSTimeInterval timeout, NSInteger *status) {
    NSURLRequest *req = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                     timeoutInterval:timeout];
    NSHTTPURLResponse *resp = nil;
    NSData *data = [NSURLConnection sendSynchronousRequest:req returningResponse:&resp error:NULL];
    if (status) *status = resp ? [resp statusCode] : 0;
    return data;
}

static NSString *JFEscape(NSString *s) {
    return (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(
        NULL, (__bridge CFStringRef)s, NULL, CFSTR("!*'();:@&=+$,/?%#[]"), kCFStringEncodingUTF8);
}

// The upstream media playlist, found from the master the first time it is needed.
static NSURL *JFVariantURL(void) {
    if (gVariant) return gVariant;
    NSData *master = JFFetch(gMaster, 30, NULL);
    NSString *text = master ? [[NSString alloc] initWithData:master encoding:NSUTF8StringEncoding] : nil;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *l = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([l length] && ![l hasPrefix:@"#"]) {
            gVariant = [[NSURL URLWithString:l relativeToURL:gMaster] absoluteURL];
            break;
        }
    }
    return gVariant;
}

static void JFAnswerPlaylist(int fd) {
    NSURL *variant = JFVariantURL();
    NSInteger status = 0;
    NSData *data = variant ? JFFetch(variant, 90, &status) : nil;  // the server holds this back until it has a head start
    NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (!text) {
        JFReply(fd, 502, @"text/plain", [NSData data]);
        return;
    }
    long sequence = 0;
    NSMutableArray *durations = [NSMutableArray array], *paths = [NSMutableArray array];
    NSString *pending = nil;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *l = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([l hasPrefix:@"#EXT-X-MEDIA-SEQUENCE:"]) sequence = [[l substringFromIndex:22] integerValue];
        else if ([l hasPrefix:@"#EXTINF:"]) pending = [[l substringFromIndex:8] stringByReplacingOccurrencesOfString:@"," withString:@""];
        else if ([l length] && ![l hasPrefix:@"#"] && pending) {
            [durations addObject:pending];
            [paths addObject:l];
            pending = nil;
        }
    }
    NSUInteger first = [paths count] > (NSUInteger)kWindow ? [paths count] - kWindow : 0;
    NSMutableString *out = [NSMutableString stringWithFormat:
        @"#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:3\n#EXT-X-MEDIA-SEQUENCE:%ld\n", sequence + (long)first];
    for (NSUInteger i = first; i < [paths count]; i++) {
        NSURL *piece = [[NSURL URLWithString:[paths objectAtIndex:i] relativeToURL:variant] absoluteURL];
        [out appendFormat:@"#EXTINF:%@,\n/s?u=%@\n", [durations objectAtIndex:i], JFEscape([piece absoluteString])];
    }
    JFReply(fd, 200, @"application/vnd.apple.mpegurl", [out dataUsingEncoding:NSUTF8StringEncoding]);
}

static void JFAnswerPiece(int fd, NSString *target) {
    NSString *encoded = [target substringFromIndex:[@"/s?u=" length]];
    NSString *upstream = [encoded stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    NSURL *url = upstream ? [NSURL URLWithString:upstream] : nil;
    NSInteger status = 0;
    NSData *data = url ? JFFetch(url, 60, &status) : nil;
    if (!data || status != 200) {
        JFReply(fd, 502, @"text/plain", [NSData data]);
        return;
    }
    JFReply(fd, 200, @"video/mp2t", data);
}

static void JFAnswer(int fd) {
    char buffer[4096];
    ssize_t n = recv(fd, buffer, sizeof(buffer) - 1, 0);
    if (n <= 0) return;
    buffer[n] = 0;
    char method[8], target[3072];
    if (sscanf(buffer, "%7s %3071s", method, target) != 2) return;
    NSString *path = [NSString stringWithUTF8String:target];
    if ([path hasPrefix:@"/live.m3u8"]) JFAnswerPlaylist(fd);
    else if ([path hasPrefix:@"/s?u="]) JFAnswerPiece(fd, path);
    else JFReply(fd, 404, @"text/plain", [NSData data]);
}

@implementation JFLiveProxy

+ (NSURL *)startWithMasterURL:(NSURL *)master {
    @synchronized (self) {
        gMaster = master;
        gVariant = nil;
    }
    if (gListener >= 0) {
        shutdown(gListener, SHUT_RDWR);
        close(gListener);
        gListener = -1;
    }
    int listener = socket(AF_INET, SOCK_STREAM, 0);
    if (listener < 0) return nil;
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_len = sizeof(address);
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);  // never visible on the network
    socklen_t size = sizeof(address);
    if (bind(listener, (struct sockaddr *)&address, size) != 0 || listen(listener, 8) != 0
        || getsockname(listener, (struct sockaddr *)&address, &size) != 0) {
        close(listener);
        return nil;
    }
    gListener = listener;
    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_async(queue, ^{
        for (;;) {
            int client = accept(listener, NULL, NULL);
            if (client < 0) break;  // closed by the next call
            int on = 1;
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
            dispatch_async(queue, ^{
                @autoreleasepool { JFAnswer(client); }
                close(client);
            });
        }
    });
    return [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%d/live.m3u8", ntohs(address.sin_port)]];
}

@end
