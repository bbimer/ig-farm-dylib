//
//  IGVaultPanelView.m
//  IGFarm
//

#import "IGVaultPanelView.h"
#import "IGVaultStore.h"
#import "IGVaultTOTP.h"
#ifndef IGFARM_SAFE_MODE
#import "IGTextInjector.h"
#endif
#import "IGIsolator.h"

#pragma mark - Safe Copy / Injection Helper

#ifndef IGFARM_SAFE_MODE
static NSString *const kIGVaultCopyOnlyDefaultsKey = @"igvault_copy_only_mode_v1";

static BOOL igv_isCopyOnlyMode(void) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud objectForKey:kIGVaultCopyOnlyDefaultsKey] == nil) {
        return YES; // Safe clipboard-only default even in full build
    }
    return [ud boolForKey:kIGVaultCopyOnlyDefaultsKey];
}

static void igv_setCopyOnlyMode(BOOL copyOnly) {
    [[NSUserDefaults standardUserDefaults] setBool:copyOnly forKey:kIGVaultCopyOnlyDefaultsKey];
}
#endif

static NSString *igv_injectValue(NSString *value, NSString *label, BOOL replaceSingleLine, UIWindow *excludedWindow) {
    if (value.length == 0) {
        return [NSString stringWithFormat:@"%@ пусто", label];
    }
#ifdef IGFARM_SAFE_MODE
    (void)replaceSingleLine;
    (void)excludedWindow;
    [UIPasteboard generalPasteboard].string = value;
    return [NSString stringWithFormat:@"Скопировано: %@", label];
#else
    if (igv_isCopyOnlyMode()) {
        [UIPasteboard generalPasteboard].string = value;
        return [NSString stringWithFormat:@"Скопировано: %@", label];
    }
    BOOL injected = NO;
    [IGTextInjector injectOrCopyText:value
                   replaceSingleLine:replaceSingleLine
                      excludedWindow:excludedWindow
                           didInject:&injected];
    return injected
        ? [NSString stringWithFormat:@"Вставлено: %@", label]
        : [NSString stringWithFormat:@"Скопировано: %@", label];
#endif
}

static BOOL igv_matchesQuery(NSString *query, NSArray<NSString *> *fields) {
    NSString *trimmed = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return YES;

    NSMutableString *haystack = [NSMutableString string];
    for (NSString *f in fields) {
        if (f.length > 0) {
            [haystack appendString:f];
            [haystack appendString:@" "];
        }
    }
    if (haystack.length == 0) return NO;

    NSArray<NSString *> *tokens = [trimmed componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    for (NSString *tok in tokens) {
        if (tok.length == 0) continue;
        if (![haystack localizedCaseInsensitiveContainsString:tok]) {
            return NO;
        }
    }
    return YES;
}

#pragma mark - Overlay-Safe Search TextField

@interface IGVaultSearchField : UITextField
@end

@implementation IGVaultSearchField

- (BOOL)becomeFirstResponder {
    if (self.window && !self.window.isKeyWindow) {
        [self.window makeKeyWindow];
    }
    return [super becomeFirstResponder];
}

@end

#pragma mark - IGVaultQuickStripView

@interface IGVaultQuickStripView ()
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIButton *loginBtn;
@property (nonatomic, strong) UIButton *passBtn;
@property (nonatomic, strong) UIButton *totpBtn;
@property (nonatomic, strong) UIButton *capBtn;
@property (nonatomic, strong) UIButton *swapBtn;
@property (nonatomic, strong) UIButton *expandBtn;
@property (nonatomic, strong) UIButton *closeBtn;
@property (nonatomic, strong, nullable) NSTimer *tickTimer;
@end

@implementation IGVaultQuickStripView

static const CGFloat kStripHeight = 44.0;

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:CGRectMake(frame.origin.x, frame.origin.y, MAX(280.0, frame.size.width), kStripHeight)];
    if (self) {
        self.layer.cornerRadius = 22.0;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.42;
        self.layer.shadowRadius = 10.0;
        self.layer.shadowOffset = CGSizeMake(0, 4);

        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
        _blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
        _blurView.frame = self.bounds;
        _blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _blurView.layer.cornerRadius = 22.0;
        _blurView.layer.masksToBounds = YES;
        _blurView.layer.borderWidth = 0.8;
        _blurView.layer.borderColor = [UIColor colorWithRed:0.25 green:0.86 blue:0.55 alpha:0.60].CGColor;
        [self addSubview:_blurView];
        _blurView.contentView.backgroundColor = [UIColor colorWithRed:0.03 green:0.04 blue:0.06 alpha:0.55];

        _loginBtn  = [self makeChip:@"Логин"  bg:[UIColor colorWithRed:0.0 green:0.50 blue:0.82 alpha:0.85] action:@selector(tapLogin)];
        _passBtn   = [self makeChip:@"Пароль" bg:[UIColor colorWithRed:0.35 green:0.38 blue:0.46 alpha:0.85] action:@selector(tapPass)];
        _totpBtn   = [self makeChip:@"2FA"    bg:[UIColor colorWithRed:0.16 green:0.62 blue:0.36 alpha:0.90] action:@selector(tapTotp)];
        _capBtn    = [self makeChip:@"Текст"  bg:[UIColor colorWithRed:0.78 green:0.45 blue:0.08 alpha:0.85] action:@selector(tapCaption)];
        _swapBtn   = [self makeIcon:@"!" action:@selector(tapSwap)];
        [_swapBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.42 blue:0.32 alpha:1.0] forState:UIControlStateNormal];
        _expandBtn = [self makeIcon:@"≡" action:@selector(tapExpand)];
        _closeBtn  = [self makeIcon:@"✕" action:@selector(tapClose)];

        _totpBtn.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightBold];

        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
            _loginBtn, _passBtn, _totpBtn, _capBtn, _swapBtn, _expandBtn, _closeBtn
        ]];
        stack.axis = UILayoutConstraintAxisHorizontal;
        stack.alignment = UIStackViewAlignmentCenter;
        stack.spacing = 4.0;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [_blurView.contentView addSubview:stack];

        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:_blurView.contentView.leadingAnchor constant:7],
            [stack.trailingAnchor constraintEqualToAnchor:_blurView.contentView.trailingAnchor constant:-5],
            [stack.topAnchor constraintEqualToAnchor:_blurView.contentView.topAnchor constant:5],
            [stack.bottomAnchor constraintEqualToAnchor:_blurView.contentView.bottomAnchor constant:-5],
            [_swapBtn.widthAnchor constraintEqualToConstant:24],
            [_expandBtn.widthAnchor constraintEqualToConstant:26],
            [_closeBtn.widthAnchor constraintEqualToConstant:26],
        ]];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        [self addGestureRecognizer:pan];
    }
    return self;
}

- (void)dealloc {
    [self.tickTimer invalidate];
}

- (UIButton *)makeChip:(NSString *)title bg:(UIColor *)bg action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.78;
    b.backgroundColor = bg;
    b.layer.cornerRadius = 11.0;
    b.contentEdgeInsets = UIEdgeInsetsMake(5, 5, 5, 5);
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UIButton *)makeIcon:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[[UIColor whiteColor] colorWithAlphaComponent:0.85] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)setActiveVisible:(BOOL)visible inContainerBounds:(CGRect)bounds {
    self.hidden = !visible;
    [self.tickTimer invalidate];
    self.tickTimer = nil;

    if (visible) {
        CGFloat w = MIN(bounds.size.width - 16.0, 356.0);
        if (self.frame.origin.y < 30.0 || self.frame.size.width <= 10.0) {
            self.frame = CGRectMake((bounds.size.width - w) * 0.5, 52.0, w, kStripHeight);
        } else {
            self.bounds = CGRectMake(0, 0, w, kStripHeight);
            [self clampToContainerBounds:bounds animated:NO];
        }
        [self refreshContent];
        __weak typeof(self) weakSelf = self;
        self.tickTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
            (void)t;
            [weakSelf refreshContent];
        }];
    }
}

- (void)refreshContent {
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [store pinnedAccount];
    if (acc && acc.totpSecret.length > 0) {
        NSInteger rem = 30;
        NSString *code = [IGVaultTOTP generateCodeForSecret:acc.totpSecret
                                                clockOffset:store.serverClockOffset
                                           secondsRemaining:&rem];
        if (code.length == 6) {
            [self.totpBtn setTitle:[NSString stringWithFormat:@"%@ %lds", code, (long)rem] forState:UIControlStateNormal];
            self.totpBtn.backgroundColor = (rem <= 5)
                ? [UIColor colorWithRed:0.85 green:0.35 blue:0.12 alpha:0.95]
                : [UIColor colorWithRed:0.16 green:0.62 blue:0.36 alpha:0.90];
            return;
        }
    }
    [self.totpBtn setTitle:@"2FA --" forState:UIControlStateNormal];
    self.totpBtn.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.18];
}

- (void)clampToContainerBounds:(CGRect)bounds animated:(BOOL)animated {
    if (bounds.size.width <= 1.0 || bounds.size.height <= 1.0) return;
    CGFloat w = MIN(bounds.size.width - 16.0, 356.0);
    self.bounds = CGRectMake(0, 0, w, kStripHeight);
    CGFloat halfW = w * 0.5;
    CGFloat halfH = kStripHeight * 0.5;
    CGPoint c = self.center;
    c.x = MAX(halfW + 8.0, MIN(c.x, bounds.size.width - halfW - 8.0));
    c.y = MAX(halfH + 44.0, MIN(c.y, bounds.size.height - halfH - 24.0));
    if (animated) {
        [UIView animateWithDuration:0.2 animations:^{ self.center = c; }];
    } else {
        self.center = c;
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *container = self.superview;
    if (!container) return;
    CGPoint delta = [pan translationInView:container];
    self.center = CGPointMake(self.center.x + delta.x, self.center.y + delta.y);
    [pan setTranslation:CGPointZero inView:container];
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [self clampToContainerBounds:container.bounds animated:YES];
    }
}

- (void)emitToast:(NSString *)msg {
    if (self.onShowToast) self.onShowToast(msg);
}

- (void)tapLogin {
    IGVaultAccount *acc = [[IGVaultStore sharedStore] pinnedAccount];
    if (!acc) { [self emitToast:@"Сначала закрепи аккаунт"]; return; }
    [self emitToast:igv_injectValue(acc.login, [NSString stringWithFormat:@"@%@", acc.login], YES, self.window)];
}

- (void)tapPass {
    IGVaultAccount *acc = [[IGVaultStore sharedStore] pinnedAccount];
    if (!acc) { [self emitToast:@"Сначала закрепи аккаунт"]; return; }
    [self emitToast:igv_injectValue(acc.password, @"пароль", YES, self.window)];
}

- (void)tapTotp {
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [store pinnedAccount];
    if (!acc || acc.totpSecret.length == 0) { [self emitToast:@"2FA не задан"]; return; }
    NSInteger rem = 30;
    NSString *code = [IGVaultTOTP generateCodeForSecret:acc.totpSecret clockOffset:store.serverClockOffset secondsRemaining:&rem];
    if (code.length == 0) { [self emitToast:@"Некорректный 2FA секрет"]; return; }
    [self emitToast:igv_injectValue(code, [NSString stringWithFormat:@"2FA %@ (%lds)", code, (long)rem], YES, self.window)];
}

- (void)tapCaption {
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [store pinnedAccount];
    IGVaultTemplate *cap = [store nextUnusedCaptionInPack:store.activeCaptionPack forAccount:acc];
    if (!cap) { [self emitToast:@"Нет описаний (добавь в боте)"]; return; }
    NSString *raw = cap.body.length > 0 ? cap.body : cap.hook;
    NSString *resolved = [IGVaultTOTP resolveSpintax:raw];
    [store markTemplateUsed:cap forAccount:acc];
    [self emitToast:igv_injectValue(resolved, [NSString stringWithFormat:@"текст (%@)", cap.pack], NO, self.window)];
}

- (void)tapSwap {
    if (self.onInvalidSwapRequested) self.onInvalidSwapRequested();
}

- (void)tapExpand {
    if (self.onExpandPanelRequested) self.onExpandPanelRequested();
}

- (void)tapClose {
    [self setActiveVisible:NO inContainerBounds:self.superview ? self.superview.bounds : CGRectZero];
    if (self.onCloseRequested) self.onCloseRequested();
}

@end

#pragma mark - IGVaultPanelView

@interface IGVaultPanelView () <UITextFieldDelegate>

@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UILabel *headerTitleLabel;
@property (nonatomic, strong) UILabel *headerStatusLabel;
@property (nonatomic, strong) UIButton *syncBtn;
@property (nonatomic, strong) UIButton *stripBtn;
@property (nonatomic, strong) UIButton *closeBtn;
@property (nonatomic, strong) UISegmentedControl *tabControl;
@property (nonatomic, strong) UIView *searchContainer;
@property (nonatomic, strong) IGVaultSearchField *searchField;
@property (nonatomic, strong) UILabel *searchCountLabel;
@property (nonatomic, strong) UIButton *searchClearBtn;
@property (nonatomic, strong) NSLayoutConstraint *searchHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *searchTopConstraint;
@property (nonatomic, strong) UIScrollView *contentScrollView;
@property (nonatomic, strong) UIStackView *contentStack;

@property (nonatomic, assign) NSInteger selectedTab;
@property (nonatomic, assign) NSInteger contentSubTab; // 0 = captions, 1 = bios
@property (nonatomic, assign) NSInteger bioFilterMode; // 0 = all, 1 = free, 2 = claimed
@property (nonatomic, copy) NSString *searchQuery;
@property (nonatomic, assign) NSInteger stagedCaptionId;
@property (nonatomic, strong, nullable) NSTimer *totpTimer;

// Live-updated TOTP views on Tab 0
@property (nonatomic, weak, nullable) UILabel *liveTotpCodeLabel;
@property (nonatomic, weak, nullable) UILabel *liveTotpTimerLabel;
@property (nonatomic, weak, nullable) UIProgressView *liveTotpProgress;

@end

