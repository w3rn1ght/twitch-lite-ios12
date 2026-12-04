#import "TVUserProfileViewController.h"
#import <SafariServices/SafariServices.h>
#import <math.h>
#import "TVTheme.h"
#import "TVIcons.h"
#import "TVAPI.h"
#import "TVSession.h"
#import "TVCommonViews.h"
#import "TVImageLoader.h"
#import "TVChannelViewController.h"

static NSString *const TVProfileMediaCellID = @"profile-media";
static NSString *const TVProfileActionCellID = @"profile-action";

#pragma mark - Media cell (live stream and VODs)

@interface TVProfileMediaCell : UITableViewCell

@property (nonatomic, strong) TVRemoteImageView *thumbnailView;
@property (nonatomic, strong) TVLiveBadgeView *liveBadge;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *metaLabel;

- (void)configureWithTitle:(NSString *)title
                  subtitle:(NSString *)subtitle
              thumbnailURL:(nullable NSString *)thumbnailURL
                      live:(BOOL)live;

@end

@implementation TVProfileMediaCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = TVColorBackground();
        self.contentView.backgroundColor = TVColorBackground();
        self.selectionStyle = UITableViewCellSelectionStyleDefault;
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

        _thumbnailView = [[TVRemoteImageView alloc] initWithFrame:CGRectZero];
        _thumbnailView.layer.cornerRadius = 8.0;
        _thumbnailView.clipsToBounds = YES;
        _thumbnailView.backgroundColor = TVColorSurfaceAlt();
        [self.contentView addSubview:_thumbnailView];

        _liveBadge = [[TVLiveBadgeView alloc] initWithText:@"В ЭФИРЕ"];
        _liveBadge.hidden = YES;
        [_thumbnailView addSubview:_liveBadge];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.textColor = TVColorText();
        _titleLabel.font = TVFont(14.0, UIFontWeightSemibold);
        _titleLabel.numberOfLines = 2;
        [self.contentView addSubview:_titleLabel];

        _metaLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _metaLabel.textColor = TVColorMuted();
        _metaLabel.font = TVFont(12.0, UIFontWeightRegular);
        _metaLabel.numberOfLines = 2;
        [self.contentView addSubview:_metaLabel];
    }
    return self;
}

- (void)configureWithTitle:(NSString *)title
                  subtitle:(NSString *)subtitle
              thumbnailURL:(NSString *)thumbnailURL
                      live:(BOOL)live {
    self.titleLabel.text = title.length ? title : @"Без названия";
    self.metaLabel.text = subtitle;
    self.thumbnailView.urlString = thumbnailURL;
    self.liveBadge.hidden = !live;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.contentView.bounds);
    CGFloat height = CGRectGetHeight(self.contentView.bounds);

    CGFloat thumbWidth = MIN(220.0, MAX(120.0, width * 0.32));
    CGFloat thumbHeight = floor(thumbWidth * 9.0 / 16.0);
    self.thumbnailView.frame = CGRectMake(16.0, (height - thumbHeight) / 2.0, thumbWidth, thumbHeight);

    CGSize badgeSize = self.liveBadge.intrinsicContentSize;
    self.liveBadge.frame = CGRectMake(6.0, 6.0, badgeSize.width, badgeSize.height);

    CGFloat textX = CGRectGetMaxX(self.thumbnailView.frame) + 12.0;
    CGFloat textWidth = MAX(0.0, width - textX - 40.0);
    self.titleLabel.frame = CGRectMake(textX, 16.0, textWidth, 40.0);
    self.metaLabel.frame = CGRectMake(textX, CGRectGetMaxY(self.titleLabel.frame) + 4.0, textWidth, 34.0);
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.thumbnailView.urlString = nil;
    self.titleLabel.text = nil;
    self.metaLabel.text = nil;
    self.liveBadge.hidden = YES;
}

@end

#pragma mark - Simple action cell

@interface TVProfileActionCell : UITableViewCell
@end

@implementation TVProfileActionCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = TVColorBackground();
        self.contentView.backgroundColor = TVColorBackground();
        self.textLabel.textColor = TVColorPurpleBright();
        self.textLabel.font = TVFont(14.0, UIFontWeightSemibold);
        self.textLabel.textAlignment = NSTextAlignmentCenter;
        self.selectionStyle = UITableViewCellSelectionStyleDefault;
    }
    return self;
}

@end

#pragma mark - Controller

@interface TVUserProfileViewController () <UITableViewDataSource, UITableViewDelegate>

