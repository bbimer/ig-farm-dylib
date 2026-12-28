//
//  ACOverlayViews.m
//  SimpleAutoClicker
//

#import "ACOverlayViews.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

#pragma mark - ACOverlayRootViewController

@interface ACOverlayRootViewController ()
@property (nonatomic, assign) CGSize lastNotifiedSize;
@end

@implementation ACOverlayRootViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize currentSize = self.view.bounds.size;
    if (!CGSizeEqualToSize(currentSize, self.lastNotifiedSize) && currentSize.width > 1.0 && currentSize.height > 1.0) {
        self.lastNotifiedSize = currentSize;
        if (self.onLayoutSizeChanged) {
            self.onLayoutSizeChanged(currentSize);
        }
    }
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

@end

#pragma mark - ACOverlayWindow

@interface ACOverlayWindow ()
@property (nonatomic, strong, readwrite) ACOverlayRootViewController *overlayRootVC;
@end

@implementation ACOverlayWindow

- (instancetype)initWithWindowScene:(UIWindowScene *)windowScene {
    self = [super initWithWindowScene:windowScene];
    if (self) {
        [self commonOverlaySetup];
    }
    return self;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self commonOverlaySetup];
    }
    return self;
}

- (void)commonOverlaySetup {
    self.windowLevel = UIWindowLevelAlert + 2;
    self.backgroundColor = [UIColor clearColor];
    self.overlayRootVC = [[ACOverlayRootViewController alloc] init];
    self.rootViewController = self.overlayRootVC;
}

// Pass touches on empty overlay background directly through to the host application.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hitView = [super hitTest:point withEvent:event];
    if (hitView == self || hitView == self.rootViewController.view) {
        return nil;
    }
    return hitView;
}

- (BOOL)_canAffectStatusBarAppearance {
    return NO;
}

@end

#ifndef IGFARM_SAFE_MODE
#pragma mark - ACMarkerView

@interface ACMarkerView ()
@property (nonatomic, strong) CAShapeLayer *crosshairLayer;
@property (nonatomic, strong) UILabel *badgeLabel;
@end

@implementation ACMarkerView

- (instancetype)initWithActionId:(NSString *)actionId index:(NSInteger)index role:(ACMarkerRole)role {
    self = [super initWithFrame:CGRectMake(0, 0, 46, 46)];
    if (self) {
        _actionId = [actionId copy];
        _displayIndex = index;
        _role = role;
        _actionEnabled = YES;
        _lockedForRunning = NO;

        self.backgroundColor = [UIColor clearColor];

        _crosshairLayer = [CAShapeLayer layer];
        _crosshairLayer.frame = self.bounds;
        [self.layer addSublayer:_crosshairLayer];

        _badgeLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 24, 24)];
        _badgeLabel.center = CGPointMake(23, 23);
        _badgeLabel.textAlignment = NSTextAlignmentCenter;
        _badgeLabel.font = [UIFont boldSystemFontOfSize:11];
        _badgeLabel.textColor = [UIColor whiteColor];
        _badgeLabel.layer.cornerRadius = 12;
        _badgeLabel.layer.masksToBounds = YES;
        _badgeLabel.layer.borderWidth = 1.5;
        _badgeLabel.layer.borderColor = [UIColor whiteColor].CGColor;
        [self addSubview:_badgeLabel];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        [self addGestureRecognizer:pan];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        [self addGestureRecognizer:tap];

        [self refreshAppearance];
    }
    return self;
}

- (UIColor *)accentColor {
    if (!self.actionEnabled) {
        return [UIColor colorWithWhite:0.55 alpha:0.85];
    }
    switch (self.role) {
        case ACMarkerRoleSwipeStart:
            return [UIColor colorWithRed:1.0 green:0.58 blue:0.0 alpha:0.95]; // Amber Orange
        case ACMarkerRoleSwipeEnd:
            return [UIColor colorWithRed:0.19 green:0.82 blue:0.35 alpha:0.95]; // Emerald Green
        case ACMarkerRoleTap:
        default:
            return [UIColor colorWithRed:0.0 green:0.75 blue:1.0 alpha:0.95]; // Vivid Cyan
    }
}

