//
//  ACModels.m
//  SimpleAutoClicker
//

#import "ACModels.h"
#import "IGIsolator.h"
#import <UIKit/UIKit.h>

static inline CGFloat ACClamp(CGFloat v, CGFloat minV, CGFloat maxV) {
    if (v < minV) return minV;
    if (v > maxV) return maxV;
    return v;
}

#pragma mark - ACActionItem

@implementation ACActionItem

- (instancetype)init {
    self = [super init];
    if (self) {
        _itemId = [[NSUUID UUID] UUIDString];
        _type = ACActionTypeTap;
        _isEnabled = YES;
        _startRelX = 0.5;
        _startRelY = 0.5;
        _endRelX = 0.5;
        _endRelY = 0.35;
        _postDelay = 0.0; // inherit globalInterval
        _duration = 0.035;
        _repeatCount = 1;
    }
    return self;
}

+ (instancetype)tapActionAtPoint:(CGPoint)point inSize:(CGSize)size {
    ACActionItem *item = [[ACActionItem alloc] init];
    item.type = ACActionTypeTap;
    item.duration = 0.035;
    [item setStartPoint:point inSize:size];
    return item;
}

+ (instancetype)swipeActionFromPoint:(CGPoint)start toPoint:(CGPoint)end inSize:(CGSize)size {
    ACActionItem *item = [[ACActionItem alloc] init];
    item.type = ACActionTypeSwipe;
    item.duration = 0.35;
    [item setStartPoint:start inSize:size];
    [item setEndPoint:end inSize:size];
    return item;
}

- (CGPoint)startPointInSize:(CGSize)size {
    return CGPointMake(ACClamp(self.startRelX, 0.01, 0.99) * size.width,
                       ACClamp(self.startRelY, 0.01, 0.99) * size.height);
}

- (void)setStartPoint:(CGPoint)point inSize:(CGSize)size {
    if (size.width > 1.0 && size.height > 1.0) {
        self.startRelX = ACClamp(point.x / size.width, 0.01, 0.99);
        self.startRelY = ACClamp(point.y / size.height, 0.01, 0.99);
    }
}

- (CGPoint)endPointInSize:(CGSize)size {
    return CGPointMake(ACClamp(self.endRelX, 0.01, 0.99) * size.width,
                       ACClamp(self.endRelY, 0.01, 0.99) * size.height);
}

- (void)setEndPoint:(CGPoint)point inSize:(CGSize)size {
    if (size.width > 1.0 && size.height > 1.0) {
        self.endRelX = ACClamp(point.x / size.width, 0.01, 0.99);
        self.endRelY = ACClamp(point.y / size.height, 0.01, 0.99);
    }
}

- (instancetype)deepCopy {
    ACActionItem *copy = [[ACActionItem alloc] init];
    copy.itemId = [[NSUUID UUID] UUIDString];
    copy.type = self.type;
    copy.isEnabled = self.isEnabled;
    copy.startRelX = self.startRelX;
    copy.startRelY = self.startRelY;
    copy.endRelX = self.endRelX;
    copy.endRelY = self.endRelY;
    copy.postDelay = self.postDelay;
    copy.duration = self.duration;
    copy.repeatCount = self.repeatCount;
    return copy;
}

