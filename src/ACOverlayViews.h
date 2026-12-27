//
//  ACOverlayViews.h
//  SimpleAutoClicker
//
//  Passthrough overlay window, draggable crosshair markers, live swipe vector
//  arrows, click ripple animations, toast banners, and collapsible floating bar.
//

#import <UIKit/UIKit.h>
#import "ACModels.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ACMarkerRole) {
    ACMarkerRoleTap        = 0,
    ACMarkerRoleSwipeStart = 1,
    ACMarkerRoleSwipeEnd   = 2,
};

@interface ACOverlayRootViewController : UIViewController
@property (nonatomic, copy, nullable) void (^onLayoutSizeChanged)(CGSize newSize);
@end

@interface ACOverlayWindow : UIWindow
@property (nonatomic, strong, readonly) ACOverlayRootViewController *overlayRootVC;
@end

@interface ACMarkerView : UIView

@property (nonatomic, copy) NSString *actionId;
@property (nonatomic, assign) NSInteger displayIndex; // 1-based
@property (nonatomic, assign) ACMarkerRole role;
@property (nonatomic, assign) BOOL actionEnabled;
@property (nonatomic, assign) BOOL lockedForRunning;

@property (nonatomic, copy, nullable) void (^onMoved)(ACMarkerView *marker, CGPoint newCenter);
@property (nonatomic, copy, nullable) void (^onDragEnded)(ACMarkerView *marker, CGPoint finalCenter);
@property (nonatomic, copy, nullable) void (^onTapped)(ACMarkerView *marker);

- (instancetype)initWithActionId:(NSString *)actionId index:(NSInteger)index role:(ACMarkerRole)role;
- (void)updateDisplayIndex:(NSInteger)index enabled:(BOOL)enabled locked:(BOOL)locked;

@end

@interface ACSwipePathOverlayView : UIView
- (void)redrawSwipesForActions:(NSArray<ACActionItem *> *)actions inSize:(CGSize)size markersHidden:(BOOL)hidden;
@end

@interface ACFloatingControlBar : UIView

@property (nonatomic, assign, readonly) BOOL isCollapsed;
@property (nonatomic, assign) BOOL isRunning;
@property (nonatomic, assign) BOOL isRecording;
@property (nonatomic, assign) BOOL markersHidden;

@property (nonatomic, copy, nullable) dispatch_block_t onToggleRun;
@property (nonatomic, copy, nullable) dispatch_block_t onToggleRecord;
@property (nonatomic, copy, nullable) dispatch_block_t onAddTap;
@property (nonatomic, copy, nullable) dispatch_block_t onAddSwipe;
@property (nonatomic, copy, nullable) dispatch_block_t onToggleVault;
@property (nonatomic, copy, nullable) dispatch_block_t onToggleSettings;
@property (nonatomic, copy, nullable) dispatch_block_t onToggleMarkersVisibility;

- (void)updateRunningState:(BOOL)running cycleCount:(NSInteger)cycles;
- (void)updateRecordingState:(BOOL)recording recordedSteps:(NSInteger)steps;
- (void)clampToContainerBounds:(CGRect)bounds animated:(BOOL)animated;

@end

@interface ACOverlayEffects : NSObject
+ (void)showRippleAtPoint:(CGPoint)point isSwipe:(BOOL)isSwipe inView:(UIView *)container;
+ (void)showToast:(NSString *)message inView:(UIView *)container;
@end

NS_ASSUME_NONNULL_END
