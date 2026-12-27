//
//  IGVaultTOTP.m
//  IGFarm
//

#import "IGVaultTOTP.h"
#import <CommonCrypto/CommonHMAC.h>
#import <math.h>
#import <stdlib.h>

@implementation IGVaultTOTP

+ (nullable NSData *)decodeBase32:(NSString *)rawSecret {
    if (rawSecret.length == 0) return nil;

    NSString *upper = [rawSecret uppercaseString];
    NSMutableData *outData = [NSMutableData dataWithCapacity:(upper.length * 5) / 8 + 1];

    uint32_t buffer = 0;
    int bitsLeft = 0;

    for (NSUInteger i = 0; i < upper.length; i++) {
        unichar c = [upper characterAtIndex:i];
        if (c == ' ' || c == '-' || c == '\t' || c == '\n' || c == '\r' || c == '=') {
            continue;
        }
        int val = -1;
        if (c >= 'A' && c <= 'Z') {
            val = (int)(c - 'A');
        } else if (c >= '2' && c <= '7') {
            val = (int)(c - '2') + 26;
        } else {
            return nil;
        }
        buffer = (buffer << 5) | (uint32_t)val;
        bitsLeft += 5;
        if (bitsLeft >= 8) {
            bitsLeft -= 8;
            uint8_t byte = (uint8_t)((buffer >> bitsLeft) & 0xFF);
            [outData appendBytes:&byte length:1];
        }
    }
    return outData.length > 0 ? outData : nil;
}

+ (nullable NSString *)generateCodeForSecret:(NSString *)base32Secret
                                 clockOffset:(NSTimeInterval)clockOffset
                            secondsRemaining:(nullable NSInteger *)outRemaining {
    NSData *keyData = [self decodeBase32:base32Secret];
    if (keyData.length == 0) return nil;

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970] + clockOffset;
    if (now < 0) now = 0;
    uint64_t counter = (uint64_t)floor(now / 30.0);
    if (outRemaining) {
        NSInteger mod = ((NSInteger)floor(now)) % 30;
        if (mod < 0) mod += 30;
        *outRemaining = 30 - mod;
    }

    uint8_t msg[8];
    uint64_t c = counter;
    for (int i = 7; i >= 0; i--) {
        msg[i] = (uint8_t)(c & 0xFF);
        c >>= 8;
    }

    uint8_t digest[CC_SHA1_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA1, keyData.bytes, keyData.length, msg, sizeof(msg), digest);

    uint8_t offset = digest[CC_SHA1_DIGEST_LENGTH - 1] & 0x0F;
    uint32_t binary = (((uint32_t)digest[offset] & 0x7F) << 24) |
                      (((uint32_t)digest[offset + 1] & 0xFF) << 16) |
                      (((uint32_t)digest[offset + 2] & 0xFF) << 8) |
                      ((uint32_t)digest[offset + 3] & 0xFF);

    uint32_t otp = binary % 1000000U;
    return [NSString stringWithFormat:@"%06u", otp];
}

+ (NSString *)formatCodeWithSpace:(NSString *)code {
    if (code.length == 6) {
        return [NSString stringWithFormat:@"%@ %@",
                [code substringToIndex:3],
                [code substringFromIndex:3]];
    }
    return code ?: @"--- ---";
}

+ (BOOL)containsSpintax:(NSString *)input {
    if (input.length < 5) return NO;
    NSRange openR = [input rangeOfString:@"{"];
    if (openR.location == NSNotFound) return NO;
    NSRange pipeR = [input rangeOfString:@"|" options:0 range:NSMakeRange(openR.location, input.length - openR.location)];
    if (pipeR.location == NSNotFound) return NO;
    NSRange closeR = [input rangeOfString:@"}" options:0 range:NSMakeRange(pipeR.location, input.length - pipeR.location)];
    return closeR.location != NSNotFound;
}

+ (NSString *)resolveSpintax:(NSString *)input {
    if (input.length == 0) return @"";
    NSMutableString *work = [input mutableCopy];

    for (int iter = 0; iter < 64; iter++) {
        NSInteger lastOpen = -1;
        NSInteger matchedClose = -1;

        for (NSUInteger i = 0; i < work.length; i++) {
            unichar ch = [work characterAtIndex:i];
            if (ch == '{') {
                lastOpen = (NSInteger)i;
            } else if (ch == '}' && lastOpen >= 0) {
                matchedClose = (NSInteger)i;
                break;
            }
        }
        if (lastOpen < 0 || matchedClose <= lastOpen) {
            break;
        }

        NSRange innerRange = NSMakeRange((NSUInteger)lastOpen + 1, (NSUInteger)(matchedClose - lastOpen - 1));
        NSString *inner = [work substringWithRange:innerRange];
        if ([inner rangeOfString:@"|"].location == NSNotFound) {
            // Not a spintax choice group; stop to avoid touching literal braces
            break;
        }

        NSArray<NSString *> *options = [inner componentsSeparatedByString:@"|"];
        NSString *picked = options.count > 0 ? options[arc4random_uniform((uint32_t)options.count)] : @"";
        NSRange fullRange = NSMakeRange((NSUInteger)lastOpen, (NSUInteger)(matchedClose - lastOpen + 1));
        [work replaceCharactersInRange:fullRange withString:picked];
    }

    return [work copy];
}

@end
