//
//  IGTextInjector.m
//  IGFarm
//

#import "IGTextInjector.h"

static __weak UIResponder *gCapturedFirstResponder = nil;

@interface UIResponder (IGVaultFirstResponderLookup)
- (void)igv_captureFirstResponder:(nullable id)sender;
@end

@implementation UIResponder (IGVaultFirstResponderLookup)
- (void)igv_captureFirstResponder:(nullable id)sender {
    (void)sender;
    gCapturedFirstResponder = self;
}
@end

@implementation IGTextInjector

+ (nullable UIResponder *)findFirstResponderInView:(UIView *)view {
    if (!view) return nil;
    if (view.isFirstResponder) return view;
    for (UIView *sub in view.subviews) {
        UIResponder *found = [self findFirstResponderInView:sub];
        if (found) return found;
    }
    return nil;
}

+ (nullable UIResponder *)findHostFirstResponderExcludingWindow:(nullable UIWindow *)excludedWindow {
    // 1. Direct UIKit responder-chain query (works even for hidden proxy inputs in Bloks/React)
    gCapturedFirstResponder = nil;
    [[UIApplication sharedApplication] sendAction:@selector(igv_captureFirstResponder:)
                                               to:nil
                                             from:nil
                                         forEvent:nil];
    UIResponder *direct = gCapturedFirstResponder;
    gCapturedFirstResponder = nil;
    if (direct) {
        if ([direct isKindOfClass:[UIView class]]) {
            UIWindow *win = ((UIView *)direct).window;
            if (win && win != excludedWindow) {
                return direct;
            }
        } else {
            return direct;
        }
    }

    // 2. Fallback recursive scan across all host windows
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w == excludedWindow || w.hidden) continue;
            [windows addObject:w];
        }
    }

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

    // Always write to clipboard as guaranteed backup
    [UIPasteboard generalPasteboard].string = text;

    UIResponder *responder = [self findHostFirstResponderExcludingWindow:excludedWindow];
    if (!responder) {
        return YES;
    }

    BOOL injected = NO;

    if ([responder isKindOfClass:[UITextField class]]) {
        UITextField *tf = (UITextField *)responder;
        NSString *before = tf.text ?: @"";
        NSRange targetRange = replaceSingleLine ? NSMakeRange(0, before.length) : NSMakeRange(before.length, 0);
        if (!replaceSingleLine && tf.selectedTextRange) {
            NSInteger loc = [tf offsetFromPosition:tf.beginningOfDocument toPosition:tf.selectedTextRange.start];
            NSInteger len = [tf offsetFromPosition:tf.selectedTextRange.start toPosition:tf.selectedTextRange.end];
            if (loc >= 0 && len >= 0 && (NSUInteger)(loc + len) <= before.length) {
                targetRange = NSMakeRange((NSUInteger)loc, (NSUInteger)len);
            }
        }

        // Notify Bloks / IGKit controlled-input delegate first so "Log in" / "Confirm" buttons enable
        BOOL shouldApply = YES;
        if ([tf.delegate respondsToSelector:@selector(textField:shouldChangeCharactersInRange:replacementString:)]) {
            shouldApply = [tf.delegate textField:tf shouldChangeCharactersInRange:targetRange replacementString:text];
        }

        NSString * expected = [before stringByReplacingCharactersInRange:targetRange withString:text];
        if (shouldApply || ![tf.text isEqualToString:expected]) {
            UITextPosition *startPos = [tf positionFromPosition:tf.beginningOfDocument offset:(NSInteger)targetRange.location];
            UITextPosition *endPos = startPos ? [tf positionFromPosition:startPos offset:(NSInteger)targetRange.length] : nil;
            UITextRange *uRange = (startPos && endPos) ? [tf textRangeFromPosition:startPos toPosition:endPos] : nil;
            if (uRange) {
                [tf replaceRange:uRange withText:text];
            } else {
                tf.text = expected;
            }
        }
        [tf sendActionsForControlEvents:UIControlEventEditingChanged];
        [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidChangeNotification object:tf];
        injected = YES;
    } else if ([responder isKindOfClass:[UITextView class]]) {
        UITextView *tv = (UITextView *)responder;
        NSString *before = tv.text ?: @"";
        NSRange selRange = tv.selectedRange;
        if (selRange.location == NSNotFound || selRange.location + selRange.length > before.length) {
            selRange = NSMakeRange(before.length, 0);
        }

        BOOL shouldApply = YES;
        if ([tv.delegate respondsToSelector:@selector(textView:shouldChangeTextInRange:replacementText:)]) {
            shouldApply = [tv.delegate textView:tv shouldChangeTextInRange:selRange replacementText:text];
        }

        NSString *expected = [before stringByReplacingCharactersInRange:selRange withString:text];
        if (shouldApply || ![tv.text isEqualToString:expected]) {
            UITextPosition *startPos = [tv positionFromPosition:tv.beginningOfDocument offset:(NSInteger)selRange.location];
            UITextPosition *endPos = startPos ? [tv positionFromPosition:startPos offset:(NSInteger)selRange.length] : nil;
            UITextRange *uRange = (startPos && endPos) ? [tv textRangeFromPosition:startPos toPosition:endPos] : nil;
            if (uRange) {
                [tv replaceRange:uRange withText:text];
            } else {
                [tv insertText:text];
            }
        }
        if ([tv.delegate respondsToSelector:@selector(textViewDidChange:)]) {
            [tv.delegate textViewDidChange:tv];
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:UITextViewTextDidChangeNotification object:tv];
        injected = YES;
    } else if ([responder conformsToProtocol:@protocol(UIKeyInput)]) {
        if (replaceSingleLine) {
            for (int i = 0; i < 64; i++) {
                if (![(id<UIKeyInput>)responder hasText]) break;
                [(id<UIKeyInput>)responder deleteBackward];
            }
        }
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
