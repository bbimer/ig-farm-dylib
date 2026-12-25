//
//  ACTouchEngine.m
//  SimpleAutoClicker
//

#import "ACTouchEngine.h"
#import "UITouch-KIFAdditions.h"
#import "UIEvent+KIFAdditions.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <stdlib.h>

@interface UITouch (ACPrivateInit)
- (id)initAtPoint:(CGPoint)point inWindow:(UIWindow *)window;
- (void)setTapCount:(NSUInteger)tapCount;
@end

@interface UIApplication (ACPrivateTouchesEvent)
- (UIEvent *)_touchesEvent;
@end

@interface ACTouchEngine ()

@property (nonatomic, assign, readwrite) BOOL isRunning;
@property (nonatomic, assign, readwrite) NSInteger completedCycles;
@property (nonatomic, assign) NSUInteger runToken;
@property (nonatomic, assign) CFTimeInterval startTimestamp;
@property (nonatomic, strong, nullable) ACPreset *runningPreset;
@property (nonatomic, strong) NSMutableSet<UITouch *> *activeTouches;
@property (nonatomic, assign) CFTimeInterval lastTapTimestamp;
@property (nonatomic, assign) CGPoint lastTapCanvasPoint;
@property (nonatomic, assign) NSUInteger consecutiveTapCount;

@end

@implementation ACTouchEngine

+ (instancetype)sharedEngine {
    static ACTouchEngine *engine = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        engine = [[ACTouchEngine alloc] init];
    });
    return engine;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _activeTouches = [NSMutableSet set];
    }
    return self;
}

#pragma mark - Randomization Helpers

// Returns uniform random double in [0.0, 1.0].
static inline double ACRandomUnit(void) {
    return (double)arc4random_uniform(1000001) / 1000000.0;
}

+ (CGPoint)jitteredPoint:(CGPoint)point radius:(CGFloat)radius inBounds:(CGRect)bounds {
    if (radius <= 0.05) {
        return point;
    }
    // Polar sampling with sqrt(u) biases gently toward center while staying inside circle
    double angle = ACRandomUnit() * (2.0 * M_PI);
    double r = radius * sqrt(ACRandomUnit());
    CGFloat nx = point.x + (CGFloat)(cos(angle) * r);
    CGFloat ny = point.y + (CGFloat)(sin(angle) * r);

    CGFloat margin = 1.0;
    if (bounds.size.width > 4.0 && bounds.size.height > 4.0) {
        nx = MAX(bounds.origin.x + margin, MIN(nx, CGRectGetMaxX(bounds) - margin));
        ny = MAX(bounds.origin.y + margin, MIN(ny, CGRectGetMaxY(bounds) - margin));
    }
    return CGPointMake(nx, ny);
}

+ (NSTimeInterval)jitteredInterval:(NSTimeInterval)base jitterPercent:(CGFloat)percent minimum:(NSTimeInterval)minVal {
    if (base < minVal) base = minVal;
    if (percent <= 0.001) return base;
    double clampedPct = MIN(0.8, MAX(0.0, (double)percent));
    double factor = 1.0 + ((ACRandomUnit() * 2.0 - 1.0) * clampedPct);
    return MAX(minVal, base * factor);
}

#pragma mark - Target Window Resolution

- (nullable UIWindow *)targetWindowForPoint:(CGPoint)point {
    UIWindowScene *activeScene = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateForegroundActive) {
            activeScene = ws;
            break;
        }
        if (!activeScene) {
            activeScene = ws;
        }
    }

    NSArray<UIWindow *> *windows = activeScene ? activeScene.windows : @[];
    UIWindow *fallbackKeyWindow = nil;
    UIWindow *fallbackVisibleWindow = nil;

    // Inspect frontmost windows first so alerts/sheets/popups receive taps properly
    for (UIWindow *window in [windows reverseObjectEnumerator]) {
        if (window == self.excludedOverlayWindow) continue;
        if (window.hidden || window.alpha < 0.01) continue;
        if (!window.userInteractionEnabled) continue;

        if (!fallbackVisibleWindow) {
            fallbackVisibleWindow = window;
        }
        if (window.isKeyWindow && !fallbackKeyWindow) {
            fallbackKeyWindow = window;
        }

        CGPoint converted = [window convertPoint:point fromWindow:nil];
        if ([window hitTest:converted withEvent:nil] != nil) {
            return window;
        }
    }

    return fallbackKeyWindow ?: fallbackVisibleWindow;
}

