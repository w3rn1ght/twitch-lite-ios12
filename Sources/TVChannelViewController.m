#import "TVChannelViewController.h"
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <math.h>
#import "TVTheme.h"
#import "TVIcons.h"
#import "TVAPI.h"
#import "TVSession.h"
#import "TVCommonViews.h"
#import "TVImageLoader.h"
#import "TVChatViewController.h"
#import "TVUserProfileViewController.h"
#import "TVHLSProxy.h"

static void *TVPlayerItemStatusContext = &TVPlayerItemStatusContext;

static NSString *TVPlayerTimeString(double seconds) {
    if (!isfinite(seconds) || seconds < 0.0) {
        seconds = 0.0;
    }
    NSInteger total = (NSInteger)floor(seconds + 0.5);
    NSInteger hours = total / 3600;
    NSInteger minutes = (total % 3600) / 60;
    NSInteger secs = total % 60;
    if (hours > 0) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)hours, (long)minutes, (long)secs];
    }
    return [NSString stringWithFormat:@"%ld:%02ld", (long)minutes, (long)secs];
}

@interface TVChannelViewController () <UIGestureRecognizerDelegate>

@property (nonatomic, copy) NSString *login;
@property (nonatomic, strong, nullable) TVUser *user;
@property (nonatomic, strong, nullable) TVVideo *video;
@property (nonatomic, assign) BOOL isVOD;

@property (nonatomic, strong) UIView *videoContainer;
@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, strong) AVPlayerLayer *playerLayer;
@property (nonatomic, strong, nullable) AVPlayerItem *playerItem;
@property (nonatomic, strong) TVLoadingOverlay *loadingOverlay;
@property (nonatomic, strong) UILabel *errorLabel;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, strong) TVGradientView *controlsView;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIButton *muteButton;
@property (nonatomic, strong) UIButton *fullscreenButton;
@property (nonatomic, strong) UIButton *chatButton;
@property (nonatomic, strong) UIButton *qualityButton;
@property (nonatomic, strong) UISlider *progressSlider;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UIButton *liveButton;
@property (nonatomic, strong) TVLiveBadgeView *liveBadge;
@property (nonatomic, strong) TVPillView *viewersPill;

@property (nonatomic, strong) UIView *infoView;
@property (nonatomic, strong) TVAvatarView *avatarView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *gameLabel;
@property (nonatomic, strong) UIView *infoSeparator;

@property (nonatomic, strong) UIButton *favoriteButton;
@property (nonatomic, strong) UIButton *shareButton;

@property (nonatomic, strong) TVChatViewController *chatViewController;

@property (nonatomic, strong, nullable) id timeObserver;
@property (nonatomic, strong, nullable) NSArray<NSDictionary<NSString *, id> *> *qualities;
@property (nonatomic, strong, nullable) NSURL *masterURL;
@property (nonatomic, assign) NSInteger qualityIndex;
@property (nonatomic, assign) double selectedBitrate;

@property (nonatomic, assign) BOOL loadingChannel;
@property (nonatomic, assign) BOOL startingPlayback;
@property (nonatomic, assign) BOOL controlsVisible;
@property (nonatomic, assign) BOOL wantsPlaying;
@property (nonatomic, assign) BOOL immersive;
@property (nonatomic, assign) BOOL scrubbing;
@property (nonatomic, assign) BOOL keyboardVisible;
@property (nonatomic, assign) double progressRangeStart;
@property (nonatomic, assign) double progressRangeEnd;
@property (nonatomic, assign) double progressRangeDuration;
@property (nonatomic, assign) BOOL followsLive;
@property (nonatomic, assign) NSTimeInterval lastAutoLiveSeek;
@property (nonatomic, assign) BOOL usingHLSProxy;

@end

@implementation TVChannelViewController

- (instancetype)initWithLogin:(NSString *)login {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _login = [login copy];
        _controlsVisible = YES;
        _followsLive = YES;
        self.title = login;
        self.hidesBottomBarWhenPushed = YES;
        self.edgesForExtendedLayout = UIRectEdgeNone;
    }
    return self;
}

- (instancetype)initWithLogin:(NSString *)login video:(TVVideo *)video {
    self = [self initWithLogin:login];
    if (self) {
        _video = video;
        _isVOD = video.videoID.length > 0;
        self.title = video.title.length ? video.title : @"Запись";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TVColorBackground();
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.extendedLayoutIncludesOpaqueBars = NO;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;

    [self buildVideo];
    [self buildInfo];
    if (!self.isVOD) {
        [self buildChat];
    }
    [self buildNavigationItems];
    if (self.isVOD) {
        [self applyVideoInfo];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillShow:)
                                                 name:UIKeyboardWillShowNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];
    [self addPlayerTimeObserver];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.isVOD) {
        if (!self.playerItem && !self.startingPlayback) {
            [self startPlayback];
        }
    } else if (!self.user && !self.loadingChannel) {
        [self loadChannel];
    } else if (self.user.isLive && !self.playerItem && !self.startingPlayback) {
        [self startPlayback];
    }
    [self updateFavoriteButton];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self showControls];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.isMovingFromParentViewController) {
        [self.player pause];
        self.wantsPlaying = NO;
        [self removePlayerItemObserver];
        [self removePlayerTimeObserver];
        if (self.immersive) {
            [self.navigationController setNavigationBarHidden:NO animated:NO];
            self.immersive = NO;
        }
        [[AVAudioSession sharedInstance] setActive:NO
                                       withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
                                             error:nil];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = CGRectGetWidth(self.view.bounds);
    CGFloat height = CGRectGetHeight(self.view.bounds);
    BOOL landscape = width > height + 1.0;

    UIView *chatView = self.chatViewController.view;
    if (landscape) {
        // On iPhone/iPad landscape Twitch keeps the chat next to the video, so
        // both are visible at the same time. The video takes the remaining
        // space and is still letterboxed by AVPlayerLayer.
        CGFloat chatWidth = 0.0;
        if (chatView) {
            chatWidth = round(MIN(MAX(270.0, width * 0.30), 430.0));
            chatWidth = MIN(chatWidth, MAX(220.0, width - 320.0));
        }
        self.videoContainer.frame = CGRectMake(0.0, 0.0, width - chatWidth, height);
        self.infoView.hidden = YES;
        if (chatView) {
            chatView.hidden = NO;
            chatView.frame = CGRectMake(width - chatWidth, 0.0, chatWidth, height);
        }
    } else {
        CGFloat videoHeight = floor(width * 9.0 / 16.0);
        if (chatView) {
            // Leave enough room for a usable chat column below the video.
            videoHeight = MIN(videoHeight, MAX(140.0, height - 84.0 - 160.0));
        }
        self.videoContainer.frame = CGRectMake(0.0, 0.0, width, videoHeight);
        self.infoView.hidden = NO;
        self.infoView.frame = CGRectMake(0.0, videoHeight, width, 84.0);
        if (chatView) {
            chatView.hidden = NO;
            chatView.frame = CGRectMake(0.0, videoHeight + 84.0,
                                        width, MAX(0.0, height - videoHeight - 84.0));
        }
    }

    self.playerLayer.frame = self.videoContainer.bounds;
    [self layoutVideoOverlays];
    [self layoutInfo];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self removePlayerItemObserver];
    [self removePlayerTimeObserver];
    [self.player pause];
    self.player = nil;
}

