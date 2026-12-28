//
//  IGVaultStore.m
//  IGFarm
//

#import "IGVaultStore.h"
#import "IGIsolator.h"
#ifndef IGFARM_SAFE_MODE
#import "ACModels.h"
#endif
#import <math.h>
#import <stdlib.h>

static NSString *igv_str(NSDictionary *dict, NSString *key, NSString *fallback) {
    id val = dict[key];
    if ([val isKindOfClass:[NSString class]]) return (NSString *)val;
    if ([val isKindOfClass:[NSNumber class]]) return [(NSNumber *)val stringValue];
    return fallback;
}

static NSInteger igv_int(NSDictionary *dict, NSString *key, NSInteger fallback) {
    id val = dict[key];
    if ([val isKindOfClass:[NSNumber class]]) return [(NSNumber *)val integerValue];
    if ([val isKindOfClass:[NSString class]]) return [(NSString *)val integerValue];
    return fallback;
}

#pragma mark - IGVaultGroup

@implementation IGVaultGroup

- (NSDictionary *)toDictionary {
    return @{
        @"id": @(self.groupId),
        @"name": self.name ?: @"",
        @"total": @(self.total),
        @"free_cnt": @(self.freeCount),
        @"active_cnt": @(self.activeCount),
    };
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    IGVaultGroup *g = [[IGVaultGroup alloc] init];
    g.groupId = igv_int(dict, @"id", 0);
    g.name = igv_str(dict, @"name", @"");
    g.total = igv_int(dict, @"total", 0);
    g.freeCount = igv_int(dict, @"free_cnt", 0);
    g.activeCount = igv_int(dict, @"active_cnt", 0);
    return g.groupId > 0 ? g : nil;
}

@end

#pragma mark - IGVaultAccount

@implementation IGVaultAccount

- (instancetype)init {
    self = [super init];
    if (self) {
        _usedTemplateIds = [NSMutableSet set];
    }
    return self;
}

- (NSDictionary *)toDictionary {
    return @{
        @"id": @(self.accountId),
        @"group_id": @(self.groupId),
        @"group_name": self.groupName ?: @"",
        @"login": self.login ?: @"",
        @"password": self.password ?: @"",
        @"totp_secret": self.totpSecret ?: @"",
        @"status": self.status ?: @"free",
        @"note": self.note ?: @"",
        @"clone_id": self.cloneId ?: @"",
        @"clone_label": self.cloneLabel ?: @"",
        @"verdict": self.verdict ?: @"new",
        @"followers": @(self.followers),
        @"avg_views": @(self.avgViews),
        @"max_views": @(self.maxViews),
        @"bio_url": self.bioUrl ?: @"",
        @"used_template_ids": [self.usedTemplateIds allObjects] ?: @[],
    };
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    IGVaultAccount *a = [[IGVaultAccount alloc] init];
    a.accountId = igv_int(dict, @"id", 0);
    a.groupId = igv_int(dict, @"group_id", 0);
    a.groupName = igv_str(dict, @"group_name", @"");
    a.login = igv_str(dict, @"login", @"");
    a.password = igv_str(dict, @"password", @"");
    a.totpSecret = igv_str(dict, @"totp_secret", @"");
    a.status = igv_str(dict, @"status", @"free");
    a.note = igv_str(dict, @"note", @"");
    a.cloneId = igv_str(dict, @"clone_id", @"");
    a.cloneLabel = igv_str(dict, @"clone_label", @"");
    a.verdict = igv_str(dict, @"verdict", @"new");
    a.followers = igv_int(dict, @"followers", 0);
    a.avgViews = igv_int(dict, @"avg_views", 0);
    a.maxViews = igv_int(dict, @"max_views", 0);
    a.bioUrl = igv_str(dict, @"bio_url", @"");

    id usedRaw = dict[@"used_template_ids"];
    if ([usedRaw isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)usedRaw) {
            if ([item isKindOfClass:[NSNumber class]]) {
                [a.usedTemplateIds addObject:(NSNumber *)item];
            } else if ([item isKindOfClass:[NSString class]]) {
                [a.usedTemplateIds addObject:@([(NSString *)item integerValue])];
            }
        }
    }
    return a.accountId > 0 ? a : nil;
}

@end

#pragma mark - IGVaultTemplate

@implementation IGVaultTemplate

- (NSDictionary *)toDictionary {
    return @{
        @"id": @(self.templateId),
        @"kind": self.kind ?: @"caption",
        @"pack": self.pack ?: @"Общие",
        @"title": self.title ?: @"",
        @"username": self.username ?: @"",
        @"hook": self.hook ?: @"",
        @"body": self.body ?: @"",
        @"link_url": self.linkUrl ?: @"",
        @"link_title": self.linkTitle ?: @"",
        @"use_count": @(self.useCount),
        @"claimed_account_id": @(self.claimedAccountId),
        @"claimed_by_login": self.claimedByLogin ?: @"",
    };
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    IGVaultTemplate *t = [[IGVaultTemplate alloc] init];
    t.templateId = igv_int(dict, @"id", 0);
    t.kind = igv_str(dict, @"kind", @"caption");
    t.pack = igv_str(dict, @"pack", @"Общие");
    t.title = igv_str(dict, @"title", @"");
    t.username = igv_str(dict, @"username", @"");
    t.hook = igv_str(dict, @"hook", @"");
    t.body = igv_str(dict, @"body", @"");
    t.linkUrl = igv_str(dict, @"link_url", @"");
    t.linkTitle = igv_str(dict, @"link_title", @"");
    t.useCount = igv_int(dict, @"use_count", 0);
    t.claimedAccountId = igv_int(dict, @"claimed_account_id", 0);
    t.claimedByLogin = igv_str(dict, @"claimed_by_login", @"");
    return (t.templateId > 0 && (t.body.length > 0 || t.hook.length > 0)) ? t : nil;
}

