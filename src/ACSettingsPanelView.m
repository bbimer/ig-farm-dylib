//
//  ACSettingsPanelView.m
//  SimpleAutoClicker
//

#import "ACSettingsPanelView.h"
#import "IGIsolator.h"
#import "IGVaultStore.h"

@interface ACSettingsPanelView ()

@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UILabel *headerTitleLabel;
@property (nonatomic, strong) UIButton *closeBtn;
@property (nonatomic, strong) UISegmentedControl *tabControl;
@property (nonatomic, strong) UIScrollView *contentScrollView;
@property (nonatomic, strong) UIStackView *contentStack;
@property (nonatomic, assign) NSInteger selectedTab;

// Quick action editor overlay
@property (nonatomic, weak, nullable) UIView *activeEditorBackdrop;
@property (nonatomic, strong, nullable) ACActionItem *editingAction;
@property (nonatomic, weak, nullable) UILabel *editorDelayLabel;
@property (nonatomic, weak, nullable) UILabel *editorDurationLabel;
@property (nonatomic, weak, nullable) UILabel *editorRepeatLabel;

// Live labels for Tab 2 sliders
@property (nonatomic, weak, nullable) UILabel *globalIntervalLabel;
@property (nonatomic, weak, nullable) UILabel *timeJitterLabel;
@property (nonatomic, weak, nullable) UILabel *posJitterLabel;

@end

@implementation ACSettingsPanelView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _selectedTab = 0;

        self.layer.cornerRadius = 18.0;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.45;
        self.layer.shadowRadius = 16.0;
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
        _headerTitleLabel.font = [UIFont boldSystemFontOfSize:16];
        _headerTitleLabel.textColor = [UIColor whiteColor];
        _headerTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:_headerTitleLabel];

        _closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_closeBtn setTitle:@"✕" forState:UIControlStateNormal];
        [_closeBtn setTitleColor:[[UIColor whiteColor] colorWithAlphaComponent:0.85] forState:UIControlStateNormal];
        _closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:17];
        _closeBtn.translatesAutoresizingMaskIntoConstraints = NO;
        [_closeBtn addTarget:self action:@selector(tapClose) forControlEvents:UIControlEventTouchUpInside];
        [content addSubview:_closeBtn];

        _tabControl = [[UISegmentedControl alloc] initWithItems:@[@"Действия", @"Антидетект", @"Схемы"]];
        _tabControl.selectedSegmentIndex = 0;
        _tabControl.translatesAutoresizingMaskIntoConstraints = NO;
        [_tabControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor],
                                              NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium]}
                                   forState:UIControlStateNormal];
        [_tabControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor blackColor],
                                              NSFontAttributeName: [UIFont boldSystemFontOfSize:12.5]}
                                   forState:UIControlStateSelected];
        [_tabControl addTarget:self action:@selector(tabChanged:) forControlEvents:UIControlEventValueChanged];
        [content addSubview:_tabControl];

        _contentScrollView = [[UIScrollView alloc] init];
        _contentScrollView.translatesAutoresizingMaskIntoConstraints = NO;
        _contentScrollView.alwaysBounceVertical = YES;
        _contentScrollView.showsVerticalScrollIndicator = YES;
        [content addSubview:_contentScrollView];

        _contentStack = [[UIStackView alloc] init];
        _contentStack.axis = UILayoutConstraintAxisVertical;
        _contentStack.spacing = 12.0;
        _contentStack.alignment = UIStackViewAlignmentFill;
        _contentStack.translatesAutoresizingMaskIntoConstraints = NO;
        [_contentScrollView addSubview:_contentStack];

        [NSLayoutConstraint activateConstraints:@[
            [_headerTitleLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:14],
            [_headerTitleLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
            [_headerTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_closeBtn.leadingAnchor constant:-8],

            [_closeBtn.centerYAnchor constraintEqualToAnchor:_headerTitleLabel.centerYAnchor],
            [_closeBtn.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12],
            [_closeBtn.widthAnchor constraintEqualToConstant:32],
            [_closeBtn.heightAnchor constraintEqualToConstant:32],

            [_tabControl.topAnchor constraintEqualToAnchor:_headerTitleLabel.bottomAnchor constant:10],
            [_tabControl.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:14],
            [_tabControl.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-14],
            [_tabControl.heightAnchor constraintEqualToConstant:30],

            [_contentScrollView.topAnchor constraintEqualToAnchor:_tabControl.bottomAnchor constant:10],
            [_contentScrollView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
            [_contentScrollView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
            [_contentScrollView.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-10],

            [_contentStack.topAnchor constraintEqualToAnchor:_contentScrollView.topAnchor constant:4],
            [_contentStack.leadingAnchor constraintEqualToAnchor:_contentScrollView.leadingAnchor constant:14],
            [_contentStack.trailingAnchor constraintEqualToAnchor:_contentScrollView.trailingAnchor constant:-14],
            [_contentStack.bottomAnchor constraintEqualToAnchor:_contentScrollView.bottomAnchor constant:-14],
            [_contentStack.widthAnchor constraintEqualToAnchor:_contentScrollView.widthAnchor constant:-28],
        ]];
    }
    return self;
}

- (void)layoutForContainerSize:(CGSize)size {
    if (size.width <= 1.0 || size.height <= 1.0) return;
    BOOL isLandscape = size.width > size.height;
    CGFloat w = isLandscape ? MIN(size.width - 110.0, 440.0) : MIN(size.width - 36.0, 360.0);
    CGFloat h = isLandscape ? MIN(size.height - 44.0, 330.0) : MIN(size.height - 130.0, 520.0);
    self.frame = CGRectMake((size.width - w) * 0.5, (size.height - h) * 0.5, w, h);
}

- (void)tapClose {
    if (self.onCloseRequested) self.onCloseRequested();
}

- (void)tabChanged:(UISegmentedControl *)seg {
    self.selectedTab = seg.selectedSegmentIndex;
    [self reloadAllData];
}

- (void)notifyChanged {
    [[ACPresetStore sharedStore] save];
    if (self.onDataChanged) self.onDataChanged();
}

- (void)emitToast:(NSString *)msg {
    if (self.onShowToast) self.onShowToast(msg);
}

#pragma mark - Rebuild Content

- (void)reloadAllData {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    self.headerTitleLabel.text = [NSString stringWithFormat:@"IGFarm - %@", preset.name];

    for (UIView *sub in [self.contentStack.arrangedSubviews copy]) {
        [self.contentStack removeArrangedSubview:sub];
        [sub removeFromSuperview];
    }

    if (self.selectedTab == 0) {
        [self buildActionsTabForPreset:preset];
    } else if (self.selectedTab == 1) {
        [self buildTimingAntiDetectTabForPreset:preset];
    } else {
        [self buildPresetsTab];
    }
}

#pragma mark - UI Building Helpers

- (UIView *)makeCardContainer {
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.08];
    card.layer.cornerRadius = 12.0;
    return card;
}

