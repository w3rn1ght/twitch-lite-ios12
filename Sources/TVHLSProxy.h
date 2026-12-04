#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Local, loopback-only HLS proxy. Twitch stitches ads into the media playlist
// and marks them with #EXT-X-DATERANGE / "Amazon" segment titles. AVPlayer
// cannot skip those by itself, so the proxy rewrites the master playlist to
// point at itself and removes ad segments from every media playlist reload.
@interface TVHLSProxy : NSObject

+ (instancetype)shared;

// Returns a http://127.0.0.1 URL that serves the ad-filtered version of the
// master playlist. Returns nil when the local socket could not be opened, in
// which case the caller should keep the original URL.
- (nullable NSURL *)proxiedMasterURLForURL:(NSURL *)masterURL;

@end

// Defaults to YES. Can be turned off in Profile for debugging.
BOOL TVAdsFilterEnabled(void);
extern NSString *const TVAdsFilterEnabledDefaultsKey;

NS_ASSUME_NONNULL_END