@implementation IGVaultPanelView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _selectedTab = 0;
        _contentSubTab = 0;
        _bioFilterMode = 0;
        _searchQuery = @"";

        self.layer.cornerRadius = 18.0;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.48;
        self.layer.shadowRadius = 18.0;
        self.layer.shadowOffset = CGSizeMake(0, 6);

        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
        _blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
        _blurView.frame = self.bounds;
        _blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _blurView.layer.cornerRadius = 18.0;
        _blurView.layer.masksToBounds = YES;
        _blurView.layer.borderWidth = 0.8;
        _blurView.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.15].CGColor;
        [self addSubview:_blurView];

        UIView *content = _blurView.contentView;
        content.backgroundColor = [UIColor colorWithRed:0.03 green:0.04 blue:0.06 alpha:0.52];

        _headerTitleLabel = [[UILabel alloc] init];
        _headerTitleLabel.font = [UIFont boldSystemFontOfSize:15.5];
        _headerTitleLabel.textColor = [UIColor whiteColor];
        _headerTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:_headerTitleLabel];

        _headerStatusLabel = [[UILabel alloc] init];
        _headerStatusLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
        _headerStatusLabel.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.65];
        _headerStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:_headerStatusLabel];

        _syncBtn = [self makeHeaderIconButton:@"↻" tint:[UIColor colorWithRed:0.35 green:0.85 blue:1.0 alpha:1.0] action:@selector(tapSync)];
        _stripBtn = [self makeHeaderIconButton:@"⚡" tint:[UIColor colorWithRed:1.0 green:0.78 blue:0.25 alpha:1.0] action:@selector(tapQuickStrip)];
        _closeBtn = [self makeHeaderIconButton:@"✕" tint:[[UIColor whiteColor] colorWithAlphaComponent:0.85] action:@selector(tapClose)];
        [content addSubview:_syncBtn];
        [content addSubview:_stripBtn];
        [content addSubview:_closeBtn];

        _tabControl = [[UISegmentedControl alloc] initWithItems:@[@"Слот", @"Акки", @"Контент", @"Связь"]];
        _tabControl.selectedSegmentIndex = 0;
        _tabControl.translatesAutoresizingMaskIntoConstraints = NO;
        [_tabControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor],
                                              NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightMedium]}
                                   forState:UIControlStateNormal];
        [_tabControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor blackColor],
                                              NSFontAttributeName: [UIFont boldSystemFontOfSize:12]}
                                   forState:UIControlStateSelected];
        [_tabControl addTarget:self action:@selector(tabChanged:) forControlEvents:UIControlEventValueChanged];
        [content addSubview:_tabControl];

        _searchContainer = [[UIView alloc] init];
        _searchContainer.translatesAutoresizingMaskIntoConstraints = NO;
        _searchContainer.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.10];
        _searchContainer.layer.cornerRadius = 10.0;
        _searchContainer.layer.borderWidth = 0.6;
        _searchContainer.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.16].CGColor;
        _searchContainer.clipsToBounds = YES;
        _searchContainer.hidden = YES;
        [content addSubview:_searchContainer];

        _searchField = [[IGVaultSearchField alloc] init];
        _searchField.translatesAutoresizingMaskIntoConstraints = NO;
        _searchField.font = [UIFont systemFontOfSize:13.0];
        _searchField.textColor = [UIColor whiteColor];
        _searchField.tintColor = [UIColor colorWithRed:0.30 green:0.90 blue:0.54 alpha:1.0];
        _searchField.autocorrectionType = UITextAutocorrectionTypeNo;
        _searchField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _searchField.returnKeyType = UIReturnKeySearch;
        _searchField.delegate = self;
        [_searchField addTarget:self action:@selector(searchFieldDidChange:) forControlEvents:UIControlEventEditingChanged];
        [_searchContainer addSubview:_searchField];

        _searchCountLabel = [[UILabel alloc] init];
        _searchCountLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _searchCountLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightSemibold];
        _searchCountLabel.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.55];
        _searchCountLabel.textAlignment = NSTextAlignmentRight;
        [_searchCountLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_searchCountLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_searchContainer addSubview:_searchCountLabel];

        _searchClearBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        _searchClearBtn.translatesAutoresizingMaskIntoConstraints = NO;
        [_searchClearBtn setTitle:@"✕" forState:UIControlStateNormal];
        [_searchClearBtn setTitleColor:[[UIColor whiteColor] colorWithAlphaComponent:0.75] forState:UIControlStateNormal];
        _searchClearBtn.titleLabel.font = [UIFont boldSystemFontOfSize:12.5];
        _searchClearBtn.hidden = YES;
        [_searchClearBtn addTarget:self action:@selector(tapClearSearch) forControlEvents:UIControlEventTouchUpInside];
        [_searchContainer addSubview:_searchClearBtn];

        _contentScrollView = [[UIScrollView alloc] init];
        _contentScrollView.translatesAutoresizingMaskIntoConstraints = NO;
        _contentScrollView.alwaysBounceVertical = YES;
        _contentScrollView.showsVerticalScrollIndicator = YES;
        _contentScrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
        [content addSubview:_contentScrollView];

        _contentStack = [[UIStackView alloc] init];
        _contentStack.axis = UILayoutConstraintAxisVertical;
        _contentStack.spacing = 10.0;
        _contentStack.alignment = UIStackViewAlignmentFill;
        _contentStack.translatesAutoresizingMaskIntoConstraints = NO;
        [_contentScrollView addSubview:_contentStack];

        _searchTopConstraint = [_searchContainer.topAnchor constraintEqualToAnchor:_tabControl.bottomAnchor constant:0];
        _searchHeightConstraint = [_searchContainer.heightAnchor constraintEqualToConstant:0];

        [NSLayoutConstraint activateConstraints:@[
            [_headerTitleLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
            [_headerTitleLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:14],
            [_headerTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_syncBtn.leadingAnchor constant:-6],

            [_headerStatusLabel.topAnchor constraintEqualToAnchor:_headerTitleLabel.bottomAnchor constant:2],
            [_headerStatusLabel.leadingAnchor constraintEqualToAnchor:_headerTitleLabel.leadingAnchor],
            [_headerStatusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_syncBtn.leadingAnchor constant:-6],

            [_closeBtn.centerYAnchor constraintEqualToAnchor:_headerTitleLabel.bottomAnchor],
            [_closeBtn.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-10],
            [_closeBtn.widthAnchor constraintEqualToConstant:30],
            [_closeBtn.heightAnchor constraintEqualToConstant:30],

            [_stripBtn.centerYAnchor constraintEqualToAnchor:_closeBtn.centerYAnchor],
            [_stripBtn.trailingAnchor constraintEqualToAnchor:_closeBtn.leadingAnchor constant:-4],
            [_stripBtn.widthAnchor constraintEqualToConstant:30],
            [_stripBtn.heightAnchor constraintEqualToConstant:30],

            [_syncBtn.centerYAnchor constraintEqualToAnchor:_closeBtn.centerYAnchor],
            [_syncBtn.trailingAnchor constraintEqualToAnchor:_stripBtn.leadingAnchor constant:-4],
            [_syncBtn.widthAnchor constraintEqualToConstant:30],
            [_syncBtn.heightAnchor constraintEqualToConstant:30],

            [_tabControl.topAnchor constraintEqualToAnchor:_headerStatusLabel.bottomAnchor constant:10],
            [_tabControl.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12],
            [_tabControl.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12],
            [_tabControl.heightAnchor constraintEqualToConstant:30],

            _searchTopConstraint,
            [_searchContainer.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12],
            [_searchContainer.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12],
            _searchHeightConstraint,

            [_searchField.leadingAnchor constraintEqualToAnchor:_searchContainer.leadingAnchor constant:10],
            [_searchField.topAnchor constraintEqualToAnchor:_searchContainer.topAnchor],
            [_searchField.bottomAnchor constraintEqualToAnchor:_searchContainer.bottomAnchor],
            [_searchField.trailingAnchor constraintEqualToAnchor:_searchCountLabel.leadingAnchor constant:-6],

            [_searchCountLabel.centerYAnchor constraintEqualToAnchor:_searchContainer.centerYAnchor],
            [_searchCountLabel.trailingAnchor constraintEqualToAnchor:_searchClearBtn.leadingAnchor constant:-4],

            [_searchClearBtn.centerYAnchor constraintEqualToAnchor:_searchContainer.centerYAnchor],
            [_searchClearBtn.trailingAnchor constraintEqualToAnchor:_searchContainer.trailingAnchor constant:-4],
            [_searchClearBtn.widthAnchor constraintEqualToConstant:26],
            [_searchClearBtn.heightAnchor constraintEqualToConstant:26],

            [_contentScrollView.topAnchor constraintEqualToAnchor:_searchContainer.bottomAnchor constant:8],
            [_contentScrollView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
            [_contentScrollView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
            [_contentScrollView.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-10],

            [_contentStack.topAnchor constraintEqualToAnchor:_contentScrollView.topAnchor constant:4],
            [_contentStack.leadingAnchor constraintEqualToAnchor:_contentScrollView.leadingAnchor constant:12],
            [_contentStack.trailingAnchor constraintEqualToAnchor:_contentScrollView.trailingAnchor constant:-12],
            [_contentStack.bottomAnchor constraintEqualToAnchor:_contentScrollView.bottomAnchor constant:-14],
            [_contentStack.widthAnchor constraintEqualToAnchor:_contentScrollView.widthAnchor constant:-24],
        ]];
    }
    return self;
}

- (void)dealloc {
    [self.totpTimer invalidate];
}

- (UIButton *)makeHeaderIconButton:(NSString *)title tint:(UIColor *)tint action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:tint forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)layoutForContainerSize:(CGSize)size {
    if (size.width <= 1.0 || size.height <= 1.0) return;
    BOOL isLandscape = size.width > size.height;
    CGFloat w = isLandscape ? MIN(size.width - 100.0, 460.0) : MIN(size.width - 30.0, 366.0);
    CGFloat h = isLandscape ? MIN(size.height - 40.0, 340.0) : MIN(size.height - 116.0, 560.0);
    self.frame = CGRectMake((size.width - w) * 0.5, (size.height - h) * 0.5, w, h);
}

- (void)setPanelVisible:(BOOL)visible {
    if (!visible) {
        [self dismissSearchKeyboard];
    }
    self.hidden = !visible;
    [self.totpTimer invalidate];
    self.totpTimer = nil;

    if (visible) {
        [self reloadAllData];
        IGVaultStore *store = [IGVaultStore sharedStore];
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if (store.isConfigured && !store.isSyncing && (now - store.lastSyncTimestamp) > 15.0) {
            [store syncWithCompletion:nil];
        }
        __weak typeof(self) weakSelf = self;
        self.totpTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
            (void)t;
            [weakSelf refreshLiveTotpOnly];
        }];
    }
}

#pragma mark - Search Bar Lifecycle & Helpers

- (void)dismissSearchKeyboard {
    if ([self.searchField isFirstResponder]) {
        [self.searchField resignFirstResponder];
    }
    if (self.window && self.window.isKeyWindow) {
        [self restoreHostKeyWindow];
    }
}

- (void)updateSearchBarForCurrentTab {
    BOOL showSearch = (self.selectedTab == 1 || self.selectedTab == 2);
    self.searchContainer.hidden = !showSearch;
    self.searchHeightConstraint.constant = showSearch ? 36.0 : 0.0;
    self.searchTopConstraint.constant = showSearch ? 8.0 : 0.0;

    if (showSearch) {
        NSString *ph = @"Поиск...";
        if (self.selectedTab == 1) {
            ph = @"Поиск акка (@ник, статус, заметка)...";
        } else if (self.contentSubTab == 0) {
            ph = @"Поиск описания, хука, пака, тега...";
        } else {
            ph = @"Поиск Bio (имя, @ник, текст, ссылка)...";
        }
        self.searchField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:ph
                                                                                 attributes:@{
            NSForegroundColorAttributeName: [[UIColor whiteColor] colorWithAlphaComponent:0.42],
            NSFontAttributeName: [UIFont systemFontOfSize:12.5],
        }];
        self.searchClearBtn.hidden = (self.searchQuery.length == 0);
    } else {
        [self dismissSearchKeyboard];
        self.searchCountLabel.text = @"";
        self.searchClearBtn.hidden = YES;
    }
}

- (void)searchFieldDidChange:(UITextField *)tf {
    self.searchQuery = tf.text ?: @"";
    self.searchClearBtn.hidden = (self.searchQuery.length == 0);
    [self rebuildContentStackOnly];
}

- (void)tapClearSearch {
    self.searchQuery = @"";
    self.searchField.text = @"";
    self.searchClearBtn.hidden = YES;
    [self dismissSearchKeyboard];
    [self rebuildContentStackOnly];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    (void)textField;
    [self restoreHostKeyWindow];
}

#pragma mark - Stable ID Lookups

- (nullable IGVaultAccount *)accountById:(NSInteger)accountId {
    if (accountId <= 0) return nil;
    for (IGVaultAccount *a in [IGVaultStore sharedStore].accounts) {
        if (a.accountId == accountId) return a;
    }
    return nil;
}

- (nullable IGVaultTemplate *)captionById:(NSInteger)templateId {
    if (templateId <= 0) return nil;
    for (IGVaultTemplate *t in [IGVaultStore sharedStore].captions) {
        if (t.templateId == templateId) return t;
    }
    return nil;
}

- (nullable IGVaultTemplate *)bioById:(NSInteger)templateId {
    if (templateId <= 0) return nil;
    for (IGVaultTemplate *t in [IGVaultStore sharedStore].bios) {
        if (t.templateId == templateId) return t;
    }
    return nil;
}

#pragma mark - Header & Actions

- (void)tapClose {
    [self dismissSearchKeyboard];
    if (self.onCloseRequested) self.onCloseRequested();
}

- (void)tapQuickStrip {
    [self dismissSearchKeyboard];
    if (self.onQuickStripRequested) self.onQuickStripRequested();
}

- (void)tapSync {
    [self dismissSearchKeyboard];
    __weak typeof(self) weakSelf = self;
    [[IGVaultStore sharedStore] syncWithCompletion:^(BOOL ok, NSString *msg) {
        [weakSelf reloadAllData];
        if (msg.length > 0) [weakSelf emitToast:msg];
        (void)ok;
    }];
}