- (UIButton *)makePillButton:(NSString *)title bgColor:(UIColor *)bg target:(id)target action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    btn.titleLabel.adjustsFontSizeToFitWidth = YES;
    btn.titleLabel.minimumScaleFactor = 0.76;
    btn.backgroundColor = bg;
    btn.layer.cornerRadius = 9.0;
    btn.contentEdgeInsets = UIEdgeInsetsMake(7, 8, 7, 8);
    [btn addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UILabel *)makeSectionCaption:(NSString *)text {
    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = text;
    lbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    lbl.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.65];
    return lbl;
}

#pragma mark - Tab 0: Actions List

- (void)buildActionsTabForPreset:(ACPreset *)preset {
    // Mode selector
    UISegmentedControl *modeSeg = [[UISegmentedControl alloc] initWithItems:@[@"По очереди", @"Мультитач"]];
    modeSeg.selectedSegmentIndex = (preset.executionMode == ACExecutionModeSimultaneous) ? 1 : 0;
    [modeSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor],
                                      NSFontAttributeName: [UIFont systemFontOfSize:12]}
                           forState:UIControlStateNormal];
    [modeSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor blackColor],
                                      NSFontAttributeName: [UIFont boldSystemFontOfSize:12]}
                           forState:UIControlStateSelected];
    [modeSeg addTarget:self action:@selector(executionModeChanged:) forControlEvents:UIControlEventValueChanged];
    [self.contentStack addArrangedSubview:modeSeg];

    // Quick add buttons row
    UIStackView *addRow = [[UIStackView alloc] init];
    addRow.axis = UILayoutConstraintAxisHorizontal;
    addRow.spacing = 10.0;
    addRow.distribution = UIStackViewDistributionFillEqually;

    UIButton *addTapBtn = [self makePillButton:@"+ Тап"
                                       bgColor:[UIColor colorWithRed:0.0 green:0.55 blue:0.85 alpha:0.9]
                                        target:self action:@selector(tapAddTapInPanel)];
    UIButton *addSwipeBtn = [self makePillButton:@"+ Свайп"
                                         bgColor:[UIColor colorWithRed:0.88 green:0.48 blue:0.05 alpha:0.9]
                                          target:self action:@selector(tapAddSwipeInPanel)];
    [addRow addArrangedSubview:addTapBtn];
    [addRow addArrangedSubview:addSwipeBtn];
    [self.contentStack addArrangedSubview:addRow];

    UILabel *hint = [self makeSectionCaption:@"Маркеры скрыты по умолчанию (иконка глаза на панели). Нажми на маркер для правки."];
    hint.numberOfLines = 0;
    [self.contentStack addArrangedSubview:hint];

    if (preset.actions.count == 0) {
        UILabel *empty = [[UILabel alloc] init];
        empty.text = @"Нет действий. Добавь тап или свайп выше.";
        empty.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.55];
        empty.font = [UIFont systemFontOfSize:13.5];
        empty.textAlignment = NSTextAlignmentCenter;
        empty.numberOfLines = 0;
        [self.contentStack addArrangedSubview:empty];
        return;
    }

    CGSize screenSize = self.superview ? self.superview.bounds.size : [UIScreen mainScreen].bounds.size;

    for (NSUInteger i = 0; i < preset.actions.count; i++) {
        ACActionItem *item = preset.actions[i];
        UIView *card = [self makeCardContainer];

        UIStackView *rowStack = [[UIStackView alloc] init];
        rowStack.axis = UILayoutConstraintAxisVertical;
        rowStack.spacing = 6.0;
        rowStack.translatesAutoresizingMaskIntoConstraints = NO;
        [card addSubview:rowStack];

        [NSLayoutConstraint activateConstraints:@[
            [rowStack.topAnchor constraintEqualToAnchor:card.topAnchor constant:10],
            [rowStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:10],
            [rowStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10],
            [rowStack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10],
        ]];

        // Top line: Title + Switch
        UIStackView *topLine = [[UIStackView alloc] init];
        topLine.axis = UILayoutConstraintAxisHorizontal;
        topLine.alignment = UIStackViewAlignmentCenter;
        topLine.spacing = 8.0;

        CGPoint sPt = [item startPointInSize:screenSize];
        NSString *coordText = nil;
        if (item.type == ACActionTypeSwipe) {
            CGPoint ePt = [item endPointInSize:screenSize];
            coordText = [NSString stringWithFormat:@"#%lu Свайп (%.0f,%.0f)->(%.0f,%.0f)",
                         (unsigned long)(i + 1), sPt.x, sPt.y, ePt.x, ePt.y];
        } else {
            coordText = [NSString stringWithFormat:@"#%lu Тап (%.0f, %.0f)",
                         (unsigned long)(i + 1), sPt.x, sPt.y];
        }

        UILabel *titleLbl = [[UILabel alloc] init];
        titleLbl.text = coordText;
        titleLbl.font = [UIFont boldSystemFontOfSize:13.5];
        titleLbl.textColor = (item.type == ACActionTypeSwipe)
            ? [UIColor colorWithRed:1.0 green:0.75 blue:0.3 alpha:1.0]
            : [UIColor colorWithRed:0.35 green:0.85 blue:1.0 alpha:1.0];
        [titleLbl setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = item.isEnabled;
        sw.tag = (NSInteger)i;
        sw.transform = CGAffineTransformMakeScale(0.78, 0.78);
        [sw addTarget:self action:@selector(actionSwitchToggled:) forControlEvents:UIControlEventValueChanged];

        [topLine addArrangedSubview:titleLbl];
        [topLine addArrangedSubview:sw];
        [rowStack addArrangedSubview:topLine];

        // Sub-info line
        NSString *delayDesc = item.postDelay > 0.0
            ? [NSString stringWithFormat:@"Пауза %.2fc", item.postDelay]
            : @"Пауза: глобальная";
        NSString *durDesc = (item.type == ACActionTypeSwipe)
            ? [NSString stringWithFormat:@"Свайп %.2fc", item.duration]
            : [NSString stringWithFormat:@"Удержание %.0fms", item.duration * 1000.0];
        UILabel *detailLbl = [[UILabel alloc] init];
        detailLbl.text = [NSString stringWithFormat:@"%@ | %@ | x%ld", delayDesc, durDesc, (long)item.repeatCount];
        detailLbl.font = [UIFont systemFontOfSize:11.5];
        detailLbl.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.7];
        [rowStack addArrangedSubview:detailLbl];

        // Action buttons line: Edit / Up / Down / Delete
        UIStackView *btnLine = [[UIStackView alloc] init];
        btnLine.axis = UILayoutConstraintAxisHorizontal;
        btnLine.spacing = 6.0;
        btnLine.distribution = UIStackViewDistributionFillEqually;

        UIButton *editBtn = [self makePillButton:@"Правка" bgColor:[[UIColor whiteColor] colorWithAlphaComponent:0.15] target:self action:@selector(actionEditTapped:)];
        editBtn.tag = (NSInteger)i;

        UIButton *upBtn = [self makePillButton:@"↑" bgColor:[[UIColor whiteColor] colorWithAlphaComponent:0.12] target:self action:@selector(actionMoveUpTapped:)];
        upBtn.tag = (NSInteger)i;
        upBtn.enabled = (i > 0);
        upBtn.alpha = (i > 0) ? 1.0 : 0.35;

        UIButton *downBtn = [self makePillButton:@"↓" bgColor:[[UIColor whiteColor] colorWithAlphaComponent:0.12] target:self action:@selector(actionMoveDownTapped:)];
        downBtn.tag = (NSInteger)i;
        downBtn.enabled = (i + 1 < preset.actions.count);
        downBtn.alpha = (i + 1 < preset.actions.count) ? 1.0 : 0.35;

        UIButton *delBtn = [self makePillButton:@"Удалить" bgColor:[UIColor colorWithRed:0.85 green:0.22 blue:0.22 alpha:0.82] target:self action:@selector(actionDeleteTapped:)];
        delBtn.tag = (NSInteger)i;

        [btnLine addArrangedSubview:editBtn];
        [btnLine addArrangedSubview:upBtn];
        [btnLine addArrangedSubview:downBtn];
        [btnLine addArrangedSubview:delBtn];
        [rowStack addArrangedSubview:btnLine];

        [self.contentStack addArrangedSubview:card];
    }
}

