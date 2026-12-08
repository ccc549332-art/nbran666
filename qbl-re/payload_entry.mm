// payload_entry.mm —— payload dylib 的入口（用 dlopen 注入时，靠 constructor 起）
// 对应 Tweak.xm 的作用，但不依赖 Theos/Logos，方便 clang 直接编
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include "settings.h"

extern void StartESP(void);
extern void StartOverlay(void);
extern "C" void ScanOffsets(void);

__attribute__((constructor))
static void qbl_payload_init(void) {
    NSLog(@"[payload] loaded into %@", [[NSBundle mainBundle] bundleIdentifier]);

    // 等游戏主循环起来（GWorld 才有值）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        // 偏移还是占位值 → 先自动扫一遍
        if (g_off.gworld == 0) {
            NSLog(@"[payload] offsets empty -> auto scan");
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                ScanOffsets();
            });
        }
        StartESP();
        StartOverlay();
        NSLog(@"[payload] started");
    });
}