- (CGSize)currentCanvasSize {
    if (self.excludedOverlayWindow && self.excludedOverlayWindow.bounds.size.width > 1.0) {
        return self.excludedOverlayWindow.bounds.size;
    }
    UIWindow *win = [self targetWindowForPoint:CGPointZero];
    if (win && win.bounds.size.width > 1.0) {
        return win.bounds.size;
    }
    return [UIScreen mainScreen].bounds.size;
}

#pragma mark - Low-Level Touch Dispatch

- (void)dispatchEventWithTouches:(NSArray<UITouch *> *)touches {
    if (touches.count == 0) return;
    UIApplication *app = [UIApplication sharedApplication];
    if (![app respondsToSelector:@selector(_touchesEvent)]) return;

    UIEvent *event = [app _touchesEvent];
    if (!event) return;

    [event _clearTouches];
    [event kif_setEventWithTouches:touches];
    for (UITouch *touch in touches) {
        [event _addTouch:touch forDelayedDelivery:NO];
    }
    [app sendEvent:event];
}

- (void)cancelAllActiveTouches {
    if (self.activeTouches.count == 0) return;
    NSArray<UITouch *> *pending = [self.activeTouches allObjects];
    [self.activeTouches removeAllObjects];

    for (UITouch *touch in pending) {
        [touch setPhaseAndUpdateTimestamp:UITouchPhaseCancelled];
    }
    [self dispatchEventWithTouches:pending];
}

- (void)performSingleTapAtPoint:(CGPoint)rawPoint
                   holdDuration:(NSTimeInterval)holdDuration
                          token:(NSUInteger)token
                     completion:(dispatch_block_t)completion {
    if (!self.isRunning || token != self.runToken) {
        return;
    }

    CGSize canvasSize = [self currentCanvasSize];
    CGRect canvasBounds = CGRectMake(0, 0, canvasSize.width, canvasSize.height);
    CGPoint pt = [ACTouchEngine jitteredPoint:rawPoint
                                       radius:self.runningPreset.positionJitterRadius
                                     inBounds:canvasBounds];

    UIWindow *targetWindow = [self targetWindowForPoint:pt];
    if (!targetWindow) {
        if (completion) completion();
        return;
    }

    CGPoint winPoint = [targetWindow convertPoint:pt fromWindow:nil];
    UITouch *touch = [[UITouch alloc] initAtPoint:winPoint inWindow:targetWindow];
    if (!touch) {
        if (completion) completion();
        return;
    }

    // Track rapid multi-tap so Instagram Reels double-tap likes register reliably
    CFTimeInterval nowTs = CACurrentMediaTime();
    CGFloat tapDist = hypot(pt.x - self.lastTapCanvasPoint.x, pt.y - self.lastTapCanvasPoint.y);
    if (self.lastTapTimestamp > 0.0 && (nowTs - self.lastTapTimestamp) <= 0.35 && tapDist <= 45.0) {
        self.consecutiveTapCount += 1;
    } else {
        self.consecutiveTapCount = 1;
    }
    self.lastTapTimestamp = nowTs;
    self.lastTapCanvasPoint = pt;
    if (self.consecutiveTapCount > 1 && [touch respondsToSelector:@selector(setTapCount:)]) {
        [touch setTapCount:self.consecutiveTapCount];
    }

    [self.activeTouches addObject:touch];
    [self dispatchEventWithTouches:@[touch]];
    if (touch.phase == UITouchPhaseBegan || touch.phase == UITouchPhaseMoved) {
        [touch setPhaseAndUpdateTimestamp:UITouchPhaseStationary];
    }

    if (self.runningPreset.showClickRipple && self.onVisualTouch) {
        self.onVisualTouch(pt, NO);
    }

    // Add natural ±20% micro-variation to finger press hold time
    NSTimeInterval actualHold = [ACTouchEngine jitteredInterval:MAX(0.02, holdDuration)
                                                  jitterPercent:0.20
                                                        minimum:0.015];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(actualHold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        // Always finish the touch cleanly if still tracked
        if ([strongSelf.activeTouches containsObject:touch]) {
            [touch setLocationInWindow:winPoint];
            [touch setPhaseAndUpdateTimestamp:UITouchPhaseEnded];
            [strongSelf dispatchEventWithTouches:@[touch]];
            [strongSelf.activeTouches removeObject:touch];
        }

        if (strongSelf.isRunning && token == strongSelf.runToken && completion) {
            completion();
        }
    });
}

