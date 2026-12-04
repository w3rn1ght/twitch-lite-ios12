#import "TVQRLoginViewController.h"
#import <CoreImage/CoreImage.h>
#import <SafariServices/SafariServices.h>
#import "TVTheme.h"
#import "TVSession.h"
#import "TVAPI.h"
#import "TVCommonViews.h"

static NSString *const TVDeviceEndpoint = @"https://id.twitch.tv/oauth2/device";
static NSString *const TVTokenEndpoint = @"https://id.twitch.tv/oauth2/token";
static NSString *const TVActivateURL = @"https://www.twitch.tv/activate";

typedef void (^TVQRNetworkCompletion)(NSDictionary * _Nullable json, NSInteger status, NSError * _Nullable error);

static NSString *TVFormEncode(NSString *value) {
    NSMutableCharacterSet *allowed = [[NSCharacterSet alphanumericCharacterSet] mutableCopy];
    [allowed addCharactersInString:@"-._~"];
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

static NSString *TVEncodedScopes(void) {
    NSArray<NSString *> *scopes = @[@"user:read:follows", @"chat:read", @"chat:edit"];
    NSMutableArray<NSString *> *encoded = [NSMutableArray array];
    for (NSString *scope in scopes) {
        [encoded addObject:TVFormEncode(scope)];
    }
    return [encoded componentsJoinedByString:@"+"];
}

static UIImage *TVQRCodeImage(NSString *string, CGFloat dimension) {
    NSData *data = [string dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length == 0 || dimension <= 0.0) {
        return nil;
    }
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    if (!filter) {
        return nil;
    }
    [filter setValue:data forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];

    CIImage *output = filter.outputImage;
    CGFloat sourceWidth = CGRectGetWidth(output.extent);
    if (!output || sourceWidth <= 0.0) {
        return nil;
    }
    CGFloat scaleFactor = [UIScreen mainScreen].scale > 0.0 ? [UIScreen mainScreen].scale : 2.0;
    CGFloat pixels = ceil(dimension * scaleFactor);
    CGAffineTransform transform = CGAffineTransformMakeScale(pixels / sourceWidth, pixels / sourceWidth);
    CIImage *scaled = [output imageByApplyingTransform:transform];

    static CIContext *context = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        context = [CIContext contextWithOptions:nil];
    });
    CGImageRef cgImage = [context createCGImage:scaled fromRect:scaled.extent];
    if (!cgImage) {
        return nil;
    }
    UIImage *image = [UIImage imageWithCGImage:cgImage scale:scaleFactor orientation:UIImageOrientationUp];
    CGImageRelease(cgImage);
    return image;
}

@interface TVQRLoginViewController ()

@property (nonatomic, strong) UIView *qrContainer;
@property (nonatomic, strong) UIImageView *qrImageView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *codeLabel;
@property (nonatomic, strong) UIButton *openButton;
@property (nonatomic, strong) UIButton *refreshButton;

@property (nonatomic, strong, nullable) NSTimer *pollTimer;
@property (nonatomic, copy, nullable) NSString *deviceCode;
@property (nonatomic, copy, nullable) NSString *userCode;
@property (nonatomic, assign) NSTimeInterval pollInterval;
@property (nonatomic, assign) NSTimeInterval expiresAt;
@property (nonatomic, assign) BOOL polling;
@property (nonatomic, assign) BOOL finishing;

- (void)postURL:(NSString *)urlString
           form:(NSString *)form
     completion:(TVQRNetworkCompletion)completion;

@end

@implementation TVQRLoginViewController

+ (void)presentFromViewController:(UIViewController *)presenter {
    if (!presenter) {
        return;
    }
    UIViewController *top = presenter;
    while (top.presentedViewController) {
        top = top.presentedViewController;
    }
    if ([top isKindOfClass:[TVQRLoginViewController class]]) {
        return;
    }
    TVQRLoginViewController *controller = [[TVQRLoginViewController alloc] init];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:controller];
    navigation.modalPresentationStyle = UIModalPresentationFullScreen;
    TVStyleNavigationBar(navigation.navigationBar);
    [top presentViewController:navigation animated:YES completion:nil];
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        self.title = @"Вход в Twitch";
        _pollInterval = 5.0;
    }
    return self;
}

