#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVImageLoader : NSObject

+ (instancetype)shared;

- (nullable UIImage *)cachedImageForURL:(NSString *)urlString;
- (void)loadImageURL:(NSString *)urlString completion:(void (^)(UIImage * _Nullable image))completion;
- (void)prefetchURLs:(NSArray<NSString *> *)urlStrings;
- (void)clearCache;
- (void)probeURL:(NSString *)urlString completion:(void (^)(NSString *report))completion;

@end

extern NSString *const TVImageProxyEnabledDefaultsKey;

// YES unless the user turned the image proxy off in Profile.
BOOL TVImageProxyEnabled(void);
// URL of the same image through the public proxy, or the input when empty.
NSString *TVProxiedImageURLString(NSString *urlString);
// Same image through DuckDuckGo's public image proxy (independent of Cloudflare).
NSString *TVDDGProxiedImageURLString(NSString *urlString);
// wsrv.nl on its alternate images.weserv.nl hostname.
NSString *TVWeservAltImageURLString(NSString *urlString);
// DuckDuckGo's legacy proxy.duckduckgo.com hostname.
NSString *TVDDGLegacyProxiedImageURLString(NSString *urlString);
// Smaller (320x180) variant of a Twitch stream preview, for list thumbnails.
NSString *TVThumbnailURL(NSString *urlString);

@interface TVRemoteImageView : UIImageView

@property (nonatomic, copy, nullable) NSString *urlString;
@property (nonatomic, strong, nullable) UIImage *placeholderImage;

- (void)setURLString:(nullable NSString *)urlString placeholderImage:(nullable UIImage *)placeholderImage;

@end

NS_ASSUME_NONNULL_END
