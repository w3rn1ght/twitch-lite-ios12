#import "TVFollowingViewController.h"
#import "TVTheme.h"
#import "TVIcons.h"
#import "TVAPI.h"
#import "TVSession.h"
#import "TVStreamGridCell.h"
#import "TVCommonViews.h"
#import "TVChannelViewController.h"
#import "TVLoginViewController.h"

static NSString *const TVFollowingCellIdentifier = @"following-grid";
static NSString *const TVFollowingHeaderIdentifier = @"following-header";

#pragma mark - Section header

@interface TVFollowingSectionHeader : UICollectionReusableView

@property (nonatomic, strong) UILabel *titleLabel;

@end

@implementation TVFollowingSectionHeader

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = TVColorBackground();
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.textColor = TVColorMuted();
        _titleLabel.font = TVFont(11.0, UIFontWeightBold);
        [self addSubview:_titleLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.titleLabel.frame = CGRectMake(16.0, CGRectGetHeight(self.bounds) - 26.0,
                                       CGRectGetWidth(self.bounds) - 32.0, 18.0);
}

@end

#pragma mark - Controller

@interface TVFollowingViewController () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>

@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UICollectionViewFlowLayout *layout;
@property (nonatomic, strong) TVLoadingOverlay *loadingOverlay;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) NSArray<TVUser *> *channels;
@property (nonatomic, strong) NSArray<TVUser *> *liveChannels;
@property (nonatomic, strong) NSArray<TVUser *> *offlineChannels;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL hasLoaded;

@end

@implementation TVFollowingViewController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        self.title = @"Подписки";
        _channels = @[];
        _liveChannels = @[];
        _offlineChannels = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TVColorBackground();
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.extendedLayoutIncludesOpaqueBars = NO;

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithImage:[[TVIcons icon:TVIconRefresh size:20.0 color:TVColorText() weight:2.0]
                                               imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(refreshTapped)];

    [self buildCollection];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(sessionChanged:)
                                                 name:TVSessionDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(favoritesChanged:)
                                                 name:TVFavoritesDidChangeNotification
                                               object:nil];

    [self updateForSession];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateForSession];
    if ([TVSession shared].isLoggedIn && !self.hasLoaded && !self.loading) {
        [self loadContent];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateLayoutForWidth:CGRectGetWidth(self.view.bounds)];
    if (self.collectionView.backgroundView) {
        self.collectionView.backgroundView.frame = self.collectionView.bounds;
    }
}

#pragma mark - UI

