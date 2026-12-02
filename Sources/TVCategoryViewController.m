#import "TVCategoryViewController.h"
#import <math.h>
#import "TVTheme.h"
#import "TVIcons.h"
#import "TVAPI.h"
#import "TVSession.h"
#import "TVCommonViews.h"
#import "TVImageLoader.h"
#import "TVChannelViewController.h"
#import "TVUserProfileViewController.h"

static NSString *const TVCategoryCellIdentifier = @"stream-grid";
static NSString *const TVCategoryHeaderIdentifier = @"category-header";

#pragma mark - Grid cell

@interface TVCategoryGridCell : UICollectionViewCell

@property (nonatomic, strong) TVRemoteImageView *thumbnailView;
@property (nonatomic, strong) TVLiveBadgeView *liveBadge;
@property (nonatomic, strong) TVAvatarView *avatarView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UIButton *starButton;
@property (nonatomic, copy, nullable) void (^onFavoriteTapped)(void);
@property (nonatomic, copy) NSString *login;

- (void)configureWithStream:(TVStream *)stream;

@end

@implementation TVCategoryGridCell

+ (CGFloat)heightForWidth:(CGFloat)width {
    return floor(width * 9.0 / 16.0) + 96.0;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.contentView.backgroundColor = [UIColor clearColor];
        self.backgroundColor = [UIColor clearColor];

        _thumbnailView = [[TVRemoteImageView alloc] initWithFrame:CGRectZero];
        _thumbnailView.layer.cornerRadius = 10.0;
        _thumbnailView.clipsToBounds = YES;
        [self.contentView addSubview:_thumbnailView];

        _liveBadge = [[TVLiveBadgeView alloc] initWithText:@"В ЭФИРЕ"];
        [_thumbnailView addSubview:_liveBadge];

        _avatarView = [[TVAvatarView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_avatarView];

        _nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _nameLabel.textColor = TVColorText();
        _nameLabel.font = TVFont(13.0, UIFontWeightSemibold);
        _nameLabel.numberOfLines = 1;
        [self.contentView addSubview:_nameLabel];

        _starButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _starButton.tintColor = TVColorMuted();
        [_starButton addTarget:self action:@selector(starTapped) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_starButton];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.textColor = TVColorMuted();
        _titleLabel.font = TVFont(12.0, UIFontWeightRegular);
        _titleLabel.numberOfLines = 2;
        [self.contentView addSubview:_titleLabel];

        _metaLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _metaLabel.textColor = TVColorMuted();
        _metaLabel.font = TVFont(11.0, UIFontWeightRegular);
        _metaLabel.numberOfLines = 1;
        [self.contentView addSubview:_metaLabel];
    }
    return self;
}

- (void)configureWithStream:(TVStream *)stream {
    TVUser *broadcaster = stream.broadcaster;
    self.login = broadcaster.login;
    NSString *name = broadcaster.displayName.length ? broadcaster.displayName : broadcaster.login;
    self.nameLabel.text = name;
    [self.avatarView setURLString:broadcaster.avatarURL displayName:name];
    self.thumbnailView.urlString = TVThumbnailURL(stream.previewURL);
    self.titleLabel.text = stream.title.length ? stream.title : @"Без названия";
    self.metaLabel.text = [NSString stringWithFormat:@"%@ · %@ зрителей",
                           stream.gameName.length ? stream.gameName : @"Стрим",
                           TVFormatViewers(stream.viewers)];
    [self refreshFavoriteState];
}

- (void)refreshFavoriteState {
    BOOL favorite = [[TVSession shared] isFavorite:self.login];
    UIImage *image = [TVIcons icon:(favorite ? TVIconStarFilled : TVIconStar)
                             size:20.0
                            color:(favorite ? TVColorPurpleBright() : TVColorMuted())
                           weight:1.8];
    [self.starButton setImage:image forState:UIControlStateNormal];
}

- (void)starTapped {
    TVHapticLight();
    if (self.onFavoriteTapped) {
        self.onFavoriteTapped();
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.contentView.bounds);
    CGFloat thumbHeight = floor(width * 9.0 / 16.0);

    self.thumbnailView.frame = CGRectMake(0.0, 0.0, width, thumbHeight);

    CGSize badgeSize = self.liveBadge.intrinsicContentSize;
    self.liveBadge.frame = CGRectMake(8.0, 8.0, badgeSize.width, badgeSize.height);

    CGFloat avatarSize = 26.0;
    self.avatarView.frame = CGRectMake(0.0, thumbHeight + 9.0, avatarSize, avatarSize);

    CGFloat starSize = 28.0;
    self.starButton.frame = CGRectMake(width - starSize, thumbHeight + 6.0, starSize, starSize);

    self.nameLabel.frame = CGRectMake(avatarSize + 8.0, thumbHeight + 9.0,
                                      MAX(0.0, width - avatarSize - 8.0 - starSize), 20.0);
    self.titleLabel.frame = CGRectMake(0.0, thumbHeight + 40.0, width, 32.0);
    self.metaLabel.frame = CGRectMake(0.0, thumbHeight + 74.0, width, 15.0);
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.thumbnailView.urlString = nil;
    [self.avatarView setURLString:nil displayName:nil];
    self.nameLabel.text = nil;
    self.titleLabel.text = nil;
    self.metaLabel.text = nil;
    self.onFavoriteTapped = nil;
}

