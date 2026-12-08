// settings_view.mm —— 照搬截图那套 UIKit 设置页（不是 ImGui，是原生控件）
// 原版三个工厂方法：createToggleSettingWithTitle:key:defaultValue:
//                  createSliderSettingWithTitle:key:defaultValue:min:max:
//                  createSegmentedControlSettingWithTitle:key:defaultValue:options:
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include "settings.h"

ESPConfig g_cfg;

// App 侧的默认值初始化
__attribute__((constructor))
static void qbl_cfg_init(void) { ESPConfigDefaults(&g_cfg); }

// ---------------------------------------------------------------- 基类
@interface ESPRow : UIView
@end

@interface ESPToggleRow : ESPRow {
    UISwitch*        _sw;
    UILabel*         _label;
    void (^_onChange)(BOOL);
}
- (instancetype)initWithTitle:(NSString*)title on:(BOOL)on onChange:(void (^)(BOOL))cb;
@end

@interface ESPSliderRow : ESPRow {
    UISlider* _sl;
    UILabel*  _label;
    NSString* _fmt;
}
- (instancetype)initWithTitle:(NSString*)title
                        value:(float)value min:(float)min max:(float)max
                     onChange:(void (^)(float))cb;
@end

@interface ESPSegmentRow : ESPRow {
    UISegmentedControl* _seg;
    UILabel*            _label;
}
- (instancetype)initWithTitle:(NSString*)title
                      options:(NSArray<NSString*>*)options
                     selected:(NSInteger)idx
                     onChange:(void (^)(NSInteger))cb;
@end

@implementation ESPRow
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) self.backgroundColor = [UIColor clearColor];
    return self;
}
@end

@implementation ESPToggleRow
- (instancetype)initWithTitle:(NSString*)title on:(BOOL)on onChange:(void (^)(BOOL))cb {
    if ((self = [super initWithFrame:CGRectMake(0, 0, 0, 0)])) {
        _onChange = [cb copy];
        _label = [UILabel new];
        _label.text = title;
        _label.textColor = UIColor.whiteColor;
        _label.font = [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
        [_label sizeToFit];
        [self addSubview:_label];

        _sw = [UISwitch new];
        _sw.onTintColor = [UIColor colorWithRed:0.11 green:0.45 blue:0.94 alpha:1];
        _sw.on = on;
        [_sw addTarget:self action:@selector(changed:) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_sw];
    }
    return self;
}
- (void)changed:(UISwitch*)s { if (_onChange) _onChange(s.isOn); }
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    _label.center = CGPointMake(16 + _label.bounds.size.width / 2, h / 2);
    _sw.center = CGPointMake(w - 16 - _sw.bounds.size.width / 2, h / 2);
}
@end

