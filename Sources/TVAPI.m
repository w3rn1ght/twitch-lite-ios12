#import "TVAPI.h"
#import "TVSession.h"

static NSString *const TVGQLURL = @"https://gql.twitch.tv/gql";
static NSString *const TVTwitchClientID = @"kimne78kx3ncx6brgo4mv6wki5h1ko";
static NSString *const TVAPIErrorDomain = @"TVAPIErrorDomain";

NSString *const TVDeviceFlowClientID = @"ue6666qo983tsx6so1t0vnawi233wa";

static NSError *TVAPIError(NSString *message) {
    return [NSError errorWithDomain:TVAPIErrorDomain
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"Ошибка Twitch API"}];
}

static NSString *TVAPIString(id value) {
    if ([value isKindOfClass:[NSString class]]) {
        return value;
    }
    if ([value isKindOfClass:[NSNumber class]]) {
        return [value stringValue];
    }
    return @"";
}

static NSArray *TVEdges(id connection) {
    if (![connection isKindOfClass:[NSDictionary class]]) {
        return @[];
    }
    id edges = connection[@"edges"];
    return [edges isKindOfClass:[NSArray class]] ? edges : @[];
}

static NSDictionary *TVNodeFromEdge(id edge) {
    if (![edge isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    id node = edge[@"node"];
    if ([node isKindOfClass:[NSDictionary class]]) {
        return node;
    }
    id item = edge[@"item"];
    return [item isKindOfClass:[NSDictionary class]] ? item : nil;
}

static NSString *TVEncodeQueryValue(NSString *value) {
    NSMutableCharacterSet *allowed = [[NSCharacterSet alphanumericCharacterSet] mutableCopy];
    [allowed addCharactersInString:@"-._~"];
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

@interface TVAPI ()

// Client ID that last worked with the current token (web or device flow).
@property (nonatomic, copy, nullable) NSString *clientIDOverride;
// Authorization scheme that last worked with the current token ("OAuth" or
// "Bearer"). Twitch web tokens and device-flow tokens can differ here.
@property (nonatomic, copy, nullable) NSString *authSchemeOverride;

// Public GraphQL request without an Authorization header. Some queries
// (for example user(id:) { follows }) work anonymously even when the saved
// token is not accepted by GraphQL, which is the usual cause of a false
// "session expired" error on the subscriptions tab.
- (void)graphQLPublicQuery:(NSString *)query
                 variables:(nullable NSDictionary *)variables
                completion:(TVAPIDataCompletion)completion;

// Fallback query used when Twitch drops fields from the public schema.
- (void)fetchChannelBasicWithLogin:(NSString *)login completion:(void (^)(TVUser *, NSError *))completion;
- (void)fetchCurrentUserViaHelixWithCompletion:(void (^)(TVUser *, NSError *))completion;
- (void)fetchCurrentUserViaGraphQLWithCompletion:(void (^)(TVUser *, NSError *))completion;
- (void)performHelixUsersWithToken:(NSString *)token
                         clientIDs:(NSArray<NSString *> *)clientIDs
                             index:(NSUInteger)index
                        completion:(void (^)(TVUser *, NSError *))completion;
- (void)fetchFollowedChannelsViaHelixWithCompletion:(void (^)(NSArray<TVUser *> *, NSError *))completion;
- (void)fetchFollowedChannelsViaGraphQLUserIDWithCompletion:(void (^)(NSArray<TVUser *> *, NSError *))completion;
- (void)performHelixGETPath:(NSString *)path
                 queryItems:(NSArray<NSURLQueryItem *> *)queryItems
                 completion:(void (^)(NSDictionary * _Nullable json, NSError * _Nullable error))completion;
- (void)performHelixGETPath:(NSString *)path
                 queryItems:(NSArray<NSURLQueryItem *> *)queryItems
                  clientIDs:(NSArray<NSString *> *)clientIDs
                    attempt:(NSUInteger)attempt
                 completion:(void (^)(NSDictionary * _Nullable json, NSError * _Nullable error))completion;
- (void)fetchHelixUsersWithIDs:(NSArray<NSString *> *)userIDs
                    completion:(void (^)(NSArray<TVUser *> * _Nullable users, NSError * _Nullable error))completion;
- (void)sortFollowedChannels:(NSMutableArray<TVUser *> *)channels;

@end

@implementation TVAPI

+ (instancetype)shared {
    static TVAPI *api = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        api = [[TVAPI alloc] init];
    });
    return api;
}

- (void)graphQLQuery:(NSString *)query variables:(NSDictionary *)variables completion:(TVAPIDataCompletion)completion {
    if (completion == nil) {
        return;
    }
    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    payload[@"query"] = query ?: @"";
    if (variables.count) {
        payload[@"variables"] = variables;
    }
    NSError *jsonError = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonError];
    if (!body) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, jsonError ?: TVAPIError(@"Не удалось собрать запрос.")); });
        return;
    }

    [self performRequestBody:body candidates:[self requestCandidates] index:0 completion:completion];
}

