#import "TVImageLoader.h"
#import "TVTheme.h"
#import <WebKit/WebKit.h>

static NSString *const TVImageUserAgent =
    @"Mozilla/5.0 (iPad; CPU OS 12_4 like Mac OS X) AppleWebKit/605.1.15 "
    @"(KHTML, like Gecko) Version/12.1.2 Mobile/15E148 Safari/604.1";

NSString *const TVImageProxyEnabledDefaultsKey = @"TVImageProxyEnabled";

BOOL TVImageProxyEnabled(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:TVImageProxyEnabledDefaultsKey] == nil) {
        return YES;
    }
    return [defaults boolForKey:TVImageProxyEnabledDefaultsKey];
}

// Public image proxies. wsrv.nl (Cloudflare) is the primary one; the
// DuckDuckGo proxy is an independent fallback in case Cloudflare is throttled
// on the user's network (a common situation in Russia).
static NSString *TVProxyEncodedSource(NSString *urlString) {
    NSRange scheme = [urlString rangeOfString:@"://"];
    NSString *rest = scheme.location == NSNotFound
        ? urlString
        : [urlString substringFromIndex:scheme.location + scheme.length];
    NSMutableCharacterSet *allowed = [[NSMutableCharacterSet alloc] init];
    [allowed addCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/:@"];
    NSString *encoded = [rest stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    return encoded.length ? encoded : nil;
}

NSString *TVProxiedImageURLString(NSString *urlString) {
    if (urlString.length == 0) {
        return urlString;
    }
    NSString *encoded = TVProxyEncodedSource(urlString);
    if (encoded.length == 0) {
        return urlString;
    }
    return [NSString stringWithFormat:@"https://wsrv.nl/?url=%@", encoded];
}

NSString *TVDDGProxiedImageURLString(NSString *urlString) {
    if (urlString.length == 0) {
        return urlString;
    }
    // DuckDuckGo rejects a source URL whose slashes/colon are left as-is, so
    // encode it completely (unlike wsrv.nl, which is happy either way).
    NSCharacterSet *allowed =
        [NSCharacterSet characterSetWithCharactersInString:
            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSString *encoded = [urlString stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    if (encoded.length == 0) {
        return urlString;
    }
    return [NSString stringWithFormat:@"https://external-content.duckduckgo.com/iu/?u=%@", encoded];
}

NSString *TVWeservAltImageURLString(NSString *urlString) {
    if (urlString.length == 0) {
        return urlString;
    }
    NSString *encoded = TVProxyEncodedSource(urlString);
    if (encoded.length == 0) {
        return urlString;
    }
    return [NSString stringWithFormat:@"https://images.weserv.nl/?url=%@", encoded];
}

NSString *TVDDGLegacyProxiedImageURLString(NSString *urlString) {
    if (urlString.length == 0) {
        return urlString;
    }
    NSCharacterSet *allowed =
        [NSCharacterSet characterSetWithCharactersInString:
            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSString *encoded = [urlString stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    if (encoded.length == 0) {
        return urlString;
    }
    return [NSString stringWithFormat:@"https://proxy.duckduckgo.com/iu/?u=%@", encoded];
}

NSString *TVThumbnailURL(NSString *urlString) {
    if (urlString.length == 0) {
        return urlString;
    }
    NSString *small = [urlString stringByReplacingOccurrencesOfString:@"-640x360.jpg"
                                                           withString:@"-320x180.jpg"];
    return small.length ? small : urlString;
}

static NSString *TVFullyEncodedURLString(NSString *urlString) {
    NSCharacterSet *allowed =
        [NSCharacterSet characterSetWithCharactersInString:
            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    return [urlString stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

// Several independent image proxies are tried at once. wsrv.nl (Cloudflare)
// and DuckDuckGo are often throttled or blocked in Russia, so the list also
// contains small general-purpose CORS proxies. Any one of them may be reachable
// on a given network.
static NSArray<NSString *> *TVImageProxyEndpointURLs(NSString *urlString) {
    if (urlString.length == 0) {
        return @[];
    }
    NSMutableArray<NSString *> *endpoints = [NSMutableArray array];
    [endpoints addObject:TVProxiedImageURLString(urlString)];
    [endpoints addObject:TVDDGProxiedImageURLString(urlString)];

    // Same wsrv.nl service on its alternate hostname. Some ISPs filter one
    // hostname but not the other, and the API is identical.
    [endpoints addObject:TVWeservAltImageURLString(urlString)];

    NSString *encoded = TVFullyEncodedURLString(urlString);
    if (encoded.length) {
        // The legacy DuckDuckGo hostname is still served and is often reachable
        // when external-content.duckduckgo.com is blocked.
        [endpoints addObject:TVDDGLegacyProxiedImageURLString(urlString)];
        [endpoints addObject:[NSString stringWithFormat:@"https://api.codetabs.com/v1/proxy?quest=%@", encoded]];
        [endpoints addObject:[NSString stringWithFormat:@"https://corsproxy.io/?url=%@", encoded]];
        [endpoints addObject:[NSString stringWithFormat:@"https://api.allorigins.win/raw?url=%@", encoded]];
    }
    [endpoints addObject:[NSString stringWithFormat:@"https://thingproxy.freeboard.io/fetch/%@", urlString]];
    return endpoints;
}

#pragma mark - WebKit fallback

// Some networks/jailbreak setups refuse plain NSURLSession requests to the
// Twitch image CDN while WebKit loads them fine. The previous implementation
// used fetch() inside a hidden web view, which is blocked by CORS for
// static-cdn.jtvnw.net. Loading the image as a document and snapshotting the
// rendered web view has no CORS restriction and works through WebKit's own TLS
// stack.
@interface TVImageWebFallback : NSObject <WKNavigationDelegate>
@property (nonatomic, strong, nullable) WKWebView *webView;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *queue;
@property (nonatomic, copy, nullable) NSString *activeURL;
@property (nonatomic, strong, nullable) WKNavigation *activeNavigation;
@property (nonatomic, copy, nullable) void (^activeCompletion)(UIImage * _Nullable image);
+ (instancetype)shared;
- (void)loadURL:(NSString *)urlString completion:(void (^)(UIImage * _Nullable image))completion;
- (void)pump;
- (void)ensureWebView;
- (void)snapshotAtSize:(CGSize)size;
- (void)finishWithImage:(nullable UIImage *)image;
@end

@implementation TVImageWebFallback

+ (instancetype)shared {
    static TVImageWebFallback *fallback = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fallback = [[TVImageWebFallback alloc] init];
    });
    return fallback;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = [NSMutableArray array];
    }
    return self;
}

- (void)loadURL:(NSString *)urlString completion:(void (^)(UIImage *))completion {
    if (urlString.length == 0 || completion == nil) {
        if (completion) {
            completion(nil);
        }
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.queue addObject:@{@"url": urlString, @"completion": [completion copy]}];
        [self pump];
    });
}

- (void)ensureWebView {
    if (!self.webView) {
        WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
        configuration.websiteDataStore = [WKWebsiteDataStore nonPersistentDataStore];
        self.webView = [[WKWebView alloc] initWithFrame:CGRectMake(0.0, 0.0, 320.0, 180.0)
                                           configuration:configuration];
        self.webView.userInteractionEnabled = NO;
        self.webView.navigationDelegate = self;
        self.webView.opaque = NO;
        self.webView.backgroundColor = [UIColor clearColor];
    }
    UIWindow *window = [UIApplication sharedApplication].keyWindow;
    if (!window) {
        window = [UIApplication sharedApplication].windows.firstObject;
    }
    if (window && self.webView.superview != window) {
        [self.webView removeFromSuperview];
        self.webView.frame = CGRectMake(0.0, 0.0, 320.0, 180.0);
        // Keep it behind the opaque root view: it must be in a window for
        // takeSnapshotWithConfiguration: to render, but must never cover UI.
        [window insertSubview:self.webView atIndex:0];
    }
}

- (void)pump {
    if (self.activeURL.length > 0 || self.queue.count == 0) {
        return;
    }
    [self ensureWebView];
    NSDictionary *item = self.queue.firstObject;
    [self.queue removeObjectAtIndex:0];
    NSString *urlString = item[@"url"];
    self.activeURL = urlString;
    self.activeCompletion = item[@"completion"];

    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        [self finishWithImage:nil];
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 12.0;
    [request setValue:TVImageUserAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.twitch.tv/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"image/jpeg,image/png,image/*;q=0.8" forHTTPHeaderField:@"Accept"];
    self.activeNavigation = [self.webView loadRequest:request];

    NSString *expected = urlString;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(self) strongSelf = weakSelf;
        if (strongSelf && [strongSelf.activeURL isEqualToString:expected]) {
            NSLog(@"[TwitchLite] image WebKit fallback timeout for %@", expected);
            [strongSelf finishWithImage:nil];
        }
    });
}

- (void)finishWithImage:(UIImage *)image {
    void (^completion)(UIImage *) = self.activeCompletion;
    self.activeURL = nil;
    self.activeNavigation = nil;
    self.activeCompletion = nil;
    if (completion) {
        completion(image);
    }
    [self pump];
}

#pragma mark WKNavigationDelegate

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    NSString *expected = self.activeURL;
    if (expected.length == 0) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    NSString *script =
        @"(function(){var i=document.images&&document.images[0];"
        @"return i?(i.naturalWidth+'x'+i.naturalHeight):'0x0';})()";
    [webView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf || ![strongSelf.activeURL isEqualToString:expected]) {
            return;
        }
        CGFloat width = 640.0;
        CGFloat height = 360.0;
        if ([result isKindOfClass:[NSString class]]) {
            NSArray<NSString *> *parts = [(NSString *)result componentsSeparatedByString:@"x"];
            if (parts.count == 2) {
                CGFloat naturalWidth = [parts[0] doubleValue];
                CGFloat naturalHeight = [parts[1] doubleValue];
                if (naturalWidth >= 1.0 && naturalHeight >= 1.0) {
                    width = naturalWidth;
                    height = naturalHeight;
                }
            }
        }
        CGFloat scale = MIN(1.0, 640.0 / MAX(width, 1.0));
        CGSize size = CGSizeMake(MAX(1.0, round(width * scale)),
                                 MAX(1.0, round(height * scale)));
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            __strong typeof(self) strongSelf2 = weakSelf;
            if (strongSelf2 && [strongSelf2.activeURL isEqualToString:expected]) {
                [strongSelf2 snapshotAtSize:size];
            }
        });
    }];
}