- (void)updateDisplayIndex:(NSInteger)index enabled:(BOOL)enabled locked:(BOOL)locked {
    self.displayIndex = index;
    self.actionEnabled = enabled;
    self.lockedForRunning = locked;
    [self refreshAppearance];
}

- (void)refreshAppearance {
    UIColor *color = [self accentColor];

    // Draw outer ring + 4 crosshair ticks
    UIBezierPath *path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(self.bounds, 4, 4)];
    CGFloat cx = CGRectGetMidX(self.bounds);
    CGFloat cy = CGRectGetMidY(self.bounds);
    // Top, bottom, left, right ticks
    [path moveToPoint:CGPointMake(cx, 1)];
    [path addLineToPoint:CGPointMake(cx, 9)];
    [path moveToPoint:CGPointMake(cx, 37)];
    [path addLineToPoint:CGPointMake(cx, 45)];
    [path moveToPoint:CGPointMake(1, cy)];
    [path addLineToPoint:CGPointMake(9, cy)];
    [path moveToPoint:CGPointMake(37, cy)];
    [path addLineToPoint:CGPointMake(45, cy)];

    self.crosshairLayer.path = path.CGPath;
    self.crosshairLayer.strokeColor = color.CGColor;
    self.crosshairLayer.fillColor = [color colorWithAlphaComponent:0.14].CGColor;
    self.crosshairLayer.lineWidth = 2.0;
    self.crosshairLayer.lineDashPattern = self.actionEnabled ? nil : @[@3, @3];

    self.badgeLabel.backgroundColor = [color colorWithAlphaComponent:0.92];
    if (self.role == ACMarkerRoleSwipeStart) {
        self.badgeLabel.text = [NSString stringWithFormat:@"%ldS", (long)self.displayIndex];
        self.badgeLabel.font = [UIFont boldSystemFontOfSize:9.5];
    } else if (self.role == ACMarkerRoleSwipeEnd) {
        self.badgeLabel.text = [NSString stringWithFormat:@"%ldE", (long)self.displayIndex];
        self.badgeLabel.font = [UIFont boldSystemFontOfSize:9.5];
    } else {
        self.badgeLabel.text = [NSString stringWithFormat:@"%ld", (long)self.displayIndex];
        self.badgeLabel.font = [UIFont boldSystemFontOfSize:11.5];
    }

    // While running, disable touch interception so markers never block real/simulated clicks
    self.userInteractionEnabled = !self.lockedForRunning;
    self.alpha = self.lockedForRunning ? 0.42 : (self.actionEnabled ? 0.96 : 0.55);
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *container = self.superview;
    if (!container) return;

    CGPoint translation = [pan translationInView:container];
    CGPoint next = CGPointMake(self.center.x + translation.x, self.center.y + translation.y);

    CGFloat margin = 12.0;
    next.x = MAX(margin, MIN(next.x, container.bounds.size.width - margin));
    next.y = MAX(margin, MIN(next.y, container.bounds.size.height - margin));

    self.center = next;
    [pan setTranslation:CGPointZero inView:container];

    if (pan.state == UIGestureRecognizerStateBegan) {
        [UIView animateWithDuration:0.12 animations:^{
            self.transform = CGAffineTransformMakeScale(1.18, 1.18);
        }];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [UIView animateWithDuration:0.12 animations:^{
            self.transform = CGAffineTransformIdentity;
        }];
        if (self.onDragEnded) {
            self.onDragEnded(self, next);
        }
    }

    if (self.onMoved) {
        self.onMoved(self, next);
    }
}

- (void)handleTap:(UITapGestureRecognizer *)tap {
    if (self.onTapped) {
        self.onTapped(self);
    }
}

@end

#pragma mark - ACSwipePathOverlayView

@interface ACSwipePathOverlayView ()
@property (nonatomic, strong) CAShapeLayer *activeLinesLayer;
@property (nonatomic, strong) CAShapeLayer *disabledLinesLayer;
@end

