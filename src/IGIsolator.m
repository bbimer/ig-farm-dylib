//
//  IGIsolator.m
//  IGFarm / IGIsolator
//
//  v1.0.3:
//  - Replaces entitlement-dependent Prefix Keychain hacks with a thread-safe,
//    spec-faithful local SandboxVault (keychain_vault.plist inside the clone's
//    private sandbox) for GenericPassword & InternetPassword items.
//  - Leaves SecKey* / Certificate / Identity 100% native so #PWD_INSTAGRAM
//    Bloks password encryption and TLS work untouched.
//  - Exposes 4 per-layer runtime toggles (Keychain, AppGroup, IDFV, CloudKit)
//    persisted in config.plist for instant on-device diagnostics without re-signing.
//

#import "IGIsolator.h"
#import "IGRebind.h"

#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <pthread.h>
#import <string.h>

#pragma mark - Global State

static BOOL gIsoActive = NO;
static NSString *gRealBundleID = nil;
static NSString *gInstallID = nil;
static NSString *gDefaultAccessGroup = nil;
static NSString *gIsolatedGroupsRootPath = nil;
static NSUUID *gIsolatedIDFV = nil;

// Runtime toggles (loaded at constructor time from config.plist)
static BOOL gCfgKeychain = YES;
static BOOL gCfgAppGroup = YES;
static BOOL gCfgIDFV = YES;
static BOOL gCfgCloudKit = YES;

// SandboxVault state
static pthread_mutex_t gVaultLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableArray<NSMutableDictionary *> *gVaultItems = nil;
static NSString *gVaultFilePath = nil;

// Telemetry counters
static volatile uint32_t gCntAdd = 0;
static volatile uint32_t gCntCopy = 0;
static volatile uint32_t gCntUpd = 0;
static volatile uint32_t gCntDel = 0;

static OSStatus (*orig_SecItemAdd)(CFDictionaryRef attributes, CFTypeRef *result) = NULL;
static OSStatus (*orig_SecItemCopyMatching)(CFDictionaryRef query, CFTypeRef *result) = NULL;
static OSStatus (*orig_SecItemUpdate)(CFDictionaryRef query, CFDictionaryRef attributesToUpdate) = NULL;
static OSStatus (*orig_SecItemDelete)(CFDictionaryRef query) = NULL;

#pragma mark - Support Directory & Config Persistence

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

static NSString *ig_configFilePath(void) {
    return [ig_isolatorSupportDir() stringByAppendingPathComponent:@"config.plist"];
}

static void ig_loadConfig(void) {
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:ig_configFilePath()];
    if (![dict isKindOfClass:[NSDictionary class]]) {
        gCfgKeychain = YES;
        gCfgAppGroup = YES;
        gCfgIDFV = YES;
        gCfgCloudKit = YES;
        return;
    }
    gCfgKeychain = dict[@"keychain"] ? [dict[@"keychain"] boolValue] : YES;
    gCfgAppGroup = dict[@"appGroup"] ? [dict[@"appGroup"] boolValue] : YES;
    gCfgIDFV     = dict[@"idfv"]     ? [dict[@"idfv"] boolValue]     : YES;
    gCfgCloudKit = dict[@"cloudKit"] ? [dict[@"cloudKit"] boolValue] : YES;
}

static void ig_saveConfig(void) {
    NSDictionary *dict = @{
        @"keychain": @(gCfgKeychain),
        @"appGroup": @(gCfgAppGroup),
        @"idfv":     @(gCfgIDFV),
        @"cloudKit": @(gCfgCloudKit),
    };
    [dict writeToFile:ig_configFilePath() atomically:YES];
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

#pragma mark - SandboxVault Implementation (GenericPassword & InternetPassword)

static BOOL ig_isPlistSafeValue(id val) {
    return ([val isKindOfClass:[NSString class]] ||
            [val isKindOfClass:[NSData class]] ||
            [val isKindOfClass:[NSNumber class]] ||
            [val isKindOfClass:[NSDate class]]);
}

static void ig_vaultLoadLocked(void) {
    if (gVaultItems != nil) return;
    gVaultItems = [NSMutableArray array];
    if (!gVaultFilePath) {
        gVaultFilePath = [ig_isolatorSupportDir() stringByAppendingPathComponent:@"keychain_vault.plist"];
    }
    NSData *raw = [NSData dataWithContentsOfFile:gVaultFilePath];
    if (raw.length > 0) {
        id parsed = [NSPropertyListSerialization propertyListWithData:raw
                                                              options:NSPropertyListMutableContainersAndLeaves
                                                               format:NULL
                                                                error:nil];
        if ([parsed isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)parsed) {
                if ([item isKindOfClass:[NSDictionary class]]) {
                    [gVaultItems addObject:[(NSDictionary *)item mutableCopy]];
                }
            }
        }
    }
}

