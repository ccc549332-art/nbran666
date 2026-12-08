// items.mm —— 物资透视 / 空投箱 / 死亡箱 / 载具（对应原版 items + vehicles 两组开关）
#include <string.h>
#include <string>
#include <math.h>
#include <math.h>
#include "mem.hpp"
#include "ue4.hpp"
#include "snapshot.h"
#include "settings.h"
#include "fname.hpp"

// 按类名把 actor 归类（类名来自 FNamePool，不需要硬编码偏移）
static int classify_by_name(const std::string& cls) {
    auto has = [&](const char* k) { return cls.find(k) != std::string::npos; };

    if (has("AirDrop") || has("Airdrop") || has("SupplyDrop"))            return ITEM_AIRDROP;
    if (has("DeadBox")  || has("LootBox") || has("DeathBox"))             return ITEM_DEADBOX;
    if (has("Vehicle")  || has("Car")     || has("Boat") || has("Heli"))  return ITEM_VEHICLE;

    if (has("Ammo")     || has("Bullet"))                                 return ITEM_AMMO;
    if (has("Armor")    || has("Vest")    || has("Helmet"))               return ITEM_ARMOR;
    if (has("Medical")  || has("Medkit")  || has("FirstAid") || has("Bandage")) return ITEM_MEDICAL;
    if (has("Grenade")  || has("Throwable") || has("Smoke") || has("Flash"))    return ITEM_THROWABLE;
    if (has("Scope")    || has("Sight")   || has("Optic"))                return ITEM_SCOPE;
    if (has("Weapon")   || has("Rifle")   || has("Pistol") || has("Shotgun") ||
        has("Sniper")   || has("SMG"))                                    return ITEM_WEAPON;

    return ITEM_NONE;
}

static bool type_enabled(int t) {
    switch (t) {
        case ITEM_WEAPON:    return g_cfg.items.Weapon;
        case ITEM_AMMO:      return g_cfg.items.Ammo;
        case ITEM_ARMOR:     return g_cfg.items.Armor;
        case ITEM_MEDICAL:   return g_cfg.items.Medical;
        case ITEM_THROWABLE: return g_cfg.items.Throwable;
        case ITEM_SCOPE:     return g_cfg.items.Scope;
        case ITEM_DEADBOX:   return g_cfg.items.DeadBox;
        case ITEM_AIRDROP:   return g_cfg.items.AirDropBox;
        case ITEM_VEHICLE:   return g_cfg.vehicles.Enabled;
        default: return false;
    }
}

static const char* type_label(int t) {
    switch (t) {
        case ITEM_WEAPON: return "Weapon";
        case ITEM_AMMO: return "Ammo";
        case ITEM_ARMOR: return "Armor";
        case ITEM_MEDICAL: return "Med";
        case ITEM_THROWABLE: return "Nade";
        case ITEM_SCOPE: return "Scope";
        case ITEM_DEADBOX: return "Box";
        case ITEM_AIRDROP: return "AirDrop";
        case ITEM_VEHICLE: return "Vehicle";
        default: return "";
    }
}

// 由 esp.mm 每帧调用
extern "C" void collect_items(uintptr_t actorsData, int actorsNum,
                   const FMinimalViewInfo& cam, float W, float H,
                   TargetSnapshot* out) {
    out->itemCount = 0;
    if (!g_cfg.items.Enabled && !g_cfg.vehicles.Enabled) return;

    for (int i = 0; i < actorsNum && out->itemCount < 96; i++) {
        uintptr_t actor = Mem::rd<uintptr_t>(actorsData + i * 8);
        if (!actor) continue;

        std::string cls = class_name_of(actor);
        if (cls.empty()) continue;

        int type = classify_by_name(cls);
        if (type == ITEM_NONE || !type_enabled(type)) continue;

        uintptr_t root = Mem::rd<uintptr_t>(actor + g_off.actor_root_component);
        if (!Mem::readable(root)) continue;

        Vector3 world = Mem::rd<Vector3>(root + 0x1A0 /* ComponentLocation，按版本填 */);
        if (fabsf(world.x) < 1.f && fabsf(world.y) < 1.f) continue;

        Vector2 s;
        if (!world_to_screen(world, cam, W, H, &s)) continue;
        if (s.x < 0 || s.y < 0 || s.x > W || s.y > H) continue;

        float dx = world.x - cam.Location.x, dy = world.y - cam.Location.y, dz = world.z - cam.Location.z;

        auto& it = out->items[out->itemCount++];
        it.world = world;
        it.screen = s;
        it.type = type;
        it.dist = sqrtf(dx * dx + dy * dy + dz * dz) / 100.f;
        strncpy(it.label, type_label(type), sizeof(it.label) - 1);

        // 载具读血量/油量（字段偏移按版本填）
        if (type == ITEM_VEHICLE) {
            it.hp   = Mem::rd<float>(actor + 0x0);
            it.fuel = Mem::rd<float>(actor + 0x0);
        }
    }
}
