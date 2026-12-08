// Tweak.xm —— 注入入口（Theos / Logos）
#import <substrate.h>
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#include "settings.h"

extern void StartESP(void);
extern void StartOverlay(void);
extern void ESPConfigDefaults(ESPConfig*);
extern "C" void ScanOffsets(void);

static void QBLBootstrap(void) {
    // 从 NSUserDefaults 恢复设置（与设置页共用）
    NSData* d = [[NSUserDefaults standardUserDefaults] objectForKey:@"qbl_esp_cfg"];
    if (d && d.length == sizeof(ESPConfig)) {
        [d getBytes:&g_cfg length:sizeof(ESPConfig)];
    } else {
        ESPConfigDefaults(&g_cfg);
    }

    // 等游戏进入主循环再启动（太早拿不到 GWorld）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        // 偏移没填（=占位值）时，先自动扫一遍，把结果打到日志里
        extern Offsets g_off;
        if (g_off.gworld == 0) {
            NSLog(@"[qbl] offsets empty -> running auto scanner");
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                ScanOffsets();
            });
        }
        StartESP();
        StartOverlay();
        NSLog(@"[qbl] bootstrap done");
    });
}

%ctor {
    @autoreleasepool {
        NSLog(@"[qbl] dylib loaded into %@", [[NSBundle mainBundle] bundleIdentifier]);

        // 用通知钩住 App 完成启动的时机（比 %ctor 里直接起线程稳）
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification* n) {
            static dispatch_once_t once;
            dispatch_once(&once, ^{ QBLBootstrap(); });
        }];

        // 兜底：如果通知一直不来（某些版本的启动流程），5 秒后强制起
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            static dispatch_once_t once2;
            dispatch_once(&once2, ^{ QBLBootstrap(); });
        });
    }
}
