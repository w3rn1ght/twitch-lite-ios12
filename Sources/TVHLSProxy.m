#import "TVHLSProxy.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>

NSString *const TVAdsFilterEnabledDefaultsKey = @"TVAdsFilterEnabled";

BOOL TVAdsFilterEnabled(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:TVAdsFilterEnabledDefaultsKey] == nil) {
        return YES;
    }
    return [defaults boolForKey:TVAdsFilterEnabledDefaultsKey];
}

static NSString *const TVHLSUserAgent =
    @"Mozilla/5.0 (iPad; CPU OS 12_4 like Mac OS X) AppleWebKit/605.1.15 "
    @"(KHTML, like Gecko) Version/12.1.2 Mobile/15E148 Safari/604.1";

static NSString *TVHLSPercentEncode(NSString *value) {
    if (value.length == 0) {
        return @"";
    }
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

@interface TVHLSProxy ()
@property (nonatomic, assign) int listenSocket;
@property (nonatomic, assign) uint16_t port;
@property (nonatomic, strong) dispatch_queue_t acceptQueue;
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *lastGoodMedia;
- (BOOL)startIfNeeded;
- (void)acceptLoop;
- (void)handleClient:(int)client;
- (nullable NSString *)fetchTextFromURL:(NSURL *)url;
- (NSString *)rewriteMasterPlaylist:(NSString *)text baseURL:(NSURL *)baseURL;
- (NSString *)filterMediaPlaylist:(NSString *)text baseURL:(NSURL *)baseURL cacheKey:(NSString *)cacheKey;
- (BOOL)isAdDaterange:(NSString *)line;
- (BOOL)isAdSegmentLine:(NSString *)line;
- (NSString *)rewriteTagURI:(NSString *)line baseURL:(NSURL *)baseURL;
- (void)writeAll:(NSData *)data toSocket:(int)socket;
- (void)respondToClient:(int)client
                 status:(NSString *)status
            contentType:(NSString *)contentType
                   body:(nullable NSData *)body
                 method:(NSString *)method;
@end

@implementation TVHLSProxy

+ (instancetype)shared {
    static TVHLSProxy *proxy = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        proxy = [[TVHLSProxy alloc] init];
    });
    return proxy;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _listenSocket = -1;
        _acceptQueue = dispatch_queue_create("com.w3rn1ght.twitchlite.hls.accept", DISPATCH_QUEUE_SERIAL);
        _workerQueue = dispatch_queue_create("com.w3rn1ght.twitchlite.hls.work", DISPATCH_QUEUE_CONCURRENT);
        _lastGoodMedia = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSURL *)proxiedMasterURLForURL:(NSURL *)masterURL {
    if (masterURL.absoluteString.length == 0) {
        return nil;
    }
    if (![self startIfNeeded]) {
        return nil;
    }
    NSString *encoded = TVHLSPercentEncode(masterURL.absoluteString);
    NSString *local = [NSString stringWithFormat:@"http://127.0.0.1:%u/master.m3u8?u=%@",
                       (unsigned int)self.port, encoded];
    return [NSURL URLWithString:local];
}

- (BOOL)startIfNeeded {
    @synchronized (self) {
        if (self.listenSocket >= 0 && self.port > 0) {
            return YES;
        }
        int sock = socket(AF_INET, SOCK_STREAM, 0);
        if (sock < 0) {
            NSLog(@"[TwitchLite] HLS proxy socket() failed: %s", strerror(errno));
            return NO;
        }
        int yes = 1;
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

        struct sockaddr_in address;
        memset(&address, 0, sizeof(address));
        address.sin_family = AF_INET;
        address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        address.sin_port = 0;
        if (bind(sock, (struct sockaddr *)&address, sizeof(address)) < 0) {
            NSLog(@"[TwitchLite] HLS proxy bind() failed: %s", strerror(errno));
            close(sock);
            return NO;
        }
        if (listen(sock, 16) < 0) {
            NSLog(@"[TwitchLite] HLS proxy listen() failed: %s", strerror(errno));
            close(sock);
            return NO;
        }
        socklen_t length = sizeof(address);
        if (getsockname(sock, (struct sockaddr *)&address, &length) < 0) {
            NSLog(@"[TwitchLite] HLS proxy getsockname() failed: %s", strerror(errno));
            close(sock);
            return NO;
        }
        self.listenSocket = sock;
        self.port = ntohs(address.sin_port);
        NSLog(@"[TwitchLite] HLS proxy listening on 127.0.0.1:%u", (unsigned int)self.port);

        __weak typeof(self) weakSelf = self;
        dispatch_async(self.acceptQueue, ^{
            [weakSelf acceptLoop];
        });
        return YES;
    }
}

