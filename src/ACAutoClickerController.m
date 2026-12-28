//
//  ACAutoClickerController.m
//  SimpleAutoClicker
//

#import "ACAutoClickerController.h"
#ifndef IGFARM_SAFE_MODE
#import "ACModels.h"
#import "ACTouchEngine.h"
#import "ACTouchRecorder.h"
#import "ACSettingsPanelView.h"
#endif
#import "ACOverlayViews.h"
#import "IGVaultStore.h"
#import "IGVaultPanelView.h"

@interface ACAutoClickerController ()

@property (nonatomic, strong, nullable) ACOverlayWindow *overlayWindow;
#ifndef IGFARM_SAFE_MODE
@property (nonatomic, strong, nullable) ACSwipePathOverlayView *swipeOverlayView;
@property (nonatomic, strong, nullable) UIView *markersContainerView;
@property (nonatomic, strong, nullable) ACSettingsPanelView *settingsPanel;
@property (nonatomic, strong) NSMutableArray<ACMarkerView *> *markerViews;
@property (nonatomic, assign) BOOL markersHidden;
#endif
@property (nonatomic, strong, nullable) ACFloatingControlBar *controlBar;
@property (nonatomic, strong, nullable) IGVaultPanelView *vaultPanel;
@property (nonatomic, strong, nullable) IGVaultQuickStripView *vaultQuickStrip;
@property (nonatomic, assign) NSInteger installRetryCount;

@end

@implementation ACAutoClickerController

+ (instancetype)sharedController {
    static ACAutoClickerController *ctrl = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ctrl = [[ACAutoClickerController alloc] init];
    });
    return ctrl;
}

- (instancetype)init {
    self = [super init];
    if (self) {
#ifndef IGFARM_SAFE_MODE
        _markerViews = [NSMutableArray array];
        _markersHidden = YES; // Keep host UI clean by default; toggle with eye icon
#endif
        _installRetryCount = 0;
    }
    return self;
}

#pragma mark - Scene-Safe Overlay Installation

- (nullable UIWindowScene *)findActiveWindowScene {
    UIWindowScene *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateForegroundActive) {
            return ws;
        }
        if (!fallback) fallback = ws;
    }
    return fallback;
}

