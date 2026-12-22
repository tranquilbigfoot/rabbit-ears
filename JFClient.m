#import "JFClient.h"
#import "JFPrefs.h"

// ---- Video quality is chosen on the settings screen; see JFPrefs.m ----

static NSString *const kDeviceId  = @"jellyold-ipad1";
static NSString *const kServerKey = @"jf_server";
static NSString *const kTokenKey  = @"jf_token";
static NSString *const kUserKey   = @"jf_user";

// Draws the picture once so it is held ready to show.
static UIImage *JFUnpacked(UIImage *image) {
    CGImageAlphaInfo alpha = CGImageGetAlphaInfo(image.CGImage);
    BOOL opaque = alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipFirst
        || alpha == kCGImageAlphaNoneSkipLast;
    UIGraphicsBeginImageContextWithOptions(image.size, opaque, image.scale);
    [image drawAtPoint:CGPointZero];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result ? result : image;
}

@implementation JFClient

+ (JFClient *)shared {
    static JFClient *client = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ client = [[JFClient alloc] init]; });
    return client;
}

+ (NSString *)normalizeServer:(NSString *)input {
    NSString *s = [input stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![s hasPrefix:@"http://"] && ![s hasPrefix:@"https://"]) {
        s = [@"http://" stringByAppendingString:s];
    }
    while ([s hasSuffix:@"/"]) {
        s = [s substringToIndex:[s length] - 1];
    }
    return s;
}

#pragma mark - Session

- (void)loadSaved {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    self.baseURL = [d stringForKey:kServerKey];
    self.token   = [d stringForKey:kTokenKey];
    self.userId  = [d stringForKey:kUserKey];
}

- (BOOL)isLoggedIn {
    return [self.baseURL length] && [self.token length] && [self.userId length];
}

- (void)logout {
    self.token = nil;
    self.userId = nil;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d removeObjectForKey:kTokenKey];
    [d removeObjectForKey:kUserKey];
    [d synchronize];
}

#pragma mark - HTTP

- (NSError *)errorWithMessage:(NSString *)msg code:(NSInteger)code {
    NSDictionary *info = [NSDictionary dictionaryWithObject:msg forKey:NSLocalizedDescriptionKey];
    return [NSError errorWithDomain:@"JellyOld" code:code userInfo:info];
}

- (NSString *)authHeader {
    NSMutableString *h = [NSMutableString stringWithFormat:
        @"MediaBrowser Client=\"Rabbit Ears\", Device=\"iPad\", DeviceId=\"%@\", Version=\"0.3.0\"", kDeviceId];
    if ([self.token length]) {
        [h appendFormat:@", Token=\"%@\"", self.token];
    }
    return h;
}

- (void)requestPath:(NSString *)path
             method:(NSString *)method
               body:(NSData *)body
         completion:(JFCompletion)done {
    NSURL *url = [NSURL URLWithString:[self.baseURL stringByAppendingString:path]];
    if (!url) {
        done(nil, [self errorWithMessage:@"That server address doesn't look valid." code:-1]);
        return;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestUseProtocolCachePolicy
                                                   timeoutInterval:20];
    [req setHTTPMethod:method];
    [req setValue:[self authHeader] forHTTPHeaderField:@"Authorization"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (body) {
        [req setHTTPBody:body];
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }

    [NSURLConnection sendAsynchronousRequest:req
                                       queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *resp, NSData *data, NSError *err) {
        // iOS 5 reports many 401 responses as this error instead of handing us the status code.
        BOOL unauthorized = [[err domain] isEqualToString:NSURLErrorDomain]
            && [err code] == NSURLErrorUserCancelledAuthentication;
        if (err && !unauthorized) {
            done(nil, err);
            return;
        }
        NSInteger code = unauthorized ? 401 : [(NSHTTPURLResponse *)resp statusCode];
        if (code < 200 || code >= 300) {
            NSString *msg = [NSString stringWithFormat:@"Server returned HTTP %d.", (int)code];
            if (code == 401) {
                msg = [path isEqualToString:@"/Users/AuthenticateByName"]
                    ? @"Wrong username or password."
                    : @"The server rejected the saved sign-in. Sign out and sign in again.";
            }
            done(nil, [self errorWithMessage:msg code:code]);
            return;
        }
        id json = nil;
        if ([data length]) {
            NSError *jerr = nil;
            json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jerr];
            if (!json) {
                done(nil, [self errorWithMessage:@"Couldn't read the server's response." code:-2]);
                return;
            }
        }
        done(json, nil);
    }];
}