- (NSDictionary *)toDictionary {
    return @{
        @"itemId": self.itemId ?: [[NSUUID UUID] UUIDString],
        @"type": @(self.type),
        @"isEnabled": @(self.isEnabled),
        @"startRelX": @(self.startRelX),
        @"startRelY": @(self.startRelY),
        @"endRelX": @(self.endRelX),
        @"endRelY": @(self.endRelY),
        @"postDelay": @(self.postDelay),
        @"duration": @(self.duration),
        @"repeatCount": @(MAX(1, self.repeatCount)),
    };
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    ACActionItem *item = [[ACActionItem alloc] init];
    if ([dict[@"itemId"] isKindOfClass:[NSString class]]) {
        item.itemId = dict[@"itemId"];
    }
    item.type = [dict[@"type"] integerValue] == ACActionTypeSwipe ? ACActionTypeSwipe : ACActionTypeTap;
    item.isEnabled = dict[@"isEnabled"] ? [dict[@"isEnabled"] boolValue] : YES;
    item.startRelX = ACClamp([dict[@"startRelX"] doubleValue], 0.01, 0.99);
    item.startRelY = ACClamp([dict[@"startRelY"] doubleValue], 0.01, 0.99);
    item.endRelX   = ACClamp(dict[@"endRelX"] ? [dict[@"endRelX"] doubleValue] : 0.5, 0.01, 0.99);
    item.endRelY   = ACClamp(dict[@"endRelY"] ? [dict[@"endRelY"] doubleValue] : 0.35, 0.01, 0.99);
    item.postDelay = MAX(0.0, [dict[@"postDelay"] doubleValue]);

    double defaultDur = (item.type == ACActionTypeSwipe) ? 0.35 : 0.035;
    double dur = dict[@"duration"] ? [dict[@"duration"] doubleValue] : defaultDur;
    item.duration = ACClamp(dur, 0.015, 5.0);

    NSInteger repeat = dict[@"repeatCount"] ? [dict[@"repeatCount"] integerValue] : 1;
    item.repeatCount = MAX(1, MIN(99, repeat));
    return item;
}

@end

#pragma mark - ACPreset

@implementation ACPreset

- (instancetype)init {
    self = [super init];
    if (self) {
        _presetId = [[NSUUID UUID] UUIDString];
        _name = @"Новая схема";
        _executionMode = ACExecutionModeSequential;
        _globalInterval = 0.15;
        _timeJitterPercent = 0.15;    // ±15% natural random jitter by default
        _positionJitterRadius = 4.0;  // 4pt circular jitter by default
        _maxCycles = 0;               // unlimited
        _maxDurationSeconds = 0.0;    // unlimited
        _showClickRipple = YES;
        _actions = [NSMutableArray array];
    }
    return self;
}

+ (instancetype)defaultPresetWithName:(NSString *)name {
    ACPreset *preset = [[ACPreset alloc] init];
    preset.name = name.length > 0 ? name : @"Новая схема";
    return preset;
}

- (instancetype)deepCopyWithName:(NSString *)newName {
    ACPreset *copy = [[ACPreset alloc] init];
    copy.presetId = [[NSUUID UUID] UUIDString];
    copy.name = newName.length > 0 ? newName : [self.name stringByAppendingString:@" (копия)"];
    copy.executionMode = self.executionMode;
    copy.globalInterval = self.globalInterval;
    copy.timeJitterPercent = self.timeJitterPercent;
    copy.positionJitterRadius = self.positionJitterRadius;
    copy.maxCycles = self.maxCycles;
    copy.maxDurationSeconds = self.maxDurationSeconds;
    copy.showClickRipple = self.showClickRipple;
    for (ACActionItem *item in self.actions) {
        [copy.actions addObject:[item deepCopy]];
    }
    return copy;
}