- (void)installOverlayIfNeeded {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self installOverlayIfNeeded];
        });
        return;
    }

    if (self.overlayWindow) {
        // Ensure attached to current active scene if host re-created its scene
        UIWindowScene *scene = [self findActiveWindowScene];
        if (scene && self.overlayWindow.windowScene != scene) {
            self.overlayWindow.windowScene = scene;
            self.overlayWindow.frame = scene.coordinateSpace.bounds;
            [self handleLayoutSizeChanged:self.overlayWindow.bounds.size];
        }
        self.overlayWindow.hidden = NO;
        return;
    }

    UIWindowScene *activeScene = [self findActiveWindowScene];
    BOOL hasAnyHostWindow = (activeScene != nil && activeScene.windows.count > 0);

    if (!hasAnyHostWindow && self.installRetryCount < 10) {
        self.installRetryCount += 1;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self installOverlayIfNeeded];
        });
        return;
    }

    if (activeScene) {
        self.overlayWindow = [[ACOverlayWindow alloc] initWithWindowScene:activeScene];
        self.overlayWindow.frame = activeScene.coordinateSpace.bounds;
    } else {
        self.overlayWindow = [[ACOverlayWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }

    // Never call makeKeyAndVisible so we do not steal keyboard/responder focus from host app.
    self.overlayWindow.hidden = NO;

    UIView *rootView = self.overlayWindow.overlayRootVC.view;
    CGSize size = rootView.bounds.size;
    if (size.width <= 1.0) size = [UIScreen mainScreen].bounds.size;

#ifndef IGFARM_SAFE_MODE
    // 1. Swipe path vector layer (non-interactive)
    self.swipeOverlayView = [[ACSwipePathOverlayView alloc] initWithFrame:rootView.bounds];
    self.swipeOverlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [rootView addSubview:self.swipeOverlayView];

    // 2. Markers live directly on rootView so empty areas pass touches straight through to host app
    self.markersContainerView = rootView;

    // 3. Settings & Presets panel (hidden initially)
    self.settingsPanel = [[ACSettingsPanelView alloc] initWithFrame:CGRectZero];
    [self.settingsPanel layoutForContainerSize:size];
    self.settingsPanel.hidden = YES;
    self.settingsPanel.presenterViewController = self.overlayWindow.overlayRootVC;
    [rootView addSubview:self.settingsPanel];
#endif

    // 3b. Account, 2FA & Content Vault Manager panel + compact Quick-Strip (hidden initially)
    self.vaultPanel = [[IGVaultPanelView alloc] initWithFrame:CGRectZero];
    [self.vaultPanel layoutForContainerSize:size];
    self.vaultPanel.hidden = YES;
    self.vaultPanel.presenterViewController = self.overlayWindow.overlayRootVC;
    [rootView addSubview:self.vaultPanel];

    self.vaultQuickStrip = [[IGVaultQuickStripView alloc] initWithFrame:CGRectMake(10.0, 52.0, MIN(size.width - 20.0, 356.0), 44.0)];
    self.vaultQuickStrip.hidden = YES;
    [rootView addSubview:self.vaultQuickStrip];

    // 4. Collapsible floating control bar
#ifdef IGFARM_SAFE_MODE
    CGFloat barX = MAX(8.0, size.width - 52.0);
    CGFloat barY = MAX(80.0, (size.height - 148.0) * 0.5);
    self.controlBar = [[ACFloatingControlBar alloc] initWithFrame:CGRectMake(barX, barY, 44.0, 148.0)];
#else
    CGFloat barX = MAX(8.0, size.width - 54.0);
    CGFloat barY = MAX(80.0, (size.height - 340.0) * 0.5);
    self.controlBar = [[ACFloatingControlBar alloc] initWithFrame:CGRectMake(barX, barY, 46.0, 340.0)];
    self.controlBar.markersHidden = self.markersHidden;
#endif
    [rootView addSubview:self.controlBar];

    // 5. Wire callbacks
    [self bindCallbacks];

#ifndef IGFARM_SAFE_MODE
    // 6. Wire Touch Engine & Recorder
    ACTouchEngine *engine = [ACTouchEngine sharedEngine];
    engine.excludedOverlayWindow = self.overlayWindow;
    [ACTouchRecorder sharedRecorder].ignoredOverlayWindow = self.overlayWindow;
#endif

    // 7. Observe orientation / size changes & backgrounding
    __weak typeof(self) weakSelf = self;
    self.overlayWindow.overlayRootVC.onLayoutSizeChanged = ^(CGSize newSize) {
        [weakSelf handleLayoutSizeChanged:newSize];
    };

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleOrientationNotification)
                                                 name:UIDeviceOrientationDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleAppDidEnterBackground)
                                                 name:UIApplicationDidEnterBackgroundNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleAppDidBecomeActive)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];

#ifndef IGFARM_SAFE_MODE
    // Initial render
    [self rebuildMarkers];
    [self.settingsPanel reloadAllData];
#endif

    // Silent background sync with acc-vault-bot VPS if configured
    if ([IGVaultStore sharedStore].isConfigured) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[IGVaultStore sharedStore] syncWithCompletion:nil];
        });
    }
}