@end

#pragma mark - Header

@interface TVCategoryHeaderView : UICollectionReusableView
@property (nonatomic, strong) TVRemoteImageView *artView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@end

@implementation TVCategoryHeaderView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = TVColorBackground();

        _artView = [[TVRemoteImageView alloc] initWithFrame:CGRectZero];
        _artView.layer.cornerRadius = 6.0;
        _artView.clipsToBounds = YES;
        [self addSubview:_artView];

        _nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _nameLabel.textColor = TVColorText();
        _nameLabel.font = TVFont(21.0, UIFontWeightBold);
        _nameLabel.numberOfLines = 2;
        [self addSubview:_nameLabel];

        _metaLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _metaLabel.textColor = TVColorMuted();
        _metaLabel.font = TVFont(13.0, UIFontWeightRegular);
        _metaLabel.numberOfLines = 2;
        [self addSubview:_metaLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    self.artView.frame = CGRectMake(16.0, 12.0, 64.0, 86.0);
    self.nameLabel.frame = CGRectMake(92.0, 18.0, MAX(0.0, width - 108.0), 50.0);
    self.metaLabel.frame = CGRectMake(92.0, 72.0, MAX(0.0, width - 108.0), 34.0);
}

@end

#pragma mark - Controller

@interface TVCategoryViewController () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>

@property (nonatomic, strong) TVGame *game;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UICollectionViewFlowLayout *layout;
@property (nonatomic, strong) TVLoadingOverlay *loadingOverlay;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) NSArray<TVStream *> *streams;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL hasLoaded;

@end

@implementation TVCategoryViewController

- (instancetype)initWithGame:(TVGame *)game {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _game = game;
        _streams = @[];
        self.title = game.displayName.length ? game.displayName : (game.name.length ? game.name : @"Категория");
        self.hidesBottomBarWhenPushed = YES;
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
                                             selector:@selector(favoritesChanged:)
                                                 name:TVFavoritesDidChangeNotification
                                               object:nil];

    [self loadStreams];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!self.hasLoaded && !self.loading) {
        [self loadStreams];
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
    self.layout.headerReferenceSize = CGSizeMake(CGRectGetWidth(self.view.bounds), 112.0);

    self.collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:self.layout];
    self.collectionView.translatesAutoresizingMaskIntoConstraints = NO;
    self.collectionView.backgroundColor = TVColorBackground();
    self.collectionView.alwaysBounceVertical = YES;
    self.collectionView.dataSource = self;
    self.collectionView.delegate = self;
    self.collectionView.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [self.collectionView registerClass:[TVCategoryGridCell class] forCellWithReuseIdentifier:TVCategoryCellIdentifier];
    [self.collectionView registerClass:[TVCategoryHeaderView class]
            forSupplementaryViewOfKind:UICollectionElementKindSectionHeader
                   withReuseIdentifier:TVCategoryHeaderIdentifier];
    [self.view addSubview:self.collectionView];

    self.refreshControl = [[UIRefreshControl alloc] init];
    self.refreshControl.tintColor = TVColorMuted();
    [self.refreshControl addTarget:self action:@selector(refreshTapped) forControlEvents:UIControlEventValueChanged];
    [self.collectionView addSubview:self.refreshControl];

    self.loadingOverlay = [[TVLoadingOverlay alloc] initWithFrame:CGRectZero];
    self.loadingOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingOverlay.textLabel.text = @"Загружаем стримы…";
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
    CGFloat itemHeight = [TVCategoryGridCell heightForWidth:itemWidth];
    CGSize newSize = CGSizeMake(itemWidth, itemHeight);
    if (CGSizeEqualToSize(self.layout.itemSize, newSize)) {
        return;
    }
    self.layout.itemSize = newSize;
    self.layout.headerReferenceSize = CGSizeMake(width, 112.0);
    [self.layout invalidateLayout];
}

#pragma mark - Data

- (void)refreshTapped {
    [self loadStreams];
}