- (void)snapshotAtSize:(CGSize)size {
    NSString *expected = self.activeURL;
    if (expected.length == 0) {
        return;
    }
    self.webView.frame = CGRectMake(0.0, 0.0, size.width, size.height);
    [self.webView layoutIfNeeded];

    WKSnapshotConfiguration *configuration = [[WKSnapshotConfiguration alloc] init];
    configuration.rect = self.webView.bounds;
    configuration.snapshotWidth = @(size.width);
    __weak typeof(self) weakSelf = self;
    [self.webView takeSnapshotWithConfiguration:configuration
                              completionHandler:^(UIImage *image, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf || ![strongSelf.activeURL isEqualToString:expected]) {
            return;
        }
        if (error || !image) {
            NSLog(@"[TwitchLite] image WebKit snapshot failed for %@ (%@)",
                  expected, error.localizedDescription ?: @"empty image");
            [strongSelf finishWithImage:nil];
            return;
        }
        [strongSelf finishWithImage:image];
    }];
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (self.activeURL.length == 0) {
        return;
    }
    NSLog(@"[TwitchLite] image WebKit fallback failed: %@", error.localizedDescription);
    [self finishWithImage:nil];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (self.activeURL.length == 0) {
        return;
    }
    NSLog(@"[TwitchLite] image WebKit fallback failed: %@", error.localizedDescription);
    [self finishWithImage:nil];
}

