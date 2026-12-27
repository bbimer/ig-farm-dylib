//
//  IGTextInjector.m
//  IGFarm
//

#import "IGTextInjector.h"

@implementation IGTextInjector

+ (nullable UIResponder *)findFirstResponderInView:(UIView *)view {
    if (!view || view.hidden || view.alpha <= 0.01) return nil;
    if (view.isFirstResponder) return view;
    for (UIView *sub in view.subviews) {
        UIResponder *found = [self findFirstResponderInView:sub];
        if (found) return found;
    }
    return nil;
}

+ (nullable UIResponder *)findHostFirstResponderExcludingWindow:(nullable UIWindow *)excludedWindow {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w == excludedWindow || w.hidden) continue;
            [windows addObject:w];
        }
    }

    // Check key windows first, then remaining windows in reverse order (topmost first)
    for (UIWindow *w in windows) {
        if (!w.isKeyWindow) continue;
        UIResponder *r = [self findFirstResponderInView:w];
        if (r) return r;
    }
    for (UIWindow *w in [windows reverseObjectEnumerator]) {
        if (w.isKeyWindow) continue;
        UIResponder *r = [self findFirstResponderInView:w];
        if (r) return r;
    }
    return nil;
}

+ (BOOL)injectOrCopyText:(NSString *)text
       replaceSingleLine:(BOOL)replaceSingleLine
          excludedWindow:(nullable UIWindow *)excludedWindow
               didInject:(nullable BOOL *)outDidInject {
    if (outDidInject) *outDidInject = NO;
    if (text.length == 0) return NO;

    // Always place on clipboard as reliable fallback
    [UIPasteboard generalPasteboard].string = text;

    UIResponder *responder = [self findHostFirstResponderExcludingWindow:excludedWindow];
    if (!responder) {
        return YES;
    }

    BOOL injected = NO;
    if (replaceSingleLine && [responder isKindOfClass:[UITextField class]]) {
        UITextField *tf = (UITextField *)responder;
        if ([tf conformsToProtocol:@protocol(UITextInput)]) {
            UITextRange *allRange = [tf textRangeFromPosition:tf.beginningOfDocument toPosition:tf.endOfDocument];
            if (allRange) {
                [tf replaceRange:allRange withText:text];
                [tf sendActionsForControlEvents:UIControlEventEditingChanged];
                injected = YES;
            }
        }
        if (!injected) {
            tf.text = text;
            [tf sendActionsForControlEvents:UIControlEventEditingChanged];
            injected = YES;
        }
    } else if ([responder conformsToProtocol:@protocol(UIKeyInput)]) {
        [(id<UIKeyInput>)responder insertText:text];
        if ([responder isKindOfClass:[UIControl class]]) {
            [(UIControl *)responder sendActionsForControlEvents:UIControlEventEditingChanged];
        }
        injected = YES;
    }

    if (outDidInject) *outDidInject = injected;
    return YES;
}

@end