- (void)acceptLoop {
    while (self.listenSocket >= 0) {
        int client = accept(self.listenSocket, NULL, NULL);
        if (client < 0) {
            if (errno == EINTR) {
                continue;
            }
            NSLog(@"[TwitchLite] HLS proxy accept() failed: %s", strerror(errno));
            break;
        }
        int yes = 1;
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
        __weak typeof(self) weakSelf = self;
        dispatch_async(self.workerQueue, ^{
            [weakSelf handleClient:client];
        });
    }
}

- (void)handleClient:(int)client {
    @autoreleasepool {
        NSMutableData *requestData = [NSMutableData data];
        uint8_t buffer[4096];
        NSData *headerEnd = [@"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding];
        while (requestData.length < 32768) {
            ssize_t received = recv(client, buffer, sizeof(buffer), 0);
            if (received <= 0) {
                break;
            }
            [requestData appendBytes:buffer length:(NSUInteger)received];
            NSRange range = [requestData rangeOfData:headerEnd
                                             options:0
                                               range:NSMakeRange(0, requestData.length)];
            if (range.location != NSNotFound) {
                break;
            }
        }

        NSString *header = [[NSString alloc] initWithData:requestData encoding:NSUTF8StringEncoding];
        if (header.length == 0) {
            close(client);
            return;
        }

        NSArray<NSString *> *lines = [header componentsSeparatedByString:@"\r\n"];
        NSArray<NSString *> *parts = [lines.firstObject componentsSeparatedByString:@" "];
        if (parts.count < 2) {
            [self respondToClient:client status:@"400 Bad Request" contentType:@"text/plain"
                             body:[@"bad request" dataUsingEncoding:NSUTF8StringEncoding] method:@"GET"];
            return;
        }
        NSString *method = parts[0];
        NSString *target = parts[1];

        NSURLComponents *components = nil;
        if ([target hasPrefix:@"http://"] || [target hasPrefix:@"https://"]) {
            components = [NSURLComponents componentsWithString:target];
        } else if ([target hasPrefix:@"/"]) {
            components = [NSURLComponents componentsWithString:
                          [@"http://127.0.0.1" stringByAppendingString:target]];
        }
        if (!components) {
            [self respondToClient:client status:@"400 Bad Request" contentType:@"text/plain"
                             body:[@"bad url" dataUsingEncoding:NSUTF8StringEncoding] method:method];
            return;
        }

        NSString *sourceString = nil;
        for (NSURLQueryItem *item in components.queryItems) {
            if ([item.name isEqualToString:@"u"]) {
                sourceString = item.value;
                break;
            }
        }
        NSURL *sourceURL = sourceString.length ? [NSURL URLWithString:sourceString] : nil;
        if (!sourceURL || ([sourceURL.scheme caseInsensitiveCompare:@"http"] != NSOrderedSame &&
                           [sourceURL.scheme caseInsensitiveCompare:@"https"] != NSOrderedSame)) {
            [self respondToClient:client status:@"400 Bad Request" contentType:@"text/plain"
                             body:[@"missing source" dataUsingEncoding:NSUTF8StringEncoding] method:method];
            return;
        }

        NSString *text = [self fetchTextFromURL:sourceURL];
        if (text.length == 0) {
            NSLog(@"[TwitchLite] HLS proxy upstream failed for %@", sourceURL.absoluteString);
            [self respondToClient:client status:@"502 Bad Gateway" contentType:@"text/plain"
                             body:[@"upstream failed" dataUsingEncoding:NSUTF8StringEncoding] method:method];
            return;
        }

        NSString *result = nil;
        if ([components.path isEqualToString:@"/master.m3u8"]) {
            result = [self rewriteMasterPlaylist:text baseURL:sourceURL];
        } else if ([components.path isEqualToString:@"/media.m3u8"]) {
            result = [self filterMediaPlaylist:text baseURL:sourceURL cacheKey:sourceURL.absoluteString];
        } else {
            [self respondToClient:client status:@"404 Not Found" contentType:@"text/plain"
                             body:[@"not found" dataUsingEncoding:NSUTF8StringEncoding] method:method];
            return;
        }

        NSData *body = [result dataUsingEncoding:NSUTF8StringEncoding];
        [self respondToClient:client status:@"200 OK"
                  contentType:@"application/vnd.apple.mpegurl"
                         body:body
                       method:method];
    }
}

- (nullable NSString *)fetchTextFromURL:(NSURL *)url {
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block NSString *text = nil;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 14.0;
    request.cachePolicy = NSURLRequestReloadIgnoringLocalAndRemoteCacheData;
    [request setValue:TVHLSUserAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.twitch.tv/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"application/vnd.apple.mpegurl,application/x-mpegURL,*/*;q=0.8"
   forHTTPHeaderField:@"Accept"];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
                                                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        if (error == nil && data.length > 0 && (http == nil || (http.statusCode >= 200 && http.statusCode < 300))) {
            text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (!text) {
                text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
            }
        } else if (error || (http && http.statusCode >= 400)) {
            NSLog(@"[TwitchLite] HLS proxy upstream HTTP %ld %@ (%@)",
                  (long)http.statusCode, url.host, error.localizedDescription ?: @"no error");
        }
        dispatch_semaphore_signal(semaphore);
    }];
    [task resume];
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(16.0 * NSEC_PER_SEC)));
    return text;
}