@end

#pragma mark - IGVaultStore

@interface IGVaultStore ()
@property (nonatomic, assign, readwrite) NSTimeInterval serverClockOffset;
@property (nonatomic, assign, readwrite) NSTimeInterval lastSyncTimestamp;
@property (nonatomic, assign) NSInteger lastAppliedClickerTimestamp;
@property (nonatomic, copy, readwrite, nullable) NSString *lastSyncError;
@property (nonatomic, assign, readwrite) BOOL isSyncing;

@property (nonatomic, strong) NSMutableArray<IGVaultGroup *> *mGroups;
@property (nonatomic, strong) NSMutableArray<IGVaultAccount *> *mAccounts;
@property (nonatomic, strong) NSMutableArray<IGVaultTemplate *> *mCaptions;
@property (nonatomic, strong) NSMutableArray<IGVaultTemplate *> *mBios;
@property (nonatomic, strong) NSURLSession *urlSession;
@end

@implementation IGVaultStore

+ (instancetype)sharedStore {
    static IGVaultStore *store = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        store = [[IGVaultStore alloc] init];
    });
    return store;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _apiBaseURL = @"";
        _accessKey = @"";
        _selectedGroupId = 0;
        _selectedGroupName = @"Все группы";
        _workspaceName = @"";
        _pinnedAccountId = 0;
        _activeCaptionPack = @"";
        _mGroups = [NSMutableArray array];
        _mAccounts = [NSMutableArray array];
        _mCaptions = [NSMutableArray array];
        _mBios = [NSMutableArray array];

        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = 12.0;
        cfg.timeoutIntervalForResource = 20.0;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        _urlSession = [NSURLSession sessionWithConfiguration:cfg];

        [self reloadFromDisk];
    }
    return self;
}

- (BOOL)isConfigured {
    return (self.apiBaseURL.length > 0 && self.accessKey.length >= 8);
}

- (NSArray<IGVaultGroup *> *)groups { return [self.mGroups copy]; }
- (NSArray<IGVaultAccount *> *)accounts { return [self.mAccounts copy]; }
- (NSArray<IGVaultTemplate *> *)captions { return [self.mCaptions copy]; }
- (NSArray<IGVaultTemplate *> *)bios { return [self.mBios copy]; }