#pragma mark - Build UI

- (void)buildVideo {
    self.videoContainer = [[UIView alloc] initWithFrame:CGRectZero];
    self.videoContainer.backgroundColor = [UIColor blackColor];
    self.videoContainer.clipsToBounds = YES;
    [self.view addSubview:self.videoContainer];

    self.player = [[AVPlayer alloc] init];
    if (@available(iOS 10.0, *)) {
        self.player.automaticallyWaitsToMinimizeStalling = YES;
    }
    self.playerLayer = [AVPlayerLayer playerLayerWithPlayer:self.player];
    self.playerLayer.videoGravity = AVLayerVideoGravityResizeAspect;
    self.playerLayer.backgroundColor = [UIColor blackColor].CGColor;
    [self.videoContainer.layer addSublayer:self.playerLayer];

    self.loadingOverlay = [[TVLoadingOverlay alloc] initWithFrame:CGRectZero];
    self.loadingOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingOverlay.textLabel.text = @"Загружаем канал…";
    [self.videoContainer addSubview:self.loadingOverlay];

    self.errorLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.errorLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.errorLabel.textColor = TVColorText();
    self.errorLabel.font = TVFont(13.0, UIFontWeightMedium);
    self.errorLabel.textAlignment = NSTextAlignmentCenter;
    self.errorLabel.numberOfLines = 2;
    self.errorLabel.hidden = YES;
    [self.videoContainer addSubview:self.errorLabel];

    self.retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.retryButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.retryButton.backgroundColor = TVColorPurple();
    self.retryButton.layer.cornerRadius = 8.0;
    self.retryButton.titleLabel.font = TVFont(13.0, UIFontWeightSemibold);
    [self.retryButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.retryButton setTitle:@"Повторить" forState:UIControlStateNormal];
    self.retryButton.hidden = YES;
    [self.retryButton addTarget:self action:@selector(retryTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.videoContainer addSubview:self.retryButton];

    self.controlsView = [[TVGradientView alloc] initWithFrame:CGRectZero];
    self.controlsView.colors = @[[[UIColor blackColor] colorWithAlphaComponent:0.0],
                                 [[UIColor blackColor] colorWithAlphaComponent:0.85]];
    [self.videoContainer addSubview:self.controlsView];

    self.playButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.playButton.tintColor = [UIColor whiteColor];
    [self.playButton setImage:[TVIcons icon:TVIconPlay size:22.0 color:[UIColor whiteColor] weight:2.2]
                     forState:UIControlStateNormal];
    [self.playButton addTarget:self action:@selector(playPauseTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.controlsView addSubview:self.playButton];

    self.muteButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.muteButton setImage:[TVIcons icon:TVIconVolume size:22.0 color:[UIColor whiteColor] weight:2.0]
                     forState:UIControlStateNormal];
    [self.muteButton addTarget:self action:@selector(muteTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.controlsView addSubview:self.muteButton];

    self.fullscreenButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.fullscreenButton setImage:[TVIcons icon:TVIconFullscreen size:22.0 color:[UIColor whiteColor] weight:2.0]
                           forState:UIControlStateNormal];
    [self.fullscreenButton addTarget:self action:@selector(fullscreenTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.controlsView addSubview:self.fullscreenButton];

    self.chatButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.chatButton setImage:[TVIcons icon:TVIconChat size:21.0 color:[UIColor whiteColor] weight:2.0]
                     forState:UIControlStateNormal];
    self.chatButton.accessibilityLabel = @"Открыть чат";
    [self.chatButton addTarget:self action:@selector(chatTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.controlsView addSubview:self.chatButton];

    self.qualityButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.qualityButton.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.35];
    self.qualityButton.layer.cornerRadius = 6.0;
    self.qualityButton.titleLabel.font = TVFont(12.0, UIFontWeightSemibold);
    [self.qualityButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.qualityButton setTitle:@"Авто" forState:UIControlStateNormal];
    self.qualityButton.accessibilityLabel = @"Качество видео";
    [self.qualityButton addTarget:self action:@selector(qualityTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.controlsView addSubview:self.qualityButton];

    self.progressSlider = [[UISlider alloc] initWithFrame:CGRectZero];
    self.progressSlider.minimumValue = 0.0;
    self.progressSlider.maximumValue = 1.0;
    self.progressSlider.minimumTrackTintColor = TVColorPurple();
    self.progressSlider.maximumTrackTintColor = [[UIColor whiteColor] colorWithAlphaComponent:0.35];
    [self.progressSlider setThumbTintColor:[UIColor whiteColor]];
    self.progressSlider.hidden = YES;
    [self.progressSlider addTarget:self action:@selector(progressTouchDown) forControlEvents:UIControlEventTouchDown];
    [self.progressSlider addTarget:self action:@selector(progressTouchUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self.progressSlider addTarget:self action:@selector(progressValueChanged) forControlEvents:UIControlEventValueChanged];
    [self.controlsView addSubview:self.progressSlider];

    self.timeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.timeLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightMedium];
    self.timeLabel.textColor = [UIColor whiteColor];
    self.timeLabel.textAlignment = NSTextAlignmentRight;
    self.timeLabel.hidden = YES;
    self.timeLabel.accessibilityLabel = @"Позиция воспроизведения";
    [self.controlsView addSubview:self.timeLabel];

    self.liveButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.liveButton.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.35];
    self.liveButton.layer.cornerRadius = 6.0;
    self.liveButton.titleLabel.font = TVFont(11.0, UIFontWeightBold);
    [self.liveButton setTitleColor:TVColorPurpleBright() forState:UIControlStateNormal];
    [self.liveButton setTitle:@"● LIVE" forState:UIControlStateNormal];
    self.liveButton.hidden = YES;
    self.liveButton.accessibilityLabel = @"Перейти к прямому эфиру";
    [self.liveButton addTarget:self action:@selector(goLiveTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.controlsView addSubview:self.liveButton];

    self.liveBadge = [[TVLiveBadgeView alloc] initWithText:@"В ЭФИРЕ"];
    [self.videoContainer addSubview:self.liveBadge];

    self.viewersPill = [[TVPillView alloc] initWithIcon:TVIconEye text:@"0"];
    [self.videoContainer addSubview:self.viewersPill];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(videoTapped)];
    tap.delegate = self;
    [self.videoContainer addGestureRecognizer:tap];

    [NSLayoutConstraint activateConstraints:@[
        [self.loadingOverlay.topAnchor constraintEqualToAnchor:self.videoContainer.topAnchor],
        [self.loadingOverlay.leadingAnchor constraintEqualToAnchor:self.videoContainer.leadingAnchor],
        [self.loadingOverlay.trailingAnchor constraintEqualToAnchor:self.videoContainer.trailingAnchor],
        [self.loadingOverlay.bottomAnchor constraintEqualToAnchor:self.videoContainer.bottomAnchor],

        [self.errorLabel.centerXAnchor constraintEqualToAnchor:self.videoContainer.centerXAnchor],
        [self.errorLabel.centerYAnchor constraintEqualToAnchor:self.videoContainer.centerYAnchor constant:-14.0],
        [self.errorLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.videoContainer.leadingAnchor constant:24.0],
        [self.errorLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.videoContainer.trailingAnchor constant:-24.0],

        [self.retryButton.centerXAnchor constraintEqualToAnchor:self.videoContainer.centerXAnchor],
        [self.retryButton.topAnchor constraintEqualToAnchor:self.errorLabel.bottomAnchor constant:12.0],
        [self.retryButton.widthAnchor constraintEqualToConstant:130.0],
        [self.retryButton.heightAnchor constraintEqualToConstant:36.0],
    ]];
}

- (void)buildInfo {
    self.infoView = [[UIView alloc] initWithFrame:CGRectZero];
    self.infoView.backgroundColor = TVColorSurface();
    [self.view addSubview:self.infoView];

    self.avatarView = [[TVAvatarView alloc] initWithFrame:CGRectZero];
    [self.infoView addSubview:self.avatarView];

    self.nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.nameLabel.textColor = TVColorText();
    self.nameLabel.font = TVFont(16.0, UIFontWeightSemibold);
    [self.infoView addSubview:self.nameLabel];

    self.titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.titleLabel.textColor = TVColorText();
    self.titleLabel.font = TVFont(13.0, UIFontWeightRegular);
    self.titleLabel.numberOfLines = 1;
    [self.infoView addSubview:self.titleLabel];

    self.gameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.gameLabel.textColor = TVColorMuted();
    self.gameLabel.font = TVFont(12.0, UIFontWeightRegular);
    self.gameLabel.numberOfLines = 1;
    [self.infoView addSubview:self.gameLabel];

    self.infoSeparator = [[UIView alloc] initWithFrame:CGRectZero];
    self.infoSeparator.backgroundColor = TVColorBorder();
    [self.infoView addSubview:self.infoSeparator];

    UITapGestureRecognizer *profileTap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openProfile)];
    [self.infoView addGestureRecognizer:profileTap];
}