- (void)performSimultaneousTapsAtPoints:(NSArray<NSValue *> *)pointValues
                           holdDuration:(NSTimeInterval)holdDuration
                                  token:(NSUInteger)token
                             completion:(dispatch_block_t)completion {
    if (!self.isRunning || token != self.runToken) return;
    if (pointValues.count == 0) {
        if (completion) completion();
        return;
    }

    CGSize canvasSize = [self currentCanvasSize];
    CGRect canvasBounds = CGRectMake(0, 0, canvasSize.width, canvasSize.height);

    NSMutableArray<UITouch *> *touches = [NSMutableArray arrayWithCapacity:pointValues.count];
    NSMutableArray<NSValue *> *winPoints = [NSMutableArray arrayWithCapacity:pointValues.count];

    for (NSValue *val in pointValues) {
        CGPoint rawPt = [val CGPointValue];
        CGPoint pt = [ACTouchEngine jitteredPoint:rawPt
                                           radius:self.runningPreset.positionJitterRadius
                                         inBounds:canvasBounds];
        UIWindow *targetWindow = [self targetWindowForPoint:pt];
        if (!targetWindow) continue;

        CGPoint winPt = [targetWindow convertPoint:pt fromWindow:nil];
        UITouch *touch = [[UITouch alloc] initAtPoint:winPt inWindow:targetWindow];
        if (!touch) continue;

        [touches addObject:touch];
        [winPoints addObject:[NSValue valueWithCGPoint:winPt]];
        [self.activeTouches addObject:touch];

        if (self.runningPreset.showClickRipple && self.onVisualTouch) {
            self.onVisualTouch(pt, NO);
        }
    }

    if (touches.count == 0) {
        if (completion) completion();
        return;
    }

    [self dispatchEventWithTouches:touches];
    for (UITouch *t in touches) {
        if (t.phase == UITouchPhaseBegan || t.phase == UITouchPhaseMoved) {
            [t setPhaseAndUpdateTimestamp:UITouchPhaseStationary];
        }
    }

    NSTimeInterval actualHold = [ACTouchEngine jitteredInterval:MAX(0.02, holdDuration)
                                                  jitterPercent:0.20
                                                        minimum:0.015];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(actualHold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        NSMutableArray<UITouch *> *ending = [NSMutableArray arrayWithCapacity:touches.count];
        for (NSUInteger i = 0; i < touches.count; i++) {
            UITouch *t = touches[i];
            if ([strongSelf.activeTouches containsObject:t]) {
                [t setLocationInWindow:[winPoints[i] CGPointValue]];
                [t setPhaseAndUpdateTimestamp:UITouchPhaseEnded];
                [ending addObject:t];
                [strongSelf.activeTouches removeObject:t];
            }
        }
        if (ending.count > 0) {
            [strongSelf dispatchEventWithTouches:ending];
        }

        if (strongSelf.isRunning && token == strongSelf.runToken && completion) {
            completion();
        }
    });
}

