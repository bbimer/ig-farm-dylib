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
+ (NSString *)shortStatusSummary;

@end

NS_ASSUME_NONNULL_END
