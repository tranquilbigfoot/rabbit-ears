#import "ItemListViewController.h"
#import "JFClient.h"
#import "JFPrefs.h"
#import "JFUpNext.h"
#import "JFGuideView.h"
#import "JFLiveProxy.h"
#import "JFDetailView.h"
#import "JFBrowseBar.h"
#import "JFPlaylistPicker.h"
#import "JFSettingsViewController.h"
#import "JFPlayer.h"
#import "NowPlayingViewController.h"
#import "JFPosterCell.h"
#import "JFDownloads.h"
#import "JFOptionsViewController.h"
#import "JFSubtitles.h"
#import <MediaPlayer/MediaPlayer.h>

@interface ItemListViewController () <UIAlertViewDelegate, UISearchBarDelegate, UIActionSheetDelegate, UIGestureRecognizerDelegate>
- (NSUInteger)beginPlaybackIntent;
- (BOOL)canContinuePlaybackIntent:(NSUInteger)generation;
- (void)teardownMoviePlayer;
- (void)invalidatePlaybackForRemoval;
- (void)clientSessionWillChange:(NSNotification *)notification;
- (void)clientSessionChanged:(NSNotification *)notification;
- (void)report:(JFPlaybackEvent)event paused:(BOOL)paused item:(NSDictionary *)item
  playSessionId:(NSString *)playSessionId position:(NSTimeInterval)position completion:(JFCompletion)done;
- (void)removeSubtitles;
@end

// How the screen is showing its items.
typedef enum { JFModeList, JFModeGrid, JFModeHome } JFMode;

// The shapes of picture on the home page.
typedef enum { JFShapeWide, JFShapePoster, JFShapeSquare } JFShape;

static CGSize JFShapeSize(JFShape shape) {
    if (shape == JFShapeWide) return CGSizeMake(240, 135);
    if (shape == JFShapeSquare) return CGSizeMake(160, 160);
    return CGSizeMake(130, 195);
}

// What each kind of library holds, or nil for the kinds this app can't show.
static NSString *JFTypesInView(NSDictionary *view) {
    id kind = [view objectForKey:@"CollectionType"];
    if ([kind isEqual:@"movies"]) return @"Movie";
    if ([kind isEqual:@"tvshows"]) return @"Series";
    if ([kind isEqual:@"music"]) return @"MusicAlbum";
    if ([kind isEqual:@"musicvideos"]) return @"MusicVideo";
    if ([kind isEqual:@"playlists"]) return @"Playlist";
    if ([kind isEqual:@"boxsets"]) return @"BoxSet";
    if ([kind isEqual:@"livetv"]) return @"TvChannel";
    return nil;
}

// The top tabs. Live TV sits before Downloads, and only when the server has it.
enum { JFTabHome, JFTabMovies, JFTabTV, JFTabMusic, JFTabDownloads, JFTabLive };
static NSString *const kHasLiveKey = @"jf_has_live";

static NSDictionary *JFSection(NSString *title, NSArray *items, JFShape shape) {
    return [NSDictionary dictionaryWithObjectsAndKeys:title, @"title", items, @"items",
            [NSNumber numberWithInt:shape], @"shape", nil];
}

@implementation ItemListViewController {
    JFMode _mode;
    NSDictionary *_view;             // the library being browsed, if any
    NSDictionary *_artist;
    UILongPressGestureRecognizer *_rowPress;
    BOOL _hasLive;                   // the server has Live TV, so the tabs include it
    BOOL _preparing;                 // looking up a video's tracks
    JFShape _gridShape;              // posters, or square covers for music
    UISegmentedControl *_musicSwitch; // Albums / Artists, above the Music tab
    UIView *_liveHeader;             // Live TV: the Channels / Guide switch
    UISegmentedControl *_liveSwitch;
    JFGuideView *_guideView;         // Live TV: the timeline guide
    UIView *_musicHeader;
    NSArray *_sections;              // home page rows: dictionaries of title, items, wide
    BOOL _isLibrary;
    JFBrowseBar *_browse;            // sort and filter, for movies and shows
    UIView *_browseHeader;           // the search bar with that under it
    NSDictionary *_playlist;
    NSDictionary *_collection;       // its page: details above a grid of what it holds
    NSDictionary *_series;
    NSArray *_seasons;               // a show's episode list, split: dictionaries of title, start, count
    NSUInteger _season;              // the one being shown
    BOOL _seasonChosen;
    NSDictionary *_movie;            // a movie's own page: no rows, just the details
    JFDetailView *_detail;           // top of a movie's or show's page
    NSDictionary *_album;
    NSArray *_items;
    NSCache *_posters;               // itemId -> UIImage, capped: the iPad 1 has 256 MB of RAM
    NSDictionary *_held;             // item whose poster is being long-pressed
    NSMutableSet *_pending;          // itemIds currently loading
    UIActivityIndicatorView *_spinner;
    UISegmentedControl *_filter;
    UIImage *_placeholder;
    NSUInteger _generation;          // ignores replies to superseded list requests
    BOOL _appeared;
    UISearchBar *_searchBar;         // library only

    // Current playback
    MPMoviePlayerController *_player;
    MPMoviePlayerViewController *_movieController;
    NSUInteger _playbackGeneration;  // invalidates superseded lookups/options/alerts
    NSUInteger _playerGeneration;    // identifies the active player's timer and callbacks
    NSUInteger _resumeGeneration;
    UIAlertView *_resumeAlert;
    BOOL _playbackInvalidated;       // removed or signed out; never revive old callbacks
    NSDictionary *_playing;          // item being played, or waiting on the resume prompt
    NSString *_playSessionId;
    NSTimer *_timer;
    NSTimeInterval _position;        // last known good position
    NSTimeInterval _resumeAt;        // non-zero until the resume seek has been checked
    int _ticks;
    JFSubtitles *_cues;              // text subtitles being shown, if any
    UILabel *_caption;
    NSTimer *_captionTimer;
    UIView *_captionBar;             // on/off and timing buttons
    UIButton *_captionToggle;
    UITapGestureRecognizer *_videoTap;
    BOOL _captionsOff;
    JFUpNext *_upNext;
    NSTimeInterval _captionDelay;    // positive shows them later
    NSDate *_barShown;
}

- (id)initForLibrary {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _isLibrary = YES;
        self.title = @"Library";
    }
    return self;
}

- (id)initForSeries:(NSDictionary *)series {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _isLibrary = NO;
        _series = series;
        self.title = [series objectForKey:@"Name"];
    }
    return self;
}

- (id)initForMovie:(NSDictionary *)movie {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _movie = movie;
        self.title = [movie objectForKey:@"Name"];
    }
    return self;
}

- (id)initForCollection:(NSDictionary *)collection {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _collection = collection;
        self.title = [collection objectForKey:@"Name"];
    }
    return self;
}

- (id)initForPlaylist:(NSDictionary *)playlist {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _playlist = playlist;
        self.title = [playlist objectForKey:@"Name"];
    }
    return self;
}

- (id)initForArtist:(NSDictionary *)artist {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _artist = artist;
        self.title = [artist objectForKey:@"Name"];
    }
    return self;
}

- (id)initForView:(NSDictionary *)view {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _view = view;
        self.title = [view objectForKey:@"Name"];
    }
    return self;
}

- (id)initForAlbum:(NSDictionary *)album {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _album = album;
        self.title = [album objectForKey:@"Name"];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _posters = [[NSCache alloc] init];
    [_posters setCountLimit:160];
    _pending = [NSMutableSet set];
    self.tableView.rowHeight = 96;

    UIGraphicsBeginImageContext(CGSizeMake(64, 96));
    [[UIColor colorWithWhite:0.85 alpha:1] setFill];
    UIRectFill(CGRectMake(0, 0, 64, 96));
    _placeholder = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    _spinner.center = CGPointMake(self.view.bounds.size.width / 2, 80);
    _spinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.view addSubview:_spinner];

    if (_isLibrary) {
        _hasLive = [[NSUserDefaults standardUserDefaults] boolForKey:kHasLiveKey];  // as last time, until we hear
        _filter = [[UISegmentedControl alloc] initWithItems:
                   [self tabTitles]];
        _filter.segmentedControlStyle = UISegmentedControlStyleBar;
        _filter.selectedSegmentIndex = 0;
        [_filter addTarget:self action:@selector(filterChanged) forControlEvents:UIControlEventValueChanged];
        self.navigationItem.titleView = _filter;

        self.navigationItem.rightBarButtonItem =
            [[UIBarButtonItem alloc] initWithTitle:@"Settings"
                                             style:UIBarButtonItemStyleBordered
                                            target:self
                                            action:@selector(showSettings)];

        _searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
        _searchBar.placeholder = @"Search";
        _searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
        _searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _searchBar.delegate = self;
        self.tableView.tableHeaderView = _searchBar;

        _musicSwitch = [[UISegmentedControl alloc] initWithItems:
                        [NSArray arrayWithObjects:@"Albums", @"Artists", @"Playlists", nil]];
        _musicSwitch.segmentedControlStyle = UISegmentedControlStyleBar;
        _musicSwitch.tintColor = [UIColor colorWithWhite:0.25 alpha:1];
        _musicSwitch.selectedSegmentIndex = 0;
        [_musicSwitch addTarget:self action:@selector(filterChanged) forControlEvents:UIControlEventValueChanged];
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(downloadsChanged)
                                                 name:JFDownloadsChanged object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(clientSessionWillChange:)
                                                 name:JFClientSessionWillChange object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(clientSessionChanged:)
                                                 name:JFClientSessionChanged object:nil];
    _rowPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(rowHeld:)];
    [self.tableView addGestureRecognizer:_rowPress];
    if (_movie || _series || _collection) {
        _detail = [[JFDetailView alloc] initWithFrame:CGRectZero];
        [_detail.playButton addTarget:self action:@selector(detailPlay)
                     forControlEvents:UIControlEventTouchUpInside];
        [_detail.downloadButton addTarget:self action:@selector(detailDownload)
                         forControlEvents:UIControlEventTouchUpInside];
        [_detail.watchedButton addTarget:self action:@selector(detailWatched)
                        forControlEvents:UIControlEventTouchUpInside];
        [_detail.favoriteButton addTarget:self action:@selector(detailFavorite)
                         forControlEvents:UIControlEventTouchUpInside];
        [_detail.playlistButton addTarget:self action:@selector(detailPlaylist)
                         forControlEvents:UIControlEventTouchUpInside];
        [self showDetail:[self detailItem]];  // what the list knew, until the rest arrives
    }
    [self reload];
}

- (void)dealloc {
    [_upNext cancel];
    [_timer invalidate];
    [_captionTimer invalidate];
    _resumeAlert.delegate = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Downloads

- (BOOL)isDownloads {
    return _isLibrary && [self tab] == JFTabDownloads;
}

- (void)downloadsChanged {
    if (_movie) [self updateDetail];
    // Not while a row is swiped open: reloading would close it.
    if (![self isDownloads] || self.tableView.editing) return;
    _items = [[JFDownloads shared] items];
    [self showStorage];
    [self.tableView reloadData];
    [self showNoResults:![_items count]];
}

static NSString *JFSize(unsigned long long bytes) {
    if (bytes >= 1000000000ULL) return [NSString stringWithFormat:@"%.1f GB", bytes / 1e9];
    return [NSString stringWithFormat:@"%.0f MB", bytes / 1e6];
}

// How much room there is, above the list of downloads.
- (void)showStorage {
    JFDownloads *downloads = [JFDownloads shared];
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 36)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.font = [UIFont systemFontOfSize:14];
    label.textColor = [UIColor darkGrayColor];
    label.backgroundColor = [UIColor colorWithWhite:0.93 alpha:1];
    label.textAlignment = (NSTextAlignment)1;  // centred, using the iOS 5 value
    label.text = [NSString stringWithFormat:@"Downloads use %@  ·  %@ free of %@",
                  JFSize([downloads totalSize]), JFSize([downloads freeSpace]), JFSize([downloads capacity])];
    self.tableView.tableHeaderView = label;
}

// Touch and hold on a row (episodes and tracks).
- (void)rowHeld:(UILongPressGestureRecognizer *)press {
    if (press.state != UIGestureRecognizerStateBegan || _mode != JFModeList || [self isDownloads]) return;
    NSIndexPath *ip = [self.tableView indexPathForRowAtPoint:[press locationInView:self.tableView]];
    if (!ip) return;
    [self showActionsFor:[self itemAt:ip] fromView:[self.tableView cellForRowAtIndexPath:ip]];
}