- (void)tabChanged:(UISegmentedControl *)seg {
    self.selectedTab = seg.selectedSegmentIndex;
    self.searchQuery = @"";
    self.searchField.text = @"";
    [self dismissSearchKeyboard];
    [self reloadAllData];
}

- (void)emitToast:(NSString *)msg {
    if (self.onShowToast) self.onShowToast(msg);
}

#pragma mark - UI Helpers

- (UIView *)makeCard {
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.08];
    card.layer.cornerRadius = 12.0;
    return card;
}

- (UIStackView *)installStackInCard:(UIView *)card {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:11],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:11],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-11],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-11],
    ]];
    return stack;
}

- (UIButton *)makeButton:(NSString *)title bg:(UIColor *)bg target:(id)target action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    btn.titleLabel.adjustsFontSizeToFitWidth = YES;
    btn.titleLabel.minimumScaleFactor = 0.78;
    btn.backgroundColor = bg;
    btn.layer.cornerRadius = 9.0;
    btn.contentEdgeInsets = UIEdgeInsetsMake(8, 10, 8, 10);
    [btn addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UILabel *)makeCaption:(NSString *)text {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    l.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.65];
    l.numberOfLines = 0;
    return l;
}

- (void)presentAlert:(UIAlertController *)alert {
    if (!self.presenterViewController) return;
    if (self.presenterViewController.presentedViewController) {
        return;
    }
    if ([self.searchField isFirstResponder]) {
        [self.searchField resignFirstResponder];
    }
    // Only take key window when alert actually contains text fields needing keyboard input;
    // pure ActionSheets leave Instagram's active text input & keyboard untouched.
    if (alert.textFields.count > 0) {
        [self.window makeKeyWindow];
    }
    if (alert.popoverPresentationController) {
        UIView *src = (!self.hidden && self.window) ? self : self.presenterViewController.view;
        alert.popoverPresentationController.sourceView = src;
        alert.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(src.bounds), CGRectGetMidY(src.bounds), 1, 1);
        alert.popoverPresentationController.permittedArrowDirections = 0;
    }
    [self.presenterViewController presentViewController:alert animated:YES completion:nil];
}

- (void)restoreHostKeyWindow {
    UIWindow *overlayWin = self.window;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w != overlayWin && !w.hidden) {
                [w makeKeyWindow];
                return;
            }
        }
    }
}

#pragma mark - Rebuild Content

- (void)reloadAllData {
    IGVaultStore *store = [IGVaultStore sharedStore];

    NSString *grpTitle = store.isConfigured ? (store.selectedGroupName.length > 0 ? store.selectedGroupName : @"Все группы") : @"Не подключен";
#ifdef IGFARM_SAFE_MODE
    self.headerTitleLabel.text = [NSString stringWithFormat:@"IGVault Safe - %@", grpTitle];
#else
    self.headerTitleLabel.text = [NSString stringWithFormat:@"IGVault - %@", grpTitle];
#endif

    if (!store.isConfigured) {
        self.headerStatusLabel.text = @"Подключи токен IGF1:... из Telegram бота";
        self.headerStatusLabel.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.55];
    } else if (store.isSyncing) {
        self.headerStatusLabel.text = @"Синхронизация с VPS...";
        self.headerStatusLabel.textColor = [UIColor colorWithRed:0.35 green:0.85 blue:1.0 alpha:1.0];
    } else if (store.lastSyncError.length > 0) {
        self.headerStatusLabel.text = [NSString stringWithFormat:@"Оффлайн кэш (%@)", store.lastSyncError];
        self.headerStatusLabel.textColor = [UIColor colorWithRed:1.0 green:0.70 blue:0.25 alpha:1.0];
    } else if (store.lastSyncTimestamp > 0) {
        NSInteger ageSec = MAX(0, (NSInteger)([[NSDate date] timeIntervalSince1970] - store.lastSyncTimestamp));
        NSString *ageStr = ageSec < 60 ? @"только что" : (ageSec < 3600 ? [NSString stringWithFormat:@"%ldм назад", (long)(ageSec / 60)] : [NSString stringWithFormat:@"%ldч назад", (long)(ageSec / 3600)]);
        self.headerStatusLabel.text = [NSString stringWithFormat:@"Online | акк: %lu | опис: %lu | %@",
                                       (unsigned long)store.accounts.count,
                                       (unsigned long)store.captions.count,
                                       ageStr];
        self.headerStatusLabel.textColor = [UIColor colorWithRed:0.30 green:0.88 blue:0.52 alpha:1.0];
    } else {
        self.headerStatusLabel.text = @"Готов к синхронизации (нажми ↻)";
        self.headerStatusLabel.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.65];
    }

    [self updateSearchBarForCurrentTab];
    [self rebuildContentStackOnly];
}

- (void)rebuildContentStackOnly {
    self.liveTotpCodeLabel = nil;
    self.liveTotpTimerLabel = nil;
    self.liveTotpProgress = nil;

    for (UIView *sub in [self.contentStack.arrangedSubviews copy]) {
        [self.contentStack removeArrangedSubview:sub];
        [sub removeFromSuperview];
    }

    if (self.selectedTab == 0) {
        [self buildSlotTab];
    } else if (self.selectedTab == 1) {
        [self buildAccountsTab];
    } else if (self.selectedTab == 2) {
        [self buildContentTab];
    } else {
        [self buildConnectionTab];
    }

    [self refreshLiveTotpOnly];
}

- (void)refreshLiveTotpOnly {
    if (!self.liveTotpCodeLabel) return;
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [store pinnedAccount];
    if (!acc || acc.totpSecret.length == 0) return;

    NSInteger rem = 30;
    NSString *code = [IGVaultTOTP generateCodeForSecret:acc.totpSecret
                                            clockOffset:store.serverClockOffset
                                       secondsRemaining:&rem];
    if (code.length == 6) {
        self.liveTotpCodeLabel.text = [IGVaultTOTP formatCodeWithSpace:code];
        self.liveTotpTimerLabel.text = [NSString stringWithFormat:@"%ld сек", (long)rem];
        UIColor *accent = (rem <= 5)
            ? [UIColor colorWithRed:1.0 green:0.45 blue:0.25 alpha:1.0]
            : [UIColor colorWithRed:0.30 green:0.90 blue:0.54 alpha:1.0];
        self.liveTotpCodeLabel.textColor = accent;
        self.liveTotpTimerLabel.textColor = accent;
        self.liveTotpProgress.progressTintColor = accent;
        [self.liveTotpProgress setProgress:((float)rem / 30.0f) animated:NO];
    } else {
        self.liveTotpCodeLabel.text = @"Неверный 2FA";
        self.liveTotpTimerLabel.text = @"--";
    }
}

#pragma mark - Tab 0: Pinned Slot

