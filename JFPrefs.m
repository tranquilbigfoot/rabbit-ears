#import "JFPrefs.h"

NSString *const JFStreamQualityKey    = @"jf_stream_quality";
NSString *const JFDownloadQualityKey  = @"jf_download_quality";
NSString *const JFAudioLanguageKey    = @"jf_audio_language";
NSString *const JFSubtitleLanguageKey = @"jf_subtitle_language";
NSString *const JFAskTracksKey        = @"jf_ask_tracks";
NSString *const JFSubtitleSizeKey     = @"jf_subtitle_size";
NSString *const JFVideoAudioRateKey   = @"jf_video_audio_rate";
NSString *const JFMusicRateKey        = @"jf_music_rate";
NSString *const JFAutoplayKey         = @"jf_autoplay_next";
NSString *const JFBackgroundKey       = @"jf_background";

// All within what the iPad 1 decodes: H.264 Main 3.1, up to 720p.
static const JFQuality kQualities[] = {
    {  640, 360,  700000 },
    {  854, 480, 1000000 },
    { 1024, 576, 1500000 },
    { 1280, 720, 2500000 },
};

@implementation JFPrefs

+ (NSInteger)integerFor:(NSString *)key fallback:(NSInteger)fallback {
    NSNumber *value = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    return value ? [value integerValue] : fallback;
}

+ (JFQuality)quality:(NSInteger)index {
    return kQualities[(index >= 0 && index < JFQualityCount) ? index : JFDefaultQuality];
}

+ (NSString *)qualityName:(NSInteger)index {
    static NSString *const names[] = { @"Low (360p)", @"Medium (480p)", @"High (576p)", @"Best (720p)" };
    return names[(index >= 0 && index < JFQualityCount) ? index : JFDefaultQuality];
}

+ (BOOL)asksForTracks {
    return [self integerFor:JFAskTracksKey fallback:1] != 0;
}

+ (NSArray *)audioRates {
    return [NSArray arrayWithObjects:[NSNumber numberWithInt:128], [NSNumber numberWithInt:192],
            [NSNumber numberWithInt:256], [NSNumber numberWithInt:320], nil];
}

+ (NSArray *)backgroundNames {
    return [NSArray arrayWithObjects:@"Walnut", @"Black", @"Linen", @"Brushed Steel", @"Green Felt",
            @"Album Art", nil];
}

+ (BOOL)autoplaysNext {
    return [self integerFor:JFAutoplayKey fallback:1] != 0;
}

+ (float)subtitlePointSize {
    NSInteger size = [self integerFor:JFSubtitleSizeKey fallback:1];
    return size == 0 ? 22 : (size == 2 ? 38 : 28);
}

@end
