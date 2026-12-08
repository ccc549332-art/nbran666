// offsets.h —— 偏移表（先用占位，跑一次 fname 日志后填真实值）
#pragma once
#include <stdint.h>

#define GAME_MODULE      "druid"
#define GAME_BUNDLE_ID   "com.tencent.tmgp.codev"

struct Offsets {
    // 全局
    uintptr_t gworld;                    // UWorld**
    uintptr_t gengine;                   // UEngine**
    uintptr_t gnames;                    // FNamePool
    uintptr_t guobjectarray;

    // 结构链
    uint32_t world_persistent_level;
    uint32_t world_gameinstance;
    uint32_t gameinstance_localplayers;
    uint32_t player_controller;
    uint32_t level_actors;
    uint32_t actor_root_component;
    uint32_t pawn_player_state;
    uint32_t pawn_mesh;
    uint32_t pc_acknowledged_pawn;
    uint32_t pc_controlrotation;
    uint32_t controller_cameramanager;
    uint32_t cameramanager_cameracache;
    uint32_t playerstate_teamid;
    uint32_t playerstate_health;
    uint32_t playerstate_name;
    uint32_t mesh_bonearray;

    // Bullet 模式（枪口）用的链：Pawn -> CurrentWeapon -> MuzzleLocation
    uint32_t pawn_current_weapon;
    uint32_t weapon_muzzle;
    uint32_t pawn_view_location;   // 退化用：角色视点
    uint32_t actor_hidden_flags;   // 掩体判断兜底用（bHidden 位）

    // 骨骼
    int bone_head, bone_chest, bone_pelvis;
};

// 占位默认值（先从这些开始试，跑不通就按 [scan] 日志改）
// 注意：这里只声明，定义在 settings_glue.mm —— 否则每个编译单元各有一份副本，
// 扫描器改了一份、ESP 读的是另一份，永远对不上。
extern Offsets g_off;
extern const Offsets kDefaultOffsets;

