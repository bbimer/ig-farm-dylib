//
//  ACModels.h
//  SimpleAutoClicker
//
//  Data models for Tap/Swipe actions, anti-detection parameters, and
//  per-app multi-preset persistence with normalized rotation-safe coordinates.
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ACActionType) {
    ACActionTypeTap   = 0,
    ACActionTypeSwipe = 1,
};

typedef NS_ENUM(NSInteger, ACExecutionMode) {
    ACExecutionModeSequential   = 0, // Execute actions one by one in order
    ACExecutionModeSimultaneous = 1, // Trigger enabled tap actions together, then swipes
};

@interface ACActionItem : NSObject

@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, assign) ACActionType type;
@property (nonatomic, assign) BOOL isEnabled;

// Normalized coordinates in [0.0, 1.0] relative to current screen bounds
// so Portrait <-> Landscape rotation preserves relative button positions.
@property (nonatomic, assign) CGFloat startRelX;
@property (nonatomic, assign) CGFloat startRelY;
@property (nonatomic, assign) CGFloat endRelX;
@property (nonatomic, assign) CGFloat endRelY;

// Post-action delay in seconds. <= 0 means inherit preset.globalInterval.
@property (nonatomic, assign) NSTimeInterval postDelay;
// Press hold duration for Tap (default ~0.035s) or drag duration for Swipe (default ~0.35s).
@property (nonatomic, assign) NSTimeInterval duration;
// Repeat count per cycle (1..99).
@property (nonatomic, assign) NSInteger repeatCount;

+ (instancetype)tapActionAtPoint:(CGPoint)point inSize:(CGSize)size;
+ (instancetype)swipeActionFromPoint:(CGPoint)start toPoint:(CGPoint)end inSize:(CGSize)size;

- (CGPoint)startPointInSize:(CGSize)size;
- (void)setStartPoint:(CGPoint)point inSize:(CGSize)size;

- (CGPoint)endPointInSize:(CGSize)size;
- (void)setEndPoint:(CGPoint)point inSize:(CGSize)size;

- (instancetype)deepCopy;
- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;

@end

@interface ACPreset : NSObject

@property (nonatomic, copy) NSString *presetId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) ACExecutionMode executionMode;

@property (nonatomic, assign) NSTimeInterval globalInterval;     // 0.03 .. 5.0 s
@property (nonatomic, assign) CGFloat timeJitterPercent;         // 0.0 .. 0.5 (0% .. 50%)
@property (nonatomic, assign) CGFloat positionJitterRadius;      // 0.0 .. 25.0 pt

@property (nonatomic, assign) NSInteger maxCycles;               // 0 = unlimited
@property (nonatomic, assign) NSTimeInterval maxDurationSeconds; // 0 = unlimited
@property (nonatomic, assign) BOOL showClickRipple;

@property (nonatomic, strong) NSMutableArray<ACActionItem *> *actions;

+ (instancetype)defaultPresetWithName:(NSString *)name;

- (instancetype)deepCopyWithName:(NSString *)newName;
- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;

@end

@interface ACPresetStore : NSObject

@property (nonatomic, strong, readonly) NSMutableArray<ACPreset *> *presets;
@property (nonatomic, copy) NSString *activePresetId;
@property (nonatomic, strong, readonly) ACPreset *activePreset;

+ (instancetype)sharedStore;

- (void)save;
- (void)reload;

- (ACPreset *)createPresetWithName:(NSString *)name;
- (ACPreset *)duplicatePreset:(ACPreset *)preset;
- (void)renamePreset:(ACPreset *)preset toName:(NSString *)newName;
- (BOOL)deletePreset:(ACPreset *)preset;
- (void)selectPreset:(ACPreset *)preset;

- (nullable NSString *)exportPresetToJSONString:(ACPreset *)preset;
- (nullable ACPreset *)importPresetFromJSONString:(NSString *)jsonString error:(NSError * _Nullable * _Nullable)error;

- (NSArray<NSDictionary *> *)exportAllPresetsArray;
- (NSInteger)applyCloudPresetsArray:(NSArray<NSDictionary *> *)presetDicts activePresetName:(nullable NSString *)activeName;

@end

NS_ASSUME_NONNULL_END
