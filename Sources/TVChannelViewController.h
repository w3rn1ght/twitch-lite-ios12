#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class TVVideo;

@interface TVChannelViewController : UIViewController

- (instancetype)initWithLogin:(NSString *)login;
// Plays a recorded broadcast inside the app. The same player UI is used, but
// the timeline shows elapsed time and total duration instead of distance to
// the live edge.
- (instancetype)initWithLogin:(NSString *)login video:(TVVideo *)video;

@end

NS_ASSUME_NONNULL_END
