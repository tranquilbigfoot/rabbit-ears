#import <Foundation/Foundation.h>

typedef void (^JFDownloadStreamCompletion)(NSError *error);

// Streams one HTTP resource to a temporary file and moves it into place only after success.
// Start and cancellation are intended to be called on the main thread, like the rest of JFDownloads.
@interface JFDownloadStream : NSObject
@property (nonatomic) unsigned long long maximumBytes;  // zero means unlimited
- (id)initWithURL:(NSURL *)url destinationPath:(NSString *)path
       completion:(JFDownloadStreamCompletion)completion;
- (BOOL)start;
// Cancels without invoking the completion block and removes the partial file.
- (void)cancel;
@end
