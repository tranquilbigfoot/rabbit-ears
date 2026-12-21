#import <UIKit/UIKit.h>

// One table view controller used for the library (movies / series / albums),
// a series' episode list and an album's track list.
@interface ItemListViewController : UITableViewController

- (id)initForLibrary;
- (id)initForSeries:(NSDictionary *)series;
- (id)initForMovie:(NSDictionary *)movie;
- (id)initForCollection:(NSDictionary *)collection;
- (id)initForPlaylist:(NSDictionary *)playlist;
- (id)initForAlbum:(NSDictionary *)album;
- (id)initForArtist:(NSDictionary *)artist;
- (id)initForView:(NSDictionary *)view;   // one library, from "My Media"

@end