@implementation ACSwipePathOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;

        _activeLinesLayer = [CAShapeLayer layer];
        _activeLinesLayer.strokeColor = [UIColor colorWithRed:1.0 green:0.72 blue:0.18 alpha:0.88].CGColor;
        _activeLinesLayer.fillColor = [UIColor clearColor].CGColor;
        _activeLinesLayer.lineWidth = 2.5;
        _activeLinesLayer.lineCap = kCALineCapRound;
        _activeLinesLayer.lineJoin = kCALineJoinRound;
        _activeLinesLayer.lineDashPattern = @[@6, @4];
        [self.layer addSublayer:_activeLinesLayer];

        _disabledLinesLayer = [CAShapeLayer layer];
        _disabledLinesLayer.strokeColor = [UIColor colorWithWhite:0.6 alpha:0.45].CGColor;
        _disabledLinesLayer.fillColor = [UIColor clearColor].CGColor;
        _disabledLinesLayer.lineWidth = 1.8;
        _disabledLinesLayer.lineDashPattern = @[@4, @4];
        [self.layer addSublayer:_disabledLinesLayer];
    }
    return self;
}

- (void)redrawSwipesForActions:(NSArray<ACActionItem *> *)actions inSize:(CGSize)size markersHidden:(BOOL)hidden {
    if (hidden || size.width <= 1.0 || size.height <= 1.0) {
        self.activeLinesLayer.path = NULL;
        self.disabledLinesLayer.path = NULL;
        return;
    }

    UIBezierPath *activePath = [UIBezierPath bezierPath];
    UIBezierPath *disabledPath = [UIBezierPath bezierPath];

    for (ACActionItem *item in actions) {
        if (item.type != ACActionTypeSwipe) continue;
        CGPoint p0 = [item startPointInSize:size];
        CGPoint p1 = [item endPointInSize:size];
        UIBezierPath *target = item.isEnabled ? activePath : disabledPath;

        [target moveToPoint:p0];
        [target addLineToPoint:p1];

        // Draw directional arrowhead near endpoint (offset slightly so it clears marker badge)
        CGFloat dx = p1.x - p0.x;
        CGFloat dy = p1.y - p0.y;
        CGFloat len = hypot(dx, dy);
        if (len > 30.0) {
            CGFloat angle = atan2(dy, dx);
            CGFloat tipBack = 20.0;
            CGPoint tip = CGPointMake(p1.x - cos(angle) * tipBack, p1.y - sin(angle) * tipBack);
            CGFloat arrowLen = 11.0;
            CGFloat wingAngle = 0.52; // ~30 deg
            CGPoint w1 = CGPointMake(tip.x - arrowLen * cos(angle - wingAngle),
                                     tip.y - arrowLen * sin(angle - wingAngle));
            CGPoint w2 = CGPointMake(tip.x - arrowLen * cos(angle + wingAngle),
                                     tip.y - arrowLen * sin(angle + wingAngle));
            [target moveToPoint:w1];
            [target addLineToPoint:tip];
            [target addLineToPoint:w2];
        }
    }

    self.activeLinesLayer.path = activePath.CGPath;
    self.disabledLinesLayer.path = disabledPath.CGPath;
}

@end
#endif // !IGFARM_SAFE_MODE

#pragma mark - ACFloatingControlBar

@interface ACFloatingControlBar ()
@property (nonatomic, assign, readwrite) BOOL isCollapsed;
@property (nonatomic, assign) BOOL isStealthTucked;
@property (nonatomic, assign) BOOL dockedOnLeft;
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIView *tintOverlay;
@property (nonatomic, strong) UIStackView *stackView;
#ifndef IGFARM_SAFE_MODE
@property (nonatomic, strong) UIButton *runBtn;
@property (nonatomic, strong) UIButton *recordBtn;
@property (nonatomic, strong) UILabel *cycleBadge;
@property (nonatomic, strong) UIButton *addTapBtn;
@property (nonatomic, strong) UIButton *addSwipeBtn;
@property (nonatomic, strong) UIButton *settingsBtn;
@property (nonatomic, strong) UIButton *visibilityBtn;
#endif
@property (nonatomic, strong) UIButton *vaultBtn;
@property (nonatomic, strong) UIButton *quickStripBtn;
@property (nonatomic, strong) UIButton *collapseBtn;
@property (nonatomic, strong) UIButton *orbBtn;
@property (nonatomic, strong) UIView *stealthBarIndicator;
@property (nonatomic, strong, nullable) NSTimer *stealthTimer;
@end