#pragma mark - Tab 1: Timing, Anti-Detection & Auto-Stop

- (void)buildTimingAntiDetectTabForPreset:(ACPreset *)preset {
    // 1. Global Interval
    UIView *intervalCard = [self makeCardContainer];
    UIStackView *iStack = [self installStackInCard:intervalCard];

    UILabel *iLbl = [[UILabel alloc] init];
    iLbl.text = [NSString stringWithFormat:@"Базовый интервал: %.2f сек (%.0f ms)", preset.globalInterval, preset.globalInterval * 1000.0];
    iLbl.font = [UIFont boldSystemFontOfSize:13.5];
    iLbl.textColor = [UIColor whiteColor];
    self.globalIntervalLabel = iLbl;
    [iStack addArrangedSubview:iLbl];

    UISlider *iSlider = [[UISlider alloc] init];
    iSlider.minimumValue = 0.03;
    iSlider.maximumValue = 3.0;
    iSlider.value = (float)MIN(3.0, preset.globalInterval);
    [iSlider addTarget:self action:@selector(globalIntervalChanged:) forControlEvents:UIControlEventValueChanged];
    [iStack addArrangedSubview:iSlider];

    // Quick interval preset chips
    UIStackView *chipRow = [[UIStackView alloc] init];
    chipRow.axis = UILayoutConstraintAxisHorizontal;
    chipRow.spacing = 6.0;
    chipRow.distribution = UIStackViewDistributionFillEqually;
    NSArray<NSNumber *> *quickMs = @[@50, @100, @300, @1000];
    for (NSNumber *ms in quickMs) {
        NSString *title = ms.integerValue >= 1000 ? @"1.0s" : [NSString stringWithFormat:@"%ldms", (long)ms.integerValue];
        UIButton *chip = [self makePillButton:title bgColor:[[UIColor whiteColor] colorWithAlphaComponent:0.14] target:self action:@selector(quickIntervalTapped:)];
        chip.tag = ms.integerValue;
        [chipRow addArrangedSubview:chip];
    }
    [iStack addArrangedSubview:chipRow];
    [self.contentStack addArrangedSubview:intervalCard];

    // 2. Anti-Detection Jitter Card
    UIView *jitterCard = [self makeCardContainer];
    UIStackView *jStack = [self installStackInCard:jitterCard];

    UILabel *tLbl = [[UILabel alloc] init];
    tLbl.text = [NSString stringWithFormat:@"Разброс пауз: ±%.0f%%", preset.timeJitterPercent * 100.0];
    tLbl.font = [UIFont boldSystemFontOfSize:13.5];
    tLbl.textColor = [UIColor whiteColor];
    self.timeJitterLabel = tLbl;
    [jStack addArrangedSubview:tLbl];

    UISlider *tSlider = [[UISlider alloc] init];
    tSlider.minimumValue = 0.0;
    tSlider.maximumValue = 0.5;
    tSlider.value = (float)preset.timeJitterPercent;
    [tSlider addTarget:self action:@selector(timeJitterChanged:) forControlEvents:UIControlEventValueChanged];
    [jStack addArrangedSubview:tSlider];

    UILabel *pLbl = [[UILabel alloc] init];
    pLbl.text = [NSString stringWithFormat:@"Разброс координат: ±%.1f pt", preset.positionJitterRadius];
    pLbl.font = [UIFont boldSystemFontOfSize:13.5];
    pLbl.textColor = [UIColor whiteColor];
    self.posJitterLabel = pLbl;
    [jStack addArrangedSubview:pLbl];

    UISlider *pSlider = [[UISlider alloc] init];
    pSlider.minimumValue = 0.0;
    pSlider.maximumValue = 25.0;
    pSlider.value = (float)preset.positionJitterRadius;
    [pSlider addTarget:self action:@selector(posJitterChanged:) forControlEvents:UIControlEventValueChanged];
    [jStack addArrangedSubview:pSlider];

    [self.contentStack addArrangedSubview:jitterCard];

    // 3. Auto-Stop Limits Card
    UIView *stopCard = [self makeCardContainer];
    UIStackView *sStack = [self installStackInCard:stopCard];

    UILabel *cycLbl = [[UILabel alloc] init];
    cycLbl.text = preset.maxCycles > 0
        ? [NSString stringWithFormat:@"Лимит циклов: %ld", (long)preset.maxCycles]
        : @"Лимит циклов: без лимита";
    cycLbl.font = [UIFont boldSystemFontOfSize:13.5];
    cycLbl.textColor = [UIColor whiteColor];
    [sStack addArrangedSubview:cycLbl];

    UIStackView *cycRow = [[UIStackView alloc] init];
    cycRow.axis = UILayoutConstraintAxisHorizontal;
    cycRow.spacing = 6.0;
    cycRow.distribution = UIStackViewDistributionFillEqually;
    for (NSNumber *val in @[@0, @20, @100, @500]) {
        BOOL active = (preset.maxCycles == val.integerValue);
        NSString *t = val.integerValue == 0 ? @"Нет" : [NSString stringWithFormat:@"%ld", (long)val.integerValue];
        UIColor *bg = active ? [UIColor colorWithRed:0.0 green:0.55 blue:0.85 alpha:0.95] : [[UIColor whiteColor] colorWithAlphaComponent:0.14];
        UIButton *b = [self makePillButton:t bgColor:bg target:self action:@selector(maxCyclesChipTapped:)];
        b.tag = val.integerValue;
        [cycRow addArrangedSubview:b];
    }
    [sStack addArrangedSubview:cycRow];

    UILabel *durLbl = [[UILabel alloc] init];
    durLbl.text = preset.maxDurationSeconds > 0
        ? [NSString stringWithFormat:@"Автостоп по таймеру: %.0f сек", preset.maxDurationSeconds]
        : @"Автостоп по таймеру: выкл";
    durLbl.font = [UIFont boldSystemFontOfSize:13.5];
    durLbl.textColor = [UIColor whiteColor];
    [sStack addArrangedSubview:durLbl];

    UIStackView *durRow = [[UIStackView alloc] init];
    durRow.axis = UILayoutConstraintAxisHorizontal;
    durRow.spacing = 6.0;
    durRow.distribution = UIStackViewDistributionFillEqually;
    for (NSNumber *sec in @[@0, @300, @600, @900]) {
        BOOL active = ((NSInteger)llround(preset.maxDurationSeconds) == sec.integerValue);
        NSString *t = sec.integerValue == 0 ? @"Выкл" : [NSString stringWithFormat:@"%ldм", (long)(sec.integerValue / 60)];
        UIColor *bg = active ? [UIColor colorWithRed:0.0 green:0.55 blue:0.85 alpha:0.95] : [[UIColor whiteColor] colorWithAlphaComponent:0.14];
        UIButton *b = [self makePillButton:t bgColor:bg target:self action:@selector(maxDurationChipTapped:)];
        b.tag = sec.integerValue;
        [durRow addArrangedSubview:b];
    }
    [sStack addArrangedSubview:durRow];

    // Ripple visual toggle
    UIStackView *ripRow = [[UIStackView alloc] init];
    ripRow.axis = UILayoutConstraintAxisHorizontal;
    ripRow.alignment = UIStackViewAlignmentCenter;
    UILabel *ripLbl = [[UILabel alloc] init];
    ripLbl.text = @"Подсветка касаний";
    ripLbl.font = [UIFont systemFontOfSize:13.5];
    ripLbl.textColor = [UIColor whiteColor];
    UISwitch *ripSw = [[UISwitch alloc] init];
    ripSw.on = preset.showClickRipple;
    ripSw.transform = CGAffineTransformMakeScale(0.8, 0.8);
    [ripSw addTarget:self action:@selector(rippleSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    [ripRow addArrangedSubview:ripLbl];
    [ripRow addArrangedSubview:ripSw];
    [sStack addArrangedSubview:ripRow];

    [self.contentStack addArrangedSubview:stopCard];
}

#pragma mark - Tab 2: Multi-Preset Management

- (void)buildPresetsTab {
    ACPresetStore *store = [ACPresetStore sharedStore];

    // Isolation status card
    UIView *isoCard = [self makeCardContainer];
    isoCard.layer.borderWidth = 1.0;
    isoCard.layer.borderColor = [UIColor colorWithRed:0.18 green:0.78 blue:0.42 alpha:0.55].CGColor;
    UIStackView *isoStack = [self installStackInCard:isoCard];
    isoStack.spacing = 4.0;

    UILabel *isoTitle = [[UILabel alloc] init];
    isoTitle.text = [NSString stringWithFormat:@"Изоляция клона: %@ (Keychain: %@)",
                     [IGIsolator isActive] ? @"ON" : @"OFF",
                     [IGIsolator keychainModeLabel]];
    isoTitle.font = [UIFont boldSystemFontOfSize:13];
    isoTitle.textColor = [UIColor colorWithRed:0.30 green:0.88 blue:0.50 alpha:1.0];
    [isoStack addArrangedSubview:isoTitle];

    UILabel *isoMeta = [[UILabel alloc] init];
    isoMeta.numberOfLines = 0;
    isoMeta.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    isoMeta.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.78];
    NSString *idfvShort = [IGIsolator isolatedIDFVString].length >= 13
        ? [[IGIsolator isolatedIDFVString] substringToIndex:13]
        : [IGIsolator isolatedIDFVString];
    isoMeta.text = [NSString stringWithFormat:@"Bundle: %@\nInstall ID: %@ | Hooks: %lu\nIDFV: %@...\n%@",
                    [IGIsolator bundleId],
                    [IGIsolator installId],
                    (unsigned long)[IGIsolator patchedKeychainSlots],
                    idfvShort,
                    [IGIsolator secTelemetrySummary]];
    [isoStack addArrangedSubview:isoMeta];

    // Live diagnostic toggles (apply on app restart, no IPA re-sign needed)
    NSArray<NSDictionary *> *isoToggles = @[
        @{@"title": @"Keychain SandboxVault", @"on": @([IGIsolator isKeychainEnabled]), @"tag": @1},
        @{@"title": @"AppGroup / Suite изоляция", @"on": @([IGIsolator isAppGroupEnabled]), @"tag": @2},
        @{@"title": @"Уникальный IDFV", @"on": @([IGIsolator isIDFVEnabled]), @"tag": @3},
        @{@"title": @"CloudKit фикс", @"on": @([IGIsolator isCloudKitGuardEnabled]), @"tag": @4},
    ];
    for (NSDictionary *row in isoToggles) {
        UIStackView *tRow = [[UIStackView alloc] init];
        tRow.axis = UILayoutConstraintAxisHorizontal;
        tRow.alignment = UIStackViewAlignmentCenter;
        UILabel *tLbl = [[UILabel alloc] init];
        tLbl.text = row[@"title"];
        tLbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        tLbl.textColor = [UIColor whiteColor];
        UISwitch *tSw = [[UISwitch alloc] init];
        tSw.on = [row[@"on"] boolValue];
        tSw.tag = [row[@"tag"] integerValue];
        tSw.transform = CGAffineTransformMakeScale(0.74, 0.74);
        [tSw addTarget:self action:@selector(isoLayerSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        [tRow addArrangedSubview:tLbl];
        [tRow addArrangedSubview:tSw];
        [isoStack addArrangedSubview:tRow];
    }

    [self.contentStack addArrangedSubview:isoCard];

    // Create / Import / Export buttons
    UIStackView *topBtns = [[UIStackView alloc] init];
    topBtns.axis = UILayoutConstraintAxisHorizontal;
    topBtns.spacing = 8.0;
    topBtns.distribution = UIStackViewDistributionFillEqually;

    UIButton *newBtn = [self makePillButton:@"+ Новая" bgColor:[UIColor colorWithRed:0.18 green:0.68 blue:0.32 alpha:0.9] target:self action:@selector(createPresetTapped)];
    UIButton *exportBtn = [self makePillButton:@"Экспорт" bgColor:[[UIColor whiteColor] colorWithAlphaComponent:0.16] target:self action:@selector(exportActivePresetTapped)];
    UIButton *importBtn = [self makePillButton:@"Импорт" bgColor:[[UIColor whiteColor] colorWithAlphaComponent:0.16] target:self action:@selector(importPresetTapped)];
    [topBtns addArrangedSubview:newBtn];
    [topBtns addArrangedSubview:exportBtn];
    [topBtns addArrangedSubview:importBtn];
    [self.contentStack addArrangedSubview:topBtns];

    UIButton *cloudPushBtn = [self makePillButton:@"Раздать мои схемы на все клоны (VPS)"
                                          bgColor:[UIColor colorWithRed:0.45 green:0.25 blue:0.78 alpha:0.92]
                                           target:self action:@selector(pushPresetsToCloudTapped)];
    [self.contentStack addArrangedSubview:cloudPushBtn];

    UILabel *cap = [self makeSectionCaption:[NSString stringWithFormat:@"Сохранено схем: %lu (изолировано по Bundle ID)", (unsigned long)store.presets.count]];
    cap.numberOfLines = 0;
    [self.contentStack addArrangedSubview:cap];

    for (NSUInteger i = 0; i < store.presets.count; i++) {
        ACPreset *p = store.presets[i];
        BOOL isActive = [p.presetId isEqualToString:store.activePreset.presetId];

        UIView *card = [self makeCardContainer];
        if (isActive) {
            card.layer.borderWidth = 1.2;
            card.layer.borderColor = [UIColor colorWithRed:0.0 green:0.75 blue:1.0 alpha:0.85].CGColor;
        }
        UIStackView *pStack = [self installStackInCard:card];

        UILabel *nameLbl = [[UILabel alloc] init];
        nameLbl.text = [NSString stringWithFormat:@"%@%@ (%lu)", isActive ? @"[ON] " : @"", p.name, (unsigned long)p.actions.count];
        nameLbl.font = [UIFont boldSystemFontOfSize:14];
        nameLbl.textColor = isActive ? [UIColor colorWithRed:0.35 green:0.85 blue:1.0 alpha:1.0] : [UIColor whiteColor];
        [pStack addArrangedSubview:nameLbl];

        UILabel *metaLbl = [[UILabel alloc] init];
        metaLbl.text = [NSString stringWithFormat:@"Таймер %.0fc | Разброс ±%.0f%% | ±%.0fpt",
                        p.maxDurationSeconds, p.timeJitterPercent * 100.0, p.positionJitterRadius];
        metaLbl.font = [UIFont systemFontOfSize:11.5];
        metaLbl.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.65];
        [pStack addArrangedSubview:metaLbl];

        UIStackView *btnRow = [[UIStackView alloc] init];
        btnRow.axis = UILayoutConstraintAxisHorizontal;
        btnRow.spacing = 6.0;
        btnRow.distribution = UIStackViewDistributionFillEqually;

        UIButton *useBtn = [self makePillButton:isActive ? @"Вкл" : @"Взять"
                                        bgColor:isActive ? [[UIColor whiteColor] colorWithAlphaComponent:0.12] : [UIColor colorWithRed:0.0 green:0.55 blue:0.85 alpha:0.9]
                                         target:self action:@selector(selectPresetTapped:)];
        useBtn.tag = (NSInteger)i;
        useBtn.enabled = !isActive;

        UIButton *renBtn = [self makePillButton:@"Имя" bgColor:[[UIColor whiteColor] colorWithAlphaComponent:0.14] target:self action:@selector(renamePresetTapped:)];
        renBtn.tag = (NSInteger)i;

        UIButton *dupBtn = [self makePillButton:@"Копия" bgColor:[[UIColor whiteColor] colorWithAlphaComponent:0.14] target:self action:@selector(duplicatePresetTapped:)];
        dupBtn.tag = (NSInteger)i;

        UIButton *delBtn = [self makePillButton:@"Удал." bgColor:[UIColor colorWithRed:0.85 green:0.22 blue:0.22 alpha:0.8] target:self action:@selector(deletePresetTapped:)];
        delBtn.tag = (NSInteger)i;
        delBtn.enabled = (store.presets.count > 1);
        delBtn.alpha = (store.presets.count > 1) ? 1.0 : 0.35;

        [btnRow addArrangedSubview:useBtn];
        [btnRow addArrangedSubview:renBtn];
        [btnRow addArrangedSubview:dupBtn];
        [btnRow addArrangedSubview:delBtn];
        [pStack addArrangedSubview:btnRow];

        [self.contentStack addArrangedSubview:card];
    }
}

- (UIStackView *)installStackInCard:(UIView *)card {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12],
    ]];
    return stack;
}