- (void)buildCollection {
    self.layout = [[UICollectionViewFlowLayout alloc] init];
    self.layout.minimumInteritemSpacing = 12.0;
    self.layout.minimumLineSpacing = 18.0;
    self.layout.sectionInset = UIEdgeInsetsMake(6.0, 12.0, 24.0, 12.0);

    self.collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:self.layout];
    self.collectionView.translatesAutoresizingMaskIntoConstraints = NO;
    self.collectionView.backgroundColor = TVColorBackground();
    self.collectionView.alwaysBounceVertical = YES;
    self.collectionView.dataSource = self;
    self.collectionView.delegate = self;
    self.collectionView.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [self.collectionView registerClass:[TVStreamGridCell class] forCellWithReuseIdentifier:TVFollowingCellIdentifier];
    [self.collectionView registerClass:[TVFollowingSectionHeader class]
            forSupplementaryViewOfKind:UICollectionElementKindSectionHeader
                   withReuseIdentifier:TVFollowingHeaderIdentifier];
    [self.view addSubview:self.collectionView];

    self.refreshControl = [[UIRefreshControl alloc] init];
    self.refreshControl.tintColor = TVColorMuted();
    [self.refreshControl addTarget:self action:@selector(pulledToRefresh) forControlEvents:UIControlEventValueChanged];
    [self.collectionView addSubview:self.refreshControl];

    self.loadingOverlay = [[TVLoadingOverlay alloc] initWithFrame:CGRectZero];
    self.loadingOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingOverlay.textLabel.text = @"Загружаем подписки…";
    [self.view addSubview:self.loadingOverlay];

    [NSLayoutConstraint activateConstraints:@[
        [self.collectionView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.collectionView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.collectionView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.collectionView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [self.loadingOverlay.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.loadingOverlay.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.loadingOverlay.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.loadingOverlay.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
}

- (void)updateLayoutForWidth:(CGFloat)width {
    if (width <= 0.0) {
        return;
    }
    UIEdgeInsets inset = self.layout.sectionInset;
    CGFloat available = width - inset.left - inset.right - self.layout.minimumInteritemSpacing;
    CGFloat itemWidth = floor(available / 2.0);
    CGFloat itemHeight = [TVStreamGridCell heightForWidth:itemWidth];
    CGSize newSize = CGSizeMake(itemWidth, itemHeight);
    if (CGSizeEqualToSize(self.layout.itemSize, newSize)) {
        return;
    }
    self.layout.itemSize = newSize;
    self.layout.headerReferenceSize = CGSizeMake(width, 42.0);
    [self.layout invalidateLayout];
}

#pragma mark - Session

- (void)sessionChanged:(NSNotification *)notification {
    self.hasLoaded = NO;
    self.channels = @[];
    self.liveChannels = @[];
    self.offlineChannels = @[];
    [self.collectionView reloadData];
    [self updateForSession];
    if ([TVSession shared].isLoggedIn) {
        [self loadContent];
    }
}

- (void)favoritesChanged:(NSNotification *)notification {
    [self.collectionView reloadData];
}

- (void)updateForSession {
    if ([TVSession shared].isLoggedIn) {
        if (self.channels.count == 0 && !self.loading) {
            [self showLoadingStateIfNeeded];
        }
        return;
    }
    [self.loadingOverlay stop];
    [self.refreshControl endRefreshing];
    [self showEmptyStateWithTitle:@"Войдите в Twitch"
                         subtitle:@"Подписки, чат и избранное доступны после входа в аккаунт."
                      actionTitle:@"Войти"
                           action:^{
        [TVLoginViewController presentFromViewController:self];
    }];
}

- (void)showLoadingStateIfNeeded {
    if (self.channels.count == 0) {
        self.collectionView.backgroundView = nil;
        [self.loadingOverlay start];
    }
}

#pragma mark - Data

- (void)refreshTapped {
    if (![TVSession shared].isLoggedIn) {
        [TVLoginViewController presentFromViewController:self];
        return;
    }
    [self loadContent];
}

- (void)pulledToRefresh {
    if (![TVSession shared].isLoggedIn) {
        [self.refreshControl endRefreshing];
        [TVLoginViewController presentFromViewController:self];
        return;
    }
    [self loadContent];
}

- (void)loadContent {
    if (self.loading || ![TVSession shared].isLoggedIn) {
        return;
    }
    self.loading = YES;
    if (self.channels.count == 0) {
        [self.loadingOverlay start];
    }
    __weak typeof(self) weakSelf = self;
    [[TVAPI shared] fetchFollowedChannelsWithCompletion:^(NSArray<TVUser *> *channels, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf.loading = NO;
        strongSelf.hasLoaded = YES;
        [strongSelf.refreshControl endRefreshing];
        [strongSelf.loadingOverlay stop];
        if (channels) {
            [strongSelf applyChannels:channels];
        } else {
            [strongSelf showError:error];
        }
    }];
}

- (void)applyChannels:(NSArray<TVUser *> *)channels {
    self.channels = channels ?: @[];
    NSMutableArray<TVUser *> *live = [NSMutableArray array];
    NSMutableArray<TVUser *> *offline = [NSMutableArray array];
    for (TVUser *user in self.channels) {
        if (user.isLive) {
            [live addObject:user];
        } else {
            [offline addObject:user];
        }
    }
    self.liveChannels = live;
    self.offlineChannels = offline;
    [self.collectionView reloadData];

    if (self.channels.count == 0) {
        __weak typeof(self) weakSelf = self;
        [self showEmptyStateWithTitle:@"Пока нет подписок"
                             subtitle:@"Найдите каналы во вкладке «Поиск» и подпишитесь на них на Twitch."
                          actionTitle:@"Найти каналы"
                               action:^{
            __strong typeof(self) strongSelf = weakSelf;
            strongSelf.tabBarController.selectedIndex = 1;
        }];
    } else {
        self.collectionView.backgroundView = nil;
    }
}

- (void)showError:(NSError *)error {
    NSString *message = error.localizedDescription ?: @"Не удалось загрузить подписки.";
    if (self.channels.count > 0) {
        TVShowAlert(self, @"Ошибка", message);
        return;
    }
    __weak typeof(self) weakSelf = self;
    [self showEmptyStateWithTitle:@"Не удалось загрузить"
                         subtitle:message
                      actionTitle:@"Повторить"
                           action:^{
        __strong typeof(self) strongSelf = weakSelf;
        [strongSelf loadContent];
    }];
}

- (void)showEmptyStateWithTitle:(NSString *)title
                       subtitle:(nullable NSString *)subtitle
                    actionTitle:(nullable NSString *)actionTitle
                         action:(void (^ _Nullable)(void))action {
    TVEmptyStateView *empty = [[TVEmptyStateView alloc] initWithIcon:TVIconHeart
                                                              title:title
                                                           subtitle:subtitle
                                                        actionTitle:actionTitle];
    empty.actionBlock = action;
    self.collectionView.backgroundView = empty;
}

#pragma mark - UICollectionView

- (BOOL)sectionIsLive:(NSInteger)section {
    if (self.liveChannels.count > 0) {
        return section == 0;
    }
    return NO;
}

- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)collectionView {
    return (self.liveChannels.count > 0 ? 1 : 0) + (self.offlineChannels.count > 0 ? 1 : 0);
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return [self sectionIsLive:section] ? (NSInteger)self.liveChannels.count : (NSInteger)self.offlineChannels.count;
}

- (TVUser *)userAtIndexPath:(NSIndexPath *)indexPath {
    if ([self sectionIsLive:indexPath.section]) {
        return self.liveChannels[(NSUInteger)indexPath.item];
    }
    return self.offlineChannels[(NSUInteger)indexPath.item];
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView
                  cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    TVUser *user = [self userAtIndexPath:indexPath];
    TVStreamGridCell *cell =
        [collectionView dequeueReusableCellWithReuseIdentifier:TVFollowingCellIdentifier forIndexPath:indexPath];
    [cell configureWithUser:user];
    __weak typeof(self) weakSelf = self;
    cell.onFavoriteTapped = ^{
        __strong typeof(self) strongSelf = weakSelf;
        [[TVSession shared] toggleFavorite:user.login];
        [strongSelf.collectionView reloadData];
    };
    return cell;
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView
           viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)indexPath {
    TVFollowingSectionHeader *header =
        [collectionView dequeueReusableSupplementaryViewOfKind:kind
                                           withReuseIdentifier:TVFollowingHeaderIdentifier
                                                  forIndexPath:indexPath];
    if ([self sectionIsLive:indexPath.section]) {
        header.titleLabel.text = [NSString stringWithFormat:@"В ЭФИРЕ · %ld", (long)self.liveChannels.count];
    } else {
        header.titleLabel.text = [NSString stringWithFormat:@"НЕ В ЭФИРЕ · %ld", (long)self.offlineChannels.count];
    }
    return header;
}

- (CGSize)collectionView:(UICollectionView *)collectionView
                             layout:(UICollectionViewLayout *)collectionViewLayout
    referenceSizeForHeaderInSection:(NSInteger)section {
    return CGSizeMake(CGRectGetWidth(collectionView.bounds), 42.0);
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    TVUser *user = [self userAtIndexPath:indexPath];
    if (user.login.length == 0) {
        return;
    }
    TVChannelViewController *channel = [[TVChannelViewController alloc] initWithLogin:user.login];
    [self.navigationController pushViewController:channel animated:YES];
}

@end