- (void)performSwipeFromPoint:(CGPoint)rawStart
                      toPoint:(CGPoint)rawEnd
                     duration:(NSTimeInterval)duration
                        token:(NSUInteger)token
                   completion:(dispatch_block_t)completion {
    if (!self.isRunning || token != self.runToken) return;

    CGSize canvasSize = [self currentCanvasSize];
    CGRect canvasBounds = CGRectMake(0, 0, canvasSize.width, canvasSize.height);

    CGPoint startPt = [ACTouchEngine jitteredPoint:rawStart
                                            radius:self.runningPreset.positionJitterRadius
                                          inBounds:canvasBounds];
    CGPoint endPt = [ACTouchEngine jitteredPoint:rawEnd
                                          radius:self.runningPreset.positionJitterRadius
                                        inBounds:canvasBounds];

    UIWindow *targetWindow = [self targetWindowForPoint:startPt];
    if (!targetWindow) {
        if (completion) completion();
        return;
    }

    CGPoint winStart = [targetWindow convertPoint:startPt fromWindow:nil];
    CGPoint winEnd = [targetWindow convertPoint:endPt fromWindow:nil];

    // Quadratic Bézier control point with subtle perpendicular arc for human-like swipe
    CGFloat dx = winEnd.x - winStart.x;
    CGFloat dy = winEnd.y - winStart.y;
    CGFloat dist = hypot(dx, dy);
    CGPoint midPt = CGPointMake((winStart.x + winEnd.x) * 0.5, (winStart.y + winEnd.y) * 0.5);
    if (dist > 10.0) {
        CGFloat maxArc = MIN(16.0, dist * 0.08);
        CGFloat arcOffset = (CGFloat)((ACRandomUnit() * 2.0 - 1.0) * maxArc);
        CGFloat nx = -dy / dist;
        CGFloat ny = dx / dist;
        midPt.x += nx * arcOffset;
        midPt.y += ny * arcOffset;
    }

    UITouch *touch = [[UITouch alloc] initAtPoint:winStart inWindow:targetWindow];
    if (!touch) {
        if (completion) completion();
        return;
    }

    [self.activeTouches addObject:touch];
    [self dispatchEventWithTouches:@[touch]];
    if (touch.phase == UITouchPhaseBegan) {
        [touch setPhaseAndUpdateTimestamp:UITouchPhaseStationary];
    }

    if (self.runningPreset.showClickRipple && self.onVisualTouch) {
        self.onVisualTouch(startPt, YES);
    }

    NSTimeInterval actualDuration = [ACTouchEngine jitteredInterval:MAX(0.10, duration)
                                                      jitterPercent:self.runningPreset.timeJitterPercent * 0.5
                                                            minimum:0.08];
    NSInteger steps = (NSInteger)llround(actualDuration * 60.0);
    if (steps < 8) steps = 8;
    if (steps > 90) steps = 90;
    NSTimeInterval stepDelay = actualDuration / (double)steps;

    [self stepSwipeTouch:touch
            targetWindow:targetWindow
                  startP:winStart
                controlP:midPt
                    endP:winEnd
             currentStep:1
              totalSteps:steps
               stepDelay:stepDelay
                   token:token
              completion:completion];
}

- (void)stepSwipeTouch:(UITouch *)touch
          targetWindow:(UIWindow *)targetWindow
                startP:(CGPoint)p0
              controlP:(CGPoint)p1
                  endP:(CGPoint)p2
           currentStep:(NSInteger)step
            totalSteps:(NSInteger)totalSteps
             stepDelay:(NSTimeInterval)stepDelay
                 token:(NSUInteger)token
            completion:(dispatch_block_t)completion {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(stepDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (!strongSelf.isRunning || token != strongSelf.runToken || ![strongSelf.activeTouches containsObject:touch]) {
            return;
        }

        double t = (double)step / (double)totalSteps;
        // Ease-in-out quadratic curve
        double eased = (t < 0.5) ? (2.0 * t * t) : (1.0 - pow(-2.0 * t + 2.0, 2.0) / 2.0);
        double inv = 1.0 - eased;

        // Quadratic Bézier interpolation B(u) = (1-u)^2 P0 + 2(1-u)u P1 + u^2 P2
        CGFloat x = (CGFloat)(inv * inv * p0.x + 2.0 * inv * eased * p1.x + eased * eased * p2.x);
        CGFloat y = (CGFloat)(inv * inv * p0.y + 2.0 * inv * eased * p1.y + eased * eased * p2.y);
        CGPoint currentWinPt = CGPointMake(x, y);

        if (step < totalSteps) {
            [touch setLocationInWindow:currentWinPt];
            [touch setPhaseAndUpdateTimestamp:UITouchPhaseMoved];
            [strongSelf dispatchEventWithTouches:@[touch]];
            [touch setPhaseAndUpdateTimestamp:UITouchPhaseStationary];

            [strongSelf stepSwipeTouch:touch
                          targetWindow:targetWindow
                                startP:p0
                              controlP:p1
                                  endP:p2
                           currentStep:step + 1
                            totalSteps:totalSteps
                             stepDelay:stepDelay
                                 token:token
                            completion:completion];
        } else {
            [touch setLocationInWindow:p2];
            [touch setPhaseAndUpdateTimestamp:UITouchPhaseEnded];
            [strongSelf dispatchEventWithTouches:@[touch]];
            [strongSelf.activeTouches removeObject:touch];

            if (strongSelf.runningPreset.showClickRipple && strongSelf.onVisualTouch) {
                CGPoint endCanvasPt = [targetWindow convertPoint:p2 toWindow:nil];
                strongSelf.onVisualTouch(endCanvasPt, YES);
            }

            if (strongSelf.isRunning && token == strongSelf.runToken && completion) {
                completion();
            }
        }
    });
}