- (void)bindCallbacks {
    __weak typeof(self) weakSelf = self;

    self.controlBar.onToggleVault = ^{
        [weakSelf toggleVaultPanel];
    };
    self.controlBar.onToggleQuickStrip = ^{
        [weakSelf toggleQuickStrip];
    };

#ifndef IGFARM_SAFE_MODE
    self.controlBar.onToggleRun = ^{
        [weakSelf toggleAutoClick];
    };
    self.controlBar.onToggleRecord = ^{
        [weakSelf toggleRecording];
    };
    self.controlBar.onAddTap = ^{
        [weakSelf addTapActionOnScreen];
    };
    self.controlBar.onAddSwipe = ^{
        [weakSelf addSwipeActionOnScreen];
    };
    self.controlBar.onToggleSettings = ^{
        [weakSelf toggleSettingsPanel];
    };
    self.controlBar.onToggleMarkersVisibility = ^{
        [weakSelf toggleMarkersVisibility];
    };
#endif

    self.vaultPanel.onShowToast = ^(NSString *msg) {
        [weakSelf showToast:msg];
    };
    self.vaultPanel.onCloseRequested = ^{
        [weakSelf.vaultPanel setPanelVisible:NO];
    };
    self.vaultPanel.onQuickStripRequested = ^{
        [weakSelf.vaultPanel setPanelVisible:NO];
        UIView *root = weakSelf.overlayWindow.overlayRootVC.view;
        [weakSelf.vaultQuickStrip setActiveVisible:YES inContainerBounds:root.bounds];
        [weakSelf showToast:@"Шторка копирования активна (перетащи куда удобно)"];
    };

    self.vaultQuickStrip.onShowToast = ^(NSString *msg) {
        [weakSelf showToast:msg];
    };
    self.vaultQuickStrip.onExpandPanelRequested = ^{
        [weakSelf.vaultQuickStrip setActiveVisible:NO inContainerBounds:CGRectZero];
        [weakSelf toggleVaultPanel];
    };
    self.vaultQuickStrip.onInvalidSwapRequested = ^{
        [weakSelf.vaultPanel presentInvalidSwapSheetForPinnedAccount];
    };
    self.vaultQuickStrip.onCloseRequested = ^{
        [weakSelf showToast:@"Шторка скрыта"];
    };

    [IGVaultStore sharedStore].onStoreUpdated = ^{
        if (!weakSelf.vaultPanel.hidden) {
            [weakSelf.vaultPanel reloadAllData];
        }
        if (!weakSelf.vaultQuickStrip.hidden) {
            [weakSelf.vaultQuickStrip refreshContent];
        }
    };

#ifndef IGFARM_SAFE_MODE
    [IGVaultStore sharedStore].onClickerPresetsSynced = ^{
        [weakSelf rebuildMarkers];
        if (!weakSelf.settingsPanel.hidden) {
            [weakSelf.settingsPanel reloadAllData];
        }
    };

    self.settingsPanel.onDataChanged = ^{
        [weakSelf rebuildMarkers];
    };
    self.settingsPanel.onShowToast = ^(NSString *msg) {
        [weakSelf showToast:msg];
    };
    self.settingsPanel.onAddTapRequested = ^{
        [weakSelf addTapActionOnScreen];
    };
    self.settingsPanel.onAddSwipeRequested = ^{
        [weakSelf addSwipeActionOnScreen];
    };
    self.settingsPanel.onCloseRequested = ^{
        weakSelf.settingsPanel.hidden = YES;
    };

    ACTouchEngine *engine = [ACTouchEngine sharedEngine];
    engine.onStateChanged = ^(BOOL isRunning, NSInteger completedCycles, NSTimeInterval elapsedSeconds, NSString *stopReason) {
        [weakSelf.controlBar updateRunningState:isRunning cycleCount:completedCycles];
        [weakSelf updateMarkersLockState:isRunning];
        if (!isRunning && stopReason.length > 0) {
            [weakSelf showToast:stopReason];
        }
    };
    engine.onVisualTouch = ^(CGPoint point, BOOL isSwipe) {
        UIView *root = weakSelf.overlayWindow.overlayRootVC.view;
        [ACOverlayEffects showRippleAtPoint:point isSwipe:isSwipe inView:root];
    };

    ACTouchRecorder *recorder = [ACTouchRecorder sharedRecorder];
    recorder.onStepRecorded = ^(NSInteger totalRecordedCount, ACActionItem *latestItem) {
        [weakSelf.controlBar updateRecordingState:YES recordedSteps:totalRecordedCount];
        UIView *root = weakSelf.overlayWindow.overlayRootVC.view;
        CGPoint pt = [latestItem startPointInSize:[weakSelf currentCanvasSize]];
        [ACOverlayEffects showRippleAtPoint:pt isSwipe:(latestItem.type == ACActionTypeSwipe) inView:root];
    };
#endif
}