#pragma mark - API

- (void)loginWithServer:(NSString *)server
                   user:(NSString *)user
               password:(NSString *)password
             completion:(JFCompletion)done {
    self.baseURL = [JFClient normalizeServer:server];
    self.token = nil;
    self.userId = nil;

    NSDictionary *payload = [NSDictionary dictionaryWithObjectsAndKeys:
                             user, @"Username",
                             (password ? password : @""), @"Pw",
                             nil];
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];

    [self requestPath:@"/Users/AuthenticateByName" method:@"POST" body:body
           completion:^(id result, NSError *error) {
        if (error) {
            done(nil, error);
            return;
        }
        [self finishSignIn:result username:user completion:done];
    }];
}

// Keeps the token and who it belongs to.
- (void)finishSignIn:(id)result username:(NSString *)user completion:(JFCompletion)done {
    NSString *tok = [result objectForKey:@"AccessToken"];
    NSString *uid = [[result objectForKey:@"User"] objectForKey:@"Id"];
    if (![tok length] || ![uid length]) {
        done(nil, [self errorWithMessage:@"Unexpected response from the server." code:-3]);
        return;
    }
    self.token = tok;
    self.userId = uid;

    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setObject:self.baseURL forKey:kServerKey];
    [d setObject:tok forKey:kTokenKey];
    [d setObject:uid forKey:kUserKey];
    [d setObject:user forKey:@"jf_username"];
    [d synchronize];

    done(result, nil);
}

- (void)startQuickConnectWithServer:(NSString *)server completion:(JFCompletion)done {
    self.baseURL = [JFClient normalizeServer:server];
    self.token = nil;
    self.userId = nil;
    [self requestPath:@"/QuickConnect/Initiate" method:@"POST" body:nil completion:done];
}

- (void)checkQuickConnect:(NSString *)secret completion:(JFCompletion)done {
    [self requestPath:[@"/QuickConnect/Connect?secret=" stringByAppendingString:[self escape:secret]]
               method:@"GET" body:nil completion:^(id result, NSError *error) {
        done(error ? nil : [result objectForKey:@"Authenticated"], error);
    }];
}

- (void)loginWithQuickConnect:(NSString *)secret completion:(JFCompletion)done {
    NSData *body = [NSJSONSerialization dataWithJSONObject:[NSDictionary dictionaryWithObject:secret forKey:@"Secret"]
                                                   options:0 error:NULL];
    [self requestPath:@"/Users/AuthenticateWithQuickConnect" method:@"POST" body:body
           completion:^(id result, NSError *error) {
        if (error) {
            done(nil, error);
            return;
        }
        NSString *name = [[result objectForKey:@"User"] objectForKey:@"Name"];
        [self finishSignIn:result username:(name ? name : @"") completion:done];
    }];
}

- (void)fetchLibraryOfTypes:(NSString *)types completion:(JFCompletion)done {
    NSString *path = [NSString stringWithFormat:
        @"/Users/%@/Items?Recursive=true&IncludeItemTypes=%@&SortBy=SortName&SortOrder=Ascending"
        @"&Fields=ProductionYear&ImageTypeLimit=1&EnableTotalRecordCount=false",
        self.userId, types];
    [self requestPath:path method:@"GET" body:nil completion:^(id result, NSError *error) {
        done(error ? nil : [result objectForKey:@"Items"], error);
    }];
}