@property (nonatomic, copy) NSString *login;
@property (nonatomic, strong, nullable) TVUser *user;
@property (nonatomic, strong) NSArray<TVVideo *> *videos;

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIView *headerView;
@property (nonatomic, strong) TVRemoteImageView *bannerView;
@property (nonatomic, strong) TVGradientView *bannerGradient;
@property (nonatomic, strong) TVAvatarView *avatarView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *loginLabel;
@property (nonatomic, strong) UILabel *statsLabel;
@property (nonatomic, strong) UILabel *bioLabel;
@property (nonatomic, strong) UIButton *favoriteButton;
@property (nonatomic, strong) UIButton *openButton;
@property (nonatomic, strong) TVLoadingOverlay *loadingOverlay;
@property (nonatomic, strong) UIRefreshControl *refreshControl;

@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL hasLoaded;
@property (nonatomic, assign) CGFloat laidOutWidth;
@property (nonatomic, assign) CGFloat headerHeight;

@end

@implementation TVUserProfileViewController

- (instancetype)initWithLogin:(NSString *)login {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _login = [login copy];
        _videos = @[];
        _headerHeight = 340.0;
        self.title = login;
        self.hidesBottomBarWhenPushed = YES;
    }
    return self;
}

- (instancetype)initWithUser:(TVUser *)user {
    self = [self initWithLogin:user.login];
    if (self) {
        _user = user;
        self.title = user.displayName.length ? user.displayName : user.login;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TVColorBackground();
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.extendedLayoutIncludesOpaqueBars = NO;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;

    [self buildHeader];
    [self buildTable];
    [self buildNavigationItems];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(favoritesChanged:)
                                                 name:TVFavoritesDidChangeNotification
                                               object:nil];

    [self applyUser:self.user];
    [self loadProfile];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateFavoriteButton];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = CGRectGetWidth(self.view.bounds);
    if (fabs(width - self.laidOutWidth) > 0.5) {
        [self layoutHeaderForWidth:width];
    }
}

#pragma mark - UI

- (void)buildNavigationItems {
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithImage:[[TVIcons icon:TVIconShare size:20.0 color:TVColorText() weight:2.0]
                                               imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(shareTapped)];
}

