// payload_entry.mm —— payload dylib 的入口（dlopen 注入后自动跑）
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include "settings.h"
#include "offsets.h"
#include "offsets_io.hpp"
#include "machcompat.hpp"

extern void StartESP(void);
extern void StartOverlay(void);
extern "C" void ScanOffsets(void);

__attribute__((constructor))
static void qbl_payload_init(void) {
    NSLog(@"[payload] loaded into %@", [[NSBundle mainBundle] bundleIdentifier]);

    // 内存 API 运行时解析结果（新版 SDK 下 mach_vm_* 不可用，改走 vm_*）
    NSLog(@"[mach] read_overwrite=%p write=%p region64=%p allocate=%p protect=%p ok=%d",
          (void*)mc().read_overwrite, (void*)mc().write, (void*)mc().region64,
          (void*)mc().allocate, (void*)mc().protect, (int)mc().ok);

    // 设置默认值（否则 ESPScale=0，框会画成 0 像素）
    ESPConfigDefaults(&g_cfg);

    // 先尝试从手机上的 qbl_offsets.json 读偏移（改文件就不用重编译）
    LoadOffsetsFromFile();

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        // 还没有 gworld → 自动扫一遍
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
