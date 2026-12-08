// aimbot.mm —— 三种 Aim Mode 的完整落地（算法照原版）
//   AimMode 0 = Memory : 写 ControlRotation
//   AimMode 1 = Touch  : 合成 IOHID 触摸拖摇杆
//   AimMode 2 = Bullet : 同落地方式，但角度从"枪口"算（原版 0x10002ff50 的算法）
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <math.h>
#include "mem.hpp"
#include "ue4.hpp"
#include "offsets.h"
#include "settings.h"
#include "snapshot.h"
#include "bullet_solver.hpp"
#include "visibility.hpp"

// 触摸注入（aimbot_touch.mm）
@interface QBLAimTouch : NSObject
+ (instancetype)shared;
- (void)dragFromCenter:(CGPoint)center dx:(CGFloat)dx dy:(CGFloat)dy;
- (void)end;
@end

// 输入状态（按键/开火/开镜）—— 由 esp.mm 或触摸钩子更新
extern "C" {
    extern bool g_isFiring;      // 开火键按下
    extern bool g_isScoped;      // 开镜中
}

static float  g_curYaw   = 0.f;
static float  g_curPitch = 0.f;
static bool   g_haveCur  = false;
static bool   g_touching = false;

// ---------------------------------------------------------------- 枪口位置
// 拿不到武器组件时退化为"角色视点"（第一人称枪口近似）
static Vector3 muzzle_location(uintptr_t pawn, const FMinimalViewInfo& cam) {
    if (Mem::readable(pawn)) {
        uintptr_t weapon = Mem::rd<uintptr_t>(pawn + g_off.pawn_current_weapon);
        if (Mem::readable(weapon)) {
            Vector3 m = Mem::rd<Vector3>(weapon + g_off.weapon_muzzle);
            if (fabsf(m.x) > 1.f || fabsf(m.y) > 1.f || fabsf(m.z) > 1.f) return m;
        }
        // 退化 1：Pawn 上的视点（含眼睛高度）
        Vector3 v = Mem::rd<Vector3>(pawn + g_off.pawn_view_location);
        if (fabsf(v.x) > 1.f || fabsf(v.y) > 1.f || fabsf(v.z) > 1.f) return v;
    }
    return cam.Location;
}

// ---------------------------------------------------------------- 选骨
static int pick_bone(int aimPart, float dist) {
    switch (aimPart) {
        case 0: return g_off.bone_head;      // Head
        case 1: return g_off.bone_chest;     // Chest
        case 2: return g_off.bone_pelvis;    // Body
        case 3: return (dist < 30.f) ? g_off.bone_head : g_off.bone_chest;  // Auto：近了打头，远了打胸
        default: return g_off.bone_head;
    }
}

// ---------------------------------------------------------------- Trigger 判定
static bool trigger_ok(int aimWhen) {
    switch (aimWhen) {
        case 0: return g_isFiring;                 // Fire
        case 1: return g_isScoped;                 // Scope
        case 2: return g_isFiring || g_isScoped;   // Both
        case 3: return true;                       // Always
        default: return g_isFiring;
    }
}

// ---------------------------------------------------------------- 主入口（每帧）
extern "C" void AimbotTick(uintptr_t pc, uintptr_t pawn,
                const FMinimalViewInfo& cam,
                const TargetSnapshot* snap,
                float dt) {
    if (!g_cfg.aimbot.Enabled || !snap || snap->count == 0) {
        if (g_touching) { [[QBLAimTouch shared] end]; g_touching = false; }
        g_haveCur = false;
        return;
    }
    if (!trigger_ok(g_cfg.aimbot.AimWhen)) {
        if (g_touching) { [[QBLAimTouch shared] end]; g_touching = false; }
        return;
    }

    // 1) 选目标：屏幕中心最近且在 FOV 内
    const float cx = UIScreen.mainScreen.bounds.size.width  * 0.5f;
    const float cy = UIScreen.mainScreen.bounds.size.height * 0.5f;
    int   best = -1;
    float bestD = 1e9f;
    for (int i = 0; i < snap->count; i++) {
        const auto& e = snap->ents[i];
        if (g_cfg.aimbot.VisibleCheck && !e.visible) continue;   // 掩体后面的不打
        float d = hypotf(e.head.x - cx, e.head.y - cy);
        if (d < (float)g_cfg.aimbot.AimFov && d < bestD) { bestD = d; best = i; }
    }
    if (best < 0) {
        if (g_touching) { [[QBLAimTouch shared] end]; g_touching = false; }
        return;
    }

    const auto& tgt = snap->ents[best];

    // 2) 出膛点：Bullet 模式用枪口，其它用相机
    const bool useMuzzle = (g_cfg.aimbot.AimMode == 2);
    const Vector3 origin = useMuzzle ? muzzle_location(pawn, cam) : cam.Location;

    // 3) 目标点（按 AimPart 选骨；snapshot 里存的是头，这里按需重读）
    Vector3 aimPoint = tgt.world;
    if (g_cfg.aimbot.AimPart != 0) {
        int bone = pick_bone(g_cfg.aimbot.AimPart, tgt.dist);
        if (bone != g_off.bone_head) {
            uintptr_t mesh  = Mem::rd<uintptr_t>(tgt.actor + g_off.pawn_mesh);
            uintptr_t bones = mesh ? Mem::rd<uintptr_t>(mesh + g_off.mesh_bonearray) : 0;
            if (bones) {
                Vector3 b = Mem::rd<Vector3>(bones + bone * 0x30);
                if (fabsf(b.x) > 1.f || fabsf(b.y) > 1.f || fabsf(b.z) > 1.f) aimPoint = b;
            }
        }
    }

    // 4) 原版算法求角度
    float targetYaw = 0.f, targetPitch = 0.f;
    SolveAimAngle(aimPoint, origin, &targetYaw, &targetPitch);

    // 5) 平滑（首次直接吸附，避免从 0 扫过去）
    if (!g_haveCur) { g_curYaw = targetYaw; g_curPitch = targetPitch; g_haveCur = true; }
    ApproachAngle(&g_curYaw,   targetYaw,   g_cfg.aimbot.AimSpeed, dt);
    ApproachAngle(&g_curPitch, targetPitch, g_cfg.aimbot.AimSpeed, dt);

    // 6) 落地
    switch (g_cfg.aimbot.AimMode) {
        case 0:   // Memory
        case 2: { // Bullet（同样是写内存，只是角度来源不同）
            Rotator r{ g_curPitch, g_curYaw, 0.f };
            Mem::write(pc + g_off.pc_controlrotation, &r, sizeof(Rotator));
            break;
        }
        case 1: { // Touch
            // 屏幕像素差 -> 摇杆位移（比例按你游戏灵敏度调）
            float dx = (targetYaw   - g_curYaw)   / 180.f;
            float dy = (targetPitch - g_curPitch) / 90.f;
            CGPoint c = CGPointMake(cx, cy);
            [[QBLAimTouch shared] dragFromCenter:c dx:dx dy:-dy];
            g_touching = true;
            break;
        }
        default: break;
    }
}

extern "C" void AimbotRelease(void) {
    g_haveCur = false;
    if (g_touching) { [[QBLAimTouch shared] end]; g_touching = false; }
}