- (void)dealloc {
    [self stopPolling];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TVColorBackground();
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Закрыть"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(closeTapped)];

    [self buildInterface];
    [self requestDeviceCode];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationDidBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navigationController.navigationBarHidden = NO;
    if (self.deviceCode.length > 0 && !self.finishing) {
        [self poll];
        [self schedulePolling];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self stopPolling];
}

#pragma mark - Interface

- (void)buildInterface {
    UIScrollView *scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    scrollView.backgroundColor = TVColorBackground();
    [self.view addSubview:scrollView];

    UIView *content = [[UIView alloc] initWithFrame:CGRectZero];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [scrollView addSubview:content];

    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 16.0;
    [content addSubview:stack];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.text = @"Вход по QR-коду";
    titleLabel.textColor = TVColorText();
    titleLabel.font = TVFont(24.0, UIFontWeightBold);
    titleLabel.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:titleLabel];

    UILabel *subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    subtitleLabel.text = @"Отсканируйте код камерой или приложением Twitch, затем подтвердите вход. "
                         @"Код ниже можно ввести вручную на twitch.tv/activate.";
    subtitleLabel.textColor = TVColorMuted();
    subtitleLabel.font = TVFont(14.0, UIFontWeightRegular);
    subtitleLabel.textAlignment = NSTextAlignmentCenter;
    subtitleLabel.numberOfLines = 0;
    [stack addArrangedSubview:subtitleLabel];

    self.qrContainer = [[UIView alloc] initWithFrame:CGRectZero];
    self.qrContainer.translatesAutoresizingMaskIntoConstraints = NO;
    self.qrContainer.backgroundColor = [UIColor whiteColor];
    self.qrContainer.layer.cornerRadius = 18.0;
    self.qrContainer.clipsToBounds = YES;
    self.qrContainer.hidden = YES;
    [stack addArrangedSubview:self.qrContainer];

    self.qrImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.qrImageView.translatesAutoresizingMaskIntoConstraints = NO;
    self.qrImageView.contentMode = UIViewContentModeScaleAspectFit;
    [self.qrContainer addSubview:self.qrImageView];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
    self.spinner.color = TVColorPurple();
    self.spinner.hidesWhenStopped = YES;
    [self.qrContainer addSubview:self.spinner];
    [self.spinner startAnimating];

    self.codeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.codeLabel.textAlignment = NSTextAlignmentCenter;
    self.codeLabel.userInteractionEnabled = YES;
    self.codeLabel.text = @"";
    [self.codeLabel addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                                 action:@selector(codeTapped)]];
    [stack addArrangedSubview:self.codeLabel];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.text = @"Получаем код…";
    self.statusLabel.textColor = TVColorMuted();
    self.statusLabel.font = TVFont(13.0, UIFontWeightMedium);
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    [stack addArrangedSubview:self.statusLabel];

    self.openButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.openButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.openButton setTitle:@"Открыть twitch.tv/activate" forState:UIControlStateNormal];
    [self.openButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.openButton.titleLabel.font = TVFont(15.0, UIFontWeightSemibold);
    self.openButton.backgroundColor = TVColorPurple();
    self.openButton.layer.cornerRadius = 23.0;
    self.openButton.clipsToBounds = YES;
    [self.openButton addTarget:self action:@selector(openTapped) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:self.openButton];

    self.refreshButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.refreshButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.refreshButton setTitle:@"Получить новый код" forState:UIControlStateNormal];
    [self.refreshButton setTitleColor:TVColorPurpleBright() forState:UIControlStateNormal];
    self.refreshButton.titleLabel.font = TVFont(15.0, UIFontWeightSemibold);
    self.refreshButton.backgroundColor = [UIColor clearColor];
    self.refreshButton.layer.cornerRadius = 21.0;
    self.refreshButton.layer.borderWidth = 1.0;
    self.refreshButton.layer.borderColor = TVColorPurple().CGColor;
    self.refreshButton.hidden = YES;
    [self.refreshButton addTarget:self action:@selector(refreshTapped) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:self.refreshButton];

    UILabel *footnoteLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    footnoteLabel.text = @"Код действует 30 минут";
    footnoteLabel.textColor = TVColorMuted();
    footnoteLabel.font = TVFont(11.0, UIFontWeightRegular);
    footnoteLabel.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:footnoteLabel];

    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [content.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor],
        [content.leadingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.trailingAnchor],
        [content.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor],
        [content.widthAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.widthAnchor],

        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:24.0],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:24.0],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-24.0],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-28.0],

        [subtitleLabel.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-16.0],
        [self.statusLabel.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-32.0],

        [self.qrContainer.widthAnchor constraintEqualToConstant:248.0],
        [self.qrContainer.heightAnchor constraintEqualToConstant:248.0],
        [self.qrImageView.centerXAnchor constraintEqualToAnchor:self.qrContainer.centerXAnchor],
        [self.qrImageView.centerYAnchor constraintEqualToAnchor:self.qrContainer.centerYAnchor],
        [self.qrImageView.widthAnchor constraintEqualToConstant:208.0],
        [self.qrImageView.heightAnchor constraintEqualToConstant:208.0],
        [self.spinner.centerXAnchor constraintEqualToAnchor:self.qrContainer.centerXAnchor],
        [self.spinner.centerYAnchor constraintEqualToAnchor:self.qrContainer.centerYAnchor],

        [self.openButton.heightAnchor constraintEqualToConstant:46.0],
        [self.refreshButton.heightAnchor constraintEqualToConstant:42.0],
    ]];

    NSLayoutConstraint *openWidth = [self.openButton.widthAnchor constraintEqualToAnchor:stack.widthAnchor];
    openWidth.priority = UILayoutPriorityDefaultHigh;
    openWidth.active = YES;
    [self.openButton.widthAnchor constraintLessThanOrEqualToConstant:360.0].active = YES;

    NSLayoutConstraint *refreshWidth = [self.refreshButton.widthAnchor constraintEqualToAnchor:stack.widthAnchor];
    refreshWidth.priority = UILayoutPriorityDefaultHigh;
    refreshWidth.active = YES;
    [self.refreshButton.widthAnchor constraintLessThanOrEqualToConstant:360.0].active = YES;
}