static void ig_vaultSaveLocked(void) {
    if (!gVaultItems || !gVaultFilePath) return;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:gVaultItems
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:nil];
    if (data) {
        [data writeToFile:gVaultFilePath
                  options:(NSDataWritingAtomic | NSDataWritingFileProtectionNone)
                    error:nil];
    }
}

static BOOL ig_isVaultHandledQuery(NSDictionary *dict) {
    if (!dict) return NO;
    id secClass = dict[(__bridge id)kSecClass];
    if ([secClass isEqual:(__bridge id)kSecClassGenericPassword] ||
        [secClass isEqual:(__bridge id)kSecClassInternetPassword]) {
        return YES;
    }
    if (!secClass && [dict[(__bridge id)kSecValuePersistentRef] isKindOfClass:[NSData class]]) {
        NSData *pref = (NSData *)dict[(__bridge id)kSecValuePersistentRef];
        if (pref.length == 22 && memcmp(pref.bytes, "IGVLT:", 6) == 0) {
            return YES;
        }
    }
    return NO;
}

static NSArray<NSString *> *ig_searchableKeys(void) {
    static NSArray<NSString *> *keys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = @[
            (__bridge NSString *)kSecAttrAccount,
            (__bridge NSString *)kSecAttrService,
            (__bridge NSString *)kSecAttrGeneric,
            (__bridge NSString *)kSecAttrLabel,
            (__bridge NSString *)kSecAttrDescription,
            (__bridge NSString *)kSecAttrComment,
            (__bridge NSString *)kSecAttrServer,
            (__bridge NSString *)kSecAttrSecurityDomain,
            (__bridge NSString *)kSecAttrPath,
            (__bridge NSString *)kSecAttrPort,
            (__bridge NSString *)kSecAttrProtocol,
            (__bridge NSString *)kSecAttrAuthenticationType,
        ];
    });
    return keys;
}

static BOOL ig_entryMatchesPrimaryKey(NSDictionary *entry, NSDictionary *candidate) {
    id cls1 = entry[(__bridge id)kSecClass];
    id cls2 = candidate[(__bridge id)kSecClass];
    if (![cls1 isEqual:cls2]) return NO;

    NSString *acct1 = entry[(__bridge id)kSecAttrAccount] ?: @"";
    NSString *acct2 = candidate[(__bridge id)kSecAttrAccount] ?: @"";
    if (![acct1 isEqual:acct2]) return NO;

    if ([cls1 isEqual:(__bridge id)kSecClassGenericPassword]) {
        NSString *svc1 = entry[(__bridge id)kSecAttrService] ?: @"";
        NSString *svc2 = candidate[(__bridge id)kSecAttrService] ?: @"";
        return [svc1 isEqual:svc2];
    } else {
        NSString *srv1 = entry[(__bridge id)kSecAttrServer] ?: @"";
        NSString *srv2 = candidate[(__bridge id)kSecAttrServer] ?: @"";
        id port1 = entry[(__bridge id)kSecAttrPort] ?: @0;
        id port2 = candidate[(__bridge id)kSecAttrPort] ?: @0;
        id proto1 = entry[(__bridge id)kSecAttrProtocol] ?: @"";
        id proto2 = candidate[(__bridge id)kSecAttrProtocol] ?: @"";
        NSString *path1 = entry[(__bridge id)kSecAttrPath] ?: @"";
        NSString *path2 = candidate[(__bridge id)kSecAttrPath] ?: @"";
        return ([srv1 isEqual:srv2] && [port1 isEqual:port2] && [proto1 isEqual:proto2] && [path1 isEqual:path2]);
    }
}