// Escapes everything that could end a query parameter; this is the pre-iOS 7 way to do it.
- (NSString *)escape:(NSString *)term {
    return CFBridgingRelease(CFURLCreateStringByAddingPercentEscapes(
        NULL, (__bridge CFStringRef)term, NULL, CFSTR(":/?#[]@!$&'()*+,;="), kCFStringEncodingUTF8));
}

- (void)fetchArtistsMatching:(NSString *)term completion:(JFCompletion)done {
    NSString *path = [NSString stringWithFormat:
        @"/Artists/AlbumArtists?userId=%@&SortBy=SortName&SortOrder=Ascending"
        @"&ImageTypeLimit=1&EnableTotalRecordCount=false", self.userId];
    if ([term length]) path = [path stringByAppendingFormat:@"&searchTerm=%@", [self escape:term]];
    [self fetchItemsAtPath:path completion:done];
}

- (void)fetchAlbumsByArtist:(NSString *)artistId completion:(JFCompletion)done {
    [self fetchItemsAtPath:[NSString stringWithFormat:
        @"/Users/%@/Items?AlbumArtistIds=%@&Recursive=true&IncludeItemTypes=MusicAlbum"
        @"&SortBy=ProductionYear,SortName&Fields=ProductionYear&EnableTotalRecordCount=false",
        self.userId, artistId] completion:done];
}

- (void)searchFor:(NSString *)term types:(NSString *)types completion:(JFCompletion)done {
    NSString *escaped = [self escape:term];
    NSString *path = [NSString stringWithFormat:
        @"/Users/%@/Items?Recursive=true&IncludeItemTypes=%@&searchTerm=%@"
        @"&Limit=100&Fields=ProductionYear,MediaSources&ImageTypeLimit=1&EnableTotalRecordCount=false",
        self.userId, types, escaped];
    [self requestPath:path method:@"GET" body:nil completion:^(id result, NSError *error) {
        if (error) {
            done(nil, error);
            return;
        }
        // Whole titles first (movies, shows, albums), then the episodes and songs inside them.
        NSMutableArray *whole = [NSMutableArray array], *parts = [NSMutableArray array];
        for (NSDictionary *it in [result objectForKey:@"Items"]) {
            NSString *type = [it objectForKey:@"Type"];
            [([type isEqualToString:@"Episode"] || [type isEqualToString:@"Audio"] ? parts : whole) addObject:it];
        }
        [whole addObjectsFromArray:parts];
        done(whole, nil);
    }];
}

- (void)fetchTracksForAlbum:(NSString *)albumId completion:(JFCompletion)done {
    NSString *path = [NSString stringWithFormat:
        @"/Users/%@/Items?ParentId=%@&Recursive=true&IncludeItemTypes=Audio"
        @"&SortBy=ParentIndexNumber,IndexNumber,SortName&Fields=MediaSources&EnableTotalRecordCount=false",
        self.userId, albumId];
    [self requestPath:path method:@"GET" body:nil completion:^(id result, NSError *error) {
        done(error ? nil : [result objectForKey:@"Items"], error);
    }];
}

