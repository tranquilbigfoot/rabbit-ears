#import <Foundation/Foundation.h>

// The choices made on the settings screen, kept in NSUserDefaults.
extern NSString *const JFStreamQualityKey;      // index into the quality list
extern NSString *const JFDownloadQualityKey;
extern NSString *const JFAudioLanguageKey;      // ISO 639-2 code; absent = server default
extern NSString *const JFSubtitleLanguageKey;   // code, @"off", or absent = server default
extern NSString *const JFAskTracksKey;          // BOOL
extern NSString *const JFSubtitleSizeKey;       // index: small, medium, large
extern NSString *const JFAutoplayKey;           // BOOL
extern NSString *const JFBackgroundKey;         // index into backgroundNames

typedef struct { int width, height, videoBitrate; } JFQuality;
static const int JFQualityCount = 4;
static const int JFDefaultQuality = 2;

// Audio bitrates, in kbit/s. At 128 the server's AAC scratches audibly on the iPad's headphone output.
extern NSString *const JFVideoAudioRateKey;
extern NSString *const JFMusicRateKey;
static const int JFDefaultAudioRate = 320;

@interface JFPrefs : NSObject
+ (NSInteger)integerFor:(NSString *)key fallback:(NSInteger)fallback;
+ (JFQuality)quality:(NSInteger)index;
+ (NSString *)qualityName:(NSInteger)index;
+ (BOOL)asksForTracks;          // on unless switched off
+ (float)subtitlePointSize;
+ (BOOL)autoplaysNext;           // on unless switched off
+ (NSArray *)backgroundNames;     // for the Now Playing screen; the first is the default
+ (NSArray *)audioRates;          // NSNumbers, the choices offered
@end