#pragma mark - Tab 0 Handlers

- (void)executionModeChanged:(UISegmentedControl *)seg {
    [ACPresetStore sharedStore].activePreset.executionMode = (seg.selectedSegmentIndex == 1)
        ? ACExecutionModeSimultaneous : ACExecutionModeSequential;
    [self notifyChanged];
}

- (void)tapAddTapInPanel {
    if (self.onAddTapRequested) self.onAddTapRequested();
}

- (void)tapAddSwipeInPanel {
    if (self.onAddSwipeRequested) self.onAddSwipeRequested();
}

- (void)actionSwitchToggled:(UISwitch *)sw {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    if (sw.tag >= 0 && sw.tag < (NSInteger)preset.actions.count) {
        preset.actions[sw.tag].isEnabled = sw.isOn;
        [self notifyChanged];
    }
}

- (void)actionEditTapped:(UIButton *)btn {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    if (btn.tag >= 0 && btn.tag < (NSInteger)preset.actions.count && self.superview) {
        [self presentQuickEditorForAction:preset.actions[btn.tag] index:btn.tag + 1 inContainer:self.superview];
    }
}

- (void)actionMoveUpTapped:(UIButton *)btn {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    NSInteger idx = btn.tag;
    if (idx > 0 && idx < (NSInteger)preset.actions.count) {
        [preset.actions exchangeObjectAtIndex:idx withObjectAtIndex:idx - 1];
        [self notifyChanged];
        [self reloadAllData];
    }
}

