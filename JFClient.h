#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

typedef void (^JFCompletion)(id result, NSError *error);

extern NSString *const JFClientSessionChanged;
// Posted synchronously before credentials change, while the previous session can still be stopped.
extern NSString *const JFClientSessionWillChange;

// Minimal Jellyfin API client. Uses only APIs available on iOS 5
// (NSURLConnection, NSJSONSerialization) and avoids dictionary subscripting.
@interface JFClient : NSObject

@property (nonatomic, copy) NSString *baseURL;   // e.g. http://192.168.1.10:8096
@property (nonatomic, copy) NSString *token;
@property (nonatomic, copy) NSString *userId;

+ (JFClient *)shared;
+ (NSString *)normalizeServer:(NSString *)input;

- (void)loadSaved;
- (BOOL)isLoggedIn;
- (NSString *)accountKey;   // normalized server + user ID, or nil when logged out
- (void)logout;
// Invalidates pending sign-in/Quick Connect callbacks without clearing an already committed session.
- (void)cancelAuthentication;

// Quick Connect: start returns Code and Secret; check reports whether the code has been approved.
- (void)startQuickConnectWithServer:(NSString *)server completion:(JFCompletion)done;
- (void)checkQuickConnect:(NSString *)secret completion:(JFCompletion)done;
- (void)loginWithQuickConnect:(NSString *)secret completion:(JFCompletion)done;

- (void)loginWithServer:(NSString *)server
                   user:(NSString *)user
               password:(NSString *)password
             completion:(JFCompletion)done;

// types: @"Movie", @"Series" or @"Movie,Series". Result: NSArray of item dictionaries.
- (void)fetchLibraryOfTypes:(NSString *)types completion:(JFCompletion)done;

// Items of the given types whose titles match. Result: NSArray of item dictionaries.
- (void)searchFor:(NSString *)term types:(NSString *)types completion:(JFCompletion)done;

// Result: NSArray of track dictionaries, in disc and track order.
- (void)fetchTracksForAlbum:(NSString *)albumId completion:(JFCompletion)done;

// The original file if iOS 5 can play it, otherwise an MP3 HLS transcode.
- (NSURL *)audioURLForTrack:(NSDictionary *)track;

// Result: NSArray of episode dictionaries, in order.
- (void)fetchEpisodesForSeries:(NSString *)seriesId completion:(JFCompletion)done;

// Home page rows. Each result is an NSArray of item dictionaries.
- (void)fetchResumeWithCompletion:(JFCompletion)done;
- (void)fetchNextUpWithCompletion:(JFCompletion)done;
- (void)fetchLatestInView:(NSString *)viewId completion:(JFCompletion)done;

// The user's libraries, and everything of the given types in one of them.
// Album artists (pass a term to search them, or nil), and one artist's albums.
- (void)fetchArtistsMatching:(NSString *)term completion:(JFCompletion)done;
- (void)fetchAlbumsByArtist:(NSString *)artistId completion:(JFCompletion)done;

- (void)fetchServerVersionWithCompletion:(JFCompletion)done;
- (void)fetchItem:(NSString *)itemId completion:(JFCompletion)done;   // everything about one item
// Movies or shows, sorted and filtered by the server. viewId, genre and year may be nil.
- (void)fetchItemsOfTypes:(NSString *)types inView:(NSString *)viewId sortBy:(NSString *)sortBy
               descending:(BOOL)descending genre:(NSString *)genre year:(NSString *)year
                unwatched:(BOOL)unwatched completion:(JFCompletion)done;
// kind is @"Genres" or @"Years"; calls back with an array of names.
- (void)fetchNamesOfKind:(NSString *)kind types:(NSString *)types inView:(NSString *)viewId
              completion:(JFCompletion)done;
- (void)setFavorite:(BOOL)favorite itemId:(NSString *)itemId completion:(JFCompletion)done;
- (void)fetchFavoritesOfTypes:(NSString *)types completion:(JFCompletion)done;
// Playlists. Entries carry PlaylistItemId, which is what removal takes.
- (void)fetchPlaylistsWithCompletion:(JFCompletion)done;
- (void)fetchPlaylistItems:(NSString *)playlistId completion:(JFCompletion)done;
- (void)addItemId:(NSString *)itemId toPlaylist:(NSString *)playlistId completion:(JFCompletion)done;
- (void)createPlaylistNamed:(NSString *)name itemId:(NSString *)itemId mediaType:(NSString *)mediaType
                 completion:(JFCompletion)done;
- (void)removeEntry:(NSString *)entryId fromPlaylist:(NSString *)playlistId completion:(JFCompletion)done;
- (void)fetchItemsInCollection:(NSString *)collectionId completion:(JFCompletion)done;
- (void)fetchViewsWithCompletion:(JFCompletion)done;
- (void)fetchItemsInView:(NSString *)viewId types:(NSString *)types completion:(JFCompletion)done;

// type: @"Primary" (poster or episode still) or @"Backdrop".
- (void)loadImageOfType:(NSString *)type itemId:(NSString *)itemId maxWidth:(int)width
              maxHeight:(int)height completion:(void (^)(UIImage *image))done;

- (void)loadPosterForItemId:(NSString *)itemId completion:(void (^)(UIImage *image))done;
- (void)loadImageForItemId:(NSString *)itemId size:(int)size completion:(void (^)(UIImage *image))done;

// HLS URL transcoded to something the iPad 1 can decode (H.264 Main 3.1, AAC stereo).
// playSessionId ties the server's transcode to the playback reports below.
// An item may carry the chosen audio and subtitle tracks under JFStreamParams.
- (NSURL *)streamURLForItem:(NSDictionary *)item playSessionId:(NSString *)playSessionId;

// Where the server hands out an item's text subtitle (JFSubtitle, JFSourceId) as SubRip, or nil.
- (NSURL *)subtitleURLForItem:(NSDictionary *)item;

// The item's media source, listing its tracks and the server's default choice.
- (void)fetchMediaSourceForItemId:(NSString *)itemId completion:(JFCompletion)done;

// Live TV: the channels, each with the programme on now, and the stream details for one channel.
- (void)fetchLiveChannelsWithCompletion:(JFCompletion)done;
// The next twelve hours: each channel followed by its programmes (each carries its channel as "JFChannel").
// Tells the server to stop converting a stream now, rather than when it notices nobody is watching.
- (void)stopEncodingForPlaySession:(NSString *)playSessionId completion:(JFCompletion)done;
- (void)fetchLiveGuideWithCompletion:(JFCompletion)done;
- (void)fetchLiveSourceForChannel:(NSString *)channelId completion:(JFCompletion)done;

typedef enum { JFPlaybackStarted, JFPlaybackProgress, JFPlaybackStopped } JFPlaybackEvent;

// Tells the server where playback is. It saves the resume position and, near the end, marks the item watched.
- (void)reportPlayback:(JFPlaybackEvent)event
                itemId:(NSString *)itemId
         playSessionId:(NSString *)playSessionId
              position:(NSTimeInterval)seconds
                paused:(BOOL)paused
            completion:(JFCompletion)done;

- (void)setPlayed:(BOOL)played itemId:(NSString *)itemId completion:(JFCompletion)done;

@end
