//
//  IGIsolator.m
//  IGFarm / IGIsolator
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
    IGKeychainIsoModePartition = 1, // Native OS securityd partition: <TeamID>.<BundleID>.iso.<InstallID>
    IGKeychainIsoModePrefix = 2,    // Fallback when cert disallows wildcard group: namespace service/server/tag
};

#pragma mark - Global State

static BOOL gIsoActive = NO;
static IGKeychainIsoMode gKeychainMode = IGKeychainIsoModeNone;
static NSString *gRealBundleID = nil;
static NSString *gSpoofedBundleID = nil; // @"com.burbn.instagram" when running as a cloned IG bundle
static NSString *gInstallID = nil;
static NSString *gIsolatedAccessGroup = nil;
static NSString *gNamespacePrefix = nil;
static NSString *gIsolatedGroupsRootPath = nil;
static NSUUID *gIsolatedIDFV = nil;
static NSDictionary *gSpoofedInfoDict = nil;

// Canonical system pointers resolved via dlsym
static OSStatus (*orig_SecItemAdd)(CFDictionaryRef attributes, CFTypeRef *result) = NULL;
static OSStatus (*orig_SecItemCopyMatching)(CFDictionaryRef query, CFTypeRef *result) = NULL;
static OSStatus (*orig_SecItemUpdate)(CFDictionaryRef query, CFDictionaryRef attributesToUpdate) = NULL;
static OSStatus (*orig_SecItemDelete)(CFDictionaryRef query) = NULL;
static SecKeyRef (*orig_SecKeyCreateRandomKey)(CFDictionaryRef parameters, CFErrorRef *error) = NULL;
static SecKeyRef (*orig_SecKeyCreateWithData)(CFDataRef keyData, CFDictionaryRef parameters, CFErrorRef *error) = NULL;
static OSStatus (*orig_SecKeyGeneratePair)(CFDictionaryRef parameters, SecKeyRef *publicKey, SecKeyRef *privateKey) = NULL;
static CFStringRef (*orig_CFBundleGetIdentifier)(CFBundleRef bundle) = NULL;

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

#pragma mark - Keychain Query Isolation Helpers