- (NSString *)storageFilePath {
    NSString *base = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/IGIsolator"];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:base]) {
        [fm createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *u = [NSURL fileURLWithPath:base isDirectory:YES];
        [u setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    }
    return [base stringByAppendingPathComponent:@"vault_state.json"];
}

- (NSString *)currentCloneId {
    NSString *cid = [IGIsolator installId];
    return cid.length > 0 ? cid : @"clone_local";
}

- (NSString *)currentCloneLabel {
    NSString *bid = [IGIsolator bundleId];
    if (bid.length == 0) return @"";
    NSArray<NSString *> *parts = [bid componentsSeparatedByString:@"."];
    return parts.lastObject ?: bid;
}

- (void)save {
    NSMutableArray *gArr = [NSMutableArray arrayWithCapacity:self.mGroups.count];
    for (IGVaultGroup *g in self.mGroups) [gArr addObject:[g toDictionary]];

    NSMutableArray *aArr = [NSMutableArray arrayWithCapacity:self.mAccounts.count];
    for (IGVaultAccount *a in self.mAccounts) [aArr addObject:[a toDictionary]];

    NSMutableArray *cArr = [NSMutableArray arrayWithCapacity:self.mCaptions.count];
    for (IGVaultTemplate *t in self.mCaptions) [cArr addObject:[t toDictionary]];

    NSMutableArray *bArr = [NSMutableArray arrayWithCapacity:self.mBios.count];
    for (IGVaultTemplate *t in self.mBios) [bArr addObject:[t toDictionary]];

    NSDictionary *root = @{
        @"api_base_url": self.apiBaseURL ?: @"",
        @"access_key": self.accessKey ?: @"",
        @"selected_group_id": @(self.selectedGroupId),
        @"selected_group_name": self.selectedGroupName ?: @"Все группы",
        @"workspace_name": self.workspaceName ?: @"",
        @"pinned_account_id": @(self.pinnedAccountId),
        @"active_caption_pack": self.activeCaptionPack ?: @"",
        @"server_clock_offset": @(self.serverClockOffset),
        @"last_sync_ts": @(self.lastSyncTimestamp),
        @"last_clicker_ts": @(self.lastAppliedClickerTimestamp),
        @"groups": gArr,
        @"accounts": aArr,
        @"captions": cArr,
        @"bios": bArr,
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:root options:0 error:nil];
    if (data) {
        [data writeToFile:[self storageFilePath]
                  options:(NSDataWritingAtomic | NSDataWritingFileProtectionNone)
                    error:nil];
    }
}

- (void)reloadFromDisk {
    NSData *data = [NSData dataWithContentsOfFile:[self storageFilePath]];
    if (data.length == 0) return;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *root = (NSDictionary *)parsed;

    self.apiBaseURL = igv_str(root, @"api_base_url", @"");
    self.accessKey = igv_str(root, @"access_key", @"");
    self.selectedGroupId = igv_int(root, @"selected_group_id", 0);
    self.selectedGroupName = igv_str(root, @"selected_group_name", @"Все группы");
    self.workspaceName = igv_str(root, @"workspace_name", @"");
    self.pinnedAccountId = igv_int(root, @"pinned_account_id", 0);
    self.activeCaptionPack = igv_str(root, @"active_caption_pack", @"");
    if ([root[@"server_clock_offset"] isKindOfClass:[NSNumber class]]) {
        self.serverClockOffset = [root[@"server_clock_offset"] doubleValue];
    }
    if ([root[@"last_sync_ts"] isKindOfClass:[NSNumber class]]) {
        self.lastSyncTimestamp = [root[@"last_sync_ts"] doubleValue];
    }
    self.lastAppliedClickerTimestamp = igv_int(root, @"last_clicker_ts", 0);

    [self.mGroups removeAllObjects];
    if ([root[@"groups"] isKindOfClass:[NSArray class]]) {
        for (id item in root[@"groups"]) {
            IGVaultGroup *g = [IGVaultGroup fromDictionary:item];
            if (g) [self.mGroups addObject:g];
        }
    }

    [self.mAccounts removeAllObjects];
    if ([root[@"accounts"] isKindOfClass:[NSArray class]]) {
        for (id item in root[@"accounts"]) {
            IGVaultAccount *a = [IGVaultAccount fromDictionary:item];
            if (a) [self.mAccounts addObject:a];
        }
    }

    [self.mCaptions removeAllObjects];
    if ([root[@"captions"] isKindOfClass:[NSArray class]]) {
        for (id item in root[@"captions"]) {
            IGVaultTemplate *t = [IGVaultTemplate fromDictionary:item];
            if (t) [self.mCaptions addObject:t];
        }
    }

    [self.mBios removeAllObjects];
    if ([root[@"bios"] isKindOfClass:[NSArray class]]) {
        for (id item in root[@"bios"]) {
            IGVaultTemplate *t = [IGVaultTemplate fromDictionary:item];
            if (t) [self.mBios addObject:t];
        }
    }
}

- (void)disconnect {
    self.apiBaseURL = @"";
    self.accessKey = @"";
    self.selectedGroupId = 0;
    self.selectedGroupName = @"Все группы";
    self.workspaceName = @"";
    self.pinnedAccountId = 0;
    self.activeCaptionPack = @"";
    self.lastSyncTimestamp = 0;
    self.lastSyncError = nil;
    [self.mGroups removeAllObjects];
    [self.mAccounts removeAllObjects];
    [self.mCaptions removeAllObjects];
    [self.mBios removeAllObjects];
    [self save];
    [self notifyUpdated];
}

- (void)notifyUpdated {
    dispatch_block_t cb = self.onStoreUpdated;
    if (!cb) return;
    if ([NSThread isMainThread]) {
        cb();
    } else {
        dispatch_async(dispatch_get_main_queue(), cb);
    }
}

#pragma mark - Connect Token & Configuration

- (NSString *)normalizeURL:(NSString *)raw {
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    while ([s hasSuffix:@"/"]) {
        s = [s substringToIndex:s.length - 1];
    }
    if (s.length > 0 && ![s hasPrefix:@"https://"] && ![s hasPrefix:@"http://"]) {
        s = [@"https://" stringByAppendingString:s];
    }
    return s;
}

- (void)configureWithURL:(NSString *)url accessKey:(NSString *)key groupId:(NSInteger)groupId groupName:(NSString *)groupName {
    self.apiBaseURL = [self normalizeURL:url];
    self.accessKey = [[key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] uppercaseString];
    self.selectedGroupId = MAX(0, groupId);
    self.selectedGroupName = groupName.length > 0 ? groupName : (groupId > 0 ? [NSString stringWithFormat:@"Группа #%ld", (long)groupId] : @"Все группы");
    self.lastSyncError = nil;
    [self save];
    [self notifyUpdated];
}

- (BOOL)applyConnectToken:(NSString *)rawToken error:(NSError * _Nullable * _Nullable)error {
    NSString *trimmed = [rawToken stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![trimmed hasPrefix:@"IGF1:"]) {
        if (error) {
            *error = [NSError errorWithDomain:@"IGVaultStore" code:1 userInfo:@{
                NSLocalizedDescriptionKey: @"В буфере нет токена IGF1:... (скопируй его из бота)"
            }];
        }
        return NO;
    }

    NSString *b64url = [[trimmed substringFromIndex:5] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableString *b64 = [[b64url stringByReplacingOccurrencesOfString:@"-" withString:@"+"] mutableCopy];
    [b64 replaceOccurrencesOfString:@"_" withString:@"/" options:0 range:NSMakeRange(0, b64.length)];
    while (b64.length % 4 != 0) {
        [b64 appendString:@"="];
    }

    NSData *decoded = [[NSData alloc] initWithBase64EncodedString:b64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
    if (decoded.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"IGVaultStore" code:2 userInfo:@{
                NSLocalizedDescriptionKey: @"Поврежденный токен IGF1 (ошибка base64)"
            }];
        }
        return NO;
    }

    id obj = [NSJSONSerialization JSONObjectWithData:decoded options:0 error:nil];
    if (![obj isKindOfClass:[NSDictionary class]]) {
        if (error) {
            *error = [NSError errorWithDomain:@"IGVaultStore" code:3 userInfo:@{
                NSLocalizedDescriptionKey: @"Поврежденный токен IGF1 (ошибка JSON)"
            }];
        }
        return NO;
    }

    NSDictionary *dict = (NSDictionary *)obj;
    NSString *url = [self normalizeURL:igv_str(dict, @"u", @"")];
    NSString *key = [igv_str(dict, @"k", @"") uppercaseString];
    NSInteger gid = igv_int(dict, @"g", 0);
    NSString *gname = igv_str(dict, @"gn", @"");

    if (url.length == 0 || key.length < 8) {
        if (error) {
            *error = [NSError errorWithDomain:@"IGVaultStore" code:4 userInfo:@{
                NSLocalizedDescriptionKey: @"В токене отсутствует URL или ключ"
            }];
        }
        return NO;
    }

    [self configureWithURL:url accessKey:key groupId:gid groupName:gname];
    return YES;
}

#pragma mark - Queries & Helpers

- (nullable IGVaultAccount *)pinnedAccount {
    NSString *myClone = [self currentCloneId];
    if (self.pinnedAccountId > 0) {
        for (IGVaultAccount *a in self.mAccounts) {
            if (a.accountId == self.pinnedAccountId) return a;
        }
    }
    for (IGVaultAccount *a in self.mAccounts) {
        if (a.cloneId.length > 0 && [a.cloneId isEqualToString:myClone]) {
            self.pinnedAccountId = a.accountId;
            return a;
        }
    }
    return nil;
}

- (nullable IGVaultTemplate *)bioForAccount:(nullable IGVaultAccount *)account {
    if (self.mBios.count == 0) return nil;
    if (account) {
        for (IGVaultTemplate *b in self.mBios) {
            if (b.claimedAccountId == account.accountId) return b;
        }
        // Also match if username already matches account.login
        NSString *low = [account.login lowercaseString];
        for (IGVaultTemplate *b in self.mBios) {
            if (b.username.length > 0 && [[b.username lowercaseString] isEqualToString:low]) {
                return b;
            }
        }
    }
    for (IGVaultTemplate *b in self.mBios) {
        if (b.claimedAccountId == 0) return b;
    }
    return self.mBios.firstObject;
}

- (NSArray<NSString *> *)captionPacks {
    NSMutableOrderedSet<NSString *> *set = [NSMutableOrderedSet orderedSet];
    for (IGVaultTemplate *t in self.mCaptions) {
        if (t.pack.length > 0) [set addObject:t.pack];
    }
    return [set array];
}

- (NSArray<IGVaultTemplate *> *)captionsForPack:(nullable NSString *)pack {
    if (pack.length == 0) return [self.mCaptions copy];
    NSMutableArray<IGVaultTemplate *> *out = [NSMutableArray array];
    for (IGVaultTemplate *t in self.mCaptions) {
        if ([t.pack isEqualToString:pack]) [out addObject:t];
    }
    return out;
}

- (nullable IGVaultTemplate *)nextUnusedCaptionInPack:(nullable NSString *)pack forAccount:(nullable IGVaultAccount *)account {
    NSArray<IGVaultTemplate *> *pool = [self captionsForPack:pack];
    if (pool.count == 0) pool = [self.mCaptions copy];
    if (pool.count == 0) return nil;

    NSMutableArray<IGVaultTemplate *> *unused = [NSMutableArray array];
    for (IGVaultTemplate *t in pool) {
        if (!account || ![account.usedTemplateIds containsObject:@(t.templateId)]) {
            [unused addObject:t];
        }
    }
    if (unused.count > 0) {
        return unused[arc4random_uniform((uint32_t)unused.count)];
    }
    return pool[arc4random_uniform((uint32_t)pool.count)];
}

+ (NSString *)compactNumber:(NSInteger)num {
    if (num <= 0) return @"0";
    if (num < 1000) return [NSString stringWithFormat:@"%ld", (long)num];
    if (num < 100000) {
        NSString *s = [NSString stringWithFormat:@"%.1fk", (double)num / 1000.0];
        return [s stringByReplacingOccurrencesOfString:@".0k" withString:@"k"];
    }
    if (num < 1000000) {
        return [NSString stringWithFormat:@"%ldk", (long)llround((double)num / 1000.0)];
    }
    NSString *m = [NSString stringWithFormat:@"%.1fM", (double)num / 1000000.0];
    return [m stringByReplacingOccurrencesOfString:@".0M" withString:@"M"];
}

+ (NSString *)statusDisplayLabel:(NSString *)status {
    if ([status isEqualToString:@"free"]) return @"свободен";
    if ([status isEqualToString:@"active"]) return @"в работе";
    if ([status isEqualToString:@"issued"]) return @"выдан";
    if ([status isEqualToString:@"dead"]) return @"мертв";
    return status ?: @"";
}

#pragma mark - HTTP Helper

- (void)performRequestMethod:(NSString *)method
                        path:(NSString *)path
                    jsonBody:(nullable NSDictionary *)body
                  completion:(void (^)(NSDictionary * _Nullable json, NSString * _Nullable errorMessage))completion {
    if (!self.isConfigured) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, @"Сервер не настроен");
        });
        return;
    }

    NSString *fullURL = [NSString stringWithFormat:@"%@%@", self.apiBaseURL, path];
    NSURL *url = [NSURL URLWithString:fullURL];
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, @"Некорректный URL сервера");
        });
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = method;
    [req setValue:self.accessKey forHTTPHeaderField:@"X-Vault-Key"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (body) {
        [req setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    }

    NSURLSessionDataTask *task = [self.urlSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (err) {
                NSString *msg = err.localizedDescription ?: @"Нет связи с VPS";
                if (err.code == NSURLErrorAppTransportSecurityRequiresSecureConnection) {
                    msg = @"iOS ATS требует HTTPS (настрой Caddy на VPS)";
                }
                if (completion) completion(nil, msg);
                return;
            }
            NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
            NSInteger code = http ? http.statusCode : 0;
            id parsed = data.length > 0 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            NSDictionary *json = [parsed isKindOfClass:[NSDictionary class]] ? (NSDictionary *)parsed : nil;

            if (code == 401) {
                if (completion) completion(nil, @"Неверный или заблокированный ключ");
                return;
            }
            if (code < 200 || code >= 300 || !json) {
                NSString *srvErr = json ? igv_str(json, @"error", @"") : @"";
                if (srvErr.length == 0) srvErr = [NSString stringWithFormat:@"Ошибка HTTP %ld", (long)code];
                if (completion) completion(nil, srvErr);
                return;
            }
            if (completion) completion(json, nil);
        });
    }];
    [task resume];
}

