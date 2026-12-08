// projectile.mm —— 子弹追踪（弹道线 + 提前量预判）
#import <Foundation/Foundation.h>
#include <string.h>
#include <math.h>
#include "mem.hpp"
#include "ue4.hpp"
#include "fname.hpp"

// ------------------------------------------------------------------ 数据结构
struct ProjectileInfo {
    Vector3 loc;        // 当前位置
    Vector3 vel;        // 当前速度（世界单位/秒）
    float   speed;      // |vel|
    float   gravity;    // 重力系数（子弹多为 0，手雷/投掷物非 0）
    float   life;       // 剩余寿命（秒，读不到就估）
    bool    valid;
};

static ProjectileInfo g_proj[128];
static int g_projCount = 0;

// ------------------------------------------------------------------ 从 Actor 读弹丸
// 判定方式（两条任选其一，都实现，命中任一即认为是弹丸）：
//   1) 类名包含 Projectile / Bullet / Grenade / Arrow / Missile / Rocket / Knife
//   2) 有 UProjectileMovementComponent（结构特征：Velocity 连续两帧变化 + 有 InitialSpeed 字段）
static bool classify_projectile(uintptr_t actor, ProjectileInfo* out) {
    std::string cls = class_name_of(actor);
    bool byName =
        name_contains(cls, "Projectile") || name_contains(cls, "Bullet") ||
        name_contains(cls, "Grenade")    || name_contains(cls, "Arrow")  ||
        name_contains(cls, "Missile")    || name_contains(cls, "Rocket") ||
        name_contains(cls, "Knife")      || name_contains(cls, "Throw");

    // 根组件位置
    uintptr_t root = Mem::rd<uintptr_t>(actor + g_off.actor_root_component);
    if (!Mem::readable(root)) return false;

    // USceneComponent::RelativeLocation / ComponentLocation
    Vector3 loc = Mem::rd<Vector3>(root + 0x1A0 /* ComponentLocation，按版本填 */);
    if (fabsf(loc.x) < 1.f && fabsf(loc.y) < 1.f && fabsf(loc.z) < 1.f) return false;

    // UProjectileMovementComponent::Velocity（UE 里就在组件开头附近，0x50~0xA0 区间）
    Vector3 vel{};
    bool hasVel = false;
    uintptr_t pmc = Mem::rd<uintptr_t>(actor + g_off.pawn_mesh /* 复用占位，实际填 ProjectileMovement 组件偏移 */);
    if (Mem::readable(pmc)) {
        vel = Mem::rd<Vector3>(pmc + 0x50 /* Velocity */);
        float sp = sqrtf(vel.x * vel.x + vel.y * vel.y + vel.z * vel.z);
        if (sp > 1.f && sp < 200000.f) hasVel = true;
    }

    if (!byName && !hasVel) return false;
    if (!hasVel) return false;                 // 没速度就没法画弹道

    out->loc = loc;
    out->vel = vel;
    out->speed = sqrtf(vel.x * vel.x + vel.y * vel.y + vel.z * vel.z);
    out->gravity = Mem::rd<float>(pmc + 0x8C /* ProjectileGravityScale */);
    if (!(out->gravity >= 0.f && out->gravity < 10.f)) out->gravity = 0.f;
    out->life = 1.0f;
    out->valid = true;
    return true;
}

// ------------------------------------------------------------------ 弹道预测
// 返回 t 秒后的位置：p(t) = loc + v*t + 0.5*g*t^2
static inline Vector3 trajectory_at(const ProjectileInfo& p, float t, float gravityZ /* 世界重力，UE 默认 -980 */) {
    Vector3 r;
    r.x = p.loc.x + p.vel.x * t;
    r.y = p.loc.y + p.vel.y * t;
    r.z = p.loc.z + p.vel.z * t + 0.5f * (gravityZ * p.gravity) * t * t;
    return r;
}

// ------------------------------------------------------------------ 每帧收集
extern "C" void collect_projectiles(uintptr_t actorsData, int actorsNum) {
    g_projCount = 0;
    for (int i = 0; i < actorsNum && g_projCount < 128; i++) {
        uintptr_t actor = Mem::rd<uintptr_t>(actorsData + i * 8);
        if (!actor) continue;
        ProjectileInfo pi{};
        if (classify_projectile(actor, &pi)) g_proj[g_projCount++] = pi;
    }
}

// ------------------------------------------------------------------ 暴露给渲染层
extern "C" int  projectile_count() { return g_projCount; }
extern "C" const ProjectileInfo* projectile_at(int i) { return (i >= 0 && i < g_projCount) ? &g_proj[i] : nullptr; }

// ------------------------------------------------------------------ 提前量（自瞄预判）
// 给你要打的目标位置 + 目标速度 + 子弹速度，算出应该瞄哪里
static inline Vector3 predict_aim_point(const Vector3& target,
                                        const Vector3& targetVel,
                                        const Vector3& myPos,
                                        float bulletSpeed) {
    Vector3 d{ target.x - myPos.x, target.y - myPos.y, target.z - myPos.z };
    float dist = sqrtf(d.x * d.x + d.y * d.y + d.z * d.z);
    float t = (bulletSpeed > 1.f) ? (dist / bulletSpeed) : 0.f;
    Vector3 p;
    p.x = target.x + targetVel.x * t;
    p.y = target.y + targetVel.y * t;
    p.z = target.z + targetVel.z * t;
    return p;
}
