//
//  ZSFakeTouch.m
//  zstest
//
//  Created by WFstark on 2017/8/29.
//  Copyright © 2017年 stark. All rights reserved.
//

#import "ZSFakeTouch.h"
#import "UITouch-KIFAdditions.h"
#import "UIApplication-KIFAdditions.h"
#import "UIEvent+KIFAdditions.h"

@interface UITouch (KIFPrivate)
- (id)initAtPoint:(CGPoint)point inWindow:(UIWindow *)window;
@end

@interface UIApplication (KIFPrivate)
- (UIEvent *)_touchesEvent;
@end

static UITouch *zsTouch;

@implementation ZSFakeTouch

+ (void)beginTouchWithPoint:(CGPoint)point {
    UIWindow *targetWindow = [[UIApplication sharedApplication] windowSceneKeyWindow];
    if (!targetWindow) {
        targetWindow = [[[UIApplication sharedApplication] windowsWithKeyWindow] firstObject];
    }
    
    zsTouch = [[UITouch alloc] initAtPoint:point inWindow:targetWindow];
    
    UIEvent *event = [self eventWithTouches:@[zsTouch]];
    
    [[UIApplication sharedApplication] kif_sendEvent:event];
    
    if ((zsTouch.phase == UITouchPhaseBegan) || (zsTouch.phase == UITouchPhaseMoved)) {
        [zsTouch setPhaseAndUpdateTimestamp:UITouchPhaseStationary];
    }
}

+ (void)endTouchWithPoint:(CGPoint)point {
    [zsTouch setLocationInWindow:point];
    [zsTouch setPhaseAndUpdateTimestamp:UITouchPhaseEnded];
    UIEvent *event = [self eventWithTouches:@[zsTouch]];
    [[UIApplication sharedApplication] kif_sendEvent:event];
}

+ (void)moveTouchWithPoint:(CGPoint)point {
    [zsTouch setLocationInWindow:point];
    [zsTouch setPhaseAndUpdateTimestamp:UITouchPhaseMoved];
    UIEvent *event = [self eventWithTouches:@[zsTouch]];
    [[UIApplication sharedApplication] kif_sendEvent:event];
    [zsTouch setPhaseAndUpdateTimestamp:UITouchPhaseStationary];
}

+ (UIWindow *)lastWindow {
    NSArray *windows = [[UIApplication sharedApplication] windowsWithKeyWindow];
    for (UIWindow *window in [windows reverseObjectEnumerator]) {
        if ([window isKindOfClass:[UIWindow class]] &&
            CGRectEqualToRect(window.bounds, [UIScreen mainScreen].bounds)) {
            return window;
        }
    }
    return [[UIApplication sharedApplication] windowSceneKeyWindow];
}

+ (UIEvent *)eventWithTouches:(NSArray *)touches {
    UIEvent *event = [[UIApplication sharedApplication] _touchesEvent];
    [event _clearTouches];
    [event kif_setEventWithTouches:touches];
    
    for (UITouch *aTouch in touches) {
        [event _addTouch:aTouch forDelayedDelivery:NO];
    }
    return event;
}

@end