- (void)graphQLPublicQuery:(NSString *)query
                 variables:(NSDictionary *)variables
                completion:(TVAPIDataCompletion)completion {
    if (completion == nil) {
        return;
    }
    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    payload[@"query"] = query ?: @"";
    if (variables.count) {
        payload[@"variables"] = variables;
    }
    NSError *jsonError = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonError];
    if (!body) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, jsonError ?: TVAPIError(@"Не удалось собрать запрос.")); });
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:TVGQLURL]];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    request.timeoutInterval = 20.0;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:TVTwitchClientID forHTTPHeaderField:@"Client-ID"];
    [request setValue:@"https://www.twitch.tv" forHTTPHeaderField:@"Origin"];
    [request setValue:@"https://www.twitch.tv/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"TwitchLite/1.5.2 (iPhone; iOS 12)" forHTTPHeaderField:@"User-Agent"];

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
                                                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
            NSString *message = [NSString stringWithFormat:@"Twitch API вернул HTTP %ld.", (long)http.statusCode];
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, TVAPIError(message)); });
            return;
        }
        NSError *parseError = nil;
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseError] : nil;
        if (![json isKindOfClass:[NSDictionary class]]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, parseError ?: TVAPIError(@"Twitch вернул пустой ответ."));
            });
            return;
        }
        NSDictionary *dict = (NSDictionary *)json;
        id dataObject = dict[@"data"];
        NSArray *errors = [dict[@"errors"] isKindOfClass:[NSArray class]] ? dict[@"errors"] : @[];
        if ([dataObject isKindOfClass:[NSDictionary class]] && [(NSDictionary *)dataObject count] > 0) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(dataObject, nil); });
            return;
        }
        NSString *message = @"Twitch API вернул ошибку.";
        if (errors.count) {
            NSDictionary *first = [errors.firstObject isKindOfClass:[NSDictionary class]] ? errors.firstObject : nil;
            NSString *detail = TVAPIString(first[@"message"]);
            if (detail.length) {
                message = detail;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, TVAPIError(message)); });
    }];
    [task resume];
}

#pragma mark - Transport

- (NSArray<NSString *> *)clientIDCandidates {
    NSString *override = self.clientIDOverride;
    if (override.length == 0) {
        return @[TVTwitchClientID, TVDeviceFlowClientID];
    }
    NSString *other = [override isEqualToString:TVDeviceFlowClientID] ? TVTwitchClientID : TVDeviceFlowClientID;
    return @[override, other];
}

// Twitch binds a token to the client ID that issued it, and web/device-flow
// tokens may also need a different Authorization prefix. Try the pair that
// worked last, then the other client ID, then the other scheme.
- (NSArray<NSDictionary<NSString *, NSString *> *> *)requestCandidates {
    NSArray<NSString *> *ids = [self clientIDCandidates];
    BOOL hasToken = [TVSession shared].token.length > 0;
    NSMutableArray<NSString *> *schemes = [NSMutableArray array];
    if (hasToken) {
        // Try the scheme that worked last, then both known schemes. Web and
        // device-flow tokens are validated differently by Helix and GraphQL,
        // so a success with one scheme does not guarantee the other.
        if (self.authSchemeOverride.length) {
            [schemes addObject:self.authSchemeOverride];
        }
        [schemes addObject:@"OAuth"];
        [schemes addObject:@"Bearer"];
    } else {
        [schemes addObject:@"OAuth"];
    }
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *result = [NSMutableArray array];
    for (NSString *scheme in schemes) {
        for (NSString *clientID in ids) {
            NSDictionary *pair = @{@"client": clientID, @"scheme": scheme};
            if (![result containsObject:pair]) {
                [result addObject:pair];
            }
        }
    }
    return result;
}

- (void)resetClientIDOverride {
    self.clientIDOverride = nil;
    self.authSchemeOverride = nil;
}

- (void)performRequestBody:(NSData *)body
                candidates:(NSArray<NSDictionary<NSString *, NSString *> *> *)candidates
                     index:(NSUInteger)index
                completion:(TVAPIDataCompletion)completion {
    if (index >= candidates.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, TVAPIError(@"Twitch API недоступен."));
        });
        return;
    }
    NSDictionary<NSString *, NSString *> *candidate = candidates[index];
    NSString *clientID = candidate[@"client"];
    NSString *scheme = candidate[@"scheme"] ?: @"OAuth";

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:TVGQLURL]];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    request.timeoutInterval = 25.0;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:clientID forHTTPHeaderField:@"Client-ID"];
    [request setValue:@"https://www.twitch.tv" forHTTPHeaderField:@"Origin"];
    [request setValue:@"https://www.twitch.tv/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"TwitchLite/1.5.2 (iPhone; iOS 12)" forHTTPHeaderField:@"User-Agent"];

    NSString *token = [TVSession shared].token;
    if (token.length) {
        [request setValue:[NSString stringWithFormat:@"%@ %@", scheme, token] forHTTPHeaderField:@"Authorization"];
    }

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
                                                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        NSInteger status = http.statusCode;
        if (http && (status < 200 || status >= 300)) {
            // Tokens are bound to the client ID that issued them: the web
            // login and the QR device flow use different ones. Retry once
            // with the other client ID before giving up.
            if ((status == 401 || status == 403) && token.length > 0 && index + 1 < candidates.count) {
                NSDictionary<NSString *, NSString *> *next = candidates[index + 1];
                NSLog(@"[TwitchLite] GQL HTTP %ld with client %@ (%@), retrying with %@ (%@)",
                      (long)status, clientID, scheme, next[@"client"], next[@"scheme"]);
                strongSelf.clientIDOverride = next[@"client"];
                strongSelf.authSchemeOverride = next[@"scheme"];
                [strongSelf performRequestBody:body candidates:candidates index:index + 1 completion:completion];
                return;
            }
            NSString *message = [NSString stringWithFormat:@"Twitch API вернул HTTP %ld.", (long)status];
            if (status == 401 || status == 403) {
                message = @"Twitch не принял токен входа. Войдите в аккаунт заново.";
            }
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, TVAPIError(message)); });
            return;
        }
        NSError *parseError = nil;
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseError] : nil;
        if (![json isKindOfClass:[NSDictionary class]]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, parseError ?: TVAPIError(@"Twitch API вернул пустой ответ."));
            });
            return;
        }
        NSDictionary *dict = (NSDictionary *)json;
        id dataObject = dict[@"data"];
        NSArray *errors = [dict[@"errors"] isKindOfClass:[NSArray class]] ? dict[@"errors"] : @[];

        // A token can be valid for Helix but still make GraphQL return
        // "currentUser": null with HTTP 200 when the client ID / Authorization
        // scheme pair is wrong. Treat that as an auth mismatch and try the next
        // candidate instead of reporting an expired session.
        id currentUserValue = [dataObject isKindOfClass:[NSDictionary class]]
            ? ((NSDictionary *)dataObject)[@"currentUser"]
            : nil;
        if (currentUserValue == [NSNull null] && token.length > 0 && index + 1 < candidates.count) {
            NSDictionary<NSString *, NSString *> *next = candidates[index + 1];
            NSLog(@"[TwitchLite] GQL returned currentUser=null with client %@ (%@), retrying with %@ (%@)",
                  clientID, scheme, next[@"client"], next[@"scheme"]);
            strongSelf.clientIDOverride = next[@"client"];
            strongSelf.authSchemeOverride = next[@"scheme"];
            [strongSelf performRequestBody:body candidates:candidates index:index + 1 completion:completion];
            return;
        }

        strongSelf.clientIDOverride = clientID;
        strongSelf.authSchemeOverride = scheme;
        if ([dataObject isKindOfClass:[NSDictionary class]] && [(NSDictionary *)dataObject count] == 0 && errors.count == 0) {
            // Twitch occasionally answers HTTP 200 with an empty data object
            // when the request is throttled. Treat it as a retryable error so
            // callers can fall back to a lighter query instead of showing
            // "not found".
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, TVAPIError(@"Twitch вернул пустой ответ. Попробуйте ещё раз."));
            });
            return;
        }
        if (dataObject && dataObject != [NSNull null]) {
            if (errors.count) {
                NSLog(@"[TwitchLite] GraphQL partial errors: %@", errors);
            }
            dispatch_async(dispatch_get_main_queue(), ^{ completion(dataObject, nil); });
            return;
        }
        NSString *message = @"Twitch API вернул ошибку.";
        if (errors.count) {
            NSDictionary *first = [errors.firstObject isKindOfClass:[NSDictionary class]] ? errors.firstObject : nil;
            NSString *remote = first[@"message"];
            if ([remote isKindOfClass:[NSString class]] && remote.length) {
                message = remote;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, TVAPIError(message)); });
    }];
    [task resume];
}