static BOOL ig_shouldIsolateSecClass(NSDictionary *dict) {
    id secClass = dict[(__bridge id)kSecClass];
    if (!secClass) {
        return YES;
    }
    if ([secClass isEqual:(__bridge id)kSecClassCertificate] ||
        [secClass isEqual:(__bridge id)kSecClassIdentity]) {
        return NO;
    }
    return YES;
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

static NSData *ig_prefixData(NSData *val) {
    if (!gNamespacePrefix || !val) return val;
    NSData *prefixData = [gNamespacePrefix dataUsingEncoding:NSUTF8StringEncoding];
    if (val.length >= prefixData.length &&
        memcmp(val.bytes, prefixData.bytes, prefixData.length) == 0) {
        return val;
    }
    NSMutableData *combined = [NSMutableData dataWithCapacity:prefixData.length + val.length];
    [combined appendData:prefixData];
    [combined appendData:val];
    return combined;
}

static NSData *ig_stripPrefixData(NSData *val) {
    if (!gNamespacePrefix || !val) return val;
    NSData *prefixData = [gNamespacePrefix dataUsingEncoding:NSUTF8StringEncoding];
    if (val.length >= prefixData.length &&
        memcmp(val.bytes, prefixData.bytes, prefixData.length) == 0) {
        return [val subdataWithRange:NSMakeRange(prefixData.length, val.length - prefixData.length)];
    }
    return val;
}

static NSMutableDictionary *ig_rewriteSecDict(CFDictionaryRef original, BOOL isAddOperation, BOOL isUpdateAttributes) {
    if (!original) return nil;
    NSDictionary *src = (__bridge NSDictionary *)original;
    if (!ig_shouldIsolateSecClass(src)) {
        return nil;
    }

    NSMutableDictionary *copy = [src mutableCopy];

    // 1. Access group rewrite
    if (gIsolatedAccessGroup.length > 0) {
        if (!isUpdateAttributes || copy[(__bridge id)kSecAttrAccessGroup] != nil) {
            copy[(__bridge id)kSecAttrAccessGroup] = gIsolatedAccessGroup;
        }
    }

    // 2. Fallback prefix namespacing (only when cert does not allow per-install partition group)
    if (gKeychainMode == IGKeychainIsoModePrefix && gNamespacePrefix.length > 0) {
        id secClass = copy[(__bridge id)kSecClass];
        BOOL isGeneric = (!secClass || [secClass isEqual:(__bridge id)kSecClassGenericPassword]);
        BOOL isInternet = [secClass isEqual:(__bridge id)kSecClassInternetPassword];
        BOOL isKey = [secClass isEqual:(__bridge id)kSecClassKey];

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
        } else if (isKey) {
            id tag = copy[(__bridge id)kSecAttrApplicationTag];
            if ([tag isKindOfClass:[NSData class]]) {
                copy[(__bridge id)kSecAttrApplicationTag] = ig_prefixData((NSData *)tag);
            } else if ([tag isKindOfClass:[NSString class]]) {
                copy[(__bridge id)kSecAttrApplicationTag] = ig_prefixString((NSString *)tag);
            } else if (isAddOperation) {
                copy[(__bridge id)kSecAttrApplicationTag] = [[gNamespacePrefix stringByAppendingString:@"__key__"] dataUsingEncoding:NSUTF8StringEncoding];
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
    id tag = item[(__bridge id)kSecAttrApplicationTag];
    if ([tag isKindOfClass:[NSData class]]) {
        NSData *prefixData = [gNamespacePrefix dataUsingEncoding:NSUTF8StringEncoding];
        NSData *d = (NSData *)tag;
        return (d.length >= prefixData.length && memcmp(d.bytes, prefixData.bytes, prefixData.length) == 0);
    }
    if ([tag isKindOfClass:[NSString class]]) {
        return [(NSString *)tag hasPrefix:gNamespacePrefix];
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
    id tag = clean[(__bridge id)kSecAttrApplicationTag];
    if ([tag isKindOfClass:[NSData class]]) {
        clean[(__bridge id)kSecAttrApplicationTag] = ig_stripPrefixData((NSData *)tag);
    } else if ([tag isKindOfClass:[NSString class]]) {
        clean[(__bridge id)kSecAttrApplicationTag] = ig_stripPrefixString((NSString *)tag);
    }
    return clean;
}

#pragma mark - Hooked Security.framework & CoreFoundation Functions

static OSStatus hook_SecItemAdd(CFDictionaryRef attributes, CFTypeRef *result) {
    if (!orig_SecItemAdd) return errSecUnimplemented;
    NSMutableDictionary *mod = ig_rewriteSecDict(attributes, YES, NO);
    if (!mod) {
        return orig_SecItemAdd(attributes, result);
    }
    OSStatus status = orig_SecItemAdd((__bridge CFDictionaryRef)mod, result);
    if (status == errSecParam) {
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
                              origDict[(__bridge id)kSecAttrServer] != nil ||
                              origDict[(__bridge id)kSecAttrApplicationTag] != nil);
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
    if (status == errSecParam) {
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
    if (status == errSecParam) {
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
                              origDict[(__bridge id)kSecAttrServer] != nil ||
                              origDict[(__bridge id)kSecAttrApplicationTag] != nil);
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
    if (status == errSecParam) {
        return orig_SecItemDelete(query);
    }
    return status;
}

static SecKeyRef hook_SecKeyCreateRandomKey(CFDictionaryRef parameters, CFErrorRef *error) {
    if (!orig_SecKeyCreateRandomKey) return NULL;
    NSMutableDictionary *pMod = ig_rewriteSecDict(parameters, YES, NO);
    if (!pMod) {
        return orig_SecKeyCreateRandomKey(parameters, error);
    }
    SecKeyRef key = orig_SecKeyCreateRandomKey((__bridge CFDictionaryRef)pMod, error);
    if (!key && error && *error) {
        CFRelease(*error);
        *error = NULL;
        key = orig_SecKeyCreateRandomKey(parameters, error);
    }
    return key;
}

static SecKeyRef hook_SecKeyCreateWithData(CFDataRef keyData, CFDictionaryRef parameters, CFErrorRef *error) {
    if (!orig_SecKeyCreateWithData) return NULL;
    NSMutableDictionary *pMod = ig_rewriteSecDict(parameters, YES, NO);
    if (!pMod) {
        return orig_SecKeyCreateWithData(keyData, parameters, error);
    }
    SecKeyRef key = orig_SecKeyCreateWithData(keyData, (__bridge CFDictionaryRef)pMod, error);
    if (!key && error && *error) {
        CFRelease(*error);
        *error = NULL;
        key = orig_SecKeyCreateWithData(keyData, parameters, error);
    }
    return key;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static OSStatus hook_SecKeyGeneratePair(CFDictionaryRef parameters, SecKeyRef *publicKey, SecKeyRef *privateKey) {
    if (!orig_SecKeyGeneratePair) return errSecUnimplemented;
    NSMutableDictionary *pMod = ig_rewriteSecDict(parameters, YES, NO);
    if (!pMod) {
        return orig_SecKeyGeneratePair(parameters, publicKey, privateKey);
    }
    OSStatus status = orig_SecKeyGeneratePair((__bridge CFDictionaryRef)pMod, publicKey, privateKey);
    if (status == errSecParam) {
        return orig_SecKeyGeneratePair(parameters, publicKey, privateKey);
    }
    return status;
}
#pragma clang diagnostic pop

static CFStringRef hook_CFBundleGetIdentifier(CFBundleRef bundle) {
    if (gSpoofedBundleID.length > 0 && bundle != NULL && bundle == CFBundleGetMainBundle()) {
        return (__bridge CFStringRef)gSpoofedBundleID;
    }
    return orig_CFBundleGetIdentifier ? orig_CFBundleGetIdentifier(bundle) : NULL;
}

#pragma mark - Keychain Partition Discovery

static void ig_configureKeychainIsolation(void) {
    orig_SecItemAdd = (OSStatus (*)(CFDictionaryRef, CFTypeRef *))dlsym(RTLD_DEFAULT, "SecItemAdd");
    orig_SecItemCopyMatching = (OSStatus (*)(CFDictionaryRef, CFTypeRef *))dlsym(RTLD_DEFAULT, "SecItemCopyMatching");
    orig_SecItemUpdate = (OSStatus (*)(CFDictionaryRef, CFDictionaryRef))dlsym(RTLD_DEFAULT, "SecItemUpdate");
    orig_SecItemDelete = (OSStatus (*)(CFDictionaryRef))dlsym(RTLD_DEFAULT, "SecItemDelete");
    orig_SecKeyCreateRandomKey = (SecKeyRef (*)(CFDictionaryRef, CFErrorRef *))dlsym(RTLD_DEFAULT, "SecKeyCreateRandomKey");
    orig_SecKeyCreateWithData = (SecKeyRef (*)(CFDataRef, CFDictionaryRef, CFErrorRef *))dlsym(RTLD_DEFAULT, "SecKeyCreateWithData");
    orig_SecKeyGeneratePair = (OSStatus (*)(CFDictionaryRef, SecKeyRef *, SecKeyRef *))dlsym(RTLD_DEFAULT, "SecKeyGeneratePair");

    if (!orig_SecItemAdd || !orig_SecItemCopyMatching || !orig_SecItemUpdate || !orig_SecItemDelete) {
        return;
    }

    // Step 1: Discover app's default access group & Team ID via harmless probe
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

    // Step 3: Globally rebind Security.framework C APIs across app & embedded frameworks
    IGRebindSymbolGlobal((void *)orig_SecItemAdd, (void *)hook_SecItemAdd, ig_rebindFilter);
    IGRebindSymbolGlobal((void *)orig_SecItemCopyMatching, (void *)hook_SecItemCopyMatching, ig_rebindFilter);
    IGRebindSymbolGlobal((void *)orig_SecItemUpdate, (void *)hook_SecItemUpdate, ig_rebindFilter);
    IGRebindSymbolGlobal((void *)orig_SecItemDelete, (void *)hook_SecItemDelete, ig_rebindFilter);
    if (orig_SecKeyCreateRandomKey) {
        IGRebindSymbolGlobal((void *)orig_SecKeyCreateRandomKey, (void *)hook_SecKeyCreateRandomKey, ig_rebindFilter);
    }
    if (orig_SecKeyCreateWithData) {
        IGRebindSymbolGlobal((void *)orig_SecKeyCreateWithData, (void *)hook_SecKeyCreateWithData, ig_rebindFilter);
    }
    if (orig_SecKeyGeneratePair) {
        IGRebindSymbolGlobal((void *)orig_SecKeyGeneratePair, (void *)hook_SecKeyGeneratePair, ig_rebindFilter);
    }
}

#pragma mark - ARC-Safe Swizzle Categories

@interface NSUserDefaults (IGIsolatorSuite)
- (nullable instancetype)igiso_initWithSuiteName:(nullable NSString *)suitename __attribute__((objc_method_family(init)));
@end

@implementation NSUserDefaults (IGIsolatorSuite)

- (nullable instancetype)igiso_initWithSuiteName:(nullable NSString *)suitename {
    if (suitename.length == 0 ||
        [suitename isEqualToString:gRealBundleID] ||
        [suitename hasPrefix:@"com.apple."] ||
        [suitename hasPrefix:@"Apple"] ||
        [suitename isEqualToString:@"NSGlobalDomain"]) {
        return [self igiso_initWithSuiteName:suitename];
    }
    // Redirect shared App Group / hardcoded IG suites to this clone's native sandboxed standard domain
    return [self igiso_initWithSuiteName:nil];
}

@end

@interface NSBundle (IGIsolatorSpoof)
- (nullable NSString *)igiso_bundleIdentifier;
- (nullable id)igiso_objectForInfoDictionaryKey:(NSString *)key;
- (NSDictionary<NSString *, id> *)igiso_infoDictionary;
@end

@implementation NSBundle (IGIsolatorSpoof)

- (nullable NSString *)igiso_bundleIdentifier {
    if (gSpoofedBundleID.length > 0 && self == [NSBundle mainBundle]) {
        return gSpoofedBundleID;
    }
    return [self igiso_bundleIdentifier];
}

- (nullable id)igiso_objectForInfoDictionaryKey:(NSString *)key {
    if (gSpoofedBundleID.length > 0 && self == [NSBundle mainBundle] && [key isEqualToString:@"CFBundleIdentifier"]) {
        return gSpoofedBundleID;
    }
    return [self igiso_objectForInfoDictionaryKey:key];
}

- (NSDictionary<NSString *, id> *)igiso_infoDictionary {
    if (gSpoofedBundleID.length > 0 && self == [NSBundle mainBundle]) {
        if (gSpoofedInfoDict) {
            return gSpoofedInfoDict;
        }
    }
    return [self igiso_infoDictionary];
}

@end

#pragma mark - Objective-C Runtime Swizzles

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
    // 1. Spoof cloned Instagram Bundle ID back to com.burbn.instagram for Meta Bloks/Auth APIs
    if (gRealBundleID.length > 0 &&
        [gRealBundleID hasPrefix:@"com.burbn.instagram"] &&
        ![gRealBundleID isEqualToString:@"com.burbn.instagram"]) {
        gSpoofedBundleID = @"com.burbn.instagram";
        NSDictionary *origInfo = [[NSBundle mainBundle] infoDictionary];
        if (origInfo) {
            NSMutableDictionary *mut = [origInfo mutableCopy];
            mut[@"CFBundleIdentifier"] = gSpoofedBundleID;
            gSpoofedInfoDict = [mut copy];
        }

        ig_swizzleInstanceMethod([NSBundle class], @selector(bundleIdentifier), @selector(igiso_bundleIdentifier));
        ig_swizzleInstanceMethod([NSBundle class], @selector(objectForInfoDictionaryKey:), @selector(igiso_objectForInfoDictionaryKey:));
        ig_swizzleInstanceMethod([NSBundle class], @selector(infoDictionary), @selector(igiso_infoDictionary));

        orig_CFBundleGetIdentifier = (CFStringRef (*)(CFBundleRef))dlsym(RTLD_DEFAULT, "CFBundleGetIdentifier");
        if (orig_CFBundleGetIdentifier) {
            IGRebindSymbolGlobal((void *)orig_CFBundleGetIdentifier, (void *)hook_CFBundleGetIdentifier, ig_rebindFilter);
        }
    }

    // 2. NSFileManager App Groups -> private sandbox subfolder
    Method mGroup = class_getInstanceMethod([NSFileManager class],
                                            @selector(containerURLForSecurityApplicationGroupIdentifier:));
    if (mGroup) {
        orig_containerURLForAppGroup = (NSURL *(*)(id, SEL, NSString *))method_getImplementation(mGroup);
        method_setImplementation(mGroup, (IMP)hook_containerURLForAppGroup);
    }

    // 3. NSUserDefaults shared suites -> ARC-safe redirect to clone's own sandboxed standard domain
    ig_swizzleInstanceMethod([NSUserDefaults class], @selector(initWithSuiteName:), @selector(igiso_initWithSuiteName:));

    // 4. Unique persistent IDFV per clone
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

    // 5. Pre-load InstagramAppCoreFramework AFTER swizzles are active so Meta Keychain classes are hooked before main()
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
            // Capture real bundle ID BEFORE any NSBundle spoof is installed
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
+ (BOOL)isBundleIdSpoofed { return gSpoofedBundleID.length > 0; }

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
