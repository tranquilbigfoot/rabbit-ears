#import "JFLocalServer.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>

static int gListener = -1;

static void JFSend(int fd, const void *bytes, size_t length) {
    const char *p = bytes;
    while (length > 0) {
        ssize_t n = send(fd, p, length, 0);
        if (n <= 0) return;  // the player hung up
        p += n;
        length -= (size_t)n;
    }
}

static void JFAnswer(int fd, NSString *folder) {
    char buffer[4096];
    ssize_t n = recv(fd, buffer, sizeof(buffer) - 1, 0);
    if (n <= 0) return;
    buffer[n] = 0;

    char method[8], target[1024];
    if (sscanf(buffer, "%7s %1023s", method, target) != 2) return;
    NSString *path = [NSString stringWithUTF8String:target];
    path = [[path componentsSeparatedByString:@"?"] objectAtIndex:0];

    NSData *file = nil;
    if (path && [path rangeOfString:@".."].location == NSNotFound) {
        file = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:path]
                                      options:NSDataReadingMappedIfSafe error:NULL];
    }
    if (!file) {
        const char *missing = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        JFSend(fd, missing, strlen(missing));
        return;
    }

    // Honour "Range: bytes=a-b", which the player may ask for.
    unsigned long long first = 0, last = [file length] ? [file length] - 1 : 0;
    BOOL partial = NO;
    const char *range = strcasestr(buffer, "\r\nRange: bytes=");
    if (range) {
        unsigned long long a = 0, b = 0;
        int got = sscanf(range + strlen("\r\nRange: bytes="), "%llu-%llu", &a, &b);
        if (got >= 1 && a < [file length]) {
            first = a;
            if (got == 2 && b >= a && b < last) last = b;
            partial = YES;
        }
    }
    unsigned long long length = [file length] ? last - first + 1 : 0;

    NSString *type = [path hasSuffix:@".m3u8"] ? @"application/vnd.apple.mpegurl" : @"video/mp2t";
    NSMutableString *head = [NSMutableString stringWithFormat:
        @"HTTP/1.1 %@\r\nContent-Type: %@\r\nContent-Length: %llu\r\nAccept-Ranges: bytes\r\nConnection: close\r\n",
        partial ? @"206 Partial Content" : @"200 OK", type, length];
    if (partial) {
        [head appendFormat:@"Content-Range: bytes %llu-%llu/%llu\r\n",
         first, last, (unsigned long long)[file length]];
    }
    [head appendString:@"\r\n"];
    JFSend(fd, [head UTF8String], strlen([head UTF8String]));
    if (strcmp(method, "HEAD") != 0) JFSend(fd, (const char *)[file bytes] + first, (size_t)length);
}

@implementation JFLocalServer

+ (int)serveFolder:(NSString *)folder {
    // A fresh socket each time: iOS may have reclaimed the old one while the app was suspended.
    if (gListener >= 0) {
        shutdown(gListener, SHUT_RDWR);
        close(gListener);
        gListener = -1;
    }
    int listener = socket(AF_INET, SOCK_STREAM, 0);
    if (listener < 0) return 0;

    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_len = sizeof(address);
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);  // never visible on the network
    socklen_t size = sizeof(address);
    if (bind(listener, (struct sockaddr *)&address, size) != 0 || listen(listener, 8) != 0
        || getsockname(listener, (struct sockaddr *)&address, &size) != 0) {
        close(listener);
        return 0;
    }
    gListener = listener;

    NSString *root = [folder copy];
    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_async(queue, ^{
        for (;;) {
            int client = accept(listener, NULL, NULL);
            if (client < 0) break;  // closed by the next call
            int on = 1;
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
            dispatch_async(queue, ^{
                @autoreleasepool { JFAnswer(client, root); }
                close(client);
            });
        }
    });
    return ntohs(address.sin_port);
}

@end