@implementation ACFloatingControlBar

#ifdef IGFARM_SAFE_MODE
static const CGFloat kBarWidth = 44.0;
static const CGFloat kBarExpandedHeight = 148.0;
#else
static const CGFloat kBarWidth = 46.0;
static const CGFloat kBarExpandedHeight = 340.0;
#endif
static const CGFloat kOrbSize = 36.0;

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:CGRectMake(frame.origin.x, frame.origin.y, kBarWidth, kBarExpandedHeight)];
    if (self) {
        _dockedOnLeft = NO;
        _isStealthTucked = NO;

        self.layer.cornerRadius = kBarWidth * 0.5;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.42;
        self.layer.shadowRadius = 10.0;
        self.layer.shadowOffset = CGSizeMake(0, 4);

        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
        _blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
        _blurView.frame = self.bounds;
        _blurView.layer.cornerRadius = kBarWidth * 0.5;
        _blurView.layer.masksToBounds = YES;
        _blurView.layer.borderWidth = 0.8;
        _blurView.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.15].CGColor;
        [self addSubview:_blurView];

        _tintOverlay = [[UIView alloc] initWithFrame:self.bounds];
        _tintOverlay.backgroundColor = [UIColor colorWithRed:0.03 green:0.04 blue:0.06 alpha:0.55];
        _tintOverlay.userInteractionEnabled = NO;
        [_blurView.contentView addSubview:_tintOverlay];

        // Drag handle pill at top
        UIView *grip = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 20, 3.0)];
        grip.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.35];
        grip.layer.cornerRadius = 1.5;
        grip.translatesAutoresizingMaskIntoConstraints = NO;

        _vaultBtn = [self makeIconButton:@"◈" tint:[UIColor colorWithRed:0.22 green:0.90 blue:0.54 alpha:1.0] action:@selector(tapVault)];
        _collapseBtn = [self makeIconButton:@"‹" tint:[[UIColor whiteColor] colorWithAlphaComponent:0.65] action:@selector(tapCollapse)];

#ifdef IGFARM_SAFE_MODE
        _quickStripBtn = [self makeIconButton:@"⚡" tint:[UIColor colorWithRed:1.0 green:0.78 blue:0.25 alpha:1.0] action:@selector(tapQuickStrip)];
        _stackView = [[UIStackView alloc] initWithArrangedSubviews:@[
            grip, _vaultBtn, _quickStripBtn, _collapseBtn
        ]];
#else
        _runBtn = [self makeIconButton:@"▶" tint:[UIColor colorWithRed:0.19 green:0.86 blue:0.42 alpha:1.0] action:@selector(tapRun)];
        _recordBtn = [self makeIconButton:@"●" tint:[UIColor colorWithRed:1.0 green:0.30 blue:0.26 alpha:1.0] action:@selector(tapRecord)];
        _cycleBadge = [[UILabel alloc] init];
        _cycleBadge.font = [UIFont monospacedDigitSystemFontOfSize:9.0 weight:UIFontWeightSemibold];
        _cycleBadge.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.80];
        _cycleBadge.textAlignment = NSTextAlignmentCenter;
        _cycleBadge.text = @"IDLE";

        _addTapBtn = [self makeIconButton:@"⊕" tint:[UIColor colorWithRed:0.15 green:0.78 blue:1.0 alpha:1.0] action:@selector(tapAddTap)];
        _addSwipeBtn = [self makeIconButton:@"↗" tint:[UIColor colorWithRed:1.0 green:0.64 blue:0.08 alpha:1.0] action:@selector(tapAddSwipe)];
        _settingsBtn = [self makeIconButton:@"⚙" tint:[[UIColor whiteColor] colorWithAlphaComponent:0.92] action:@selector(tapSettings)];
        _visibilityBtn = [self makeIconButton:@"◉" tint:[UIColor colorWithWhite:0.88 alpha:1.0] action:@selector(tapVisibility)];

        _stackView = [[UIStackView alloc] initWithArrangedSubviews:@[
            grip, _runBtn, _recordBtn, _cycleBadge, _addTapBtn, _addSwipeBtn, _vaultBtn, _settingsBtn, _visibilityBtn, _collapseBtn
        ]];
