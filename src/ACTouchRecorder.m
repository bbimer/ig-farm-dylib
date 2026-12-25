//
//  ACTouchRecorder.m
//  SimpleAutoClicker
//

#import "ACTouchRecorder.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>

static volatile BOOL gACRecorderActive = NO;

@interface ACRecordedTouchState : NSObject
@property (nonatomic, assign) CGPoint startPoint;
@property (nonatomic, assign) CGPoint lastPoint;
@property (nonatomic, assign) CFTimeInterval beganTime;
@property (nonatomic, assign) CGFloat maxDistanceFromStart;
@end

@implementation ACRecordedTouchState
@end

@interface ACTouchRecorder ()

@property (nonatomic, assign, readwrite) BOOL isRecording;
@property (nonatomic, assign) CGSize canvasSize;
@property (nonatomic, strong) NSMutableArray<ACActionItem *> *recordedItems;
@property (nonatomic, strong) NSMapTable<UITouch *, ACRecordedTouchState *> *inFlightTouches;
@property (nonatomic, assign) CFTimeInterval lastCompletedTouchTime;

- (void)handleObservedUIEvent:(UIEvent *)event;

@end

@implementation UIApplication (ACRecorderSwizzle)

- (void)ac_swizzled_sendEvent:(UIEvent *)event {
    if (gACRecorderActive && event && event.type == UIEventTypeTouches) {
        [[ACTouchRecorder sharedRecorder] handleObservedUIEvent:event];
    }
    // Always forward to original sendEvent: so the host app behaves 100% normally
    [self ac_swizzled_sendEvent:event];
}

@end

@implementation ACTouchRecorder

+ (instancetype)sharedRecorder {
    static ACTouchRecorder *recorder = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        recorder = [[ACTouchRecorder alloc] init];
    });
    return recorder;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _recordedItems = [NSMutableArray array];
        _inFlightTouches = [NSMapTable weakToStrongObjectsMapTable];
    }
    return self;
}

- (void)installSendEventSwizzleIfNeeded {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = [UIApplication class];
        SEL origSel = @selector(sendEvent:);
        SEL swizSel = @selector(ac_swizzled_sendEvent:);
        Method origMethod = class_getInstanceMethod(cls, origSel);
        Method swizMethod = class_getInstanceMethod(cls, swizSel);
        if (origMethod && swizMethod) {
            method_exchangeImplementations(origMethod, swizMethod);
        }
    });
}

- (NSInteger)recordedCount {
    return (NSInteger)self.recordedItems.count;
}

- (void)startRecordingInCanvasSize:(CGSize)canvasSize {
    [self installSendEventSwizzleIfNeeded];

    self.canvasSize = (canvasSize.width > 1.0 && canvasSize.height > 1.0)
        ? canvasSize : [UIScreen mainScreen].bounds.size;
    [self.recordedItems removeAllObjects];
    [self.inFlightTouches removeAllObjects];
    self.lastCompletedTouchTime = 0.0;

    self.isRecording = YES;
    gACRecorderActive = YES;
}

- (NSArray<ACActionItem *> *)stopRecording {
    gACRecorderActive = NO;
    self.isRecording = NO;
    [self.inFlightTouches removeAllObjects];

    // Give the last recorded step a reasonable turnaround pause before looping
    if (self.recordedItems.count > 0) {
        ACActionItem *last = self.recordedItems.lastObject;
        if (last.postDelay <= 0.0) {
            NSTimeInterval tailGap = 0.45;
            if (self.lastCompletedTouchTime > 0.0) {
                NSTimeInterval elapsed = CACurrentMediaTime() - self.lastCompletedTouchTime;
                if (elapsed >= 0.10 && elapsed <= 3.0) {
                    tailGap = elapsed;
                }
            }
            last.postDelay = tailGap;
        }
    }

    NSArray<ACActionItem *> *result = [self.recordedItems copy];
    [self.recordedItems removeAllObjects];
    return result;
}

- (void)cancelRecording {
    gACRecorderActive = NO;
    self.isRecording = NO;
    [self.inFlightTouches removeAllObjects];
    [self.recordedItems removeAllObjects];
}