- (NSURL *)audioURLForTrack:(NSDictionary *)track {
    NSString *itemId = [track objectForKey:@"Id"];
    NSArray *sources = [track objectForKey:@"MediaSources"];
    NSDictionary *source = [sources count] ? [sources objectAtIndex:0] : nil;
    NSString *container = [source objectForKey:@"Container"];
    NSDictionary *audio = nil;
    for (NSDictionary *stream in [source objectForKey:@"MediaStreams"]) {
        if ([[stream objectForKey:@"Type"] isEqual:@"Audio"]) { audio = stream; break; }
    }
    NSString *codec = [audio objectForKey:@"Codec"];

    // The iPad 1 plays MP3, AAC and CD-quality Apple Lossless itself.
    BOOL direct = [container isEqual:@"mp3"];
    if ([container isEqual:@"m4a"]) {
        direct = [codec isEqual:@"aac"]
            || ([codec isEqual:@"alac"]
                && [[audio objectForKey:@"SampleRate"] intValue] <= 48000
                && [[audio objectForKey:@"BitDepth"] intValue] <= 16);
    }

    // Converted to MP3, not AAC: the server's AAC encoder adds loud spikes that sound like scratches.
    NSString *s;
    if (direct) {
        s = [NSString stringWithFormat:@"%@/Audio/%@/stream.%@?static=true&ApiKey=%@",
             self.baseURL, itemId, container, self.token];
    } else {
        s = [NSString stringWithFormat:
             @"%@/Audio/%@/master.m3u8?MediaSourceId=%@&DeviceId=%@&ApiKey=%@&AudioCodec=mp3"
             @"&AudioBitrate=%d&AudioSampleRate=44100&TranscodingMaxAudioChannels=2"
             @"&SegmentContainer=ts&PlaySessionId=jellyold%lld",
             self.baseURL, itemId, itemId, kDeviceId, self.token,
             (int)([track objectForKey:@"JFAudioRate"] ? [[track objectForKey:@"JFAudioRate"] integerValue]
                   : [JFPrefs integerFor:JFMusicRateKey fallback:JFDefaultAudioRate]) * 1000,
             (long long)([[NSDate date] timeIntervalSince1970] * 1000)];
    }
    return [NSURL URLWithString:s];
}

- (void)fetchResumeWithCompletion:(JFCompletion)done {
    NSString *path = [NSString stringWithFormat:
        @"/UserItems/Resume?userId=%@&mediaTypes=Video&limit=12&enableTotalRecordCount=false", self.userId];
    [self requestPath:path method:@"GET" body:nil completion:^(id result, NSError *error) {
        done(error ? nil : [result objectForKey:@"Items"], error);
    }];
}

- (void)fetchItemsAtPath:(NSString *)path completion:(JFCompletion)done {
    [self requestPath:path method:@"GET" body:nil completion:^(id result, NSError *error) {
        done(error ? nil : [result objectForKey:@"Items"], error);
    }];
}

- (void)fetchNextUpWithCompletion:(JFCompletion)done {
    // Partly watched episodes are left to Continue Watching.
    [self fetchItemsAtPath:[NSString stringWithFormat:
        @"/Shows/NextUp?userId=%@&limit=16&enableResumable=false", self.userId] completion:done];
}

- (void)fetchLatestInView:(NSString *)viewId completion:(JFCompletion)done {
    // New episodes of one series are grouped into the series itself. This reply is a bare array.
    NSString *path = [NSString stringWithFormat:
        @"/Items/Latest?userId=%@&parentId=%@&limit=16&fields=ProductionYear", self.userId, viewId];
    [self requestPath:path method:@"GET" body:nil completion:done];
}

- (void)fetchServerVersionWithCompletion:(JFCompletion)done {
    [self requestPath:@"/System/Info/Public" method:@"GET" body:nil completion:^(id result, NSError *error) {
        done(error ? nil : [result objectForKey:@"Version"], error);
    }];
}

- (void)fetchItem:(NSString *)itemId completion:(JFCompletion)done {
    [self requestPath:[NSString stringWithFormat:@"/Users/%@/Items/%@", self.userId, itemId]
               method:@"GET" body:nil completion:done];
}

- (void)fetchItemsOfTypes:(NSString *)types inView:(NSString *)viewId sortBy:(NSString *)sortBy
               descending:(BOOL)descending genre:(NSString *)genre year:(NSString *)year
                unwatched:(BOOL)unwatched completion:(JFCompletion)done {
    NSMutableString *path = [NSMutableString stringWithFormat:
        @"/Users/%@/Items?Recursive=true&IncludeItemTypes=%@&SortBy=%@&SortOrder=%@"
        @"&Fields=ProductionYear&ImageTypeLimit=1&EnableTotalRecordCount=false",
        self.userId, types, sortBy, descending ? @"Descending" : @"Ascending"];
    if (viewId) [path appendFormat:@"&ParentId=%@", viewId];
    if (genre) [path appendFormat:@"&Genres=%@", [self escape:genre]];
    if (year) [path appendFormat:@"&Years=%@", year];
    if (unwatched) [path appendString:@"&Filters=IsUnplayed"];
    [self fetchItemsAtPath:path completion:done];
}