#endif
        _stackView.axis = UILayoutConstraintAxisVertical;
        _stackView.alignment = UIStackViewAlignmentCenter;
        _stackView.distribution = UIStackViewDistributionEqualSpacing;
        _stackView.frame = CGRectInset(self.bounds, 4, 10);
        [_blurView.contentView addSubview:_stackView];

        [NSLayoutConstraint activateConstraints:@[
            [grip.widthAnchor constraintEqualToConstant:20],
            [grip.heightAnchor constraintEqualToConstant:3.0],
        ]];

        // Collapsed sleek micro-orb (layout managed explicitly in layoutSubviews - zero autoresizing drift!)
        _orbBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        _orbBtn.frame = self.bounds;
        _orbBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        _orbBtn.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
        [_orbBtn setTitle:@"IG" forState:UIControlStateNormal];
        _orbBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightHeavy];
        _orbBtn.titleLabel.textAlignment = NSTextAlignmentCenter;
        [_orbBtn setTitleColor:[[UIColor whiteColor] colorWithAlphaComponent:0.92] forState:UIControlStateNormal];
        [_orbBtn addTarget:self action:@selector(tapExpandOrb) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *orbHold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleOrbLongPress:)];
        orbHold.minimumPressDuration = 0.35;
        [_orbBtn addGestureRecognizer:orbHold];
        _orbBtn.hidden = YES;
        [_blurView.contentView addSubview:_orbBtn];

        // Minimalist edge indicator shown when tucked into the screen bezel in stealth mode
        _stealthBarIndicator = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 2.5, 16.0)];
        _stealthBarIndicator.backgroundColor = [UIColor colorWithRed:0.25 green:0.90 blue:0.56 alpha:0.90];
        _stealthBarIndicator.layer.cornerRadius = 1.25;
        _stealthBarIndicator.userInteractionEnabled = NO;
        _stealthBarIndicator.hidden = YES;
        [_blurView.contentView addSubview:_stealthBarIndicator];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        [self addGestureRecognizer:pan];
    }
    return self;
}

- (void)dealloc {
    [self.stealthTimer invalidate];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.blurView.frame = self.bounds;
    self.tintOverlay.frame = self.bounds;
    if (!self.isCollapsed) {
        self.stackView.frame = CGRectInset(self.bounds, 4.0, 10.0);
    }
    self.orbBtn.frame = self.bounds;

    // Place the slim stealth indicator on the visible inner lip of the tucked pill
    CGFloat indX = self.dockedOnLeft ? (self.bounds.size.width - 6.0) : 3.5;
    self.stealthBarIndicator.frame = CGRectMake(indX, (self.bounds.size.height - 16.0) * 0.5, 2.5, 16.0);
}

- (UIButton *)makeIconButton:(NSString *)title tint:(UIColor *)tint action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:tint forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:19 weight:UIFontWeightSemibold];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [btn.widthAnchor constraintEqualToConstant:36],
        [btn.heightAnchor constraintEqualToConstant:30],
    ]];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

#ifndef IGFARM_SAFE_MODE
- (void)setMarkersHidden:(BOOL)markersHidden {
    _markersHidden = markersHidden;
    [self.visibilityBtn setTitle:markersHidden ? @"◎" : @"◉" forState:UIControlStateNormal];
    [self.visibilityBtn setTitleColor:markersHidden ? [UIColor colorWithWhite:0.5 alpha:1.0] : [UIColor whiteColor] forState:UIControlStateNormal];
}

