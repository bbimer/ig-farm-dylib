//
//  IGIsolator.m
//  IGFarm / IGIsolator
//
//  Clean per-clone isolation modeled on zxPluginsInject + IGSideloadFix + LiveContainer:
//  - Hooks ONLY SecItemAdd / SecItemCopyMatching / SecItemUpdate / SecItemDelete
//    for GenericPassword & InternetPassword (never touches SecKeyCreateWithData /
//    ephemeral crypto keys used by Instagram #PWD_INSTAGRAM Bloks password encryption!)
//  - Redirects NSFileManager App Groups into private sandbox
//  - Redirects ONLY shared "group.*" NSUserDefaults suites into private sandbox domain
//  - Blocks sideloaded CloudKit entitlement errors (CKContainer / CKEntitlements)
//  - Assigns unique persistent IDFV per clone install
//

#import "IGIsolator.h"
#import "IGRebind.h"

#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <string.h>

typedef NS_ENUM(NSInteger, IGKeychainIsoMode) {
    IGKeychainIsoModeNone = 0,
    IGKeychainIsoModePartition = 1, // Dedicated securityd group: <TeamID>.<BundleID>.iso.<InstallID>
    IGKeychainIsoModePrefix = 2,    // Fallback: namespace GenericPassword/InternetPassword service/server
};

#pragma mark - Global State

static BOOL gIsoActive = NO;
static IGKeychainIsoMode gKeychainMode = IGKeychainIsoModeNone;
static NSString *gRealBundleID = nil;
static NSString *gInstallID = nil;
static NSString *gIsolatedAccessGroup = nil;
static NSString *gNamespacePrefix = nil;
static NSString *gIsolatedGroupsRootPath = nil;
static NSUUID *gIsolatedIDFV = nil;

static OSStatus (*orig_SecItemAdd)(CFDictionaryRef attributes, CFTypeRef *result) = NULL;
static OSStatus (*orig_SecItemCopyMatching)(CFDictionaryRef query, CFTypeRef *result) = NULL;
static OSStatus (*orig_SecItemUpdate)(CFDictionaryRef query, CFDictionaryRef attributesToUpdate) = NULL;
static OSStatus (*orig_SecItemDelete)(CFDictionaryRef query) = NULL;

#pragma mark - Persistent Per-Install Identity Helpers