- (void)fetchNamesOfKind:(NSString *)kind types:(NSString *)types inView:(NSString *)viewId
              completion:(JFCompletion)done {
    // The server's own /Years takes several seconds, so the years are read off the titles instead.
    if ([kind isEqualToString:@"Years"]) {
        NSString *all = [NSString stringWithFormat:
            @"/Users/%@/Items?Recursive=true&IncludeItemTypes=%@"
            @"&EnableImages=false&EnableUserData=false&EnableTotalRecordCount=false", self.userId, types];
        if (viewId) all = [all stringByAppendingFormat:@"&ParentId=%@", viewId];
        [self fetchItemsAtPath:all completion:^(id items, NSError *error) {
            NSMutableSet *years = [NSMutableSet set];
            for (NSDictionary *item in items) {
                id year = [item objectForKey:@"ProductionYear"];
                if ([year isKindOfClass:[NSNumber class]]) [years addObject:[year stringValue]];
            }
            done(error ? nil : [years allObjects], error);
        }];
        return;
    }
    NSString *path = [NSString stringWithFormat:@"/%@?userId=%@&includeItemTypes=%@&recursive=true&sortBy=SortName",
                      kind, self.userId, types];
    if (viewId) path = [path stringByAppendingFormat:@"&parentId=%@", viewId];
    [self fetchItemsAtPath:path completion:^(id items, NSError *error) {
        done(error ? nil : [items valueForKey:@"Name"], error);
    }];
}

- (void)setFavorite:(BOOL)favorite itemId:(NSString *)itemId completion:(JFCompletion)done {
    NSString *path = [NSString stringWithFormat:@"/UserFavoriteItems/%@?userId=%@", itemId, self.userId];
    [self requestPath:path method:(favorite ? @"POST" : @"DELETE") body:nil completion:done];
}

- (void)fetchFavoritesOfTypes:(NSString *)types completion:(JFCompletion)done {
    [self fetchItemsAtPath:[NSString stringWithFormat:
        @"/Users/%@/Items?Recursive=true&IncludeItemTypes=%@&Filters=IsFavorite&SortBy=SortName"
        @"&SortOrder=Ascending&Fields=ProductionYear&EnableTotalRecordCount=false",
        self.userId, types] completion:done];
}

- (void)fetchPlaylistsWithCompletion:(JFCompletion)done {
    [self fetchItemsAtPath:[NSString stringWithFormat:
        @"/Users/%@/Items?Recursive=true&IncludeItemTypes=Playlist&SortBy=SortName&SortOrder=Ascending"
        @"&EnableTotalRecordCount=false", self.userId] completion:done];
}

- (void)fetchPlaylistItems:(NSString *)playlistId completion:(JFCompletion)done {
    [self fetchItemsAtPath:[NSString stringWithFormat:@"/Playlists/%@/Items?userId=%@&Fields=MediaSources,Overview",
                            playlistId, self.userId] completion:done];
}

- (void)addItemId:(NSString *)itemId toPlaylist:(NSString *)playlistId completion:(JFCompletion)done {
    [self requestPath:[NSString stringWithFormat:@"/Playlists/%@/Items?ids=%@&userId=%@",
                       playlistId, itemId, self.userId]
               method:@"POST" body:nil completion:done];
}

- (void)createPlaylistNamed:(NSString *)name itemId:(NSString *)itemId mediaType:(NSString *)mediaType
                 completion:(JFCompletion)done {
    NSDictionary *fields = [NSDictionary dictionaryWithObjectsAndKeys:name, @"Name",
        [NSArray arrayWithObject:itemId], @"Ids", self.userId, @"UserId", mediaType, @"MediaType", nil];
    [self requestPath:@"/Playlists" method:@"POST"
                 body:[NSJSONSerialization dataWithJSONObject:fields options:0 error:NULL] completion:done];
}