#pragma mark - Actions & Marker Management

- (CGSize)currentCanvasSize {
    CGSize s = self.overlayWindow.overlayRootVC.view.bounds.size;
    if (s.width <= 1.0 || s.height <= 1.0) {
        s = [UIScreen mainScreen].bounds.size;
    }
    return s;
}

#ifndef IGFARM_SAFE_MODE

- (void)addTapActionOnScreen {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    CGSize size = [self currentCanvasSize];

    // Stagger newly added points slightly around screen center so they don't stack on top of each other
    NSInteger count = (NSInteger)preset.actions.count;
    CGFloat offsetX = ((count % 5) - 2) * 26.0;
    CGFloat offsetY = (((count / 5) % 4) - 1.5) * 28.0;
    CGPoint pt = CGPointMake(MAX(36.0, MIN(size.width - 36.0, size.width * 0.5 + offsetX)),
                             MAX(60.0, MIN(size.height - 60.0, size.height * 0.5 + offsetY)));

    ACActionItem *item = [ACActionItem tapActionAtPoint:pt inSize:size];
    [preset.actions addObject:item];
    [[ACPresetStore sharedStore] save];

    self.markersHidden = NO;
    self.controlBar.markersHidden = NO;
    [self rebuildMarkers];
    [self.settingsPanel reloadAllData];
    [self showToast:[NSString stringWithFormat:@"Добавлен тап #%lu (перетащи точку)", (unsigned long)preset.actions.count]];
}

- (void)addSwipeActionOnScreen {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    CGSize size = [self currentCanvasSize];

    NSInteger count = (NSInteger)preset.actions.count;
    CGFloat shiftX = ((count % 3) - 1) * 32.0;
    CGPoint startPt = CGPointMake(MAX(40.0, MIN(size.width - 40.0, size.width * 0.5 + shiftX)),
                                  size.height * 0.65);
    CGPoint endPt = CGPointMake(MAX(40.0, MIN(size.width - 40.0, size.width * 0.5 + shiftX)),
                                size.height * 0.35);

    ACActionItem *item = [ACActionItem swipeActionFromPoint:startPt toPoint:endPt inSize:size];
    [preset.actions addObject:item];
    [[ACPresetStore sharedStore] save];

    self.markersHidden = NO;
    self.controlBar.markersHidden = NO;
    [self rebuildMarkers];
    [self.settingsPanel reloadAllData];
    [self showToast:[NSString stringWithFormat:@"Добавлен свайп #%lu (перетащи S и E)", (unsigned long)preset.actions.count]];
}