- (void)loadStreams {
    if (self.loading) {
        return;
    }
    if (self.game.gameID.length == 0 && self.game.name.length == 0) {
        [self showEmptyStateWithTitle:@"Категория недоступна"
                             subtitle:@"Не удалось определить категорию."
                          actionTitle:nil
                               action:nil];
        return;
    }
    self.loading = YES;
    if (self.streams.count == 0) {
        [self.loadingOverlay start];
    }
    __weak typeof(self) weakSelf = self;
    [[TVAPI shared] fetchGameStreamsWithName:self.game.name gameID:self.game.gameID completion:^(NSArray<TVStream *> *streams, NSError *error) {
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf.loading = NO;
        strongSelf.hasLoaded = YES;
        [strongSelf.refreshControl endRefreshing];
        [strongSelf.loadingOverlay stop];
        if (streams) {
            [strongSelf applyStreams:streams];
        } else {
            [strongSelf showError:error];
        }
    }];
}

- (void)applyStreams:(NSArray<TVStream *> *)streams {
    self.streams = streams ?: @[];
    [self.collectionView reloadData];

    if (self.streams.count == 0) {
        __weak typeof(self) weakSelf = self;
        [self showEmptyStateWithTitle:@"В этой категории пусто"
                             subtitle:@"Сейчас никто не стримит в этой категории."
                          actionTitle:@"Обновить"
                               action:^{
            __strong typeof(self) strongSelf = weakSelf;
            [strongSelf loadStreams];
        }];
    } else {
        self.collectionView.backgroundView = nil;
    }
}

- (void)showError:(NSError *)error {
    if (self.streams.count > 0) {
        TVShowAlert(self, @"Ошибка", error.localizedDescription ?: @"Не удалось загрузить стримы.");
        return;
    }
    __weak typeof(self) weakSelf = self;
    [self showEmptyStateWithTitle:@"Не удалось загрузить"
                         subtitle:error.localizedDescription ?: @"Проверьте подключение к интернету."
                      actionTitle:@"Повторить"
                           action:^{
        __strong typeof(self) strongSelf = weakSelf;
        [strongSelf loadStreams];
    }];
}

- (void)showEmptyStateWithTitle:(NSString *)title
                       subtitle:(nullable NSString *)subtitle
                    actionTitle:(nullable NSString *)actionTitle
                         action:(void (^ _Nullable)(void))action {
    TVEmptyStateView *empty = [[TVEmptyStateView alloc] initWithIcon:TVIconGrid
                                                              title:title
                                                           subtitle:subtitle
                                                        actionTitle:actionTitle];
    empty.actionBlock = action;
    self.collectionView.backgroundView = empty;
}

- (void)favoritesChanged:(NSNotification *)notification {
    [self.collectionView reloadData];
}

#pragma mark - UICollectionView

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return (NSInteger)self.streams.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView
                  cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    TVStream *stream = self.streams[(NSUInteger)indexPath.item];
    TVCategoryGridCell *cell =
        [collectionView dequeueReusableCellWithReuseIdentifier:TVCategoryCellIdentifier forIndexPath:indexPath];
    [cell configureWithStream:stream];
    __weak typeof(self) weakSelf = self;
    cell.onFavoriteTapped = ^{
        __strong typeof(self) strongSelf = weakSelf;
        [[TVSession shared] toggleFavorite:stream.broadcaster.login];
        [strongSelf.collectionView reloadData];
    };
    return cell;
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView
           viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)indexPath {
    TVCategoryHeaderView *header =
        [collectionView dequeueReusableSupplementaryViewOfKind:kind
                                           withReuseIdentifier:TVCategoryHeaderIdentifier
                                                  forIndexPath:indexPath];
    header.artView.urlString = self.game.boxArtURL;
    header.nameLabel.text = self.game.displayName.length ? self.game.displayName : self.game.name;

    if (self.streams.count > 0) {
        NSInteger totalViewers = 0;
        for (TVStream *stream in self.streams) {
            totalViewers += stream.viewers;
        }
        header.metaLabel.text = [NSString stringWithFormat:@"%ld стримов · %@ зрителей",
                                 (long)self.streams.count, TVFormatViewers(totalViewers)];
    } else if (self.loading) {
        header.metaLabel.text = @"Загружаем стримы…";
    } else {
        header.metaLabel.text = @"Сейчас нет активных стримов";
    }
    return header;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    TVStream *stream = self.streams[(NSUInteger)indexPath.item];
    NSString *login = stream.broadcaster.login;
    if (login.length == 0) {
        return;
    }
    TVChannelViewController *channel = [[TVChannelViewController alloc] initWithLogin:login];
    [self.navigationController pushViewController:channel animated:YES];
}

@end