- (void)buildChat {
    self.chatViewController = [[TVChatViewController alloc] initWithChannelLogin:self.login];
    [self addChildViewController:self.chatViewController];
    self.chatViewController.view.backgroundColor = TVColorBackground();
    [self.view addSubview:self.chatViewController.view];
    [self.chatViewController didMoveToParentViewController:self];
}

- (void)buildNavigationItems {
    self.favoriteButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.favoriteButton.frame = CGRectMake(0.0, 0.0, 34.0, 34.0);
    [self.favoriteButton addTarget:self action:@selector(favoriteTapped) forControlEvents:UIControlEventTouchUpInside];
    [self updateFavoriteButton];

    self.shareButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.shareButton.frame = CGRectMake(0.0, 0.0, 34.0, 34.0);
    [self.shareButton setImage:[TVIcons icon:TVIconShare size:20.0 color:TVColorText() weight:2.0]
                      forState:UIControlStateNormal];
    [self.shareButton addTarget:self action:@selector(shareTapped) forControlEvents:UIControlEventTouchUpInside];

    UIBarButtonItem *favoriteItem = [[UIBarButtonItem alloc] initWithCustomView:self.favoriteButton];
    UIBarButtonItem *shareItem = [[UIBarButtonItem alloc] initWithCustomView:self.shareButton];

    UIButton *profileButton = [UIButton buttonWithType:UIButtonTypeCustom];
    profileButton.frame = CGRectMake(0.0, 0.0, 34.0, 34.0);
    [profileButton setImage:[TVIcons icon:TVIconPerson size:20.0 color:TVColorText() weight:2.0]
                   forState:UIControlStateNormal];
    profileButton.accessibilityLabel = @"Профиль канала";
    [profileButton addTarget:self action:@selector(openProfile) forControlEvents:UIControlEventTouchUpInside];
    UIBarButtonItem *profileItem = [[UIBarButtonItem alloc] initWithCustomView:profileButton];

    self.navigationItem.rightBarButtonItems = @[shareItem, favoriteItem, profileItem];
}

