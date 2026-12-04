#import <UIKit/UIKit.h>

@class TVStream;
@class TVUser;

NS_ASSUME_NONNULL_BEGIN

// Two-column grid cell used by category screens and the subscriptions tab.
@interface TVStreamGridCell : UICollectionViewCell

@property (nonatomic, copy, nullable) void (^onFavoriteTapped)(void);
@property (nonatomic, copy, readonly) NSString *login;

+ (CGFloat)heightForWidth:(CGFloat)width;

- (void)configureWithStream:(TVStream *)stream;
- (void)configureWithUser:(TVUser *)user;

@end

NS_ASSUME_NONNULL_END