- (void)removeEntry:(NSString *)entryId fromPlaylist:(NSString *)playlistId completion:(JFCompletion)done {
    [self requestPath:[NSString stringWithFormat:@"/Playlists/%@/Items?entryIds=%@", playlistId, entryId]
               method:@"DELETE" body:nil completion:done];
}

- (void)fetchItemsInCollection:(NSString *)collectionId completion:(JFCompletion)done {
    [self fetchItemsAtPath:[NSString stringWithFormat:
        @"/Users/%@/Items?ParentId=%@&SortBy=PremiereDate,SortName&SortOrder=Ascending"
        @"&Fields=ProductionYear&EnableTotalRecordCount=false", self.userId, collectionId] completion:done];
}

- (void)fetchViewsWithCompletion:(JFCompletion)done {
    [self fetchItemsAtPath:[NSString stringWithFormat:@"/UserViews?userId=%@", self.userId] completion:done];
}

- (void)fetchItemsInView:(NSString *)viewId types:(NSString *)types completion:(JFCompletion)done {
    [self fetchItemsAtPath:[NSString stringWithFormat:
        @"/Users/%@/Items?ParentId=%@&Recursive=true&IncludeItemTypes=%@&SortBy=SortName&SortOrder=Ascending"
        @"&Fields=ProductionYear&ImageTypeLimit=1&EnableTotalRecordCount=false",
        self.userId, viewId, types] completion:done];
}

- (void)fetchEpisodesForSeries:(NSString *)seriesId completion:(JFCompletion)done {
    NSString *path = [NSString stringWithFormat:
        @"/Shows/%@/Episodes?UserId=%@&Fields=Overview&ImageTypeLimit=1",
        seriesId, self.userId];
    [self requestPath:path method:@"GET" body:nil completion:^(id result, NSError *error) {
        done(error ? nil : [result objectForKey:@"Items"], error);
    }];
}

- (void)loadPosterForItemId:(NSString *)itemId completion:(void (^)(UIImage *))done {
    [self loadImageForItemId:itemId size:96 completion:done];
}

- (void)loadImageForItemId:(NSString *)itemId size:(int)size completion:(void (^)(UIImage *))done {
    [self loadImageOfType:@"Primary" itemId:itemId maxWidth:(size == 96 ? 64 : size) maxHeight:size
               completion:done];
}

- (void)loadImageOfType:(NSString *)type itemId:(NSString *)itemId maxWidth:(int)width
              maxHeight:(int)height completion:(void (^)(UIImage *))done {
    NSString *urlString = [NSString stringWithFormat:
        @"%@/Items/%@/Images/%@?maxHeight=%d&maxWidth=%d&quality=80&ApiKey=%@",
        self.baseURL, itemId, type, height, width, self.token];
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        done(nil);
        return;
    }
    NSURLRequest *req = [NSURLRequest requestWithURL:url
                                         cachePolicy:NSURLRequestReturnCacheDataElseLoad
                                     timeoutInterval:20];
    // Unpacked here, off the main thread; otherwise it happens as the picture scrolls into view.
    static NSOperationQueue *pictures;
    if (!pictures) {
        pictures = [[NSOperationQueue alloc] init];
        [pictures setMaxConcurrentOperationCount:2];
    }
    [NSURLConnection sendAsynchronousRequest:req
                                       queue:pictures
                           completionHandler:^(NSURLResponse *resp, NSData *data, NSError *err) {
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]]
            ? [(NSHTTPURLResponse *)resp statusCode] : 0;
        UIImage *image = (!err && code == 200 && [data length]) ? [UIImage imageWithData:data] : nil;
        if (image) image = JFUnpacked(image);
        dispatch_async(dispatch_get_main_queue(), ^{ done(image); });
    }];
}