@end

#pragma mark - Loader

@interface TVImageLoader ()
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *cache;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray *> *inFlight;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDate *> *degradedHosts;
@property (nonatomic, strong) NSMutableSet<NSString *> *failoverURLs;
@property (nonatomic, strong) NSMutableArray<void (^)(void)> *pendingOperations;
@property (nonatomic, assign) NSInteger activeOperations;
- (void)deliverImage:(nullable UIImage *)image forURL:(NSString *)urlString;
- (void)failoverForURL:(NSString *)urlString;
- (void)fetchProxiedImage:(NSString *)urlString completion:(void (^)(UIImage * _Nullable image))completion;
- (void)fetchImageAtURLString:(NSString *)urlString completion:(void (^)(UIImage * _Nullable image))completion;
- (void)runLimited:(void (^)(void (^done)(void)))operation;
- (void)pumpOperations;
- (BOOL)hostIsDegraded:(nullable NSString *)host;
- (void)markHostDegraded:(nullable NSString *)host;
@end

@implementation TVImageLoader

+ (instancetype)shared {
    static TVImageLoader *loader = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        loader = [[TVImageLoader alloc] init];
    });
    return loader;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _cache = [[NSCache alloc] init];
        _cache.countLimit = 240;
        _inFlight = [NSMutableDictionary dictionary];
        _degradedHosts = [NSMutableDictionary dictionary];
        _failoverURLs = [NSMutableSet set];
        _pendingOperations = [NSMutableArray array];
        // The API requests already work through the shared session, so reuse the
        // exact same networking stack for images instead of a custom session.
        _session = [NSURLSession sharedSession];
    }
    return self;
}