- (void)layoutVideoOverlays {
    CGFloat width = CGRectGetWidth(self.videoContainer.bounds);
    CGFloat height = CGRectGetHeight(self.videoContainer.bounds);

    CGSize liveSize = [self.liveBadge intrinsicContentSize];
    self.liveBadge.frame = CGRectMake(10.0, 10.0, liveSize.width, liveSize.height);

    CGSize pillSize = [self.viewersPill intrinsicContentSize];
    self.viewersPill.frame = CGRectMake(width - pillSize.width - 10.0, 10.0, pillSize.width, pillSize.height);

    CGFloat controlsHeight = 92.0;
    self.controlsView.frame = CGRectMake(0.0, height - controlsHeight, width, controlsHeight);

    self.progressSlider.frame = CGRectMake(8.0, 4.0, MAX(100.0, width - 154.0), 30.0);
    self.timeLabel.frame = CGRectMake(width - 146.0, 8.0, 64.0, 24.0);
    self.liveButton.frame = CGRectMake(width - 74.0, 8.0, 66.0, 26.0);

    CGFloat buttonY = controlsHeight - 42.0;
    self.playButton.frame = CGRectMake(10.0, buttonY, 32.0, 32.0);
    self.muteButton.frame = CGRectMake(48.0, buttonY, 32.0, 32.0);
    self.chatButton.frame = CGRectMake(86.0, buttonY, 32.0, 32.0);
    self.qualityButton.frame = CGRectMake(width - 118.0, buttonY + 2.0, 64.0, 28.0);
    self.fullscreenButton.frame = CGRectMake(width - 42.0, buttonY, 32.0, 32.0);
}

- (void)layoutInfo {
    CGFloat width = CGRectGetWidth(self.infoView.bounds);
    self.avatarView.frame = CGRectMake(12.0, 16.0, 44.0, 44.0);
    self.nameLabel.frame = CGRectMake(68.0, 13.0, width - 80.0, 20.0);
    self.titleLabel.frame = CGRectMake(68.0, 34.0, width - 80.0, 18.0);
    self.gameLabel.frame = CGRectMake(68.0, 53.0, width - 80.0, 17.0);
    self.infoSeparator.frame = CGRectMake(0.0, 83.5, width, 0.5);
}

#pragma mark - Channel data

- (void)loadChannel {
    if (self.loadingChannel) {
        return;
    }
    self.loadingChannel = YES;
    self.errorLabel.hidden = YES;
    self.retryButton.hidden = YES;
    [self.loadingOverlay start];
    self.loadingOverlay.textLabel.text = @"Загружаем канал…";

    __weak typeof(self) weakSelf = self;
    [[TVAPI shared] fetchChannelWithLogin:self.login completion:^(TVUser *channel, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf.loadingChannel = NO;
        [strongSelf.loadingOverlay stop];
        if (!channel) {
            [strongSelf showChannelError:error];
            return;
        }
        strongSelf.user = channel;
        [strongSelf applyUser:channel];
        if (channel.isLive) {
            [strongSelf startPlayback];
        } else {
            [strongSelf showOffline];
        }
    }];
}

- (void)applyUser:(TVUser *)user {
    self.title = user.displayName.length ? user.displayName : user.login;
    self.nameLabel.text = user.displayName.length ? user.displayName : user.login;
    [self.avatarView setURLString:user.avatarURL displayName:self.nameLabel.text];
    self.errorLabel.hidden = YES;
    self.retryButton.hidden = YES;

    TVStream *stream = user.stream;
    if (stream) {
        self.titleLabel.text = stream.title.length ? stream.title : @"Без названия";
        NSString *game = stream.gameName.length ? stream.gameName : @"Стрим";
        self.gameLabel.text = [NSString stringWithFormat:@"%@ · %@ зрителей", game, TVFormatViewers(stream.viewers)];
        self.liveBadge.hidden = NO;
        self.viewersPill.hidden = NO;
        [self.viewersPill setText:TVFormatViewers(stream.viewers)];
    } else {
        self.titleLabel.text = @"Канал не в эфире";
        self.gameLabel.text = user.bio.length ? user.bio : @"Офлайн";
        self.liveBadge.hidden = YES;
        self.viewersPill.hidden = YES;
    }
    [self updateFavoriteButton];
    [self.view setNeedsLayout];
}