static NSString *ig_isolatorSupportDir(void) {
    NSString *base = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/IGIsolator"];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:base]) {
        [fm createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *url = [NSURL fileURLWithPath:base isDirectory:YES];
        [url setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    }
    return base;
}

static NSString *ig_loadOrCreateInstallID(void) {
    NSString *path = [ig_isolatorSupportDir() stringByAppendingPathComponent:@"install_id"];
    NSString *existing = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    existing = [existing stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (existing.length >= 8 && existing.length <= 24) {
        return existing;
    }

    uint8_t bytes[6];
    arc4random_buf(bytes, sizeof(bytes));
    NSMutableString *hex = [NSMutableString stringWithCapacity:12];
    for (size_t i = 0; i < sizeof(bytes); i++) {
        [hex appendFormat:@"%02x", bytes[i]];
    }
    [hex writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return [hex copy];
}

static NSUUID *ig_loadOrCreateIDFV(void) {
    NSString *path = [ig_isolatorSupportDir() stringByAppendingPathComponent:@"idfv"];
    NSString *existing = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    existing = [existing stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (existing.length > 0) {
        NSUUID *parsed = [[NSUUID alloc] initWithUUIDString:existing];
        if (parsed) return parsed;
    }

    NSUUID *fresh = [NSUUID UUID];
    [fresh.UUIDString writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return fresh;
}

static NSString *ig_sanitizePathComponent(NSString *raw) {
    if (raw.length == 0) return @"default";
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
                               @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"];
    NSMutableString *out = [NSMutableString stringWithCapacity:raw.length];
    for (NSUInteger i = 0; i < raw.length; i++) {
        unichar c = [raw characterAtIndex:i];
        if ([allowed characterIsMember:c]) {
            [out appendFormat:@"%C", c];
        } else {
            [out appendString:@"_"];
        }
    }
    return out.length > 0 ? out : @"default";
}

#pragma mark - Image Filter

static BOOL ig_isAppleSystemImage(const char *imagePath) {
    if (!imagePath) return YES;
    if (strncmp(imagePath, "/System/", 8) == 0) return YES;
    if (strncmp(imagePath, "/usr/lib/", 9) == 0) return YES;
    if (strncmp(imagePath, "/Developer/", 11) == 0) return YES;
    return NO;
}

static bool ig_rebindFilter(const struct mach_header_64 *header, const char *imagePath) {
    (void)header;
    return !ig_isAppleSystemImage(imagePath);
}

#pragma mark - Keychain Query Isolation Helpers (Password Items Only)

// Only isolate GenericPassword & InternetPassword (session tokens, account lists, cookies).
// Never mutate kSecClassKey / Certificate / Identity so RSA/EC/SecureEnclave password
// encryption (#PWD_INSTAGRAM) and TLS/attestation keys work 100% natively.
static BOOL ig_shouldIsolateSecDict(NSDictionary *dict) {
    id secClass = dict[(__bridge id)kSecClass];
    if (!secClass) {
        // Persistent-ref delete/update without kSecClass: only touch if kSecAttrAccessGroup was passed
        return dict[(__bridge id)kSecAttrAccessGroup] != nil;
    }
    if ([secClass isEqual:(__bridge id)kSecClassGenericPassword] ||
        [secClass isEqual:(__bridge id)kSecClassInternetPassword]) {
        return YES;
    }
    return NO;
}

static NSString *ig_prefixString(NSString *val) {
    if (!gNamespacePrefix || !val) return val;
    if ([val hasPrefix:gNamespacePrefix]) return val;
    return [gNamespacePrefix stringByAppendingString:val];
}

static NSString *ig_stripPrefixString(NSString *val) {
    if (!gNamespacePrefix || !val) return val;
    if ([val hasPrefix:gNamespacePrefix]) {
        return [val substringFromIndex:gNamespacePrefix.length];
    }
    return val;
}

static NSMutableDictionary *ig_rewriteSecDict(CFDictionaryRef original, BOOL isAddOperation, BOOL isUpdateAttributes) {
    if (!original) return nil;
    NSDictionary *src = (__bridge NSDictionary *)original;
    if (!ig_shouldIsolateSecDict(src)) {
        return nil;
    }

    NSMutableDictionary *copy = [src mutableCopy];

    // 1. Access group rewrite
    if (gIsolatedAccessGroup.length > 0) {
        if (!isUpdateAttributes || copy[(__bridge id)kSecAttrAccessGroup] != nil) {
            copy[(__bridge id)kSecAttrAccessGroup] = gIsolatedAccessGroup;
        }
    }

    // 2. Fallback prefix namespacing (only when cert disallows per-install partition group)
    if (gKeychainMode == IGKeychainIsoModePrefix && gNamespacePrefix.length > 0) {
        id secClass = copy[(__bridge id)kSecClass];
        BOOL isGeneric = [secClass isEqual:(__bridge id)kSecClassGenericPassword];
        BOOL isInternet = [secClass isEqual:(__bridge id)kSecClassInternetPassword];

        if (isGeneric) {
            id svc = copy[(__bridge id)kSecAttrService];
            if ([svc isKindOfClass:[NSString class]]) {
                copy[(__bridge id)kSecAttrService] = ig_prefixString((NSString *)svc);
            } else if (isAddOperation) {
                copy[(__bridge id)kSecAttrService] = [gNamespacePrefix stringByAppendingString:@"__default__"];
            }
        } else if (isInternet) {
            id srv = copy[(__bridge id)kSecAttrServer];
            if ([srv isKindOfClass:[NSString class]]) {
                copy[(__bridge id)kSecAttrServer] = ig_prefixString((NSString *)srv);
            } else if (isAddOperation) {
                copy[(__bridge id)kSecAttrServer] = [gNamespacePrefix stringByAppendingString:@"__default__"];
            }
        }
    }

    return copy;
}

static BOOL ig_dictBelongsToClonePrefix(NSDictionary *item) {
    if (gKeychainMode != IGKeychainIsoModePrefix || gNamespacePrefix.length == 0) return YES;

    id svc = item[(__bridge id)kSecAttrService];
    if ([svc isKindOfClass:[NSString class]]) {
        return [(NSString *)svc hasPrefix:gNamespacePrefix];
    }
    id srv = item[(__bridge id)kSecAttrServer];
    if ([srv isKindOfClass:[NSString class]]) {
        return [(NSString *)srv hasPrefix:gNamespacePrefix];
    }
    return NO;
}

static NSDictionary *ig_unprefixReturnedDict(NSDictionary *item) {
    if (gKeychainMode != IGKeychainIsoModePrefix || gNamespacePrefix.length == 0) return item;
    NSMutableDictionary *clean = [item mutableCopy];
    id svc = clean[(__bridge id)kSecAttrService];
    if ([svc isKindOfClass:[NSString class]]) {
        NSString *stripped = ig_stripPrefixString((NSString *)svc);
        if ([stripped isEqualToString:@"__default__"]) {
            [clean removeObjectForKey:(__bridge id)kSecAttrService];
        } else {
            clean[(__bridge id)kSecAttrService] = stripped;
        }
    }
    id srv = clean[(__bridge id)kSecAttrServer];
    if ([srv isKindOfClass:[NSString class]]) {
        NSString *stripped = ig_stripPrefixString((NSString *)srv);
        if ([stripped isEqualToString:@"__default__"]) {
            [clean removeObjectForKey:(__bridge id)kSecAttrServer];
        } else {
            clean[(__bridge id)kSecAttrServer] = stripped;
        }
    }
    return clean;
}

#pragma mark - Hooked SecItem Functions

static OSStatus hook_SecItemAdd(CFDictionaryRef attributes, CFTypeRef *result) {
    if (!orig_SecItemAdd) return errSecUnimplemented;
    NSMutableDictionary *mod = ig_rewriteSecDict(attributes, YES, NO);
    if (!mod) {
        return orig_SecItemAdd(attributes, result);
    }
    OSStatus status = orig_SecItemAdd((__bridge CFDictionaryRef)mod, result);
    if (status == errSecParam || status == errSecMissingEntitlement) {
        return orig_SecItemAdd(attributes, result);
    }
    if (status == errSecSuccess && result && *result && gKeychainMode == IGKeychainIsoModePrefix) {
        id obj = (__bridge id)(*result);
        if ([obj isKindOfClass:[NSDictionary class]]) {
            NSDictionary *cleaned = ig_unprefixReturnedDict((NSDictionary *)obj);
            CFRelease(*result);
            *result = CFBridgingRetain(cleaned);
        }
    }
    return status;
}

static OSStatus hook_SecItemCopyMatching(CFDictionaryRef query, CFTypeRef *result) {
    if (!orig_SecItemCopyMatching) return errSecUnimplemented;
    NSMutableDictionary *mod = ig_rewriteSecDict(query, NO, NO);
    if (!mod) {
        return orig_SecItemCopyMatching(query, result);
    }

    BOOL needsPostFilter = NO;
    BOOL origWantedAttrs = NO;
    BOOL origWantedAll = NO;
    if (gKeychainMode == IGKeychainIsoModePrefix) {
        NSDictionary *origDict = (__bridge NSDictionary *)query;
        BOOL hasFilterAttr = (origDict[(__bridge id)kSecAttrService] != nil ||
                              origDict[(__bridge id)kSecAttrServer] != nil);
        if (!hasFilterAttr) {
            needsPostFilter = YES;
            origWantedAttrs = [origDict[(__bridge id)kSecReturnAttributes] boolValue];
            id limitVal = origDict[(__bridge id)kSecMatchLimit];
            origWantedAll = (limitVal != nil && [limitVal isEqual:(__bridge id)kSecMatchLimitAll]);
            mod[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitAll;
            mod[(__bridge id)kSecReturnAttributes] = @YES;
        }
    }

    OSStatus status = orig_SecItemCopyMatching((__bridge CFDictionaryRef)mod, result);
    if (status == errSecParam || status == errSecMissingEntitlement) {
        return orig_SecItemCopyMatching(query, result);
    }

    if (status == errSecSuccess && result && *result && gKeychainMode == IGKeychainIsoModePrefix) {
        id obj = (__bridge id)(*result);
        if ([obj isKindOfClass:[NSArray class]]) {
            NSMutableArray *filtered = [NSMutableArray array];
            for (id elem in (NSArray *)obj) {
                if ([elem isKindOfClass:[NSDictionary class]]) {
                    NSDictionary *d = (NSDictionary *)elem;
                    if (!needsPostFilter || ig_dictBelongsToClonePrefix(d)) {
                        if (needsPostFilter && !origWantedAttrs && d[(__bridge id)kSecValueData]) {
                            [filtered addObject:d[(__bridge id)kSecValueData]];
                        } else {
                            [filtered addObject:ig_unprefixReturnedDict(d)];
                        }
                    }
                } else if (!needsPostFilter) {
                    [filtered addObject:elem];
                }
            }
            CFRelease(*result);
            if (filtered.count == 0) {
                *result = NULL;
                return errSecItemNotFound;
            }
            if (needsPostFilter && !origWantedAll) {
                *result = CFBridgingRetain(filtered.firstObject);
            } else {
                *result = CFBridgingRetain(filtered);
            }
        } else if ([obj isKindOfClass:[NSDictionary class]]) {
            NSDictionary *d = (NSDictionary *)obj;
            if (needsPostFilter && !ig_dictBelongsToClonePrefix(d)) {
                CFRelease(*result);
                *result = NULL;
                return errSecItemNotFound;
            }
            id replacement = (needsPostFilter && !origWantedAttrs && d[(__bridge id)kSecValueData])
                ? d[(__bridge id)kSecValueData]
                : ig_unprefixReturnedDict(d);
            CFRelease(*result);
            *result = CFBridgingRetain(replacement);
        }
    }

    return status;
}

static OSStatus hook_SecItemUpdate(CFDictionaryRef query, CFDictionaryRef attributesToUpdate) {
    if (!orig_SecItemUpdate) return errSecUnimplemented;
    NSMutableDictionary *qMod = ig_rewriteSecDict(query, NO, NO);
    NSMutableDictionary *aMod = ig_rewriteSecDict(attributesToUpdate, NO, YES);
    if (!qMod) {
        return orig_SecItemUpdate(query, attributesToUpdate);
    }
    OSStatus status = orig_SecItemUpdate((__bridge CFDictionaryRef)qMod,
                                         aMod ? (__bridge CFDictionaryRef)aMod : attributesToUpdate);
    if (status == errSecParam || status == errSecMissingEntitlement) {
        return orig_SecItemUpdate(query, attributesToUpdate);
    }
    return status;
}

static OSStatus hook_SecItemDelete(CFDictionaryRef query) {
    if (!orig_SecItemDelete) return errSecUnimplemented;
    NSMutableDictionary *qMod = ig_rewriteSecDict(query, NO, NO);
    if (!qMod) {
        return orig_SecItemDelete(query);
    }

    if (gKeychainMode == IGKeychainIsoModePrefix) {
        NSDictionary *origDict = (__bridge NSDictionary *)query;
        BOOL hasFilterAttr = (origDict[(__bridge id)kSecAttrService] != nil ||
                              origDict[(__bridge id)kSecAttrServer] != nil);
        if (!hasFilterAttr) {
            NSMutableDictionary *listQuery = [qMod mutableCopy];
            listQuery[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitAll;
            listQuery[(__bridge id)kSecReturnAttributes] = @YES;
            listQuery[(__bridge id)kSecReturnPersistentRef] = @YES;
            CFTypeRef itemsRef = NULL;
            OSStatus st = orig_SecItemCopyMatching((__bridge CFDictionaryRef)listQuery, &itemsRef);
            if (st != errSecSuccess || !itemsRef) {
                return errSecItemNotFound;
            }
            NSArray *items = CFBridgingRelease(itemsRef);
            if (![items isKindOfClass:[NSArray class]]) return errSecItemNotFound;
            BOOL deletedAny = NO;
            for (id elem in items) {
                if (![elem isKindOfClass:[NSDictionary class]]) continue;
                NSDictionary *d = (NSDictionary *)elem;
                if (!ig_dictBelongsToClonePrefix(d)) continue;
                id pref = d[(__bridge id)kSecValuePersistentRef];
                if (pref) {
                    NSDictionary *delOne = @{ (__bridge id)kSecValuePersistentRef: pref };
                    if (orig_SecItemDelete((__bridge CFDictionaryRef)delOne) == errSecSuccess) {
                        deletedAny = YES;
                    }
                }
            }
            return deletedAny ? errSecSuccess : errSecItemNotFound;
        }
    }

    OSStatus status = orig_SecItemDelete((__bridge CFDictionaryRef)qMod);
    if (status == errSecParam || status == errSecMissingEntitlement) {
        return orig_SecItemDelete(query);
    }
    return status;
}

#pragma mark - Keychain Partition Discovery

static void ig_configureKeychainIsolation(void) {
    orig_SecItemAdd = (OSStatus (*)(CFDictionaryRef, CFTypeRef *))dlsym(RTLD_DEFAULT, "SecItemAdd");
    orig_SecItemCopyMatching = (OSStatus (*)(CFDictionaryRef, CFTypeRef *))dlsym(RTLD_DEFAULT, "SecItemCopyMatching");
    orig_SecItemUpdate = (OSStatus (*)(CFDictionaryRef, CFDictionaryRef))dlsym(RTLD_DEFAULT, "SecItemUpdate");
    orig_SecItemDelete = (OSStatus (*)(CFDictionaryRef))dlsym(RTLD_DEFAULT, "SecItemDelete");

    if (!orig_SecItemAdd || !orig_SecItemCopyMatching || !orig_SecItemUpdate || !orig_SecItemDelete) {
        return;
    }

    // Step 1: Discover app's default access group & Team ID
    NSString *probeAcct = [NSString stringWithFormat:@"__igiso_probe_%@", gInstallID];
    NSDictionary *probeQuery = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrAccount: probeAcct,
        (__bridge id)kSecAttrService: @"__igiso_probe_svc",
        (__bridge id)kSecReturnAttributes: @YES,
    };

    CFTypeRef probeResult = NULL;
    OSStatus st = orig_SecItemCopyMatching((__bridge CFDictionaryRef)probeQuery, &probeResult);
    if (st == errSecItemNotFound) {
        NSMutableDictionary *addProbe = [probeQuery mutableCopy];
        addProbe[(__bridge id)kSecValueData] = [@"1" dataUsingEncoding:NSUTF8StringEncoding];
        st = orig_SecItemAdd((__bridge CFDictionaryRef)addProbe, &probeResult);
    }

    NSString *defaultGroup = nil;
    if (st == errSecSuccess && probeResult) {
        NSDictionary *dict = CFBridgingRelease(probeResult);
        if ([dict isKindOfClass:[NSDictionary class]]) {
            id ag = dict[(__bridge id)kSecAttrAccessGroup];
            if ([ag isKindOfClass:[NSString class]]) {
                defaultGroup = (NSString *)ag;
            }
        }
    } else if (probeResult) {
        CFRelease(probeResult);
    }

    orig_SecItemDelete((__bridge CFDictionaryRef)@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrAccount: probeAcct,
        (__bridge id)kSecAttrService: @"__igiso_probe_svc",
    });

    NSString *teamID = nil;
    if (defaultGroup.length > 0) {
        NSRange dot = [defaultGroup rangeOfString:@"."];
        if (dot.location != NSNotFound && dot.location > 0) {
            teamID = [defaultGroup substringToIndex:dot.location];
        }
    }

    // Step 2: Test if cert permits a per-install dedicated partition: <TeamID>.<RealBundleID>.iso.<InstallID>
    BOOL partitionSupported = NO;
    NSString *candidateGroup = nil;
    if (teamID.length > 0 && gRealBundleID.length > 0 && gInstallID.length > 0) {
        candidateGroup = [NSString stringWithFormat:@"%@.%@.iso.%@", teamID, gRealBundleID, gInstallID];
        NSDictionary *partAdd = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrAccount: probeAcct,
            (__bridge id)kSecAttrService: @"__igiso_part_test",
            (__bridge id)kSecAttrAccessGroup: candidateGroup,
            (__bridge id)kSecValueData: [@"1" dataUsingEncoding:NSUTF8StringEncoding],
        };
        OSStatus addSt = orig_SecItemAdd((__bridge CFDictionaryRef)partAdd, NULL);
        if (addSt == errSecSuccess || addSt == errSecDuplicateItem) {
            partitionSupported = YES;
            orig_SecItemDelete((__bridge CFDictionaryRef)@{
                (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                (__bridge id)kSecAttrAccount: probeAcct,
                (__bridge id)kSecAttrService: @"__igiso_part_test",
                (__bridge id)kSecAttrAccessGroup: candidateGroup,
            });
        }
    }

    if (partitionSupported && candidateGroup.length > 0) {
        gIsolatedAccessGroup = candidateGroup;
        gKeychainMode = IGKeychainIsoModePartition;
    } else {
        gIsolatedAccessGroup = defaultGroup ?: @"";
        gNamespacePrefix = [NSString stringWithFormat:@"IGISO_%@::", gInstallID];
        gKeychainMode = IGKeychainIsoModePrefix;
    }

    // Step 3: Rebind ONLY the 4 SecItem functions (leave SecKeyCreateWithData/RandomKey untouched!)
    IGRebindSymbolGlobal((void *)orig_SecItemAdd, (void *)hook_SecItemAdd, ig_rebindFilter);
    IGRebindSymbolGlobal((void *)orig_SecItemCopyMatching, (void *)hook_SecItemCopyMatching, ig_rebindFilter);
    IGRebindSymbolGlobal((void *)orig_SecItemUpdate, (void *)hook_SecItemUpdate, ig_rebindFilter);
    IGRebindSymbolGlobal((void *)orig_SecItemDelete, (void *)hook_SecItemDelete, ig_rebindFilter);
}

#pragma mark - ARC-Safe NSUserDefaults Group Suite Redirect

@interface NSUserDefaults (IGIsolatorSuite)
- (nullable instancetype)igiso_initWithSuiteName:(nullable NSString *)suitename __attribute__((objc_method_family(init)));
@end

@implementation NSUserDefaults (IGIsolatorSuite)

- (nullable instancetype)igiso_initWithSuiteName:(nullable NSString *)suitename {
    // ONLY redirect shared App Group suites ("group.*") so internal Instagram suites stay 100% intact
    if (suitename.length > 0 && [suitename hasPrefix:@"group."] && ![suitename hasPrefix:@"group.com.apple."]) {
        NSString *privateSuite = [NSString stringWithFormat:@"local.%@.%@", gInstallID ?: @"iso", [suitename substringFromIndex:6]];
        return [self igiso_initWithSuiteName:privateSuite];
    }
    return [self igiso_initWithSuiteName:suitename];
}

@end

#pragma mark - Objective-C Runtime Swizzles (App Groups, CloudKit Sideload Fix, IDFV, Meta Keychain)

static void ig_swizzleInstanceMethod(Class cls, SEL origSel, SEL swizSel) {
    if (!cls) return;
    Method m1 = class_getInstanceMethod(cls, origSel);
    Method m2 = class_getInstanceMethod(cls, swizSel);
    if (m1 && m2) {
        method_exchangeImplementations(m1, m2);
    }
}

static NSURL *(*orig_containerURLForAppGroup)(id, SEL, NSString *) = NULL;
static NSURL *hook_containerURLForAppGroup(id self, SEL _cmd, NSString *groupIdentifier) {
    if (groupIdentifier.length == 0 ||
        [groupIdentifier hasPrefix:@"com.apple."] ||
        [groupIdentifier hasPrefix:@"group.com.apple."] ||
        [groupIdentifier hasPrefix:@"systemgroup.com.apple."]) {
        return orig_containerURLForAppGroup ? orig_containerURLForAppGroup(self, _cmd, groupIdentifier) : nil;
    }

    NSString *safeGroup = ig_sanitizePathComponent(groupIdentifier);
    NSString *dirPath = [gIsolatedGroupsRootPath stringByAppendingPathComponent:safeGroup];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:dirPath]) {
        [fm createDirectoryAtPath:[dirPath stringByAppendingPathComponent:@"Library/Caches"]
      withIntermediateDirectories:YES attributes:nil error:nil];
        [fm createDirectoryAtPath:[dirPath stringByAppendingPathComponent:@"Library/Preferences"]
      withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return [NSURL fileURLWithPath:dirPath isDirectory:YES];
}

static NSUUID *hook_deviceIDFV(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    return gIsolatedIDFV;
}

static NSString *hook_metaAccessGroup(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    return gIsolatedAccessGroup;
}

// Sideload CloudKit guard (from zxPluginsInject): prevents CloudKit entitlement failures during IG login
static id hook_ckInitReturnNil(__attribute__((ns_consumed)) id self, SEL _cmd, id a) {
    (void)self; (void)_cmd; (void)a;
    return nil;
}
static id hook_ckReturnNil2(id self, SEL _cmd, id a, id b) {
    (void)self; (void)_cmd; (void)a; (void)b;
    return nil;
}

static void ig_installCloudKitSideloadGuard(void) {
    Class ckContainer = objc_getClass("CKContainer");
    if (ckContainer) {
        SEL s1 = NSSelectorFromString(@"_setupWithContainerID:options:");
        Method m1 = class_getInstanceMethod(ckContainer, s1);
        if (m1) method_setImplementation(m1, (IMP)hook_ckReturnNil2);

        SEL s2 = NSSelectorFromString(@"_initWithContainerIdentifier:");
        Method m2 = class_getInstanceMethod(ckContainer, s2);
        if (m2) method_setImplementation(m2, (IMP)hook_ckInitReturnNil);
    }
}

static void ig_swizzleMetaKeychainClassesIfLoaded(void) {
    if (gIsolatedAccessGroup.length == 0) return;
    static NSArray<NSString *> *kMetaClasses = nil;
    static NSMutableSet<NSString *> *swizzled = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        kMetaClasses = @[@"FBKeychainItemController", @"FBSDKKeychainStore", @"UICKeyChainStore"];
        swizzled = [NSMutableSet set];
    });

    SEL sel = @selector(accessGroup);
    for (NSString *clsName in kMetaClasses) {
        if ([swizzled containsObject:clsName]) continue;
        Class cls = objc_getClass(clsName.UTF8String);
        if (!cls) continue;
        Method m = class_getInstanceMethod(cls, sel);
        if (m) {
            method_setImplementation(m, (IMP)hook_metaAccessGroup);
            [swizzled addObject:clsName];
        }
    }
}

static void ig_installObjCSwizzles(void) {
    // 1. NSFileManager App Groups -> private sandbox subfolder
    Method mGroup = class_getInstanceMethod([NSFileManager class],
                                            @selector(containerURLForSecurityApplicationGroupIdentifier:));
    if (mGroup) {
        orig_containerURLForAppGroup = (NSURL *(*)(id, SEL, NSString *))method_getImplementation(mGroup);
        method_setImplementation(mGroup, (IMP)hook_containerURLForAppGroup);
    }

    // 2. NSUserDefaults shared "group.*" suites -> private sandbox plist
    ig_swizzleInstanceMethod([NSUserDefaults class], @selector(initWithSuiteName:), @selector(igiso_initWithSuiteName:));

    // 3. Unique persistent IDFV per clone
    Method mUIDeviceIDFV = class_getInstanceMethod([UIDevice class], @selector(identifierForVendor));
    if (mUIDeviceIDFV) {
        method_setImplementation(mUIDeviceIDFV, (IMP)hook_deviceIDFV);
    }
    Class lsWorkspace = objc_getClass("LSApplicationWorkspace");
    if (lsWorkspace) {
        Method mLSIDFV = class_getInstanceMethod(lsWorkspace, @selector(deviceIdentifierForVendor));
        if (mLSIDFV) {
            method_setImplementation(mLSIDFV, (IMP)hook_deviceIDFV);
        }
    }

    // 4. CloudKit sideload entitlement guard
    ig_installCloudKitSideloadGuard();

    // 5. Pre-load InstagramAppCoreFramework so Meta Keychain classes are swizzled before main()
    NSString *coreFwPath = [[NSBundle mainBundle].bundlePath
                            stringByAppendingPathComponent:@"Frameworks/InstagramAppCoreFramework.framework/InstagramAppCoreFramework"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:coreFwPath]) {
        dlopen(coreFwPath.UTF8String, RTLD_LAZY);
    }

    // 6. Meta Keychain helper classes
    ig_swizzleMetaKeychainClassesIfLoaded();
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        (void)note;
        ig_swizzleMetaKeychainClassesIfLoaded();
        ig_installCloudKitSideloadGuard();
        Class lsLate = objc_getClass("LSApplicationWorkspace");
        if (lsLate) {
            Method mLate = class_getInstanceMethod(lsLate, @selector(deviceIdentifierForVendor));
            if (mLate) {
                method_setImplementation(mLate, (IMP)hook_deviceIDFV);
            }
        }
    }];
}