- (void)buildHeader {
    self.headerView = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, CGRectGetWidth(self.view.bounds), self.headerHeight)];
    self.headerView.backgroundColor = TVColorBackground();
    self.headerView.clipsToBounds = YES;

    self.bannerView = [[TVRemoteImageView alloc] initWithFrame:CGRectZero];
    self.bannerView.placeholderImage = TVGradientImage(@[[TVColorPurple() colorWithAlphaComponent:0.7],
                                                         [TVColorBackground() colorWithAlphaComponent:1.0]],
                                                       CGSizeMake(8.0, 140.0));
    [self.headerView addSubview:self.bannerView];

    self.bannerGradient = [[TVGradientView alloc] initWithFrame:CGRectZero];
    self.bannerGradient.colors = @[[[UIColor blackColor] colorWithAlphaComponent:0.0],
                                   [TVColorBackground() colorWithAlphaComponent:0.92]];
    [self.headerView addSubview:self.bannerGradient];

    self.avatarView = [[TVAvatarView alloc] initWithFrame:CGRectZero];
    self.avatarView.layer.borderWidth = 3.0;
    self.avatarView.layer.borderColor = TVColorBackground().CGColor;
    [self.headerView addSubview:self.avatarView];

    self.nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.nameLabel.textColor = TVColorText();
    self.nameLabel.font = TVFont(23.0, UIFontWeightBold);
    self.nameLabel.numberOfLines = 1;
    [self.headerView addSubview:self.nameLabel];

    self.loginLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.loginLabel.textColor = TVColorMuted();
    self.loginLabel.font = TVFont(13.0, UIFontWeightRegular);
    self.loginLabel.numberOfLines = 1;
    [self.headerView addSubview:self.loginLabel];

    self.statsLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statsLabel.textColor = TVColorText();
    self.statsLabel.font = TVFont(13.0, UIFontWeightMedium);
    self.statsLabel.numberOfLines = 1;
    [self.headerView addSubview:self.statsLabel];

    self.bioLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.bioLabel.textColor = TVColorMuted();
    self.bioLabel.font = TVFont(13.0, UIFontWeightRegular);
    self.bioLabel.numberOfLines = 3;
    [self.headerView addSubview:self.bioLabel];

    self.favoriteButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.favoriteButton.titleLabel.font = TVFont(14.0, UIFontWeightSemibold);
    self.favoriteButton.layer.cornerRadius = 8.0;
    self.favoriteButton.layer.borderWidth = 1.0;
    self.favoriteButton.layer.borderColor = TVColorPurple().CGColor;
    [self.favoriteButton addTarget:self action:@selector(favoriteTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.headerView addSubview:self.favoriteButton];

    self.openButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.openButton.titleLabel.font = TVFont(14.0, UIFontWeightSemibold);
    self.openButton.layer.cornerRadius = 8.0;
    self.openButton.backgroundColor = TVColorPurple();
    [self.openButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.openButton setTitle:@"Открыть в Twitch" forState:UIControlStateNormal];
    [self.openButton addTarget:self action:@selector(openInTwitchTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.headerView addSubview:self.openButton];

    [self layoutHeaderForWidth:CGRectGetWidth(self.view.bounds)];
}

- (void)layoutHeaderForWidth:(CGFloat)width {
    if (width <= 0.0) {
        return;
    }
    self.laidOutWidth = width;

    CGFloat bannerHeight = MIN(180.0, floor(width * 0.22) + 60.0);
    CGFloat avatarSize = 88.0;
    CGFloat avatarY = bannerHeight - 40.0;

    self.bannerView.frame = CGRectMake(0.0, 0.0, width, bannerHeight);
    self.bannerGradient.frame = CGRectMake(0.0, MAX(0.0, bannerHeight - 80.0), width, MIN(80.0, bannerHeight));
    self.avatarView.frame = CGRectMake(20.0, avatarY, avatarSize, avatarSize);

    CGFloat textX = CGRectGetMaxX(self.avatarView.frame) + 16.0;
    self.nameLabel.frame = CGRectMake(textX, avatarY + 8.0, MAX(0.0, width - textX - 20.0), 30.0);
    self.loginLabel.frame = CGRectMake(textX, avatarY + 42.0, MAX(0.0, width - textX - 20.0), 18.0);

    CGFloat statsY = avatarY + avatarSize + 16.0;
    self.statsLabel.frame = CGRectMake(20.0, statsY, width - 40.0, 18.0);

    CGFloat bioY = statsY + 24.0;
    CGFloat bioWidth = width - 40.0;
    CGFloat bioHeight = 0.0;
    if (self.bioLabel.text.length) {
        bioHeight = [self.bioLabel sizeThatFits:CGSizeMake(bioWidth, 70.0)].height;
        bioHeight = MIN(60.0, MAX(18.0, bioHeight));
    }
    self.bioLabel.frame = CGRectMake(20.0, bioY, bioWidth, bioHeight);

    CGFloat buttonsY = bioY + MAX(22.0, bioHeight) + 12.0;
    CGFloat buttonWidth = floor((width - 52.0) / 2.0);
    self.favoriteButton.frame = CGRectMake(20.0, buttonsY, buttonWidth, 40.0);
    self.openButton.frame = CGRectMake(CGRectGetMaxX(self.favoriteButton.frame) + 12.0, buttonsY,
                                       width - 20.0 - CGRectGetMaxX(self.favoriteButton.frame) - 12.0, 40.0);

    CGFloat newHeight = buttonsY + 40.0 + 18.0;
    if (fabs(newHeight - self.headerHeight) > 0.5) {
        self.headerHeight = newHeight;
        self.headerView.frame = CGRectMake(0.0, 0.0, width, newHeight);
        self.tableView.tableHeaderView = self.headerView;
    } else {
        self.headerView.frame = CGRectMake(0.0, 0.0, width, newHeight);
    }
}

- (void)buildTable {
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = TVColorBackground();
    self.tableView.separatorColor = TVColorBorder();
    self.tableView.separatorInset = UIEdgeInsetsMake(0.0, 16.0, 0.0, 16.0);
    self.tableView.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.rowHeight = 136.0;
    self.tableView.estimatedRowHeight = 136.0;
    self.tableView.sectionHeaderHeight = 40.0;
    self.tableView.sectionFooterHeight = 0.5;
    self.tableView.tableHeaderView = self.headerView;
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 1.0, 1.0)];
    [self.tableView registerClass:[TVProfileMediaCell class] forCellReuseIdentifier:TVProfileMediaCellID];
    [self.tableView registerClass:[TVProfileActionCell class] forCellReuseIdentifier:TVProfileActionCellID];
    [self.view addSubview:self.tableView];

    self.refreshControl = [[UIRefreshControl alloc] init];
    self.refreshControl.tintColor = TVColorMuted();
    [self.refreshControl addTarget:self action:@selector(refreshPulled) forControlEvents:UIControlEventValueChanged];
    self.tableView.refreshControl = self.refreshControl;

    self.loadingOverlay = [[TVLoadingOverlay alloc] initWithFrame:CGRectZero];
    self.loadingOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingOverlay.textLabel.text = @"Загружаем профиль…";
    [self.view addSubview:self.loadingOverlay];

    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [self.loadingOverlay.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.loadingOverlay.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.loadingOverlay.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.loadingOverlay.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
}