#pragma mark - Device flow

- (void)requestDeviceCode {
    [self stopPolling];
    self.finishing = NO;
    self.deviceCode = nil;
    self.userCode = nil;
    self.pollInterval = 5.0;
    self.expiresAt = 0.0;
    self.qrContainer.hidden = NO;
    self.qrImageView.image = nil;
    [self.spinner startAnimating];
    self.codeLabel.attributedText = nil;
    self.statusLabel.text = @"Получаем код…";
    self.refreshButton.hidden = YES;

    NSString *form = [NSString stringWithFormat:@"client_id=%@&scopes=%@",
                      TVFormEncode(TVDeviceFlowClientID), TVEncodedScopes()];
    __weak typeof(self) weakSelf = self;
    [self postURL:TVDeviceEndpoint form:form completion:^(NSDictionary *json, NSInteger status, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        NSString *deviceCode = [json[@"device_code"] isKindOfClass:[NSString class]] ? json[@"device_code"] : nil;
        NSString *userCode = [json[@"user_code"] isKindOfClass:[NSString class]] ? json[@"user_code"] : nil;
        if (deviceCode.length == 0 || userCode.length == 0) {
            [strongSelf.spinner stopAnimating];
            strongSelf.statusLabel.text = @"Не удалось получить код.";
            strongSelf.refreshButton.hidden = NO;
            NSString *remote = [json[@"message"] isKindOfClass:[NSString class]] ? json[@"message"] : nil;
            NSString *message = error.localizedDescription ?: remote ?: @"Twitch не выдал код активации.";
            TVShowAlert(strongSelf, @"Ошибка входа", message);
            return;
        }
        strongSelf.deviceCode = deviceCode;
        strongSelf.userCode = userCode;
        NSNumber *interval = [json[@"interval"] isKindOfClass:[NSNumber class]] ? json[@"interval"] : nil;
        NSNumber *expires = [json[@"expires_in"] isKindOfClass:[NSNumber class]] ? json[@"expires_in"] : nil;
        strongSelf.pollInterval = MAX(2.0, interval.doubleValue > 0.0 ? interval.doubleValue : 5.0);
        strongSelf.expiresAt = [[NSDate date] timeIntervalSince1970] + (expires.doubleValue > 0.0 ? expires.doubleValue : 1800.0);
        [strongSelf presentCode];
    }];
}

