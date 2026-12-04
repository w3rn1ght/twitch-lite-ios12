#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVChatViewController : UIViewController

// Hides the small in-view "ЧАТ" header; used when the controller is shown in a
// navigation controller that already provides a title bar.
@property (nonatomic, assign) BOOL hidesHeader;

// YES when the chat is embedded next to the player (a child of the channel
// screen). In that case tapping a nickname must present the profile in its own
// navigation controller: pushing it onto the shared navigation bar would let
// the player's immersive mode hide the back button.
@property (nonatomic, assign) BOOL embedsInPlayer;

- (instancetype)initWithChannelLogin:(NSString *)login;

@end

NS_ASSUME_NONNULL_END