static BOOL ig_entryMatchesQuery(NSDictionary *entry, NSDictionary *query) {
    id pref = query[(__bridge id)kSecValuePersistentRef];
    if ([pref isKindOfClass:[NSData class]]) {
        return [entry[@"__pref"] isEqual:pref];
    }

    id qClass = query[(__bridge id)kSecClass];
    if (qClass && ![entry[(__bridge id)kSecClass] isEqual:qClass]) {
        return NO;
    }

    for (NSString *k in ig_searchableKeys()) {
        id qVal = query[k];
        if (qVal != nil) {
            id eVal = entry[k];
            if (!eVal || ![eVal isEqual:qVal]) {
                return NO;
            }
        }
    }
    return YES;
}

static id ig_formatVaultEntry(NSDictionary *entry, NSDictionary *query) {
    BOOL wantData = [query[(__bridge id)kSecReturnData] boolValue];
    BOOL wantAttrs = [query[(__bridge id)kSecReturnAttributes] boolValue];
    BOOL wantPRef = [query[(__bridge id)kSecReturnPersistentRef] boolValue];

    if (!wantData && !wantAttrs && !wantPRef) {
        return nil;
    }

    if (wantAttrs || (wantData && wantPRef)) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        for (NSString *k in entry) {
            if ([k hasPrefix:@"__"]) continue;
            if ([k isEqualToString:(__bridge NSString *)kSecValueData]) continue;
            out[k] = entry[k];
        }
        out[(__bridge id)kSecAttrAccessGroup] = gDefaultAccessGroup.length > 0
            ? gDefaultAccessGroup
            : (gRealBundleID ?: @"default");
        if (wantData) {
            out[(__bridge id)kSecValueData] = entry[(__bridge id)kSecValueData] ?: [NSData data];
        }
        if (wantPRef && entry[@"__pref"]) {
            out[(__bridge id)kSecValuePersistentRef] = entry[@"__pref"];
        }
        return out;
    }

    if (wantData) {
        return entry[(__bridge id)kSecValueData] ?: [NSData data];
    }

    return entry[@"__pref"];
}

static NSData *ig_generatePersistentRef(void) {
    uint8_t randBytes[16];
    arc4random_buf(randBytes, sizeof(randBytes));
    NSMutableData *d = [NSMutableData dataWithCapacity:22];
    [d appendBytes:"IGVLT:" length:6];
    [d appendBytes:randBytes length:16];
    return [d copy];
}

static NSMutableDictionary *ig_buildStoredEntryFromAddAttributes(NSDictionary *attrs) {
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    id secClass = attrs[(__bridge id)kSecClass];
    entry[(__bridge id)kSecClass] = secClass;

    id ag = attrs[(__bridge id)kSecAttrAccessGroup];
    entry[@"__vgroup"] = ([ag isKindOfClass:[NSString class]] && [(NSString *)ag length] > 0)
        ? ag
        : @"__default__";
    entry[@"__pref"] = ig_generatePersistentRef();

    // Normalize primary defaults to match securityd behavior
    entry[(__bridge id)kSecAttrAccount] = @"";
    if ([secClass isEqual:(__bridge id)kSecClassGenericPassword]) {
        entry[(__bridge id)kSecAttrService] = @"";
    } else {
        entry[(__bridge id)kSecAttrServer] = @"";
        entry[(__bridge id)kSecAttrPath] = @"";
        entry[(__bridge id)kSecAttrPort] = @0;
        entry[(__bridge id)kSecAttrProtocol] = @"";
    }

    for (id key in attrs) {
        if (![key isKindOfClass:[NSString class]]) continue;
        NSString *ks = (NSString *)key;
        if ([ks isEqualToString:(__bridge NSString *)kSecReturnData] ||
            [ks isEqualToString:(__bridge NSString *)kSecReturnAttributes] ||
            [ks isEqualToString:(__bridge NSString *)kSecReturnPersistentRef] ||
            [ks isEqualToString:(__bridge NSString *)kSecReturnRef] ||
            [ks isEqualToString:(__bridge NSString *)kSecMatchLimit] ||
            [ks isEqualToString:(__bridge NSString *)kSecAttrAccessGroup] ||
            [ks isEqualToString:(__bridge NSString *)kSecAttrAccessControl]) {
            continue;
        }
        id val = attrs[ks];
        if (ig_isPlistSafeValue(val)) {
            entry[ks] = val;
        }
    }

    NSDate *now = [NSDate date];
    entry[(__bridge id)kSecAttrCreationDate] = now;
    entry[(__bridge id)kSecAttrModificationDate] = now;
    if (!entry[(__bridge id)kSecValueData]) {
        entry[(__bridge id)kSecValueData] = [NSData data];
    }
    return entry;
}