- (void)fetchCurrentUserWithCompletion:(void (^)(TVUser *, NSError *))completion {
    // Helix validates the exact Authorization header Twitch expects and is the
    // most reliable way to check a freshly obtained token. GraphQL remains as a
    // fallback for tokens/clients that Helix rejects.
    [self fetchCurrentUserViaHelixWithCompletion:^(TVUser *user, NSError *helixError) {
        if (user) {
            if (completion) completion(user, nil);
            return;
        }
        NSLog(@"[TwitchLite] Helix current user failed (%@), falling back to GraphQL",
              helixError.localizedDescription);
        [self fetchCurrentUserViaGraphQLWithCompletion:completion];
    }];
}

#pragma mark - Helix login validation

- (void)fetchCurrentUserViaHelixWithCompletion:(void (^)(TVUser *, NSError *))completion {
    NSString *token = [TVSession shared].token;
    if (token.length == 0) {
        if (completion) completion(nil, TVAPIError(@"Нет токена входа."));
        return;
    }
    [self performHelixUsersWithToken:token
                           clientIDs:[self clientIDCandidates]
                               index:0
                          completion:completion];
}

- (void)performHelixUsersWithToken:(NSString *)token
                         clientIDs:(NSArray<NSString *> *)clientIDs
                             index:(NSUInteger)index
                        completion:(void (^)(TVUser *, NSError *))completion {
    if (index >= clientIDs.count) {
        if (completion) completion(nil, TVAPIError(@"Twitch не принял токен входа. Войдите в аккаунт заново."));
        return;
    }
    NSString *clientID = clientIDs[index];

    NSMutableURLRequest *request =
        [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.twitch.tv/helix/users"]];
    request.HTTPMethod = @"GET";
    request.timeoutInterval = 20.0;
    [request setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    [request setValue:clientID forHTTPHeaderField:@"Client-ID"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"TwitchLite/1.5.2 (iPhone; iOS 12)" forHTTPHeaderField:@"User-Agent"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
                                                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        NSInteger status = http.statusCode;
        if (http && (status == 401 || status == 403) && index + 1 < clientIDs.count) {
            NSLog(@"[TwitchLite] Helix HTTP %ld with client %@, retrying with %@",
                  (long)status, clientID, clientIDs[index + 1]);
            strongSelf.clientIDOverride = clientIDs[index + 1];
            [strongSelf performHelixUsersWithToken:token clientIDs:clientIDs index:index + 1 completion:completion];
            return;
        }
        if (http && (status < 200 || status >= 300)) {
            NSString *message = [NSString stringWithFormat:@"Twitch API вернул HTTP %ld.", (long)status];
            if (status == 401 || status == 403) {
                message = @"Twitch не принял токен входа. Войдите в аккаунт заново.";
            }
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, TVAPIError(message)); });
            return;
        }
        NSError *parseError = nil;
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseError] : nil;
        NSArray *items = [json isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)json)[@"data"] : nil;
        NSDictionary *item = nil;
        if ([items isKindOfClass:[NSArray class]] && items.count) {
            id first = items.firstObject;
            if ([first isKindOfClass:[NSDictionary class]]) {
                item = first;
            }
        }
        if (!item) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, parseError ?: TVAPIError(@"Twitch вернул пустой ответ."));
            });
            return;
        }
        // Helix returns snake_case keys while the model expects the GraphQL
        // shape, so normalise before handing the user to the rest of the app.
        NSMutableDictionary *normalized = [NSMutableDictionary dictionary];
        normalized[@"id"] = TVAPIString(item[@"id"]);
        normalized[@"login"] = TVAPIString(item[@"login"]);
        normalized[@"displayName"] = TVAPIString(item[@"display_name"]);
        normalized[@"profileImageURL"] = TVAPIString(item[@"profile_image_url"]);
        normalized[@"description"] = TVAPIString(item[@"description"]);
        normalized[@"bannerImageURL"] = TVAPIString(item[@"offline_image_url"]);
        TVUser *user = [TVUser userFromJSON:normalized];
        if (!user.login.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, TVAPIError(@"Twitch не вернул данные пользователя."));
            });
            return;
        }
        strongSelf.clientIDOverride = clientID;
        strongSelf.authSchemeOverride = @"Bearer";
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(user, nil); });
    }];
    [task resume];
}

