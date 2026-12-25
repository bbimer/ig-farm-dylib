//
//  ACCompat.m
//  SimpleAutoClicker
//
//  Provides __isPlatformVersionAtLeast when cross-compiling on Linux without
//  Apple's libclang_rt.ios.a (used by @available(iOS 18.0, *) in UITouch-KIFAdditions.m).
//

#import <Foundation/Foundation.h>
#include <stdint.h>

int32_t __isPlatformVersionAtLeast(uint32_t Platform, uint32_t Major, uint32_t Minor, uint32_t Subminor) {
    (void)Platform;
    NSOperatingSystemVersion target = {
        .majorVersion = (NSInteger)Major,
        .minorVersion = (NSInteger)Minor,
        .patchVersion = (NSInteger)Subminor,
    };
    return [[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:target] ? 1 : 0;
}