#pragma mark - Data

- (void)refreshPulled {
    [self loadProfile];
}

- (void)loadProfile {
    if (self.loading) {
        return;
    }
    if (self.login.length == 0) {
        [self.loadingOverlay stop];
        [self.refreshControl endRefreshing];
        return;
    }
    self.loading = YES;
    if (!self.user) {
        [self.loadingOverlay start];
    }

    __weak typeof(self) weakSelf = self;
    [[TVAPI shared] fetchChannelWithLogin:self.login completion:^(TVUser *channel, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        if (channel) {
            strongSelf.user = channel;
            [strongSelf applyUser:channel];
        } else if (!strongSelf.user) {
            [strongSelf.loadingOverlay stop];
            [strongSelf showError:error];
        }
        [strongSelf loadVideos];
    }];
}

- (void)loadVideos {
    __weak typeof(self) weakSelf = self;
    [[TVAPI shared] fetchChannelVideosWithLogin:self.login completion:^(NSArray<TVVideo *> *videos, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf.loading = NO;
        strongSelf.hasLoaded = YES;
        [strongSelf.loadingOverlay stop];
        [strongSelf.refreshControl endRefreshing];
        if (videos) {
            strongSelf.videos = videos;
        }
        [strongSelf.tableView reloadData];
        [strongSelf layoutHeaderForWidth:CGRectGetWidth(strongSelf.view.bounds)];
    }];
}

- (void)applyUser:(TVUser *)user {
    if (!user) {
        return;
    }
    self.login = user.login.length ? user.login : self.login;
    self.title = user.displayName.length ? user.displayName : user.login;
    self.nameLabel.text = self.title;
    self.loginLabel.text = [NSString stringWithFormat:@"@%@", self.login];
    [self.avatarView setURLString:user.avatarURL displayName:self.title];
    self.bannerView.urlString = user.bannerURL;

    NSMutableArray<NSString *> *stats = [NSMutableArray array];
    if (user.followerCount > 0) {
        [stats addObject:[NSString stringWithFormat:@"%@ подписчиков", TVFormatCount(user.followerCount)]];
    }
    if (user.partner) {
        [stats addObject:@"Партнёр Twitch"];
    }
    if (user.isLive) {
        [stats addObject:@"В эфире"];
    }
    self.statsLabel.text = [stats componentsJoinedByString:@" · "];
    self.bioLabel.text = user.bio.length ? user.bio : @"Описание не указано.";
    [self layoutHeaderForWidth:CGRectGetWidth(self.view.bounds)];
    [self updateFavoriteButton];
    [self.tableView reloadData];
}

- (void)showError:(NSError *)error {
    TVShowAlert(self, @"Не удалось загрузить профиль",
                error.localizedDescription ?: @"Проверьте подключение к интернету.");
}

#pragma mark - Actions

- (void)updateFavoriteButton {
    BOOL favorite = [[TVSession shared] isFavorite:self.login];
    UIImage *image = [TVIcons icon:(favorite ? TVIconStarFilled : TVIconStar)
                             size:17.0
                            color:(favorite ? TVColorPurpleBright() : TVColorPurple())
                           weight:1.9];
    [self.favoriteButton setImage:image forState:UIControlStateNormal];
    [self.favoriteButton setTitle:(favorite ? @"В избранном" : @"В избранное") forState:UIControlStateNormal];
    [self.favoriteButton setTitleColor:(favorite ? TVColorPurpleBright() : TVColorPurple())
                              forState:UIControlStateNormal];
    self.favoriteButton.tintColor = favorite ? TVColorPurpleBright() : TVColorPurple();
    self.favoriteButton.imageEdgeInsets = UIEdgeInsetsMake(0.0, -4.0, 0.0, 4.0);
}

- (void)favoriteTapped {
    if (self.login.length == 0) {
        return;
    }
    TVHapticLight();
    [[TVSession shared] toggleFavorite:self.login];
    [self updateFavoriteButton];
}