- (void)fetchCurrentUserViaGraphQLWithCompletion:(void (^)(TVUser *, NSError *))completion {
    NSString *query =
        @"query CurrentUser {"
        @"  currentUser {"
        @"    id login displayName profileImageURL(width: 300) bannerImageURL description"
        @"    followers { totalCount } follows { totalCount }"
        @"  }"
        @"}";
    [self graphQLQuery:query variables:nil completion:^(id data, NSError *error) {
        if (error) {
            NSLog(@"[TwitchLite] currentUser query failed (%@), retrying without counters", error.localizedDescription);
            [self fetchCurrentUserBasicWithCompletion:completion];
            return;
        }
        NSDictionary *current = data[@"currentUser"];
        if (![current isKindOfClass:[NSDictionary class]]) {
            if (completion) completion(nil, nil);
            return;
        }
        TVUser *user = [TVUser userFromJSON:current];
        if (completion) completion(user, nil);
    }];
}

- (void)fetchCurrentUserBasicWithCompletion:(void (^)(TVUser *, NSError *))completion {
    NSString *query =
        @"query CurrentUserBasic {"
        @"  currentUser {"
        @"    id login displayName profileImageURL(width: 300) bannerImageURL description"
        @"  }"
        @"}";
    [self graphQLQuery:query variables:nil completion:^(id data, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSDictionary *current = data[@"currentUser"];
        if (![current isKindOfClass:[NSDictionary class]]) {
            if (completion) completion(nil, nil);
            return;
        }
        if (completion) completion([TVUser userFromJSON:current], nil);
    }];
}

- (void)fetchFollowedChannelsWithCompletion:(void (^)(NSArray<TVUser *> *, NSError *))completion {
    NSString *query =
        @"query FollowedChannels($limit: Int!) {"
        @"  currentUser {"
        @"    follows(first: $limit) {"
        @"      edges {"
        @"        node {"
        @"          id login displayName profileImageURL(width: 70)"
        @"          stream { id viewersCount title previewImageURL(width: 640, height: 360) game { id name } }"
        @"        }"
        @"      }"
        @"    }"
        @"  }"
        @"}";
    [self graphQLQuery:query variables:@{@"limit": @100} completion:^(id data, NSError *error) {
        if (error) {
            NSLog(@"[TwitchLite] followed channels query failed (%@), trying user(id) fallback", error.localizedDescription);
            [self fetchFollowedChannelsViaGraphQLUserIDWithCompletion:^(NSArray<TVUser *> *fallbackChannels, NSError *fallbackError) {
                if (completion) {
                    completion(fallbackChannels, fallbackChannels ? nil : (fallbackError ?: error));
                }
            }];
            return;
        }
        NSDictionary *current = data[@"currentUser"];
        if (![current isKindOfClass:[NSDictionary class]]) {
            NSLog(@"[TwitchLite] GraphQL returned no currentUser for follows, trying user(id) fallback");
            [self fetchFollowedChannelsViaGraphQLUserIDWithCompletion:^(NSArray<TVUser *> *fallbackChannels, NSError *fallbackError) {
                if (completion) {
                    completion(fallbackChannels, fallbackChannels ? nil
                        : (fallbackError ?: TVAPIError(@"Не удалось загрузить подписки. Попробуйте ещё раз.")));
                }
            }];
            return;
        }
        NSMutableArray<TVUser *> *channels = [NSMutableArray array];
        for (id edge in TVEdges(current[@"follows"])) {
            NSDictionary *node = TVNodeFromEdge(edge);
            TVUser *user = [TVUser userFromJSON:node];
            if (user.login.length) {
                [channels addObject:user];
            }
        }
        [self sortFollowedChannels:channels];
        if (completion) completion(channels, nil);
    }];
}

- (void)sortFollowedChannels:(NSMutableArray<TVUser *> *)channels {
    [channels sortUsingComparator:^NSComparisonResult(TVUser *a, TVUser *b) {
        BOOL aLive = a.stream != nil;
        BOOL bLive = b.stream != nil;
        if (aLive != bLive) {
            return aLive ? NSOrderedAscending : NSOrderedDescending;
        }
        if (aLive && a.stream.viewers != b.stream.viewers) {
            return a.stream.viewers > b.stream.viewers ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.displayName caseInsensitiveCompare:b.displayName];
    }];
}

#pragma mark - Helix fallback