- (void)buildSlotTab {
    IGVaultStore *store = [IGVaultStore sharedStore];

    if (!store.isConfigured) {
        UIView *card = [self makeCard];
        UIStackView *st = [self installStackInCard:card];

        UILabel *t = [[UILabel alloc] init];
        t.text = @"Быстрое подключение к acc-vault-bot";
        t.font = [UIFont boldSystemFontOfSize:14.5];
        t.textColor = [UIColor whiteColor];
        t.numberOfLines = 0;
        [st addArrangedSubview:t];

        UILabel *desc = [self makeCaption:@"1. В Telegram-боте открой «Подключить iPhone» и выбери группу этой трубки (например iPhone 1).\n2. Нажми на токен IGF1:... чтобы скопировать.\n3. Нажми кнопку ниже."];
        [st addArrangedSubview:desc];

        UIButton *pasteBtn = [self makeButton:@"Подключить из буфера (IGF1:...)"
                                           bg:[UIColor colorWithRed:0.16 green:0.68 blue:0.36 alpha:0.95]
                                       target:self action:@selector(tapConnectFromClipboard)];
        [st addArrangedSubview:pasteBtn];

        UIButton *manualBtn = [self makeButton:@"Ввести URL и ключ вручную"
                                            bg:[[UIColor whiteColor] colorWithAlphaComponent:0.14]
                                        target:self action:@selector(tapManualConfigure)];
        [st addArrangedSubview:manualBtn];

        [self.contentStack addArrangedSubview:card];
        return;
    }

    IGVaultAccount *acc = [store pinnedAccount];
    if (!acc) {
        UIView *card = [self makeCard];
        UIStackView *st = [self installStackInCard:card];

        UILabel *t = [[UILabel alloc] init];
        t.text = @"Аккаунт не закреплен за этим клоном";
        t.font = [UIFont boldSystemFontOfSize:14];
        t.textColor = [UIColor whiteColor];
        [st addArrangedSubview:t];

        UILabel *sub = [self makeCaption:@"Выбери свободный слот ниже - он привяжется к этому клону, и логин/пароль/2FA/описания будут всегда под рукой в 1 тап."];
        [st addArrangedSubview:sub];

        NSString *myClone = [IGIsolator installId];
        NSInteger shown = 0;
        for (NSUInteger i = 0; i < store.accounts.count; i++) {
            IGVaultAccount *cand = store.accounts[i];
            if ([cand.status isEqualToString:@"dead"]) continue;
            BOOL busyOther = (cand.cloneId.length > 0 && ![cand.cloneId isEqualToString:myClone]);
            NSString *prefix = busyOther ? @"[занят] " : @"";
            NSString *title = [NSString stringWithFormat:@"%@@%@ (%@)", prefix, cand.login, [IGVaultStore statusDisplayLabel:cand.status]];
            UIColor *bg = busyOther
                ? [[UIColor whiteColor] colorWithAlphaComponent:0.10]
                : [UIColor colorWithRed:0.0 green:0.52 blue:0.84 alpha:0.85];
            UIButton *b = [self makeButton:title bg:bg target:self action:@selector(tapPinAccountFromList:)];
            b.tag = cand.accountId;
            [st addArrangedSubview:b];
            shown++;
            if (shown >= 6) break;
        }

        if (store.accounts.count == 0) {
            UIButton *syncB = [self makeButton:@"Синхронизировать с VPS ↻"
                                            bg:[UIColor colorWithRed:0.0 green:0.52 blue:0.84 alpha:0.9]
                                        target:self action:@selector(tapSync)];
            [st addArrangedSubview:syncB];
        } else {
            UIButton *allBtn = [self makeButton:@"Открыть все аккаунты группы"
                                             bg:[[UIColor whiteColor] colorWithAlphaComponent:0.14]
                                         target:self action:@selector(tapGoAccountsTab)];
            [st addArrangedSubview:allBtn];
        }

        [self.contentStack addArrangedSubview:card];
        return;
    }

    // 1. Account Hero Card
    UIView *hero = [self makeCard];
    hero.layer.borderWidth = 1.0;
    hero.layer.borderColor = [UIColor colorWithRed:0.22 green:0.78 blue:0.46 alpha:0.55].CGColor;
    UIStackView *hStack = [self installStackInCard:hero];
    hStack.spacing = 6.0;

    UIStackView *topRow = [[UIStackView alloc] init];
    topRow.axis = UILayoutConstraintAxisHorizontal;
    topRow.alignment = UIStackViewAlignmentCenter;
    topRow.spacing = 6.0;

    UILabel *loginLbl = [[UILabel alloc] init];
    loginLbl.text = [NSString stringWithFormat:@"@%@", acc.login];
    loginLbl.font = [UIFont boldSystemFontOfSize:16];
    loginLbl.textColor = [UIColor whiteColor];
    loginLbl.adjustsFontSizeToFitWidth = YES;
    loginLbl.minimumScaleFactor = 0.75;
    [loginLbl setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    UILabel *stBadge = [[UILabel alloc] init];
    stBadge.text = [NSString stringWithFormat:@" %@ ", [[IGVaultStore statusDisplayLabel:acc.status] uppercaseString]];
    stBadge.font = [UIFont boldSystemFontOfSize:10.5];
    stBadge.textColor = [UIColor whiteColor];
    stBadge.layer.cornerRadius = 6.0;
    stBadge.layer.masksToBounds = YES;
    if ([acc.status isEqualToString:@"dead"]) {
        stBadge.backgroundColor = [UIColor colorWithRed:0.85 green:0.22 blue:0.22 alpha:0.9];
    } else if ([acc.status isEqualToString:@"active"]) {
        stBadge.backgroundColor = [UIColor colorWithRed:0.16 green:0.65 blue:0.36 alpha:0.9];
    } else {
        stBadge.backgroundColor = [UIColor colorWithRed:0.0 green:0.52 blue:0.84 alpha:0.85];
    }
    [topRow addArrangedSubview:loginLbl];
    [topRow addArrangedSubview:stBadge];
    [hStack addArrangedSubview:topRow];

    NSMutableArray<NSString *> *metaParts = [NSMutableArray array];
    if (acc.groupName.length > 0) [metaParts addObject:acc.groupName];
    if (acc.verdict.length > 0 && ![acc.verdict isEqualToString:@"new"]) {
        [metaParts addObject:[acc.verdict uppercaseString]];
    }
    if (acc.avgViews > 0) {
        [metaParts addObject:[NSString stringWithFormat:@"ср. %@", [IGVaultStore compactNumber:acc.avgViews]]];
    }
    if (acc.followers > 0) {
        [metaParts addObject:[NSString stringWithFormat:@"подп. %@", [IGVaultStore compactNumber:acc.followers]]];
    }
    if (metaParts.count > 0) {
        UILabel *metaLbl = [self makeCaption:[metaParts componentsJoinedByString:@" | "]];
        [hStack addArrangedSubview:metaLbl];
    }

    UIButton *noteBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    noteBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    noteBtn.titleLabel.font = [UIFont systemFontOfSize:12];
    noteBtn.titleLabel.numberOfLines = 2;
    NSString *noteTitle = acc.note.length > 0
        ? [NSString stringWithFormat:@"Заметка: %@", acc.note]
        : @"+ Добавить заметку к аккаунту";
    [noteBtn setTitle:noteTitle forState:UIControlStateNormal];
    [noteBtn setTitleColor:[[UIColor whiteColor] colorWithAlphaComponent:acc.note.length > 0 ? 0.85 : 0.45] forState:UIControlStateNormal];
    [noteBtn addTarget:self action:@selector(tapEditPinnedNote) forControlEvents:UIControlEventTouchUpInside];
    [hStack addArrangedSubview:noteBtn];

    [self.contentStack addArrangedSubview:hero];

    // 2. Live 2FA Card (tappable to insert/copy)
    UIView *totpCard = [self makeCard];
    UIStackView *tStack = [self installStackInCard:totpCard];
    tStack.spacing = 6.0;

    if (acc.totpSecret.length > 0) {
        UIStackView *tRow = [[UIStackView alloc] init];
        tRow.axis = UILayoutConstraintAxisHorizontal;
        tRow.alignment = UIStackViewAlignmentCenter;

        UILabel *codeLbl = [[UILabel alloc] init];
        codeLbl.font = [UIFont monospacedDigitSystemFontOfSize:24 weight:UIFontWeightBold];
        codeLbl.textColor = [UIColor colorWithRed:0.30 green:0.90 blue:0.54 alpha:1.0];
        codeLbl.text = @"--- ---";
        self.liveTotpCodeLabel = codeLbl;

        UILabel *remLbl = [[UILabel alloc] init];
        remLbl.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightSemibold];
        remLbl.textColor = [UIColor colorWithRed:0.30 green:0.90 blue:0.54 alpha:1.0];
        remLbl.text = @"30 сек";
        remLbl.textAlignment = NSTextAlignmentRight;
        self.liveTotpTimerLabel = remLbl;

        [tRow addArrangedSubview:codeLbl];
        [tRow addArrangedSubview:remLbl];
        [tStack addArrangedSubview:tRow];

        UIProgressView *prog = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        prog.trackTintColor = [[UIColor whiteColor] colorWithAlphaComponent:0.14];
        prog.progressTintColor = [UIColor colorWithRed:0.30 green:0.90 blue:0.54 alpha:1.0];
        prog.progress = 1.0f;
        self.liveTotpProgress = prog;
        [tStack addArrangedSubview:prog];

#ifdef IGFARM_SAFE_MODE
        UILabel *hint = [self makeCaption:@"Тап по карточке 2FA копирует код в буфер (без авто-вставки)"];
#else
        UILabel *hint = [self makeCaption:igv_isCopyOnlyMode()
                         ? @"Тап по карточке 2FA копирует код в буфер (режим «Только буфер»)"
                         : @"Тап по карточке 2FA вставляет код в активное поле (или копирует)"];
#endif
        [tStack addArrangedSubview:hint];

        UITapGestureRecognizer *tapTotp = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapSlotTotp)];
        [totpCard addGestureRecognizer:tapTotp];
    } else {
        UILabel *no2fa = [self makeCaption:@"2FA секрет для этого аккаунта не задан."];
        [tStack addArrangedSubview:no2fa];
    }
    [self.contentStack addArrangedSubview:totpCard];

    // 3. 2x2 Quick Actions Grid
    UIStackView *row1 = [[UIStackView alloc] init];
    row1.axis = UILayoutConstraintAxisHorizontal;
    row1.spacing = 8.0;
    row1.distribution = UIStackViewDistributionFillEqually;
    [row1 addArrangedSubview:[self makeButton:@"Логин" bg:[UIColor colorWithRed:0.0 green:0.52 blue:0.84 alpha:0.92] target:self action:@selector(tapSlotLogin)]];
    [row1 addArrangedSubview:[self makeButton:@"Пароль" bg:[UIColor colorWithRed:0.28 green:0.34 blue:0.46 alpha:0.92] target:self action:@selector(tapSlotPassword)]];
    [self.contentStack addArrangedSubview:row1];

    UIStackView *row2 = [[UIStackView alloc] init];
    row2.axis = UILayoutConstraintAxisHorizontal;
    row2.spacing = 8.0;
    row2.distribution = UIStackViewDistributionFillEqually;
    [row2 addArrangedSubview:[self makeButton:@"2FA Код" bg:[UIColor colorWithRed:0.16 green:0.65 blue:0.36 alpha:0.92] target:self action:@selector(tapSlotTotp)]];
    [row2 addArrangedSubview:[self makeButton:@"⚡ Шторка входа" bg:[UIColor colorWithRed:0.68 green:0.42 blue:0.08 alpha:0.92] target:self action:@selector(tapQuickStrip)]];
    [self.contentStack addArrangedSubview:row2];

    // 4. Staged Reels Card (paired Hook for Edits + Caption with tags)
    NSArray<IGVaultTemplate *> *packCaps = [store captionsForPack:store.activeCaptionPack];
    NSInteger unusedCnt = 0;
    for (IGVaultTemplate *c in packCaps) {
        if (![acc.usedTemplateIds containsObject:@(c.templateId)]) unusedCnt++;
    }
    NSString *packTitle = store.activeCaptionPack.length > 0 ? store.activeCaptionPack : @"Все";
    IGVaultTemplate *staged = [self resolveStagedCaptionForAccount:acc];

    UIView *reelCard = [self makeCard];
    UIStackView *rStack = [self installStackInCard:reelCard];
    rStack.spacing = 6.0;

    UILabel *rHeader = [self makeCaption:packCaps.count > 0
        ? [NSString stringWithFormat:@"Следующий Reels (%@: %ld/%lu ост.)", packTitle, (long)unusedCnt, (unsigned long)packCaps.count]
        : @"Описания Reels (добавь в боте или во вкладке Контент)"];
    [rStack addArrangedSubview:rHeader];

    if (staged) {
        if (staged.hook.length > 0) {
            UILabel *hkLbl = [[UILabel alloc] init];
            hkLbl.text = [NSString stringWithFormat:@"Хук (Edits): %@", staged.hook];
            hkLbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
            hkLbl.textColor = [UIColor colorWithRed:1.0 green:0.78 blue:0.32 alpha:0.96];
            hkLbl.numberOfLines = 2;
            [rStack addArrangedSubview:hkLbl];
        }
        if (staged.body.length > 0) {
            UILabel *bdLbl = [[UILabel alloc] init];
            bdLbl.text = staged.body;
            bdLbl.font = [UIFont systemFontOfSize:12];
            bdLbl.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.88];
            bdLbl.numberOfLines = 2;
            [rStack addArrangedSubview:bdLbl];
        }

        UIStackView *rBtns = [[UIStackView alloc] init];
        rBtns.axis = UILayoutConstraintAxisHorizontal;
        rBtns.spacing = 6.0;
        if (staged.hook.length > 0) {
            UIButton *hkBtn = [self makeButton:@"Хук (Edits)" bg:[UIColor colorWithRed:0.78 green:0.46 blue:0.08 alpha:0.92] target:self action:@selector(tapSlotStagedHook)];
            [rBtns addArrangedSubview:hkBtn];
        }
        if (staged.body.length > 0) {
            UIButton *cpBtn = [self makeButton:@"Подпись" bg:[UIColor colorWithRed:0.48 green:0.26 blue:0.78 alpha:0.92] target:self action:@selector(tapSlotStagedBody)];
            [rBtns addArrangedSubview:cpBtn];
        }
        UIButton *rollBtn = [self makeButton:@"↻" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapSlotRollNextCaption)];
        [rollBtn.widthAnchor constraintEqualToConstant:38].active = YES;
        [rBtns addArrangedSubview:rollBtn];
        [rStack addArrangedSubview:rBtns];
    }
    [self.contentStack addArrangedSubview:reelCard];

    // 5. Smart Bio / Profile Setup Card (claims unclaimed persona & syncs @username rename!)
    IGVaultTemplate *smartBio = [store bioForAccount:acc];
    if (smartBio && smartBio.templateId > 0) {
        NSInteger bioTid = smartBio.templateId;
        BOOL bioMine = (smartBio.claimedAccountId == acc.accountId);
        BOOL bioBusyOther = (smartBio.claimedAccountId > 0 && !bioMine);

        UIView *bioCard = [self makeCard];
        if (bioMine) {
            bioCard.layer.borderWidth = 1.0;
            bioCard.layer.borderColor = [UIColor colorWithRed:0.22 green:0.78 blue:0.46 alpha:0.5].CGColor;
        }
        UIStackView *bStack = [self installStackInCard:bioCard];
        bStack.spacing = 6.0;

        NSString *unamePart = smartBio.username.length > 0 ? [NSString stringWithFormat:@" (@%@)", smartBio.username] : @"";
        NSString *statusPart = bioMine ? @" [★ этот акк]" : (bioBusyOther ? [NSString stringWithFormat:@" [занят @%@]", smartBio.claimedByLogin] : @" [свободен]");
        UILabel *bCap = [self makeCaption:[NSString stringWithFormat:@"Профиль: %@%@%@",
                                           smartBio.title.length > 0 ? smartBio.title : @"Bio",
                                           unamePart,
                                           statusPart]];
        [bStack addArrangedSubview:bCap];

        UIStackView *bRow1 = [[UIStackView alloc] init];
        bRow1.axis = UILayoutConstraintAxisHorizontal;
        bRow1.spacing = 5.0;
        bRow1.distribution = UIStackViewDistributionFillEqually;
        if (smartBio.title.length > 0) {
            UIButton *bName = [self makeButton:@"Имя" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapBioCopyName:)];
            bName.tag = bioTid;
            [bRow1 addArrangedSubview:bName];
        }
        if (smartBio.username.length > 0) {
            UIButton *bUser = [self makeButton:@"@Ник" bg:[UIColor colorWithRed:0.0 green:0.52 blue:0.84 alpha:0.85] target:self action:@selector(tapBioCopyUsername:)];
            bUser.tag = bioTid;
            [bRow1 addArrangedSubview:bUser];
        }
        UIButton *bBody = [self makeButton:@"Био" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapBioCopyBody:)];
        bBody.tag = bioTid;
        [bRow1 addArrangedSubview:bBody];
        [bStack addArrangedSubview:bRow1];

        if (smartBio.linkUrl.length > 0 || smartBio.linkTitle.length > 0) {
            UIStackView *bRow2 = [[UIStackView alloc] init];
            bRow2.axis = UILayoutConstraintAxisHorizontal;
            bRow2.spacing = 5.0;
            bRow2.distribution = UIStackViewDistributionFillEqually;
            if (smartBio.linkUrl.length > 0) {
                UIButton *bLink = [self makeButton:@"Ссылка" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapBioCopyLink:)];
                bLink.tag = bioTid;
                [bRow2 addArrangedSubview:bLink];
            }
            if (smartBio.linkTitle.length > 0) {
                UIButton *bLT = [self makeButton:@"Заг. ссылки" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapBioCopyLinkTitle:)];
                bLT.tag = bioTid;
                [bRow2 addArrangedSubview:bLT];
            }
            [bStack addArrangedSubview:bRow2];
        }

        if (smartBio.username.length > 0 && ![[acc.login lowercaseString] isEqualToString:[smartBio.username lowercaseString]]) {
            UIButton *renBtn = [self makeButton:[NSString stringWithFormat:@"Сменил ник -> @%@ в боте", smartBio.username]
                                             bg:[UIColor colorWithRed:0.16 green:0.65 blue:0.36 alpha:0.9]
                                         target:self action:@selector(tapBioApplyRename:)];
            renBtn.tag = bioTid;
            [bStack addArrangedSubview:renBtn];
        }

        [self.contentStack addArrangedSubview:bioCard];
    }

    // 6. Status & Slot Swap Controls
    UIView *ctrlCard = [self makeCard];
    UIStackView *cStack = [self installStackInCard:ctrlCard];
    cStack.spacing = 6.0;

    [cStack addArrangedSubview:[self makeCaption:@"Статус и замена невалида (мгновенная синхр. с VPS):"]];

    UIStackView *stRow = [[UIStackView alloc] init];
    stRow.axis = UILayoutConstraintAxisHorizontal;
    stRow.spacing = 8.0;
    stRow.distribution = UIStackViewDistributionFillEqually;
    NSString *stTitle = [NSString stringWithFormat:@"Статус: %@ ▾", [IGVaultStore statusDisplayLabel:acc.status]];
    [stRow addArrangedSubview:[self makeButton:stTitle bg:[[UIColor whiteColor] colorWithAlphaComponent:0.16] target:self action:@selector(tapSlotStatusPicker)]];
    [stRow addArrangedSubview:[self makeButton:@"Невалид -> Замена ↻" bg:[UIColor colorWithRed:0.84 green:0.32 blue:0.14 alpha:0.92] target:self action:@selector(tapSlotSwap)]];
    [cStack addArrangedSubview:stRow];

    [self.contentStack addArrangedSubview:ctrlCard];
}

#pragma mark - Tab 1: Device Accounts List

