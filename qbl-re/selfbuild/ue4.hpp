// ue4.hpp —— UE4 常用结构体（只保留 ESP 需要的字段，偏移从 offsets.h 取）
#pragma once
#include <stdint.h>
#include <math.h>
#include "mem.hpp"
#include "offsets.h"

struct Vector2 { float x, y; };
struct Vector3 { float x, y, z; };
struct Rotator { float pitch, yaw, roll; };

struct TArrayHeader {
    void*   Data;
    int32_t Num;
    int32_t Max;
};

struct FMinimalViewInfo {
    Vector3 Location;
    Rotator Rotation;
    float   FOV;
    // ... 后面还有 AspectRatio 等，用不到
};

struct FCameraCacheEntry {
    float             TimeStamp;
    FMinimalViewInfo  POV;
};

// 场景身份缓存：换局/重生时用来判断是否需要重扫（对应原版 SceneIdentity）
struct SceneIdentity {
    uintptr_t world;
    uintptr_t persistentLevel;
    uintptr_t actorsPointerAddress;
    uintptr_t actorArray;
    bool valid() const { return world && persistentLevel && actorArray; }
    bool same(const SceneIdentity& o) const {
        return world == o.world && persistentLevel == o.persistentLevel &&
               actorsPointerAddress == o.actorsPointerAddress;
    }
};

// 世界坐标 -> 屏幕
static inline Vector3 rot_inv(const Vector3& v, const Rotator& r) {
    const float p = r.pitch * (float)M_PI / 180.f;
    const float y = r.yaw   * (float)M_PI / 180.f;
    const float cp = cosf(p), sp = sinf(p), cy = cosf(y), sy = sinf(y);
    Vector3 o;
    o.x = v.x * cy * cp - v.y * sy + v.z * cy * sp;
    o.y = v.x * sy * cp + v.y * cy + v.z * sy * sp;
    o.z = -v.x * sp + v.z * cp;
    return o;
}

static inline bool world_to_screen(const Vector3& world, const FMinimalViewInfo& cam,
                                   float screenW, float screenH, Vector2* out) {
    Vector3 d{ world.x - cam.Location.x, world.y - cam.Location.y, world.z - cam.Location.z };
    Vector3 t = rot_inv(d, cam.Rotation);
    if (t.z < 1.0f) return false;
    float fov = cam.FOV * (float)M_PI / 180.f;
    float f   = (screenH * 0.5f) / tanf(fov * 0.5f);
    out->x = screenW * 0.5f + (t.x * f / t.z);
    out->y = screenH * 0.5f - (t.y * f / t.z);
    return true;
}