- (void)applyVideoInfo {
    self.title = self.login.length ? self.login : @"Запись";
    NSString *channelName = self.login.length ? self.login : @"Twitch";
    self.nameLabel.text = channelName;
    [self.avatarView setURLString:nil displayName:channelName];
    self.titleLabel.text = self.video.title.length ? self.video.title : @"Запись трансляции";

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (self.video.gameName.length) {
        [parts addObject:self.video.gameName];
    }
    if (self.video.views > 0) {
        [parts addObject:[NSString stringWithFormat:@"%@ просмотров", TVFormatCount(self.video.views)]];
    }
    if (self.video.createdAt) {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"ru_RU"];
        formatter.dateFormat = @"d MMM yyyy";
        [parts addObject:[formatter stringFromDate:self.video.createdAt]];
    }
    self.gameLabel.text = parts.count ? [parts componentsJoinedByString:@" · "] : @"Запись трансляции";
    self.liveBadge.hidden = YES;
    self.viewersPill.hidden = YES;

    __weak typeof(self) weakSelf = self;
    [[TVAPI shared] fetchChannelWithLogin:self.login completion:^(TVUser *channel, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isVOD || !channel) {
            return;
        }
        // Keep the VOD title; only borrow the channel identity.
        strongSelf.user = channel;
        NSString *name = channel.displayName.length ? channel.displayName : channel.login;
        if (name.length) {
            strongSelf.title = name;
            strongSelf.nameLabel.text = name;
            [strongSelf.avatarView setURLString:channel.avatarURL displayName:name];
        }
        [strongSelf updateFavoriteButton];
        [strongSelf.view setNeedsLayout];
    }];
}

- (void)showOffline {
    [self.loadingOverlay stop];
    self.errorLabel.text = @"Канал сейчас не в эфире";
    self.errorLabel.hidden = NO;
    [self.retryButton setTitle:@"Обновить" forState:UIControlStateNormal];
    self.retryButton.hidden = NO;
    self.wantsPlaying = NO;
    [self updatePlayButton];
}

- (void)showChannelError:(NSError *)error {
    self.errorLabel.text = error.localizedDescription ?: @"Не удалось загрузить канал.";
    self.errorLabel.hidden = NO;
    [self.retryButton setTitle:@"Повторить" forState:UIControlStateNormal];
    self.retryButton.hidden = NO;
    self.wantsPlaying = NO;
    [self updatePlayButton];
}

#pragma mark - Playback

- (void)startPlayback {
    if (self.startingPlayback) {
        return;
    }
    if (!self.isVOD && !self.user.isLive) {
        return;
    }
    self.startingPlayback = YES;
    self.errorLabel.hidden = YES;
    self.retryButton.hidden = YES;
    [self.loadingOverlay start];
    self.loadingOverlay.textLabel.text = self.isVOD ? @"Загрузка записи…" : @"Загрузка потока…";

    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
    [[AVAudioSession sharedInstance] setActive:YES error:nil];

    __weak typeof(self) weakSelf = self;
    void (^handler)(NSURL *, NSError *) = ^(NSURL *url, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf.startingPlayback = NO;
        if (!url) {
            [strongSelf showPlaybackError:error.localizedDescription ?: @"Не удалось получить ссылку на поток."];
            return;
        }
        [strongSelf playURL:url];
    };
    if (self.isVOD) {
        [[TVAPI shared] fetchPlaybackURLForVideoID:self.video.videoID completion:handler];
    } else {
        [[TVAPI shared] fetchPlaybackURLForLogin:self.login completion:handler];
    }
}

- (void)playURL:(NSURL *)url {
    [self playURL:url useProxy:TVAdsFilterEnabled()];
}

- (void)playURL:(NSURL *)url useProxy:(BOOL)useProxy {
    [self removePlayerItemObserver];
    self.masterURL = url;
    [self loadQualitiesForURL:url];
    NSURL *playbackURL = url;
    self.usingHLSProxy = NO;
    if (useProxy) {
        NSURL *proxied = [[TVHLSProxy shared] proxiedMasterURLForURL:url];
        if (proxied) {
            playbackURL = proxied;
            self.usingHLSProxy = YES;
        } else {
            NSLog(@"[TwitchLite] HLS proxy unavailable, playing the original playlist");
        }
    }
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:playbackURL];
    if (self.selectedBitrate > 0.0) {
        item.preferredPeakBitRate = self.selectedBitrate;
    }
    self.playerItem = item;
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:TVPlayerItemStatusContext];
    [self.player replaceCurrentItemWithPlayerItem:item];
    self.wantsPlaying = YES;
    [self.player play];
    [self updatePlayButton];
    [self showControls];
}

- (void)showPlaybackError:(NSString *)message {
    [self.loadingOverlay stop];
    self.errorLabel.text = message.length ? message : @"Не удалось воспроизвести поток.";
    self.errorLabel.hidden = NO;
    [self.retryButton setTitle:@"Повторить" forState:UIControlStateNormal];
    self.retryButton.hidden = NO;
    self.wantsPlaying = NO;
    [self.player pause];
    [self updatePlayButton];
    [self showControls];
}

- (void)removePlayerItemObserver {
    if (self.playerItem) {
        @try {
            [self.playerItem removeObserver:self forKeyPath:@"status" context:TVPlayerItemStatusContext];
        } @catch (NSException *exception) {
            (void)exception;
        }
        self.playerItem = nil;
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (context == TVPlayerItemStatusContext) {
        AVPlayerItem *item = (AVPlayerItem *)object;
        if (item.status == AVPlayerItemStatusReadyToPlay) {
            [self.loadingOverlay stop];
            self.errorLabel.hidden = YES;
            self.retryButton.hidden = YES;
            self.wantsPlaying = YES;
            [self.player play];
            [self updatePlayButton];
            [self updateProgress];
            [self showControls];
        } else if (item.status == AVPlayerItemStatusFailed) {
            if (self.usingHLSProxy) {
                // The loopback ad filter is an optional layer. If AVPlayer
                // cannot play its playlist for any reason, fall back to the
                // original Twitch URL instead of showing a playback error.
                NSLog(@"[TwitchLite] proxied playback failed (%@), retrying the original URL",
                      item.error.localizedDescription ?: @"no error");
                self.usingHLSProxy = NO;
                NSURL *original = self.masterURL;
                __weak typeof(self) weakSelf = self;
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(self) strongSelf = weakSelf;
                    if (strongSelf && original) {
                        [strongSelf playURL:original useProxy:NO];
                    }
                });
                return;
            }
            [self showPlaybackError:item.error.localizedDescription ?: @"Не удалось воспроизвести поток."];
        }
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)updatePlayButton {
    TVIconName icon = self.wantsPlaying ? TVIconPause : TVIconPlay;
    [self.playButton setImage:[TVIcons icon:icon size:22.0 color:[UIColor whiteColor] weight:2.2]
                     forState:UIControlStateNormal];
    [self.playButton setImage:[TVIcons icon:icon size:22.0 color:[UIColor whiteColor] weight:2.2]
                     forState:UIControlStateHighlighted];
}

