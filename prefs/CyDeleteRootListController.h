#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSSwitchTableCell.h>
#import <MessageUI/MessageUI.h>
#import <UIKit/UIKit.h>
#include <spawn.h>

@interface CyDeleteRootListController : PSListController <MFMailComposeViewControllerDelegate>
- (NSArray *)specifiers;
@end

@interface CyDeleteTranslationController : PSListController
@end

@interface CyDeleteUnHideController : PSListController
@end

@interface CyDeleteTools : NSObject
+ (UIImage *)iconForBundleID:(NSString *)bundleID;
+ (UIImage *)roundedIcon:(UIImage *)icon;
@end
