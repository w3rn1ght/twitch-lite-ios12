#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Login with the Twitch OAuth device flow: the screen shows a QR code and a
// short code, the user confirms the login on twitch.tv/activate, and the app
// polls until the token arrives.
@interface TVQRLoginViewController : UIViewController

+ (void)presentFromViewController:(UIViewController *)presenter;

@end

NS_ASSUME_NONNULL_END