- (void)clearCache {
    [self.cache removeAllObjects];
}

- (UIImage *)cachedImageForURL:(NSString *)urlString {
    if (urlString.length == 0) {
        return nil;
    }
    return [self.cache objectForKey:urlString];
}

- (void)loadImageURL:(NSString *)urlString completion:(void (^)(UIImage * _Nullable image))completion {
    if (completion == nil) {
        return;
    }
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self loadImageURL:urlString completion:completion];
        });
        return;
    }
    if (urlString.length == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        return;
    }
    UIImage *cached = [self.cache objectForKey:urlString];
    if (cached) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(cached); });
        return;
    }

    void (^deliver)(UIImage *) = ^(UIImage *image) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(image); });
    };

    NSMutableArray *waiters = self.inFlight[urlString];
    if (waiters) {
        [waiters addObject:[deliver copy]];
        return;
    }

    waiters = [NSMutableArray arrayWithObject:[deliver copy]];
    self.inFlight[urlString] = waiters;

    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        [self.inFlight removeObjectForKey:urlString];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        return;
    }

    // Host-level circuit breakers did more harm than good on slow VPN links:
    // one timed-out thumbnail used to push every later image to the proxies.
    // Always try the CDN directly; the parallel fallbacks below still kick in
    // when it is really unreachable.

    __weak typeof(self) weakSelf = self;
    [self runLimited:^(void (^done)(void)) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            done();
            return;
        }
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
        request.timeoutInterval = 10.0;
        [request setValue:TVImageUserAgent forHTTPHeaderField:@"User-Agent"];
        [request setValue:@"https://www.twitch.tv/" forHTTPHeaderField:@"Referer"];
        [request setValue:@"image/jpeg,image/png,image/*;q=0.8" forHTTPHeaderField:@"Accept"];
        NSURLSessionDataTask *task = [strongSelf.session dataTaskWithRequest:request
                                                      completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            done();
            NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
            UIImage *image = nil;
            if (data.length > 0 && error == nil && (http == nil || (http.statusCode >= 200 && http.statusCode < 300))) {
                image = [UIImage imageWithData:data];
            }
            if (image) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [strongSelf deliverImage:image forURL:urlString];
                });
                return;
            }
            NSLog(@"[TwitchLite] image load failed %@ (http %ld, %lu bytes, %@ [%@ %ld]); trying fallbacks",
                  urlString, (long)http.statusCode, (unsigned long)data.length,
                  error.localizedDescription ?: @"no error",
                  error.domain ?: @"-", (long)error.code);
            [strongSelf failoverForURL:urlString];
        }];
        [task resume];
    }];

    // Do not make the user wait for the full timeout when the CDN is filtered:
    // start the proxy/WebKit strategies in parallel after a short head start.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.inFlight[urlString] == nil) {
            return;
        }
        NSLog(@"[TwitchLite] image direct request is slow, racing fallbacks for %@", urlString);
        [self failoverForURL:urlString];
    });
}

// Image downloads are limited to a few at a time: a VPN or a throttled mobile
// link otherwise collapses under dozens of parallel requests, and the Twitch
// CDN starts answering them with timeouts.
- (void)runLimited:(void (^)(void (^done)(void)))operation {
    if (operation == nil) {
        return;
    }
    if (![NSThread isMainThread]) {
        // The gate's counters and queue are main-thread state. Fallback
        // strategies can be started from NSURLSession completion handlers, so
        // hop to the main queue instead of corrupting the counters.
        dispatch_async(dispatch_get_main_queue(), ^{
            [self runLimited:operation];
        });
        return;
    }
    void (^start)(void) = ^{
        self.activeOperations += 1;
        __block BOOL finished = NO;
        void (^done)(void) = ^{
            if (finished) {
                return;
            }
            finished = YES;
            dispatch_async(dispatch_get_main_queue(), ^{
                self.activeOperations -= 1;
                [self pumpOperations];
            });
        };
        operation(done);
    };
    if (self.activeOperations < 6) {
        start();
    } else {
        [self.pendingOperations addObject:[start copy]];
    }
}