- (void)presentCode {
    [self.spinner stopAnimating];
    self.qrContainer.hidden = NO;

    NSString *activate = [NSString stringWithFormat:@"%@?user_code=%@", TVActivateURL, self.userCode ?: @""];
    self.qrImageView.image = TVQRCodeImage(activate, 208.0);

    NSString *code = self.userCode ?: @"";
    NSString *display = code;
    if (code.length == 8) {
        display = [NSString stringWithFormat:@"%@ %@",
                   [code substringToIndex:4], [code substringFromIndex:4]];
    }
    self.codeLabel.attributedText = [[NSAttributedString alloc] initWithString:display
                                                                   attributes:@{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:30.0 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: [UIColor whiteColor],
        NSKernAttributeName: @(4.0),
    }];
    self.statusLabel.text = @"Ожидаем подтверждения на телефоне…";
    self.refreshButton.hidden = YES;
    [self schedulePolling];
}

- (void)schedulePolling {
    [self stopPolling];
    NSTimer *timer = [NSTimer timerWithTimeInterval:self.pollInterval
                                             target:self
                                           selector:@selector(pollTimerFired:)
                                           userInfo:nil
                                            repeats:YES];
    self.pollTimer = timer;
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}

- (void)stopPolling {
    [self.pollTimer invalidate];
    self.pollTimer = nil;
}

- (void)pollTimerFired:(NSTimer *)timer {
    [self poll];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    if (self.deviceCode.length > 0 && !self.finishing) {
        [self poll];
    }
}

- (void)poll {
    if (self.polling || self.finishing || self.deviceCode.length == 0) {
        return;
    }
    if (self.expiresAt > 0.0 && [[NSDate date] timeIntervalSince1970] >= self.expiresAt) {
        [self handleExpiredCode];
        return;
    }
    self.polling = YES;

    NSString *form = [NSString stringWithFormat:@"client_id=%@&grant_type=%@&device_code=%@",
                      TVFormEncode(TVDeviceFlowClientID),
                      TVFormEncode(@"urn:ietf:params:oauth:grant-type:device_code"),
                      TVFormEncode(self.deviceCode)];
    __weak typeof(self) weakSelf = self;
    [self postURL:TVTokenEndpoint form:form completion:^(NSDictionary *json, NSInteger status, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf.polling = NO;
        NSString *token = [json[@"access_token"] isKindOfClass:[NSString class]] ? json[@"access_token"] : nil;
        if (token.length > 0) {
            [strongSelf completeWithToken:token];
            return;
        }
        NSString *message = [json[@"message"] isKindOfClass:[NSString class]] ? json[@"message"] : @"";
        if ([message containsString:@"authorization_pending"]) {
            strongSelf.statusLabel.text = @"Ожидаем подтверждения на телефоне…";
            return;
        }
        if ([message containsString:@"slow_down"]) {
            strongSelf.pollInterval = MIN(30.0, strongSelf.pollInterval + 5.0);
            strongSelf.statusLabel.text = @"Twitch просит подождать…";
            [strongSelf schedulePolling];
            return;
        }
        if ([message containsString:@"expired_token"]) {
            [strongSelf handleExpiredCode];
            return;
        }
        if ([message containsString:@"access_denied"]) {
            [strongSelf handleDenied];
            return;
        }
        [strongSelf stopPolling];
        if (error) {
            strongSelf.statusLabel.text = @"Нет связи с Twitch.";
            NSLog(@"[TwitchLite] device token poll failed: %@", error.localizedDescription);
            return;
        }
        strongSelf.statusLabel.text = @"Не удалось войти.";
        strongSelf.refreshButton.hidden = NO;
        NSString *text = message.length ? message : [NSString stringWithFormat:@"Twitch вернул HTTP %ld.", (long)status];
        TVShowAlert(strongSelf, @"Ошибка входа", text);
    }];
}

