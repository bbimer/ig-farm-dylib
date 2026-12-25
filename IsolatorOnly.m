//
//  IsolatorOnly.m
//  IGIsolator (Standalone headless clone isolator, zero UI)
//

#import <Foundation/Foundation.h>
#import "src/IGIsolator.h"

__attribute__((constructor(101)))
static void IGIsolatorStandaloneConstructor(void) {
    @autoreleasepool {
        [IGIsolator installIfNeeded];
    }
}