- (void)rebuildMarkers {
    for (ACMarkerView *m in self.markerViews) {
        [m removeFromSuperview];
    }
    [self.markerViews removeAllObjects];

    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    CGSize size = [self currentCanvasSize];
    BOOL running = [ACTouchEngine sharedEngine].isRunning;
    UIView *rootView = self.overlayWindow.overlayRootVC.view;

    for (NSUInteger i = 0; i < preset.actions.count; i++) {
        ACActionItem *item = preset.actions[i];
        NSInteger displayIdx = (NSInteger)(i + 1);

        if (item.type == ACActionTypeSwipe) {
            ACMarkerView *startMarker = [[ACMarkerView alloc] initWithActionId:item.itemId index:displayIdx role:ACMarkerRoleSwipeStart];
            startMarker.center = [item startPointInSize:size];
            startMarker.hidden = self.markersHidden;
            [startMarker updateDisplayIndex:displayIdx enabled:item.isEnabled locked:running];
            [self bindMarkerCallbacks:startMarker action:item displayIndex:displayIdx];
            [rootView insertSubview:startMarker belowSubview:self.settingsPanel];
            [self.markerViews addObject:startMarker];

            ACMarkerView *endMarker = [[ACMarkerView alloc] initWithActionId:item.itemId index:displayIdx role:ACMarkerRoleSwipeEnd];
            endMarker.center = [item endPointInSize:size];
            endMarker.hidden = self.markersHidden;
            [endMarker updateDisplayIndex:displayIdx enabled:item.isEnabled locked:running];
            [self bindMarkerCallbacks:endMarker action:item displayIndex:displayIdx];
            [rootView insertSubview:endMarker belowSubview:self.settingsPanel];
            [self.markerViews addObject:endMarker];
        } else {
            ACMarkerView *tapMarker = [[ACMarkerView alloc] initWithActionId:item.itemId index:displayIdx role:ACMarkerRoleTap];
            tapMarker.center = [item startPointInSize:size];
            tapMarker.hidden = self.markersHidden;
            [tapMarker updateDisplayIndex:displayIdx enabled:item.isEnabled locked:running];
            [self bindMarkerCallbacks:tapMarker action:item displayIndex:displayIdx];
            [rootView insertSubview:tapMarker belowSubview:self.settingsPanel];
            [self.markerViews addObject:tapMarker];
        }
    }

    [self.swipeOverlayView redrawSwipesForActions:preset.actions inSize:size markersHidden:self.markersHidden];
}

- (void)bindMarkerCallbacks:(ACMarkerView *)marker action:(ACActionItem *)item displayIndex:(NSInteger)displayIdx {
    __weak typeof(self) weakSelf = self;
    __weak typeof(item) weakItem = item;

    marker.onMoved = ^(ACMarkerView *m, CGPoint newCenter) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        __strong typeof(weakItem) strongItem = weakItem;
        if (!strongSelf || !strongItem) return;

        CGSize sz = [strongSelf currentCanvasSize];
        if (m.role == ACMarkerRoleSwipeEnd) {
            [strongItem setEndPoint:newCenter inSize:sz];
        } else {
            [strongItem setStartPoint:newCenter inSize:sz];
        }
        [strongSelf.swipeOverlayView redrawSwipesForActions:[ACPresetStore sharedStore].activePreset.actions
                                                     inSize:sz
                                              markersHidden:strongSelf.markersHidden];
    };

    marker.onDragEnded = ^(ACMarkerView *m, CGPoint finalCenter) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        __strong typeof(weakItem) strongItem = weakItem;
        if (!strongSelf || !strongItem) return;

        CGSize sz = [strongSelf currentCanvasSize];
        if (m.role == ACMarkerRoleSwipeEnd) {
            [strongItem setEndPoint:finalCenter inSize:sz];
        } else {
            [strongItem setStartPoint:finalCenter inSize:sz];
        }
        [[ACPresetStore sharedStore] save];
        if (!strongSelf.settingsPanel.hidden) {
            [strongSelf.settingsPanel reloadAllData];
        }
    };

    marker.onTapped = ^(ACMarkerView *m) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        __strong typeof(weakItem) strongItem = weakItem;
        if (!strongSelf || !strongItem) return;
        if ([ACTouchEngine sharedEngine].isRunning) return;

        UIView *root = strongSelf.overlayWindow.overlayRootVC.view;
        [strongSelf.settingsPanel presentQuickEditorForAction:strongItem index:displayIdx inContainer:root];
    };
}

- (void)updateMarkersLockState:(BOOL)running {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    for (ACMarkerView *m in self.markerViews) {
        BOOL enabled = YES;
        for (ACActionItem *a in preset.actions) {
            if ([a.itemId isEqualToString:m.actionId]) {
                enabled = a.isEnabled;
                break;
            }
        }
        [m updateDisplayIndex:m.displayIndex enabled:enabled locked:running];
    }
}

#pragma mark - Control Bar Actions

