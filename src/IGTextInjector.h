//
//  IGTextInjector.h
//  IGFarm
//
//  Smart 1-tap text insertion into the host app's active UITextField / UITextView / UIKeyInput,
//  with guaranteed UIPasteboard clipboard fallback.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface IGTextInjector : NSObject

// Copies `text` to clipboard and, if the host app currently has a focused text input
// (outside `excludedWindow`), inserts `text` directly into that input.
// When `replaceSingleLine` is YES and the focused responder is a UITextField,
// existing text in that single-line field is replaced cleanly.
+ (BOOL)injectOrCopyText:(NSString *)text
       replaceSingleLine:(BOOL)replaceSingleLine
          excludedWindow:(nullable UIWindow *)excludedWindow
               didInject:(nullable BOOL *)outDidInject;

+ (nullable UIResponder *)findHostFirstResponderExcludingWindow:(nullable UIWindow *)excludedWindow;

@end

NS_ASSUME_NONNULL_END