- (void)pumpOperations {
    while (self.activeOperations < 6 && self.pendingOperations.count > 0) {
        void (^start)(void) = self.pendingOperations.firstObject;
        [self.pendingOperations removeObjectAtIndex:0];
        start();
    }
}

- (BOOL)hostIsDegraded:(NSString *)host {
    if (host.length == 0) {
        return NO;
    }
    @synchronized (self.degradedHosts) {
        NSDate *until = self.degradedHosts[host];
        if (!until) {
            return NO;
        }
        if ([[NSDate date] timeIntervalSinceDate:until] >= 0.0) {
            [self.degradedHosts removeObjectForKey:host];
            return NO;
        }
        return YES;
    }
}

- (void)markHostDegraded:(NSString *)host {
    if (host.length == 0) {
        return;
    }
    @synchronized (self.degradedHosts) {
        self.degradedHosts[host] = [NSDate dateWithTimeIntervalSinceNow:600.0];
    }
}

- (void)clearDegradedHost:(NSString *)host {
    if (host.length == 0) {
        return;
    }
    @synchronized (self.degradedHosts) {
        [self.degradedHosts removeObjectForKey:host];
    }
}

// Runs the remaining strategies in parallel and delivers the first image that
// arrives: two independent public image proxies (work when the CDN host is
// blocked) and the hidden WKWebView fetch (works when only the app's TLS stack
// is affected).
- (void)failoverForURL:(NSString *)urlString {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self failoverForURL:urlString];
        });
        return;
    }
    @synchronized (self.failoverURLs) {
        if ([self.failoverURLs containsObject:urlString]) {
            return;
        }
        [self.failoverURLs addObject:urlString];
    }

    __block BOOL finished = NO;
    __block NSInteger remaining = 1; // the WebKit fetch always runs
    BOOL useProxy = TVImageProxyEnabled();
    if (useProxy) {
        remaining += 1;
    }
    __weak typeof(self) weakSelf = self;

    void (^finish)(UIImage *) = ^(UIImage *image) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf || finished) {
            return;
        }
        finished = YES;
        @synchronized (strongSelf.failoverURLs) {
            [strongSelf.failoverURLs removeObject:urlString];
        }
        if (!image && [urlString containsString:@"-320x180.jpg"]) {
            // Twitch occasionally has no 320px variant while the 640px one is
            // fine. Retry the larger file before reporting a failure.
            NSString *larger = [urlString stringByReplacingOccurrencesOfString:@"-320x180.jpg"
                                                                   withString:@"-640x360.jpg"];
            NSLog(@"[TwitchLite] 320px thumbnail failed, retrying 640px for %@", urlString);
            [strongSelf loadImageURL:larger completion:^(UIImage *bigImage) {
                [strongSelf deliverImage:bigImage forURL:urlString];
            }];
            return;
        }
        [strongSelf deliverImage:image forURL:urlString];
    };

    void (^strategyDone)(UIImage *) = ^(UIImage *image) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (image) {
                finish(image);
                return;
            }
            remaining -= 1;
            if (remaining <= 0) {
                // Nothing worked: answer with nil so the caller is not left
                // waiting and the URL can be retried later.
                finish(nil);
            }
        });
    };

    if (useProxy) {
        [self fetchProxiedImage:urlString completion:^(UIImage *image) {
            if (!image) {
                NSLog(@"[TwitchLite] image proxies failed for %@", urlString);
            }
            strategyDone(image);
        }];
    }

    [[TVImageWebFallback shared] loadURL:urlString completion:^(UIImage *fallbackImage) {
        if (!fallbackImage) {
            NSLog(@"[TwitchLite] image WebKit fallback failed for %@", urlString);
        }
        strategyDone(fallbackImage);
    }];
}

// Tries every public proxy at the same time and returns the first image.
- (void)fetchProxiedImage:(NSString *)urlString completion:(void (^)(UIImage *))completion {
    NSArray<NSString *> *endpoints = TVImageProxyEndpointURLs(urlString);
    if (endpoints.count == 0) {
        completion(nil);
        return;
    }
    __block NSInteger remaining = (NSInteger)endpoints.count;
    __block BOOL delivered = NO;
    for (NSString *endpoint in endpoints) {
        [self fetchImageAtURLString:endpoint completion:^(UIImage *image) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (delivered) {
                    return;
                }
                if (image) {
                    delivered = YES;
                    completion(image);
                    return;
                }
                remaining -= 1;
                if (remaining <= 0) {
                    completion(nil);
                }
            });
        }];
    }
}