- (void)actionMoveDownTapped:(UIButton *)btn {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    NSInteger idx = btn.tag;
    if (idx >= 0 && idx + 1 < (NSInteger)preset.actions.count) {
        [preset.actions exchangeObjectAtIndex:idx withObjectAtIndex:idx + 1];
        [self notifyChanged];
        [self reloadAllData];
    }
}

- (void)actionDeleteTapped:(UIButton *)btn {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    if (btn.tag >= 0 && btn.tag < (NSInteger)preset.actions.count) {
        [preset.actions removeObjectAtIndex:btn.tag];
        [self notifyChanged];
        [self reloadAllData];
    }
}

#pragma mark - Tab 1 Handlers

- (void)globalIntervalChanged:(UISlider *)slider {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    preset.globalInterval = slider.value;
    self.globalIntervalLabel.text = [NSString stringWithFormat:@"Базовый интервал: %.2f сек (%.0f ms)", preset.globalInterval, preset.globalInterval * 1000.0];
    [self notifyChanged];
}

- (void)quickIntervalTapped:(UIButton *)btn {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    preset.globalInterval = (double)btn.tag / 1000.0;
    [self notifyChanged];
    [self reloadAllData];
}

- (void)timeJitterChanged:(UISlider *)slider {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    preset.timeJitterPercent = slider.value;
    self.timeJitterLabel.text = [NSString stringWithFormat:@"Разброс пауз: ±%.0f%%", preset.timeJitterPercent * 100.0];
    [self notifyChanged];
}