- (void)showActionsFor:(NSDictionary *)it fromView:(UIView *)view {
    NSString *type = [it objectForKey:@"Type"];
    if ([type isEqualToString:@"TvChannel"] || [type isEqualToString:@"Program"]) return;
    NSMutableArray *titles = [NSMutableArray array];
    if ([type isEqualToString:@"MusicAlbum"]) {
        [titles addObject:@"Download Album"];
    } else if ([type isEqualToString:@"Movie"] || [type isEqualToString:@"Episode"]
               || [type isEqualToString:@"Audio"] || [type isEqualToString:@"MusicVideo"]) {
        [titles addObject:[[JFDownloads shared] hasItemId:[it objectForKey:@"Id"]]
                          ? @"Delete Download" : @"Download"];
    }
    if (![self isMusic:it] && ![it objectForKey:@"CollectionType"] && ![type isEqualToString:@"Playlist"]) {
        [titles addObject:([self isPlayed:it] ? @"Mark as Unwatched" : @"Mark as Watched")];
    }
    if ([[NSArray arrayWithObjects:@"Movie", @"Series", @"Episode", @"MusicVideo", @"MusicAlbum", @"BoxSet", nil]
         containsObject:type]) {
        [titles addObject:([self isFavorite:it] ? @"Remove from Favorites" : @"Add to Favorites")];
    }
    if ([[NSArray arrayWithObjects:@"Movie", @"Episode", @"MusicVideo", @"MusicAlbum", @"Audio", nil]
         containsObject:type]) {
        [titles addObject:@"Add to Playlist"];
    }
    if (![titles count]) return;
    _held = it;
    UIActionSheet *sheet = [[UIActionSheet alloc]
        initWithTitle:[it objectForKey:@"Name"] delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil
        otherButtonTitles:nil];
    for (NSString *title in titles) [sheet addButtonWithTitle:title];
    [sheet showFromRect:view.bounds inView:view animated:YES];
}

- (void)downloadAlbum:(NSDictionary *)album {
    [[JFClient shared] fetchTracksForAlbum:[album objectForKey:@"Id"] completion:^(id result, NSError *error) {
        if (error) {
            [self showError:[error localizedDescription]];
            return;
        }
        for (NSDictionary *track in result) [[JFDownloads shared] addItem:track];
    }];
}

#pragma mark - Movie and show pages

// What the header at the top of the page is about.
- (NSDictionary *)detailItem {
    return _movie ? _movie : (_series ? _series : _collection);
}

- (void)showDetail:(NSDictionary *)item {
    [_detail showItem:item];
    // Keep the cast and track lists out of what gets saved with a download.
    NSMutableDictionary *slim = [item mutableCopy];
    [slim removeObjectsForKeys:[NSArray arrayWithObjects:
        @"People", @"MediaStreams", @"MediaSources", @"Chapters", @"Trickplay", nil]];
    if (_movie) _movie = slim;
    else if (_series) _series = slim;
    else _collection = slim;
    [self updateDetail];
}

// The episode to carry on with: one part-watched, otherwise the first not yet watched.
- (NSDictionary *)episodeToPlay {
    NSDictionary *unwatched = nil, *first = nil;
    for (NSDictionary *episode in _items) {
        if ([[episode objectForKey:@"LocationType"] isEqual:@"Virtual"]) continue;  // no file
        if ([[episode objectForKey:@"ParentIndexNumber"] intValue] == 0) continue;  // specials
        if ([self resumePositionForItem:episode] > 0) return episode;
        if (!first) first = episode;
        if (!unwatched && ![self isPlayed:episode]) unwatched = episode;
    }
    return unwatched ? unwatched : first;
}

- (void)updateDetail {
    if (!_detail) return;
    NSDictionary *item = [self detailItem];
    NSString *iid = [item objectForKey:@"Id"];
    NSString *play = nil;
    if (_movie) {
        NSTimeInterval resume = [self resumePositionForItem:item];
        play = resume > 0 ? [@"► Resume " stringByAppendingString:[self timeString:resume]] : @"► Play";
    } else if (_series) {
        NSDictionary *next = [self episodeToPlay];
        if (next) {
            play = [NSString stringWithFormat:@"► Play S%d E%d",
                    [[next objectForKey:@"ParentIndexNumber"] intValue], [[next objectForKey:@"IndexNumber"] intValue]];
        }
    }
    [_detail.playButton setTitle:play forState:UIControlStateNormal];
    _detail.playButton.hidden = !play;

    JFDownloads *downloads = [JFDownloads shared];
    NSString *download = @"Download";
    if ([downloads hasItemId:iid]) {
        download = [downloads isCompleteItemId:iid] ? @"Delete Download"
            : ([downloads isDeletingItemId:iid] ? @"Deleting…" : @"Downloading…");
    }
    [_detail.downloadButton setTitle:download forState:UIControlStateNormal];
    _detail.downloadButton.hidden = !_movie;
    [_detail.watchedButton setTitle:([self isPlayed:item] ? @"✓ Watched" : @"Mark as Watched")
                           forState:UIControlStateNormal];
    _detail.watchedButton.hidden = (_collection != nil);
    // The filled heart shows as iOS 5's red one.
    [_detail.favoriteButton setTitle:([self isFavorite:item] ? @"♥ Favorite" : @"♡ Favorite")
                            forState:UIControlStateNormal];
    _detail.favoriteButton.hidden = NO;
    [_detail.playlistButton setTitle:@"Add to Playlist" forState:UIControlStateNormal];
    _detail.playlistButton.hidden = !_movie;

    if (_series) {
        [_detail setSeasonTitles:[_seasons valueForKey:@"title"] target:self action:@selector(seasonPicked:)];
        [_detail selectSeason:_season];
    }

    CGFloat width = self.tableView.bounds.size.width;
    _detail.frame = CGRectMake(0, 0, width, [_detail heightAfterLayoutForWidth:width]);
    self.tableView.tableHeaderView = _detail;  // again, so the table picks up the height
    [self.tableView bringSubviewToFront:_spinner];
}

- (void)seasonPicked:(UIButton *)button {
    if (button.tag >= (NSInteger)[_seasons count]) return;
    _season = button.tag;
    [_detail selectSeason:_season];
    [self.tableView reloadData];
}

- (void)detailPlay {
    NSDictionary *item = _movie ? _movie : [self episodeToPlay];
    if (item) [self chooseStartForItem:item];
}

- (void)detailDownload {
    if (![[JFDownloads shared] hasItemId:[_movie objectForKey:@"Id"]]) {
        [self download:_movie];
        return;
    }
    // Ask first: one stray tap shouldn't throw a film away.
    _held = _movie;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:[_movie objectForKey:@"Name"] delegate:self
        cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:@"Delete Download", nil];
    sheet.destructiveButtonIndex = 0;
    [sheet showFromRect:_detail.downloadButton.bounds inView:_detail.downloadButton animated:YES];
}

- (void)detailPlaylist {
    [JFPlaylistPicker addItem:_movie from:self];
}

- (void)detailFavorite {
    [self toggleFavorite:[self detailItem]];
}

- (BOOL)isFavorite:(NSDictionary *)it {
    id data = [it objectForKey:@"UserData"];  // music has this too, unlike watched state
    return [data isKindOfClass:[NSDictionary class]] && [[data objectForKey:@"IsFavorite"] boolValue];
}

- (void)toggleFavorite:(NSDictionary *)it {
    [[JFClient shared] setFavorite:![self isFavorite:it] itemId:[it objectForKey:@"Id"]
                        completion:^(id result, NSError *error) {
        if (error) {
            [self showError:[error localizedDescription]];
            return;
        }
        [self fetchItems];
    }];
}

- (void)detailWatched {
    [self togglePlayed:(_movie ? _movie : _series)];
}

#pragma mark - Loading

// Which tab is chosen, whatever its place in the bar.
- (NSInteger)tab {
    NSInteger i = _filter.selectedSegmentIndex;
    if (!_hasLive || i < 4) return i;
    return i == 4 ? JFTabLive : JFTabDownloads;
}

- (void)setTab:(NSInteger)tab {
    NSInteger i = tab;
    if (_hasLive && tab == JFTabLive) i = 4;
    else if (_hasLive && tab == JFTabDownloads) i = 5;
    _filter.selectedSegmentIndex = i;
}

- (NSArray *)tabTitles {
    NSMutableArray *titles = [NSMutableArray arrayWithObjects:@"Home", @"Movies", @"TV", @"Music", nil];
    if (_hasLive) [titles addObject:@"Live TV"];
    [titles addObject:@"Downloads"];
    return titles;
}

// Called when the server's libraries are known: shows or hides the Live TV tab.
- (void)setLiveAvailable:(BOOL)available {
    [[NSUserDefaults standardUserDefaults] setBool:available forKey:kHasLiveKey];
    if (available == _hasLive || !_filter) return;
    NSInteger chosen = [self tab];
    if (chosen == JFTabLive) chosen = JFTabHome;  // it has just gone
    _hasLive = available;
    if (available) [_filter insertSegmentWithTitle:@"Live TV" atIndex:4 animated:NO];
    else [_filter removeSegmentAtIndex:4 animated:NO];
    [self setTab:chosen];
}

- (void)filterChanged {
    // Picking a tab leaves the search.
    _searchBar.text = @"";
    [_searchBar resignFirstResponder];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reload) object:nil];
    [self reload];
}

- (NSString *)currentTypes {
    switch ([self tab]) {
        case 1:  return @"Movie";
        case 2:  return @"Series";
        case 3:  return @"MusicAlbum";
        default: return @"Movie,Series";
    }
}

// The library's first tab is the home page, Movies and TV are poster grids and the rest are lists.
// Searching from the home page shows its results as a grid.
- (JFMode)modeForSelection {
    if ([self isLiveTV]) return JFModeList;
    if (_view || _artist || _collection) return JFModeGrid;
    if (!_isLibrary || [self tab] == JFTabDownloads) return JFModeList;
    if ([self tab] == JFTabHome && ![_searchBar.text length]) return JFModeHome;
    return JFModeGrid;
}

- (BOOL)isLiveGrid {
    return [self isLiveTV] && _liveSwitch.selectedSegmentIndex == 1;
}

// The timeline sits over the table, which stays still while it is showing.
- (void)updateGuideView {
    BOOL grid = [self isLiveGrid];
    self.tableView.scrollEnabled = !grid;
    if (grid) self.tableView.contentOffset = CGPointZero;
    _guideView.hidden = YES;  // shown again once the guide has loaded
    if (!grid || _guideView) return;
    CGSize size = self.tableView.bounds.size;
    _guideView = [[JFGuideView alloc] initWithFrame:CGRectMake(0, 46, size.width, size.height - 46)];
    _guideView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _guideView.hidden = YES;
    ItemListViewController *__weak weakSelf = self;
    _guideView.watch = ^(NSDictionary *channel) { [weakSelf playChannel:channel]; };
    _guideView.showProgram = ^(NSDictionary *program) { [weakSelf showProgramDetails:program]; };
    _guideView.loadArt = ^(NSString *programId, void (^done)(UIImage *)) {
        ItemListViewController *me = weakSelf;
        NSString *key = [@"prog:" stringByAppendingString:programId];
        if (!me) return;
        UIImage *known = [me->_posters objectForKey:key];
        if (known) {
            done(known);
            return;
        }
        [[JFClient shared] loadImageOfType:@"Primary" itemId:programId maxWidth:320 maxHeight:180
                                completion:^(UIImage *image) {
            ItemListViewController *strong = weakSelf;
            if (image && strong) [strong->_posters setObject:image forKey:key];
            done(image);
        }];
    };
    [self.tableView addSubview:_guideView];
}

- (BOOL)isLiveTV {
    if (_isLibrary) return [self tab] == JFTabLive;
    return _view && [JFTypesInView(_view) isEqualToString:@"TvChannel"];
}

- (BOOL)isShowingMusic {
    if (_artist) return YES;
    if (_view) return [JFTypesInView(_view) isEqualToString:@"MusicAlbum"];
    return _isLibrary && [self tab] == JFTabMusic;
}

- (NSUInteger)columns {
    CGFloat column = _gridShape == JFShapeSquare ? 180 : 150;
    return MAX(1, (NSUInteger)(self.tableView.bounds.size.width / column));
}

// Movies or shows, where sorting and filtering apply; otherwise nil.
- (NSString *)browsableTypes {
    if (_view) {
        NSString *types = JFTypesInView(_view);
        BOOL plain = [types isEqualToString:@"MusicAlbum"] || [types isEqualToString:@"Playlist"]
            || [types isEqualToString:@"BoxSet"] || [types isEqualToString:@"TvChannel"];
        return plain ? nil : types;
    }
    if (_isLibrary && ([self tab] == JFTabMovies || [self tab] == JFTabTV)) {
        return [self currentTypes];
    }
    return nil;
}

- (JFBrowseBar *)browseBar {
    if (!_browse) {
        _browse = [[JFBrowseBar alloc] initWithFrame:CGRectZero];
        ItemListViewController *__weak weakSelf = self;
        _browse.changed = ^{ [weakSelf reload]; };
    }
    return _browse;
}

