#import "TVStreamGridCell.h"
#import <math.h>
#import "TVTheme.h"
#import "TVIcons.h"
#import "TVModels.h"
#import "TVCommonViews.h"
#import "TVImageLoader.h"
#import "TVSession.h"

@interface TVStreamGridCell ()

@property (nonatomic, strong) TVRemoteImageView *thumbnailView;
@property (nonatomic, strong) TVLiveBadgeView *liveBadge;
@property (nonatomic, strong) TVAvatarView *avatarView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UIButton *starButton;
@property (nonatomic, copy, readwrite) NSString *login;

@end

@implementation TVStreamGridCell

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

        _login = @"";
    }
    return self;
}

- (void)configureWithStream:(TVStream *)stream {
    TVUser *broadcaster = stream.broadcaster;
    self.login = broadcaster.login ?: @"";
    NSString *name = broadcaster.displayName.length ? broadcaster.displayName : broadcaster.login;
    self.nameLabel.text = name;
    [self.avatarView setURLString:broadcaster.avatarURL displayName:name];
    self.thumbnailView.alpha = 1.0;
    self.thumbnailView.urlString = TVThumbnailURL(stream.previewURL);
    self.liveBadge.hidden = NO;
    self.titleLabel.text = stream.title.length ? stream.title : @"Без названия";
    self.metaLabel.text = [NSString stringWithFormat:@"%@ · %@ зрителей",
                           stream.gameName.length ? stream.gameName : @"Стрим",
                           TVFormatViewers(stream.viewers)];
    [self refreshFavoriteState];
}

- (void)configureWithUser:(TVUser *)user {
    // The follows payload attaches the stream to the user but does not always
    // include stream.broadcaster, so the channel identity must come from the
    // user itself. Relying on stream.broadcaster left some rows with a "?" and
    // no nickname.
    self.login = user.login ?: @"";
    NSString *name = user.displayName.length ? user.displayName : user.login;
    self.nameLabel.text = name;
    [self.avatarView setURLString:user.avatarURL displayName:name];

    TVStream *stream = user.stream;
    if (stream) {
        self.thumbnailView.alpha = 1.0;
        self.thumbnailView.urlString = TVThumbnailURL(stream.previewURL);
        self.liveBadge.hidden = NO;
        self.titleLabel.text = stream.title.length ? stream.title : @"Без названия";
        self.metaLabel.text = [NSString stringWithFormat:@"%@ · %@ зрителей",
                               stream.gameName.length ? stream.gameName : @"Стрим",
                               TVFormatViewers(stream.viewers)];
    } else {
        self.thumbnailView.alpha = 0.45;
        self.thumbnailView.urlString = nil;
        self.liveBadge.hidden = YES;
        self.titleLabel.text = @"Канал не в эфире";
        self.metaLabel.text = @"Офлайн";
    }
    [self refreshFavoriteState];
}

- (void)refreshFavoriteState {
    BOOL favorite = [[TVSession shared] isFavorite:self.login];
    UIImage *image = [TVIcons icon:(favorite ? TVIconStarFilled : TVIconStar)
                             size:20.0
                            color:(favorite ? TVColorPurpleBright() : TVColorMuted())
                           weight:1.8];
    [self.starButton setImage:image forState:UIControlStateNormal];
    self.starButton.accessibilityLabel = favorite ? @"Убрать из избранного" : @"Добавить в избранное";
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