- (void)updateRunningState:(BOOL)running cycleCount:(NSInteger)cycles {
    self.isRunning = running;
    if (running) {
        [self.runBtn setTitle:@"⏹" forState:UIControlStateNormal];
        [self.runBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.27 blue:0.23 alpha:1.0] forState:UIControlStateNormal];
        self.cycleBadge.text = [NSString stringWithFormat:@"#%ld", (long)cycles];
        self.cycleBadge.textColor = [UIColor colorWithRed:0.19 green:0.82 blue:0.35 alpha:1.0];
        self.blurView.layer.borderColor = [UIColor colorWithRed:0.19 green:0.82 blue:0.35 alpha:0.85].CGColor;
        [self.orbBtn setTitle:cycles > 0 ? [NSString stringWithFormat:@"%ld", (long)cycles] : @"▶" forState:UIControlStateNormal];
        self.orbBtn.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightBold];
    } else if (!self.isRecording) {
        [self.runBtn setTitle:@"▶" forState:UIControlStateNormal];
        [self.runBtn setTitleColor:[UIColor colorWithRed:0.19 green:0.82 blue:0.35 alpha:1.0] forState:UIControlStateNormal];
        self.cycleBadge.text = @"IDLE";
        self.cycleBadge.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.75];
        self.blurView.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.18].CGColor;
        [self.orbBtn setTitle:@"IG" forState:UIControlStateNormal];
        self.orbBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightHeavy];
    }
}

- (void)updateRecordingState:(BOOL)recording recordedSteps:(NSInteger)steps {
    self.isRecording = recording;
    if (recording) {
        [self.recordBtn setTitle:@"⏹" forState:UIControlStateNormal];
        [self.recordBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.27 blue:0.23 alpha:1.0] forState:UIControlStateNormal];
        self.cycleBadge.text = [NSString stringWithFormat:@"R:%ld", (long)steps];
        self.cycleBadge.textColor = [UIColor colorWithRed:1.0 green:0.36 blue:0.32 alpha:1.0];
        self.blurView.layer.borderColor = [UIColor colorWithRed:1.0 green:0.27 blue:0.23 alpha:0.95].CGColor;
        [self.orbBtn setTitle:[NSString stringWithFormat:@"R%ld", (long)steps] forState:UIControlStateNormal];
        self.orbBtn.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightBold];
    } else {
        [self.recordBtn setTitle:@"●" forState:UIControlStateNormal];
        [self.recordBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.27 blue:0.23 alpha:1.0] forState:UIControlStateNormal];
        if (!self.isRunning) {
            self.cycleBadge.text = @"IDLE";
            self.cycleBadge.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.75];
            self.blurView.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.15].CGColor;
            [self.orbBtn setTitle:@"IG" forState:UIControlStateNormal];
            self.orbBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightHeavy];
        }
    }
}
#endif

- (void)scheduleStealthTuckIfNeeded {
    [self.stealthTimer invalidate];
    self.stealthTimer = nil;
    if (!self.isCollapsed) return;

    __weak typeof(self) weakSelf = self;
    self.stealthTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:NO block:^(NSTimer *t) {
        (void)t;
        [weakSelf enterStealthTuckAnimated:YES];
    }];
}

- (void)enterStealthTuckAnimated:(BOOL)animated {
    if (!self.isCollapsed || !self.superview) return;
    self.isStealthTucked = YES;
    CGRect container = self.superview.bounds;
    self.dockedOnLeft = (self.center.x < container.size.width * 0.5);

    // Tuck ~62% of the 36pt pill off-screen so only a clean ~13pt dark-glass edge lip remains visible
    CGFloat visibleLip = 13.0;
    CGFloat halfW = self.bounds.size.width * 0.5;
    CGFloat targetX = self.dockedOnLeft
        ? (visibleLip - halfW)
        : (container.size.width - visibleLip + halfW);

    dispatch_block_t apply = ^{
        self.center = CGPointMake(targetX, self.center.y);
#ifdef IGFARM_SAFE_MODE
        self.alpha = 0.30;
#else
        self.alpha = self.isRunning ? 0.58 : 0.30;
#endif
        self.orbBtn.titleLabel.alpha = 0.0;
        self.stealthBarIndicator.hidden = NO;
        [self setNeedsLayout];
        [self layoutIfNeeded];
    };

    if (animated) {
        [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.2 options:UIViewAnimationOptionAllowUserInteraction animations:apply completion:nil];
    } else {
        apply();
    }
}

