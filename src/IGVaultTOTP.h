//
//  IGVaultTOTP.h
//  IGFarm
//
//  Offline RFC 6238 TOTP (HMAC-SHA1) generator and Spintax text resolver.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface IGVaultTOTP : NSObject

// Generates a 6-digit RFC 6238 TOTP code from a Base32 secret (spaces/dashes allowed).
// clockOffset = server_time - local_time (pass 0 if unknown).
+ (nullable NSString *)generateCodeForSecret:(NSString *)base32Secret
                                 clockOffset:(NSTimeInterval)clockOffset
                            secondsRemaining:(nullable NSInteger *)outRemaining;

// Formats "482910" as "482 910" for visual display.
+ (NSString *)formatCodeWithSpace:(NSString *)code;

// Resolves Spintax expressions like "{Wait till the end|Watch closely|No way} #reels".
+ (NSString *)resolveSpintax:(NSString *)input;
+ (BOOL)containsSpintax:(NSString *)input;

@end

NS_ASSUME_NONNULL_END
