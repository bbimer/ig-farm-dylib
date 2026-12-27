//
//  IGVaultPanelView.h
//  IGFarm
//
//  In-app Account, 2FA, Reels Captions & Bio Kits manager overlay + compact Quick-Strip bar.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface IGVaultQuickStripView : UIView

@property (nonatomic, copy, nullable) void (^onShowToast)(NSString *message);
@property (nonatomic, copy, nullable) dispatch_block_t onExpandPanelRequested;
@property (nonatomic, copy, nullable) dispatch_block_t onInvalidSwapRequested;
@property (nonatomic, copy, nullable) dispatch_block_t onCloseRequested;

- (void)refreshContent;
- (void)setActiveVisible:(BOOL)visible inContainerBounds:(CGRect)bounds;
- (void)clampToContainerBounds:(CGRect)bounds animated:(BOOL)animated;

@end

@interface IGVaultPanelView : UIView

@property (nonatomic, weak, nullable) UIViewController *presenterViewController;
@property (nonatomic, copy, nullable) void (^onShowToast)(NSString *message);
@property (nonatomic, copy, nullable) dispatch_block_t onCloseRequested;
@property (nonatomic, copy, nullable) dispatch_block_t onQuickStripRequested;

- (void)reloadAllData;
- (void)layoutForContainerSize:(CGSize)size;
- (void)setPanelVisible:(BOOL)visible;
- (void)presentInvalidSwapSheetForPinnedAccount;

@end

NS_ASSUME_NONNULL_END
