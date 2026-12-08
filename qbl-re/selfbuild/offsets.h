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

// 占位默认值（先从这些开始试，跑不通就按 fname 日志改）
static Offsets g_off = {
    /*gworld*/ 0x0, /*gengine*/ 0x0, /*gnames*/ 0x0, /*guobjectarray*/ 0x0,
    /*world_persistent_level*/ 0x30, /*world_gameinstance*/ 0x1B8,
    /*gameinstance_localplayers*/ 0x38, /*player_controller*/ 0x30,
    /*level_actors*/ 0xA0, /*actor_root_component*/ 0x1A0,
    /*pawn_player_state*/ 0x2B0, /*pawn_mesh*/ 0x2F0,
    /*pc_acknowledged_pawn*/ 0x2A8, /*pc_controlrotation*/ 0x2B8,
    /*controller_cameramanager*/ 0x2C8, /*cameramanager_cameracache*/ 0x1A0,
    /*playerstate_teamid*/ 0x4C0, /*playerstate_health*/ 0x4E0, /*playerstate_name*/ 0x4F0,
    /*mesh_bonearray*/ 0x6E0,
    /*pawn_current_weapon*/ 0x9A0, /*weapon_muzzle*/ 0x1B30, /*pawn_view_location*/ 0x2C0,
    /*actor_hidden_flags*/ 0x98,
    /*bone_head*/ 110, /*bone_chest*/ 66, /*bone_pelvis*/ 1
};
