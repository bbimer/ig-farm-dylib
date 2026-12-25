//
//  ACSettingsPanelView.h
//  SimpleAutoClicker
//
//  Responsive 3-tab frosted glass panel for Actions, Anti-Detection/Timer,
//  and Multi-Preset management, plus an inline quick editor for any tapped marker.
//

#import <UIKit/UIKit.h>
#import "ACModels.h"

NS_ASSUME_NONNULL_BEGIN

@interface ACSettingsPanelView : UIView

@property (nonatomic, weak, nullable) UIViewController *presenterViewController;
@property (nonatomic, copy, nullable) dispatch_block_t onDataChanged;
@property (nonatomic, copy, nullable) void (^onShowToast)(NSString *message);
@property (nonatomic, copy, nullable) dispatch_block_t onAddTapRequested;
@property (nonatomic, copy, nullable) dispatch_block_t onAddSwipeRequested;
@property (nonatomic, copy, nullable) dispatch_block_t onCloseRequested;

- (void)reloadAllData;
- (void)layoutForContainerSize:(CGSize)size;

// Open quick edit modal for a specific action (e.g. when user taps a marker on screen)
- (void)presentQuickEditorForAction:(ACActionItem *)action index:(NSInteger)displayIndex inContainer:(UIView *)container;

@end

NS_ASSUME_NONNULL_END