#pragma mark - Sync & Mutations

- (void)replaceAccountInLocalList:(IGVaultAccount *)updated {
    if (!updated) return;
    for (NSUInteger i = 0; i < self.mAccounts.count; i++) {
        if (self.mAccounts[i].accountId == updated.accountId) {
            self.mAccounts[i] = updated;
            return;
        }
    }
    [self.mAccounts addObject:updated];
}

- (void)syncWithCompletion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion {
    if (!self.isConfigured) {
        if (completion) completion(NO, @"Подключи VPS токен IGF1:...");
        return;
    }
    if (self.isSyncing) {
        if (completion) completion(NO, @"Синхронизация уже идет");
        return;
    }

    self.isSyncing = YES;
    [self notifyUpdated];

    NSString *cid = [[self currentCloneId] stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]] ?: @"";
    NSString *path = [NSString stringWithFormat:@"/api/v1/sync?group_id=%ld&clone_id=%@", (long)self.selectedGroupId, cid];

    __weak typeof(self) weakSelf = self;
    [self performRequestMethod:@"GET" path:path jsonBody:nil completion:^(NSDictionary *json, NSString *errorMessage) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.isSyncing = NO;

        if (errorMessage || !json || ![json[@"ok"] boolValue]) {
            self.lastSyncError = errorMessage ?: igv_str(json ?: @{}, @"error", @"Ошибка синхронизации");
            [self notifyUpdated];
            if (completion) completion(NO, self.lastSyncError);
            return;
        }

        NSInteger srvTime = igv_int(json, @"server_time", 0);
        if (srvTime > 1000000000) {
            NSTimeInterval localNow = [[NSDate date] timeIntervalSince1970];
            NSTimeInterval diff = (NSTimeInterval)srvTime - localNow;
            // Only apply offset when drift > 2s to avoid jitter
            self.serverClockOffset = (fabs(diff) > 2.0) ? diff : 0.0;
        }

        if ([json[@"workspace"] isKindOfClass:[NSDictionary class]]) {
            self.workspaceName = igv_str(json[@"workspace"], @"name", self.workspaceName);
        }

        self.selectedGroupId = igv_int(json, @"selected_group_id", self.selectedGroupId);

        [self.mGroups removeAllObjects];
        if ([json[@"groups"] isKindOfClass:[NSArray class]]) {
            for (id item in json[@"groups"]) {
                IGVaultGroup *g = [IGVaultGroup fromDictionary:item];
                if (g) [self.mGroups addObject:g];
            }
        }

        if (self.selectedGroupId > 0) {
            for (IGVaultGroup *g in self.mGroups) {
                if (g.groupId == self.selectedGroupId) {
                    self.selectedGroupName = g.name;
                    break;
                }
            }
        } else {
            self.selectedGroupName = @"Все группы";
        }

        [self.mAccounts removeAllObjects];
        NSString *myClone = [self currentCloneId];
        NSInteger serverPinnedId = 0;
        if ([json[@"accounts"] isKindOfClass:[NSArray class]]) {
            for (id item in json[@"accounts"]) {
                IGVaultAccount *a = [IGVaultAccount fromDictionary:item];
                if (a) {
                    [self.mAccounts addObject:a];
                    if ([a.cloneId isEqualToString:myClone]) {
                        serverPinnedId = a.accountId;
                    }
                }
            }
        }
        if (serverPinnedId > 0) {
            self.pinnedAccountId = serverPinnedId;
        } else if (self.pinnedAccountId > 0) {
            // Check if previously pinned account still exists
            BOOL stillHere = NO;
            for (IGVaultAccount *a in self.mAccounts) {
                if (a.accountId == self.pinnedAccountId) {
                    stillHere = YES;
                    break;
                }
            }
            if (!stillHere) self.pinnedAccountId = 0;
        }

        [self.mCaptions removeAllObjects];
        [self.mBios removeAllObjects];
        NSDictionary *tpls = [json[@"templates"] isKindOfClass:[NSDictionary class]] ? json[@"templates"] : nil;
        if ([tpls[@"captions"] isKindOfClass:[NSArray class]]) {
            for (id item in tpls[@"captions"]) {
                IGVaultTemplate *t = [IGVaultTemplate fromDictionary:item];
                if (t) [self.mCaptions addObject:t];
            }
        }
        if ([tpls[@"bios"] isKindOfClass:[NSArray class]]) {
            for (id item in tpls[@"bios"]) {
                IGVaultTemplate *t = [IGVaultTemplate fromDictionary:item];
                if (t) [self.mBios addObject:t];
            }
        }

#ifndef IGFARM_SAFE_MODE
        // Auto-apply cloud AutoClicker presets when updated on VPS
        NSDictionary *clk = [json[@"clicker"] isKindOfClass:[NSDictionary class]] ? json[@"clicker"] : nil;
        if (clk) {
            NSInteger clkUpdated = igv_int(clk, @"updated_at", 0);
            NSArray *clkPresets = [clk[@"presets"] isKindOfClass:[NSArray class]] ? clk[@"presets"] : nil;
            if (clkPresets.count > 0 && clkUpdated > self.lastAppliedClickerTimestamp) {
                NSString *actName = igv_str(clk, @"active_preset", @"");
                NSInteger applied = [[ACPresetStore sharedStore] applyCloudPresetsArray:clkPresets activePresetName:actName];
                if (applied > 0) {
                    self.lastAppliedClickerTimestamp = clkUpdated;
                    if (self.onClickerPresetsSynced) {
                        self.onClickerPresetsSynced();
                    }
                }
            }
        }
#endif

        self.lastSyncTimestamp = [[NSDate date] timeIntervalSince1970];
        self.lastSyncError = nil;
        [self save];
        [self notifyUpdated];
        if (completion) {
            completion(YES, [NSString stringWithFormat:@"Синхр.: %lu акк, %lu опис.",
                             (unsigned long)self.mAccounts.count,
                             (unsigned long)self.mCaptions.count]);
        }
    }];
}

