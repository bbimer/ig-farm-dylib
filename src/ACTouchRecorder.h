//
//  ACTouchRecorder.h
//  SimpleAutoClicker
//
//  Zero-dependency real-time gesture recorder using pure Objective-C runtime
//  swizzling on -[UIApplication sendEvent:]. Passively records taps, swipes,
//  press/drag durations, and real pauses between steps for loop playback.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "ACModels.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^ACRecorderStepBlock)(NSInteger totalRecordedCount, ACActionItem *latestItem);

@interface ACTouchRecorder : NSObject

@property (nonatomic, weak, nullable) UIWindow *ignoredOverlayWindow;
@property (nonatomic, assign, readonly) BOOL isRecording;
@property (nonatomic, assign, readonly) NSInteger recordedCount;
@property (nonatomic, copy, nullable) ACRecorderStepBlock onStepRecorded;

+ (instancetype)sharedRecorder;

// Begin passively recording real user taps & swipes on the host app.
- (void)startRecordingInCanvasSize:(CGSize)canvasSize;

// Stop recording and return the recorded sequence of ACActionItem objects.
- (NSArray<ACActionItem *> *)stopRecording;

// Cancel recording and discard recorded items.
- (void)cancelRecording;

@end

NS_ASSUME_NONNULL_END
