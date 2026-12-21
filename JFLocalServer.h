#import <Foundation/Foundation.h>

// A very small web server, reachable only from the iPad itself, that hands downloaded
// HLS files to the system player. The player can't read a local playlist directly.
@interface JFLocalServer : NSObject
// (Re)starts serving the folder and returns the port, or 0 on failure.
+ (int)serveFolder:(NSString *)folder;
@end
