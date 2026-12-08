// offsets_io.mm —— 运行时从手机上的文件读偏移（改偏移不用重新编译）
//
// 支持三种写法混用（同一文件里都行）：
//   JSON  : {"gworld": 108437504, "level_actors": 160}
//   JSON  : {"gworld": "0x6754000"}
//   文本  : gworld = 0x6754000
//   文本  : level_actors=160
//
// 查找顺序（找到第一个就用）：
//   1) /var/mobile/Documents/qbl_offsets.json      ← Filza 最容易放
//   2) <沙盒>/Documents/qbl_offsets.json
//   3) <沙盒>/Library/Application Support/qbl_offsets.json
#include <stdio.h>
#include <stddef.h>
#include <string.h>
#include <stdlib.h>
#include <ctype.h>
#import <Foundation/Foundation.h>
#include "offsets.h"

// ---------------------------------------------------------------- 字段表
struct FieldDesc {
    const char* name;
    int         kind;      // 0 = uintptr_t(64)  1 = uint32_t  2 = int
    size_t      offset;
};

#define F_PTR(n) { #n, 0, offsetof(Offsets, n) }
#define F_U32(n) { #n, 1, offsetof(Offsets, n) }
#define F_INT(n) { #n, 2, offsetof(Offsets, n) }

static const FieldDesc kFields[] = {
    F_PTR(gworld), F_PTR(gengine), F_PTR(gnames), F_PTR(guobjectarray),
    F_U32(world_persistent_level), F_U32(world_gameinstance),
    F_U32(gameinstance_localplayers), F_U32(player_controller),
    F_U32(level_actors), F_U32(actor_root_component),
    F_U32(pawn_player_state), F_U32(pawn_mesh),
    F_U32(pc_acknowledged_pawn), F_U32(pc_controlrotation),
    F_U32(controller_cameramanager), F_U32(cameramanager_cameracache),
    F_U32(playerstate_teamid), F_U32(playerstate_health), F_U32(playerstate_name),
    F_U32(mesh_bonearray),
    F_U32(pawn_current_weapon), F_U32(weapon_muzzle),
    F_U32(pawn_view_location), F_U32(actor_hidden_flags),
    F_INT(bone_head), F_INT(bone_chest), F_INT(bone_pelvis),
};

static const int kFieldCount = (int)(sizeof(kFields) / sizeof(kFields[0]));

// ---------------------------------------------------------------- 解析
// 在 text 里找 key，返回是否找到并写回数值
static bool find_value(const char* text, const char* key, long long* out) {
    const char* p = text;
    size_t klen = strlen(key);

    while ((p = strstr(p, key)) != nullptr) {
        // key 前面必须是边界（" 或 空格 或 { 或 行首）
        if (p != text) {
            char prev = *(p - 1);
            if (!(prev == '"' || prev == ' ' || prev == '{' || prev == ',' ||
                  prev == '\n' || prev == '\t' || prev == '=')) { p += klen; continue; }
        }
        const char* q = p + klen;
        // key 后面必须紧跟 引号/冒号/等号/空白，否则说明是别的 key（比如 gworld 匹配到 gworldxx）
        if (*q && *q != '"' && *q != ':' && *q != '=' && *q != ' ' && *q != '\t') { p += klen; continue; }
        // 跳过 " : = 空白
        while (*q && (*q == '"' || *q == ':' || *q == '=' || *q == ' ' || *q == '\t')) q++;
        if (!*q) break;

        // 允许值被引号包住
        bool quoted = (*q == '"');
        if (quoted) q++;

        char* end = nullptr;
        long long v = strtoll(q, &end, 0);      // 自动识别 0x / 10 进制
        if (end && end != q) {
            *out = v;
            return true;
        }
        p += klen;
    }
    return false;
}

static void apply_field(const char* name, long long v) {
    for (int i = 0; i < kFieldCount; i++) {
        if (strcmp(kFields[i].name, name) != 0) continue;
        void* dst = (uint8_t*)&g_off + kFields[i].offset;
        switch (kFields[i].kind) {
            case 0: *(uintptr_t*)dst = (uintptr_t)v; break;
            case 1: *(uint32_t*)dst  = (uint32_t)v;  break;
            default: *(int*)dst      = (int)v;       break;
        }
        return;
    }
    NSLog(@"[off] 未知字段: %s", name);
}

// ---------------------------------------------------------------- 对外
bool ApplyOffsetsText(const char* text) {
    if (!text || !*text) return false;
    int applied = 0;
    for (int i = 0; i < kFieldCount; i++) {
        long long v = 0;
        if (find_value(text, kFields[i].name, &v)) {
            apply_field(kFields[i].name, v);
            applied++;
        }
    }
    NSLog(@"[off] 从文件应用了 %d 个偏移 (gworld=%lx)", applied, (unsigned long)g_off.gworld);
    return applied > 0;
}

bool LoadOffsetsFromFile(void) {
    NSString* doc = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString* sup = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];

    NSString* paths[3] = {
        @"/var/mobile/Documents/qbl_offsets.json",
        doc ? [doc stringByAppendingPathComponent:@"qbl_offsets.json"] : nil,
        sup ? [sup stringByAppendingPathComponent:@"qbl_offsets.json"] : nil,
    };

    for (int i = 0; i < 3; i++) {
        if (!paths[i]) continue;
        const char* p = paths[i].UTF8String;
        FILE* f = fopen(p, "rb");
        if (!f) continue;

        fseek(f, 0, SEEK_END);
        long sz = ftell(f);
        fseek(f, 0, SEEK_SET);
        if (sz <= 0 || sz > 64 * 1024) { fclose(f); continue; }

        char* buf = (char*)malloc(sz + 1);
        size_t rd = fread(buf, 1, sz, f);
        buf[rd] = 0;
        fclose(f);

        NSLog(@"[off] 找到偏移文件: %s (%ld 字节)", p, sz);
        bool ok = ApplyOffsetsText(buf);
        free(buf);
        if (ok) return true;
    }

    NSLog(@"[off] 没找到偏移文件，使用内置默认值");
    return false;
}