- (NSDictionary *)toDictionary {
    NSMutableArray *actionDicts = [NSMutableArray arrayWithCapacity:self.actions.count];
    for (ACActionItem *item in self.actions) {
        [actionDicts addObject:[item toDictionary]];
    }
    return @{
        @"presetId": self.presetId ?: [[NSUUID UUID] UUIDString],
        @"name": self.name ?: @"Новая схема",
        @"executionMode": @(self.executionMode),
        @"globalInterval": @(self.globalInterval),
        @"timeJitterPercent": @(self.timeJitterPercent),
        @"positionJitterRadius": @(self.positionJitterRadius),
        @"maxCycles": @(self.maxCycles),
        @"maxDurationSeconds": @(self.maxDurationSeconds),
        @"showClickRipple": @(self.showClickRipple),
        @"actions": actionDicts,
    };
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    ACPreset *preset = [[ACPreset alloc] init];
    if ([dict[@"presetId"] isKindOfClass:[NSString class]]) {
        preset.presetId = dict[@"presetId"];
    }
    if ([dict[@"name"] isKindOfClass:[NSString class]] && [dict[@"name"] length] > 0) {
        preset.name = dict[@"name"];
    }
    preset.executionMode = ([dict[@"executionMode"] integerValue] == ACExecutionModeSimultaneous)
        ? ACExecutionModeSimultaneous : ACExecutionModeSequential;
    preset.globalInterval = ACClamp(dict[@"globalInterval"] ? [dict[@"globalInterval"] doubleValue] : 0.15, 0.03, 5.0);
    preset.timeJitterPercent = ACClamp(dict[@"timeJitterPercent"] ? [dict[@"timeJitterPercent"] doubleValue] : 0.15, 0.0, 0.5);
    preset.positionJitterRadius = ACClamp(dict[@"positionJitterRadius"] ? [dict[@"positionJitterRadius"] doubleValue] : 4.0, 0.0, 25.0);
    preset.maxCycles = MAX(0, [dict[@"maxCycles"] integerValue]);
    preset.maxDurationSeconds = MAX(0.0, [dict[@"maxDurationSeconds"] doubleValue]);
    preset.showClickRipple = dict[@"showClickRipple"] ? [dict[@"showClickRipple"] boolValue] : YES;

    NSArray *rawActions = dict[@"actions"];
    if ([rawActions isKindOfClass:[NSArray class]]) {
        for (id raw in rawActions) {
            ACActionItem *item = [ACActionItem fromDictionary:raw];
            if (item) {
                [preset.actions addObject:item];
            }
        }
    }
    return preset;
}

@end

#pragma mark - ACPresetStore

@interface ACPresetStore ()
@property (nonatomic, strong, readwrite) NSMutableArray<ACPreset *> *presets;
@end

@implementation ACPresetStore

+ (instancetype)sharedStore {
    static ACPresetStore *store = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        store = [[ACPresetStore alloc] init];
    });
    return store;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _presets = [NSMutableArray array];
        [self reload];
    }
    return self;
}

- (NSString *)bundleKeySuffix {
    NSString *bundleID = [IGIsolator bundleId];
    if (bundleID.length == 0) {
        bundleID = [[NSBundle mainBundle] bundleIdentifier];
    }
    return bundleID.length > 0 ? bundleID : @"unknown_app";
}

- (NSString *)storageKeyV2 {
    return [NSString stringWithFormat:@"AutoClicker_Presets_v2_%@", [self bundleKeySuffix]];
}

- (NSString *)legacyStorageKeyV1 {
    return [NSString stringWithFormat:@"AutoClicker_Settings_%@", [self bundleKeySuffix]];
}

static ACActionItem *ACMakeSwipe(CGFloat sx, CGFloat sy, CGFloat ex, CGFloat ey, NSTimeInterval dur, NSTimeInterval delay) {
    ACActionItem *item = [[ACActionItem alloc] init];
    item.type = ACActionTypeSwipe;
    item.isEnabled = YES;
    item.startRelX = sx;
    item.startRelY = sy;
    item.endRelX = ex;
    item.endRelY = ey;
    item.duration = dur;
    item.postDelay = delay;
    item.repeatCount = 1;
    return item;
}

static ACActionItem *ACMakeTap(CGFloat x, CGFloat y, NSTimeInterval dur, NSTimeInterval delay) {
    ACActionItem *item = [[ACActionItem alloc] init];
    item.type = ACActionTypeTap;
    item.isEnabled = YES;
    item.startRelX = x;
    item.startRelY = y;
    item.endRelX = x;
    item.endRelY = y;
    item.duration = dur;
    item.postDelay = delay;
    item.repeatCount = 1;
    return item;
}

