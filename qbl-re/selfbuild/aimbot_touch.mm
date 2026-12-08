// aimbot_touch.mm —— Aim Mode = Touch
// 原理同原版 PTFakeMetaTouch：用 IOHIDEventCreateDigitizer* 合成手指触摸，
// 再通过 UIApplication 私有方法 _enqueueHIDEvent: 注入事件流。
//
// 关键点：IOHID 属于私有框架，**直接 extern 会在链接期报 undefined symbol**，
// 所以这里全部用 dlopen + dlsym 动态取，不依赖 -framework IOKit。
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <mach/mach_time.h>
#include <dlfcn.h>
#include <math.h>
#include "settings.h"

typedef struct __IOHIDEvent* IOHIDEventRef;

typedef IOHIDEventRef (*fn_createHand)(CFAllocatorRef, uint64_t, int, uint32_t, uint32_t,
                                       uint32_t, uint32_t, int, int, int, int, int, int, int);
typedef IOHIDEventRef (*fn_createFinger)(CFAllocatorRef, uint64_t, uint32_t, uint32_t,
                                         uint32_t, int, int, int, int, int, int, int, int);
typedef void (*fn_append)(IOHIDEventRef, IOHIDEventRef, int);

static fn_createHand   p_createDigitizer = nullptr;
static fn_createFinger p_createFinger    = nullptr;
static fn_append       p_appendEvent     = nullptr;

static void load_iohid(void) {
    static bool done = false;
    if (done) return;
    done = true;

    void* h = dlopen("/System/Library/PrivateFrameworks/IOKit.framework/IOKit", RTLD_LAZY);
    if (!h) h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    if (!h) { NSLog(@"[touch] IOKit dlopen failed"); return; }

    p_createDigitizer = (fn_createHand)dlsym(h, "IOHIDEventCreateDigitizerEvent");
    p_createFinger    = (fn_createFinger)dlsym(h, "IOHIDEventCreateDigitizerFingerEvent");
    p_appendEvent     = (fn_append)dlsym(h, "IOHIDEventAppendEvent");
    NSLog(@"[touch] IOKit symbols: h=%p d=%p f=%p a=%p", h,
          (void*)p_createDigitizer, (void*)p_createFinger, (void*)p_appendEvent);
}

static const int kTransducerHand   = 3;
static const int kTransducerFinger = 2;

enum {
    kDigitizerEventRange    = 1 << 0,
    kDigitizerEventTouch    = 1 << 1,
    kDigitizerEventPosition = 1 << 2,
};

@interface QBLAimTouch : NSObject
+ (instancetype)shared;
- (void)beginAt:(CGPoint)p;
- (void)moveTo:(CGPoint)p;
- (void)end;
- (void)dragFromCenter:(CGPoint)center dx:(CGFloat)dx dy:(CGFloat)dy;
@end

@implementation QBLAimTouch {
    BOOL     _active;
    CGPoint  _last;
    uint32_t _fingerIndex;
}

+ (instancetype)shared {
    static QBLAimTouch* s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [QBLAimTouch new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) load_iohid();
    return self;
}

- (void)sendEvent:(IOHIDEventRef)ev {
    if (!ev) return;
    @try {
        UIApplication* app = UIApplication.sharedApplication;
        SEL sel = NSSelectorFromString(@"_enqueueHIDEvent:");
        if ([app respondsToSelector:sel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [app performSelector:sel withObject:(__bridge id)ev];
#pragma clang diagnostic pop
        } else {
            NSLog(@"[touch] _enqueueHIDEvent: 不存在");
        }
    } @catch (NSException* e) {
        NSLog(@"[touch] enqueue failed: %@", e);
    }
    CFRelease(ev);
}

- (void)beginAt:(CGPoint)p {
    _active = YES;
    _last = p;
    _fingerIndex++;
    [self post:p mask:(kDigitizerEventRange | kDigitizerEventTouch | kDigitizerEventPosition)];
}

- (void)moveTo:(CGPoint)p {
    if (!_active) return;
    _last = p;
    [self post:p mask:kDigitizerEventPosition];
}

- (void)end {
    if (!_active) return;
    [self post:_last mask:0];
    _active = NO;
}

- (void)post:(CGPoint)p mask:(uint32_t)mask {
    if (!p_createDigitizer || !p_createFinger || !p_appendEvent) return;

    CGSize scr = UIScreen.mainScreen.bounds.size;
    if (scr.width <= 0 || scr.height <= 0) return;

    int x = (int)(p.x / scr.width  * 32767.0);
    int y = (int)(p.y / scr.height * 32767.0);

    uint64_t ts = mach_absolute_time();

    IOHIDEventRef hand = p_createDigitizer(kCFAllocatorDefault, ts, kTransducerHand,
                                           0, 0, mask, 0, x, y, 0, 0, 0, 0, 1);
    IOHIDEventRef finger = p_createFinger(kCFAllocatorDefault, ts, 0, _fingerIndex + 2, mask,
                                          x, y, 0, 0, 0, 0, 1, 0);

    if (hand && finger) {
        p_appendEvent(hand, finger, 0);
        CFRelease(finger);
        [self sendEvent:hand];
    } else {
        if (hand)   CFRelease(hand);
        if (finger) CFRelease(finger);
    }
}

- (void)dragFromCenter:(CGPoint)center dx:(CGFloat)dx dy:(CGFloat)dy {
    CGFloat r = 80.0;   // 摇杆半径，按你游戏实际大小调
    CGPoint p = CGPointMake(center.x + dx * r, center.y + dy * r);
    if (!_active) [self beginAt:p];
    else          [self moveTo:p];
}

@end