- (void)updateMuteButton {
    TVIconName icon = self.player.muted ? TVIconVolumeMuted : TVIconVolume;
    [self.muteButton setImage:[TVIcons icon:icon size:22.0 color:[UIColor whiteColor] weight:2.0]
                     forState:UIControlStateNormal];
}

#pragma mark - Controls

- (void)showControls {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideControlsNow) object:nil];
    [self exitImmersive];
    self.controlsView.hidden = NO;
    self.controlsView.alpha = 1.0;
    BOOL live = !self.isVOD && (self.user.stream != nil || self.user.isLive);
    self.liveBadge.hidden = !live;
    self.liveBadge.alpha = 1.0;
    self.viewersPill.hidden = !live;
    self.viewersPill.alpha = 1.0;
    self.chatButton.hidden = self.isVOD;
    self.controlsVisible = YES;
    [self.view setNeedsLayout];
    [self scheduleHideControls];
}

- (void)scheduleHideControls {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideControlsNow) object:nil];
    if (!self.wantsPlaying || !self.errorLabel.hidden) {
        return;
    }
    [self performSelector:@selector(hideControlsNow) withObject:nil afterDelay:4.0];
}

- (void)hideControlsNow {
    if (!self.wantsPlaying || !self.errorLabel.hidden) {
        return;
    }
    if (self.keyboardVisible || self.presentedViewController || self.scrubbing) {
        return;
    }
    [self enterImmersive];
}

- (void)enterImmersive {
    if (self.immersive) {
        return;
    }
    self.immersive = YES;
    self.controlsVisible = NO;
    [UIView animateWithDuration:0.25 animations:^{
        self.controlsView.alpha = 0.0;
        self.liveBadge.alpha = 0.0;
        self.viewersPill.alpha = 0.0;
    } completion:^(BOOL finished) {
        if (!self.immersive) {
            return;
        }
        self.controlsView.hidden = YES;
        self.liveBadge.hidden = YES;
        self.viewersPill.hidden = YES;
    }];
    // Chat and channel info stay on screen: the user asked for chat to remain
    // visible next to the video, like the official client.
    [self.navigationController setNavigationBarHidden:YES animated:YES];
    [self.view setNeedsLayout];
}

- (void)exitImmersive {
    if (!self.immersive) {
        return;
    }
    self.immersive = NO;
    self.controlsView.hidden = NO;
    BOOL live = !self.isVOD && (self.user.stream != nil || self.user.isLive);
    self.liveBadge.hidden = !live;
    self.viewersPill.hidden = !live;
    self.liveBadge.alpha = 1.0;
    self.viewersPill.alpha = 1.0;
    [self.navigationController setNavigationBarHidden:NO animated:YES];
    [self.view setNeedsLayout];
}

- (void)videoTapped {
    if (self.immersive || !self.controlsVisible) {
        [self showControls];
    } else {
        [self hideControlsNow];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if ([touch.view isDescendantOfView:self.controlsView]) {
        return NO;
    }
    return YES;
}

- (void)playPauseTapped {
    if (!self.playerItem) {
        if (self.isVOD || self.user.isLive) {
            [self startPlayback];
        }
        return;
    }
    if (self.wantsPlaying) {
        self.wantsPlaying = NO;
        [self.player pause];
    } else {
        self.wantsPlaying = YES;
        [self.player play];
    }
    [self updatePlayButton];
    [self showControls];
}

- (void)muteTapped {
    self.player.muted = !self.player.muted;
    [self updateMuteButton];
    [self showControls];
}

- (void)fullscreenTapped {
    if (!self.player) {
        return;
    }
    AVPlayerViewController *controller = [[AVPlayerViewController alloc] init];
    controller.player = self.player;
    controller.showsPlaybackControls = YES;
    controller.videoGravity = AVLayerVideoGravityResizeAspect;
    controller.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:controller animated:YES completion:nil];
    [self showControls];
}

- (void)retryTapped {
    if (self.isVOD || self.user.isLive) {
        [self startPlayback];
    } else {
        [self loadChannel];
    }
}

#pragma mark - Chat

- (void)chatTapped {
    [self showControls];
    TVChatViewController *chat = [[TVChatViewController alloc] initWithChannelLogin:self.login];
    chat.hidesHeader = YES;
    chat.edgesForExtendedLayout = UIRectEdgeNone;
    chat.title = @"Чат";
    chat.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Закрыть"
                                         style:UIBarButtonItemStyleDone
                                        target:self
                                        action:@selector(closeChatTapped)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:chat];
    TVStyleNavigationBar(nav.navigationBar);
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)closeChatTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Quality and progress

- (void)loadQualitiesForURL:(NSURL *)url {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 20.0;
    [request setValue:@"TwitchLite/1.5.3 (iPhone; iOS 12)" forHTTPHeaderField:@"User-Agent"];
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
                                                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf || error || data.length == 0) {
            return;
        }
        NSString *playlist = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (playlist.length == 0) {
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [strongSelf parseMasterPlaylist:playlist];
        });
    }];
    [task resume];
}

