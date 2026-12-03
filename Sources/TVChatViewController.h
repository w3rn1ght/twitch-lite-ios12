#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVChatViewController : UIViewController

// Hides the small in-view "ЧАТ" header; used when the controller is shown in a
// navigation controller that already provides a title bar.
@property (nonatomic, assign) BOOL hidesHeader;

- (instancetype)initWithChannelLogin:(NSString *)login;

@end

NS_ASSUME_NONNULL_END