static ACPreset *ACBuildWarmupFullReelsFeedPreset(void) {
    ACPreset *p = [ACPreset defaultPresetWithName:@"Warmup Full (Reels+Feed)"];
    p.executionMode = ACExecutionModeSequential;
    p.globalInterval = 1.5;
    p.timeJitterPercent = 0.45;
    p.positionJitterRadius = 10.0;
    p.maxCycles = 1;
    p.maxDurationSeconds = 0.0;
    p.showClickRipple = YES;
    [p.actions addObjectsFromArray:@[
        // 1. Open Reels tab (iPhone 12 tab #2)
        ACMakeTap(0.30, 0.93, 0.04, 4.5),
        // 2. Scroll ~13 Reels with 2 double-tap likes
        ACMakeSwipe(0.52, 0.76, 0.49, 0.24, 0.28, 6.2),
        ACMakeSwipe(0.46, 0.73, 0.51, 0.26, 0.34, 11.4),
        ACMakeSwipe(0.56, 0.78, 0.53, 0.22, 0.24, 3.3),
        ACMakeSwipe(0.48, 0.75, 0.45, 0.27, 0.31, 5.8),
        ACMakeTap(0.48, 0.46, 0.035, 0.08),
        ACMakeTap(0.48, 0.46, 0.035, 2.8),
        ACMakeSwipe(0.54, 0.77, 0.50, 0.23, 0.33, 13.8),
        ACMakeSwipe(0.45, 0.74, 0.48, 0.25, 0.25, 3.1),
        ACMakeSwipe(0.57, 0.76, 0.52, 0.24, 0.30, 7.5),
        ACMakeSwipe(0.47, 0.72, 0.44, 0.26, 0.36, 4.4),
        ACMakeSwipe(0.53, 0.75, 0.50, 0.22, 0.29, 7.2),
        ACMakeTap(0.53, 0.43, 0.035, 0.08),
        ACMakeTap(0.53, 0.43, 0.035, 3.0),
        ACMakeSwipe(0.49, 0.78, 0.54, 0.25, 0.26, 9.8),
        ACMakeSwipe(0.55, 0.74, 0.51, 0.23, 0.34, 3.6),
        ACMakeSwipe(0.46, 0.76, 0.49, 0.27, 0.31, 8.5),
        // 3. Switch to Home Feed tab (iPhone 12 tab #1)
        ACMakeTap(0.10, 0.93, 0.04, 3.5),
        // 4. Smoothly scroll ~15 feed posts (no taps)
        ACMakeSwipe(0.51, 0.77, 0.49, 0.24, 0.40, 2.6),
        ACMakeSwipe(0.47, 0.75, 0.50, 0.26, 0.44, 5.2),
        ACMakeSwipe(0.54, 0.78, 0.52, 0.23, 0.36, 3.8),
        ACMakeSwipe(0.49, 0.74, 0.46, 0.27, 0.42, 7.4),
        ACMakeSwipe(0.53, 0.76, 0.51, 0.25, 0.38, 2.9),
        ACMakeSwipe(0.46, 0.77, 0.48, 0.22, 0.45, 4.6),
        ACMakeSwipe(0.55, 0.75, 0.52, 0.26, 0.39, 8.2),
        ACMakeSwipe(0.48, 0.76, 0.45, 0.24, 0.41, 3.3),
        ACMakeSwipe(0.52, 0.78, 0.50, 0.25, 0.37, 5.8),
        ACMakeSwipe(0.47, 0.74, 0.49, 0.27, 0.43, 2.7),
        ACMakeSwipe(0.54, 0.76, 0.51, 0.23, 0.40, 6.5),
        ACMakeSwipe(0.49, 0.77, 0.47, 0.25, 0.38, 4.1),
        ACMakeSwipe(0.53, 0.75, 0.50, 0.24, 0.44, 9.0),
        ACMakeSwipe(0.46, 0.76, 0.48, 0.26, 0.36, 3.5),
        ACMakeSwipe(0.51, 0.74, 0.49, 0.23, 0.42, 4.8),
        // 5. Open Search tab (iPhone 12 tab #4) and auto-stop
        ACMakeTap(0.70, 0.93, 0.04, 1.0),
    ]];
    return p;
}