#pragma mark - Execution Scheduler

- (BOOL)startWithPreset:(ACPreset *)preset errorReason:(NSString **)errorReason {
    if (self.isRunning) {
        [self stop];
    }

    NSArray<ACActionItem *> *enabledActions = [self enabledActionsFromPreset:preset];
    if (enabledActions.count == 0) {
        if (errorReason) {
            *errorReason = @"Добавьте хотя бы одно активное действие";
        }
        return NO;
    }

    self.runningPreset = preset;
    self.isRunning = YES;
    self.completedCycles = 0;
    self.startTimestamp = CACurrentMediaTime();
    self.lastTapTimestamp = 0.0;
    self.consecutiveTapCount = 0;
    self.runToken += 1;
    NSUInteger token = self.runToken;

    [self notifyStateChangedWithStopReason:nil];
    [self runNextCycleWithToken:token];
    return YES;
}

- (void)stop {
    [self stopWithReason:nil];
}

- (void)stopWithReason:(nullable NSString *)reason {
    if (!self.isRunning && self.activeTouches.count == 0) return;

    self.isRunning = NO;
    self.runToken += 1;
    [self cancelAllActiveTouches];
    [self notifyStateChangedWithStopReason:reason];
}

- (void)notifyStateChangedWithStopReason:(nullable NSString *)stopReason {
    if (self.onStateChanged) {
        NSTimeInterval elapsed = self.startTimestamp > 0 ? (CACurrentMediaTime() - self.startTimestamp) : 0.0;
        self.onStateChanged(self.isRunning, self.completedCycles, elapsed, stopReason);
    }
}

- (NSArray<ACActionItem *> *)enabledActionsFromPreset:(ACPreset *)preset {
    NSMutableArray<ACActionItem *> *result = [NSMutableArray array];
    for (ACActionItem *item in preset.actions) {
        if (item.isEnabled) {
            [result addObject:item];
        }
    }
    return result;
}

- (BOOL)shouldStopForLimits {
    if (!self.runningPreset) return YES;

    if (self.runningPreset.maxCycles > 0 && self.completedCycles >= self.runningPreset.maxCycles) {
        [self stopWithReason:[NSString stringWithFormat:@"Готово: %ld циклов", (long)self.runningPreset.maxCycles]];
        return YES;
    }

    if (self.runningPreset.maxDurationSeconds > 0.0) {
        NSTimeInterval elapsed = CACurrentMediaTime() - self.startTimestamp;
        if (elapsed >= self.runningPreset.maxDurationSeconds) {
            [self stopWithReason:[NSString stringWithFormat:@"Автостоп: %.0f сек", self.runningPreset.maxDurationSeconds]];
            return YES;
        }
    }
    return NO;
}

- (void)runNextCycleWithToken:(NSUInteger)token {
    if (!self.isRunning || token != self.runToken) return;
    if ([self shouldStopForLimits]) return;

    NSArray<ACActionItem *> *enabled = [self enabledActionsFromPreset:self.runningPreset];
    if (enabled.count == 0) {
        [self stopWithReason:@"Нет активных действий"];
        return;
    }

    if (self.runningPreset.executionMode == ACExecutionModeSimultaneous) {
        [self runSimultaneousCycleWithActions:enabled token:token];
    } else {
        // Flatten repeatCount into ordered execution queue for this cycle
        NSMutableArray<ACActionItem *> *queue = [NSMutableArray array];
        for (ACActionItem *item in enabled) {
            NSInteger repeat = MAX(1, item.repeatCount);
            for (NSInteger r = 0; r < repeat; r++) {
                [queue addObject:item];
            }
        }
        [self runSequentialQueue:queue atIndex:0 token:token];
    }
}