// Under the search bar: the Albums / Artists switch on Music, sorting and filtering on Movies and TV.
// A single library has no search bar, only the latter.
- (void)updateHeader {
    if ([self isLiveTV]) {
        if (!_liveHeader) {
            _liveSwitch = [[UISegmentedControl alloc] initWithItems:
                           [NSArray arrayWithObjects:@"Channels", @"Guide", @"Upcoming", nil]];
            _liveSwitch.segmentedControlStyle = UISegmentedControlStyleBar;
            _liveSwitch.tintColor = [UIColor colorWithWhite:0.25 alpha:1];
            _liveSwitch.selectedSegmentIndex = 0;
            [_liveSwitch addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
            _liveHeader = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 46)];
            _liveHeader.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            _liveSwitch.frame = CGRectMake(floorf(_liveHeader.bounds.size.width / 2) - 190, 8, 380, 30);
            _liveSwitch.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
            [_liveHeader addSubview:_liveSwitch];
        }
        if (self.tableView.tableHeaderView != _liveHeader) self.tableView.tableHeaderView = _liveHeader;
        return;
    }
    if ([self isDownloads]) {  // nothing to search
        self.tableView.tableHeaderView = nil;
        return;
    }
    BOOL music = _isLibrary && [self isShowingMusic];
    NSString *types = [self browsableTypes];
    if (types) {
        [[self browseBar] showTypes:types viewId:[_view objectForKey:@"Id"]];
        [_browse setControlHidden:([_searchBar.text length] > 0)];  // search results aren't filtered
    }
    UIView *wanted = music ? _musicHeader : (types ? (_view ? _browse : _browseHeader) : _searchBar);
    if (wanted && self.tableView.tableHeaderView == wanted) return;  // don't disturb typing

    CGFloat width = self.tableView.bounds.size.width;
    // Detach the old header first: replacing it later would pull the search bar out of the new one.
    self.tableView.tableHeaderView = nil;
    if (_view) {
        _browse.frame = CGRectMake(0, 0, width, 46);
        _browse.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        self.tableView.tableHeaderView = types ? _browse : nil;
        return;
    }
    _searchBar.frame = CGRectMake(0, 0, width, 44);
    if (!music && !types) {
        self.tableView.tableHeaderView = _searchBar;
        return;
    }
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 90)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:_searchBar];
    if (music) {
        _musicSwitch.frame = CGRectMake(floorf(width / 2) - 195, 52, 390, 30);
        _musicSwitch.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        [header addSubview:_musicSwitch];
        _musicHeader = header;
    } else {
        _browse.frame = CGRectMake(0, 44, width, 46);
        _browse.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [header addSubview:_browse];
        _browseHeader = header;
    }
    self.tableView.tableHeaderView = header;
}

- (void)applyStyle {
    _mode = [self modeForSelection];
    [self updateGuideView];
    _rowPress.enabled = (_mode == JFModeList);  // posters have their own
    BOOL playlists = _view && [JFTypesInView(_view) isEqualToString:@"Playlist"];
    _gridShape = [self isShowingMusic] || playlists ? JFShapeSquare : JFShapePoster;
    if (_isLibrary || _view) [self updateHeader];
    BOOL dark = _mode != JFModeList || _movie || _series || [self isLiveTV];
    self.tableView.backgroundColor = dark ? [UIColor colorWithWhite:0.063 alpha:1] : [UIColor whiteColor];
    // Episodes are dark like the header above them, but still ruled.
    self.tableView.separatorStyle = dark && !_series && ![self isLiveTV] ? UITableViewCellSeparatorStyleNone
                                                                        : UITableViewCellSeparatorStyleSingleLine;
    if (_series || [self isLiveTV]) self.tableView.separatorColor = [UIColor colorWithWhite:0.18 alpha:1];
    self.tableView.rowHeight = _mode == JFModeGrid
        ? [JFPosterCell rowHeightForPictureSize:JFShapeSize(_gridShape)] : (_series ? 110 : ([self isLiveTV] ? 68 : 96));
    self.tableView.indicatorStyle = dark ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleDefault;
    _searchBar.barStyle = dark ? UIBarStyleBlack : UIBarStyleDefault;
    _spinner.activityIndicatorViewStyle = dark ? UIActivityIndicatorViewStyleWhite
                                               : UIActivityIndicatorViewStyleGray;
}

- (void)willAnimateRotationToInterfaceOrientation:(UIInterfaceOrientation)o duration:(NSTimeInterval)duration {
    [super willAnimateRotationToInterfaceOrientation:o duration:duration];
    [_browse dismiss];  // its arrow would point at the wrong place
    [self.tableView reloadData];  // the number of columns changes
    [self updateDetail];
}

- (void)reload {
    [self applyStyle];
    _items = nil;
    _seasons = nil;
    _sections = nil;
    [self.tableView reloadData];
    [self showNoResults:NO];
    [_spinner startAnimating];
    [self fetchItems];
}

// Also used on its own to update watched state without blanking the list.
- (void)fetchItems {
    NSUInteger generation = ++_generation;
    if ([self isDownloads]) {
        [_spinner stopAnimating];
        [self downloadsChanged];
        [[JFDownloads shared] syncProgress];
        return;
    }
    if (_mode == JFModeHome) {
        [self fetchHome:generation];
        return;
    }
    JFCompletion done = ^(id result, NSError *error) {
        if (generation != _generation) return;
        [_spinner stopAnimating];
        if (error) {
            [self showError:[error localizedDescription]];
            return;
        }
        _items = result;
        if ([self isLiveGrid]) {
            [_guideView showRows:_items];
            _guideView.hidden = NO;
        }
        if (_series) {
            _seasons = [self seasonsIn:_items];
            if (!_seasonChosen) [self chooseCurrentSeason];
            if (_season >= [_seasons count]) _season = 0;
        }
        [self.tableView reloadData];
        [self showNoResults:(![_items count]
                             && ([_searchBar.text length] || ([self browsableTypes] && [_browse isFiltering])))];
        if (_series) [self updateDetail];  // the Play button depends on the episodes
    };

    if (_movie || _series || _collection) {
        NSDictionary *known = [self detailItem];
        [[JFClient shared] fetchItem:[known objectForKey:@"Id"] completion:^(id result, NSError *error) {
            if (generation != _generation) return;
            if (_movie) {
                [_spinner stopAnimating];
                _items = [NSArray array];
            }
            if (error) {
                if (_movie) [self showError:[error localizedDescription]];
                return;
            }
            [self showDetail:result];
        }];
        if (_movie) return;
    }

    if ([self isLiveTV]) {
        if (_liveSwitch.selectedSegmentIndex >= 1) [[JFClient shared] fetchLiveGuideWithCompletion:done];
        else [[JFClient shared] fetchLiveChannelsWithCompletion:done];
    } else if (_collection) {
        [[JFClient shared] fetchItemsInCollection:[_collection objectForKey:@"Id"] completion:done];
    } else if (_playlist) {
        [[JFClient shared] fetchPlaylistItems:[_playlist objectForKey:@"Id"] completion:done];
    } else if (_view && [JFTypesInView(_view) isEqualToString:@"Playlist"]) {
        [[JFClient shared] fetchPlaylistsWithCompletion:done];
    } else if (_isLibrary && [self isShowingMusic] && _musicSwitch.selectedSegmentIndex == 2) {
        NSString *term = _searchBar.text;
        [[JFClient shared] fetchPlaylistsWithCompletion:^(id result, NSError *error) {
            NSMutableArray *music = [NSMutableArray array];
            for (NSDictionary *playlist in result) {
                if ([[playlist objectForKey:@"MediaType"] isEqual:@"Video"]) continue;
                if ([term length] && [[playlist objectForKey:@"Name"]
                        rangeOfString:term options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
                [music addObject:playlist];
            }
            done(music, error);
        }];
    } else if (_artist) {
        [[JFClient shared] fetchAlbumsByArtist:[_artist objectForKey:@"Id"] completion:done];
    } else if (_isLibrary && [self isShowingMusic] && _musicSwitch.selectedSegmentIndex == 1) {
        [[JFClient shared] fetchArtistsMatching:_searchBar.text completion:done];
    } else if ([_searchBar.text length]) {
        // On the Music tab search albums and songs; elsewhere, movies, shows, collections and episodes.
        NSString *types = [self tab] == JFTabMusic ? @"MusicAlbum,Audio" : @"Movie,Series,BoxSet,Episode";
        [[JFClient shared] searchFor:_searchBar.text types:types completion:done];
    } else if ([self browsableTypes]) {
        [[JFClient shared] fetchItemsOfTypes:[self browsableTypes] inView:[_view objectForKey:@"Id"]
                                      sortBy:_browse.sortBy descending:_browse.descending
                                       genre:_browse.genre year:_browse.year
                                   unwatched:_browse.unwatched completion:done];
    } else if (_view) {
        [[JFClient shared] fetchItemsInView:[_view objectForKey:@"Id"] types:JFTypesInView(_view)
                                 completion:done];
    } else if (_isLibrary) {
        [[JFClient shared] fetchLibraryOfTypes:[self currentTypes] completion:done];
    } else if (_album) {
        [[JFClient shared] fetchTracksForAlbum:[_album objectForKey:@"Id"] completion:done];
    } else {
        [[JFClient shared] fetchEpisodesForSeries:[_series objectForKey:@"Id"] completion:done];
    }
}

- (void)showNoResults:(BOOL)show {
    UILabel *label = nil;
    if (show) {
        label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 80)];
        label.text = [self isDownloads] ? @"Touch and hold something to download it"
            : (_mode == JFModeHome ? @"Nothing to show yet" : @"No results");
        label.textColor = [UIColor grayColor];
        label.backgroundColor = [UIColor clearColor];
        label.textAlignment = (NSTextAlignment)1;  // centred, using the iOS 5 value
    }
    self.tableView.tableFooterView = label;
}

#pragma mark - Search

- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    // Wait for a pause in typing. Bumping the generation drops replies for the old text.
    _generation++;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reload) object:nil];
    [self performSelector:@selector(reload) withObject:nil afterDelay:0.4];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    [bar resignFirstResponder];
}

// The same rows, in the same order, as Jellyfin's home page. The libraries come first
// because there is one "Recently Added" row for each.
- (void)fetchHome:(NSUInteger)generation {
    [[JFClient shared] fetchViewsWithCompletion:^(id result, NSError *error) {
        if (generation != _generation) return;
        if (error) {
            [_spinner stopAnimating];
            if ([[[JFDownloads shared] items] count]) {  // offline: show what can still be played
                [self setTab:JFTabDownloads];
                [self reload];
            } else {
                [self showError:[error localizedDescription]];
            }
            return;
        }
        NSMutableArray *views = [NSMutableArray array];
        BOOL live = NO;
        for (NSDictionary *view in result) {
            if (JFTypesInView(view)) [views addObject:view];
            if ([[view objectForKey:@"CollectionType"] isEqual:@"livetv"]) live = YES;
        }
        [self setLiveAvailable:live];
        [self fetchHomeRows:generation views:views];
    }];
}