- (void)fetchFollowedChannelsViaGraphQLUserIDWithCompletion:(void (^)(NSArray<TVUser *> *, NSError *))completion {
    NSString *userID = [TVSession shared].currentUser.userID;
    if (userID.length == 0) {
        [self fetchFollowedChannelsViaHelixWithCompletion:completion];
        return;
    }
    NSString *query =
        @"query FollowedUser($id: ID!) {"
        @"  user(id: $id) {"
        @"    follows(first: 100) {"
        @"      edges {"
        @"        node {"
        @"          id login displayName profileImageURL(width: 70)"
        @"          stream { id viewersCount title previewImageURL(width: 640, height: 360) game { id name } }"
        @"        }"
        @"      }"
        @"    }"
        @"  }"
        @"}";
    [self graphQLPublicQuery:query variables:@{@"id": userID} completion:^(id data, NSError *error) {
        if (error) {
            NSLog(@"[TwitchLite] user(id) follows query failed (%@), trying Helix", error.localizedDescription);
            [self fetchFollowedChannelsViaHelixWithCompletion:completion];
            return;
        }
        NSDictionary *user = data[@"user"];
        if (![user isKindOfClass:[NSDictionary class]]) {
            [self fetchFollowedChannelsViaHelixWithCompletion:completion];
            return;
        }
        NSMutableArray<TVUser *> *channels = [NSMutableArray array];
        for (id edge in TVEdges(user[@"follows"])) {
            NSDictionary *node = TVNodeFromEdge(edge);
            TVUser *channel = [TVUser userFromJSON:node];
            if (channel.login.length) {
                [channels addObject:channel];
            }
        }
        [self sortFollowedChannels:channels];
        if (completion) completion(channels, nil);
    }];
}

- (void)fetchFollowedChannelsViaHelixWithCompletion:(void (^)(NSArray<TVUser *> *, NSError *))completion {
    void (^start)(NSString *) = ^(NSString *userID) {
        NSArray<NSURLQueryItem *> *items = @[
            [NSURLQueryItem queryItemWithName:@"from_id" value:userID],
            [NSURLQueryItem queryItemWithName:@"first" value:@"100"]
        ];
        [self performHelixGETPath:@"/helix/users/follows" queryItems:items
                       completion:^(NSDictionary *json, NSError *error) {
            if (error) {
                if (completion) completion(nil, error);
                return;
            }
            NSArray *data = [json[@"data"] isKindOfClass:[NSArray class]] ? json[@"data"] : @[];
            NSMutableArray<NSString *> *userIDs = [NSMutableArray array];
            NSMutableSet<NSString *> *seen = [NSMutableSet set];
            for (id item in data) {
                if (![item isKindOfClass:[NSDictionary class]]) {
                    continue;
                }
                NSString *toID = TVAPIString(((NSDictionary *)item)[@"to_id"]);
                if (toID.length && ![seen containsObject:toID]) {
                    [seen addObject:toID];
                    [userIDs addObject:toID];
                }
            }
            if (userIDs.count == 0) {
                if (completion) completion(@[], nil);
                return;
            }
            [self fetchHelixUsersWithIDs:userIDs completion:completion];
        }];
    };

    NSString *userID = [TVSession shared].currentUser.userID;
    if (userID.length) {
        start(userID);
        return;
    }
    [self fetchCurrentUserViaHelixWithCompletion:^(TVUser *user, NSError *error) {
        if (!user.userID.length) {
            if (completion) {
                completion(nil, error ?: TVAPIError(@"Сессия Twitch истекла. Войдите заново."));
            }
            return;
        }
        start(user.userID);
    }];
}

- (void)performHelixGETPath:(NSString *)path
                 queryItems:(NSArray<NSURLQueryItem *> *)queryItems
                 completion:(void (^)(NSDictionary * _Nullable json, NSError * _Nullable error))completion {
    [self performHelixGETPath:path
                   queryItems:queryItems
                    clientIDs:[self clientIDCandidates]
                      attempt:0
                   completion:completion];
}

- (void)performHelixGETPath:(NSString *)path
                 queryItems:(NSArray<NSURLQueryItem *> *)queryItems
                  clientIDs:(NSArray<NSString *> *)clientIDs
                    attempt:(NSUInteger)attempt
                 completion:(void (^)(NSDictionary * _Nullable json, NSError * _Nullable error))completion {
    if (attempt >= clientIDs.count) {
        if (completion) completion(nil, TVAPIError(@"Twitch не принял токен входа. Войдите в аккаунт заново."));
        return;
    }
    NSString *token = [TVSession shared].token;
    if (token.length == 0) {
        if (completion) completion(nil, TVAPIError(@"Нет токена входа."));
        return;
    }
    NSString *clientID = clientIDs[attempt];
    NSURLComponents *components =
        [NSURLComponents componentsWithString:[@"https://api.twitch.tv" stringByAppendingString:path]];
    components.queryItems = queryItems;
    NSURL *url = components.URL;
    if (!url) {
        if (completion) completion(nil, TVAPIError(@"Не удалось собрать запрос к Twitch."));
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"GET";
    request.timeoutInterval = 20.0;
    [request setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    [request setValue:clientID forHTTPHeaderField:@"Client-ID"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"TwitchLite/1.5.2 (iPhone; iOS 12)" forHTTPHeaderField:@"User-Agent"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
                                                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        NSInteger status = http.statusCode;
        if (http && (status == 401 || status == 403) && attempt + 1 < clientIDs.count) {
            strongSelf.clientIDOverride = clientIDs[attempt + 1];
            strongSelf.authSchemeOverride = @"Bearer";
            [strongSelf performHelixGETPath:path
                                 queryItems:queryItems
                                  clientIDs:clientIDs
                                    attempt:attempt + 1
                                 completion:completion];
            return;
        }
        if (http && (status < 200 || status >= 300)) {
            NSString *message = status == 401 || status == 403
                ? @"Twitch не принял токен входа. Войдите в аккаунт заново."
                : [NSString stringWithFormat:@"Twitch API вернул HTTP %ld.", (long)status];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, TVAPIError(message)); });
            return;
        }
        NSError *parseError = nil;
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseError] : nil;
        if (![json isKindOfClass:[NSDictionary class]]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, parseError ?: TVAPIError(@"Twitch вернул пустой ответ."));
            });
            return;
        }
        strongSelf.clientIDOverride = clientID;
        strongSelf.authSchemeOverride = @"Bearer";
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion((NSDictionary *)json, nil); });
    }];
    [task resume];
}