- (void)bindAccount:(IGVaultAccount *)account completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion {
    if (!account) return;
    NSString *myClone = [self currentCloneId];
    NSString *myLabel = [self currentCloneLabel];

    // Optimistic local update so UI feels instantaneous
    for (IGVaultAccount *a in self.mAccounts) {
        if ([a.cloneId isEqualToString:myClone] && a.accountId != account.accountId) {
            a.cloneId = @"";
            a.cloneLabel = @"";
        }
    }
    account.cloneId = myClone;
    account.cloneLabel = myLabel;
    if ([account.status isEqualToString:@"free"]) {
        account.status = @"active";
    }
    self.pinnedAccountId = account.accountId;
    [self save];
    [self notifyUpdated];

    NSString *path = [NSString stringWithFormat:@"/api/v1/accounts/%ld/bind", (long)account.accountId];
    NSDictionary *body = @{@"clone_id": myClone, @"clone_label": myLabel, @"mark_active": @YES};

    __weak typeof(self) weakSelf = self;
    [self performRequestMethod:@"POST" path:path jsonBody:body completion:^(NSDictionary *json, NSString *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (err || ![json[@"ok"] boolValue]) {
            if (completion) completion(NO, err ?: @"Локально закреплено (оффлайн)");
            return;
        }
        IGVaultAccount *fresh = [IGVaultAccount fromDictionary:json[@"account"]];
        if (fresh) {
            [self replaceAccountInLocalList:fresh];
            self.pinnedAccountId = fresh.accountId;
            [self save];
            [self notifyUpdated];
        }
        if (completion) completion(YES, [NSString stringWithFormat:@"Закреплен: @%@", account.login]);
    }];
}