#pragma mark - Public API

@implementation IGIsolator

+ (void)installIfNeeded {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        @autoreleasepool {
            gRealBundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"unknown.bundle";
            gInstallID = ig_loadOrCreateInstallID();
            gIsolatedIDFV = ig_loadOrCreateIDFV();
            gIsolatedGroupsRootPath = [ig_isolatorSupportDir() stringByAppendingPathComponent:@"Groups"];
            [[NSFileManager defaultManager] createDirectoryAtPath:gIsolatedGroupsRootPath
                                      withIntermediateDirectories:YES
                                                       attributes:nil
                                                            error:nil];

            ig_configureKeychainIsolation();
            ig_installObjCSwizzles();
            gIsoActive = YES;
        }
    });
}

+ (BOOL)isActive { return gIsoActive; }
+ (NSString *)installId { return gInstallID ?: @""; }
+ (NSString *)bundleId { return gRealBundleID ?: @""; }

+ (NSString *)keychainModeLabel {
    switch (gKeychainMode) {
        case IGKeychainIsoModePartition: return @"Partition";
        case IGKeychainIsoModePrefix:    return @"Prefix";
        default:                         return @"Off";
    }
}

+ (NSString *)isolatedAccessGroup { return gIsolatedAccessGroup ?: @""; }
+ (NSString *)isolatedIDFVString { return gIsolatedIDFV.UUIDString ?: @""; }
+ (NSUInteger)patchedKeychainSlots { return (NSUInteger)IGRebindGetPatchedSlotCount(); }

+ (NSString *)shortStatusSummary {
    NSString *idfvShort = gIsolatedIDFV.UUIDString.length >= 8
        ? [gIsolatedIDFV.UUIDString substringToIndex:8]
        : (gIsolatedIDFV.UUIDString ?: @"-");
    return [NSString stringWithFormat:@"Изоляция: %@ | ID: %@ | IDFV: %@ | Hooks: %lu",
            [self keychainModeLabel],
            [self installId],
            idfvShort,
            (unsigned long)[self patchedKeychainSlots]];
}

@end
