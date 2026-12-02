#import <UIKit/UIKit.h>
#import "TVModels.h"

NS_ASSUME_NONNULL_BEGIN

// Full channel profile: banner, bio, followers, the current live stream and
// recent VODs. Can be opened from a stream cell, the channel page or chat.
@interface TVUserProfileViewController : UIViewController

- (instancetype)initWithLogin:(NSString *)login;
- (instancetype)initWithUser:(TVUser *)user;

@end

NS_ASSUME_NONNULL_END