- (void)buildAccountsTab {
    IGVaultStore *store = [IGVaultStore sharedStore];

    UIStackView *bar = [[UIStackView alloc] init];
    bar.axis = UILayoutConstraintAxisHorizontal;
    bar.spacing = 8.0;

    NSString *grpTitle = [NSString stringWithFormat:@"Группа: %@ ▾", store.selectedGroupName.length > 0 ? store.selectedGroupName : @"Все группы"];
    UIButton *grpBtn = [self makeButton:grpTitle bg:[[UIColor whiteColor] colorWithAlphaComponent:0.16] target:self action:@selector(tapPickGroup)];
    [grpBtn setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIButton *refBtn = [self makeButton:@"↻" bg:[UIColor colorWithRed:0.0 green:0.52 blue:0.84 alpha:0.85] target:self action:@selector(tapSync)];
    [refBtn.widthAnchor constraintEqualToConstant:44].active = YES;
    [bar addArrangedSubview:grpBtn];
    [bar addArrangedSubview:refBtn];
    [self.contentStack addArrangedSubview:bar];

    if (store.accounts.count == 0) {
        self.searchCountLabel.text = @"0";
        [self.contentStack addArrangedSubview:[self makeCaption:@"В этой группе аккаунтов нет. Нажми ↻ или выбери другую группу."]];
        return;
    }

    NSMutableArray<IGVaultAccount *> *filtered = [NSMutableArray array];
    for (IGVaultAccount *acc in store.accounts) {
        if (igv_matchesQuery(self.searchQuery, @[
            acc.login ?: @"",
            acc.status ?: @"",
            [IGVaultStore statusDisplayLabel:acc.status] ?: @"",
            acc.note ?: @"",
            acc.verdict ?: @"",
            acc.groupName ?: @"",
            acc.cloneLabel ?: @"",
        ])) {
            [filtered addObject:acc];
        }
    }
    self.searchCountLabel.text = self.searchQuery.length > 0
        ? [NSString stringWithFormat:@"%lu/%lu", (unsigned long)filtered.count, (unsigned long)store.accounts.count]
        : [NSString stringWithFormat:@"%lu", (unsigned long)store.accounts.count];

    if (filtered.count == 0) {
        [self.contentStack addArrangedSubview:[self makeCaption:[NSString stringWithFormat:@"По запросу «%@» аккаунты не найдены.", self.searchQuery]]];
        return;
    }

    NSString *myClone = [IGIsolator installId];
    IGVaultAccount *pinned = [store pinnedAccount];

    for (IGVaultAccount *acc in filtered) {
        BOOL isMine = (pinned && pinned.accountId == acc.accountId) || (acc.cloneId.length > 0 && [acc.cloneId isEqualToString:myClone]);
        BOOL isOtherClone = (!isMine && acc.cloneId.length > 0);

        UIView *card = [self makeCard];
        if (isMine) {
            card.layer.borderWidth = 1.2;
            card.layer.borderColor = [UIColor colorWithRed:0.22 green:0.82 blue:0.48 alpha:0.85].CGColor;
        } else if (isOtherClone) {
            card.layer.borderWidth = 1.0;
            card.layer.borderColor = [UIColor colorWithRed:1.0 green:0.65 blue:0.15 alpha:0.55].CGColor;
        }

        UIStackView *aStack = [self installStackInCard:card];
        aStack.spacing = 6.0;

        NSString *tagStr = isMine ? @"★ ЭТОТ КЛОН" : (isOtherClone ? @"● другой клон" : [IGVaultStore statusDisplayLabel:acc.status]);
        UILabel *hdr = [[UILabel alloc] init];
        hdr.text = [NSString stringWithFormat:@"@%@  [%@]", acc.login, tagStr];
        hdr.font = [UIFont boldSystemFontOfSize:13.5];
        hdr.textColor = isMine
            ? [UIColor colorWithRed:0.32 green:0.92 blue:0.56 alpha:1.0]
            : ([acc.status isEqualToString:@"dead"]
               ? [UIColor colorWithRed:1.0 green:0.45 blue:0.45 alpha:0.9]
               : [UIColor whiteColor]);
        hdr.numberOfLines = 1;
        hdr.adjustsFontSizeToFitWidth = YES;
        hdr.minimumScaleFactor = 0.78;
        [aStack addArrangedSubview:hdr];

        NSMutableArray<NSString *> *subBits = [NSMutableArray array];
        if (acc.verdict.length > 0 && ![acc.verdict isEqualToString:@"new"]) [subBits addObject:[acc.verdict uppercaseString]];
        if (acc.avgViews > 0) [subBits addObject:[NSString stringWithFormat:@"ср. %@", [IGVaultStore compactNumber:acc.avgViews]]];
        if (acc.totpSecret.length > 0) {
            NSInteger rem = 30;
            NSString *c = [IGVaultTOTP generateCodeForSecret:acc.totpSecret clockOffset:store.serverClockOffset secondsRemaining:&rem];
            if (c.length == 6) [subBits addObject:[NSString stringWithFormat:@"2FA: %@ (%lds)", c, (long)rem]];
        }
        if (acc.note.length > 0) [subBits addObject:acc.note];
        if (subBits.count > 0) {
            [aStack addArrangedSubview:[self makeCaption:[subBits componentsJoinedByString:@" | "]]];
        }

        UIStackView *btns = [[UIStackView alloc] init];
        btns.axis = UILayoutConstraintAxisHorizontal;
        btns.spacing = 5.0;
        btns.distribution = UIStackViewDistributionFillEqually;

        UIButton *pinBtn = [self makeButton:isMine ? @"Отвяз." : @"Взять"
                                         bg:isMine ? [[UIColor whiteColor] colorWithAlphaComponent:0.14] : [UIColor colorWithRed:0.16 green:0.65 blue:0.36 alpha:0.9]
                                     target:self
                                     action:isMine ? @selector(tapUnpinAccountFromList:) : @selector(tapPinAccountFromList:)];
        pinBtn.tag = acc.accountId;

        UIButton *stBtn = [self makeButton:@"Статус" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.14] target:self action:@selector(tapListStatusPicker:)];
        stBtn.tag = acc.accountId;

        UIButton *lBtn = [self makeButton:@"Логин" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.14] target:self action:@selector(tapListCopyLogin:)];
        lBtn.tag = acc.accountId;

        UIButton *pBtn = [self makeButton:@"Пароль" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.14] target:self action:@selector(tapListCopyPass:)];
        pBtn.tag = acc.accountId;

        UIButton *tBtn = [self makeButton:@"2FA" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.14] target:self action:@selector(tapListCopyTotp:)];
        tBtn.tag = acc.accountId;
        tBtn.enabled = (acc.totpSecret.length > 0);
        tBtn.alpha = tBtn.enabled ? 1.0 : 0.35;

        [btns addArrangedSubview:pinBtn];
        [btns addArrangedSubview:stBtn];
        [btns addArrangedSubview:lBtn];
        [btns addArrangedSubview:pBtn];
        [btns addArrangedSubview:tBtn];
        [aStack addArrangedSubview:btns];

        [self.contentStack addArrangedSubview:card];
    }
}

#pragma mark - Tab 2: Content Library (Captions & Bio Kits)

- (void)buildContentTab {
    IGVaultStore *store = [IGVaultStore sharedStore];

    UISegmentedControl *sub = [[UISegmentedControl alloc] initWithItems:@[
        [NSString stringWithFormat:@"Описания (%lu)", (unsigned long)store.captions.count],
        [NSString stringWithFormat:@"Bio (%lu)", (unsigned long)store.bios.count],
    ]];
    sub.selectedSegmentIndex = self.contentSubTab;
    [sub setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor], NSFontAttributeName: [UIFont systemFontOfSize:12]} forState:UIControlStateNormal];
    [sub setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor blackColor], NSFontAttributeName: [UIFont boldSystemFontOfSize:12]} forState:UIControlStateSelected];
    [sub addTarget:self action:@selector(contentSubTabChanged:) forControlEvents:UIControlEventValueChanged];
    [self.contentStack addArrangedSubview:sub];

    if (self.contentSubTab == 0) {
        [self buildCaptionsSection];
    } else {
        [self buildBiosSection];
    }
}

