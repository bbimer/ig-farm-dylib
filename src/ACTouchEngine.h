//
//  ACTouchEngine.h
//  SimpleAutoClicker
//
//  Multi-touch, smooth Bézier swipe, and anti-detection jitter engine
//  built on top of ZSFakeTouch / KIF private UITouch & UIEvent categories.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "ACModels.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^ACStateChangedBlock)(BOOL isRunning, NSInteger completedCycles, NSTimeInterval elapsedSeconds, NSString * _Nullable stopReason);
typedef void (^ACVisualTouchBlock)(CGPoint point, BOOL isSwipe);

@interface ACTouchEngine : NSObject

@property (nonatomic, weak, nullable) UIWindow *excludedOverlayWindow;
@property (nonatomic, assign, readonly) BOOL isRunning;
@property (nonatomic, assign, readonly) NSInteger completedCycles;
@property (nonatomic, copy, nullable) ACStateChangedBlock onStateChanged;
@property (nonatomic, copy, nullable) ACVisualTouchBlock onVisualTouch;

+ (instancetype)sharedEngine;

// Start running the given preset on the host application's active window.
- (BOOL)startWithPreset:(ACPreset *)preset errorReason:(NSString * _Nullable * _Nullable)errorReason;

// Immediately stop and cleanly cancel any in-flight touches.
- (void)stopWithReason:(nullable NSString *)reason;
- (void)stop;

// Randomization utilities exposed for testing & reuse.
+ (CGPoint)jitteredPoint:(CGPoint)point radius:(CGFloat)radius inBounds:(CGRect)bounds;
+ (NSTimeInterval)jitteredInterval:(NSTimeInterval)base jitterPercent:(CGFloat)percent minimum:(NSTimeInterval)minVal;

@end

NS_ASSUME_NONNULL_END