static ACPreset *ACBuildReelsWarmupMixPreset(void) {
    ACPreset *p = [ACPreset defaultPresetWithName:@"Reels Warmup Mix 10m"];
    p.executionMode = ACExecutionModeSequential;
    p.globalInterval = 1.5;
    p.timeJitterPercent = 0.45;
    p.positionJitterRadius = 15.0;
    p.maxCycles = 0;
    p.maxDurationSeconds = 600.0;
    p.showClickRipple = YES;
    [p.actions addObjectsFromArray:@[
        ACMakeSwipe(0.52, 0.76, 0.49, 0.24, 0.28, 5.8),
        ACMakeSwipe(0.46, 0.73, 0.51, 0.26, 0.34, 11.5),
        ACMakeSwipe(0.56, 0.78, 0.53, 0.22, 0.24, 3.4),
        ACMakeSwipe(0.48, 0.75, 0.45, 0.27, 0.31, 6.2),
        ACMakeTap(0.48, 0.46, 0.035, 0.08),
        ACMakeTap(0.48, 0.46, 0.035, 2.9),
        ACMakeSwipe(0.54, 0.77, 0.50, 0.23, 0.33, 14.5),
        ACMakeSwipe(0.45, 0.74, 0.48, 0.25, 0.25, 3.1),
        ACMakeSwipe(0.57, 0.76, 0.52, 0.24, 0.30, 7.4),
        ACMakeSwipe(0.47, 0.72, 0.44, 0.26, 0.36, 8.8),
        ACMakeSwipe(0.53, 0.75, 0.50, 0.22, 0.29, 8.2),
        ACMakeTap(0.53, 0.43, 0.035, 0.08),
        ACMakeTap(0.53, 0.43, 0.035, 3.1),
        ACMakeSwipe(0.49, 0.78, 0.54, 0.25, 0.26, 4.1),
        ACMakeSwipe(0.55, 0.74, 0.51, 0.23, 0.35, 12.8),
        ACMakeSwipe(0.46, 0.76, 0.49, 0.27, 0.31, 6.4),
        ACMakeSwipe(0.51, 0.73, 0.47, 0.21, 0.23, 2.9),
        ACMakeSwipe(0.58, 0.77, 0.53, 0.24, 0.32, 9.6),
    ]];
    return p;
}

static ACPreset *ACBuildReelsScrollOnlyPreset(void) {
    ACPreset *p = [ACPreset defaultPresetWithName:@"Reels Scroll Only 10m"];
    p.executionMode = ACExecutionModeSequential;
    p.globalInterval = 1.5;
    p.timeJitterPercent = 0.45;
    p.positionJitterRadius = 18.0;
    p.maxCycles = 0;
    p.maxDurationSeconds = 600.0;
    p.showClickRipple = YES;
    [p.actions addObjectsFromArray:@[
        ACMakeSwipe(0.52, 0.76, 0.49, 0.24, 0.28, 5.8),
        ACMakeSwipe(0.46, 0.73, 0.51, 0.26, 0.34, 11.5),
        ACMakeSwipe(0.56, 0.78, 0.53, 0.22, 0.24, 3.4),
        ACMakeSwipe(0.48, 0.74, 0.44, 0.27, 0.31, 14.5),
        ACMakeSwipe(0.54, 0.75, 0.50, 0.23, 0.29, 7.2),
        ACMakeSwipe(0.45, 0.77, 0.48, 0.25, 0.36, 9.0),
    ]];
    return p;
}