- (NSURL *)subtitleURLForItem:(NSDictionary *)item {
    NSNumber *index = [item objectForKey:@"JFSubtitle"];
    if (!index) return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"%@/Videos/%@/%@/Subtitles/%d/Stream.srt?ApiKey=%@",
        self.baseURL, [item objectForKey:@"Id"], [item objectForKey:@"JFSourceId"], [index intValue], self.token]];
}

- (void)fetchMediaSourceForItemId:(NSString *)itemId completion:(JFCompletion)done {
    NSString *path = [NSString stringWithFormat:@"/Items/%@/PlaybackInfo?userId=%@", itemId, self.userId];
    [self requestPath:path method:@"GET" body:nil completion:^(id result, NSError *error) {
        NSArray *sources = error ? nil : [result objectForKey:@"MediaSources"];
        done([sources count] ? [sources objectAtIndex:0] : nil, error);
    }];
}

- (void)fetchLiveChannelsWithCompletion:(JFCompletion)done {
    [self fetchItemsAtPath:[NSString stringWithFormat:
        @"/LiveTv/Channels?userId=%@&AddCurrentProgram=true&EnableTotalRecordCount=false", self.userId]
                completion:done];
}

- (void)stopEncodingForPlaySession:(NSString *)playSessionId completion:(JFCompletion)done {
    NSString *path = [NSString stringWithFormat:@"/Videos/ActiveEncodings?deviceId=%@&playSessionId=%@",
                      kDeviceId, [self escape:playSessionId]];
    [self requestPath:path method:@"DELETE" body:nil completion:done];
}

- (void)fetchLiveGuideWithCompletion:(JFCompletion)done {
    [self fetchLiveChannelsWithCompletion:^(id channels, NSError *error) {
        if (error) {
            done(nil, error);
            return;
        }
        NSDateFormatter *f = [[NSDateFormatter alloc] init];
        f.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        f.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss.000'Z'";
        NSString *until = [f stringFromDate:[NSDate dateWithTimeIntervalSinceNow:12 * 3600]];
        NSString *path = [NSString stringWithFormat:
            @"/LiveTv/Programs?userId=%@&HasAired=false&MaxStartDate=%@&SortBy=StartDate"
            @"&Fields=Overview&ImageTypeLimit=1&EnableTotalRecordCount=false&Limit=600", self.userId, until];
        [self fetchItemsAtPath:path completion:^(id programs, NSError *error2) {
            if (error2) {
                done(nil, error2);
                return;
            }
            NSMutableDictionary *byChannel = [NSMutableDictionary dictionary];
            for (NSDictionary *program in programs) {
                NSString *cid = [program objectForKey:@"ChannelId"];
                if (!cid) continue;
                NSMutableArray *list = [byChannel objectForKey:cid];
                if (!list) {
                    list = [NSMutableArray array];
                    [byChannel setObject:list forKey:cid];
                }
                [list addObject:program];
            }
            NSMutableArray *rows = [NSMutableArray array];
            for (NSDictionary *channel in channels) {
                NSMutableDictionary *head = [channel mutableCopy];
                [head setObject:[NSNumber numberWithBool:YES] forKey:@"JFGuideHeader"];
                [rows addObject:head];
                for (NSDictionary *program in [byChannel objectForKey:[channel objectForKey:@"Id"]]) {
                    NSMutableDictionary *row = [program mutableCopy];
                    [row setObject:channel forKey:@"JFChannel"];
                    [rows addObject:row];
                }
            }
            done(rows, nil);
        }];
    }];
}

- (void)fetchLiveSourceForChannel:(NSString *)channelId completion:(JFCompletion)done {
    NSString *path = [NSString stringWithFormat:
        @"/Items/%@/PlaybackInfo?userId=%@&AutoOpenLiveStream=true", channelId, self.userId];
    NSData *body = [NSJSONSerialization dataWithJSONObject:
        [NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithBool:YES], @"AutoOpenLiveStream",
                                                   self.userId, @"UserId", nil] options:0 error:NULL];
    [self requestPath:path method:@"POST" body:body completion:^(id result, NSError *error) {
        NSArray *sources = error ? nil : [result objectForKey:@"MediaSources"];
        done([sources count] ? [sources objectAtIndex:0] : nil, error);
    }];
}

