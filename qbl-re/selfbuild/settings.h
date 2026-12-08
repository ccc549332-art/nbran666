// settings.h —— 完全照搬原版 297f99da306 的 ivar 布局
#pragma once
#include <stdint.h>

// 原版结构（从 class ivar 直接还原，字段顺序一致）
struct ESPConfig {
    struct {
        bool HideHacker;
        bool HandCam;
        int  MemoryMode;      // 0=MachVM（默认）  1=LegacyVM(已弃用)  2=KernelR/W(已弃用)
        int  DopamineVariant;
        int  DrawFPS;
    } setting;

    struct {
        bool  Bone;
        bool  Line;
        bool  HP;
        bool  Name;
        bool  Distance;
        bool  Alert360;
        bool  Box;
        bool  AIMarkDifferent;
        bool  TeamID;
        bool  HeadDot;        // 截图第一行 "Show Head Dot"
        bool  ShowWeapon;     // "Show Weapons"
        bool  ShowAgent;      // "Show Agent"
        float ESPScale;       // "ESP Size Scale (1.0)"
    } player;

    struct {
        bool  Enabled;        // "Enable Aimbot"
        int   AimFov;         // "Aim FOV (81)"
        float AimSpeed;       // "Aim Speed (0.5)"
        int   AimMode;        // "Aim Mode"   0=Memory 1=Touch 2=Bullet
        int   AimWhen;        // "Aim Trigger" 0=Fire 1=Scope 2=Both 3=Always
        int   AimPart;        // "Aim Part"   0=Head 1=Chest 2=Body 3=Auto
        bool  VisibleCheck;   // "Visible Check"
        bool  IgnoreKnocked;
    } aimbot;

    struct {
        bool Enabled;
        bool DeadBox;
        bool AirDropBox;
        bool Weapon;
        bool Medical;
        bool Armor;
        bool Throwable;
        bool Ammo;
        bool Scope;
    } items;

    struct { bool Enabled; } warning;

    struct {
        bool Enabled;
        bool ShowHealth;
        bool ShowFuel;
    } vehicles;
};

extern ESPConfig g_cfg;

// 默认值（对齐截图）
inline void ESPConfigDefaults(ESPConfig* c) {
    c->setting = { false, false, 1, 0, 0 };
    c->player  = { true, true, true, true, true, false, true, false, false, true, true, true, 1.0f };
    c->aimbot  = { false, 81, 0.5f, 2 /*Bullet*/, 2 /*Both*/, 0 /*Head*/, true, false };
    c->items   = { false, true, true, true, true, true, true, true, true };
    c->warning = { false };
    c->vehicles = { false, true, true };
}