// Asks for every row at once and shows them together.
- (void)fetchHomeRows:(NSUInteger)generation views:(NSArray *)views {
    JFClient *client = [JFClient shared];
    NSUInteger total = 5 + [views count];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSUInteger i = 0; i < total; i++) [rows addObject:[NSNull null]];
    __block NSUInteger waiting = total;
    __block NSError *failure = nil;

    void (^finish)(NSUInteger, NSString *, JFShape, id, NSError *) =
        ^(NSUInteger row, NSString *title, JFShape shape, id items, NSError *error) {
        if (generation != _generation) return;
        if (error) failure = error;
        else if ([items isKindOfClass:[NSArray class]] && [items count]) {
            [rows replaceObjectAtIndex:row withObject:JFSection(title, items, shape)];
        }
        if (--waiting) return;

        [_spinner stopAnimating];
        NSMutableArray *sections = [NSMutableArray array];
        if ([views count]) [sections addObject:JFSection(@"My Media", views, JFShapeWide)];
        for (id section in rows) {
            if (section != [NSNull null]) [sections addObject:section];
        }
        _sections = sections;
        [self.tableView reloadData];
        [self showNoResults:(![sections count] && !failure)];
        if (failure) [self showError:[failure localizedDescription]];
    };

    [client fetchResumeWithCompletion:^(id items, NSError *error) {
        finish(0, @"Continue Watching", JFShapeWide, items, error);
    }];
    [client fetchNextUpWithCompletion:^(id items, NSError *error) {
        finish(1, @"Next Up", JFShapeWide, items, error);
    }];
    [client fetchFavoritesOfTypes:@"Movie,Series,BoxSet" completion:^(id items, NSError *error) {
        finish(2, @"Favorites", JFShapePoster, items, error);
    }];
    [client fetchFavoritesOfTypes:@"Episode" completion:^(id items, NSError *error) {
        finish(3, @"Favorite Episodes", JFShapeWide, items, error);
    }];
    [client fetchFavoritesOfTypes:@"MusicAlbum" completion:^(id items, NSError *error) {
        finish(4, @"Favorite Albums", JFShapeSquare, items, error);
    }];
    NSUInteger row = 5;
    for (NSDictionary *view in views) {
        if ([JFTypesInView(view) isEqualToString:@"Playlist"]  // no "recently added" for these
            || [JFTypesInView(view) isEqualToString:@"BoxSet"]
            || [JFTypesInView(view) isEqualToString:@"TvChannel"]) {
            finish(row++, nil, JFShapeSquare, nil, nil);
            continue;
        }
        NSString *title = [@"Recently Added in " stringByAppendingString:[view objectForKey:@"Name"]];
        JFShape shape = [JFTypesInView(view) isEqualToString:@"MusicAlbum"] ? JFShapeSquare : JFShapePoster;
        NSUInteger mine = row++;
        [client fetchLatestInView:[view objectForKey:@"Id"] completion:^(id items, NSError *error) {
            finish(mine, title, shape, items, error);
        }];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _playbackInvalidated = NO;
    if (_appeared) [self updateDetail];
    if (_appeared && (_items || _sections)) {
        [self.tableView reloadData];  // the iPad may have been rotated while this was covered
        [self fetchItems];
    }
    _appeared = YES;
    [self updateNowPlayingButton];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_browse dismiss];
    if (self.isBeingDismissed || self.isMovingFromParentViewController) {
        [self invalidatePlaybackForRemoval];
    }
}

- (void)didMoveToParentViewController:(UIViewController *)parent {
    [super didMoveToParentViewController:parent];
    // setViewControllers: can remove a covered controller without the usual disappearance flags.
    if (!parent) [self invalidatePlaybackForRemoval];
}

- (void)clientSessionWillChange:(NSNotification *)notification {
    // Stop live encoding before logout/authentication clears the old credentials.
    [self invalidatePlaybackForRemoval];
}

- (void)clientSessionChanged:(NSNotification *)notification {
    _generation++;  // list replies from the previous account are no longer usable
    [self invalidatePlaybackForRemoval];
}

- (void)updateNowPlayingButton {
    UIBarButtonItem *button = nil;
    if ([[JFPlayer shared] currentTrack]) {
        button = [[UIBarButtonItem alloc] initWithTitle:@"Now Playing" style:UIBarButtonItemStyleBordered
                                                 target:self action:@selector(showNowPlaying)];
    }
    // The library already has "Sign out" on the right.
    if (_isLibrary) self.navigationItem.leftBarButtonItem = button;
    else self.navigationItem.rightBarButtonItem = button;
}

- (void)showNowPlaying {
    [self.navigationController pushViewController:[[NowPlayingViewController alloc] init] animated:YES];
}

- (void)showError:(NSString *)message {
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"Problem"
                                                message:message
                                               delegate:nil
                                      cancelButtonTitle:@"OK"
                                      otherButtonTitles:nil];
    [a show];
}

- (void)showSettings {
    [self.navigationController pushViewController:[[JFSettingsViewController alloc] init] animated:YES];
}

#pragma mark - Text helpers

- (NSString *)titleForItem:(NSDictionary *)it {
    NSString *name = [it objectForKey:@"Name"];
    NSString *type = [it objectForKey:@"Type"];
    if ([type isEqualToString:@"TvChannel"]) {
        id number = [it objectForKey:@"Number"];
        return [number isKindOfClass:[NSString class]] && [number length]
            ? [NSString stringWithFormat:@"%@   %@", number, name] : name;
    }
    if ([type isEqualToString:@"Episode"]) {
        NSNumber *s = [it objectForKey:@"ParentIndexNumber"];
        NSNumber *e = [it objectForKey:@"IndexNumber"];
        if (s && e) {
            return [NSString stringWithFormat:@"S%02dE%02d  %@", [s intValue], [e intValue], name];
        }
        return name;
    }
    if ([type isEqualToString:@"Audio"]) {
        NSNumber *n = _playlist ? nil : [it objectForKey:@"IndexNumber"];  // album numbers mislead here
        return [n isKindOfClass:[NSNumber class]]
            ? [NSString stringWithFormat:@"%d.  %@", [n intValue], name] : name;
    }
    NSNumber *year = [it objectForKey:@"ProductionYear"];
    if (year && ![year isKindOfClass:[NSNull class]]) {
        NSString *suffix = [NSString stringWithFormat:@" (%d)", [year intValue]];
        // Some titles already end in the year, e.g. "Adults (2025)".
        return [name hasSuffix:suffix] ? name : [name stringByAppendingString:suffix];
    }
    return name;
}

static NSDate *JFServerDate(id text) {  // "2026-12-22T07:29:58.0000000Z"
    static NSDateFormatter *parse;
    if (!parse) {
        parse = [[NSDateFormatter alloc] init];
        parse.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        parse.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        parse.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss";  // the server's fractions of a second are cut off
    }
    return [text isKindOfClass:[NSString class]] && [text length] >= 19
        ? [parse dateFromString:[text substringToIndex:19]] : nil;
}

// "7:29 AM–8:00 AM" in the iPad's time zone, with the weekday when it isn't today.
static NSString *JFTimeRange(NSDictionary *program) {
    static NSDateFormatter *clock, *day;
    if (!clock) {
        clock = [[NSDateFormatter alloc] init];
        clock.timeStyle = NSDateFormatterShortStyle;
        clock.dateStyle = NSDateFormatterNoStyle;
        day = [[NSDateFormatter alloc] init];
        day.dateFormat = @"EEE";
    }
    NSDate *from = JFServerDate([program objectForKey:@"StartDate"]);
    NSDate *to = JFServerDate([program objectForKey:@"EndDate"]);
    if (!from || !to) return nil;
    NSString *when = [NSString stringWithFormat:@"%@–%@", [clock stringFromDate:from], [clock stringFromDate:to]];
    NSDateFormatter *dates = [[NSDateFormatter alloc] init];
    dates.dateFormat = @"yyyyMMdd";
    if (![[dates stringFromDate:from] isEqualToString:[dates stringFromDate:[NSDate date]]]) {
        when = [NSString stringWithFormat:@"%@ %@", [day stringFromDate:from], when];
    }
    return when;
}

static BOOL JFOnNow(NSDictionary *program) {
    NSDate *from = JFServerDate([program objectForKey:@"StartDate"]), *to = JFServerDate([program objectForKey:@"EndDate"]);
    NSDate *now = [NSDate date];
    return from && to && [from compare:now] != NSOrderedDescending && [to compare:now] == NSOrderedDescending;
}

// "Skeem Saam  ·  7:29 AM–8:00 AM"
- (NSString *)programmeLineForChannel:(NSDictionary *)channel {
    NSDictionary *program = [channel objectForKey:@"CurrentProgram"];
    if (![program isKindOfClass:[NSDictionary class]]) return @"No programme information";
    NSString *when = JFTimeRange(program);
    return when ? [NSString stringWithFormat:@"%@  ·  %@", [program objectForKey:@"Name"], when]
                : [program objectForKey:@"Name"];
}

- (NSString *)subtitleForItem:(NSDictionary *)it {
    NSString *type = [it objectForKey:@"Type"];
    if ([type isEqualToString:@"TvChannel"]) {
        return [it objectForKey:@"JFGuideHeader"] ? @"Watch live" : [self programmeLineForChannel:it];
    }
    if ([type isEqualToString:@"Program"]) {
        NSString *when = JFTimeRange(it);
        id about = [it objectForKey:@"Overview"];
        NSString *line = [about isKindOfClass:[NSString class]] ? about : @"";
        if (JFOnNow(it)) when = [@"Now  ·  " stringByAppendingString:when ? when : @""];
        return [line length] ? [NSString stringWithFormat:@"%@  ·  %@", when, line] : when;
    }
    if ([type isEqualToString:@"Series"]) return @"TV series";
    if ([type isEqualToString:@"Playlist"]) return @"Playlist";
    if ([type isEqualToString:@"BoxSet"]) return @"Collection";
    if ([type isEqualToString:@"Movie"])  return @"Movie";
    if ([type isEqualToString:@"MusicAlbum"]) {
        id artist = [it objectForKey:@"AlbumArtist"];
        return [artist isKindOfClass:[NSString class]] ? artist : @"";
    }
    if ([type isEqualToString:@"Audio"]) {
        NSString *length = [self timeString:[[it objectForKey:@"RunTimeTicks"] longLongValue] / 10000000.0];
        NSArray *artists = [it objectForKey:@"Artists"];
        return [artists count]
            ? [NSString stringWithFormat:@"%@  ·  %@", [artists componentsJoinedByString:@", "], length] : length;
    }
    NSString *o = [it objectForKey:@"Overview"];
    return (o && ![o isKindOfClass:[NSNull class]]) ? o : @"";
}

#pragma mark - Watched state

- (NSDictionary *)userDataForItem:(NSDictionary *)it {
    if ([self isMusic:it] || [it objectForKey:@"CollectionType"]
        || [[it objectForKey:@"Type"] isEqual:@"Playlist"]) return nil;
    id data = [it objectForKey:@"UserData"];
    return [data isKindOfClass:[NSDictionary class]] ? data : nil;
}

- (BOOL)isMusic:(NSDictionary *)it {
    NSString *type = [it objectForKey:@"Type"];
    return [type isEqualToString:@"Audio"] || [type isEqualToString:@"MusicAlbum"]
        || [type isEqualToString:@"MusicArtist"];
}

- (BOOL)isPlayed:(NSDictionary *)it {
    return [[[self userDataForItem:it] objectForKey:@"Played"] boolValue];
}

- (NSTimeInterval)resumePositionForItem:(NSDictionary *)it {
    return [[[self userDataForItem:it] objectForKey:@"PlaybackPositionTicks"] longLongValue] / 10000000.0;
}