- (void)favoritesChanged:(NSNotification *)notification {
    [self updateFavoriteButton];
}

- (void)openInTwitchTapped {
    [self openWebURL:[NSString stringWithFormat:@"https://www.twitch.tv/%@", self.login]];
}

- (void)shareTapped {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.twitch.tv/%@", self.login]];
    if (!url) {
        return;
    }
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                                                          applicationActivities:nil];
    activity.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)openWebURL:(NSString *)urlString {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        return;
    }
    SFSafariViewController *safari = [[SFSafariViewController alloc] initWithURL:url];
    safari.preferredControlTintColor = TVColorPurple();
    [self presentViewController:safari animated:YES completion:nil];
}

- (void)openChannel {
    if (self.login.length == 0) {
        return;
    }
    TVChannelViewController *channel = [[TVChannelViewController alloc] initWithLogin:self.login];
    [self.navigationController pushViewController:channel animated:YES];
}

- (void)openVideo:(TVVideo *)video {
    if (video.videoID.length == 0) {
        return;
    }
    TVChannelViewController *player =
        [[TVChannelViewController alloc] initWithLogin:self.login video:video];
    [self.navigationController pushViewController:player animated:YES];
}

#pragma mark - UITableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) {
        return self.user.isLive ? 1 : 0;
    }
    return MAX(1, (NSInteger)self.videos.count + (self.videos.count > 0 ? 1 : 0));
}

- (nullable NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) {
        return self.user.isLive ? @"Сейчас в эфире" : nil;
    }
    return @"Недавние трансляции";
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if (![view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        return;
    }
    UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
    header.textLabel.textColor = TVColorMuted();
    header.textLabel.font = TVFont(12.0, UIFontWeightBold);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        TVStream *stream = self.user.stream;
        TVProfileMediaCell *cell = [tableView dequeueReusableCellWithIdentifier:TVProfileMediaCellID
                                                                  forIndexPath:indexPath];
        NSString *subtitle = [NSString stringWithFormat:@"%@ · %@ зрителей",
                              stream.gameName.length ? stream.gameName : @"Стрим",
                              TVFormatViewers(stream.viewers)];
        [cell configureWithTitle:stream.title
                        subtitle:subtitle
                    thumbnailURL:TVThumbnailURL(stream.previewURL)
                            live:YES];
        return cell;
    }

    if (self.videos.count == 0) {
        TVProfileActionCell *cell = [tableView dequeueReusableCellWithIdentifier:TVProfileActionCellID
                                                                   forIndexPath:indexPath];
        cell.textLabel.text = self.hasLoaded ? @"Записей трансляций пока нет" : @"Загружаем записи…";
        cell.textLabel.textColor = TVColorMuted();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    if ((NSUInteger)indexPath.row >= self.videos.count) {
        TVProfileActionCell *cell = [tableView dequeueReusableCellWithIdentifier:TVProfileActionCellID
                                                                   forIndexPath:indexPath];
        cell.textLabel.text = @"Все видео на Twitch";
        cell.textLabel.textColor = TVColorPurpleBright();
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        return cell;
    }

    TVVideo *video = self.videos[(NSUInteger)indexPath.row];
    TVProfileMediaCell *cell = [tableView dequeueReusableCellWithIdentifier:TVProfileMediaCellID
                                                              forIndexPath:indexPath];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (video.gameName.length) {
        [parts addObject:video.gameName];
    }
    [parts addObject:[NSString stringWithFormat:@"%@ просмотров", TVFormatCount(video.views)]];
    if (video.createdAt) {
        [parts addObject:TVRelativeTime(video.createdAt.timeIntervalSince1970)];
    }
    [cell configureWithTitle:video.title
                    subtitle:[parts componentsJoinedByString:@" · "]
                thumbnailURL:TVThumbnailURL(video.thumbnailURL)
                        live:NO];
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1 && (self.videos.count == 0 || (NSUInteger)indexPath.row >= self.videos.count)) {
        return 52.0;
    }
    return 136.0;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        [self openChannel];
        return;
    }
    if (self.videos.count == 0) {
        return;
    }
    if ((NSUInteger)indexPath.row >= self.videos.count) {
        [self openWebURL:[NSString stringWithFormat:@"https://www.twitch.tv/%@/videos", self.login]];
        return;
    }
    [self openVideo:self.videos[(NSUInteger)indexPath.row]];
}

@end