- (void)fetchHelixUsersWithIDs:(NSArray<NSString *> *)userIDs
                    completion:(void (^)(NSArray<TVUser *> *, NSError *))completion {
    if (userIDs.count == 0) {
        if (completion) completion(@[], nil);
        return;
    }
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    NSUInteger limit = MIN(userIDs.count, (NSUInteger)100);
    for (NSUInteger i = 0; i < limit; i++) {
        [items addObject:[NSURLQueryItem queryItemWithName:@"id" value:userIDs[i]]];
    }
    [self performHelixGETPath:@"/helix/users" queryItems:items completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSArray *data = [json[@"data"] isKindOfClass:[NSArray class]] ? json[@"data"] : @[];
        NSMutableArray<TVUser *> *users = [NSMutableArray array];
        NSMutableArray<NSURLQueryItem *> *streamItems = [NSMutableArray array];
        for (id item in data) {
            if (![item isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            NSDictionary *entry = (NSDictionary *)item;
            NSMutableDictionary *normalized = [NSMutableDictionary dictionary];
            normalized[@"id"] = TVAPIString(entry[@"id"]);
            normalized[@"login"] = TVAPIString(entry[@"login"]);
            normalized[@"displayName"] = TVAPIString(entry[@"display_name"]);
            normalized[@"profileImageURL"] = TVAPIString(entry[@"profile_image_url"]);
            normalized[@"description"] = TVAPIString(entry[@"description"]);
            normalized[@"bannerImageURL"] = TVAPIString(entry[@"offline_image_url"]);
            TVUser *user = [TVUser userFromJSON:normalized];
            if (user.login.length) {
                [users addObject:user];
                if (user.userID.length) {
                    [streamItems addObject:[NSURLQueryItem queryItemWithName:@"user_id" value:user.userID]];
                }
            }
        }
        if (users.count == 0 || streamItems.count == 0) {
            if (completion) completion(users, nil);
            return;
        }
        [streamItems addObject:[NSURLQueryItem queryItemWithName:@"first" value:@"100"]];
        [self performHelixGETPath:@"/helix/streams" queryItems:streamItems completion:^(NSDictionary *streamJSON, NSError *streamError) {
            if (!streamError && [streamJSON[@"data"] isKindOfClass:[NSArray class]]) {
                NSMutableDictionary<NSString *, NSDictionary *> *byUser = [NSMutableDictionary dictionary];
                for (id item in streamJSON[@"data"]) {
                    if ([item isKindOfClass:[NSDictionary class]]) {
                        NSDictionary *stream = (NSDictionary *)item;
                        NSString *userID = TVAPIString(stream[@"user_id"]);
                        if (userID.length) {
                            byUser[userID] = stream;
                        }
                    }
                }
                for (TVUser *user in users) {
                    NSDictionary *streamJSON = byUser[user.userID];
                    if (!streamJSON) {
                        continue;
                    }
                    NSString *preview = TVAPIString(streamJSON[@"thumbnail_url"]);
                    preview = [preview stringByReplacingOccurrencesOfString:@"{width}" withString:@"640"];
                    preview = [preview stringByReplacingOccurrencesOfString:@"{height}" withString:@"360"];
                    NSMutableDictionary *normalized = [NSMutableDictionary dictionary];
                    normalized[@"id"] = TVAPIString(streamJSON[@"id"]);
                    normalized[@"title"] = TVAPIString(streamJSON[@"title"]);
                    normalized[@"viewersCount"] = streamJSON[@"viewer_count"] ?: @0;
                    normalized[@"previewImageURL"] = preview;
                    normalized[@"game"] = @{@"name": TVAPIString(streamJSON[@"game_name"])};
                    TVStream *stream = [TVStream streamFromJSON:normalized];
                    stream.broadcaster = user;
                    user.stream = stream;
                }
            }
            [self sortFollowedChannels:users];
            if (completion) completion(users, nil);
        }];
    }];
}

- (void)fetchTopStreamsWithCompletion:(void (^)(NSArray<TVStream *> *, NSError *))completion {
    NSString *query =
        @"query TopStreams {"
        @"  streams(first: 24) {"
        @"    edges {"
        @"      node {"
        @"        id title viewersCount previewImageURL(width: 640, height: 360)"
        @"        broadcaster { id login displayName profileImageURL(width: 70) }"
        @"        game { id name }"
        @"      }"
        @"    }"
        @"  }"
        @"}";
    [self graphQLQuery:query variables:nil completion:^(id data, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSMutableArray<TVStream *> *streams = [NSMutableArray array];
        for (id edge in TVEdges(data[@"streams"])) {
            TVStream *stream = [TVStream streamFromJSON:TVNodeFromEdge(edge)];
            if (stream.broadcaster.login.length) {
                [streams addObject:stream];
            }
        }
        if (completion) completion(streams, nil);
    }];
}

- (void)fetchPopularGamesWithCompletion:(void (^)(NSArray<TVGame *> *, NSError *))completion {
    NSString *query =
        @"query PopularGames {"
        @"  games(first: 24) {"
        @"    edges { node { id name displayName boxArtURL(width: 120, height: 160) viewersCount } }"
        @"  }"
        @"}";
    [self graphQLQuery:query variables:nil completion:^(id data, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSMutableArray<TVGame *> *games = [NSMutableArray array];
        for (id edge in TVEdges(data[@"games"])) {
            TVGame *game = [TVGame gameFromJSON:TVNodeFromEdge(edge)];
            if (game.gameID.length) {
                [games addObject:game];
            }
        }
        if (completion) completion(games, nil);
    }];
}

- (void)searchQuery:(NSString *)query completion:(void (^)(TVSearchResults *, NSError *))completion {
    NSString *trimmed = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        if (completion) completion([[TVSearchResults alloc] init], nil);
        return;
    }
    NSString *gql =
        @"query Search($query: String!) {"
        @"  searchFor(userQuery: $query, platform: \"web\") {"
        @"    channels { edges { item { ... on User { id login displayName profileImageURL(width: 70) stream { id viewersCount } } } } }"
        @"    games { edges { item { ... on Game { id name displayName boxArtURL(width: 120, height: 160) } } } }"
        @"  }"
        @"}";
    [self graphQLQuery:gql variables:@{@"query": trimmed} completion:^(id data, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        TVSearchResults *results = [[TVSearchResults alloc] init];
        NSDictionary *search = data[@"searchFor"];
        NSMutableArray<TVUser *> *channels = [NSMutableArray array];
        for (id edge in TVEdges(search[@"channels"])) {
            TVUser *user = [TVUser userFromJSON:TVNodeFromEdge(edge)];
            if (user.login.length) {
                [channels addObject:user];
            }
        }
        NSMutableArray<TVGame *> *games = [NSMutableArray array];
        for (id edge in TVEdges(search[@"games"])) {
            TVGame *game = [TVGame gameFromJSON:TVNodeFromEdge(edge)];
            if (game.gameID.length) {
                [games addObject:game];
            }
        }
        results.channels = channels;
        results.games = games;
        if (completion) completion(results, nil);
    }];
}

