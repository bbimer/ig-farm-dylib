//
//  ACAutoClickerController.h
//  SimpleAutoClicker
//
//  Top-level coordinator connecting ACOverlayWindow, draggable markers,
//  floating control bar, settings/preset panel, and ACTouchEngine.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ACAutoClickerController : NSObject

+ (instancetype)sharedController;

// Safe to call multiple times; attaches overlay once an active window/scene exists.
- (void)installOverlayIfNeeded;

@end

NS_ASSUME_NONNULL_END
