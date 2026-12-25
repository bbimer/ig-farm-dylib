//
//  IGIsolator.h
//  IGFarm / IGIsolator
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface IGIsolator : NSObject

+ (void)installIfNeeded;

+ (BOOL)isActive;
+ (NSString *)installId;
+ (NSString *)bundleId;
+ (NSString *)keychainModeLabel;
+ (NSString *)isolatedAccessGroup;
+ (NSString *)isolatedIDFVString;
+ (NSUInteger)patchedKeychainSlots;
+ (NSString *)secTelemetrySummary;

// Per-layer runtime toggles (saved in sandbox config.plist; apply on app restart)
+ (BOOL)isKeychainEnabled;
+ (void)setKeychainEnabled:(BOOL)enabled;

+ (BOOL)isAppGroupEnabled;
+ (void)setAppGroupEnabled:(BOOL)enabled;

+ (BOOL)isIDFVEnabled;
+ (void)setIDFVEnabled:(BOOL)enabled;

+ (BOOL)isCloudKitGuardEnabled;
+ (void)setCloudKitGuardEnabled:(BOOL)enabled;

@end

NS_ASSUME_NONNULL_END