- (void)reload {
    [self.presets removeAllObjects];

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *saved = [defaults dictionaryForKey:[self storageKeyV2]];

    if ([saved isKindOfClass:[NSDictionary class]]) {
        NSArray *presetDicts = saved[@"presets"];
        if ([presetDicts isKindOfClass:[NSArray class]]) {
            for (id dict in presetDicts) {
                ACPreset *preset = [ACPreset fromDictionary:dict];
                if (preset) {
                    [self.presets addObject:preset];
                }
            }
        }
        if ([saved[@"activePresetId"] isKindOfClass:[NSString class]]) {
            self.activePresetId = saved[@"activePresetId"];
        }
    } else {
        [self migrateLegacyV1SettingsIfPresent];
    }

    if (self.presets.count == 0) {
        ACPreset *fullPreset = ACBuildWarmupFullReelsFeedPreset();
        ACPreset *mixPreset = ACBuildReelsWarmupMixPreset();
        ACPreset *scrollPreset = ACBuildReelsScrollOnlyPreset();
        [self.presets addObject:fullPreset];
        [self.presets addObject:mixPreset];
        [self.presets addObject:scrollPreset];
        self.activePresetId = fullPreset.presetId;
        [self save];
    } else if (![self presetWithId:self.activePresetId]) {
        self.activePresetId = self.presets.firstObject.presetId;
    }
}

- (void)migrateLegacyV1SettingsIfPresent {
    NSDictionary *legacy = [[NSUserDefaults standardUserDefaults] dictionaryForKey:[self legacyStorageKeyV1]];
    if (![legacy isKindOfClass:[NSDictionary class]]) return;

    ACPreset *migrated = [ACPreset defaultPresetWithName:@"Импорт v1"];
    if (legacy[@"clickInterval"]) {
        migrated.globalInterval = ACClamp([legacy[@"clickInterval"] doubleValue], 0.03, 5.0);
    }

    CGSize screenSize = [UIScreen mainScreen].bounds.size;
    if (screenSize.width <= 1.0) screenSize = CGSizeMake(390.0, 844.0);

    NSArray *points = legacy[@"points"];
    if ([points isKindOfClass:[NSArray class]]) {
        for (NSDictionary *pt in points) {
            if (![pt isKindOfClass:[NSDictionary class]]) continue;
            if (![pt[@"isEnabled"] boolValue]) continue;
            CGFloat x = [pt[@"x"] doubleValue];
            CGFloat y = [pt[@"y"] doubleValue];
            ACActionItem *item = [ACActionItem tapActionAtPoint:CGPointMake(x, y) inSize:screenSize];
            item.isEnabled = YES;
            [migrated.actions addObject:item];
        }
    }

    [self.presets addObject:migrated];
    self.activePresetId = migrated.presetId;
    [self save];
}

- (void)save {
    NSMutableArray *presetDicts = [NSMutableArray arrayWithCapacity:self.presets.count];
    for (ACPreset *preset in self.presets) {
        [presetDicts addObject:[preset toDictionary]];
    }
    NSDictionary *payload = @{
        @"version": @(2),
        @"activePresetId": self.activePresetId ?: @"",
        @"presets": presetDicts,
    };
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:payload forKey:[self storageKeyV2]];
    [defaults synchronize];
}

- (nullable ACPreset *)presetWithId:(NSString *)presetId {
    for (ACPreset *preset in self.presets) {
        if ([preset.presetId isEqualToString:presetId]) {
            return preset;
        }
    }
    return nil;
}

- (ACPreset *)activePreset {
    ACPreset *found = [self presetWithId:self.activePresetId];
    if (found) return found;
    if (self.presets.count == 0) {
        ACPreset *p = ACBuildWarmupFullReelsFeedPreset();
        [self.presets addObject:p];
        self.activePresetId = p.presetId;
    }
    return self.presets.firstObject;
}

