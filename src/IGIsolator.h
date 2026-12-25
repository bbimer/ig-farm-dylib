//
//  IGIsolator.h
//  IGFarm / IGIsolator
//
//  Complete per-clone session & identity isolation for sideloaded Instagram clones:
//  - Keychain isolation (per-install partition or automatic namespace prefix fallback)
//  - App Group container isolation inside app's private sandbox
//  - NSUserDefaults suite isolation
//  - Unique persistent IDFV per clone
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface IGIsolator : NSObject

+ (void)installIfNeeded;

+ (BOOL)isActive;
+ (NSString *)installId;
+ (NSString *)bundleId;
+ (BOOL)isBundleIdSpoofed;
+ (NSString *)keychainModeLabel;
+ (NSString *)isolatedAccessGroup;
+ (NSString *)isolatedIDFVString;
+ (NSUInteger)patchedKeychainSlots;
+ (NSString *)shortStatusSummary;

@end

NS_ASSUME_NONNULL_END
