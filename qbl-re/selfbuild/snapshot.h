// snapshot.h —— ESP 快照（esp.mm 生产，overlay.mm / aimbot.mm 消费）
#pragma once
#include <stdint.h>
#include "ue4.hpp"

// 世界物品类型（对应原版 items 那组开关）
enum ItemType {
    ITEM_NONE = 0,
    ITEM_WEAPON, ITEM_AMMO, ITEM_ARMOR, ITEM_MEDICAL,
    ITEM_THROWABLE, ITEM_SCOPE, ITEM_DEADBOX, ITEM_AIRDROP,
    ITEM_VEHICLE
};

struct EntBones {
    Vector3 world[3];     // 0=头 1=胸 2=胯
    Vector2 screen[3];
    bool    ok[3];
};

struct TargetSnapshot {
    int count = 0;
    struct Ent {
        uintptr_t actor;
        Vector3   world;          // 头（自瞄用）
        Vector2   head, feet;     // 屏幕
        EntBones  bones;
        float     dist;
        float     hp;
        int       team;
        bool      visible;   // 掩体判断结果
        char      name[32];
        char      weapon[24];
        char      agent[24];
    } ents[64];

    // 物品 / 载具
    int itemCount = 0;
    struct Item {
        Vector2   screen;
        Vector3   world;
        int       type;         // ItemType
        float     dist;
        char      label[24];
        float     hp, fuel;     // 载具用
    } items[96];

    FMinimalViewInfo cam;
    float fps;
};