- (NSString *)timeString:(NSTimeInterval)seconds {
    int t = (int)seconds;
    if (t >= 3600) return [NSString stringWithFormat:@"%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60];
    return [NSString stringWithFormat:@"%d:%02d", t / 60, t % 60];
}

// e.g. "Resume at 12:34", "✓ Watched", "3 unwatched", or nil.
- (NSString *)statusForItem:(NSDictionary *)it {
    if ([self isMusic:it]) return nil;
    NSTimeInterval resume = [self resumePositionForItem:it];
    if (resume > 0) return [@"Resume at " stringByAppendingString:[self timeString:resume]];
    if ([self isPlayed:it]) return @"✓ Watched";
    int unplayed = [[[self userDataForItem:it] objectForKey:@"UnplayedItemCount"] intValue];
    if (unplayed > 0) return [NSString stringWithFormat:@"%d unwatched", unplayed];
    return nil;
}

#pragma mark - Table view

// The episodes arrive in viewing order, so a season is a run of neighbours.
- (NSArray *)seasonsIn:(NSArray *)episodes {
    NSMutableArray *seasons = [NSMutableArray array];
    NSUInteger start = 0;
    for (NSUInteger i = 1; i <= [episodes count]; i++) {
        int number = [[[episodes objectAtIndex:start] objectForKey:@"ParentIndexNumber"] intValue];
        if (i < [episodes count]
            && [[[episodes objectAtIndex:i] objectForKey:@"ParentIndexNumber"] intValue] == number) continue;
        id name = [[episodes objectAtIndex:start] objectForKey:@"SeasonName"];
        if (![name isKindOfClass:[NSString class]]) {
            name = number ? [NSString stringWithFormat:@"Season %d", number] : @"Specials";
        }
        [seasons addObject:[NSDictionary dictionaryWithObjectsAndKeys:name, @"title",
                            [NSNumber numberWithUnsignedInteger:start], @"start",
                            [NSNumber numberWithUnsignedInteger:i - start], @"count", nil]];
        start = i;
    }
    return seasons;
}

// Start on the season you're up to.
- (void)chooseCurrentSeason {
    NSDictionary *next = [self episodeToPlay];
    NSUInteger index = next ? [_items indexOfObject:next] : 0, i = 0;
    for (NSDictionary *season in _seasons) {
        NSUInteger start = [[season objectForKey:@"start"] unsignedIntegerValue];
        if (index >= start && index < start + [[season objectForKey:@"count"] unsignedIntegerValue]) _season = i;
        i++;
    }
    _seasonChosen = YES;
}

- (NSDictionary *)itemAt:(NSIndexPath *)ip {
    NSUInteger before = _series ? [[[_seasons objectAtIndex:_season] objectForKey:@"start"]
                                   unsignedIntegerValue] : 0;
    return [_items objectAtIndex:before + ip.row];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return _series ? MIN((NSUInteger)1, [_seasons count]) : 1;  // only the chosen season
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)section {
    return _series ? 36 : 0;
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)section {
    if (!_series) return nil;
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tv.bounds.size.width, 36)];
    bar.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1];
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectInset(bar.bounds, 14, 0)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.font = [UIFont boldSystemFontOfSize:17];
    label.textColor = [UIColor whiteColor];
    label.backgroundColor = [UIColor clearColor];
    label.text = [[_seasons objectAtIndex:_season] objectForKey:@"title"];
    [bar addSubview:label];
    return bar;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if ([self isLiveGrid]) return 0;  // the timeline is drawn over the table
    if (_series) return [[[_seasons objectAtIndex:_season] objectForKey:@"count"] integerValue];
    if (_mode == JFModeHome) return [_sections count];
    if (_mode == JFModeGrid) return ([_items count] + [self columns] - 1) / [self columns];
    return [_items count];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (_mode == JFModeHome) return [self shelfCellForRow:ip.row];
    if (_mode == JFModeGrid) return [self posterCellForRow:ip.row];
    if (_series) return [self episodeCellFor:[self itemAt:ip]];
    if ([self isLiveTV]) return [self liveCellFor:[_items objectAtIndex:ip.row]];
    static NSString *cid = @"ItemCell";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.imageView.contentMode = UIViewContentModeScaleAspectFit;
        cell.detailTextLabel.numberOfLines = 2;
    }
    NSDictionary *it = [_items objectAtIndex:ip.row];
    NSString *iid = [it objectForKey:@"Id"];
    NSString *type = [it objectForKey:@"Type"];

    cell.accessoryView = nil;
    cell.textLabel.text = [self titleForItem:it];
    NSString *status = [self statusForItem:it];
    NSString *subtitle = [self subtitleForItem:it];
    cell.detailTextLabel.text = status
        ? [NSString stringWithFormat:@"%@  ·  %@", status, subtitle] : subtitle;
    if (_playlist && [type isEqualToString:@"Episode"]) {
        cell.textLabel.text = [NSString stringWithFormat:@"%@  %@",
                               [it objectForKey:@"SeriesName"], [self titleForItem:it]];
    }
    cell.accessoryType = ([type isEqualToString:@"Series"] || [type isEqualToString:@"MusicAlbum"]
                          || [type isEqualToString:@"Playlist"])
        ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;

    if ([self isDownloads]) {
        NSString *progress = [[JFDownloads shared] statusForItemId:iid];
        if ([type isEqualToString:@"Episode"]) {
            cell.textLabel.text = [NSString stringWithFormat:@"%@  %@",
                                   [it objectForKey:@"SeriesName"], [self titleForItem:it]];
        }
        unsigned long long bytes = [[JFDownloads shared] sizeForItemId:iid];
        if (bytes) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  ·  %@", JFSize(bytes),
                                         progress ? progress : cell.detailTextLabel.text];
        } else if (progress) {
            cell.detailTextLabel.text = progress;
        }
        cell.accessoryType = UITableViewCellAccessoryNone;
        if ([[JFDownloads shared] isDeletingItemId:iid]) {
            UIActivityIndicatorView *busy = [[UIActivityIndicatorView alloc]
                initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
            [busy startAnimating];
            cell.accessoryView = busy;
        }
        // Read once: every progress update redraws the list.
        NSString *artKey = [@"saved:" stringByAppendingString:iid];
        UIImage *art = [_posters objectForKey:artKey];
        if (!art) {
            art = [[JFDownloads shared] artworkForItemId:iid];
            if (art) [_posters setObject:art forKey:artKey];
        }
        cell.imageView.image = art ? art : _placeholder;
        return cell;
    }

    UIImage *poster = [_posters objectForKey:iid];
    // On an album's own page a picture per track would only repeat its cover.
    BOOL isTrack = [type isEqualToString:@"Audio"] && !_playlist;
    cell.imageView.image = isTrack ? nil : (poster ? poster : _placeholder);

    if (!isTrack && !poster) {
        id album = [it objectForKey:@"AlbumId"];
        if ([type isEqualToString:@"Audio"] && [album isKindOfClass:[NSString class]]) {
            [self loadImageForKey:iid type:@"Primary" itemId:album width:96 height:96];
        } else {
            [self loadPoster:iid size:96];
        }
    }
    return cell;
}

- (void)loadPoster:(NSString *)iid size:(int)size {
    [self loadImageForKey:iid type:@"Primary" itemId:iid width:(size == 96 ? 64 : size) height:size];
}

// key names the picture in the cache; rows and tiles use it to find their picture.
- (void)loadImageForKey:(NSString *)key type:(NSString *)type itemId:(NSString *)iid
                  width:(int)width height:(int)height {
    if ([_pending containsObject:key]) return;
    [_pending addObject:key];
    [[JFClient shared] loadImageOfType:type itemId:iid maxWidth:width maxHeight:height
                            completion:^(UIImage *image) {
        [_pending removeObject:key];
        if (!image) return;
        [_posters setObject:image forKey:key];
        [self showImage:image forKey:key];
    }];
}

// Puts a newly loaded picture into whichever visible row or tile is waiting for it.
- (void)showImage:(UIImage *)image forKey:(NSString *)key {
    for (NSIndexPath *p in [self.tableView indexPathsForVisibleRows]) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:p];
        if ([cell respondsToSelector:@selector(tiles)]) {
            for (JFPosterTile *tile in [(JFPosterCell *)cell tiles]) {
                if (!tile.hidden && [tile.imageKey isEqualToString:key]) [tile setImage:image];
            }
        } else if ([self isLiveTV]) {
            if (p.row >= (NSInteger)[_items count]) continue;
            NSString *imageId = nil;
            BOOL logo = NO;
            if ([[self liveArtKeyFor:[_items objectAtIndex:p.row] imageId:&imageId logo:&logo] isEqualToString:key]) {
                cell.imageView.image = [self thumb:image logo:logo];
                [cell setNeedsLayout];
            }
        } else if (_series) {
            if ([[@"still:" stringByAppendingString:[[self itemAt:p] objectForKey:@"Id"]] isEqualToString:key]) {
                cell.imageView.image = [self still:image];
                [cell setNeedsLayout];
            }
        } else if (![self isDownloads] && p.row < (NSInteger)[_items count]
                   && [[[_items objectAtIndex:p.row] objectForKey:@"Id"] isEqualToString:key]) {
            cell.imageView.image = image;
            [cell setNeedsLayout];
        }
    }
}

// Fills in a tile's picture and markers. Titles are passed in because the home page words them differently.
- (void)fillTile:(JFPosterTile *)tile item:(NSDictionary *)it title:(NSString *)title
             key:(NSString *)key type:(NSString *)type itemId:(NSString *)imageId
           width:(int)width height:(int)height {
    NSDictionary *data = [self userDataForItem:it];
    CGFloat percent = 0;
    long long runtime = [[it objectForKey:@"RunTimeTicks"] longLongValue];
    if ([self resumePositionForItem:it] > 0 && runtime > 0) {
        percent = [[data objectForKey:@"PlaybackPositionTicks"] longLongValue] * 100.0 / runtime;
    }
    tile.item = it;
    tile.imageKey = key;
    UIImage *image = [_posters objectForKey:key];
    [tile setTitle:title image:image watched:[self isPlayed:it] percent:percent
             badge:[[data objectForKey:@"UnplayedItemCount"] intValue]];
    if (!image) [self loadImageForKey:key type:type itemId:imageId width:width height:height];
}

#pragma mark - Episodes

// Cropped to one widescreen size, so the titles line up.
- (UIImage *)still:(UIImage *)image {
    CGSize size = CGSizeMake(160, 90);
    UIGraphicsBeginImageContextWithOptions(size, YES, 0);
    [[UIColor colorWithWhite:0.15 alpha:1] setFill];
    UIRectFill(CGRectMake(0, 0, size.width, size.height));
    if (image.size.width > 0 && image.size.height > 0) {
        CGFloat scale = MAX(size.width / image.size.width, size.height / image.size.height);
        CGSize drawn = CGSizeMake(image.size.width * scale, image.size.height * scale);
        [image drawInRect:CGRectMake((size.width - drawn.width) / 2, (size.height - drawn.height) / 2,
                                     drawn.width, drawn.height)];
    }
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

// Where a channel or programme row gets its picture: the channel's own logo if the server has one,
// else the programme's picture. Returns the cache key, or nil (and a badge is drawn instead).
- (NSString *)liveArtKeyFor:(NSDictionary *)it imageId:(NSString **)imageId logo:(BOOL *)logo {
    NSString *type = [it objectForKey:@"Type"];
    NSDictionary *program = [type isEqualToString:@"Program"] ? it : [it objectForKey:@"CurrentProgram"];
    if ([type isEqualToString:@"TvChannel"] && [[it objectForKey:@"ImageTags"] objectForKey:@"Primary"]) {
        *imageId = [it objectForKey:@"Id"];
        *logo = YES;
        return [@"logo:" stringByAppendingString:*imageId];
    }
    // A channel row in the guide is the channel itself; only its logo would do there.
    if ([[it objectForKey:@"JFGuideHeader"] boolValue]) return nil;
    if ([program isKindOfClass:[NSDictionary class]] && [[program objectForKey:@"ImageTags"] objectForKey:@"Primary"]) {
        *imageId = [program objectForKey:@"Id"];
        *logo = NO;
        return [@"prog:" stringByAppendingString:*imageId];
    }
    return nil;
}

// A small rounded tile with the channel number, for when there is no picture.
- (UIImage *)badgeForItem:(NSDictionary *)it {
    static NSMutableDictionary *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    id number = [it objectForKey:@"Number"];
    NSString *text = [number isKindOfClass:[NSString class]] && [number length] ? number : @"TV";
    if ([it objectForKey:@"JFChannel"]) text = @"TV";
    UIImage *badge = [cache objectForKey:text];
    if (badge) return badge;
    CGSize size = CGSizeMake(96, 54);
    UIGraphicsBeginImageContextWithOptions(size, YES, 0);
    [[UIColor colorWithWhite:0.063 alpha:1] setFill];
    UIRectFill(CGRectMake(0, 0, size.width, size.height));
    UIBezierPath *tile = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height)
                                                    cornerRadius:6];
    [[UIColor colorWithRed:0.16 green:0.26 blue:0.44 alpha:1] setFill];
    [tile fill];
    [[UIColor colorWithWhite:1 alpha:0.9] set];
    UIFont *font = [UIFont boldSystemFontOfSize:text.length > 2 ? 22 : 28];
    CGSize t = [text sizeWithFont:font];
    [text drawInRect:CGRectMake(0, (size.height - t.height) / 2, size.width, t.height) withFont:font
       lineBreakMode:(NSLineBreakMode)0 alignment:(NSTextAlignment)1];
    badge = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    [cache setObject:badge forKey:text];
    return badge;
}

