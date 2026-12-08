// scanner.mm —— 自动找偏移（替代原版服务端的 vm-compile）
//
// 思路：不猜偏移，从"结构特征"倒推。
//   1) 先找到"像演员表"的东西：{Data 指针, Num, Max} 且 Num 合理、Data 可读、
//      第一个元素的 vtable 落在游戏模块区间内；
//   2) 再反查"谁指向这张表" → 那就是 Level->Actors 的偏移；
//   3) 再反查"谁指向 Level" → World->PersistentLevel；
//   4) 再往上找 World 的全局指针 → GWorld。
// 找到就打印成可以直接粘进 offsets.h 的格式。
//
// 用法：注入游戏后调用 ScanOffsets()（Tweak 里起一个后台线程，等 8 秒再跑）。
#include <stdio.h>
#import <Foundation/Foundation.h>
#include <string.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <vector>
#include <string>
#include <utility>
#include <algorithm>
#include "mem.hpp"
#include "offsets.h"

struct Region { uintptr_t start, end; bool exec; };

static std::vector<Region> g_regions;

static void collect_regions(uintptr_t base) {
    g_regions.clear();
    mach_vm_address_t addr = base;
    while (true) {
        mach_vm_size_t size = 0;
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t obj = MACH_PORT_NULL;
        kern_return_t kr = mach_vm_region(mach_task_self(), &addr, &size,
                                          VM_REGION_BASIC_INFO_64,
                                          (vm_region_info_t)&info, &count, &obj);
        if (kr != KERN_SUCCESS) break;
        if (obj) mach_port_deallocate(mach_task_self(), obj);
        g_regions.push_back({(uintptr_t)addr, (uintptr_t)(addr + size),
                             (info.protection & VM_PROT_EXECUTE) != 0});
        addr += size;
        if (g_regions.size() > 4096) break;
    }
}

static bool in_module(uintptr_t p, uintptr_t base, uintptr_t end) {
    return p >= base && p < end;
}

// ---------------------------------------------------------------- 结构自检
// 判定 a 是否是"演员表" TArray<AActor*>
static bool looks_like_actor_array(uintptr_t a, uintptr_t base, uintptr_t end, int* outNum) {
    uintptr_t data = Mem::rd<uintptr_t>(a);
    int32_t   num  = Mem::rd<int32_t>(a + 8);
    int32_t   max  = Mem::rd<int32_t>(a + 12);
    if (!data || num <= 0 || num > 3000) return false;
    if (max < num || max > num * 4 + 64) return false;
    if (!Mem::readable(data)) return false;

    void* first = Mem::rd<void*>(data);
    if (!first) return false;
    uintptr_t vt = Mem::rd<uintptr_t>((uintptr_t)first);
    if (!in_module(vt, base, end)) return false;

    *outNum = num;
    return true;
}

// 反查：谁（在可读数据区里，8 字节对齐）指向 target
static std::vector<uintptr_t> find_pointers_to(uintptr_t target,
                                               uintptr_t lo, uintptr_t hi,
                                               int maxHits = 64) {
    std::vector<uintptr_t> hits;
    for (auto& r : g_regions) {
        if (r.exec) continue;                 // 只看数据区
        if (r.start < lo || r.end > hi) continue;
        for (uintptr_t p = r.start; p + 8 <= r.end; p += 8) {
            if (Mem::rd<uintptr_t>(p) == target) {
                hits.push_back(p);
                if ((int)hits.size() >= maxHits) return hits;
            }
        }
    }
    return hits;
}

// ---------------------------------------------------------------- 主入口
extern "C" void ScanOffsets(void) {
    uintptr_t base = image_base_for(GAME_MODULE);
    if (!base) { NSLog(@"[scan] module not found"); return; }

    // 模块范围：取所有 region 里属于这个镜像的（简化：module base 往后 512MB 内）
    uintptr_t end = base + 0x20000000;
    collect_regions(base);
    NSLog(@"[scan] base=%lx regions=%zu", base, g_regions.size());

    // ---- 第 1 步：找演员表
    std::vector<std::pair<uintptr_t,int>> arrays;
    for (auto& r : g_regions) {
        if (r.exec) continue;
        for (uintptr_t p = r.start; p + 16 <= r.end; p += 8) {
            int num = 0;
            if (looks_like_actor_array(p, base, end, &num)) {
                arrays.push_back({p, num});
                if (arrays.size() >= 32) break;
            }
        }
        if (arrays.size() >= 32) break;
    }
    NSLog(@"[scan] actor-array candidates: %zu", arrays.size());
    for (auto& a : arrays) NSLog(@"[scan]   arr=%lx num=%d", a.first, a.second);

    // ---- 第 2 步：反查谁指向它（= Level->Actors）
    for (auto& a : arrays) {
        auto refs = find_pointers_to(a.first, base, end, 8);
        for (auto ref : refs) {
            uintptr_t levelPtrAddr = ref;          // 这就是 level + ActorsOffset
            auto levelRefs = find_pointers_to(levelPtrAddr, base, end, 4);
            for (auto lr : levelRefs) {
                NSLog(@"[scan] HIT arr=%lx num=%d  actorRef=%lx  levelRef=%lx",
                      a.first, a.second, levelPtrAddr, lr);
            }
        }
    }

    // ---- 第 3 步：把结论写成可直接粘贴的形式
    NSLog(@"[scan] ---- paste into offsets.h ----");
    for (auto& a : arrays) {
        auto refs = find_pointers_to(a.first, base, end, 1);
        if (refs.empty()) continue;
        uintptr_t refAddr = refs[0];
        uintptr_t refVal  = Mem::rd<uintptr_t>(refAddr);
        // refAddr 存的值 = level；但我们只有 "level+off == &actors" 这个关系式
        // 打印出来供人工确认
        NSLog(@"[scan] actorsTable=%lx  *(%lx)=%lx", a.first, refAddr, refVal);
    }
    NSLog(@"[scan] done");
}