- (void)parseMasterPlaylist:(NSString *)playlist {
    NSArray<NSString *> *lines = [playlist componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray<NSDictionary<NSString *, id> *> *variants = [NSMutableArray array];
    NSMutableSet<NSString *> *seenNames = [NSMutableSet set];
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *line = [lines[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (![line hasPrefix:@"#EXT-X-STREAM-INF:"]) {
            continue;
        }
        NSString *attributes = [line substringFromIndex:@"#EXT-X-STREAM-INF:".length];
        NSInteger bandwidth = 0;
        NSInteger height = 0;
        double frameRate = 0.0;
        for (NSString *part in [attributes componentsSeparatedByString:@","]) {
            NSString *piece = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if ([piece hasPrefix:@"BANDWIDTH="]) {
                bandwidth = [[piece substringFromIndex:@"BANDWIDTH=".length] integerValue];
            } else if ([piece hasPrefix:@"RESOLUTION="]) {
                NSString *resolution = [piece substringFromIndex:@"RESOLUTION=".length];
                NSArray *dims = [resolution componentsSeparatedByString:@"x"];
                if (dims.count == 2) {
                    height = [dims[1] integerValue];
                }
            } else if ([piece hasPrefix:@"FRAME-RATE="]) {
                frameRate = [[piece substringFromIndex:@"FRAME-RATE=".length] doubleValue];
            }
        }
        if (bandwidth <= 0) {
            continue;
        }
        // Twitch's audio-only rendition has no RESOLUTION and cannot be
        // selected through preferredPeakBitRate, so only list video variants.
        if (height <= 0) {
            continue;
        }
        NSString *name = [NSString stringWithFormat:@"%ldp", (long)height];
        if (frameRate >= 50.0) {
            name = [name stringByAppendingString:@"60"];
        }
        NSMutableDictionary *entry = [NSMutableDictionary dictionary];
        entry[@"name"] = name;
        entry[@"bitrate"] = @(bandwidth);
        if (![seenNames containsObject:name]) {
            [seenNames addObject:name];
            [variants addObject:entry];
        }
    }
    [variants sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"bitrate"] compare:a[@"bitrate"]];
    }];
    NSMutableArray<NSDictionary<NSString *, id> *> *result = [NSMutableArray array];
    [result addObject:@{@"name": @"Авто", @"bitrate": @0}];
    [result addObjectsFromArray:variants];
    self.qualities = result;
    if (self.qualityIndex >= (NSInteger)result.count) {
        self.qualityIndex = 0;
    }
    [self updateQualityButton];
}

- (void)updateQualityButton {
    NSDictionary *quality = nil;
    if (self.qualityIndex >= 0 && self.qualityIndex < (NSInteger)self.qualities.count) {
        quality = self.qualities[self.qualityIndex];
    }
    NSString *name = quality[@"name"] ?: @"Авто";
    [self.qualityButton setTitle:name forState:UIControlStateNormal];
}

- (void)qualityTapped {
    [self showControls];
    if (self.qualities.count == 0 && self.masterURL) {
        [self loadQualitiesForURL:self.masterURL];
    }
    NSArray<NSDictionary<NSString *, id> *> *qualities = self.qualities ?: @[@{@"name": @"Авто", @"bitrate": @0}];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Качество"
                                                                   message:@"Выберите качество потока"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [qualities enumerateObjectsUsingBlock:^(NSDictionary<NSString *, id> *quality, NSUInteger index, BOOL *stop) {
        NSString *name = quality[@"name"] ?: @"Авто";
        if ((NSInteger)index == weakSelf.qualityIndex) {
            name = [name stringByAppendingString:@" ✓"];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:name
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            __strong typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            strongSelf.qualityIndex = (NSInteger)index;
            strongSelf.selectedBitrate = [quality[@"bitrate"] doubleValue];
            strongSelf.playerItem.preferredPeakBitRate = strongSelf.selectedBitrate;
            [strongSelf updateQualityButton];
            [strongSelf showControls];
        }]];
    }];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.qualityButton;
    sheet.popoverPresentationController.sourceRect = self.qualityButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)addPlayerTimeObserver {
    if (self.timeObserver) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    self.timeObserver = [self.player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(0.5, 600)
                                                                  queue:dispatch_get_main_queue()
                                                             usingBlock:^(CMTime time) {
        (void)time;
        [weakSelf updateProgress];
    }];
}

- (void)removePlayerTimeObserver {
    if (self.timeObserver) {
        [self.player removeTimeObserver:self.timeObserver];
        self.timeObserver = nil;
    }
}