- (void)posJitterChanged:(UISlider *)slider {
    ACPreset *preset = [ACPresetStore sharedStore].activePreset;
    preset.positionJitterRadius = slider.value;
    self.posJitterLabel.text = [NSString stringWithFormat:@"Разброс координат: ±%.1f pt", preset.positionJitterRadius];
    [self notifyChanged];
}

- (void)maxCyclesChipTapped:(UIButton *)btn {
    [ACPresetStore sharedStore].activePreset.maxCycles = btn.tag;
    [self notifyChanged];
    [self reloadAllData];
}

- (void)maxDurationChipTapped:(UIButton *)btn {
    [ACPresetStore sharedStore].activePreset.maxDurationSeconds = (NSTimeInterval)btn.tag;
    [self notifyChanged];
    [self reloadAllData];
}

- (void)rippleSwitchChanged:(UISwitch *)sw {
    [ACPresetStore sharedStore].activePreset.showClickRipple = sw.isOn;
    [self notifyChanged];
}

#pragma mark - Tab 2 Handlers

- (void)promptForTextWithTitle:(NSString *)title
                   placeholder:(NSString *)placeholder
                   initialText:(NSString *)initialText
                    completion:(void (^)(NSString *text))completion {
    if (!self.presenterViewController) {
        if (completion) completion(initialText.length > 0 ? initialText : @"Новая схема");
        return;
    }

    UIWindow *previousKey = nil;
    UIWindow *overlayWin = self.window;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow && w != overlayWin) {
                    previousKey = w;
                    break;
                }
            }
        }
    }

    // Temporarily make overlay window key so keyboard input works cleanly inside UIAlertController
    [overlayWin makeKeyWindow];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = placeholder;
        tf.text = initialText;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];

    void (^restoreKey)(void) = ^{
        if (previousKey) {
            [previousKey makeKeyWindow];
        }
    };

    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        restoreKey();
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"ОК" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *val = alert.textFields.firstObject.text ?: @"";
        restoreKey();
        if (completion) completion(val);
    }]];

    [self.presenterViewController presentViewController:alert animated:YES completion:nil];
}

