// visibility.mm —— 掩体判断（对应原版 VisibleCheck）
//
// 两级策略：
//   ① 真射线：调 UE 的 UWorld::LineTraceSingleByChannel（函数指针现场扫出来）
//   ② 兜底近似：视锥内 + 距离 + actor 的 bHidden/bOwnerNoSee 标志
//
// UE4 的签名（UE4.26 起参数顺序如下，不同版本可能略差）:
//   bool UWorld::LineTraceSingleByChannel(FHitResult& OutHit, const FVector& Start,
//                                         const FVector& End, ECollisionChannel Channel,
//                                         const FCollisionQueryParams& Params,
//                                         const FCollisionResponseParams& ResponseParam)
#include <string.h>
#import <Foundation/Foundation.h>
#include <math.h>
#include "mem.hpp"
#include "ue4.hpp"
#include "offsets.h"
#include "fname.hpp"

// FHitResult 在 UE4 里约 0x88 字节，给足余量
struct FHitResultRaw { uint8_t raw[0x100]; };
struct FCollisionQueryParamsRaw { uint8_t raw[0x100]; };
struct FCollisionResponseParamsRaw { uint8_t raw[0x40]; };

typedef bool (*LineTraceSingleByChannel_t)(void* world, FHitResultRaw* outHit,
                                           const Vector3* start, const Vector3* end,
                                           int channel,
                                           const FCollisionQueryParamsRaw* params,
                                           const FCollisionResponseParamsRaw* resp);

static LineTraceSingleByChannel_t g_trace = nullptr;

// ---------------------------------------------------------------- ① 找射线函数
// 特征：函数开头会访问 World->PhysicsScene / 调用 GetTraceData 之类
// 通用做法：扫 __TEXT 里"比较大的函数"，用它的前 64 字节做候选；
// 这里给出可调的特征串（找到你的游戏版本后填进来）
static const uint8_t kTraceSig[] = {
    // 占位特征（示例）：stp x29,x30 / mov x29,sp / sub sp,sp,#imm
    0xFD, 0x7B, 0xBF, 0xA9, 0xFD, 0x03, 0x00, 0x91
};

static bool match_sig(uintptr_t addr, const uint8_t* sig, size_t n) {
    uint8_t buf[32];
    if (!Mem::read(addr, buf, n)) return false;
    return memcmp(buf, sig, n) == 0;
}

void InitVisibility(uintptr_t moduleBase, uintptr_t moduleEnd) {
    if (g_trace) return;
    // 扫描可执行区
    for (uintptr_t p = moduleBase; p + sizeof(kTraceSig) < moduleEnd; p += 4) {
        if (match_sig(p, kTraceSig, sizeof(kTraceSig))) {
            // 这里只是示例：真正的候选还要用"调用它之后 OutHit 是否被写"来验证
            g_trace = (LineTraceSingleByChannel_t)p;
            NSLog(@"[vis] trace candidate @ %lx", p);
            break;
        }
    }
    if (!g_trace) NSLog(@"[vis] trace not found, fallback to approximate");
}

// ---------------------------------------------------------------- ② 近似
// 读 actor 的 bHidden / bOwnerNoSee（UE 里这两个是 bitfield，位置按版本）
static bool actor_hidden(uintptr_t actor) {
    uint8_t flags = Mem::rd<uint8_t>(actor + g_off.actor_hidden_flags);
    return (flags & 0x01) != 0;   // bHidden 的位，按版本调
}

// ---------------------------------------------------------------- 对外
// 返回 true = 看得见（没有掩体挡住）
bool IsVisible(uintptr_t world, const FMinimalViewInfo& cam,
               const Vector3& target, uintptr_t targetActor) {

    // ① 真射线优先
    if (g_trace && world) {
        FHitResultRaw hit;
        memset(&hit, 0, sizeof(hit));
        FCollisionQueryParamsRaw params;
        memset(&params, 0, sizeof(params));
        FCollisionResponseParamsRaw resp;
        memset(&resp, 0, sizeof(resp));

        const int kChannelVisibility = 7;   // ECC_Visibility
        bool blocked = g_trace((void*)world, &hit, &cam.Location, &target,
                               kChannelVisibility, &params, &resp);
        if (blocked) return false;          // 撞到了东西 = 被挡
        return true;
    }

    // ② 兜底：隐藏标志 + 距离
    if (actor_hidden(targetActor)) return false;

    float dx = target.x - cam.Location.x;
    float dy = target.y - cam.Location.y;
    float dz = target.z - cam.Location.z;
    float dist = sqrtf(dx * dx + dy * dy + dz * dz) / 100.f;
    return dist < 300.f;
}
