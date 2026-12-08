// esp.mm —— 主循环：staticScan（一次） + tick（每帧），结构照搬原版 ea3780
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <string.h>
#include <time.h>
#include <pthread.h>
#include <atomic>
#include <math.h>
#include <string>
#include "mem.hpp"
#include "ue4.hpp"
#include "snapshot.h"
#include "settings.h"
#include "fname.hpp"
#include "visibility.hpp"
#include <unistd.h>

// 外部模块
extern "C" void collect_projectiles(uintptr_t actorsData, int actorsNum);
extern "C" void collect_items(uintptr_t actorsData, int actorsNum,
                              const FMinimalViewInfo& cam, float W, float H,
                              TargetSnapshot* out);
extern "C" void AimbotTick(uintptr_t pc, uintptr_t pawn,
                           const FMinimalViewInfo& cam,
                           const TargetSnapshot* snap, float dt);
extern "C" void AimbotRelease(void);

extern "C" { bool g_isFiring = false; bool g_isScoped = false; }

static pthread_mutex_t g_snapMtx = PTHREAD_MUTEX_INITIALIZER;
static TargetSnapshot  g_snap;

void ESPGetSnapshot(TargetSnapshot* out) {
    pthread_mutex_lock(&g_snapMtx);
    *out = g_snap;
    pthread_mutex_unlock(&g_snapMtx);
}

// ---------------------------------------------------------------- 状态
static uintptr_t g_base = 0, g_baseEnd = 0;
static SceneIdentity g_scene;
static std::atomic<bool> g_run{false};
static std::atomic<uint64_t> g_sceneGeneration{0};
static double g_lastTick = 0;

// ---------------------------------------------------------------- FString 读取
static std::string read_fstring(uintptr_t addr) {
    uintptr_t data = Mem::rd<uintptr_t>(addr);
    int32_t   num  = Mem::rd<int32_t>(addr + 8);
    if (!data || num <= 1 || num > 64) return "";
    std::string out;
    for (int i = 0; i < num - 1 && i < 31; i++) {
        uint16_t ch = Mem::rd<uint16_t>(data + i * 2);
        if (ch < 32 || ch > 126) break;
        out.push_back((char)ch);
    }
    return out;
}

// ---------------------------------------------------------------- 扫描
static bool scan_once() {
    g_base = image_base_for(GAME_MODULE);
    if (!g_base) return false;
    g_baseEnd = g_base + 0x40000000;

    uintptr_t world = Mem::rd<uintptr_t>(g_base + g_off.gworld);
    if (!Mem::readable(world)) return false;

    uintptr_t level = Mem::rd<uintptr_t>(world + g_off.world_persistent_level);
    if (!Mem::readable(level)) return false;

    uintptr_t actorsAddr = level + g_off.level_actors;
    auto arr = Mem::rd<TArrayHeader>(actorsAddr);
    if (!arr.Data || arr.Num <= 0 || arr.Num > 3000) return false;

    void* first = Mem::rd<void*>((uintptr_t)arr.Data);
    if (!first) return false;
    uintptr_t vt = Mem::rd<uintptr_t>((uintptr_t)first);
    if (vt < g_base || vt >= g_baseEnd) return false;

    g_scene.world = world;
    g_scene.persistentLevel = level;
    g_scene.actorsPointerAddress = actorsAddr;
    g_scene.actorArray = (uintptr_t)arr.Data;
    NSLog(@"[esp] scene ok world=%lx level=%lx actors=%d", world, level, arr.Num);
    return true;
}