- (NSURL *)streamURLForItem:(NSDictionary *)item playSessionId:(NSString *)playSessionId {
    NSString *itemId = [item objectForKey:@"Id"];
    // A download carries the quality it was started with, so resuming can't mix two.
    NSNumber *fixed = [item objectForKey:@"JFQuality"];
    JFQuality quality = [JFPrefs quality:(fixed ? [fixed integerValue]
        : [JFPrefs integerFor:JFStreamQualityKey fallback:JFDefaultQuality])];
    int audioRate = (int)([item objectForKey:@"JFAudioRate"] ? [[item objectForKey:@"JFAudioRate"] integerValue]
        : [JFPrefs integerFor:JFVideoAudioRateKey fallback:JFDefaultAudioRate]) * 1000;
    NSString *s = [NSString stringWithFormat:
        @"%@/Videos/%@/master.m3u8?MediaSourceId=%@&DeviceId=%@&ApiKey=%@"
        @"&VideoCodec=h264&AudioCodec=aac&MaxWidth=%d&MaxHeight=%d"
        @"&VideoBitrate=%d&AudioBitrate=%d&TranscodingMaxAudioChannels=2"
        @"&SegmentContainer=ts&MinSegments=%d&BreakOnNonKeyFrames=true"
        @"&h264-profile=main&h264-level=31&PlaySessionId=%@",
        self.baseURL, itemId, ([item objectForKey:@"JFLiveSource"] ? [item objectForKey:@"JFLiveSource"] : itemId),
        kDeviceId, self.token, quality.width, quality.height, quality.videoBitrate, audioRate,
        // A live channel is made no faster than it is watched, so let the server get a cushion ahead
        // before the player starts, or the iPad 1 runs dry and gives up after a few seconds.
        [item objectForKey:@"JFLiveSource"] ? 4 : 2, playSessionId];
    NSString *chosen = [item objectForKey:@"JFStreamParams"];
    if (chosen) s = [s stringByAppendingString:chosen];
    id live = [item objectForKey:@"JFLiveStream"];  // a channel that had to be opened first
    if ([live isKindOfClass:[NSString class]]) s = [s stringByAppendingFormat:@"&LiveStreamId=%@", live];
    return [NSURL URLWithString:s];
}

#pragma mark - Playback state

- (void)reportPlayback:(JFPlaybackEvent)event
                itemId:(NSString *)itemId
         playSessionId:(NSString *)playSessionId
              position:(NSTimeInterval)seconds
                paused:(BOOL)paused
            completion:(JFCompletion)done {
    NSString *path = @"/Sessions/Playing";
    if (event == JFPlaybackProgress) path = @"/Sessions/Playing/Progress";
    if (event == JFPlaybackStopped)  path = @"/Sessions/Playing/Stopped";

    long long ticks = (long long)(seconds * 10000000.0);  // Jellyfin counts in 100 ns units
    NSDictionary *payload = [NSDictionary dictionaryWithObjectsAndKeys:
                             itemId, @"ItemId",
                             itemId, @"MediaSourceId",
                             playSessionId, @"PlaySessionId",
                             [NSNumber numberWithLongLong:ticks], @"PositionTicks",
                             [NSNumber numberWithBool:paused], @"IsPaused",
                             [NSNumber numberWithBool:YES], @"CanSeek",
                             @"Transcode", @"PlayMethod",
                             nil];
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];
    [self requestPath:path method:@"POST" body:body completion:done];
}

- (void)setPlayed:(BOOL)played itemId:(NSString *)itemId completion:(JFCompletion)done {
    NSString *path = [NSString stringWithFormat:@"/UserPlayedItems/%@?userId=%@", itemId, self.userId];
    [self requestPath:path method:(played ? @"POST" : @"DELETE") body:nil completion:done];
}

@end