- (NSString *)rewriteMasterPlaylist:(NSString *)text baseURL:(NSURL *)baseURL {
    NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:lines.count];
    NSURLComponents *local = [NSURLComponents componentsWithString:
                              [NSString stringWithFormat:@"http://127.0.0.1:%u/media.m3u8", (unsigned int)self.port]];
    for (NSString *raw in lines) {
        NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (line.length == 0) {
            continue;
        }
        if ([line hasPrefix:@"#"]) {
            [out addObject:[self rewriteTagURI:line baseURL:baseURL]];
            continue;
        }
        NSURL *variant = [NSURL URLWithString:line relativeToURL:baseURL];
        if (!variant) {
            continue;
        }
        NSURLComponents *components = [local copy];
        components.queryItems = @[[NSURLQueryItem queryItemWithName:@"u" value:variant.absoluteString]];
        NSString *proxied = components.string;
        [out addObject:proxied.length ? proxied : line];
    }
    return [out componentsJoinedByString:@"\n"];
}

- (NSString *)filterMediaPlaylist:(NSString *)text baseURL:(NSURL *)baseURL cacheKey:(NSString *)cacheKey {
    NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:lines.count];
    NSMutableArray<NSString *> *pendingSegment = nil;
    BOOL pendingIsAd = NO;
    BOOL needDiscontinuity = NO;
    BOOL hasSegment = NO;

    for (NSString *raw in lines) {
        NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (line.length == 0) {
            continue;
        }

        if ([line hasPrefix:@"#EXTINF:"]) {
            pendingSegment = [NSMutableArray arrayWithObject:line];
            pendingIsAd = [self isAdSegmentLine:line];
            continue;
        }

        if ([line hasPrefix:@"#"]) {
            if (pendingSegment) {
                [pendingSegment addObject:line];
                continue;
            }
            if ([self isAdDaterange:line]) {
                continue;
            }
            [out addObject:[self rewriteTagURI:line baseURL:baseURL]];
            continue;
        }

        // A non-comment line is a segment URI.
        if (pendingSegment) {
            if (!pendingIsAd) {
                if (needDiscontinuity && hasSegment) {
                    NSString *last = out.lastObject;
                    if (![last hasPrefix:@"#EXT-X-DISCONTINUITY"]) {
                        [out addObject:@"#EXT-X-DISCONTINUITY"];
                    }
                }
                needDiscontinuity = NO;
                [out addObjectsFromArray:pendingSegment];
                NSURL *absolute = [NSURL URLWithString:line relativeToURL:baseURL];
                [out addObject:absolute.absoluteString ?: line];
                hasSegment = YES;
            } else {
                // Drop the ad segment and remember to mark the timestamp jump.
                needDiscontinuity = YES;
            }
            pendingSegment = nil;
        } else {
            NSURL *absolute = [NSURL URLWithString:line relativeToURL:baseURL];
            [out addObject:absolute.absoluteString ?: line];
            hasSegment = YES;
        }
    }

    NSString *result = [out componentsJoinedByString:@"\n"];
    if (!hasSegment) {
        // Twitch sometimes serves a playlist that contains nothing but ads
        // (mainly pre-rolls). Reusing the previous content playlist keeps
        // AVPlayer alive instead of failing with "commercial break in
        // progress"; the next reload will include the new live segments.
        NSString *cached = nil;
        @synchronized (self.lastGoodMedia) {
            cached = self.lastGoodMedia[cacheKey];
        }
        if (cached.length) {
            return cached;
        }
        // No content yet (first tune-in during a pre-roll): play the original
        // playlist so the stream starts instead of surfacing a playback error.
        return text;
    }

    @synchronized (self.lastGoodMedia) {
        if (cacheKey.length) {
            self.lastGoodMedia[cacheKey] = result;
        }
        if (self.lastGoodMedia.count > 64) {
            [self.lastGoodMedia removeAllObjects];
        }
    }
    return result;
}