- (void)updateProgress {
    AVPlayerItem *item = self.playerItem;
    if (!item || !self.player) {
        self.progressSlider.hidden = YES;
        self.liveButton.hidden = YES;
        self.timeLabel.hidden = YES;
        return;
    }

    double current = CMTimeGetSeconds(item.currentTime);
    if (!isfinite(current)) {
        current = 0.0;
    }

    double start = 0.0;
    double end = 0.0;
    double window = 0.0;

    if (self.isVOD) {
        double duration = CMTimeGetSeconds(item.duration);
        if (isfinite(duration) && duration > 0.0) {
            start = 0.0;
            end = duration;
            window = duration;
        }
    }

    if (window <= 0.0) {
        NSArray<NSValue *> *ranges = item.seekableTimeRanges;
        if (ranges.count > 0) {
            CMTimeRange range = [ranges.lastObject CMTimeRangeValue];
            double rangeStart = CMTimeGetSeconds(range.start);
            double rangeDuration = CMTimeGetSeconds(range.duration);
            if (isfinite(rangeStart) && isfinite(rangeDuration) && rangeDuration > 0.0) {
                start = rangeStart;
                window = rangeDuration;
                end = rangeStart + rangeDuration;
            }
        }
    }

    if (window <= 0.0 || !isfinite(window) || !isfinite(end)) {
        self.progressSlider.hidden = YES;
        self.liveButton.hidden = YES;
        self.timeLabel.hidden = YES;
        return;
    }

    self.progressRangeStart = start;
    self.progressRangeEnd = end;
    self.progressRangeDuration = window;

    self.progressSlider.hidden = NO;
    self.timeLabel.hidden = NO;
    self.progressSlider.minimumValue = 0.0;
    self.progressSlider.maximumValue = window;
    if (!self.scrubbing) {
        self.progressSlider.value = (float)MIN(MAX(current - start, 0.0), window);
    } else {
        // While the user drags, progressValueChanged owns the time label.
        return;
    }

    double behind = MAX(0.0, end - current);

    if (self.isVOD) {
        self.liveButton.hidden = YES;
        double elapsed = MIN(MAX(current - start, 0.0), window);
        self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@",
                               TVPlayerTimeString(elapsed), TVPlayerTimeString(window)];
        return;
    }

    self.liveButton.hidden = NO;
    self.liveButton.alpha = behind > 6.0 ? 1.0 : 0.55;
    if (behind <= 3.0) {
        self.timeLabel.text = @"LIVE";
    } else {
        self.timeLabel.text = [NSString stringWithFormat:@"-%@", TVPlayerTimeString(behind)];
    }

    // Removing ad segments makes the live edge jump forward by the ad length.
    // Follow it instead of leaving a viewer who was watching live behind.
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.followsLive && self.wantsPlaying && !self.scrubbing &&
        behind > 12.0 && now - self.lastAutoLiveSeek > 4.0) {
        self.lastAutoLiveSeek = now;
        [self seekToLiveEdge];
    }
}

- (void)progressTouchDown {
    self.scrubbing = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideControlsNow) object:nil];
}

- (void)progressValueChanged {
    self.scrubbing = YES;
    // Show the target timestamp while the user drags, instead of the live
    // distance, so the position is predictable.
    double target = self.progressRangeStart + self.progressSlider.value;
    if (self.isVOD) {
        self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@",
                               TVPlayerTimeString(target - self.progressRangeStart),
                               TVPlayerTimeString(self.progressRangeDuration)];
    } else {
        double behind = MAX(0.0, self.progressRangeEnd - target);
        self.timeLabel.text = behind <= 3.0 ? @"LIVE"
                                           : [NSString stringWithFormat:@"-%@", TVPlayerTimeString(behind)];
    }
}

- (void)progressTouchUp {
    self.scrubbing = NO;
    double target = self.progressRangeStart + self.progressSlider.value;
    if (!isfinite(target) || self.progressRangeDuration <= 0.0) {
        [self scheduleHideControls];
        return;
    }
    double lower = self.progressRangeStart;
    double upper = self.progressRangeEnd;
    if (self.isVOD) {
        target = MIN(MAX(target, lower), MAX(lower, upper - 0.5));
    } else {
        target = MIN(MAX(target, lower), MAX(lower, upper - 1.5));
        self.followsLive = (target >= upper - 6.0);
    }
    [self.player seekToTime:CMTimeMakeWithSeconds(target, 600)
            toleranceBefore:CMTimeMakeWithSeconds(1.0, 600)
             toleranceAfter:CMTimeMakeWithSeconds(1.0, 600)];
    [self scheduleHideControls];
}

- (void)seekToLiveEdge {
    NSArray<NSValue *> *ranges = self.playerItem.seekableTimeRanges;
    if (ranges.count == 0) {
        return;
    }
    CMTimeRange range = [ranges.lastObject CMTimeRangeValue];
    CMTime end = CMTimeRangeGetEnd(range);
    CMTime target = CMTimeSubtract(end, CMTimeMakeWithSeconds(1.5, 600));
    if (CMTimeCompare(target, range.start) < 0) {
        target = range.start;
    }
    [self.player seekToTime:target
            toleranceBefore:CMTimeMakeWithSeconds(0.5, 600)
             toleranceAfter:CMTimeMakeWithSeconds(0.5, 600)];
}

- (void)goLiveTapped {
    if (self.isVOD) {
        return;
    }
    self.followsLive = YES;
    [self seekToLiveEdge];
    [self showControls];
}

#pragma mark - Keyboard

- (void)keyboardWillShow:(NSNotification *)notification {
    self.keyboardVisible = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideControlsNow) object:nil];
    [self showControls];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    self.keyboardVisible = NO;
    [self scheduleHideControls];
}

#pragma mark - Actions

- (void)openProfile {
    if (self.login.length == 0) {
        return;
    }
    TVUserProfileViewController *profile = self.user
        ? [[TVUserProfileViewController alloc] initWithUser:self.user]
        : [[TVUserProfileViewController alloc] initWithLogin:self.login];
    [self.navigationController pushViewController:profile animated:YES];
}

- (void)favoriteTapped {
    if (self.login.length == 0) {
        return;
    }
    TVHapticLight();
    [[TVSession shared] toggleFavorite:self.login];
    [self updateFavoriteButton];
}

- (void)updateFavoriteButton {
    BOOL favorite = [[TVSession shared] isFavorite:self.login];
    UIImage *image = [TVIcons icon:(favorite ? TVIconStarFilled : TVIconStar)
                             size:22.0
                            color:(favorite ? TVColorPurpleBright() : TVColorText())
                           weight:1.9];
    [self.favoriteButton setImage:image forState:UIControlStateNormal];
    self.favoriteButton.accessibilityLabel = favorite ? @"Убрать из избранного" : @"Добавить в избранное";
}

- (void)shareTapped {
    if (self.login.length == 0) {
        return;
    }
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.twitch.tv/%@", self.login]];
    if (!url) {
        return;
    }
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                                                          applicationActivities:nil];
    activity.popoverPresentationController.sourceView = self.shareButton;
    activity.popoverPresentationController.sourceRect = self.shareButton.bounds;
    [self presentViewController:activity animated:YES completion:nil];
}

@end
