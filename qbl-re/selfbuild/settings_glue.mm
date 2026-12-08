// settings_glue.mm  --  payload 侧的全局实例（不含 UI）
#include "settings.h"
#include "fname.hpp"
#include "offsets.h"

ESPConfig g_cfg;
FNamePool g_names;

// 偏移的唯一定义（其它编译单元只 include 声明）
const Offsets kDefaultOffsets = {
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

Offsets g_off = kDefaultOffsets;