- (void)toggleRecording {
    ACTouchRecorder *recorder = [ACTouchRecorder sharedRecorder];
    if (recorder.isRecording) {
        NSArray<ACActionItem *> *recorded = [recorder stopRecording];
        [self.controlBar updateRecordingState:NO recordedSteps:0];
        self.markersHidden = NO;
        self.controlBar.markersHidden = NO;

        if (recorded.count > 0) {
            ACPresetStore *store = [ACPresetStore sharedStore];
            NSString *presetName = [NSString stringWithFormat:@"Запись %lu", (unsigned long)(store.presets.count + 1)];
            ACPreset *newPreset = [store createPresetWithName:presetName];
            newPreset.executionMode = ACExecutionModeSequential;
            [newPreset.actions addObjectsFromArray:recorded];
            [store save];

            [self rebuildMarkers];
            [self.settingsPanel reloadAllData];
            [self showToast:[NSString stringWithFormat:@"Записано %lu шагов -> %@",
                             (unsigned long)recorded.count, newPreset.name]];
        } else {
            [self rebuildMarkers];
            [self showToast:@"Действия не записаны"];
        }
    } else {
        if ([ACTouchEngine sharedEngine].isRunning) {
            [[ACTouchEngine sharedEngine] stop];
        }
        self.settingsPanel.hidden = YES;
        [self.vaultPanel setPanelVisible:NO];
        [self.vaultQuickStrip setActiveVisible:NO inContainerBounds:CGRectZero];

        // Temporarily hide existing markers so the host app is completely unobstructed while recording
        self.markersHidden = YES;
        self.controlBar.markersHidden = YES;
        for (ACMarkerView *m in self.markerViews) {
            m.hidden = YES;
        }
        [self.swipeOverlayView redrawSwipesForActions:@[] inSize:[self currentCanvasSize] markersHidden:YES];

        [recorder startRecordingInCanvasSize:[self currentCanvasSize]];
        [self.controlBar updateRecordingState:YES recordedSteps:0];
        [self showToast:@"Запись: свайпай/тапай, затем нажми стоп"];
    }
}

- (void)toggleAutoClick {
    if ([ACTouchRecorder sharedRecorder].isRecording) {
        [[ACTouchRecorder sharedRecorder] cancelRecording];
        [self.controlBar updateRecordingState:NO recordedSteps:0];
        self.markersHidden = YES;
        self.controlBar.markersHidden = YES;
        [self rebuildMarkers];
    }

    ACTouchEngine *engine = [ACTouchEngine sharedEngine];
    if (engine.isRunning) {
        [engine stop];
        [self showToast:@"Остановлено"];
    } else {
        // Auto-hide settings panel when starting so it doesn't obstruct target buttons
        self.settingsPanel.hidden = YES;
        [self.vaultPanel setPanelVisible:NO];
        [self.vaultQuickStrip setActiveVisible:NO inContainerBounds:CGRectZero];

        ACPreset *preset = [ACPresetStore sharedStore].activePreset;
        NSString *errReason = nil;
        if (![engine startWithPreset:preset errorReason:&errReason]) {
            [self showToast:errReason ?: @"Ошибка запуска"];
        }
    }
}

- (void)toggleSettingsPanel {
    BOOL show = self.settingsPanel.hidden;
    if (show) {
        [self.vaultPanel setPanelVisible:NO];
    }
    self.settingsPanel.hidden = !show;
    if (show) {
        [self.settingsPanel layoutForContainerSize:[self currentCanvasSize]];
        [self.settingsPanel reloadAllData];
    }
}

- (void)toggleMarkersVisibility {
    self.markersHidden = !self.markersHidden;
    self.controlBar.markersHidden = self.markersHidden;
    for (ACMarkerView *m in self.markerViews) {
        m.hidden = self.markersHidden;
    }
    [self.swipeOverlayView redrawSwipesForActions:[ACPresetStore sharedStore].activePreset.actions
                                           inSize:[self currentCanvasSize]
                                    markersHidden:self.markersHidden];
    [self showToast:self.markersHidden ? @"Маркеры скрыты" : @"Маркеры показаны"];
}
#endif // !IGFARM_SAFE_MODE