- (void)buildCaptionsSection {
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *pinned = [store pinnedAccount];

    // Pack selector + Add button
    UIStackView *topRow = [[UIStackView alloc] init];
    topRow.axis = UILayoutConstraintAxisHorizontal;
    topRow.spacing = 8.0;

    NSString *packLabel = store.activeCaptionPack.length > 0 ? store.activeCaptionPack : @"Все паки";
    UIButton *packBtn = [self makeButton:[NSString stringWithFormat:@"Пак: %@ ▾", packLabel]
                                      bg:[[UIColor whiteColor] colorWithAlphaComponent:0.16]
                                  target:self action:@selector(tapPickCaptionPack)];
    [packBtn setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    UIButton *addBtn = [self makeButton:@"+ Новое"
                                     bg:[UIColor colorWithRed:0.16 green:0.65 blue:0.36 alpha:0.9]
                                 target:self action:@selector(tapAddCaption)];
    [addBtn.widthAnchor constraintEqualToConstant:92].active = YES;

    [topRow addArrangedSubview:packBtn];
    [topRow addArrangedSubview:addBtn];
    [self.contentStack addArrangedSubview:topRow];

    NSArray<IGVaultTemplate *> *allItems = [store captionsForPack:store.activeCaptionPack];
    if (allItems.count == 0) {
        self.searchCountLabel.text = @"0";
        [self.contentStack addArrangedSubview:[self makeCaption:@"Описаний пока нет. Добавь их в Telegram-боте (раздел Контент) или кнопкой «+ Новое» выше."]];
        return;
    }

    NSMutableArray<IGVaultTemplate *> *items = [NSMutableArray array];
    for (IGVaultTemplate *cap in allItems) {
        if (igv_matchesQuery(self.searchQuery, @[
            cap.pack ?: @"",
            cap.title ?: @"",
            cap.hook ?: @"",
            cap.body ?: @"",
        ])) {
            [items addObject:cap];
        }
    }
    self.searchCountLabel.text = self.searchQuery.length > 0
        ? [NSString stringWithFormat:@"%lu/%lu", (unsigned long)items.count, (unsigned long)allItems.count]
        : [NSString stringWithFormat:@"%lu", (unsigned long)allItems.count];

    if (items.count == 0) {
        [self.contentStack addArrangedSubview:[self makeCaption:[NSString stringWithFormat:@"По запросу «%@» описаний не найдено.", self.searchQuery]]];
        return;
    }

    if (self.searchQuery.length == 0) {
        UIButton *rndBtn = [self makeButton:@"Случайное неиспользованное (в 1 тап)"
                                         bg:[UIColor colorWithRed:0.48 green:0.26 blue:0.78 alpha:0.92]
                                     target:self action:@selector(tapSlotNextCaption)];
        [self.contentStack addArrangedSubview:rndBtn];
    }

    for (IGVaultTemplate *cap in items) {
        BOOL usedOnPinned = (pinned && [pinned.usedTemplateIds containsObject:@(cap.templateId)]);
        BOOL hasSpin = [IGVaultTOTP containsSpintax:cap.body] || [IGVaultTOTP containsSpintax:cap.hook];

        UIView *card = [self makeCard];
        UIStackView *st = [self installStackInCard:card];
        st.spacing = 6.0;

        NSMutableArray<NSString *> *badges = [NSMutableArray array];
        [badges addObject:cap.pack];
        if (cap.title.length > 0) [badges addObject:cap.title];
        if (hasSpin) [badges addObject:@"Spintax"];
        if (usedOnPinned) [badges addObject:@"исп. на этом акке"];
        else if (cap.useCount > 0) [badges addObject:[NSString stringWithFormat:@"всего %ld", (long)cap.useCount]];

        UILabel *meta = [self makeCaption:[badges componentsJoinedByString:@" | "]];
        if (usedOnPinned) meta.textColor = [UIColor colorWithRed:1.0 green:0.74 blue:0.30 alpha:0.9];
        [st addArrangedSubview:meta];

        if (cap.hook.length > 0) {
            UILabel *hkLbl = [[UILabel alloc] init];
            hkLbl.text = [NSString stringWithFormat:@"Хук (Edits): %@", cap.hook];
            hkLbl.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
            hkLbl.textColor = usedOnPinned
                ? [UIColor colorWithRed:1.0 green:0.78 blue:0.32 alpha:0.55]
                : [UIColor colorWithRed:1.0 green:0.78 blue:0.32 alpha:0.98];
            hkLbl.numberOfLines = 3;
            [st addArrangedSubview:hkLbl];
        }

        if (cap.body.length > 0) {
            UILabel *bodyLbl = [[UILabel alloc] init];
            bodyLbl.text = cap.body;
            bodyLbl.font = [UIFont systemFontOfSize:12.5];
            bodyLbl.textColor = usedOnPinned ? [[UIColor whiteColor] colorWithAlphaComponent:0.55] : [UIColor whiteColor];
            bodyLbl.numberOfLines = 4;
            [st addArrangedSubview:bodyLbl];
        }

        UIStackView *btns = [[UIStackView alloc] init];
        btns.axis = UILayoutConstraintAxisHorizontal;
        btns.spacing = 6.0;

        if (cap.hook.length > 0) {
            UIButton *hkBtn = [self makeButton:@"Хук"
                                            bg:[UIColor colorWithRed:0.78 green:0.46 blue:0.08 alpha:0.92]
                                        target:self action:@selector(tapUseHookAtIndex:)];
            hkBtn.tag = cap.templateId;
            [btns addArrangedSubview:hkBtn];
        }
        if (cap.body.length > 0) {
#ifdef IGFARM_SAFE_MODE
            NSString *useTitle = (cap.hook.length > 0 ? @"Подпись" : (hasSpin ? @"Сгенерировать" : @"Копировать"));
#else
            NSString *useTitle = (cap.hook.length > 0 ? @"Подпись" : (hasSpin ? @"Сгенерировать" : (igv_isCopyOnlyMode() ? @"Копировать" : @"Вставить / Копир.")));
#endif
            UIButton *useBtn = [self makeButton:useTitle
                                             bg:[UIColor colorWithRed:0.0 green:0.52 blue:0.84 alpha:0.9]
                                         target:self action:@selector(tapUseCaptionAtIndex:)];
            useBtn.tag = cap.templateId;
            [useBtn setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
            [btns addArrangedSubview:useBtn];
        }

        UIButton *delBtn = [self makeButton:@"✕" bg:[UIColor colorWithRed:0.78 green:0.20 blue:0.20 alpha:0.8] target:self action:@selector(tapDeleteCaptionAtIndex:)];
        delBtn.tag = cap.templateId;
        [delBtn.widthAnchor constraintEqualToConstant:38].active = YES;
        [btns addArrangedSubview:delBtn];

        [st addArrangedSubview:btns];
        [self.contentStack addArrangedSubview:card];
    }
}

- (void)buildBiosSection {
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *pinned = [store pinnedAccount];

    // Quick status filter: All / Free / Claimed + Add button
    NSInteger freeCnt = 0;
    NSInteger takenCnt = 0;
    for (IGVaultTemplate *b in store.bios) {
        if (b.claimedAccountId > 0) takenCnt++;
        else freeCnt++;
    }

    UISegmentedControl *bioFilter = [[UISegmentedControl alloc] initWithItems:@[
        [NSString stringWithFormat:@"Все (%lu)", (unsigned long)store.bios.count],
        [NSString stringWithFormat:@"Своб. (%ld)", (long)freeCnt],
        [NSString stringWithFormat:@"Заняты (%ld)", (long)takenCnt],
    ]];
    bioFilter.selectedSegmentIndex = self.bioFilterMode;
    [bioFilter setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor], NSFontAttributeName: [UIFont systemFontOfSize:11.5]} forState:UIControlStateNormal];
    [bioFilter setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor blackColor], NSFontAttributeName: [UIFont boldSystemFontOfSize:11.5]} forState:UIControlStateSelected];
    [bioFilter addTarget:self action:@selector(bioFilterChanged:) forControlEvents:UIControlEventValueChanged];
    [self.contentStack addArrangedSubview:bioFilter];

    UIButton *addBtn = [self makeButton:@"+ Добавить заготовку Bio"
                                     bg:[UIColor colorWithRed:0.16 green:0.65 blue:0.36 alpha:0.9]
                                 target:self action:@selector(tapAddBio)];
    [self.contentStack addArrangedSubview:addBtn];

    if (store.bios.count == 0) {
        self.searchCountLabel.text = @"0";
        [self.contentStack addArrangedSubview:[self makeCaption:@"Заготовок Bio пока нет. Добавь в Telegram-боте (Контент -> Заготовки Bio) или кнопкой выше."]];
        return;
    }

    NSMutableArray<IGVaultTemplate *> *filtered = [NSMutableArray array];
    for (IGVaultTemplate *bio in store.bios) {
        if (self.bioFilterMode == 1 && bio.claimedAccountId > 0) continue;
        if (self.bioFilterMode == 2 && bio.claimedAccountId <= 0) continue;
        if (!igv_matchesQuery(self.searchQuery, @[
            bio.title ?: @"",
            bio.username ?: @"",
            bio.body ?: @"",
            bio.linkUrl ?: @"",
            bio.linkTitle ?: @"",
            bio.pack ?: @"",
            bio.claimedByLogin ?: @"",
        ])) {
            continue;
        }
        [filtered addObject:bio];
    }

    self.searchCountLabel.text = (self.searchQuery.length > 0 || self.bioFilterMode != 0)
        ? [NSString stringWithFormat:@"%lu/%lu", (unsigned long)filtered.count, (unsigned long)store.bios.count]
        : [NSString stringWithFormat:@"%lu", (unsigned long)store.bios.count];

    if (filtered.count == 0) {
        [self.contentStack addArrangedSubview:[self makeCaption:self.searchQuery.length > 0
                                               ? [NSString stringWithFormat:@"По запросу «%@» заготовки Bio не найдены.", self.searchQuery]
                                               : @"В этом фильтре заготовок Bio нет."]];
        return;
    }

    for (NSUInteger idx = 0; idx < filtered.count; idx++) {
        IGVaultTemplate *bio = filtered[idx];
        NSInteger bioTid = bio.templateId;
        BOOL isMine = (pinned && bio.claimedAccountId == pinned.accountId);
        BOOL isTakenOther = (bio.claimedAccountId > 0 && !isMine);

        UIView *card = [self makeCard];
        if (isMine) {
            card.layer.borderWidth = 1.2;
            card.layer.borderColor = [UIColor colorWithRed:0.22 green:0.82 blue:0.48 alpha:0.85].CGColor;
        } else if (isTakenOther) {
            card.layer.borderWidth = 0.8;
            card.layer.borderColor = [UIColor colorWithRed:1.0 green:0.65 blue:0.15 alpha:0.45].CGColor;
        }
        UIStackView *st = [self installStackInCard:card];
        st.spacing = 6.0;

        NSString *unamePart = bio.username.length > 0 ? [NSString stringWithFormat:@" (@%@)", bio.username] : @"";
        NSString *badge = isMine ? @"★ ЭТОТ АКК" : (isTakenOther ? [NSString stringWithFormat:@"● занят @%@", bio.claimedByLogin] : @"○ свободен");
        UILabel *tLbl = [[UILabel alloc] init];
        tLbl.text = [NSString stringWithFormat:@"%@%@  [%@]",
                     bio.title.length > 0 ? bio.title : [NSString stringWithFormat:@"Профиль #%lu", (unsigned long)(idx + 1)],
                     unamePart,
                     badge];
        tLbl.font = [UIFont boldSystemFontOfSize:13.5];
        tLbl.textColor = isMine
            ? [UIColor colorWithRed:0.32 green:0.92 blue:0.56 alpha:1.0]
            : (isTakenOther ? [[UIColor whiteColor] colorWithAlphaComponent:0.55] : [UIColor whiteColor]);
        tLbl.adjustsFontSizeToFitWidth = YES;
        tLbl.minimumScaleFactor = 0.78;
        [st addArrangedSubview:tLbl];

        UILabel *bLbl = [[UILabel alloc] init];
        bLbl.text = bio.body;
        bLbl.font = [UIFont systemFontOfSize:12];
        bLbl.textColor = [[UIColor whiteColor] colorWithAlphaComponent:isTakenOther ? 0.50 : 0.88];
        bLbl.numberOfLines = 4;
        [st addArrangedSubview:bLbl];

        if (bio.linkUrl.length > 0 || bio.linkTitle.length > 0) {
            NSString *lt = bio.linkTitle.length > 0 ? [NSString stringWithFormat:@" (%@)", bio.linkTitle] : @"";
            UILabel *lLbl = [self makeCaption:[NSString stringWithFormat:@"Ссылка: %@%@", bio.linkUrl.length > 0 ? bio.linkUrl : @"-", lt]];
            lLbl.textColor = [UIColor colorWithRed:0.42 green:0.82 blue:1.0 alpha:isTakenOther ? 0.55 : 0.95];
            [st addArrangedSubview:lLbl];
        }

        // Row 1: Copy fields
        UIStackView *row1 = [[UIStackView alloc] init];
        row1.axis = UILayoutConstraintAxisHorizontal;
        row1.spacing = 5.0;
        row1.distribution = UIStackViewDistributionFillEqually;
        if (bio.title.length > 0) {
            UIButton *nBtn = [self makeButton:@"Имя" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapBioCopyName:)];
            nBtn.tag = bioTid;
            [row1 addArrangedSubview:nBtn];
        }
        if (bio.username.length > 0) {
            UIButton *unBtn = [self makeButton:@"@Ник" bg:[UIColor colorWithRed:0.0 green:0.52 blue:0.84 alpha:0.85] target:self action:@selector(tapBioCopyUsername:)];
            unBtn.tag = bioTid;
            [row1 addArrangedSubview:unBtn];
        }
        UIButton *cBtn = [self makeButton:@"Био" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapBioCopyBody:)];
        cBtn.tag = bioTid;
        [row1 addArrangedSubview:cBtn];
        [st addArrangedSubview:row1];

        // Row 2 (optional): Link & Link Title
        if (bio.linkUrl.length > 0 || bio.linkTitle.length > 0) {
            UIStackView *row2 = [[UIStackView alloc] init];
            row2.axis = UILayoutConstraintAxisHorizontal;
            row2.spacing = 5.0;
            row2.distribution = UIStackViewDistributionFillEqually;
            if (bio.linkUrl.length > 0) {
                UIButton *uBtn = [self makeButton:@"Ссылка" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapBioCopyLink:)];
                uBtn.tag = bioTid;
                [row2 addArrangedSubview:uBtn];
            }
            if (bio.linkTitle.length > 0) {
                UIButton *ltBtn = [self makeButton:@"Заг. ссылки" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapBioCopyLinkTitle:)];
                ltBtn.tag = bioTid;
                [row2 addArrangedSubview:ltBtn];
            }
            [st addArrangedSubview:row2];
        }

        // Row 3: Claim / Rename / Delete
        UIStackView *row3 = [[UIStackView alloc] init];
        row3.axis = UILayoutConstraintAxisHorizontal;
        row3.spacing = 5.0;
        if (isMine || isTakenOther) {
            UIButton *unclBtn = [self makeButton:@"Освободить" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.13] target:self action:@selector(tapBioUnclaim:)];
            unclBtn.tag = bioTid;
            [row3 addArrangedSubview:unclBtn];
        } else {
            UIButton *clBtn = [self makeButton:@"Занять" bg:[UIColor colorWithRed:0.16 green:0.65 blue:0.36 alpha:0.9] target:self action:@selector(tapBioClaim:)];
            clBtn.tag = bioTid;
            [row3 addArrangedSubview:clBtn];
        }
        if (bio.username.length > 0 && pinned && ![[pinned.login lowercaseString] isEqualToString:[bio.username lowercaseString]]) {
            UIButton *renBtn = [self makeButton:@"Ник -> в бот" bg:[UIColor colorWithRed:0.45 green:0.25 blue:0.78 alpha:0.9] target:self action:@selector(tapBioApplyRename:)];
            renBtn.tag = bioTid;
            [row3 addArrangedSubview:renBtn];
        }
        UIButton *dBtn = [self makeButton:@"✕" bg:[UIColor colorWithRed:0.78 green:0.20 blue:0.20 alpha:0.8] target:self action:@selector(tapDeleteBioAtIndex:)];
        dBtn.tag = bioTid;
        [dBtn.widthAnchor constraintEqualToConstant:38].active = YES;
        [row3 addArrangedSubview:dBtn];

        [st addArrangedSubview:row3];
        [self.contentStack addArrangedSubview:card];
    }
}

#pragma mark - Tab 3: Connection & Sync

- (UIView *)makeSwitchRowTitle:(NSString *)title isOn:(BOOL)isOn tag:(NSInteger)tag action:(SEL)action {
    UIStackView *row = [[UIStackView alloc] init];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 8.0;

    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = title;
    lbl.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    lbl.textColor = [UIColor whiteColor];
    [lbl setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = isOn;
    sw.tag = tag;
    sw.transform = CGAffineTransformMakeScale(0.80, 0.80);
    [sw addTarget:self action:action forControlEvents:UIControlEventValueChanged];

    [row addArrangedSubview:lbl];
    [row addArrangedSubview:sw];
    return row;
}

- (void)buildConnectionTab {
    IGVaultStore *store = [IGVaultStore sharedStore];

#ifdef IGFARM_SAFE_MODE
    UIView *safeCard = [self makeCard];
    safeCard.layer.borderWidth = 1.0;
    safeCard.layer.borderColor = [UIColor colorWithRed:0.22 green:0.82 blue:0.48 alpha:0.65].CGColor;
    UIStackView *sSt = [self installStackInCard:safeCard];
    sSt.spacing = 4.0;
    UILabel *sTitle = [[UILabel alloc] init];
    sTitle.text = @"Безопасная сборка (IGVaultSafe)";
    sTitle.font = [UIFont boldSystemFontOfSize:13.5];
    sTitle.textColor = [UIColor colorWithRed:0.32 green:0.92 blue:0.56 alpha:1.0];
    [sSt addArrangedSubview:sTitle];
    [sSt addArrangedSubview:[self makeCaption:@"• Автокликер, синтетические тапы и запись жестов вырезаны\n• Все кнопки работают строго через буфер обмена (0 авто-вставки)"]];
    [self.contentStack addArrangedSubview:safeCard];
#else
    UIView *modeCard = [self makeCard];
    UIStackView *mSt = [self installStackInCard:modeCard];
    mSt.spacing = 4.0;
    [mSt addArrangedSubview:[self makeSwitchRowTitle:@"Только буфер (без авто-вставки)"
                                                isOn:igv_isCopyOnlyMode()
                                                 tag:100
                                              action:@selector(copyOnlySwitchChanged:)]];
    [mSt addArrangedSubview:[self makeCaption:@"Когда ВКЛ — кнопки не трогают поля ввода Instagram, только копируют в буфер."]];
    [self.contentStack addArrangedSubview:modeCard];
#endif

    UIButton *clipBtn = [self makeButton:@"Подключить из буфера (IGF1:...)"
                                      bg:[UIColor colorWithRed:0.16 green:0.68 blue:0.36 alpha:0.95]
                                  target:self action:@selector(tapConnectFromClipboard)];
    [self.contentStack addArrangedSubview:clipBtn];

    UIButton *jsonBtn = [self makeButton:@"Загрузить полный JSON конфиг из буфера"
                                      bg:[UIColor colorWithRed:0.45 green:0.25 blue:0.78 alpha:0.92]
                                  target:self action:@selector(tapImportMasterJSON)];
    [self.contentStack addArrangedSubview:jsonBtn];

    UIView *infoCard = [self makeCard];
    UIStackView *st = [self installStackInCard:infoCard];
    st.spacing = 5.0;

    UILabel *infoLbl = [[UILabel alloc] init];
    infoLbl.numberOfLines = 0;
    infoLbl.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    infoLbl.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.85];
    NSString *keyMask = store.accessKey.length >= 8
        ? [NSString stringWithFormat:@"%@***%@", [store.accessKey substringToIndex:4], [store.accessKey substringFromIndex:store.accessKey.length - 4]]
        : @"(не задан)";
    infoLbl.text = [NSString stringWithFormat:
                    @"Сервер: %@\nПространство: %@ (%@)\nГруппа: %@\nКлон ID: %@\nBundle: %@\nКэш: %lu акк | %lu опис. | %lu bio",
                    store.apiBaseURL.length > 0 ? store.apiBaseURL : @"(не задан)",
                    store.workspaceName.length > 0 ? store.workspaceName : @"-",
                    keyMask,
                    store.selectedGroupName.length > 0 ? store.selectedGroupName : @"Все группы",
                    [IGIsolator installId],
                    [IGIsolator bundleId],
                    (unsigned long)store.accounts.count,
                    (unsigned long)store.captions.count,
                    (unsigned long)store.bios.count];
    [st addArrangedSubview:infoLbl];

    if (store.lastSyncError.length > 0) {
        UILabel *errLbl = [self makeCaption:[NSString stringWithFormat:@"Последняя ошибка: %@", store.lastSyncError]];
        errLbl.textColor = [UIColor colorWithRed:1.0 green:0.55 blue:0.35 alpha:1.0];
        [st addArrangedSubview:errLbl];
    }
    [self.contentStack addArrangedSubview:infoCard];

    UIStackView *r1 = [[UIStackView alloc] init];
    r1.axis = UILayoutConstraintAxisHorizontal;
    r1.spacing = 8.0;
    r1.distribution = UIStackViewDistributionFillEqually;
    [r1 addArrangedSubview:[self makeButton:@"Синхронизировать ↻" bg:[UIColor colorWithRed:0.0 green:0.52 blue:0.84 alpha:0.9] target:self action:@selector(tapSync)]];
    [r1 addArrangedSubview:[self makeButton:@"Выбрать группу" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapPickGroup)]];
    [self.contentStack addArrangedSubview:r1];

    UIStackView *r2 = [[UIStackView alloc] init];
    r2.axis = UILayoutConstraintAxisHorizontal;
    r2.spacing = 8.0;
    r2.distribution = UIStackViewDistributionFillEqually;
    [r2 addArrangedSubview:[self makeButton:@"Ввести вручную" bg:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(tapManualConfigure)]];
    [r2 addArrangedSubview:[self makeButton:@"Отключить" bg:[UIColor colorWithRed:0.78 green:0.20 blue:0.20 alpha:0.85] target:self action:@selector(tapDisconnect)]];
    [self.contentStack addArrangedSubview:r2];