- (void)wakeFromStealthAnimated:(BOOL)animated {
    [self.stealthTimer invalidate];
    self.stealthTimer = nil;
    self.isStealthTucked = NO;

    dispatch_block_t apply = ^{
        self.alpha = 1.0;
        self.orbBtn.titleLabel.alpha = 1.0;
        self.stealthBarIndicator.hidden = YES;
    };
    if (animated) {
        [UIView animateWithDuration:0.16 animations:apply];
    } else {
        apply();
    }
}

- (void)setCollapsed:(BOOL)collapsed animated:(BOOL)animated {
    [self.stealthTimer invalidate];
    self.stealthTimer = nil;
    self.isCollapsed = collapsed;
    self.isStealthTucked = NO;

    CGPoint oldCenter = self.center;
    if (self.superview && self.superview.bounds.size.width > 1.0) {
        self.dockedOnLeft = (oldCenter.x < self.superview.bounds.size.width * 0.5);
    }

    CGRect targetBounds = collapsed
        ? CGRectMake(0, 0, kOrbSize, kOrbSize)
        : CGRectMake(0, 0, kBarWidth, kBarExpandedHeight);

    dispatch_block_t apply = ^{
        self.alpha = 1.0;
        self.bounds = targetBounds;
        self.center = oldCenter;
        CGFloat radius = collapsed ? (kOrbSize * 0.5) : (kBarWidth * 0.5);
        self.layer.cornerRadius = radius;
        self.blurView.layer.cornerRadius = radius;
        self.stackView.hidden = collapsed;
        self.orbBtn.hidden = !collapsed;
        self.orbBtn.titleLabel.alpha = 1.0;
        self.stealthBarIndicator.hidden = YES;
        [self setNeedsLayout];
        [self layoutIfNeeded];
        if (self.superview) {
            [self clampToContainerBounds:self.superview.bounds animated:NO];
        }
    };

    if (animated) {
        [UIView animateWithDuration:0.28
                              delay:0
             usingSpringWithDamping:0.82
              initialSpringVelocity:0.3
                            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction
                         animations:apply
                         completion:^(BOOL finished) {
            (void)finished;
            if (self.isCollapsed) {
                [self scheduleStealthTuckIfNeeded];
            }
        }];
    } else {
        apply();
        if (collapsed) {
            [self scheduleStealthTuckIfNeeded];
        }
    }
}

- (void)clampToContainerBounds:(CGRect)bounds animated:(BOOL)animated {
    if (bounds.size.width <= 1.0 || bounds.size.height <= 1.0) return;

    if (self.isCollapsed && self.isStealthTucked) {
        [self enterStealthTuckAnimated:animated];
        return;
    }

    CGFloat halfW = self.bounds.size.width * 0.5;
    CGFloat halfH = self.bounds.size.height * 0.5;
    CGFloat marginX = self.isCollapsed ? 6.0 : 8.0;
    CGFloat topMargin = 46.0;
    CGFloat bottomMargin = 28.0;

    CGPoint c = self.center;
    // Magnetically snap horizontally to the nearest left or right screen edge
    self.dockedOnLeft = (c.x < bounds.size.width * 0.5);
    c.x = self.dockedOnLeft ? (halfW + marginX) : (bounds.size.width - halfW - marginX);
    c.y = MAX(halfH + topMargin, MIN(c.y, bounds.size.height - halfH - bottomMargin));

    if (animated) {
        [UIView animateWithDuration:0.26
                              delay:0
             usingSpringWithDamping:0.84
              initialSpringVelocity:0.2
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.center = c;
        } completion:nil];
    } else {
        self.center = c;
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *container = self.superview;
    if (!container) return;

    if (pan.state == UIGestureRecognizerStateBegan) {
        [self wakeFromStealthAnimated:YES];
    }

    CGPoint delta = [pan translationInView:container];
    self.center = CGPointMake(self.center.x + delta.x, self.center.y + delta.y);
    [pan setTranslation:CGPointZero inView:container];

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [self clampToContainerBounds:container.bounds animated:YES];
        if (self.isCollapsed) {
            [self scheduleStealthTuckIfNeeded];
        }
    }
}