- (void)unbindAccount:(IGVaultAccount *)account completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion {
    if (!account) return;
    NSString *myClone = [self currentCloneId];
    if ([account.cloneId isEqualToString:myClone]) {
        account.cloneId = @"";
        account.cloneLabel = @"";
    }
    if (self.pinnedAccountId == account.accountId) {
        self.pinnedAccountId = 0;
    }
    [self save];
    [self notifyUpdated];

    NSString *path = [NSString stringWithFormat:@"/api/v1/accounts/%ld/unbind", (long)account.accountId];
    [self performRequestMethod:@"POST" path:path jsonBody:@{@"clone_id": myClone} completion:^(NSDictionary *json, NSString *err) {
        if (completion) completion(err == nil, err ?: @"Слот отвязан");
    }];
}

- (void)updateAccount:(IGVaultAccount *)account
               status:(nullable NSString *)status
                 note:(nullable NSString *)note
           completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion {
    if (!account) return;
    NSMutableDictionary *body = [NSMutableDictionary dictionary];
    if (status.length > 0) {
        body[@"status"] = status;
        account.status = status;
        if ([status isEqualToString:@"dead"]) {
            account.cloneId = @"";
            account.cloneLabel = @"";
        }
    }
    if (note != nil) {
        body[@"note"] = note;
        account.note = note;
    }
    [self save];
    [self notifyUpdated];

    NSString *path = [NSString stringWithFormat:@"/api/v1/accounts/%ld/status", (long)account.accountId];
    __weak typeof(self) weakSelf = self;
    [self performRequestMethod:@"POST" path:path jsonBody:body completion:^(NSDictionary *json, NSString *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (err || ![json[@"ok"] boolValue]) {
            if (completion) completion(NO, err ?: @"Ошибка обновления статуса");
            return;
        }
        IGVaultAccount *fresh = [IGVaultAccount fromDictionary:json[@"account"]];
        if (fresh) {
            [self replaceAccountInLocalList:fresh];
            [self save];
            [self notifyUpdated];
        }
        if (completion) completion(YES, @"Сохранено");
    }];
}

- (void)swapAccountSlot:(IGVaultAccount *)account
            markOldDead:(BOOL)markOldDead
                oldNote:(nullable NSString *)oldNote
             completion:(nullable void (^)(BOOL ok, IGVaultAccount * _Nullable newAccount, NSString * _Nullable message))completion {
    if (!account) return;
    NSString *path = [NSString stringWithFormat:@"/api/v1/accounts/%ld/swap", (long)account.accountId];
    NSMutableDictionary *body = [@{
        @"clone_id": [self currentCloneId],
        @"clone_label": [self currentCloneLabel],
        @"mark_old_dead": @(markOldDead),
    } mutableCopy];
    if (oldNote.length > 0) {
        body[@"old_note"] = oldNote;
    }

    __weak typeof(self) weakSelf = self;
    [self performRequestMethod:@"POST" path:path jsonBody:body completion:^(NSDictionary *json, NSString *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (err || !json) {
            if (completion) completion(NO, nil, err ?: @"Нет связи с сервером");
            return;
        }
        if (markOldDead) {
            account.status = @"dead";
        }
        if (oldNote.length > 0) {
            account.note = account.note.length > 0
                ? [NSString stringWithFormat:@"%@ | %@", account.note, oldNote]
                : oldNote;
        }
        account.cloneId = @"";
        account.cloneLabel = @"";

        if (![json[@"ok"] boolValue]) {
            self.pinnedAccountId = 0;
            [self save];
            [self notifyUpdated];
            NSString *msg = igv_str(json, @"error", @"Нет свободных аккаунтов для замены");
            if (completion) completion(NO, nil, msg);
            return;
        }

        IGVaultAccount *fresh = [IGVaultAccount fromDictionary:json[@"account"]];
        if (fresh) {
            [self replaceAccountInLocalList:fresh];
            self.pinnedAccountId = fresh.accountId;
            [self save];
            [self notifyUpdated];
            if (completion) completion(YES, fresh, [NSString stringWithFormat:@"Замена: @%@", fresh.login]);
        } else {
            if (completion) completion(NO, nil, @"Сервер не вернул новый аккаунт");
        }
    }];
}

