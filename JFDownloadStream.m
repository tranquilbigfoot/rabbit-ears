#import "JFDownloadStream.h"

static NSInteger JFStreamPort(NSURL *url) {
    if ([url port]) return [[url port] intValue];
    return [[[url scheme] lowercaseString] isEqualToString:@"https"] ? 443 : 80;
}

static BOOL JFStreamSameOrigin(NSURL *first, NSURL *second) {
    if (!first || !second) return NO;
    NSString *firstScheme = [[first scheme] lowercaseString];
    NSString *secondScheme = [[second scheme] lowercaseString];
    if ((![firstScheme isEqualToString:@"http"] && ![firstScheme isEqualToString:@"https"])
        || ![firstScheme isEqualToString:secondScheme]) return NO;
    NSString *firstHost = [[first host] lowercaseString];
    NSString *secondHost = [[second host] lowercaseString];
    return [firstHost length] && [firstHost isEqualToString:secondHost]
        && JFStreamPort(first) == JFStreamPort(second);
}

@interface JFDownloadStream () <NSURLConnectionDataDelegate>
@end

@implementation JFDownloadStream {
    NSURL *_url;
    NSString *_destinationPath;
    NSString *_temporaryPath;
    NSURLConnection *_connection;
    NSFileHandle *_file;
    JFDownloadStreamCompletion _completion;
    unsigned long long _maximumBytes;
    unsigned long long _bytesWritten;
    BOOL _cancelled;
    BOOL _finished;
}

- (id)initWithURL:(NSURL *)url destinationPath:(NSString *)path
       completion:(JFDownloadStreamCompletion)completion {
    self = [super init];
    if (!self) return nil;
    if (!JFStreamSameOrigin(url, url) || ![path length] || !completion) return nil;
    _url = [url copy];
    _destinationPath = [path copy];
    _temporaryPath = [path stringByAppendingString:@".part"];
    _completion = [completion copy];

    NSFileManager *files = [[NSFileManager alloc] init];
    [files removeItemAtPath:_temporaryPath error:NULL];
    if (![files createFileAtPath:_temporaryPath contents:nil attributes:nil]) return nil;
    _file = [NSFileHandle fileHandleForWritingAtPath:_temporaryPath];
    if (!_file) {
        [files removeItemAtPath:_temporaryPath error:NULL];
        return nil;
    }
    return self;
}

- (BOOL)start {
    if (_cancelled || _finished || _connection) return NO;
    NSURLRequest *request = [NSURLRequest requestWithURL:_url
                                             cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                         timeoutInterval:90];
    // JFDownloads starts this on the main thread, whose run loop services the delegate callbacks.
    _connection = [[NSURLConnection alloc] initWithRequest:request delegate:self startImmediately:YES];
    return _connection != nil;
}

- (void)cancel {
    if (_finished) return;
    _cancelled = YES;
    _finished = YES;
    [_connection cancel];
    _connection = nil;
    [_file closeFile];
    _file = nil;
    [[NSFileManager defaultManager] removeItemAtPath:_temporaryPath error:NULL];
    _completion = nil;
}

- (NSError *)errorWithDescription:(NSString *)description code:(NSInteger)code {
    return [self errorWithDescription:description code:code underlyingError:nil];
}

- (NSError *)errorWithDescription:(NSString *)description code:(NSInteger)code
                  underlyingError:(NSError *)underlyingError {
    if (!description) description = @"The download failed.";
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:description
                                                                    forKey:NSLocalizedDescriptionKey];
    if (underlyingError) [info setObject:underlyingError forKey:NSUnderlyingErrorKey];
    return [NSError errorWithDomain:@"JFDownloadStream" code:code userInfo:info];
}

- (void)finishWithError:(NSError *)error {
    if (_cancelled || _finished) return;
    _finished = YES;
    [_connection cancel];
    _connection = nil;
    [_file closeFile];
    _file = nil;
    if (error) [[NSFileManager defaultManager] removeItemAtPath:_temporaryPath error:NULL];
    JFDownloadStreamCompletion done = _completion;
    _completion = nil;
    if (done) done(error);
}

- (NSURLRequest *)connection:(NSURLConnection *)connection
             willSendRequest:(NSURLRequest *)request
            redirectResponse:(NSURLResponse *)redirectResponse {
    if (!JFStreamSameOrigin(_url, [request URL])) {
        [self finishWithError:[self errorWithDescription:
            @"The server redirected the download to another origin." code:-1]];
        return nil;
    }
    return request;
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if (_cancelled || _finished) return;
    if (!JFStreamSameOrigin(_url, [response URL])) {
        [self finishWithError:[self errorWithDescription:
            @"The server returned a response from another origin." code:-1]];
        return;
    }
    if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
        [self finishWithError:[self errorWithDescription:@"The server returned an invalid response." code:-1]];
        return;
    }
    NSInteger status = [(NSHTTPURLResponse *)response statusCode];
    if (status != 200) {
        [self finishWithError:[self errorWithDescription:
                               [NSString stringWithFormat:@"Server returned HTTP %d.", (int)status]
                                                  code:status]];
        return;
    }
    // A redirect can produce more than one response; never append a new response to an old body.
    [_file truncateFileAtOffset:0];
    [_file seekToFileOffset:0];
    _bytesWritten = 0;
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    if (_cancelled || _finished) return;
    if (_maximumBytes && (_bytesWritten > _maximumBytes
                          || [data length] > _maximumBytes - _bytesWritten)) {
        [self finishWithError:[self errorWithDescription:@"Not enough space on the iPad." code:-4]];
        return;
    }
    @try {
        [_file writeData:data];
        _bytesWritten += [data length];
    } @catch (NSException *exception) {
        [self finishWithError:[self errorWithDescription:[exception reason] code:-2]];
    }
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    [self finishWithError:error];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    if (_cancelled || _finished) return;
    if (_bytesWritten == 0) {
        [self finishWithError:[self errorWithDescription:@"The server returned an empty file." code:-5]];
        return;
    }
    [_file closeFile];
    _file = nil;
    NSError *error = nil;
    NSFileManager *files = [[NSFileManager alloc] init];
    NSURL *destination = [NSURL fileURLWithPath:_destinationPath];
    NSURL *temporary = [NSURL fileURLWithPath:_temporaryPath];
    BOOL moved = NO;
    if ([files fileExistsAtPath:_destinationPath]) {
        moved = [files replaceItemAtURL:destination withItemAtURL:temporary
                        backupItemName:nil options:0 resultingItemURL:NULL error:&error];
    } else {
        moved = [files moveItemAtPath:_temporaryPath toPath:_destinationPath error:&error];
    }
    if (!moved) {
        NSString *description = error
            ? [NSString stringWithFormat:@"Could not save the download: %@", [error localizedDescription]]
            : @"Could not save the download.";
        [self finishWithError:[self errorWithDescription:description code:-3 underlyingError:error]];
        return;
    }
    [self finishWithError:nil];
}

- (void)dealloc {
    [_connection cancel];
    [_file closeFile];
}

@end
