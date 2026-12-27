//
//  Tweak.x
//  IGFarm (IGIsolator + AutoClicker + IGVault Manager)
//
//  Zero-dependency injection entry point for non-jailbroken iOS 14-26.
//  Installs Keychain / AppGroup / UserDefaults / IDFV isolation BEFORE main(),
//  then mounts the collapsible Reels warm-up AutoClicker & Account/Content Vault overlay once active.
//

#import <UIKit/UIKit.h>
#import "src/IGIsolator.h"
#import "src/ACAutoClickerController.h"

static void ACScheduleOverlayInstall(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[ACAutoClickerController sharedController] installOverlayIfNeeded];
        });
    });
}

__attribute__((constructor(101)))
static void IGFarmConstructor(void) {
    @autoreleasepool {
        // 1. Isolate Keychain, App Groups, UserDefaults suites, and IDFV immediately
        [IGIsolator installIfNeeded];

        // 2. Mount AutoClicker overlay once host app activates
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

        [nc addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            (void)note;
            ACScheduleOverlayInstall();
            [[ACAutoClickerController sharedController] installOverlayIfNeeded];
        }];

        if (@available(iOS 13.0, *)) {
            [nc addObserverForName:UISceneDidActivateNotification
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
                (void)note;
                ACScheduleOverlayInstall();
                [[ACAutoClickerController sharedController] installOverlayIfNeeded];
            }];
        }
    }
}