- (CGPoint)canvasPointForTouch:(UITouch *)touch {
    UIWindow *win = touch.window;
    if (!win) return [touch locationInView:nil];

    CGPoint ptInWin = [touch locationInView:win];
    if (self.ignoredOverlayWindow) {
        return [win convertPoint:ptInWin toWindow:self.ignoredOverlayWindow];
    }
    return [win convertPoint:ptInWin toWindow:nil];
}

- (void)handleObservedUIEvent:(UIEvent *)event {
    if (!self.isRecording) return;

    CGSize currentSize = self.ignoredOverlayWindow && self.ignoredOverlayWindow.bounds.size.width > 1.0
        ? self.ignoredOverlayWindow.bounds.size
        : self.canvasSize;
    if (currentSize.width <= 1.0 || currentSize.height <= 1.0) {
        currentSize = [UIScreen mainScreen].bounds.size;
    }

    CFTimeInterval now = CACurrentMediaTime();

    for (UITouch *touch in event.allTouches) {
        // Ignore any touch interacting with our own floating control bar / overlay
        if (self.ignoredOverlayWindow && touch.window == self.ignoredOverlayWindow) {
            continue;
        }

        switch (touch.phase) {
            case UITouchPhaseBegan: {
                CGPoint pt = [self canvasPointForTouch:touch];

                // Assign actual elapsed pause since previous recorded step as its postDelay
                if (self.recordedItems.count > 0 && self.lastCompletedTouchTime > 0.0) {
                    ACActionItem *prev = self.recordedItems.lastObject;
                    if (prev.postDelay <= 0.0) {
                        NSTimeInterval gap = now - self.lastCompletedTouchTime;
                        prev.postDelay = MAX(0.03, MIN(10.0, gap));
                    }
                }

                ACRecordedTouchState *state = [[ACRecordedTouchState alloc] init];
                state.startPoint = pt;
                state.lastPoint = pt;
                state.beganTime = now;
                state.maxDistanceFromStart = 0.0;
                [self.inFlightTouches setObject:state forKey:touch];
                break;
            }

            case UITouchPhaseMoved: {
                ACRecordedTouchState *state = [self.inFlightTouches objectForKey:touch];
                if (!state) break;
                CGPoint pt = [self canvasPointForTouch:touch];
                state.lastPoint = pt;
                CGFloat dist = hypot(pt.x - state.startPoint.x, pt.y - state.startPoint.y);
                if (dist > state.maxDistanceFromStart) {
                    state.maxDistanceFromStart = dist;
                }
                break;
            }

            case UITouchPhaseEnded: {
                ACRecordedTouchState *state = [self.inFlightTouches objectForKey:touch];
                if (!state) break;
                [self.inFlightTouches removeObjectForKey:touch];

                CGPoint endPt = [self canvasPointForTouch:touch];
                CGFloat endDist = hypot(endPt.x - state.startPoint.x, endPt.y - state.startPoint.y);
                CGFloat totalDist = MAX(endDist, state.maxDistanceFromStart);
                NSTimeInterval dur = now - state.beganTime;

                ACActionItem *item = nil;
                if (totalDist >= 14.0) {
                    item = [ACActionItem swipeActionFromPoint:state.startPoint toPoint:endPt inSize:currentSize];
                    item.duration = MAX(0.10, MIN(3.0, dur));
                } else {
                    item = [ACActionItem tapActionAtPoint:state.startPoint inSize:currentSize];
                    item.duration = MAX(0.025, MIN(1.5, dur));
                }
                item.isEnabled = YES;
                item.postDelay = 0.0; // Filled when next touch starts (or on stopRecording)
                item.repeatCount = 1;

                [self.recordedItems addObject:item];
                self.lastCompletedTouchTime = now;

                if (self.onStepRecorded) {
                    self.onStepRecorded((NSInteger)self.recordedItems.count, item);
                }
                break;
            }

            case UITouchPhaseCancelled: {
                [self.inFlightTouches removeObjectForKey:touch];
                break;
            }

            default:
                break;
        }
    }
}

@end