- (void)renameAccount:(IGVaultAccount *)account
              toLogin:(NSString *)newLogin
          bioTemplate:(nullable IGVaultTemplate *)bio
           completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion {
    if (!account) return;
    NSString *clean = [[newLogin stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                       stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"@"]];
    if (clean.length == 0) {
        if (completion) completion(NO, @"Пустой логин");
        return;
    }
    NSString *path = [NSString stringWithFormat:@"/api/v1/accounts/%ld/rename", (long)account.accountId];
    NSMutableDictionary *body = [@{@"login": clean} mutableCopy];
    if (bio && bio.templateId > 0) {
        body[@"bio_template_id"] = @(bio.templateId);
    }

    __weak typeof(self) weakSelf = self;
    [self performRequestMethod:@"POST" path:path jsonBody:body completion:^(NSDictionary *json, NSString *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (err || ![json[@"ok"] boolValue]) {
            if (completion) completion(NO, err ?: @"Ошибка смены ника");
            return;
        }
        IGVaultAccount *fresh = [IGVaultAccount fromDictionary:json[@"account"]];
        if (fresh) {
            [self replaceAccountInLocalList:fresh];
        } else {
            account.login = clean;
        }
        if (bio) {
            for (IGVaultTemplate *b in self.mBios) {
                if (b.claimedAccountId == account.accountId && b.templateId != bio.templateId) {
                    b.claimedAccountId = 0;
                    b.claimedByLogin = @"";
                }
            }
            bio.claimedAccountId = account.accountId;
            bio.claimedByLogin = clean;
        }
        [self save];
        [self notifyUpdated];
        if (completion) completion(YES, [NSString stringWithFormat:@"Логин в боте обновлен -> @%@", clean]);
    }];
}

- (void)claimTemplate:(IGVaultTemplate *)tpl
           forAccount:(nullable IGVaultAccount *)account
              unclaim:(BOOL)unclaim
           completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion {
    if (!tpl) return;
    NSString *path = [NSString stringWithFormat:@"/api/v1/templates/%ld/claim", (long)tpl.templateId];
    NSMutableDictionary *body = [@{@"unclaim": @(unclaim)} mutableCopy];
    if (!unclaim && account) {
        body[@"account_id"] = @(account.accountId);
    }

    __weak typeof(self) weakSelf = self;
    [self performRequestMethod:@"POST" path:path jsonBody:body completion:^(NSDictionary *json, NSString *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (err || ![json[@"ok"] boolValue]) {
            if (completion) completion(NO, err ?: @"Ошибка бронирования профиля");
            return;
        }
        if (unclaim) {
            tpl.claimedAccountId = 0;
            tpl.claimedByLogin = @"";
        } else if (account) {
            for (IGVaultTemplate *b in self.mBios) {
                if (b.claimedAccountId == account.accountId && b.templateId != tpl.templateId) {
                    b.claimedAccountId = 0;
                    b.claimedByLogin = @"";
                }
            }
            tpl.claimedAccountId = account.accountId;
            tpl.claimedByLogin = account.login;
            tpl.useCount += 1;
        }
        [self save];
        [self notifyUpdated];
        if (completion) completion(YES, unclaim ? @"Профиль освобожден" : [NSString stringWithFormat:@"Профиль занят за @%@", account.login]);
    }];
}

- (void)createTemplateKind:(NSString *)kind
                      pack:(NSString *)pack
                     title:(NSString *)title
                  username:(nullable NSString *)username
                      hook:(nullable NSString *)hook
                      body:(NSString *)body
                   linkUrl:(NSString *)linkUrl
                 linkTitle:(nullable NSString *)linkTitle
                completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion {
    NSDictionary *payload = @{
        @"kind": kind ?: @"caption",
        @"pack": pack.length > 0 ? pack : @"Общие",
        @"title": title ?: @"",
        @"username": username ?: @"",
        @"hook": hook ?: @"",
        @"body": body ?: @"",
        @"link_url": linkUrl ?: @"",
        @"link_title": linkTitle ?: @"",
    };
    __weak typeof(self) weakSelf = self;
    [self performRequestMethod:@"POST" path:@"/api/v1/templates" jsonBody:payload completion:^(NSDictionary *json, NSString *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (err || ![json[@"ok"] boolValue]) {
            if (completion) completion(NO, err ?: @"Ошибка сохранения шаблона");
            return;
        }
        IGVaultTemplate *tpl = [IGVaultTemplate fromDictionary:json[@"template"]];
        if (tpl) {
            if ([tpl.kind isEqualToString:@"bio"]) {
                [self.mBios addObject:tpl];
            } else {
                [self.mCaptions addObject:tpl];
            }
            [self save];
            [self notifyUpdated];
        }
        if (completion) completion(YES, @"Шаблон добавлен");
    }];
}

- (void)deleteTemplate:(IGVaultTemplate *)tpl completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion {
    if (!tpl) return;
    NSString *path = [NSString stringWithFormat:@"/api/v1/templates/%ld", (long)tpl.templateId];
    __weak typeof(self) weakSelf = self;
    [self performRequestMethod:@"DELETE" path:path jsonBody:nil completion:^(NSDictionary *json, NSString *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (err || ![json[@"ok"] boolValue]) {
            if (completion) completion(NO, err ?: @"Ошибка удаления");
            return;
        }
        [self.mCaptions removeObject:tpl];
        [self.mBios removeObject:tpl];
        [self save];
        [self notifyUpdated];
        if (completion) completion(YES, @"Удалено");
    }];
}

- (void)markTemplateUsed:(IGVaultTemplate *)tpl forAccount:(nullable IGVaultAccount *)account {
    if (!tpl) return;
    tpl.useCount += 1;
    if (account) {
        [account.usedTemplateIds addObject:@(tpl.templateId)];
    }
    [self save];
    [self notifyUpdated];

    if (!self.isConfigured) return;
    NSString *path = [NSString stringWithFormat:@"/api/v1/templates/%ld/use", (long)tpl.templateId];
    NSDictionary *body = account ? @{@"account_id": @(account.accountId)} : @{};
    [self performRequestMethod:@"POST" path:path jsonBody:body completion:^(NSDictionary *json, NSString *err) {
        (void)json; (void)err;
    }];
}