- (void)completeWithToken:(NSString *)token {
    if (self.finishing) {
        return;
    }
    self.finishing = YES;
    [self stopPolling];
    self.statusLabel.text = @"Код подтверждён, входим…";
    [self.spinner startAnimating];

    __weak typeof(self) weakSelf = self;
    [[TVSession shared] loginWithToken:token completion:^(BOOL success, NSString *errorMessage) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        [strongSelf.spinner stopAnimating];
        if (success) {
            TVHapticMedium();
            UIViewController *presenter = strongSelf.navigationController.presentingViewController
                ?: strongSelf.presentingViewController;
            if (presenter) {
                [presenter dismissViewControllerAnimated:YES completion:nil];
            }
            return;
        }
        strongSelf.finishing = NO;
        strongSelf.statusLabel.text = @"Не удалось войти.";
        strongSelf.refreshButton.hidden = NO;
        TVShowAlert(strongSelf, @"Не удалось войти",
                    errorMessage.length ? errorMessage : @"Twitch не принял токен. Попробуйте ещё раз.");
    }];
}

- (void)handleExpiredCode {
    [self stopPolling];
    self.deviceCode = nil;
    self.qrContainer.hidden = YES;
    self.codeLabel.attributedText = nil;
    self.statusLabel.text = @"Код истёк. Получите новый и попробуйте снова.";
    self.refreshButton.hidden = NO;
}

- (void)handleDenied {
    [self stopPolling];
    self.deviceCode = nil;
    self.qrContainer.hidden = YES;
    self.codeLabel.attributedText = nil;
    self.statusLabel.text = @"Вход отклонён на телефоне.";
    self.refreshButton.hidden = NO;
}

#pragma mark - Actions

- (void)refreshTapped {
    [self requestDeviceCode];
}

- (void)codeTapped {
    if (self.userCode.length == 0) {
        return;
    }
    [UIPasteboard generalPasteboard].string = self.userCode;
    TVHapticLight();
    self.statusLabel.text = @"Код скопирован. Введите его на twitch.tv/activate.";
}

- (void)openTapped {
    NSURL *url = [NSURL URLWithString:TVActivateURL];
    if (!url) {
        return;
    }
    SFSafariViewController *safari = [[SFSafariViewController alloc] initWithURL:url];
    safari.preferredBarTintColor = TVColorSurface();
    safari.preferredControlTintColor = TVColorPurpleBright();
    [self presentViewController:safari animated:YES completion:nil];
}

- (void)closeTapped {
    [self stopPolling];
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Networking

- (void)postURL:(NSString *)urlString
           form:(NSString *)form
     completion:(TVQRNetworkCompletion)completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, 0, nil); });
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [form dataUsingEncoding:NSUTF8StringEncoding];
    request.timeoutInterval = 25.0;
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"TwitchLite/1.5.2 (iPhone; iOS 12)" forHTTPHeaderField:@"User-Agent"];

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
                                                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        NSDictionary *json = nil;
        if (data.length > 0) {
            id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            if ([parsed isKindOfClass:[NSDictionary class]]) {
                json = parsed;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(json, http.statusCode, error);
        });
    }];
    [task resume];
}

@end