- (void)createPresetTapped {
    __weak typeof(self) weakSelf = self;
    NSString *suggested = [NSString stringWithFormat:@"Схема %lu", (unsigned long)([ACPresetStore sharedStore].presets.count + 1)];
    [self promptForTextWithTitle:@"Новая схема" placeholder:@"Название схемы" initialText:suggested completion:^(NSString *text) {
        [[ACPresetStore sharedStore] createPresetWithName:text];
        [weakSelf notifyChanged];
        [weakSelf reloadAllData];
        [weakSelf emitToast:[NSString stringWithFormat:@"Создана схема: %@", [ACPresetStore sharedStore].activePreset.name]];
    }];
}

- (void)selectPresetTapped:(UIButton *)btn {
    ACPresetStore *store = [ACPresetStore sharedStore];
    if (btn.tag >= 0 && btn.tag < (NSInteger)store.presets.count) {
        [store selectPreset:store.presets[btn.tag]];
        [self notifyChanged];
        [self reloadAllData];
        [self emitToast:[NSString stringWithFormat:@"Активна: %@", store.activePreset.name]];
    }
}

- (void)renamePresetTapped:(UIButton *)btn {
    ACPresetStore *store = [ACPresetStore sharedStore];
    if (btn.tag < 0 || btn.tag >= (NSInteger)store.presets.count) return;
    ACPreset *target = store.presets[btn.tag];
    __weak typeof(self) weakSelf = self;
    [self promptForTextWithTitle:@"Переименовать" placeholder:@"Новое название" initialText:target.name completion:^(NSString *text) {
        [store renamePreset:target toName:text];
        [weakSelf notifyChanged];
        [weakSelf reloadAllData];
    }];
}

- (void)duplicatePresetTapped:(UIButton *)btn {
    ACPresetStore *store = [ACPresetStore sharedStore];
    if (btn.tag >= 0 && btn.tag < (NSInteger)store.presets.count) {
        ACPreset *copy = [store duplicatePreset:store.presets[btn.tag]];
        [self notifyChanged];
        [self reloadAllData];
        [self emitToast:[NSString stringWithFormat:@"Копия: %@", copy.name]];
    }
}

- (void)deletePresetTapped:(UIButton *)btn {
    ACPresetStore *store = [ACPresetStore sharedStore];
    if (btn.tag >= 0 && btn.tag < (NSInteger)store.presets.count) {
        if ([store deletePreset:store.presets[btn.tag]]) {
            [self notifyChanged];
            [self reloadAllData];
            [self emitToast:@"Схема удалена"];
        }
    }
}

- (void)exportActivePresetTapped {
    ACPresetStore *store = [ACPresetStore sharedStore];
    NSString *json = [store exportPresetToJSONString:store.activePreset];
    if (json.length > 0) {
        [UIPasteboard generalPasteboard].string = json;
        [self emitToast:@"JSON скопирован в буфер"];
    } else {
        [self emitToast:@"Ошибка экспорта"];
    }
}

- (void)importPresetTapped {
    NSString *clip = [UIPasteboard generalPasteboard].string;
    NSError *err = nil;
    ACPreset *imported = [[ACPresetStore sharedStore] importPresetFromJSONString:clip error:&err];
    if (imported) {
        [self notifyChanged];
        [self reloadAllData];
        [self emitToast:[NSString stringWithFormat:@"Импортировано: %@", imported.name]];
    } else {
        // Fallback: try Master JSON bundle format (clicker_presets / captions / accounts)
        __weak typeof(self) weakSelf = self;
        [[IGVaultStore sharedStore] importMasterConfigJSON:clip completion:^(BOOL ok, NSString *msg) {
            if (ok) {
                [weakSelf notifyChanged];
                [weakSelf reloadAllData];
            }
            [weakSelf emitToast:msg ?: (err.localizedDescription ?: @"В буфере нет валидного JSON")];
        }];
    }
}

- (void)pushPresetsToCloudTapped {
    __weak typeof(self) weakSelf = self;
    [[IGVaultStore sharedStore] pushLocalClickerPresetsToCloudWithCompletion:^(BOOL ok, NSString *msg) {
        (void)ok;
        if (msg.length > 0) [weakSelf emitToast:msg];
    }];
}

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

#pragma mark - Quick Marker Editor Modal

