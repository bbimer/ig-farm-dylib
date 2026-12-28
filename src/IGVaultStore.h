//
//  IGVaultStore.h
//  IGFarm
//
//  REST API client and offline sandbox cache for acc-vault-bot synchronization.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface IGVaultGroup : NSObject
@property (nonatomic, assign) NSInteger groupId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) NSInteger total;
@property (nonatomic, assign) NSInteger freeCount;
@property (nonatomic, assign) NSInteger activeCount;
- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;
@end

@interface IGVaultAccount : NSObject
@property (nonatomic, assign) NSInteger accountId;
@property (nonatomic, assign) NSInteger groupId;
@property (nonatomic, copy) NSString *groupName;
@property (nonatomic, copy) NSString *login;
@property (nonatomic, copy) NSString *password;
@property (nonatomic, copy) NSString *totpSecret;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, copy) NSString *note;
@property (nonatomic, copy) NSString *cloneId;
@property (nonatomic, copy) NSString *cloneLabel;
@property (nonatomic, copy) NSString *verdict;
@property (nonatomic, assign) NSInteger followers;
@property (nonatomic, assign) NSInteger avgViews;
@property (nonatomic, assign) NSInteger maxViews;
@property (nonatomic, copy) NSString *bioUrl;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *usedTemplateIds;
- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;
@end

@interface IGVaultTemplate : NSObject
@property (nonatomic, assign) NSInteger templateId;
@property (nonatomic, copy) NSString *kind; // "caption" | "bio"
@property (nonatomic, copy) NSString *pack;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *hook;
@property (nonatomic, copy) NSString *body;
@property (nonatomic, copy) NSString *linkUrl;
@property (nonatomic, copy) NSString *linkTitle;
@property (nonatomic, assign) NSInteger useCount;
@property (nonatomic, assign) NSInteger claimedAccountId;
@property (nonatomic, copy) NSString *claimedByLogin;
- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;
@end

@interface IGVaultStore : NSObject

@property (nonatomic, copy) NSString *apiBaseURL;
@property (nonatomic, copy) NSString *accessKey;
@property (nonatomic, assign) NSInteger selectedGroupId;
@property (nonatomic, copy) NSString *selectedGroupName;
@property (nonatomic, copy) NSString *workspaceName;
@property (nonatomic, assign) NSInteger pinnedAccountId;
@property (nonatomic, copy) NSString *activeCaptionPack;

@property (nonatomic, assign, readonly) NSTimeInterval serverClockOffset;
@property (nonatomic, assign, readonly) NSTimeInterval lastSyncTimestamp;
@property (nonatomic, copy, readonly, nullable) NSString *lastSyncError;
@property (nonatomic, assign, readonly) BOOL isSyncing;
@property (nonatomic, assign, readonly) BOOL isConfigured;

@property (nonatomic, strong, readonly) NSArray<IGVaultGroup *> *groups;
@property (nonatomic, strong, readonly) NSArray<IGVaultAccount *> *accounts;
@property (nonatomic, strong, readonly) NSArray<IGVaultTemplate *> *captions;
@property (nonatomic, strong, readonly) NSArray<IGVaultTemplate *> *bios;

@property (nonatomic, copy, nullable) dispatch_block_t onStoreUpdated;
@property (nonatomic, copy, nullable) dispatch_block_t onClickerPresetsSynced;

+ (instancetype)sharedStore;

- (void)save;
- (void)reloadFromDisk;
- (void)disconnect;

// Parses IGF1:<base64url> connect token copied from acc-vault-bot.
- (BOOL)applyConnectToken:(NSString *)rawToken error:(NSError * _Nullable * _Nullable)error;
- (void)configureWithURL:(NSString *)url accessKey:(NSString *)key groupId:(NSInteger)groupId groupName:(NSString *)groupName;

- (nullable IGVaultAccount *)pinnedAccount;
- (nullable IGVaultTemplate *)bioForAccount:(nullable IGVaultAccount *)account;
- (NSArray<NSString *> *)captionPacks;
- (NSArray<IGVaultTemplate *> *)captionsForPack:(nullable NSString *)pack;
- (nullable IGVaultTemplate *)nextUnusedCaptionInPack:(nullable NSString *)pack forAccount:(nullable IGVaultAccount *)account;

// Network sync & mutations (completions always dispatched on main queue)
- (void)syncWithCompletion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion;
- (void)bindAccount:(IGVaultAccount *)account completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion;
- (void)unbindAccount:(IGVaultAccount *)account completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion;
- (void)updateAccount:(IGVaultAccount *)account
               status:(nullable NSString *)status
                 note:(nullable NSString *)note
           completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion;
- (void)swapAccountSlot:(IGVaultAccount *)account
            markOldDead:(BOOL)markOldDead
                oldNote:(nullable NSString *)oldNote
             completion:(nullable void (^)(BOOL ok, IGVaultAccount * _Nullable newAccount, NSString * _Nullable message))completion;
- (void)renameAccount:(IGVaultAccount *)account
              toLogin:(NSString *)newLogin
          bioTemplate:(nullable IGVaultTemplate *)bio
           completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion;
- (void)claimTemplate:(IGVaultTemplate *)tpl
           forAccount:(nullable IGVaultAccount *)account
              unclaim:(BOOL)unclaim
           completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion;
- (void)createTemplateKind:(NSString *)kind
                      pack:(NSString *)pack
                     title:(NSString *)title
                  username:(nullable NSString *)username
                      hook:(nullable NSString *)hook
                      body:(NSString *)body
                   linkUrl:(NSString *)linkUrl
                 linkTitle:(nullable NSString *)linkTitle
                completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion;
- (void)deleteTemplate:(IGVaultTemplate *)tpl
            completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion;
- (void)markTemplateUsed:(IGVaultTemplate *)tpl forAccount:(nullable IGVaultAccount *)account;

// Cloud AutoClicker presets & unified Master JSON config import
- (void)pushLocalClickerPresetsToCloudWithCompletion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion;
- (void)importMasterConfigJSON:(NSString *)jsonString
                    completion:(nullable void (^)(BOOL ok, NSString * _Nullable message))completion;

+ (NSString *)compactNumber:(NSInteger)num;
+ (NSString *)statusDisplayLabel:(NSString *)status;

@end

NS_ASSUME_NONNULL_END