- (ACPreset *)createPresetWithName:(NSString *)name {
    NSString *trimmed = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        trimmed = [NSString stringWithFormat:@"Схема %lu", (unsigned long)(self.presets.count + 1)];
    }
    ACPreset *preset = [ACPreset defaultPresetWithName:trimmed];
    [self.presets addObject:preset];
    self.activePresetId = preset.presetId;
    [self save];
    return preset;
}

- (ACPreset *)duplicatePreset:(ACPreset *)preset {
    NSString *newName = [NSString stringWithFormat:@"%@ (копия)", preset.name];
    ACPreset *copy = [preset deepCopyWithName:newName];
    [self.presets addObject:copy];
    self.activePresetId = copy.presetId;
    [self save];
    return copy;
}

- (void)renamePreset:(ACPreset *)preset toName:(NSString *)newName {
    NSString *trimmed = [newName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return;
    preset.name = trimmed;
    [self save];
}

- (BOOL)deletePreset:(ACPreset *)preset {
    if (self.presets.count <= 1) return NO; // Keep at least one preset
    [self.presets removeObject:preset];
    if ([self.activePresetId isEqualToString:preset.presetId]) {
        self.activePresetId = self.presets.firstObject.presetId;
    }
    [self save];
    return YES;
}

- (void)selectPreset:(ACPreset *)preset {
    if (![self.presets containsObject:preset]) return;
    self.activePresetId = preset.presetId;
    [self save];
}

- (nullable NSString *)exportPresetToJSONString:(ACPreset *)preset {
    NSDictionary *dict = [preset toDictionary];
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:NSJSONWritingPrettyPrinted error:&err];
    if (!data || err) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

- (nullable ACPreset *)importPresetFromJSONString:(NSString *)jsonString error:(NSError **)error {
    if (jsonString.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"IGFarm" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Буфер обмена пуст"}];
        }
        return nil;
    }
    NSData *data = [jsonString dataUsingEncoding:NSUTF8StringEncoding];
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![obj isKindOfClass:[NSDictionary class]]) {
        if (error && !*error) {
            *error = [NSError errorWithDomain:@"IGFarm" code:2 userInfo:@{NSLocalizedDescriptionKey: @"Неверный формат JSON"}];
        }
        return nil;
    }
    ACPreset *preset = [ACPreset fromDictionary:(NSDictionary *)obj];
    if (!preset) {
        if (error) {
            *error = [NSError errorWithDomain:@"IGFarm" code:3 userInfo:@{NSLocalizedDescriptionKey: @"Не удалось прочитать схему"}];
        }
        return nil;
    }
    // Always assign a fresh ID so importing doesn't collide with existing presets
    preset.presetId = [[NSUUID UUID] UUIDString];
    [self.presets addObject:preset];
    self.activePresetId = preset.presetId;
    [self save];
    return preset;
}

- (NSArray<NSDictionary *> *)exportAllPresetsArray {
    NSMutableArray<NSDictionary *> *arr = [NSMutableArray arrayWithCapacity:self.presets.count];
    for (ACPreset *p in self.presets) {
        [arr addObject:[p toDictionary]];
    }
    return arr;
}

- (NSInteger)applyCloudPresetsArray:(NSArray<NSDictionary *> *)presetDicts activePresetName:(nullable NSString *)activeName {
    if (![presetDicts isKindOfClass:[NSArray class]] || presetDicts.count == 0) return 0;
    NSMutableArray<ACPreset *> *parsed = [NSMutableArray array];
    NSString *matchedActiveId = nil;
    for (id raw in presetDicts) {
        ACPreset *p = [ACPreset fromDictionary:raw];
        if (p && p.actions.count > 0) {
            [parsed addObject:p];
            if (activeName.length > 0 && [p.name isEqualToString:activeName]) {
                matchedActiveId = p.presetId;
            }
        }
    }
    if (parsed.count == 0) return 0;
    [self.presets setArray:parsed];
    self.activePresetId = matchedActiveId ?: parsed.firstObject.presetId;
    [self save];
    return (NSInteger)parsed.count;
}

@end