#ifdef IGFARM_SAFE_MODE
    // Isolator diagnostics & 4 layer switches directly inside Settings/Connection tab
    UIView *isoCard = [self makeCard];
    UIStackView *iSt = [self installStackInCard:isoCard];
    iSt.spacing = 6.0;

    UILabel *isoHdr = [[UILabel alloc] init];
    isoHdr.text = [NSString stringWithFormat:@"Изоляция клона: %@ (%@)",
                   [IGIsolator isActive] ? @"АКТИВНА" : @"ВЫКЛ",
                   [IGIsolator keychainModeLabel]];
    isoHdr.font = [UIFont boldSystemFontOfSize:13.0];
    isoHdr.textColor = [IGIsolator isActive]
        ? [UIColor colorWithRed:0.32 green:0.92 blue:0.56 alpha:1.0]
        : [UIColor colorWithRed:1.0 green:0.55 blue:0.30 alpha:1.0];
    [iSt addArrangedSubview:isoHdr];

    NSString *idfvShort = [IGIsolator isolatedIDFVString];
    if (idfvShort.length > 13) idfvShort = [idfvShort substringToIndex:13];
    UILabel *isoMeta = [[UILabel alloc] init];
    isoMeta.numberOfLines = 0;
    isoMeta.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
    isoMeta.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.70];
    isoMeta.text = [NSString stringWithFormat:@"Install ID: %@ | Hooks: %lu\nIDFV: %@...\n%@",
                    [IGIsolator installId],
                    (unsigned long)[IGIsolator patchedKeychainSlots],
                    idfvShort,
                    [IGIsolator secTelemetrySummary]];
    [iSt addArrangedSubview:isoMeta];

    [iSt addArrangedSubview:[self makeSwitchRowTitle:@"Keychain SandboxVault" isOn:[IGIsolator isKeychainEnabled] tag:1 action:@selector(isoLayerSwitchChanged:)]];
    [iSt addArrangedSubview:[self makeSwitchRowTitle:@"AppGroup / Suite изоляция" isOn:[IGIsolator isAppGroupEnabled] tag:2 action:@selector(isoLayerSwitchChanged:)]];
    [iSt addArrangedSubview:[self makeSwitchRowTitle:@"Уникальный IDFV" isOn:[IGIsolator isIDFVEnabled] tag:3 action:@selector(isoLayerSwitchChanged:)]];
    [iSt addArrangedSubview:[self makeSwitchRowTitle:@"CloudKit фикс" isOn:[IGIsolator isCloudKitGuardEnabled] tag:4 action:@selector(isoLayerSwitchChanged:)]];
    [iSt addArrangedSubview:[self makeCaption:@"Не переключай тумблеры на уже залогиненном аккаунте."]];
    [self.contentStack addArrangedSubview:isoCard];
#endif
}

#ifdef IGFARM_SAFE_MODE
- (void)isoLayerSwitchChanged:(UISwitch *)sw {
    switch (sw.tag) {
        case 1: [IGIsolator setKeychainEnabled:sw.isOn]; break;
        case 2: [IGIsolator setAppGroupEnabled:sw.isOn]; break;
        case 3: [IGIsolator setIDFVEnabled:sw.isOn]; break;
        case 4: [IGIsolator setCloudKitGuardEnabled:sw.isOn]; break;
        default: break;
    }
    [self emitToast:@"Сохранено - перезапусти инсту (свайп вверх)"];
}
#else
- (void)copyOnlySwitchChanged:(UISwitch *)sw {
    igv_setCopyOnlyMode(sw.isOn);
    [self emitToast:sw.isOn ? @"Режим: только буфер (безопасно)" : @"Режим: авто-вставка + буфер"];
    [self reloadAllData];
}
#endif

#pragma mark - Slot Handlers

- (void)tapSlotLogin {
    IGVaultAccount *acc = [[IGVaultStore sharedStore] pinnedAccount];
    if (!acc) return;
    [self emitToast:igv_injectValue(acc.login, [NSString stringWithFormat:@"@%@", acc.login], YES, self.window)];
}

- (void)tapSlotPassword {
    IGVaultAccount *acc = [[IGVaultStore sharedStore] pinnedAccount];
    if (!acc) return;
    [self emitToast:igv_injectValue(acc.password, @"пароль", YES, self.window)];
}

- (void)tapSlotTotp {
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [store pinnedAccount];
    if (!acc || acc.totpSecret.length == 0) {
        [self emitToast:@"2FA не задан"];
        return;
    }
    NSInteger rem = 30;
    NSString *code = [IGVaultTOTP generateCodeForSecret:acc.totpSecret clockOffset:store.serverClockOffset secondsRemaining:&rem];
    if (code.length == 0) {
        [self emitToast:@"Некорректный 2FA секрет"];
        return;
    }
    [self emitToast:igv_injectValue(code, [NSString stringWithFormat:@"2FA %@ (%lds)", code, (long)rem], YES, self.window)];
}

- (nullable IGVaultTemplate *)resolveStagedCaptionForAccount:(nullable IGVaultAccount *)acc {
    IGVaultStore *store = [IGVaultStore sharedStore];
    NSArray<IGVaultTemplate *> *pool = [store captionsForPack:store.activeCaptionPack];
    if (pool.count == 0) pool = store.captions;
    if (pool.count == 0) return nil;

    if (self.stagedCaptionId > 0) {
        for (IGVaultTemplate *c in pool) {
            if (c.templateId == self.stagedCaptionId) return c;
        }
    }
    IGVaultTemplate *picked = [store nextUnusedCaptionInPack:store.activeCaptionPack forAccount:acc];
    self.stagedCaptionId = picked ? picked.templateId : 0;
    return picked;
}

- (void)tapSlotStagedHook {
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [store pinnedAccount];
    IGVaultTemplate *cap = [self resolveStagedCaptionForAccount:acc];
    if (!cap || cap.hook.length == 0) { [self emitToast:@"Нет хука"]; return; }
    NSString *resolved = [IGVaultTOTP resolveSpintax:cap.hook];
    if (cap.body.length == 0) {
        [store markTemplateUsed:cap forAccount:acc];
        self.stagedCaptionId = 0;
        [self reloadAllData];
    }
    [self emitToast:igv_injectValue(resolved, @"Хук (Edits)", NO, self.window)];
}

- (void)tapSlotStagedBody {
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [store pinnedAccount];
    IGVaultTemplate *cap = [self resolveStagedCaptionForAccount:acc];
    if (!cap) { [self emitToast:@"Нет описаний"]; return; }
    NSString *raw = cap.body.length > 0 ? cap.body : cap.hook;
    NSString *resolved = [IGVaultTOTP resolveSpintax:raw];
    [store markTemplateUsed:cap forAccount:acc];
    self.stagedCaptionId = 0;
    [self emitToast:igv_injectValue(resolved, [NSString stringWithFormat:@"Подпись (%@)", cap.pack], NO, self.window)];
    [self reloadAllData];
}

- (void)tapSlotRollNextCaption {
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [store pinnedAccount];
    NSArray<IGVaultTemplate *> *pool = [store captionsForPack:store.activeCaptionPack];
    if (pool.count == 0) pool = store.captions;
    if (pool.count == 0) return;

    NSInteger currentId = self.stagedCaptionId;
    IGVaultTemplate *picked = nil;
    for (int tries = 0; tries < 8; tries++) {
        IGVaultTemplate *cand = [store nextUnusedCaptionInPack:store.activeCaptionPack forAccount:acc];
        if (!cand) break;
        picked = cand;
        if (cand.templateId != currentId || pool.count <= 1) break;
    }
    self.stagedCaptionId = picked ? picked.templateId : 0;
    [self reloadAllData];
}

- (void)tapSlotNextCaption {
    [self tapSlotStagedBody];
}

- (void)presentStatusPickerForAccount:(IGVaultAccount *)acc {
    if (!acc) return;
    __weak typeof(self) weakSelf = self;
    NSString *title = [NSString stringWithFormat:@"Статус @%@", acc.login];
    NSString *msg = [NSString stringWithFormat:@"Текущий: %@", [IGVaultStore statusDisplayLabel:acc.status]];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSArray<NSString *> *> *opts = @[
        @[@"free",   @"Свободен"],
        @[@"active", @"В работе"],
        @[@"issued", @"Выдан"],
        @[@"dead",   @"Мертв / Невалид"],
    ];
    for (NSArray<NSString *> *opt in opts) {
        NSString *stCode = opt[0];
        NSString *stLabel = opt[1];
        UIAlertActionStyle style = [stCode isEqualToString:@"dead"] ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault;
        [sheet addAction:[UIAlertAction actionWithTitle:stLabel style:style handler:^(UIAlertAction *a) {
            (void)a;
            [weakSelf restoreHostKeyWindow];
            [[IGVaultStore sharedStore] updateAccount:acc status:stCode note:nil completion:^(BOOL ok, NSString *resMsg) {
                [weakSelf reloadAllData];
                [weakSelf emitToast:ok ? [NSString stringWithFormat:@"@%@ -> %@", acc.login, stLabel] : (resMsg ?: @"Ошибка")];
            }];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
    }]];
    [self presentAlert:sheet];
}

- (void)tapSlotStatusPicker {
    [self presentStatusPickerForAccount:[[IGVaultStore sharedStore] pinnedAccount]];
}

- (void)tapListStatusPicker:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultAccount *acc = [self accountById:btn.tag];
    if (!acc) return;
    [self presentStatusPickerForAccount:acc];
}

- (void)presentInvalidSwapSheetForPinnedAccount {
    IGVaultAccount *acc = [[IGVaultStore sharedStore] pinnedAccount];
    if (!acc) {
        [self emitToast:@"Сначала закрепи аккаунт"];
        return;
    }

    __weak typeof(self) weakSelf = self;
    NSString *title = [NSString stringWithFormat:@"Невалид @%@?", acc.login];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                   message:@"Старый пометится мертвым на VPS, а сюда подтянется следующий свободный из группы или пула Свободные."
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    void (^doSwap)(NSString *) = ^(NSString *reason) {
        [weakSelf restoreHostKeyWindow];
        [[IGVaultStore sharedStore] swapAccountSlot:acc markOldDead:YES oldNote:reason completion:^(BOOL ok, IGVaultAccount *fresh, NSString *msg) {
            (void)fresh;
            [weakSelf reloadAllData];
            [weakSelf emitToast:msg ?: (ok ? @"Слот заменен" : @"Ошибка замены")];
        }];
    };

    [sheet addAction:[UIAlertAction actionWithTitle:@"Невалид (пароль/2FA) -> Заменить" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        (void)a;
        doSwap(@"невалид");
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Бан / Чекпоинт -> Заменить" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        (void)a;
        doSwap(@"бан/чекпоинт");
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Только пометить Мертв (без замены)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
        [[IGVaultStore sharedStore] updateAccount:acc status:@"dead" note:@"невалид" completion:^(BOOL ok, NSString *msg) {
            [weakSelf reloadAllData];
            [weakSelf emitToast:ok ? @"Помечен невалидом" : (msg ?: @"Ошибка")];
        }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
    }]];
    [self presentAlert:sheet];
}

- (void)tapSlotSwap {
    [self presentInvalidSwapSheetForPinnedAccount];
}

- (void)tapEditPinnedNote {
    IGVaultAccount *acc = [[IGVaultStore sharedStore] pinnedAccount];
    if (!acc) return;

    __weak typeof(self) weakSelf = self;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Заметка к аккаунту"
                                                                   message:acc.login
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *weakAlert = alert;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Например: US прокси #2, прогрет";
        tf.text = acc.note;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Сохранить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        NSString *txt = weakAlert.textFields.firstObject.text ?: @"";
        [weakSelf restoreHostKeyWindow];
        [[IGVaultStore sharedStore] updateAccount:acc status:nil note:txt completion:^(BOOL ok, NSString *msg) {
            [weakSelf reloadAllData];
            [weakSelf emitToast:ok ? @"Заметка сохранена" : (msg ?: @"Ошибка")];
        }];
    }]];
    [self presentAlert:alert];
}

- (void)tapGoAccountsTab {
    self.selectedTab = 1;
    self.tabControl.selectedSegmentIndex = 1;
    [self reloadAllData];
}

#pragma mark - Accounts List Handlers

- (void)tapPinAccountFromList:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultAccount *acc = [self accountById:btn.tag];
    if (!acc) return;
    __weak typeof(self) weakSelf = self;
    [[IGVaultStore sharedStore] bindAccount:acc completion:^(BOOL ok, NSString *msg) {
        (void)ok;
        weakSelf.selectedTab = 0;
        weakSelf.tabControl.selectedSegmentIndex = 0;
        weakSelf.searchQuery = @"";
        weakSelf.searchField.text = @"";
        [weakSelf reloadAllData];
        if (msg.length > 0) [weakSelf emitToast:msg];
    }];
}

- (void)tapUnpinAccountFromList:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultAccount *acc = [self accountById:btn.tag];
    if (!acc) return;
    __weak typeof(self) weakSelf = self;
    [[IGVaultStore sharedStore] unbindAccount:acc completion:^(BOOL ok, NSString *msg) {
        (void)ok;
        [weakSelf reloadAllData];
        if (msg.length > 0) [weakSelf emitToast:msg];
    }];
}

- (void)tapListCopyLogin:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultAccount *acc = [self accountById:btn.tag];
    if (!acc) return;
    [self emitToast:igv_injectValue(acc.login, [NSString stringWithFormat:@"@%@", acc.login], YES, self.window)];
}

