// main.mm —— App 入口 + 主界面（对标原版那张图，但去掉卡密/登出）
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

extern "C" {
    bool InjectPayload(const char* processName, const char* payloadPath);
    bool IsGameRunning(const char* processName);
}

#define GAME_PROC "druid"

@interface QBLMainVC : UIViewController
@property (nonatomic, strong) UILabel*  statusLabel;
@property (nonatomic, strong) UIButton* startButton;
@property (nonatomic, strong) UISegmentedControl* memMode;
@end

@implementation QBLMainVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:1];

    CGFloat W = self.view.bounds.size.width;

    UILabel* title = [UILabel new];
    title.text = @"QBL ESP HACK";
    title.textColor = UIColor.whiteColor;
    title.font = [UIFont systemFontOfSize:30 weight:UIFontWeightHeavy];
    title.textAlignment = NSTextAlignmentCenter;
    title.frame = CGRectMake(0, 120, W, 40);
    [self.view addSubview:title];

    UILabel* sub = [UILabel new];
    sub.text = @"Custom build · no license required";
    sub.textColor = [UIColor colorWithWhite:1 alpha:0.55];
    sub.font = [UIFont systemFontOfSize:15];
    sub.textAlignment = NSTextAlignmentCenter;
    sub.frame = CGRectMake(0, 165, W, 20);
    [self.view addSubview:sub];

    // 状态
    self.statusLabel = [UILabel new];
    self.statusLabel.text = @"● ESP Status: INACTIVE";
    self.statusLabel.textColor = [UIColor colorWithRed:1 green:0.3 blue:0.3 alpha:1];
    self.statusLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    self.statusLabel.frame = CGRectMake(28, 230, W - 56, 24);
    [self.view addSubview:self.statusLabel];

    // 内存模式（原版那三项，只保留 Mach VM 生效）
    UILabel* modeLabel = [UILabel new];
    modeLabel.text = @"Memory Mode:";
    modeLabel.textColor = UIColor.whiteColor;
    modeLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    modeLabel.frame = CGRectMake(28, 275, W - 56, 24);
    [self.view addSubview:modeLabel];

    self.memMode = [[UISegmentedControl alloc] initWithItems:@[@"Mach VM", @"Legacy VM", @"Kernel R/W"]];
    self.memMode.selectedSegmentIndex = 0;
    self.memMode.frame = CGRectMake(28, 305, W - 56, 36);
    [self.view addSubview:self.memMode];

    // START HACK
    self.startButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.startButton setTitle:@"START HACK" forState:UIControlStateNormal];
    [self.startButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.startButton.titleLabel.font = [UIFont systemFontOfSize:26 weight:UIFontWeightBold];
    self.startButton.backgroundColor = [UIColor colorWithRed:0.13 green:0.65 blue:0.29 alpha:1];
    self.startButton.layer.cornerRadius = 14;
    self.startButton.frame = CGRectMake(28, 370, W - 56, 76);
    [self.startButton addTarget:self action:@selector(startTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.startButton];

    // SETTINGS（进 ESP 设置页）
    UIButton* set = [UIButton buttonWithType:UIButtonTypeSystem];
    [set setTitle:@"SETTINGS" forState:UIControlStateNormal];
    [set setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    set.titleLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightSemibold];
    set.backgroundColor = [UIColor colorWithRed:0.11 green:0.45 blue:0.94 alpha:1];
    set.layer.cornerRadius = 14;
    set.frame = CGRectMake(28, 465, W - 56, 62);
    [set addTarget:self action:@selector(settingsTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:set];

    // 定时刷新状态
    [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer* t) {
        BOOL running = IsGameRunning(GAME_PROC);
        self.statusLabel.text = running ? @"● ESP Status: READY (game found)" : @"● ESP Status: INACTIVE (game not running)";
        self.statusLabel.textColor = running
            ? [UIColor colorWithRed:0.3 green:1 blue:0.4 alpha:1]
            : [UIColor colorWithRed:1 green:0.3 blue:0.3 alpha:1];
    }];
}

- (void)startTapped {
    if (!IsGameRunning(GAME_PROC)) {
        self.statusLabel.text = @"● 先启动游戏 (druid)";
        self.statusLabel.textColor = [UIColor colorWithRed:1 green:0.6 blue:0.2 alpha:1];
        return;
    }
    // payload dylib 随 App 一起打包，路径在 bundle 里
    NSString* dylib = [[NSBundle mainBundle] pathForResource:@"libespcustom" ofType:@"dylib"];
    if (!dylib) { NSLog(@"[app] payload dylib missing"); return; }

    BOOL ok = InjectPayload(GAME_PROC, dylib.UTF8String);
    self.statusLabel.text = ok ? @"● ESP Status: ACTIVE" : @"● 注入失败（看日志）";
    self.statusLabel.textColor = ok
        ? [UIColor colorWithRed:0.3 green:1 blue:0.4 alpha:1]
        : [UIColor colorWithRed:1 green:0.3 blue:0.3 alpha:1];
}

- (void)settingsTapped {
    // 复用 selfbuild/settings_view.mm 里的 ESPSettingsVC
    Class cls = NSClassFromString(@"ESPSettingsVC");
    if (!cls) { NSLog(@"[app] settings VC missing"); return; }
    UIViewController* vc = [[cls alloc] init];
    vc.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:vc animated:YES completion:nil];
}

@end

@interface QBLAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow* window;
@end

@implementation QBLAppDelegate
- (BOOL)application:(UIApplication*)app didFinishLaunchingWithOptions:(NSDictionary*)opts {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [QBLMainVC new];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char* argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([QBLAppDelegate class]));
    }
}