- (void)fetchChannelWithLogin:(NSString *)login completion:(void (^)(TVUser *, NSError *))completion {
    NSString *gql =
        @"query Channel($login: String!) {"
        @"  user(login: $login) {"
        @"    id login displayName profileImageURL(width: 300) bannerImageURL description"
        @"    followers { totalCount }"
        @"    stream { id title viewersCount previewImageURL(width: 640, height: 360) game { id name } }"
        @"  }"
        @"}";
    [self graphQLQuery:gql variables:@{@"login": login ?: @""} completion:^(id data, NSError *error) {
        if (error) {
            // Twitch sometimes removes fields from the public schema; retry
            // with the minimal set so the page still opens.
            NSLog(@"[TwitchLite] channel query failed (%@), retrying without counters", error.localizedDescription);
            [self fetchChannelBasicWithLogin:login completion:completion];
            return;
        }
        NSDictionary *userJSON = data[@"user"];
        if (![userJSON isKindOfClass:[NSDictionary class]]) {
            NSLog(@"[TwitchLite] channel query returned no user for %@, retrying with minimal fields", login);
            [self fetchChannelBasicWithLogin:login completion:completion];
            return;
        }
        if (completion) completion([TVUser userFromJSON:userJSON], nil);
    }];
}

- (void)fetchChannelBasicWithLogin:(NSString *)login completion:(void (^)(TVUser *, NSError *))completion {
    NSString *gql =
        @"query ChannelBasic($login: String!) {"
        @"  user(login: $login) {"
        @"    id login displayName profileImageURL(width: 300) bannerImageURL description"
        @"    stream { id title viewersCount previewImageURL(width: 640, height: 360) game { id name } }"
        @"  }"
        @"}";
    [self graphQLQuery:gql variables:@{@"login": login ?: @""} completion:^(id data, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSDictionary *userJSON = data[@"user"];
        if (![userJSON isKindOfClass:[NSDictionary class]]) {
            if (completion) completion(nil, TVAPIError(@"Канал не найден."));
            return;
        }
        if (completion) completion([TVUser userFromJSON:userJSON], nil);
    }];
}

- (void)fetchUsersWithLogins:(NSArray<NSString *> *)logins completion:(void (^)(NSArray<TVUser *> *, NSError *))completion {
    if (logins.count == 0) {
        if (completion) completion(@[], nil);
        return;
    }
    NSString *gql =
        @"query Users($logins: [String!]) {"
        @"  users(logins: $logins) {"
        @"    id login displayName profileImageURL(width: 70)"
        @"    stream { id viewersCount title previewImageURL(width: 640, height: 360) game { id name } }"
        @"  }"
        @"}";
    [self graphQLQuery:gql variables:@{@"logins": logins} completion:^(id data, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSMutableArray<TVUser *> *users = [NSMutableArray array];
        id list = data[@"users"];
        if ([list isKindOfClass:[NSArray class]]) {
            for (id item in list) {
                TVUser *user = [TVUser userFromJSON:item];
                if (user.login.length) {
                    [users addObject:user];
                }
            }
        }
        if (completion) completion(users, nil);
    }];
}

- (void)fetchGameStreamsWithName:(NSString *)name gameID:(NSString *)gameID completion:(void (^)(NSArray<TVStream *> *, NSError *))completion {
    NSString *gql = nil;
    NSDictionary *variables = nil;
    if (gameID.length) {
        gql = @"query GameStreams($id: ID!) { game(id: $id) { id name displayName streams(first: 30) { edges { node { id title viewersCount previewImageURL(width: 640, height: 360) broadcaster { id login displayName profileImageURL(width: 70) } game { id name } } } } } }";
        variables = @{@"id": gameID};
    } else if (name.length) {
        gql = @"query GameStreams($name: String!) { game(name: $name) { id name displayName streams(first: 30) { edges { node { id title viewersCount previewImageURL(width: 640, height: 360) broadcaster { id login displayName profileImageURL(width: 70) } game { id name } } } } } }";
        variables = @{@"name": name};
    } else {
        if (completion) completion(nil, TVAPIError(@"Категория не указана."));
        return;
    }

    [self graphQLQuery:gql variables:variables completion:^(id data, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSDictionary *game = data[@"game"];
        NSMutableArray<TVStream *> *streams = [NSMutableArray array];
        for (id edge in TVEdges(game[@"streams"])) {
            TVStream *stream = [TVStream streamFromJSON:TVNodeFromEdge(edge)];
            if (stream.broadcaster.login.length) {
                [streams addObject:stream];
            }
        }
        if (completion) completion(streams, nil);
    }];
}