#pragma mark - Hooked SecItem Functions

static OSStatus hook_SecItemAdd(CFDictionaryRef attributes, CFTypeRef *result) {
    __sync_fetch_and_add(&gCntAdd, 1);
    if (!orig_SecItemAdd) return errSecUnimplemented;
    NSDictionary *attrs = (__bridge NSDictionary *)attributes;
    if (!gCfgKeychain || !ig_isVaultHandledQuery(attrs)) {
        return orig_SecItemAdd(attributes, result);
    }

    pthread_mutex_lock(&gVaultLock);
    ig_vaultLoadLocked();

    NSMutableDictionary *newEntry = ig_buildStoredEntryFromAddAttributes(attrs);
    for (NSDictionary *existing in gVaultItems) {
        if (ig_entryMatchesPrimaryKey(existing, newEntry)) {
            pthread_mutex_unlock(&gVaultLock);
            return errSecDuplicateItem;
        }
    }

    [gVaultItems addObject:newEntry];
    ig_vaultSaveLocked();

    if (result) {
        id formatted = ig_formatVaultEntry(newEntry, attrs);
        if (formatted) {
            *result = CFBridgingRetain(formatted);
        }
    }
    pthread_mutex_unlock(&gVaultLock);
    return errSecSuccess;
}

static OSStatus hook_SecItemCopyMatching(CFDictionaryRef query, CFTypeRef *result) {
    __sync_fetch_and_add(&gCntCopy, 1);
    if (!orig_SecItemCopyMatching) return errSecUnimplemented;
    NSDictionary *q = (__bridge NSDictionary *)query;
    if (!gCfgKeychain || !ig_isVaultHandledQuery(q)) {
        return orig_SecItemCopyMatching(query, result);
    }

    pthread_mutex_lock(&gVaultLock);
    ig_vaultLoadLocked();

    id limit = q[(__bridge id)kSecMatchLimit];
    BOOL matchAll = (limit != nil && [limit isEqual:(__bridge id)kSecMatchLimitAll]);

    NSMutableArray *matches = [NSMutableArray array];
    for (NSDictionary *entry in gVaultItems) {
        if (ig_entryMatchesQuery(entry, q)) {
            [matches addObject:entry];
            if (!matchAll) break;
        }
    }

    if (matches.count == 0) {
        pthread_mutex_unlock(&gVaultLock);
        return errSecItemNotFound;
    }

    if (result) {
        if (matchAll) {
            NSMutableArray *outArr = [NSMutableArray arrayWithCapacity:matches.count];
            for (NSDictionary *m in matches) {
                id fmt = ig_formatVaultEntry(m, q);
                if (fmt) [outArr addObject:fmt];
            }
            *result = CFBridgingRetain(outArr);
        } else {
            id fmt = ig_formatVaultEntry(matches.firstObject, q);
            if (fmt) {
                *result = CFBridgingRetain(fmt);
            }
        }
    }

    pthread_mutex_unlock(&gVaultLock);
    return errSecSuccess;
}