- (BOOL)isAdDaterange:(NSString *)line {
    if (![line hasPrefix:@"#EXT-X-DATERANGE:"]) {
        return NO;
    }
    NSString *lower = [line lowercaseString];
    if ([lower containsString:@"class=\"twitch-stitched-ad\""]) {
        return YES;
    }
    if ([lower containsString:@"class=\"twitch-ad-quartile\""]) {
        return YES;
    }
    if ([lower containsString:@"id=\"stitched-ad-"]) {
        return YES;
    }
    if ([lower containsString:@"x-tv-twitch-stream-source=\"amazon"]) {
        return YES;
    }
    return NO;
}

- (BOOL)isAdSegmentLine:(NSString *)line {
    NSString *lower = [line lowercaseString];
    return [lower containsString:@"amazon"] || [lower containsString:@"stitched-ad"];
}

- (NSString *)rewriteTagURI:(NSString *)line baseURL:(NSURL *)baseURL {
    if (![line hasPrefix:@"#EXT-X-KEY"] && ![line hasPrefix:@"#EXT-X-MAP"] &&
        ![line hasPrefix:@"#EXT-X-MEDIA"] && ![line hasPrefix:@"#EXT-X-PART"]) {
        return line;
    }
    NSRange marker = [line rangeOfString:@"URI=\""];
    if (marker.location == NSNotFound) {
        return line;
    }
    NSUInteger start = NSMaxRange(marker);
    if (start >= line.length) {
        return line;
    }
    NSRange search = NSMakeRange(start, line.length - start);
    NSRange closing = [line rangeOfString:@"\"" options:0 range:search];
    if (closing.location == NSNotFound) {
        return line;
    }
    NSString *uri = [line substringWithRange:NSMakeRange(start, closing.location - start)];
    NSURL *absolute = [NSURL URLWithString:uri relativeToURL:baseURL];
    if (!absolute.absoluteString.length) {
        return line;
    }
    NSMutableString *rewritten = [line mutableCopy];
    [rewritten replaceCharactersInRange:NSMakeRange(start, closing.location - start)
                             withString:absolute.absoluteString];
    return rewritten;
}

- (void)writeAll:(NSData *)data toSocket:(int)socket {
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    NSUInteger offset = 0;
    while (remaining > 0) {
        ssize_t sent = send(socket, bytes + offset, remaining, 0);
        if (sent <= 0) {
            break;
        }
        offset += (NSUInteger)sent;
        remaining -= (NSUInteger)sent;
    }
}

- (void)respondToClient:(int)client
                 status:(NSString *)status
            contentType:(NSString *)contentType
                   body:(NSData *)body
                 method:(NSString *)method {
    NSData *bodyData = [method isEqualToString:@"HEAD"] ? [NSData data] : (body ?: [NSData data]);
    NSString *headers = [NSString stringWithFormat:
        @"HTTP/1.1 %@\r\n"
        @"Content-Type: %@\r\n"
        @"Content-Length: %lu\r\n"
        @"Cache-Control: no-cache, no-store, must-revalidate\r\n"
        @"Access-Control-Allow-Origin: *\r\n"
        @"Connection: close\r\n\r\n",
        status, contentType, (unsigned long)(body ? body.length : 0)];
    [self writeAll:[headers dataUsingEncoding:NSUTF8StringEncoding] toSocket:client];
    if (bodyData.length) {
        [self writeAll:bodyData toSocket:client];
    }
    close(client);
}

@end