- (void)runSequentialQueue:(NSArray<ACActionItem *> *)queue
                   atIndex:(NSUInteger)index
                     token:(NSUInteger)token {
    if (!self.isRunning || token != self.runToken) return;
    if ([self shouldStopForLimits]) return;

    if (index >= queue.count) {
        self.completedCycles += 1;
        [self notifyStateChangedWithStopReason:nil];
        [self runNextCycleWithToken:token];
        return;
    }

    ACActionItem *item = queue[index];
    CGSize canvasSize = [self currentCanvasSize];

    NSTimeInterval baseDelay = (item.postDelay > 0.0) ? item.postDelay : self.runningPreset.globalInterval;
    NSTimeInterval nextDelay = [ACTouchEngine jitteredInterval:baseDelay
                                                 jitterPercent:self.runningPreset.timeJitterPercent
                                                       minimum:0.02];

    __weak typeof(self) weakSelf = self;
    dispatch_block_t proceed = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isRunning || token != strongSelf.runToken) return;

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(nextDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [strongSelf runSequentialQueue:queue atIndex:index + 1 token:token];
        });
    };

    if (item.type == ACActionTypeSwipe) {
        CGPoint startPt = [item startPointInSize:canvasSize];
        CGPoint endPt = [item endPointInSize:canvasSize];
        [self performSwipeFromPoint:startPt toPoint:endPt duration:item.duration token:token completion:proceed];
    } else {
        CGPoint tapPt = [item startPointInSize:canvasSize];
        [self performSingleTapAtPoint:tapPt holdDuration:item.duration token:token completion:proceed];
    }
}

- (void)runSimultaneousCycleWithActions:(NSArray<ACActionItem *> *)actions token:(NSUInteger)token {
    if (!self.isRunning || token != self.runToken) return;

    CGSize canvasSize = [self currentCanvasSize];
    NSMutableArray<NSValue *> *tapPoints = [NSMutableArray array];
    NSMutableArray<ACActionItem *> *swipeActions = [NSMutableArray array];
    NSTimeInterval maxHold = 0.035;

    for (ACActionItem *item in actions) {
        if (item.type == ACActionTypeSwipe) {
            [swipeActions addObject:item];
        } else {
            [tapPoints addObject:[NSValue valueWithCGPoint:[item startPointInSize:canvasSize]]];
            if (item.duration > maxHold) maxHold = item.duration;
        }
    }

    NSTimeInterval cycleDelay = [ACTouchEngine jitteredInterval:self.runningPreset.globalInterval
                                                  jitterPercent:self.runningPreset.timeJitterPercent
                                                        minimum:0.02];

    __weak typeof(self) weakSelf = self;
    dispatch_block_t finishCycle = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isRunning || token != strongSelf.runToken) return;
        strongSelf.completedCycles += 1;
        [strongSelf notifyStateChangedWithStopReason:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(cycleDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [strongSelf runNextCycleWithToken:token];
        });
    };

    dispatch_block_t runSwipesThenFinish = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isRunning || token != strongSelf.runToken) return;
        if (swipeActions.count == 0) {
            finishCycle();
        } else {
            [strongSelf runSwipeList:swipeActions index:0 token:token completion:finishCycle];
        }
    };

    if (tapPoints.count > 0) {
        [self performSimultaneousTapsAtPoints:tapPoints holdDuration:maxHold token:token completion:runSwipesThenFinish];
    } else {
        runSwipesThenFinish();
    }
}

- (void)runSwipeList:(NSArray<ACActionItem *> *)swipes
               index:(NSUInteger)idx
               token:(NSUInteger)token
          completion:(dispatch_block_t)completion {
    if (!self.isRunning || token != self.runToken) return;
    if (idx >= swipes.count) {
        if (completion) completion();
        return;
    }

    ACActionItem *item = swipes[idx];
    CGSize canvasSize = [self currentCanvasSize];
    CGPoint startPt = [item startPointInSize:canvasSize];
    CGPoint endPt = [item endPointInSize:canvasSize];

    __weak typeof(self) weakSelf = self;
    [self performSwipeFromPoint:startPt toPoint:endPt duration:item.duration token:token completion:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isRunning || token != strongSelf.runToken) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [strongSelf runSwipeList:swipes index:idx + 1 token:token completion:completion];
        });
    }];
}

@end