@implementation ESPSliderRow
- (instancetype)initWithTitle:(NSString*)title
                        value:(float)value min:(float)min max:(float)max
                     onChange:(void (^)(float))cb {
    if ((self = [super initWithFrame:CGRectMake(0, 0, 0, 0)])) {
        _fmt = [title copy];
        _label = [UILabel new];
        _label.textColor = UIColor.whiteColor;
        _label.font = [UIFont systemFontOfSize:17];
        [self addSubview:_label];

        _sl = [UISlider new];
        _sl.minimumValue = min;
        _sl.maximumValue = max;
        _sl.value = value;
        _sl.minimumTrackTintColor = [UIColor colorWithRed:0.11 green:0.45 blue:0.94 alpha:1];
        [_sl addTarget:self action:@selector(changed:) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_sl];

        [self refresh:value];
        if (cb) objc_setAssociatedObject(self, "cb", cb, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
    return self;
}
- (void)refresh:(float)v {
    _label.text = [NSString stringWithFormat:@"%@ (%.1f)" , _fmt, v];
    [_label sizeToFit];
}
- (void)changed:(UISlider*)s {
    [self refresh:s.value];
    void (^cb)(float) = (void (^)(float))objc_getAssociatedObject(self, "cb");
    if (cb) cb(s.value);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    _label.center = CGPointMake(16 + _label.bounds.size.width / 2, h * 0.35f);
    _sl.frame = CGRectMake(16, h * 0.62f, w - 32, 31);
}
@end

@implementation ESPSegmentRow
- (instancetype)initWithTitle:(NSString*)title
                      options:(NSArray<NSString*>*)options
                     selected:(NSInteger)idx
                     onChange:(void (^)(NSInteger))cb {
    if ((self = [super initWithFrame:CGRectMake(0, 0, 0, 0)])) {
        _label = [UILabel new];
        _label.text = title;
        _label.textColor = UIColor.whiteColor;
        _label.font = [UIFont systemFontOfSize:17];
        [_label sizeToFit];
        [self addSubview:_label];

        _seg = [[UISegmentedControl alloc] initWithItems:options];
        _seg.selectedSegmentIndex = idx;
        _seg.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
        [_seg addTarget:self action:@selector(changed:) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_seg];

        if (cb) objc_setAssociatedObject(self, "cb", cb, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
    return self;
}
- (void)changed:(UISegmentedControl*)s {
    void (^cb)(NSInteger) = (void (^)(NSInteger))objc_getAssociatedObject(self, "cb");
    if (cb) cb(s.selectedSegmentIndex);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    _label.center = CGPointMake(16 + _label.bounds.size.width / 2, h / 2);
    CGFloat segW = MIN(w * 0.55f, 280);
    _seg.frame = CGRectMake(w - 16 - segW, (h - 32) / 2, segW, 32);
}
@end

// ---------------------------------------------------------------- 面板
@interface ESPSettingsVC : UIViewController <UIScrollViewDelegate>
@property (nonatomic, strong) UIScrollView* scroll;
@property (nonatomic, strong) UIStackView* stack;
@end

@implementation ESPSettingsVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:1];

    UILabel* title = [UILabel new];
    title.text = @"ESP SETTINGS";
    title.textColor = UIColor.whiteColor;
    title.font = [UIFont systemFontOfSize:28 weight:UIFontWeightBold];
    title.textAlignment = NSTextAlignmentCenter;
    title.frame = CGRectMake(0, 60, self.view.bounds.size.width, 40);
    [self.view addSubview:title];

    _scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 110, self.view.bounds.size.width, self.view.bounds.size.height - 190)];
    _scroll.showsVerticalScrollIndicator = NO;
    [self.view addSubview:_scroll];

    _stack = [[UIStackView alloc] initWithFrame:_scroll.bounds];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 6;
    _stack.alignment = UIStackViewAlignmentFill;
    [_scroll addSubview:_stack];

    [self buildRows];

    UIButton* save = [UIButton buttonWithType:UIButtonTypeSystem];
    [save setTitle:@"SAVE & CLOSE" forState:UIControlStateNormal];
    [save setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    save.titleLabel.font = [UIFont systemFontOfSize:19 weight:UIFontWeightSemibold];
    save.backgroundColor = [UIColor colorWithRed:0.11 green:0.45 blue:0.94 alpha:1];
    save.layer.cornerRadius = 12;
    save.frame = CGRectMake(24, self.view.bounds.size.height - 80, self.view.bounds.size.width - 48, 52);
    [save addTarget:self action:@selector(saveTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:save];
}

- (void)addRow:(UIView*)row height:(CGFloat)h {
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [row.heightAnchor constraintEqualToConstant:h].active = YES;
    [_stack addArrangedSubview:row];
}

- (void)buildRows {
    // ---- ESP 基础（对应 player 组）
    [self addRow:[[ESPToggleRow alloc] initWithTitle:@"Show Head Dot" on:g_cfg.player.HeadDot
        onChange:^(BOOL v){ g_cfg.player.HeadDot = v; }] height:52];
    [self addRow:[[ESPToggleRow alloc] initWithTitle:@"Show Weapons" on:g_cfg.player.ShowWeapon
        onChange:^(BOOL v){ g_cfg.player.ShowWeapon = v; }] height:52];
    [self addRow:[[ESPToggleRow alloc] initWithTitle:@"Show Agent" on:g_cfg.player.ShowAgent
        onChange:^(BOOL v){ g_cfg.player.ShowAgent = v; }] height:52];
    [self addRow:[[ESPSliderRow alloc] initWithTitle:@"ESP Size Scale" value:g_cfg.player.ESPScale
             min:0.5f max:2.0f onChange:^(float v){ g_cfg.player.ESPScale = v; }] height:74];

    // ---- Aimbot 分组标题
    UILabel* ae = [UILabel new];
    ae.text = @"Aimbot(Memory not safe)";
    ae.textColor = [UIColor colorWithRed:0.24 green:0.52 blue:0.98 alpha:1];
    ae.font = [UIFont systemFontOfSize:19 weight:UIFontWeightSemibold];
    [self addRow:ae height:48];

    [self addRow:[[ESPToggleRow alloc] initWithTitle:@"Enable Aimbot" on:g_cfg.aimbot.Enabled
        onChange:^(BOOL v){ g_cfg.aimbot.Enabled = v; }] height:52];
    [self addRow:[[ESPSliderRow alloc] initWithTitle:@"Aim FOV" value:(float)g_cfg.aimbot.AimFov
             min:10 max:400 onChange:^(float v){ g_cfg.aimbot.AimFov = (int)v; }] height:74];
    [self addRow:[[ESPSliderRow alloc] initWithTitle:@"Aim Speed" value:g_cfg.aimbot.AimSpeed
             min:0.1f max:3.0f onChange:^(float v){ g_cfg.aimbot.AimSpeed = v; }] height:74];

    [self addRow:[[ESPSegmentRow alloc] initWithTitle:@"Aim Mode"
        options:@[@"Memory", @"Touch", @"Bullet"] selected:g_cfg.aimbot.AimMode
        onChange:^(NSInteger i){ g_cfg.aimbot.AimMode = (int)i; }] height:52];
    [self addRow:[[ESPSegmentRow alloc] initWithTitle:@"Aim Trigger"
        options:@[@"Fire", @"Scope", @"Both", @"Always"] selected:g_cfg.aimbot.AimWhen
        onChange:^(NSInteger i){ g_cfg.aimbot.AimWhen = (int)i; }] height:52];
    [self addRow:[[ESPSegmentRow alloc] initWithTitle:@"Aim Part"
        options:@[@"Head", @"Chest", @"Body", @"Auto"] selected:g_cfg.aimbot.AimPart
        onChange:^(NSInteger i){ g_cfg.aimbot.AimPart = (int)i; }] height:52];

    [self addRow:[[ESPToggleRow alloc] initWithTitle:@"Visible Check" on:g_cfg.aimbot.VisibleCheck
        onChange:^(BOOL v){ g_cfg.aimbot.VisibleCheck = v; }] height:52];

    _scroll.contentSize = CGSizeMake(_stack.bounds.size.width, _stack.bounds.size.height);
}

- (void)saveTapped {
    // 落盘：与原版一致用 NSUserDefaults（键名可自定义）
    NSData* d = [NSData dataWithBytes:&g_cfg length:sizeof(ESPConfig)];
    [[NSUserDefaults standardUserDefaults] setObject:d forKey:@"qbl_esp_cfg"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

// 入口
UIViewController* MakeESPSettingsVC(void) { return [ESPSettingsVC new]; }