- (void)presentQuickEditorForAction:(ACActionItem *)action index:(NSInteger)displayIndex inContainer:(UIView *)container {
    [self dismissQuickEditor];
    self.editingAction = action;

    UIView *backdrop = [[UIView alloc] initWithFrame:container.bounds];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
    [container addSubview:backdrop];
    self.activeEditorBackdrop = backdrop;

    UIButton *dismissBgBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    dismissBgBtn.frame = backdrop.bounds;
    dismissBgBtn.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [dismissBgBtn addTarget:self action:@selector(dismissQuickEditor) forControlEvents:UIControlEventTouchUpInside];
    [backdrop addSubview:dismissBgBtn];

    CGFloat w = MIN(container.bounds.size.width - 44.0, 320.0);
    CGFloat h = 300.0;
    UIView *modal = [[UIView alloc] initWithFrame:CGRectMake((container.bounds.size.width - w) * 0.5,
                                                             (container.bounds.size.height - h) * 0.5,
                                                             w, h)];
    modal.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                             UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    modal.backgroundColor = [UIColor colorWithRed:0.12 green:0.13 blue:0.16 alpha:0.96];
    modal.layer.cornerRadius = 16.0;
    modal.layer.borderWidth = 1.0;
    modal.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.18].CGColor;
    [backdrop addSubview:modal];

    UIStackView *stack = [self installStackInCard:modal];
    stack.spacing = 10.0;

    // Header
    UIStackView *hdr = [[UIStackView alloc] init];
    hdr.axis = UILayoutConstraintAxisHorizontal;
    hdr.alignment = UIStackViewAlignmentCenter;

    UILabel *title = [[UILabel alloc] init];
    title.text = [NSString stringWithFormat:@"#%ld %@", (long)displayIndex,
                  action.type == ACActionTypeSwipe ? @"Свайп" : @"Тап"];
    title.font = [UIFont boldSystemFontOfSize:15.5];
    title.textColor = [UIColor whiteColor];

    UISwitch *enSw = [[UISwitch alloc] init];
    enSw.on = action.isEnabled;
    enSw.transform = CGAffineTransformMakeScale(0.82, 0.82);
    [enSw addTarget:self action:@selector(editorEnableChanged:) forControlEvents:UIControlEventValueChanged];

    [hdr addArrangedSubview:title];
    [hdr addArrangedSubview:enSw];
    [stack addArrangedSubview:hdr];

    // Post delay
    UILabel *dLbl = [[UILabel alloc] init];
    dLbl.font = [UIFont systemFontOfSize:13];
    dLbl.textColor = [UIColor whiteColor];
    dLbl.text = action.postDelay > 0.0
        ? [NSString stringWithFormat:@"Пауза после шага: %.2f сек", action.postDelay]
        : @"Пауза после шага: глобальная";
    self.editorDelayLabel = dLbl;
    [stack addArrangedSubview:dLbl];

    UISlider *dSlider = [[UISlider alloc] init];
    dSlider.minimumValue = 0.0;
    dSlider.maximumValue = 20.0;
    dSlider.value = (float)MIN(20.0, action.postDelay);
    [dSlider addTarget:self action:@selector(editorDelayChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:dSlider];

    // Duration (press hold or swipe speed)
    UILabel *durLbl = [[UILabel alloc] init];
    durLbl.font = [UIFont systemFontOfSize:13];
    durLbl.textColor = [UIColor whiteColor];
    durLbl.text = (action.type == ACActionTypeSwipe)
        ? [NSString stringWithFormat:@"Длительность свайпа: %.2f сек", action.duration]
        : [NSString stringWithFormat:@"Удержание тапа: %.0f ms", action.duration * 1000.0];
    self.editorDurationLabel = durLbl;
    [stack addArrangedSubview:durLbl];

    UISlider *durSlider = [[UISlider alloc] init];
    if (action.type == ACActionTypeSwipe) {
        durSlider.minimumValue = 0.10;
        durSlider.maximumValue = 2.00;
    } else {
        durSlider.minimumValue = 0.02;
        durSlider.maximumValue = 1.00;
    }
    durSlider.value = (float)action.duration;
    [durSlider addTarget:self action:@selector(editorDurationChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:durSlider];

    // Repeat count row
    UIStackView *repRow = [[UIStackView alloc] init];
    repRow.axis = UILayoutConstraintAxisHorizontal;
    repRow.alignment = UIStackViewAlignmentCenter;

    UILabel *rLbl = [[UILabel alloc] init];
    rLbl.font = [UIFont systemFontOfSize:13];
    rLbl.textColor = [UIColor whiteColor];
    rLbl.text = [NSString stringWithFormat:@"Повторов за цикл: %ld", (long)action.repeatCount];
    self.editorRepeatLabel = rLbl;

    UIStepper *stepper = [[UIStepper alloc] init];
    stepper.minimumValue = 1;
    stepper.maximumValue = 20;
    stepper.value = (double)action.repeatCount;
    [stepper addTarget:self action:@selector(editorRepeatChanged:) forControlEvents:UIControlEventValueChanged];

    [repRow addArrangedSubview:rLbl];
    [repRow addArrangedSubview:stepper];
    [stack addArrangedSubview:repRow];

    // Bottom buttons: Delete & Done
    UIStackView *footer = [[UIStackView alloc] init];
    footer.axis = UILayoutConstraintAxisHorizontal;
    footer.spacing = 10.0;
    footer.distribution = UIStackViewDistributionFillEqually;

    UIButton *delBtn = [self makePillButton:@"Удалить" bgColor:[UIColor colorWithRed:0.85 green:0.22 blue:0.22 alpha:0.9] target:self action:@selector(editorDeleteTapped)];
    UIButton *okBtn = [self makePillButton:@"Готово" bgColor:[UIColor colorWithRed:0.0 green:0.55 blue:0.85 alpha:0.95] target:self action:@selector(dismissQuickEditor)];
    [footer addArrangedSubview:delBtn];
    [footer addArrangedSubview:okBtn];
    [stack addArrangedSubview:footer];
}

- (void)editorEnableChanged:(UISwitch *)sw {
    if (!self.editingAction) return;
    self.editingAction.isEnabled = sw.isOn;
    [self notifyChanged];
    [self reloadAllData];
}

- (void)editorDelayChanged:(UISlider *)slider {
    if (!self.editingAction) return;
    // Snap values < 0.03 back to 0 (inherit global)
    self.editingAction.postDelay = (slider.value < 0.03) ? 0.0 : slider.value;
    self.editorDelayLabel.text = self.editingAction.postDelay > 0.0
        ? [NSString stringWithFormat:@"Пауза после шага: %.2f сек", self.editingAction.postDelay]
        : @"Пауза после шага: глобальная";
    [self notifyChanged];
    [self reloadAllData];
}

- (void)editorDurationChanged:(UISlider *)slider {
    if (!self.editingAction) return;
    self.editingAction.duration = slider.value;
    self.editorDurationLabel.text = (self.editingAction.type == ACActionTypeSwipe)
        ? [NSString stringWithFormat:@"Длительность свайпа: %.2f сек", self.editingAction.duration]
        : [NSString stringWithFormat:@"Удержание тапа: %.0f ms", self.editingAction.duration * 1000.0];
    [self notifyChanged];
    [self reloadAllData];
}

- (void)editorRepeatChanged:(UIStepper *)stepper {
    if (!self.editingAction) return;
    self.editingAction.repeatCount = (NSInteger)stepper.value;
    self.editorRepeatLabel.text = [NSString stringWithFormat:@"Повторов за цикл: %ld", (long)self.editingAction.repeatCount];
    [self notifyChanged];
    [self reloadAllData];
}

- (void)editorDeleteTapped {
    if (self.editingAction) {
        [[ACPresetStore sharedStore].activePreset.actions removeObject:self.editingAction];
        [self notifyChanged];
        [self reloadAllData];
    }
    [self dismissQuickEditor];
}

- (void)dismissQuickEditor {
    [self.activeEditorBackdrop removeFromSuperview];
    self.activeEditorBackdrop = nil;
    self.editingAction = nil;
}

@end