// ---------------------------------------------------------------- 每帧
static void tick_once() {
    if (!g_scene.valid()) return;
    uintptr_t world = g_scene.world;

    uintptr_t level = Mem::rd<uintptr_t>(world + g_off.world_persistent_level);
    if (level != g_scene.persistentLevel) { g_scene = {}; g_sceneGeneration++; return; }

    auto arr = Mem::rd<TArrayHeader>(level + g_off.level_actors);
    if (arr.Num <= 0 || arr.Num > 3000) return;

    uintptr_t gi = Mem::rd<uintptr_t>(world + g_off.world_gameinstance);
    uintptr_t lp = Mem::rd<uintptr_t>(gi + g_off.gameinstance_localplayers);
    uintptr_t pc = Mem::rd<uintptr_t>(lp + g_off.player_controller);
    if (!Mem::readable(pc)) return;
    uintptr_t me = Mem::rd<uintptr_t>(pc + g_off.pc_acknowledged_pawn);

    uintptr_t camM = Mem::rd<uintptr_t>(pc + g_off.controller_cameramanager);
    auto cam = Mem::rd<FCameraCacheEntry>(camM + g_off.cameramanager_cameracache);

    CGRect scr = UIScreen.mainScreen.bounds;
    TargetSnapshot cur;
    cur.cam = cam.POV;
    cur.fps = 0.f;

    // FPS
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    double now = ts.tv_sec + ts.tv_nsec / 1e9;
    if (g_lastTick > 0) cur.fps = (float)(1.0 / (now - g_lastTick));
    g_lastTick = now;

    for (int i = 0; i < arr.Num && cur.count < 64; i++) {
        uintptr_t actor = Mem::rd<uintptr_t>((uintptr_t)arr.Data + i * 8);
        if (!actor || actor == me) continue;

        uintptr_t ps = Mem::rd<uintptr_t>(actor + g_off.pawn_player_state);
        if (!Mem::readable(ps)) continue;

        float hp = Mem::rd<float>(ps + g_off.playerstate_health);
        if (hp <= 0.f || hp > 1000.f) continue;

        uintptr_t mesh = Mem::rd<uintptr_t>(actor + g_off.pawn_mesh);
        if (!Mem::readable(mesh)) continue;
        uintptr_t bones = Mem::rd<uintptr_t>(mesh + g_off.mesh_bonearray);
        if (!Mem::readable(bones)) continue;

        Vector3 wHead = Mem::rd<Vector3>(bones + g_off.bone_head   * 0x30);
        Vector3 wChest= Mem::rd<Vector3>(bones + g_off.bone_chest  * 0x30);
        Vector3 wPelv = Mem::rd<Vector3>(bones + g_off.bone_pelvis * 0x30);

        Vector2 sHead, sFeet, sChest, sPelv;
        if (!world_to_screen(wHead, cam.POV, scr.size.width, scr.size.height, &sHead)) continue;
        if (!world_to_screen(wPelv, cam.POV, scr.size.width, scr.size.height, &sFeet)) continue;

        auto& e = cur.ents[cur.count++];
        e.actor = actor;
        e.world = wHead;
        e.head = sHead; e.feet = sFeet;
        e.name[0] = 0; e.weapon[0] = 0; e.agent[0] = 0;   // 先清零，避免打印垃圾
        e.hp = hp;
        e.team = Mem::rd<int>(ps + g_off.playerstate_teamid);
        e.visible = g_cfg.aimbot.VisibleCheck ? IsVisible(world, cam.POV, wHead, actor) : true;

        float dx = wHead.x - cam.POV.Location.x, dy = wHead.y - cam.POV.Location.y, dz = wHead.z - cam.POV.Location.z;
        e.dist = sqrtf(dx * dx + dy * dy + dz * dz) / 100.f;

        // 骨骼（头/胸/胯）
        e.bones.world[0] = wHead;  e.bones.ok[0] = true; e.bones.screen[0] = sHead;
        e.bones.world[1] = wChest; e.bones.ok[1] = world_to_screen(wChest, cam.POV, scr.size.width, scr.size.height, &sChest);
        if (e.bones.ok[1]) e.bones.screen[1] = sChest;
        e.bones.world[2] = wPelv;  e.bones.ok[2] = world_to_screen(wPelv, cam.POV, scr.size.width, scr.size.height, &sPelv);
        if (e.bones.ok[2]) e.bones.screen[2] = sPelv;

        // 名字
        std::string nm = read_fstring(ps + g_off.playerstate_name);
        strncpy(e.name, nm.c_str(), sizeof(e.name) - 1);

        // 角色（Agent）/ 手持武器
        std::string agent = class_name_of(actor);
        if (agent.size() > 2) strncpy(e.agent, agent.c_str(), sizeof(e.agent) - 1);

        uintptr_t weapon = Mem::rd<uintptr_t>(actor + g_off.pawn_current_weapon);
        if (Mem::readable(weapon)) {
            std::string wn = class_name_of(weapon);
            if (wn.size() > 2) strncpy(e.weapon, wn.c_str(), sizeof(e.weapon) - 1);
        }
    }

    // 弹道 / 物品
    collect_projectiles((uintptr_t)arr.Data, arr.Num);
    collect_items((uintptr_t)arr.Data, arr.Num, cam.POV, scr.size.width, scr.size.height, &cur);

    // 自瞄
    AimbotTick(pc, me, cam.POV, &cur, 0.008f);

    pthread_mutex_lock(&g_snapMtx);
    g_snap = cur;
    pthread_mutex_unlock(&g_snapMtx);
}

// ---------------------------------------------------------------- 线程
static void* worker(void*) {
    while (g_run) {
        if (!g_scene.valid() && !scan_once()) { usleep(500 * 1000); continue; }
        tick_once();
        usleep(8 * 1000);
    }
    return nullptr;
}

void StartESP() {
    if (g_run) return;
    g_run = true;
    pthread_t t;
    pthread_create(&t, nullptr, worker, nullptr);
    pthread_detach(t);
    NSLog(@"[esp] started");
}

void StopESP() { g_run = false; AimbotRelease(); }