static OSStatus hook_SecItemUpdate(CFDictionaryRef query, CFDictionaryRef attributesToUpdate) {
    __sync_fetch_and_add(&gCntUpd, 1);
    if (!orig_SecItemUpdate) return errSecUnimplemented;
    NSDictionary *q = (__bridge NSDictionary *)query;
    NSDictionary *upd = (__bridge NSDictionary *)attributesToUpdate;
    if (!gCfgKeychain || !ig_isVaultHandledQuery(q)) {
        return orig_SecItemUpdate(query, attributesToUpdate);
    }

    pthread_mutex_lock(&gVaultLock);
    ig_vaultLoadLocked();

    BOOL updatedAny = NO;
    NSDate *now = [NSDate date];
    for (NSMutableDictionary *entry in gVaultItems) {
        if (!ig_entryMatchesQuery(entry, q)) continue;
        for (id key in upd) {
            if (![key isKindOfClass:[NSString class]]) continue;
            NSString *ks = (NSString *)key;
            if ([ks isEqualToString:(__bridge NSString *)kSecClass] ||
                [ks isEqualToString:(__bridge NSString *)kSecAttrAccessGroup] ||
                [ks isEqualToString:(__bridge NSString *)kSecAttrAccessControl]) {
                continue;
            }
            id val = upd[ks];
            if (ig_isPlistSafeValue(val)) {
                entry[ks] = val;
            }
        }
        entry[(__bridge id)kSecAttrModificationDate] = now;
        updatedAny = YES;
    }

    if (updatedAny) {
        ig_vaultSaveLocked();
    }
    pthread_mutex_unlock(&gVaultLock);
    return updatedAny ? errSecSuccess : errSecItemNotFound;
}

static OSStatus hook_SecItemDelete(CFDictionaryRef query) {
    __sync_fetch_and_add(&gCntDel, 1);
    if (!orig_SecItemDelete) return errSecUnimplemented;
    NSDictionary *q = (__bridge NSDictionary *)query;
    if (!gCfgKeychain || !ig_isVaultHandledQuery(q)) {
        return orig_SecItemDelete(query);
    }

    pthread_mutex_lock(&gVaultLock);
    ig_vaultLoadLocked();

    NSMutableIndexSet *toRemove = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < gVaultItems.count; i++) {
        if (ig_entryMatchesQuery(gVaultItems[i], q)) {
            [toRemove addIndex:i];
        }
    }

    if (toRemove.count == 0) {
        pthread_mutex_unlock(&gVaultLock);
        return errSecItemNotFound;
    }

    [gVaultItems removeObjectsAtIndexes:toRemove];
    ig_vaultSaveLocked();
    pthread_mutex_unlock(&gVaultLock);
    return errSecSuccess;
}

#pragma mark - Keychain Setup

