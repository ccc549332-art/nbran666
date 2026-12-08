// fname.hpp —— UE4 FName 解析（用来按类名过滤：Projectile / Character / PlayerState）
// 适用于 UE4.23+ 的 FNamePool（GNames 指向 FNamePool）
#pragma once
#include <stdint.h>
#include <string>
#include "mem.hpp"

struct FNameEntry {
    // 头部：bIsWide:1 | Len:15，后面跟 ANSI 或 UTF16 字符
    uint16_t header;
    char     ansi[0];
};

class FNamePool {
public:
    void set(uintptr_t pool) { pool_ = pool; }

    // Chunked / blocks 两种布局都有，这里按 blocks[8192] 的常见布局取
    bool resolve(int32_t comparisonIndex, std::string* out) {
        if (!pool_ || comparisonIndex < 0) return false;
        uint32_t block = (uint32_t)comparisonIndex >> 16;
        uint32_t offset = (uint32_t)comparisonIndex & 0xFFFF;
        uintptr_t blockPtr = Mem::rd<uintptr_t>(pool_ + 8 * (block + 2)); // blocks 起始偏移视版本
        if (!Mem::readable(blockPtr)) return false;
        uintptr_t entry = blockPtr + 2 * offset;
        uint16_t header = Mem::rd<uint16_t>(entry);
        if (!header) return false;
        int len = header >> 6;
        bool wide = (header & 1) != 0;
        if (len <= 0 || len > 128) return false;

        char buf[256] = {0};
        if (wide) {
            uint16_t w[128] = {0};
            if (!Mem::read(entry + 2, w, len * 2)) return false;
            for (int i = 0; i < len; i++) buf[i] = (char)(w[i] & 0xFF);
        } else {
            if (!Mem::read(entry + 2, buf, len)) return false;
        }
        out->assign(buf, len);
        return true;
    }

private:
    uintptr_t pool_ = 0;
};

extern FNamePool g_names;

// 取 UObject 的类名（UObject->Class->Name）
static inline std::string class_name_of(uintptr_t obj) {
    if (!Mem::readable(obj)) return "";
    uintptr_t cls = Mem::rd<uintptr_t>(obj + 0x10);          // UObject::Class，偏移按版本
    if (!Mem::readable(cls)) return "";
    int32_t idx = Mem::rd<int32_t>(cls + 0x18);              // UObject::Name（FName.ComparisonIndex）
    std::string s;
    g_names.resolve(idx, &s);
    return s;
}

static inline bool name_contains(const std::string& s, const char* kw) {
    return s.find(kw) != std::string::npos;
}