- (void)tapListCopyPass:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultAccount *acc = [self accountById:btn.tag];
    if (!acc) return;
    [self emitToast:igv_injectValue(acc.password, @"пароль", YES, self.window)];
}

- (void)tapListCopyTotp:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [self accountById:btn.tag];
    if (!acc) return;
    NSInteger rem = 30;
    NSString *code = [IGVaultTOTP generateCodeForSecret:acc.totpSecret clockOffset:store.serverClockOffset secondsRemaining:&rem];
    if (code.length == 0) { [self emitToast:@"2FA не задан"]; return; }
    [self emitToast:igv_injectValue(code, [NSString stringWithFormat:@"2FA %@ (%lds)", code, (long)rem], YES, self.window)];
}

#pragma mark - Content Handlers

- (void)contentSubTabChanged:(UISegmentedControl *)seg {
    self.contentSubTab = seg.selectedSegmentIndex;
    self.searchQuery = @"";
    self.searchField.text = @"";
    [self dismissSearchKeyboard];
    [self reloadAllData];
}

- (void)bioFilterChanged:(UISegmentedControl *)seg {
    self.bioFilterMode = seg.selectedSegmentIndex;
    [self rebuildContentStackOnly];
}

- (void)tapPickCaptionPack {
    IGVaultStore *store = [IGVaultStore sharedStore];
    NSArray<NSString *> *packs = [store captionPacks];
    __weak typeof(self) weakSelf = self;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Выбрать пак описаний"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Все паки" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
        store.activeCaptionPack = @"";
        [store save];
        [weakSelf reloadAllData];
    }]];
    for (NSString *p in packs) {
        [sheet addAction:[UIAlertAction actionWithTitle:p style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            (void)a;
            [weakSelf restoreHostKeyWindow];
            store.activeCaptionPack = p;
            [store save];
            [weakSelf reloadAllData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
    }]];
    [self presentAlert:sheet];
}

- (void)tapUseHookAtIndex:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultTemplate *cap = [self captionById:btn.tag];
    if (!cap) return;
    NSString *resolved = [IGVaultTOTP resolveSpintax:cap.hook];
    if (cap.body.length == 0) {
        [store markTemplateUsed:cap forAccount:[store pinnedAccount]];
        [self reloadAllData];
    }
    [self emitToast:igv_injectValue(resolved, @"Хук (Edits)", NO, self.window)];
}

- (void)tapUseCaptionAtIndex:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultTemplate *cap = [self captionById:btn.tag];
    if (!cap) return;
    NSString *raw = cap.body.length > 0 ? cap.body : cap.hook;
    NSString *resolved = [IGVaultTOTP resolveSpintax:raw];
    [store markTemplateUsed:cap forAccount:[store pinnedAccount]];
    [self emitToast:igv_injectValue(resolved, @"Подпись Reels", NO, self.window)];
    [self reloadAllData];
}

- (void)tapDeleteCaptionAtIndex:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultTemplate *cap = [self captionById:btn.tag];
    if (!cap) return;
    __weak typeof(self) weakSelf = self;
    [store deleteTemplate:cap completion:^(BOOL ok, NSString *msg) {
        (void)ok;
        [weakSelf reloadAllData];
        if (msg.length > 0) [weakSelf emitToast:msg];
    }];
}

- (void)tapAddCaption {
    IGVaultStore *store = [IGVaultStore sharedStore];
    if (!store.isConfigured) { [self emitToast:@"Сначала подключи VPS"]; return; }

    __weak typeof(self) weakSelf = self;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Новая связка Reels"
                                                                   message:@"Поддерживается Spintax {a|b|c}"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *weakAlert = alert;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Пак (например Pirate Token)";
        tf.text = store.activeCaptionPack.length > 0 ? store.activeCaptionPack : @"Общие";
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Хук в Edits (опционально)";
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Подпись под Reels с тегами";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Сохранить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        NSArray<UITextField *> *fields = weakAlert.textFields;
        NSString *pack = fields.count > 0 ? (fields[0].text ?: @"Общие") : @"Общие";
        NSString *hook = fields.count > 1 ? (fields[1].text ?: @"") : @"";
        NSString *body = fields.count > 2 ? (fields[2].text ?: @"") : @"";
        [weakSelf restoreHostKeyWindow];
        if (body.length == 0 && hook.length == 0) return;
        [store createTemplateKind:@"caption" pack:pack title:@"" username:nil hook:hook body:body linkUrl:@"" linkTitle:nil completion:^(BOOL ok, NSString *msg) {
            (void)ok;
            [weakSelf reloadAllData];
            if (msg.length > 0) [weakSelf emitToast:msg];
        }];
    }]];
    [self presentAlert:alert];
}

- (void)tapBioCopyName:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultTemplate *bio = [self bioById:btn.tag];
    if (!bio) return;
    NSString *resolved = [IGVaultTOTP resolveSpintax:bio.title];
    [self emitToast:igv_injectValue(resolved, @"имя профиля", YES, self.window)];
}

- (void)tapBioCopyUsername:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultTemplate *bio = [self bioById:btn.tag];
    if (!bio) return;
    [self emitToast:igv_injectValue(bio.username, [NSString stringWithFormat:@"@%@", bio.username], YES, self.window)];
}

- (void)tapBioCopyBody:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultTemplate *bio = [self bioById:btn.tag];
    if (!bio) return;
    NSString *resolved = [IGVaultTOTP resolveSpintax:bio.body];
    [store markTemplateUsed:bio forAccount:[store pinnedAccount]];
    [self emitToast:igv_injectValue(resolved, @"текст Bio", NO, self.window)];
}

- (void)tapBioCopyLink:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultTemplate *bio = [self bioById:btn.tag];
    if (!bio) return;
    [self emitToast:igv_injectValue(bio.linkUrl, @"ссылка Bio", YES, self.window)];
}

- (void)tapBioCopyLinkTitle:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultTemplate *bio = [self bioById:btn.tag];
    if (!bio) return;
    [self emitToast:igv_injectValue(bio.linkTitle, @"заголовок ссылки", YES, self.window)];
}

- (void)tapBioClaim:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [store pinnedAccount];
    if (!acc) { [self emitToast:@"Сначала закрепи аккаунт"]; return; }
    IGVaultTemplate *bio = [self bioById:btn.tag];
    if (!bio) return;
    __weak typeof(self) weakSelf = self;
    [store claimTemplate:bio forAccount:acc unclaim:NO completion:^(BOOL ok, NSString *msg) {
        (void)ok;
        [weakSelf reloadAllData];
        if (msg.length > 0) [weakSelf emitToast:msg];
    }];
}

- (void)tapBioUnclaim:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultTemplate *bio = [self bioById:btn.tag];
    if (!bio) return;
    __weak typeof(self) weakSelf = self;
    [store claimTemplate:bio forAccount:nil unclaim:YES completion:^(BOOL ok, NSString *msg) {
        (void)ok;
        [weakSelf reloadAllData];
        if (msg.length > 0) [weakSelf emitToast:msg];
    }];
}

- (void)tapBioApplyRename:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultAccount *acc = [store pinnedAccount];
    if (!acc) { [self emitToast:@"Сначала закрепи аккаунт"]; return; }
    IGVaultTemplate *bio = [self bioById:btn.tag];
    if (!bio || bio.username.length == 0) return;

    __weak typeof(self) weakSelf = self;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Обновить @ник в боте?"
                                                                   message:[NSString stringWithFormat:@"@%@ -> @%@\nПрофиль «%@» закрепится за этим аккаунтом, и чекер статы продолжит его видеть.",
                                                                            acc.login, bio.username, bio.title.length > 0 ? bio.title : bio.username]
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Обновить в боте" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
        [store renameAccount:acc toLogin:bio.username bioTemplate:bio completion:^(BOOL ok, NSString *msg) {
            (void)ok;
            [weakSelf reloadAllData];
            if (msg.length > 0) [weakSelf emitToast:msg];
        }];
    }]];
    [self presentAlert:alert];
}

- (void)tapDeleteBioAtIndex:(UIButton *)btn {
    [self dismissSearchKeyboard];
    IGVaultStore *store = [IGVaultStore sharedStore];
    IGVaultTemplate *bio = [self bioById:btn.tag];
    if (!bio) return;
    __weak typeof(self) weakSelf = self;
    [store deleteTemplate:bio completion:^(BOOL ok, NSString *msg) {
        (void)ok;
        [weakSelf reloadAllData];
        if (msg.length > 0) [weakSelf emitToast:msg];
    }];
}

- (void)tapAddBio {
    IGVaultStore *store = [IGVaultStore sharedStore];
    if (!store.isConfigured) { [self emitToast:@"Сначала подключи VPS"]; return; }

    __weak typeof(self) weakSelf = self;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Новая заготовка Bio"
                                                                   message:@"Поддерживается Spintax {a|b}"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *weakAlert = alert;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Имя профиля (напр. Chloe)";
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"@username (напр. chloe.fnx)";
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Текст Bio";
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Ссылка https://... (опционально)";
        tf.keyboardType = UIKeyboardTypeURL;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Сохранить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        NSArray<UITextField *> *fields = weakAlert.textFields;
        NSString *title = fields.count > 0 ? (fields[0].text ?: @"") : @"";
        NSString *uname = fields.count > 1 ? (fields[1].text ?: @"") : @"";
        NSString *body  = fields.count > 2 ? (fields[2].text ?: @"") : @"";
        NSString *link  = fields.count > 3 ? (fields[3].text ?: @"") : @"";
        [weakSelf restoreHostKeyWindow];
        if (body.length == 0) return;
        [store createTemplateKind:@"bio" pack:@"Профили" title:title username:uname hook:nil body:body linkUrl:link linkTitle:nil completion:^(BOOL ok, NSString *msg) {
            (void)ok;
            [weakSelf reloadAllData];
            if (msg.length > 0) [weakSelf emitToast:msg];
        }];
    }]];
    [self presentAlert:alert];
}

#pragma mark - Connection Handlers

- (void)tapConnectFromClipboard {
    NSString *clip = [UIPasteboard generalPasteboard].string ?: @"";
    NSError *err = nil;
    IGVaultStore *store = [IGVaultStore sharedStore];
    if (![store applyConnectToken:clip error:&err]) {
        [self emitToast:err.localizedDescription ?: @"Некорректный токен IGF1"];
        return;
    }
    [self emitToast:@"Токен принят - синхронизация..."];
    [self reloadAllData];
    __weak typeof(self) weakSelf = self;
    [store syncWithCompletion:^(BOOL ok, NSString *msg) {
        if (ok) {
            weakSelf.selectedTab = 0;
            weakSelf.tabControl.selectedSegmentIndex = 0;
        }
        [weakSelf reloadAllData];
        if (msg.length > 0) [weakSelf emitToast:msg];
    }];
}

- (void)tapImportMasterJSON {
    NSString *clip = [UIPasteboard generalPasteboard].string ?: @"";
    __weak typeof(self) weakSelf = self;
    [[IGVaultStore sharedStore] importMasterConfigJSON:clip completion:^(BOOL ok, NSString *msg) {
        (void)ok;
        [weakSelf reloadAllData];
        if (msg.length > 0) [weakSelf emitToast:msg];
    }];
}

- (void)tapManualConfigure {
    IGVaultStore *store = [IGVaultStore sharedStore];
    __weak typeof(self) weakSelf = self;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Настройка VPS API"
                                                                   message:@"Укажи HTTPS адрес сервера и ключ доступа AV-..."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *weakAlert = alert;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"https://1-2-3-4.sslip.io";
        tf.text = store.apiBaseURL;
        tf.keyboardType = UIKeyboardTypeURL;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Ключ AV-XXXX-XXXX-XXXX";
        tf.text = store.accessKey;
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Подключить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        NSArray<UITextField *> *fields = weakAlert.textFields;
        NSString *u = fields.count > 0 ? (fields[0].text ?: @"") : @"";
        NSString *k = fields.count > 1 ? (fields[1].text ?: @"") : @"";
        [weakSelf restoreHostKeyWindow];
        if (u.length == 0 || k.length < 8) {
            [weakSelf emitToast:@"Нужны URL и ключ доступа"];
            return;
        }
        [store configureWithURL:u accessKey:k groupId:store.selectedGroupId groupName:store.selectedGroupName];
        [store syncWithCompletion:^(BOOL ok, NSString *msg) {
            (void)ok;
            [weakSelf reloadAllData];
            if (msg.length > 0) [weakSelf emitToast:msg];
        }];
    }]];
    [self presentAlert:alert];
}

- (void)tapPickGroup {
    IGVaultStore *store = [IGVaultStore sharedStore];
    if (!store.isConfigured) { [self emitToast:@"Сначала подключи VPS"]; return; }

    __weak typeof(self) weakSelf = self;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Выбрать группу трубки"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Все группы" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
        store.selectedGroupId = 0;
        store.selectedGroupName = @"Все группы";
        [store save];
        [store syncWithCompletion:^(BOOL ok, NSString *msg) {
            (void)ok;
            [weakSelf reloadAllData];
            if (msg.length > 0) [weakSelf emitToast:msg];
        }];
    }]];
    for (IGVaultGroup *g in store.groups) {
        NSString *lbl = [NSString stringWithFormat:@"%@ (%ld)", g.name, (long)g.total];
        [sheet addAction:[UIAlertAction actionWithTitle:lbl style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            (void)a;
            [weakSelf restoreHostKeyWindow];
            store.selectedGroupId = g.groupId;
            store.selectedGroupName = g.name;
            [store save];
            [store syncWithCompletion:^(BOOL ok, NSString *msg) {
                (void)ok;
                [weakSelf reloadAllData];
                if (msg.length > 0) [weakSelf emitToast:msg];
            }];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
    }]];
    [self presentAlert:sheet];
}

- (void)tapDisconnect {
    __weak typeof(self) weakSelf = self;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Отключить клон от VPS?"
                                                                   message:@"Локальный кэш и привязка на этом клоне будут очищены."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отключить" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        (void)a;
        [weakSelf restoreHostKeyWindow];
        [[IGVaultStore sharedStore] disconnect];
        [weakSelf reloadAllData];
        [weakSelf emitToast:@"Отключено"];
    }]];
    [self presentAlert:alert];
}

@end