static void ig_configureKeychainIsolation(void) {
    orig_SecItemAdd = (OSStatus (*)(CFDictionaryRef, CFTypeRef *))dlsym(RTLD_DEFAULT, "SecItemAdd");
    orig_SecItemCopyMatching = (OSStatus (*)(CFDictionaryRef, CFTypeRef *))dlsym(RTLD_DEFAULT, "SecItemCopyMatching");
    orig_SecItemUpdate = (OSStatus (*)(CFDictionaryRef, CFDictionaryRef))dlsym(RTLD_DEFAULT, "SecItemUpdate");
    orig_SecItemDelete = (OSStatus (*)(CFDictionaryRef))dlsym(RTLD_DEFAULT, "SecItemDelete");

    if (!orig_SecItemAdd || !orig_SecItemCopyMatching || !orig_SecItemUpdate || !orig_SecItemDelete) {
        return;
    }

    // Discover real default access group once for realistic attribute reporting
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
    if (st == errSecSuccess && probeResult) {
        NSDictionary *dict = CFBridgingRelease(probeResult);
        if ([dict isKindOfClass:[NSDictionary class]]) {
            id ag = dict[(__bridge id)kSecAttrAccessGroup];
            if ([ag isKindOfClass:[NSString class]]) {
                gDefaultAccessGroup = (NSString *)ag;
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

    if (!gCfgKeychain) {
        return;
    }

    pthread_mutex_lock(&gVaultLock);
    ig_vaultLoadLocked();
    pthread_mutex_unlock(&gVaultLock);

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
    if (gCfgAppGroup && suitename.length > 0 && [suitename hasPrefix:@"group."] && ![suitename hasPrefix:@"group.com.apple."]) {
        NSString *privateSuite = [NSString stringWithFormat:@"local.%@.%@", gInstallID ?: @"iso", [suitename substringFromIndex:6]];
        return [self igiso_initWithSuiteName:privateSuite];
    }
    return [self igiso_initWithSuiteName:suitename];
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
    if (!gCfgAppGroup ||
        groupIdentifier.length == 0 ||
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
    return gDefaultAccessGroup ?: gRealBundleID ?: @"";
}

static id hook_ckInitReturnNil(__attribute__((ns_consumed)) id self, SEL _cmd, id a) {
    (void)self; (void)_cmd; (void)a;
    return nil;
}
static id hook_ckReturnNil2(id self, SEL _cmd, id a, id b) {
    (void)self; (void)_cmd; (void)a; (void)b;
    return nil;
}

static void ig_installCloudKitSideloadGuard(void) {
    if (!gCfgCloudKit) return;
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
    if (!gCfgKeychain || gDefaultAccessGroup.length == 0) return;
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
    if (gCfgAppGroup) {
        Method mGroup = class_getInstanceMethod([NSFileManager class],
                                                @selector(containerURLForSecurityApplicationGroupIdentifier:));
        if (mGroup) {
            orig_containerURLForAppGroup = (NSURL *(*)(id, SEL, NSString *))method_getImplementation(mGroup);
            method_setImplementation(mGroup, (IMP)hook_containerURLForAppGroup);
        }
        ig_swizzleInstanceMethod([NSUserDefaults class], @selector(initWithSuiteName:), @selector(igiso_initWithSuiteName:));
    }

    if (gCfgIDFV) {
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
    }

    ig_installCloudKitSideloadGuard();

    NSString *coreFwPath = [[NSBundle mainBundle].bundlePath
                            stringByAppendingPathComponent:@"Frameworks/InstagramAppCoreFramework.framework/InstagramAppCoreFramework"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:coreFwPath]) {
        dlopen(coreFwPath.UTF8String, RTLD_LAZY);
    }

    ig_swizzleMetaKeychainClassesIfLoaded();
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        (void)note;
        ig_swizzleMetaKeychainClassesIfLoaded();
        ig_installCloudKitSideloadGuard();
        if (gCfgIDFV) {
            Class lsLate = objc_getClass("LSApplicationWorkspace");
            if (lsLate) {
                Method mLate = class_getInstanceMethod(lsLate, @selector(deviceIdentifierForVendor));
                if (mLate) {
                    method_setImplementation(mLate, (IMP)hook_deviceIDFV);
                }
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
            ig_loadConfig();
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
            gIsoActive = (gCfgKeychain || gCfgAppGroup || gCfgIDFV || gCfgCloudKit);
        }
    });
}

+ (BOOL)isActive { return gIsoActive; }
+ (NSString *)installId { return gInstallID ?: @""; }
+ (NSString *)bundleId { return gRealBundleID ?: @""; }
+ (NSString *)keychainModeLabel { return gCfgKeychain ? @"SandboxVault" : @"OFF"; }
+ (NSString *)isolatedAccessGroup { return gDefaultAccessGroup ?: @""; }
+ (NSString *)isolatedIDFVString { return gIsolatedIDFV.UUIDString ?: @""; }
+ (NSUInteger)patchedKeychainSlots { return (NSUInteger)IGRebindGetPatchedSlotCount(); }

+ (NSString *)secTelemetrySummary {
    NSUInteger vaultCount = 0;
    pthread_mutex_lock(&gVaultLock);
    vaultCount = gVaultItems ? gVaultItems.count : 0;
    pthread_mutex_unlock(&gVaultLock);

    return [NSString stringWithFormat:@"AG: %@\nVault: %lu items | Sec A:%u C:%u U:%u D:%u",
            gDefaultAccessGroup.length > 0 ? gDefaultAccessGroup : @"(none)",
            (unsigned long)vaultCount,
            gCntAdd, gCntCopy, gCntUpd, gCntDel];
}

+ (BOOL)isKeychainEnabled { return gCfgKeychain; }
+ (void)setKeychainEnabled:(BOOL)enabled { gCfgKeychain = enabled; ig_saveConfig(); }

+ (BOOL)isAppGroupEnabled { return gCfgAppGroup; }
+ (void)setAppGroupEnabled:(BOOL)enabled { gCfgAppGroup = enabled; ig_saveConfig(); }

+ (BOOL)isIDFVEnabled { return gCfgIDFV; }
+ (void)setIDFVEnabled:(BOOL)enabled { gCfgIDFV = enabled; ig_saveConfig(); }

+ (BOOL)isCloudKitGuardEnabled { return gCfgCloudKit; }
+ (void)setCloudKitGuardEnabled:(BOOL)enabled { gCfgCloudKit = enabled; ig_saveConfig(); }

@end
