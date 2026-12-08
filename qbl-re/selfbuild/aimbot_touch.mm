// aimbot_touch.mm —— Aim Mode = Touch
// 原理同原版 PTFakeMetaTouch + TSEventFetcher：
//   用 IOHIDEventCreateDigitizer* 合成手指触摸，再通过 UIApplication 私有方法 _enqueueHIDEvent: 注入事件流。
// 效果：游戏把它当成真实手指在摇杆上拖动（不是瞬移），最不容易被识别。
#import <UIKit/UIKit.h>
#import <mach/mach_time.h>
#include <math.h>
#include "settings.h"

// ---- IOKit 私有 API 声明（不需要链接 IOKit.framework，符号在 IOKit 里）----
typedef struct __IOHIDEvent* IOHIDEventRef;
typedef struct __IOHIDEventSystemClient* IOHIDEventSystemClientRef;

extern "C" {
IOHIDEventRef IOHIDEventCreateDigitizerEvent(CFAllocatorRef allocator, uint64_t timeStamp,
    int transducerType, uint32_t index, uint32_t identity, uint32_t eventMask,
    uint32_t buttonMask, int x, int y, int z, int tipPressure, int twist, int range, int touch);
IOHIDEventRef IOHIDEventCreateDigitizerFingerEvent(CFAllocatorRef allocator, uint64_t timeStamp,
    uint32_t index, uint32_t identity, uint32_t eventMask, int x, int y, int z,
    int tipPressure, int twist, int range, int touch, int options);
void IOHIDEventAppendEvent(IOHIDEventRef parent, IOHIDEventRef child, int options);
void IOHIDEventSetIntegerValue(IOHIDEventRef event, int field, int value);
void IOHIDEventSetFloatValue(IOHIDEventRef event, int field, double value);
}

static const int kIOHIDDigitizerTransducerTypeHand  = 3;
static const int kIOHIDDigitizerTransducerTypeFinger = 2;

// 事件掩码（IOHIDEventTypes.h）
enum {
    kIOHIDDigitizerEventRange     = 1 << 0,
    kIOHIDDigitizerEventTouch     = 1 << 1,
    kIOHIDDigitizerEventPosition  = 1 << 2,
};

@interface QBLAimTouch : NSObject
+ (instancetype)shared;
- (void)beginAt:(CGPoint)p;
- (void)moveTo:(CGPoint)p;
- (void)end;
/// 把"瞄准偏移"映射成摇杆拖动：中心为原点，dx/dy ∈ [-1,1]
- (void)dragFromCenter:(CGPoint)center dx:(CGFloat)dx dy:(CGFloat)dy;
@end

@implementation QBLAimTouch {
    BOOL       _active;
    CGPoint    _last;
    NSTimer*   _timer;
    uint32_t   _fingerIndex;
}

+ (instancetype)shared {
    static QBLAimTouch* s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [QBLAimTouch new]; });
    return s;
}

- (void)sendEvent:(IOHIDEventRef)ev {
    if (!ev) return;
    @try {
        UIApplication* app = UIApplication.sharedApplication;
        SEL sel = NSSelectorFromString(@"_enqueueHIDEvent:");
        if ([app respondsToSelector:sel]) {
            // 关掉 ARC 的 performSelector 警告
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [app performSelector:sel withObject:(__bridge id)ev];
#pragma clang diagnostic pop
        }
    } @catch (NSException* e) {
        NSLog(@"[aimtouch] enqueue failed: %@", e);
    }
    CFRelease(ev);
}

- (void)beginAt:(CGPoint)p {
    _active = YES;
    _last = p;
    _fingerIndex++;
    [self post:p mask:(kIOHIDDigitizerEventRange | kIOHIDDigitizerEventTouch | kIOHIDDigitizerEventPosition)];
}

- (void)moveTo:(CGPoint)p {
    if (!_active) return;
    _last = p;
    [self post:p mask:kIOHIDDigitizerEventPosition];
}

- (void)end {
    if (!_active) return;
    [self post:_last mask:0];
    _active = NO;
}

- (void)post:(CGPoint)p mask:(uint32_t)mask {
    CGSize  scr = UIScreen.mainScreen.bounds.size;
    // IOHID 用 0~1 归一化坐标，原点左上
    int x = (int)(p.x / scr.width  * 32767.0);
    int y = (int)(p.y / scr.height * 32767.0);

    uint64_t ts = mach_absolute_time();
    IOHIDEventRef hand = IOHIDEventCreateDigitizerEvent(
        kCFAllocatorDefault, ts, kIOHIDDigitizerTransducerTypeHand,
        0, 0, mask, 0, x, y, 0, 0, 0, 0, 1);

    IOHIDEventRef finger = IOHIDEventCreateDigitizerFingerEvent(
        kCFAllocatorDefault, ts, 0, _fingerIndex + 2, mask,
        x, y, 0, 0, 0, 0, 1, 0);

    if (hand && finger) {
        IOHIDEventAppendEvent(hand, finger, 0);
        [self sendEvent:hand];
        CFRelease(finger);
    } else {
        if (hand) CFRelease(hand);
    }
}

// 由 aimbot 每帧调用：把角度差喂成摇杆位移
- (void)dragFromCenter:(CGPoint)center dx:(CGFloat)dx dy:(CGFloat)dy {
    CGFloat r = 80.0;                      // 摇杆半径（按你游戏实际摇杆大小调）
    CGPoint p = CGPointMake(center.x + dx * r, center.y + dy * r);
    if (!_active) [self beginAt:p];
    else          [self moveTo:p];
}

@end
