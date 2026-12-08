// bullet_solver.hpp —— 原版 Aim Mode = Bullet 的算法（从 0x10002ff50 逐指令还原）
//
// 原版事实（1162 条指令里只有 1 个 fsqrt、2 组 atan2f+asinf，没有 d/v、没有 v*t、没有重力项）:
//     dx,dy,dz = A - B
//     dist     = sqrt(dx²+dy²+dz²)
//     yaw      = atan2f(dy, dx) * 180/PI
//     pitch    = asinf(dz / dist) * 180/PI
//     pitch/yaw 再做一次有限性夹取（原版与 0x7f800000 / 0x7f7fffff 比较）
//
// 注意：它不是"弹道预测/提前量"，而是"以枪口为原点求角度"。
#pragma once
#include <math.h>
#include "ue4.hpp"

static inline float ClampFinite(float v, float lo, float hi) {
    if (isnan(v)) return 0.0f;
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

// from: 出膛点（Bullet 模式传枪口，Memory/Touch 传相机）
// to  : 目标骨点
static inline void SolveAimAngle(const Vector3& to, const Vector3& from,
                                 float* outYawDeg, float* outPitchDeg) {
    const float dx = to.x - from.x;
    const float dy = to.y - from.y;
    const float dz = to.z - from.z;

    const float dist = sqrtf(dx * dx + dy * dy + dz * dz);
    if (dist < 1e-4f) { *outYawDeg = 0.f; *outPitchDeg = 0.f; return; }

    const float kRad2Deg = 180.0f / (float)M_PI;
    *outYawDeg   = atan2f(dy, dx) * kRad2Deg;
    *outPitchDeg = asinf(ClampFinite(dz / dist, -1.0f, 1.0f)) * kRad2Deg;

    // 原版尾部的有限性夹取
    *outYawDeg   = ClampFinite(*outYawDeg,   -360.f, 360.f);
    *outPitchDeg = ClampFinite(*outPitchDeg,  -89.9f, 89.9f);
}

// 角度差归一化到 [-180, 180]
static inline float NormDeg(float a) {
    while (a > 180.f)  a -= 360.f;
    while (a < -180.f) a += 360.f;
    return a;
}

// 平滑追赶（对应原版 AimSpeed）：k 越大越"跟手"，越像瞬移
static inline void ApproachAngle(float* cur, float target, float speed, float dt) {
    const float k = speed * dt;
    *cur += NormDeg(target - *cur) * (k > 1.f ? 1.f : k);
    *cur = NormDeg(*cur);
}