#ifndef IGFARM_SAFE_MODE
- (void)tapRun { if (self.onToggleRun) self.onToggleRun(); }
- (void)tapRecord { if (self.onToggleRecord) self.onToggleRecord(); }
- (void)tapAddTap { if (self.onAddTap) self.onAddTap(); }
- (void)tapAddSwipe { if (self.onAddSwipe) self.onAddSwipe(); }
- (void)tapSettings { if (self.onToggleSettings) self.onToggleSettings(); }
- (void)tapVisibility { if (self.onToggleMarkersVisibility) self.onToggleMarkersVisibility(); }
#endif
- (void)tapVault { if (self.onToggleVault) self.onToggleVault(); }
- (void)tapQuickStrip { if (self.onToggleQuickStrip) self.onToggleQuickStrip(); }
- (void)tapCollapse { [self setCollapsed:YES animated:YES]; }
- (void)tapExpandOrb { [self setCollapsed:NO animated:YES]; }
- (void)handleOrbLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateBegan) {
        if (self.onToggleVault) self.onToggleVault();
    }
}

@end

#pragma mark - ACOverlayEffects

@implementation ACOverlayEffects

#ifndef IGFARM_SAFE_MODE
+ (void)showRippleAtPoint:(CGPoint)point isSwipe:(BOOL)isSwipe inView:(UIView *)container {
    if (!container) return;

    CGFloat initialSize = 14.0;
    UIView *ring = [[UIView alloc] initWithFrame:CGRectMake(0, 0, initialSize, initialSize)];
    ring.center = point;
    ring.userInteractionEnabled = NO;
    ring.backgroundColor = [UIColor clearColor];
    ring.layer.cornerRadius = initialSize * 0.5;
    ring.layer.borderWidth = 2.2;
    ring.layer.borderColor = (isSwipe
        ? [UIColor colorWithRed:1.0 green:0.62 blue:0.04 alpha:0.9]
        : [UIColor colorWithRed:0.0 green:0.82 blue:1.0 alpha:0.9]).CGColor;
    [container addSubview:ring];

    [UIView animateWithDuration:0.32 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        ring.transform = CGAffineTransformMakeScale(2.8, 2.8);
        ring.alpha = 0.0;
    } completion:^(BOOL finished) {
        [ring removeFromSuperview];
    }];
}
#endif

+ (void)showToast:(NSString *)message inView:(UIView *)container {
    if (!container || message.length == 0) return;

    static const NSInteger kToastTag = 987654;
    [[container viewWithTag:kToastTag] removeFromSuperview];

    UILabel *label = [[UILabel alloc] init];
    label.tag = kToastTag;
    label.text = [NSString stringWithFormat:@"  %@  ", message];
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    label.textColor = [UIColor whiteColor];
    label.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.78];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 2;
    label.layer.cornerRadius = 15.0;
    label.layer.masksToBounds = YES;
    label.userInteractionEnabled = NO;

    CGFloat maxW = MIN(container.bounds.size.width - 48.0, 320.0);
    CGSize fit = [label sizeThatFits:CGSizeMake(maxW, 60.0)];
    CGFloat w = MIN(maxW, fit.width + 20.0);
    CGFloat h = MAX(32.0, fit.height + 12.0);
    label.frame = CGRectMake((container.bounds.size.width - w) * 0.5, 56.0, w, h);
    label.alpha = 0.0;
    [container addSubview:label];

    [UIView animateWithDuration:0.18 animations:^{
        label.alpha = 1.0;
    } completion:^(BOOL finished) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.25 animations:^{
                label.alpha = 0.0;
            } completion:^(BOOL done) {
                [label removeFromSuperview];
            }];
        });
    }];
}

@end