- (void)fetchChannelVideosWithLogin:(NSString *)login completion:(void (^)(NSArray<TVVideo *> *, NSError *))completion {
    if (login.length == 0) {
        if (completion) completion(nil, TVAPIError(@"Канал не указан."));
        return;
    }
    NSString *gql =
        @"query ChannelVideos($login: String!) {"
        @"  user(login: $login) {"
        @"    videos(first: 24, type: ARCHIVE, sort: TIME) {"
        @"      edges {"
        @"        node {"
        @"          id title createdAt viewCount"
        @"          previewThumbnailURL(width: 640, height: 360)"
        @"          game { name }"
        @"        }"
        @"      }"
        @"    }"
        @"  }"
        @"}";
    [self graphQLQuery:gql variables:@{@"login": login} completion:^(id data, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSDictionary *user = data[@"user"];
        NSMutableArray<TVVideo *> *videos = [NSMutableArray array];
        for (id edge in TVEdges(user[@"videos"])) {
            TVVideo *video = [TVVideo videoFromJSON:TVNodeFromEdge(edge)];
            if (video.videoID.length) {
                [videos addObject:video];
            }
        }
        if (completion) completion(videos, nil);
    }];
}

- (void)fetchPlaybackURLForLogin:(NSString *)login completion:(void (^)(NSURL *, NSError *))completion {
    NSString *gql =
        // Request the mobile token on purpose: Twitch stitches a ~30 second
        // pre-roll commercial into tokens issued for the web/site player, and
        // AVPlayer reports that pre-roll as a fatal "commercial break in
        // progress" error. Tokens issued for the iOS player carry the live
        // playlist without stitched ads, which removes the error completely.
        @"query PlaybackAccessToken($login: String!) {"
        @"  streamPlaybackAccessToken(channelName: $login, params: {platform: \"ios\", playerBackend: \"mediaplayer\", playerType: \"mobile\"}) {"
        @"    value signature"
        @"  }"
        @"}";
    [self graphQLQuery:gql variables:@{@"login": login ?: @""} completion:^(id data, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSDictionary *tokenJSON = data[@"streamPlaybackAccessToken"];
        NSString *value = tokenJSON[@"value"];
        NSString *signature = tokenJSON[@"signature"];
        if (![value isKindOfClass:[NSString class]] || ![signature isKindOfClass:[NSString class]] || value.length == 0) {
            if (completion) completion(nil, TVAPIError(@"Канал сейчас не в эфире."));
            return;
        }
        NSString *encodedToken = TVEncodeQueryValue(value);
        NSString *encodedSignature = TVEncodeQueryValue(signature);
        NSString *encodedLogin = TVEncodeQueryValue(login);
        NSString *urlString = [NSString stringWithFormat:
            @"https://usher.ttvnw.net/api/channel/hls/%@.m3u8?allow_source=true&allow_audio_only=true&p=1234567&player=twitchweb&segment_preference=4&sig=%@&token=%@&type=any",
            encodedLogin, encodedSignature, encodedToken];
        NSURL *url = [NSURL URLWithString:urlString];
        if (!url) {
            if (completion) completion(nil, TVAPIError(@"Не удалось собрать ссылку на поток."));
            return;
        }
        if (completion) completion(url, nil);
    }];
}

- (void)fetchPlaybackURLForVideoID:(NSString *)videoID completion:(void (^)(NSURL *, NSError *))completion {
    if (videoID.length == 0) {
        if (completion) completion(nil, TVAPIError(@"Запись не выбрана."));
        return;
    }
    NSString *gql =
        @"query VideoPlaybackAccessToken($id: ID!) {"
        @"  videoPlaybackAccessToken(id: $id, params: {platform: \"web\", playerBackend: \"mediaplayer\", playerType: \"site\"}) {"
        @"    value signature"
        @"  }"
        @"}";
    [self graphQLQuery:gql variables:@{@"id": videoID} completion:^(id data, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSDictionary *tokenJSON = data[@"videoPlaybackAccessToken"];
        NSString *value = tokenJSON[@"value"];
        NSString *signature = tokenJSON[@"signature"];
        if (![value isKindOfClass:[NSString class]] || ![signature isKindOfClass:[NSString class]] || value.length == 0) {
            if (completion) completion(nil, TVAPIError(@"Не удалось получить запись."));
            return;
        }
        NSString *encodedToken = TVEncodeQueryValue(value);
        NSString *encodedSignature = TVEncodeQueryValue(signature);
        NSString *encodedVideoID = TVEncodeQueryValue(videoID);
        NSString *urlString = [NSString stringWithFormat:
            @"https://usher.ttvnw.net/vod/%@.m3u8?allow_source=true&allow_audio_only=true&p=1234567&player=twitchweb&segment_preference=4&sig=%@&token=%@&type=any",
            encodedVideoID, encodedSignature, encodedToken];
        NSURL *url = [NSURL URLWithString:urlString];
        if (!url) {
            if (completion) completion(nil, TVAPIError(@"Не удалось собрать ссылку на запись."));
            return;
        }
        if (completion) completion(url, nil);
    }];
}

@end