- (void)fetchImageAtURLString:(NSString *)urlString completion:(void (^)(UIImage *))completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        completion(nil);
        return;
    }
    // Proxy requests are not put behind the direct-download gate: they exist to
    // rescue images whose direct request is slow or blocked, so they must be
    // able to start immediately when the race timer fires.
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 20.0;
    [request setValue:TVImageUserAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"image/jpeg,image/png,image/*;q=0.8" forHTTPHeaderField:@"Accept"];
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
                                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        UIImage *image = nil;
        if (error == nil && data.length > 0 && (http == nil || (http.statusCode >= 200 && http.statusCode < 300))) {
            image = [UIImage imageWithData:data];
        }
        if (!image) {
            NSLog(@"[TwitchLite] image proxy %@: http %ld, %lu bytes, %@",
                  url, (long)http.statusCode, (unsigned long)data.length,
                  error.localizedDescription ?: @"no error");
        }
        completion(image);
    }];
    [task resume];
}

- (void)deliverImage:(UIImage *)image forURL:(NSString *)urlString {
    NSMutableArray *blocks = self.inFlight[urlString];
    [self.inFlight removeObjectForKey:urlString];
    if (image) {
        [self.cache setObject:image forKey:urlString cost:(NSUInteger)(image.size.width * image.size.height * 4.0)];
    }
    for (void (^block)(UIImage *) in blocks) {
        block(image);
    }
}

- (void)probeURL:(NSString *)urlString completion:(void (^)(NSString *))completion {
    if (completion == nil) {
        return;
    }
    if (urlString.length == 0) {
        completion(@"URL не задан");
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    request.timeoutInterval = 20.0;
    [request setValue:TVImageUserAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.twitch.tv/" forHTTPHeaderField:@"Referer"];
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
                                                  completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        UIImage *image = data.length ? [UIImage imageWithData:data] : nil;
        NSString *report = nil;
        if (error) {
            report = [NSString stringWithFormat:@"ошибка: %@ [%@ %ld]",
                      error.localizedDescription, error.domain, (long)error.code];
        } else if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
            report = [NSString stringWithFormat:@"HTTP %ld", (long)http.statusCode];
        } else if (!image) {
            report = [NSString stringWithFormat:@"не декодируется (%lu байт)", (unsigned long)data.length];
        } else {
            report = [NSString stringWithFormat:@"HTTP %ld · %lu байт · %.0f×%.0f",
                      (long)http.statusCode, (unsigned long)data.length, image.size.width, image.size.height];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(report);
        });
    }];
    [task resume];
}

- (void)prefetchURLs:(NSArray<NSString *> *)urlStrings {
    for (NSString *urlString in urlStrings) {
        if (urlString.length && [self.cache objectForKey:urlString] == nil) {
            [self loadImageURL:urlString completion:^(UIImage *image) {}];
        }
    }
}

@end

#pragma mark - Remote image view

@interface TVRemoteImageView ()
@property (nonatomic, assign) NSUInteger loadToken;
@end

@implementation TVRemoteImageView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.contentMode = UIViewContentModeScaleAspectFill;
        self.clipsToBounds = YES;
        self.backgroundColor = TVColorSurfaceAlt();
    }
    return self;
}

// The property is named `urlString`, so its setter is `setUrlString:` (the
// first letter is capitalized, the rest kept as-is). This method must have
// exactly that name; `setURLString:` is a different selector and property
// assignment would silently use the synthesized setter instead.
- (void)setUrlString:(NSString *)urlString {
    [self setURLString:urlString placeholderImage:self.placeholderImage];
}

// Kept for callers that use the explicit capitalized name.
- (void)setURLString:(NSString *)urlString {
    [self setURLString:urlString placeholderImage:self.placeholderImage];
}

- (void)setURLString:(nullable NSString *)urlString placeholderImage:(nullable UIImage *)placeholderImage {
    _urlString = [urlString copy];
    _placeholderImage = placeholderImage;
    self.loadToken += 1;
    NSUInteger token = self.loadToken;

    UIImage *cached = [[TVImageLoader shared] cachedImageForURL:urlString];
    if (cached) {
        self.image = cached;
        return;
    }
    self.image = placeholderImage;
    if (urlString.length == 0) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    [[TVImageLoader shared] loadImageURL:urlString completion:^(UIImage *image) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.loadToken != token) {
            return;
        }
        if (image) {
            strongSelf.image = image;
        }
    }];
}

@end