- (void)pushLocalClickerPresetsToCloudWithCompletion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion {
#ifdef IGFARM_SAFE_MODE
    if (completion) completion(NO, @"Безопасная сборка: автокликер вырезан");
    return;
#else
    if (!self.isConfigured) {
        if (completion) completion(NO, @"Сначала подключи VPS во вкладке Связь");
        return;
    }
    ACPresetStore *pStore = [ACPresetStore sharedStore];
    NSArray<NSDictionary *> *arr = [pStore exportAllPresetsArray];
    if (arr.count == 0) {
        if (completion) completion(NO, @"Нет схем для отправки");
        return;
    }
    NSDictionary *payload = @{
        @"presets": arr,
        @"active_preset": pStore.activePreset.name ?: @"",
    };
    __weak typeof(self) weakSelf = self;
    [self performRequestMethod:@"POST" path:@"/api/v1/clicker" jsonBody:payload completion:^(NSDictionary *json, NSString *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (err || ![json[@"ok"] boolValue]) {
            if (completion) completion(NO, err ?: @"Ошибка отправки схем");
            return;
        }
        NSDictionary *clk = [json[@"clicker"] isKindOfClass:[NSDictionary class]] ? json[@"clicker"] : nil;
        if (clk) {
            self.lastAppliedClickerTimestamp = igv_int(clk, @"updated_at", self.lastAppliedClickerTimestamp);
            [self save];
        }
        if (completion) {
            completion(YES, [NSString stringWithFormat:@"Отправлено %lu схем на все клоны", (unsigned long)arr.count]);
        }
    }];
#endif
}

- (void)importMasterConfigJSON:(NSString *)jsonString
                    completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion {
    NSString *trimmed = [jsonString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        if (completion) completion(NO, @"Буфер обмена пуст");
        return;
    }
    NSData *data = [trimmed dataUsingEncoding:NSUTF8StringEncoding];
    NSError *parseErr = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseErr];
    if (![obj isKindOfClass:[NSDictionary class]]) {
        if (completion) completion(NO, @"В буфере нет валидного JSON объекта { ... }");
        return;
    }
    NSDictionary *payload = (NSDictionary *)obj;

    // Optional connection bootstrap inside JSON
    NSString *rawURL = igv_str(payload, @"api_url", @"");
    NSString *rawKey = igv_str(payload, @"access_key", igv_str(payload, @"key", @""));
    if (rawURL.length > 0 && rawKey.length >= 8) {
        NSInteger gid = igv_int(payload, @"group_id", self.selectedGroupId);
        NSString *gname = igv_str(payload, @"group_name", self.selectedGroupName);
        [self configureWithURL:rawURL accessKey:rawKey groupId:gid groupName:gname];
    }

    NSInteger appliedLocal = 0;
#ifndef IGFARM_SAFE_MODE
    // Apply clicker presets locally right away if present
    NSArray *localPresets = nil;
    if ([payload[@"clicker_presets"] isKindOfClass:[NSArray class]]) {
        localPresets = payload[@"clicker_presets"];
    } else if ([payload[@"presets"] isKindOfClass:[NSArray class]]) {
        localPresets = payload[@"presets"];
    } else if ([payload[@"actions"] isKindOfClass:[NSArray class]]) {
        localPresets = @[payload];
    }
    if (localPresets.count > 0) {
        NSString *actName = igv_str(payload, @"active_preset", @"");
        appliedLocal = [[ACPresetStore sharedStore] applyCloudPresetsArray:localPresets activePresetName:actName];
        if (appliedLocal > 0 && self.onClickerPresetsSynced) {
            self.onClickerPresetsSynced();
        }
    }
#endif

    if (!self.isConfigured) {
        if (appliedLocal > 0) {
            if (completion) completion(YES, [NSString stringWithFormat:@"Импортировано %ld схем локально", (long)appliedLocal]);
        } else {
            if (completion) completion(NO, @"Сначала подключи VPS (или добавь api_url и access_key в JSON)");
        }
        return;
    }

    __weak typeof(self) weakSelf = self;
    [self performRequestMethod:@"POST" path:@"/api/v1/config/import" jsonBody:payload completion:^(NSDictionary *json, NSString *err) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (err || ![json[@"ok"] boolValue]) {
            if (completion) completion(NO, err ?: @"Ошибка импорта конфига на VPS");
            return;
        }
        NSDictionary *sum = [json[@"summary"] isKindOfClass:[NSDictionary class]] ? json[@"summary"] : @{};
        NSInteger accAdd = igv_int(sum, @"accounts_added", 0);
        NSInteger capAdd = igv_int(sum, @"captions_added", 0);
        NSInteger bioAdd = igv_int(sum, @"bios_added", 0);
        NSInteger clkCnt = igv_int(sum, @"clicker_presets", appliedLocal);

        [self syncWithCompletion:^(BOOL ok, NSString *msg) {
            (void)ok; (void)msg;
            if (completion) {
#ifdef IGFARM_SAFE_MODE
                (void)clkCnt;
                completion(YES, [NSString stringWithFormat:@"JSON ОК: +%ld акк, +%ld опис, +%ld bio",
                                 (long)accAdd, (long)capAdd, (long)bioAdd]);
#else
                completion(YES, [NSString stringWithFormat:@"JSON ОК: +%ld акк, +%ld опис, +%ld bio, %ld схем",
                                 (long)accAdd, (long)capAdd, (long)bioAdd, (long)clkCnt]);
#endif
            }
        }];
    }];
}

@end