// A picture fitted to the row's small frame: programme pictures fill it, logos sit inside it.
- (UIImage *)thumb:(UIImage *)image logo:(BOOL)logo {
    CGSize size = CGSizeMake(96, 54);
    UIGraphicsBeginImageContextWithOptions(size, YES, 0);
    [[UIColor colorWithWhite:(logo ? 0.2 : 0.15) alpha:1] setFill];
    UIRectFill(CGRectMake(0, 0, size.width, size.height));
    if (image.size.width > 0 && image.size.height > 0) {
        CGRect box = logo ? CGRectInset(CGRectMake(0, 0, size.width, size.height), 6, 6) : CGRectMake(0, 0, size.width, size.height);
        CGFloat scale = logo ? MIN(box.size.width / image.size.width, box.size.height / image.size.height)
                             : MAX(box.size.width / image.size.width, box.size.height / image.size.height);
        CGSize drawn = CGSizeMake(image.size.width * scale, image.size.height * scale);
        [image drawInRect:CGRectMake(box.origin.x + (box.size.width - drawn.width) / 2,
                                     box.origin.y + (box.size.height - drawn.height) / 2, drawn.width, drawn.height)];
    }
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

// Channels and guide rows: light lettering on the dark page, as on the other pages.
- (UITableViewCell *)liveCellFor:(NSDictionary *)it {
    UITableViewCell *cell = [self.tableView dequeueReusableCellWithIdentifier:@"Live"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Live"];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.62 alpha:1];
        cell.detailTextLabel.backgroundColor = [UIColor clearColor];
        cell.detailTextLabel.numberOfLines = 2;
        cell.selectionStyle = UITableViewCellSelectionStyleGray;
    }
    BOOL head = [[it objectForKey:@"JFGuideHeader"] boolValue];
    cell.textLabel.font = head ? [UIFont boldSystemFontOfSize:19] : [UIFont systemFontOfSize:17];
    cell.textLabel.text = [self titleForItem:it];
    cell.detailTextLabel.text = [self subtitleForItem:it];
    cell.accessoryType = UITableViewCellAccessoryNone;

    NSString *imageId = nil;
    BOOL logo = NO;
    NSString *key = [self liveArtKeyFor:it imageId:&imageId logo:&logo];
    UIImage *image = key ? [_posters objectForKey:key] : nil;
    if (image) {
        cell.imageView.image = [self thumb:image logo:logo];
    } else {
        cell.imageView.image = [self badgeForItem:it];
        if (key) [self loadImageForKey:key type:@"Primary" itemId:imageId width:192 height:108];
    }
    return cell;
}

- (UITableViewCell *)episodeCellFor:(NSDictionary *)it {
    UITableViewCell *cell = [self.tableView dequeueReusableCellWithIdentifier:@"Episode"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Episode"];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.62 alpha:1];
        cell.detailTextLabel.backgroundColor = [UIColor clearColor];
        cell.detailTextLabel.numberOfLines = 3;
        cell.selectionStyle = UITableViewCellSelectionStyleGray;
    }
    NSString *key = [@"still:" stringByAppendingString:[it objectForKey:@"Id"]];
    cell.textLabel.text = [self titleForItem:it];
    NSString *status = [self statusForItem:it];
    NSString *subtitle = [self subtitleForItem:it];
    cell.detailTextLabel.text = status
        ? [NSString stringWithFormat:@"%@  ·  %@", status, subtitle] : subtitle;
    UIImage *image = [_posters objectForKey:key];
    cell.imageView.image = [self still:image];
    if (!image) [self loadImageForKey:key type:@"Primary" itemId:[it objectForKey:@"Id"] width:320 height:180];
    return cell;
}

// Plain tables paint cells white unless told here.
- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    if (_series) cell.backgroundColor = [UIColor colorWithWhite:0.063 alpha:1];
    if ([self isLiveTV] && ip.row < (NSInteger)[_items count]) {  // the guide's channel rows stand out from their programmes
        BOOL head = [[[self itemAt:ip] objectForKey:@"JFGuideHeader"] boolValue];
        cell.backgroundColor = [UIColor colorWithWhite:(head ? 0.16 : 0.063) alpha:1];
    }
}

#pragma mark - Home page

- (UITableViewCell *)shelfCellForRow:(NSInteger)row {
    NSDictionary *section = [_sections objectAtIndex:row];
    JFShape shape = [[section objectForKey:@"shape"] intValue];
    NSString *heading = [section objectForKey:@"title"];
    // One cell per row, so each remembers how far it has been scrolled.
    NSString *cid = [NSString stringWithFormat:@"%d %@", shape, heading];
    JFShelfCell *cell = [self.tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[JFShelfCell alloc] initWithReuseIdentifier:cid pictureSize:JFShapeSize(shape) target:self
                                                        tap:@selector(posterTapped:) hold:@selector(posterHeld:)];
    }
    NSArray *items = [section objectForKey:@"items"];
    NSArray *tiles = [cell tilesWithHeading:heading count:[items count]];
    NSUInteger i = 0;
    for (JFPosterTile *tile in tiles) {
        NSDictionary *it = [items objectAtIndex:i++];
        NSString *iid = [it objectForKey:@"Id"];
        BOOL episode = [[it objectForKey:@"Type"] isEqualToString:@"Episode"];
        NSString *seriesId = [it objectForKey:@"SeriesId"];

        // As in Jellyfin: an episode is headed by its series, with the episode underneath.
        NSString *title = episode ? [it objectForKey:@"SeriesName"] : [it objectForKey:@"Name"];
        id year = [it objectForKey:@"ProductionYear"];
        NSString *subtitle = [year isKindOfClass:[NSNumber class]] ? [year stringValue] : @"";
        if (episode) subtitle = [self titleForItem:it];
        if ([self isMusic:it]) subtitle = [self subtitleForItem:it];
        if ([it objectForKey:@"CollectionType"]) subtitle = nil;

        NSString *type = @"Primary", *imageId = iid, *key = iid;
        int width = shape == JFShapeSquare ? 160 : 130;
        int height = shape == JFShapeSquare ? 160 : 195;
        if (shape == JFShapeWide) {
            // Episode and library pictures are already widescreen; a movie needs its backdrop.
            NSArray *backdrops = [it objectForKey:@"BackdropImageTags"];
            if (!episode && ![it objectForKey:@"CollectionType"] && [backdrops count]) type = @"Backdrop";
            key = [@"wide:" stringByAppendingString:iid];
            width = 360;
            height = 200;
        } else if (episode && [seriesId isKindOfClass:[NSString class]]) {
            imageId = key = seriesId;  // the series poster, not the episode still
        } else if (shape == JFShapeSquare) {
            key = [@"square:" stringByAppendingString:iid];  // lists cache a much smaller one
        }
        [tile setSubtitle:subtitle];
        [self fillTile:tile item:it title:title key:key type:type itemId:imageId width:width height:height];
    }
    return cell;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (_mode != JFModeHome) return tv.rowHeight;
    JFShape shape = [[[_sections objectAtIndex:ip.row] objectForKey:@"shape"] intValue];
    return [JFShelfCell rowHeightForPictureSize:JFShapeSize(shape)];
}

#pragma mark - Poster grid

- (UITableViewCell *)posterCellForRow:(NSInteger)row {
    NSUInteger columns = [self columns];
    NSString *cid = [NSString stringWithFormat:@"Grid%d-%u", _gridShape, (unsigned)columns];
    JFPosterCell *cell = [self.tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[JFPosterCell alloc] initWithColumns:columns pictureSize:JFShapeSize(_gridShape)
                                     reuseIdentifier:cid target:self
                                                 tap:@selector(posterTapped:) hold:@selector(posterHeld:)];
    }
    NSUInteger index = row * columns;
    for (JFPosterTile *tile in cell.tiles) {
        tile.hidden = index >= [_items count];
        if (!tile.hidden) {
            NSDictionary *it = [_items objectAtIndex:index];
            NSString *iid = [it objectForKey:@"Id"];
            NSString *key = iid, *title = [self titleForItem:it];
            if (_gridShape == JFShapeSquare) {
                BOOL album = [[it objectForKey:@"Type"] isEqualToString:@"MusicAlbum"];
                BOOL song = [[it objectForKey:@"Type"] isEqualToString:@"Audio"];
                // A song found by search shows its album's cover.
                id albumId = [it objectForKey:@"AlbumId"];
                if (song && [albumId isKindOfClass:[NSString class]]) iid = albumId;
                key = [@"square:" stringByAppendingString:iid];
                title = [it objectForKey:@"Name"];
                // Under an artist's own page the year says more than their name again.
                id year = [it objectForKey:@"ProductionYear"];
                NSString *subtitle = nil;
                if (album) {
                    subtitle = !_artist ? [self subtitleForItem:it]
                        : ([year isKindOfClass:[NSNumber class]] ? [year stringValue] : @"");
                }
                if (song) {
                    NSArray *artists = [it objectForKey:@"Artists"];
                    subtitle = [artists count] ? [artists componentsJoinedByString:@", "] : @"";
                }
                [tile setSubtitle:subtitle];
            } else {
                // An episode found by search shows its show's poster, with the show's name under it.
                BOOL episode = [[it objectForKey:@"Type"] isEqualToString:@"Episode"];
                id series = [it objectForKey:@"SeriesId"];
                if (episode && [series isKindOfClass:[NSString class]]) {
                    iid = series;
                    key = series;
                }
                id show = [it objectForKey:@"SeriesName"];
                [tile setSubtitle:(episode && [show isKindOfClass:[NSString class]]) ? show : nil];
            }
            BOOL square = _gridShape == JFShapeSquare;
            [self fillTile:tile item:it title:title key:key type:@"Primary" itemId:iid
                     width:(square ? 160 : 130) height:(square ? 160 : 195)];
        }
        index++;
    }
    return cell;
}

- (void)posterTapped:(JFPosterTile *)tile {
    [self openItem:tile.item atIndex:0];
}

- (void)posterHeld:(UILongPressGestureRecognizer *)press {
    if (press.state != UIGestureRecognizerStateBegan) return;
    JFPosterTile *tile = (JFPosterTile *)press.view;
    [self showActionsFor:tile.item fromView:tile];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index < 0) return;  // dismissed by tapping outside
    NSString *title = [sheet buttonTitleAtIndex:index];
    if ([title isEqualToString:@"Download"]) [self download:_held];
    else if ([title isEqualToString:@"Download Album"]) [self downloadAlbum:_held];
    else if ([title isEqualToString:@"Delete Download"]) [[JFDownloads shared] removeItemId:[_held objectForKey:@"Id"]];
    else if ([title hasSuffix:@"Favorites"]) [self toggleFavorite:_held];
    else if ([title isEqualToString:@"Add to Playlist"]) [JFPlaylistPicker addItem:_held from:self];
    else [self togglePlayed:_held];
}

- (void)togglePlayed:(NSDictionary *)it {
    [[JFClient shared] setPlayed:![self isPlayed:it] itemId:[it objectForKey:@"Id"]
                      completion:^(id result, NSError *error) {
        if (error) {
            [self showError:[error localizedDescription]];
            return;
        }
        [self fetchItems];
    }];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (_mode != JFModeList) return;  // posters handle their own taps
    NSDictionary *it = [self itemAt:ip];
    if ([self isDownloads]) {
        [self openDownload:it];
    } else {
        [self openItem:it atIndex:ip.row];
    }
}

- (void)openDownload:(NSDictionary *)it {
    NSString *iid = [it objectForKey:@"Id"];
    JFDownloads *downloads = [JFDownloads shared];
    if (![downloads isCompleteItemId:iid]) {
        [downloads retryItemId:iid];
        return;
    }
    if (![[it objectForKey:@"Type"] isEqualToString:@"Audio"]) {
        [self chooseStartForItem:it];
        return;
    }
    // Queue every downloaded track, starting with this one.
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSDictionary *other in _items) {
        if ([[other objectForKey:@"Type"] isEqualToString:@"Audio"]
            && [downloads isCompleteItemId:[other objectForKey:@"Id"]]) [tracks addObject:other];
    }
    [[JFPlayer shared] playTracks:tracks startingAt:[tracks indexOfObject:it]];
    [self showNowPlaying];
}

- (void)openItem:(NSDictionary *)it atIndex:(NSInteger)index {
    if ([it objectForKey:@"CollectionType"]) {
        ItemListViewController *library = [[ItemListViewController alloc] initForView:it];
        [self.navigationController pushViewController:library animated:YES];
    } else if ([[it objectForKey:@"Type"] isEqualToString:@"TvChannel"]) {
        [self playChannel:it];
    } else if ([[it objectForKey:@"Type"] isEqualToString:@"Program"]) {
        if (JFOnNow(it)) {
            [self playChannel:[it objectForKey:@"JFChannel"]];
            return;
        }
        [self showProgramDetails:it];  // later programmes can't be watched yet
    } else if ([[it objectForKey:@"Type"] isEqualToString:@"Series"]) {
        ItemListViewController *eps = [[ItemListViewController alloc] initForSeries:it];
        [self.navigationController pushViewController:eps animated:YES];
    } else if ([[it objectForKey:@"Type"] isEqualToString:@"MusicArtist"]) {
        ItemListViewController *albums = [[ItemListViewController alloc] initForArtist:it];
        [self.navigationController pushViewController:albums animated:YES];
    } else if ([[it objectForKey:@"Type"] isEqualToString:@"MusicAlbum"]) {
        ItemListViewController *tracks = [[ItemListViewController alloc] initForAlbum:it];
        [self.navigationController pushViewController:tracks animated:YES];
    } else if ([[it objectForKey:@"Type"] isEqualToString:@"BoxSet"]) {
        ItemListViewController *collection = [[ItemListViewController alloc] initForCollection:it];
        [self.navigationController pushViewController:collection animated:YES];
    } else if ([[it objectForKey:@"Type"] isEqualToString:@"Playlist"]) {
        ItemListViewController *playlist = [[ItemListViewController alloc] initForPlaylist:it];
        [self.navigationController pushViewController:playlist animated:YES];
    } else if (_playlist && [[it objectForKey:@"Type"] isEqualToString:@"Audio"]) {
        NSArray *tracks = [_items filteredArrayUsingPredicate:
                           [NSPredicate predicateWithFormat:@"Type == %@", @"Audio"]];
        [[JFPlayer shared] playTracks:tracks startingAt:[tracks indexOfObjectIdenticalTo:it]];
        [self showNowPlaying];
    } else if ([[it objectForKey:@"Type"] isEqualToString:@"Audio"] && [_searchBar.text length]) {
        [[JFPlayer shared] playTracks:[NSArray arrayWithObject:it] startingAt:0];  // the list mixes in albums
        [self showNowPlaying];
    } else if ([[it objectForKey:@"Type"] isEqualToString:@"Audio"]) {
        [[JFPlayer shared] playTracks:_items startingAt:index];
        [self showNowPlaying];
    } else if ([[it objectForKey:@"Type"] isEqualToString:@"Movie"]
               || [[it objectForKey:@"Type"] isEqualToString:@"MusicVideo"]) {
        ItemListViewController *movie = [[ItemListViewController alloc] initForMovie:it];
        [self.navigationController pushViewController:movie animated:YES];
    } else {
        [self chooseStartForItem:it];
    }
}