- (void)toggleQuickStrip {
    BOOL show = self.vaultQuickStrip.hidden;
    if (show) {
        [self.vaultPanel setPanelVisible:NO];
#ifndef IGFARM_SAFE_MODE
        self.settingsPanel.hidden = YES;
#endif
        UIView *root = self.overlayWindow.overlayRootVC.view;
        [self.vaultQuickStrip setActiveVisible:YES inContainerBounds:root.bounds];
    } else {
        [self.vaultQuickStrip setActiveVisible:NO inContainerBounds:CGRectZero];
    }
}

- (void)toggleVaultPanel {
    BOOL show = self.vaultPanel.hidden;
    if (show) {
#ifndef IGFARM_SAFE_MODE
        self.settingsPanel.hidden = YES;
#endif
        [self.vaultQuickStrip setActiveVisible:NO inContainerBounds:CGRectZero];
        [self.vaultPanel layoutForContainerSize:[self currentCanvasSize]];
    }
    [self.vaultPanel setPanelVisible:show];
}

- (void)showToast:(NSString *)message {
    UIView *root = self.overlayWindow.overlayRootVC.view;
    [ACOverlayEffects showToast:message inView:root];
}

#pragma mark - Rotation, Split-View & Lifecycle

- (void)handleOrientationNotification {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.overlayWindow) return;
        UIWindowScene *scene = self.overlayWindow.windowScene ?: [self findActiveWindowScene];
        CGRect targetBounds = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
        if (!CGRectEqualToRect(self.overlayWindow.bounds, targetBounds)) {
            self.overlayWindow.frame = targetBounds;
        }
        [self handleLayoutSizeChanged:self.overlayWindow.bounds.size];
    });
}

- (void)handleLayoutSizeChanged:(CGSize)newSize {
    if (newSize.width <= 1.0 || newSize.height <= 1.0) return;

#ifndef IGFARM_SAFE_MODE
    // Remap all normalized coordinates cleanly onto the new Portrait/Landscape/Split-View canvas
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    for (ACMarkerView *m in self.markerViews) {
        for (ACActionItem *item in preset.actions) {
            if ([item.itemId isEqualToString:m.actionId]) {
                if (m.role == ACMarkerRoleSwipeEnd) {
                    m.center = [item endPointInSize:newSize];
                } else {
                    m.center = [item startPointInSize:newSize];
                }
                break;
            }
        }
    }

    [self.swipeOverlayView redrawSwipesForActions:preset.actions inSize:newSize markersHidden:self.markersHidden];
    [self.settingsPanel layoutForContainerSize:newSize];
    if (!self.settingsPanel.hidden) {
        [self.settingsPanel reloadAllData];
    }
#endif
    [self.vaultPanel layoutForContainerSize:newSize];
    if (!self.vaultPanel.hidden) {
        [self.vaultPanel reloadAllData];
    }
    if (!self.vaultQuickStrip.hidden) {
        [self.vaultQuickStrip clampToContainerBounds:CGRectMake(0, 0, newSize.width, newSize.height) animated:YES];
    }
    [self.controlBar clampToContainerBounds:CGRectMake(0, 0, newSize.width, newSize.height) animated:YES];
}

- (void)handleAppDidEnterBackground {
#ifndef IGFARM_SAFE_MODE
    if ([ACTouchRecorder sharedRecorder].isRecording) {
        [[ACTouchRecorder sharedRecorder] cancelRecording];
        [self.controlBar updateRecordingState:NO recordedSteps:0];
        self.markersHidden = NO;
        self.controlBar.markersHidden = NO;
        [self rebuildMarkers];
    }
    if ([ACTouchEngine sharedEngine].isRunning) {
        [[ACTouchEngine sharedEngine] stopWithReason:@"Свернуто в фон - автостоп"];
    }
#endif
}

- (void)handleAppDidBecomeActive {
    IGVaultStore *store = [IGVaultStore sharedStore];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (store.isConfigured && !store.isSyncing && (now - store.lastSyncTimestamp) > 20.0) {
        [store syncWithCompletion:nil];
    }
}

@end