// Swipe a row to mark it watched or unwatched.
- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    if ([self isLiveTV]) return NO;
    return _mode == JFModeList && (_playlist || [self isDownloads] || ![self isMusic:[self itemAt:ip]]);
}

- (NSString *)tableView:(UITableView *)tv titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)ip {
    if ([self isDownloads]) return @"Delete";
    if (_playlist) return @"Remove";
    return [self isPlayed:[self itemAt:ip]] ? @"Unwatched" : @"Watched";
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style
                                     forRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *it = [self itemAt:ip];
    [tv setEditing:NO animated:YES];
    if ([self isDownloads]) {
        [[JFDownloads shared] removeItemId:[it objectForKey:@"Id"]];
    } else if (_playlist) {
        [[JFClient shared] removeEntry:[it objectForKey:@"PlaylistItemId"]
                          fromPlaylist:[_playlist objectForKey:@"Id"] completion:^(id result, NSError *error) {
            if (error) [self showError:[error localizedDescription]];
            [self fetchItems];
        }];
    } else {
        [self togglePlayed:it];
    }
}

#pragma mark - Playback

- (NSUInteger)beginPlaybackIntent {
    _playbackGeneration++;
    _preparing = NO;
    [_spinner stopAnimating];
    [_upNext cancel];
    _upNext = nil;
    return _playbackGeneration;
}

- (BOOL)canContinuePlaybackIntent:(NSUInteger)generation {
    if (_playbackInvalidated || generation != _playbackGeneration) return NO;
    UINavigationController *nav = self.navigationController;
    // A removed controller can have a nil navigation controller while retained by a callback.
    return nav != nil && nav.topViewController == self;
}

- (void)teardownMoviePlayer {
    MPMoviePlayerController *oldPlayer = _player;
    NSDictionary *oldPlaying = _playing;
    NSString *oldPlaySessionId = [_playSessionId copy];
    NSTimeInterval oldPosition = _position;
    if (oldPlayer && oldPlaying && [oldPlaySessionId length]) {
        // The finish notification may never arrive when a player is replaced or removed.
        if ([[oldPlaying objectForKey:@"Type"] isEqualToString:@"TvChannel"]) {
            [self report:JFPlaybackStopped paused:NO item:oldPlaying playSessionId:oldPlaySessionId
                position:oldPosition completion:nil];
        } else if ([[JFDownloads shared] isCompleteItemId:[oldPlaying objectForKey:@"Id"]]) {
            [[JFDownloads shared] setPosition:oldPosition forItemId:[oldPlaying objectForKey:@"Id"]];
        } else {
            [self report:JFPlaybackStopped paused:NO item:oldPlaying playSessionId:oldPlaySessionId
                position:oldPosition completion:nil];
        }
    }
    [_timer invalidate];
    _timer = nil;
    _resumeGeneration = 0;
    _resumeAlert.delegate = nil;
    [_resumeAlert dismissWithClickedButtonIndex:_resumeAlert.cancelButtonIndex animated:NO];
    _resumeAlert = nil;
    if ([[oldPlaying objectForKey:@"Type"] isEqualToString:@"TvChannel"]) [JFLiveProxy stop];
    _player = nil;
    if (oldPlayer) {
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:MPMoviePlayerPlaybackDidFinishNotification
                                                  object:oldPlayer];
        [oldPlayer stop];
    }
    MPMoviePlayerViewController *oldController = _movieController;
    _movieController = nil;
    if (oldController) [self dismissMoviePlayerViewControllerAnimated];
    [self removeSubtitles];
}

- (void)invalidatePlaybackForRemoval {
    _playbackInvalidated = YES;
    [self beginPlaybackIntent];
    [self teardownMoviePlayer];
    _resumeGeneration = 0;
    _playing = nil;
    _playSessionId = nil;
}

// Looks up the video's tracks, then calls back with nil if there is nothing to choose.
- (void)lookUpTracks:(NSDictionary *)it then:(void (^)(NSDictionary *source))then {
    if (_preparing) return;
    NSUInteger generation = _playbackGeneration;
    _preparing = YES;
    [_spinner startAnimating];
    [[JFClient shared] fetchMediaSourceForItemId:[it objectForKey:@"Id"] completion:^(id source, NSError *error) {
        if (![self canContinuePlaybackIntent:generation]) return;
        _preparing = NO;
        [_spinner stopAnimating];
        if (error) {
            [self showError:[error localizedDescription]];
            return;
        }
        then([JFOptionsViewController hasChoicesInSource:source] ? source : nil);
    }];
}

- (NSDictionary *)item:(NSDictionary *)it withStreams:(NSString *)params
              subtitle:(NSInteger)subtitle source:(NSDictionary *)source {
    NSMutableDictionary *copy = [it mutableCopy];
    [copy setObject:params forKey:@"JFStreamParams"];
    [copy removeObjectForKey:@"JFSubtitle"];
    if (subtitle >= 0) {
        [copy setObject:[NSNumber numberWithInteger:subtitle] forKey:@"JFSubtitle"];
        [copy setObject:[source objectForKey:@"Id"] forKey:@"JFSourceId"];
    }
    return copy;
}

- (void)chooseStartForItem:(NSDictionary *)it {
    NSUInteger generation = [self beginPlaybackIntent];
    // A downloaded copy already has its tracks fixed.
    if ([[JFDownloads shared] isCompleteItemId:[it objectForKey:@"Id"]]) {
        [self askResumeForItem:it];
        return;
    }
    [self lookUpTracks:it then:^(NSDictionary *source) {
        if (![self canContinuePlaybackIntent:generation]) return;
        if (!source) {
            [self askResumeForItem:it];
            return;
        }
        NSTimeInterval resume = [self resumePositionForItem:it];
        NSString *label = resume > 0 ? [@"Resume from " stringByAppendingString:[self timeString:resume]] : nil;
        JFOptionsViewController *options = [[JFOptionsViewController alloc]
            initWithSource:source action:@"Play" resume:label done:^(NSString *params, NSInteger subtitle, BOOL wantsResume) {
            if (![self canContinuePlaybackIntent:generation]) return;
            NSDictionary *chosen = [self item:it withStreams:params subtitle:subtitle source:source];
            if ([JFPrefs asksForTracks]) [self playItem:chosen from:(wantsResume ? resume : 0)];
            else [self askResumeForItem:chosen];
        }];
        if (![self canContinuePlaybackIntent:generation]) return;
        if ([JFPrefs asksForTracks]) [options presentFrom:self];
        else [options useDefaults];
    }];
}

- (void)download:(NSDictionary *)it {
    if ([[it objectForKey:@"Type"] isEqualToString:@"Audio"]) {
        [[JFDownloads shared] addItem:it];
        return;
    }
    [self lookUpTracks:it then:^(NSDictionary *source) {
        if (!source) {
            [[JFDownloads shared] addItem:it];
            return;
        }
        JFOptionsViewController *options = [[JFOptionsViewController alloc]
            initWithSource:source action:@"Download" resume:nil done:^(NSString *params, NSInteger subtitle, BOOL wantsResume) {
            [[JFDownloads shared] addItem:[self item:it withStreams:params subtitle:subtitle source:source]];
        }];
        if ([JFPrefs asksForTracks]) [options presentFrom:self];
        else [options useDefaults];
    }];
}

// For videos with nothing to choose but where to start.
- (void)askResumeForItem:(NSDictionary *)it {
    NSTimeInterval resume = [self resumePositionForItem:it];
    if (resume <= 0) {
        [self playItem:it from:0];
        return;
    }
    _playing = it;
    _resumeGeneration = _playbackGeneration;
    _resumeAlert.delegate = nil;
    [_resumeAlert dismissWithClickedButtonIndex:_resumeAlert.cancelButtonIndex animated:NO];
    _resumeAlert = [[UIAlertView alloc] initWithTitle:[it objectForKey:@"Name"]
                                                message:nil
                                               delegate:self
                                      cancelButtonTitle:@"Cancel"
                                      otherButtonTitles:
                      [@"Resume from " stringByAppendingString:[self timeString:resume]],
                      @"Start from beginning", nil];
    [_resumeAlert show];
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    if (alert != _resumeAlert || _resumeGeneration != _playbackGeneration) return;
    NSUInteger generation = _resumeGeneration;
    NSDictionary *item = _playing;
    _resumeAlert.delegate = nil;
    _resumeAlert = nil;
    _resumeGeneration = 0;
    if (index == alert.cancelButtonIndex) return;
    if (![self canContinuePlaybackIntent:generation]) return;
    BOOL resume = (index == alert.firstOtherButtonIndex);
    [self playItem:item from:(resume ? [self resumePositionForItem:item] : 0)];
}

// Straight into an episode, with the preferred languages and no questions.
- (void)showProgramDetails:(NSDictionary *)it {
    id about = [it objectForKey:@"Overview"];
    NSString *message = [NSString stringWithFormat:@"%@\n%@", [[it objectForKey:@"JFChannel"] objectForKey:@"Name"],
                         JFTimeRange(it)];
    if ([about isKindOfClass:[NSString class]] && [about length]) message = [message stringByAppendingFormat:@"\n\n%@", about];
    [[[UIAlertView alloc] initWithTitle:[it objectForKey:@"Name"] message:message delegate:nil
                      cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
}

// A live channel has to be opened on the server first; it has no position to resume.
- (void)playChannel:(NSDictionary *)channel {
    NSUInteger generation = [self beginPlaybackIntent];
    _preparing = YES;
    [_spinner startAnimating];
    [[JFClient shared] fetchLiveSourceForChannel:[channel objectForKey:@"Id"]
                                      completion:^(id source, NSError *error) {
        if (![self canContinuePlaybackIntent:generation]) return;
        _preparing = NO;
        [_spinner stopAnimating];
        id sourceId = [source isKindOfClass:[NSDictionary class]] ? [source objectForKey:@"Id"] : nil;
        if (error || ![sourceId isKindOfClass:[NSString class]] || ![sourceId length]) {
            [self showError:error ? [error localizedDescription] : @"This channel isn't available right now."];
            return;
        }
        NSMutableDictionary *live = [channel mutableCopy];
        [live setObject:sourceId forKey:@"JFLiveSource"];
        if ([[source objectForKey:@"LiveStreamId"] isKindOfClass:[NSString class]]) {
            [live setObject:[source objectForKey:@"LiveStreamId"] forKey:@"JFLiveStream"];
        }
        [self playItem:live from:0];
    }];
}

- (void)playNext:(NSDictionary *)it {
    NSUInteger generation = [self beginPlaybackIntent];
    NSTimeInterval start = [self resumePositionForItem:it];
    if ([[JFDownloads shared] isCompleteItemId:[it objectForKey:@"Id"]]) {
        [self playItem:it from:start];
        return;
    }
    [self lookUpTracks:it then:^(NSDictionary *source) {
        if (![self canContinuePlaybackIntent:generation]) return;
        if (!source) {
            [self playItem:it from:start];
            return;
        }
        JFOptionsViewController *options = [[JFOptionsViewController alloc]
            initWithSource:source action:@"Play" resume:nil done:^(NSString *params, NSInteger subtitle, BOOL resume) {
            if (![self canContinuePlaybackIntent:generation]) return;
            [self playItem:[self item:it withStreams:params subtitle:subtitle source:source] from:start];
        }];
        if ([self canContinuePlaybackIntent:generation]) [options useDefaults];
    }];
}

- (void)playItem:(NSDictionary *)it from:(NSTimeInterval)start {
    UINavigationController *nav = self.navigationController;
    if (_playbackInvalidated || !nav || nav.topViewController != self) return;
    NSUInteger generation = [self beginPlaybackIntent];
    [self teardownMoviePlayer];
    [[JFPlayer shared] stop];  // don't play music over a video
    _playing = it;
    _playSessionId = [NSString stringWithFormat:@"jellyold%lld",
                      (long long)([[NSDate date] timeIntervalSince1970] * 1000)];
    _position = start;
    _resumeAt = start;
    _ticks = 0;
    _playerGeneration = generation;

    NSURL *url = [[JFDownloads shared] playbackURLForItemId:[it objectForKey:@"Id"]];  // saved copy first
    if (!url) url = [[JFClient shared] streamURLForItem:it playSessionId:_playSessionId];
    BOOL live = [[it objectForKey:@"Type"] isEqualToString:@"TvChannel"];
    if (live && url) {
        // A channel goes through the iPad's own relay, which hands the player a live window. Jellyfin's
        // playlist only grows, and iOS 5's player stops after the first few pieces when given that.
        // Never fall back to the remote URL: that would bypass both the relay's origin checks and live window.
        url = [JFLiveProxy startWithMasterURL:url];
    }
    if (!url) {
        if (live && [_playSessionId length]) {
            [self report:JFPlaybackStopped paused:NO item:_playing playSessionId:_playSessionId
                position:_position completion:nil];
        }
        _playing = nil;
        _playSessionId = nil;
        [self showError:@"This item doesn't have a playable stream."];
        return;
    }
    MPMoviePlayerViewController *vc = [[MPMoviePlayerViewController alloc] initWithContentURL:url];
    _movieController = vc;
    _player = vc.moviePlayer;
    _player.movieSourceType = MPMovieSourceTypeStreaming;
    if (start > 0) _player.initialPlaybackTime = start;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playbackFinished:)
                                                 name:MPMoviePlayerPlaybackDidFinishNotification
                                               object:_player];
    [self presentMoviePlayerViewControllerAnimated:vc];
    [self showSubtitlesFor:it];

    [self report:JFPlaybackStarted paused:NO completion:nil];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self
                                            selector:@selector(playbackTick:)
                                            userInfo:[NSNumber numberWithUnsignedInteger:generation] repeats:YES];
}

#pragma mark - Subtitles

- (void)showSubtitlesFor:(NSDictionary *)it {
    [self removeSubtitles];
    NSData *saved = [[JFDownloads shared] subtitleDataForItemId:[it objectForKey:@"Id"]];
    if (saved) {
        [self startSubtitles:saved];
        return;
    }
    NSURL *url = [[JFClient shared] subtitleURLForItem:it];
    if (!url) return;
    NSUInteger generation = _playerGeneration;
    [NSURLConnection sendAsynchronousRequest:[NSURLRequest requestWithURL:url
                                                              cachePolicy:NSURLRequestUseProtocolCachePolicy
                                                          timeoutInterval:120]  // may need extracting first
                                       queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        if (!_player || generation != _playerGeneration) return;  // that playback has ended
        if (!error && [response isKindOfClass:[NSHTTPURLResponse class]]
            && [(NSHTTPURLResponse *)response statusCode] == 200) [self startSubtitles:data];
    }];
}

- (void)startSubtitles:(NSData *)data {
    _cues = [[JFSubtitles alloc] initWithData:data];
    if (!_cues) return;
    UIView *video = _player.view;
    _caption = [[UILabel alloc] initWithFrame:CGRectZero];
    _caption.numberOfLines = 0;
    _caption.font = [UIFont boldSystemFontOfSize:[JFPrefs subtitlePointSize]];
    _caption.textColor = [UIColor whiteColor];
    _caption.textAlignment = (NSTextAlignment)1;  // centred, using the iOS 5 value
    _caption.shadowColor = [UIColor blackColor];
    _caption.shadowOffset = CGSizeMake(0, 2);
    _caption.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    _caption.userInteractionEnabled = NO;  // taps still reach the player
    _caption.hidden = YES;
    [video addSubview:_caption];

    _captionsOff = NO;
    _captionDelay = 0;
    _captionBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 360, 44)];
    _captionBar.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
    _captionToggle = [self captionButton:@"Subtitles: On" x:0 width:160 action:@selector(toggleCaptions)];
    [self captionButton:@"Earlier" x:160 width:100 action:@selector(captionsEarlier)];
    [self captionButton:@"Later" x:260 width:100 action:@selector(captionsLater)];
    [video addSubview:_captionBar];
    // Any tap on the video brings the buttons back, as it does the player's own controls.
    _videoTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(showCaptionBar)];
    _videoTap.cancelsTouchesInView = NO;
    _videoTap.delegate = self;
    [video addGestureRecognizer:_videoTap];
    [self showCaptionBar];

    _captionTimer = [NSTimer scheduledTimerWithTimeInterval:0.2 target:self
                                                   selector:@selector(captionTick:)
                                                   userInfo:[NSNumber numberWithUnsignedInteger:_playerGeneration]
                                                   repeats:YES];
}

- (UIButton *)captionButton:(NSString *)title x:(CGFloat)x width:(CGFloat)width action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(x, 0, width, 44);
    b.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    b.showsTouchWhenHighlighted = YES;
    [b setTitle:title forState:UIControlStateNormal];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_captionBar addSubview:b];
    return b;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
    return YES;  // the player needs the same taps
}

- (void)showCaptionBar {
    _barShown = [NSDate date];
    _captionBar.hidden = NO;
}

- (void)toggleCaptions {
    _captionsOff = !_captionsOff;
    [_captionToggle setTitle:(_captionsOff ? @"Subtitles: Off" : @"Subtitles: On") forState:UIControlStateNormal];
    [self showCaptionBar];
}

- (void)nudgeCaptions:(NSTimeInterval)seconds {
    _captionDelay += seconds;
    [_captionToggle setTitle:[NSString stringWithFormat:@"Delay: %+.1f s", _captionDelay]
                    forState:UIControlStateNormal];
    _captionsOff = NO;
    [self showCaptionBar];
}

- (void)captionsEarlier { [self nudgeCaptions:-0.5]; }
- (void)captionsLater { [self nudgeCaptions:0.5]; }

- (void)captionTick:(NSTimer *)timer {
    if (timer != _captionTimer || [[timer userInfo] unsignedIntegerValue] != _playerGeneration || !_player) return;
    NSTimeInterval t = _player.currentPlaybackTime;
    NSString *text = (t > 0 && !_captionsOff) ? [_cues textAtTime:t - _captionDelay] : @"";
    UIView *video = _caption.superview;
    CGSize area = video.bounds.size;
    CGSize fit = [text sizeWithFont:_caption.font constrainedToSize:CGSizeMake(area.width - 80, area.height / 2)
                      lineBreakMode:(NSLineBreakMode)0];  // word wrap
    _caption.text = text;
    _caption.hidden = ![text length];
    // Near the bottom, leaving the very edge clear. Recomputed so rotation is handled.
    _caption.frame = CGRectMake(floorf((area.width - fit.width) / 2) - 10, area.height - fit.height - 60,
                                fit.width + 20, fit.height + 6);
    [video bringSubviewToFront:_caption];

    if (-[_barShown timeIntervalSinceNow] > 6) _captionBar.hidden = YES;
    _captionBar.frame = CGRectMake(area.width - 370, 76, 360, 44);  // under the player's top bar
    [video bringSubviewToFront:_captionBar];
}

- (void)removeSubtitles {
    [_captionTimer invalidate];
    _captionTimer = nil;
    [_caption removeFromSuperview];
    [_captionBar removeFromSuperview];
    [_videoTap.view removeGestureRecognizer:_videoTap];
    _captionBar = nil;
    _videoTap = nil;
    _caption = nil;
    _cues = nil;
}

- (void)report:(JFPlaybackEvent)event paused:(BOOL)paused completion:(JFCompletion)done {
    [self report:event paused:paused item:_playing playSessionId:_playSessionId
        position:_position completion:done];
}

- (void)report:(JFPlaybackEvent)event paused:(BOOL)paused item:(NSDictionary *)item
  playSessionId:(NSString *)playSessionId position:(NSTimeInterval)position completion:(JFCompletion)done {
    if ([[item objectForKey:@"Type"] isEqualToString:@"TvChannel"]) {  // nothing to resume or mark watched
        if (event == JFPlaybackStopped && [playSessionId length]) {
            // Otherwise the server keeps converting the channel, and holding its tuner, for about a minute.
            [[JFClient shared] stopEncodingForPlaySession:playSessionId
                                               completion:(done ? done : ^(id result, NSError *error) {})];
        } else if (done) {
            done(nil, nil);
        }
        return;
    }
    [[JFClient shared] reportPlayback:event
                               itemId:[item objectForKey:@"Id"]
                        playSessionId:playSessionId
                             position:position
                               paused:paused
                           completion:(done ? done : ^(id result, NSError *error) {})];
}

// Runs every second: remember the position, and report it every 10 seconds.
- (void)playbackTick:(NSTimer *)timer {
    if (timer != _timer || [[timer userInfo] unsignedIntegerValue] != _playerGeneration || !_player) return;
    MPMoviePlaybackState state = _player.playbackState;
    if (state != MPMoviePlaybackStatePlaying && state != MPMoviePlaybackStatePaused) return;
    NSTimeInterval t = _player.currentPlaybackTime;
    if (!(t > 0)) return;  // also rejects NaN while the stream is loading

    if (_resumeAt > 0) {
        // initialPlaybackTime isn't always honoured for HLS, so seek once if it wasn't.
        if (state != MPMoviePlaybackStatePlaying) return;
        if (t < _resumeAt - 30) _player.currentPlaybackTime = _resumeAt;
        _resumeAt = 0;
        return;
    }
    _position = t;
    if (++_ticks % 10 == 0) {
        [self report:JFPlaybackProgress paused:(state == MPMoviePlaybackStatePaused) completion:nil];
    }
}

- (void)playbackFinished:(NSNotification *)n {
    MPMoviePlayerController *finishedPlayer = [n object];
    if (!_player || finishedPlayer != _player) {
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:MPMoviePlayerPlaybackDidFinishNotification
                                                  object:finishedPlayer];
        return;
    }
    NSUInteger intentGeneration = _playbackGeneration;
    NSUInteger playerGeneration = _playerGeneration;
    BOOL callbacksCurrent = intentGeneration == playerGeneration;
    NSDictionary *finishedItem = _playing;
    NSString *finishedPlaySessionId = [_playSessionId copy];
    NSTimeInterval finishedPosition = _position;
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:MPMoviePlayerPlaybackDidFinishNotification
                                                  object:finishedPlayer];
    [_timer invalidate];
    _timer = nil;
    [self removeSubtitles];

    int reason = [[[n userInfo] objectForKey:MPMoviePlayerPlaybackDidFinishReasonUserInfoKey] intValue];
    // A dropped stream can also report "ended", so only trust it close to the real end.
    NSTimeInterval duration = [[finishedItem objectForKey:@"RunTimeTicks"] longLongValue] / 10000000.0;
    if (reason == MPMovieFinishReasonPlaybackEnded && duration > 0 && finishedPosition > duration * 0.9) {
        finishedPosition = duration;
    }
    _position = finishedPosition;
    if ([[JFDownloads shared] isCompleteItemId:[finishedItem objectForKey:@"Id"]]) {
        // Saved locally too, so it works with no server; passed on when there is one.
        [[JFDownloads shared] setPosition:finishedPosition forItemId:[finishedItem objectForKey:@"Id"]];
        if (callbacksCurrent && playerGeneration == _playerGeneration
            && intentGeneration == _playbackGeneration) [self fetchItems];
    } else {
        [self report:JFPlaybackStopped paused:NO item:finishedItem
            playSessionId:finishedPlaySessionId position:finishedPosition completion:^(id result, NSError *error) {
            if (callbacksCurrent && playerGeneration == _playerGeneration
                && intentGeneration == _playbackGeneration) [self fetchItems];
        }];
    }
    if ([[finishedItem objectForKey:@"Type"] isEqualToString:@"TvChannel"]) [JFLiveProxy stop];
    _player = nil;
    _movieController = nil;
    _playing = nil;
    _playSessionId = nil;

    // Only when it ran to the end, not when closed with Done.
    if (reason == MPMovieFinishReasonPlaybackEnded && duration > 0 && finishedPosition >= duration
        && intentGeneration == playerGeneration && [JFPrefs autoplaysNext]) {
        _upNext = [[JFUpNext alloc] init];
        ItemListViewController *__weak weakSelf = self;
        [_upNext offerAfter:finishedItem play:^(NSDictionary *next) {
            ItemListViewController *strong = weakSelf;
            if (!strong || intentGeneration != strong->_playbackGeneration
                || playerGeneration != strong->_playerGeneration) return;
            [strong playNext:next];
        }];
    }

    if (reason == MPMovieFinishReasonPlaybackError) {
        // MPMoviePlayerViewController dismisses itself. Do not show a stale error over a newer player.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (callbacksCurrent && intentGeneration == _playbackGeneration
                && playerGeneration == _playerGeneration) {
                [self showError:@"Playback failed. Check the Jellyfin server's ffmpeg log."];
            }
        });
    }
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {
    return YES;
}

@end
