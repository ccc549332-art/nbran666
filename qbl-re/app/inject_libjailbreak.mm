// inject_libjailbreak.mm —— 用原版同款 libjailbreak 做注入（A 方案）
//
// 这是我从原版包里那份 libjailbreak.dylib 的**真实导出符号**上反推的调用顺序：
//
//   jbclient_dopamine_is_jailbroken()          越狱环境确认
//   jbclient_mach_process_checkin()            跟 jailbreakd 登记（不登记后面全失败）
//   jbclient_platform_set_process_debugged(1)  ★关键：把本进程标记成"被调试"，
//                                               这样 task_for_pid 才允许拿别人端口
//   jbclient_root_steal_ucred()                提权到 root（可选，但推荐）
//   jbclient_trust_file_by_path(dylib)         ★关键：把 payload 加进 trustcache，
//                                               否则目标进程 dlopen 会被签名拦住
//   然后 task_for_pid + 远程线程 dlopen
//
// 三个越狱变体各带一份，按系统版本挑：
//   Dopamine2 → iOS 15.x
//   Dopamine3 → iOS 16.x
//   Relaxin   → 另一套（16.5+ / 17 早期）
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <mach/mach.h>
#include <mach/thread_act.h>
#include <mach/arm/thread_status.h>
#include "machcompat.hpp"      // vm_* 包装（新版 SDK 禁用了 mach_vm.h）
#include <mach-o/dyld.h>
#include <sys/sysctl.h>
#include <dlfcn.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <limits.h>
#include <unistd.h>

// proc_regionfilename 在 iOS SDK 里没有公开头文件（libproc.h 是 macOS 的），
// 但符号在 libsystem_kernel 里一直存在 —— 运行时 dlsym 取。
typedef int (*fn_regionfilename)(int pid, uint64_t address, void* buffer, uint32_t buffersize);
static fn_regionfilename p_regionfilename(void) {
    static fn_regionfilename f = (fn_regionfilename)dlsym(RTLD_DEFAULT, "proc_regionfilename");
    return f;
}

// ---------------------------------------------------------------- 函数指针
typedef int  (*fn_void_int)(void);
typedef int  (*fn_bool)(int);
typedef int  (*fn_path)(const char*);
typedef void (*fn_void)(void);

static fn_void_int p_is_jailbroken   = nullptr;
static fn_void_int p_mach_checkin    = nullptr;
static fn_bool     p_set_debugged    = nullptr;
static fn_void_int p_steal_ucred     = nullptr;
static fn_path     p_trust_file_path = nullptr;
static bool        g_jbReady         = false;

// ---------------------------------------------------------------- 加载 libjailbreak
static bool load_libjailbreak(void) {
    if (g_jbReady) return true;

    // 按系统版本挑（原版也是这么分目录的）
    NSArray<NSString*>* candidates = @[
        @"/var/jb/usr/lib/libjailbreak.dylib",
        @"Dopamine3/libjailbreak.dylib",
        @"Dopamine2/libjailbreak.dylib",
        @"Relaxin/libjailbreak.dylib",
    ];

    void* h = nullptr;
    for (NSString* c in candidates) {
        NSString* path = [c hasPrefix:@"/"] ? c : [[NSBundle mainBundle] pathForResource:c ofType:nil];
        if (!path) continue;
        h = dlopen(path.UTF8String, RTLD_NOW);
        if (h) { NSLog(@"[jb] loaded %@", path); break; }
    }
    if (!h) { NSLog(@"[jb] libjailbreak 加载失败"); return false; }

    p_is_jailbroken   = (fn_void_int)dlsym(h, "jbclient_dopamine_is_jailbroken");
    p_mach_checkin    = (fn_void_int)dlsym(h, "jbclient_mach_process_checkin");
    p_set_debugged    = (fn_bool)dlsym(h, "jbclient_platform_set_process_debugged");
    p_steal_ucred     = (fn_void_int)dlsym(h, "jbclient_root_steal_ucred");
    p_trust_file_path = (fn_path)dlsym(h, "jbclient_trust_file_by_path");

    if (!p_mach_checkin) { NSLog(@"[jb] 缺 jbclient_mach_process_checkin"); return false; }
    g_jbReady = true;
    return true;
}

// ---------------------------------------------------------------- 越狱就绪
static bool jb_prepare(const char* payloadPath) {
    if (!load_libjailbreak()) return false;

    if (p_is_jailbroken && p_is_jailbroken() != 0) {
        NSLog(@"[jb] is_jailbroken != 0（可能没越狱/未初始化）");
    }

    // ① 登记
    int ci = p_mach_checkin();
    NSLog(@"[jb] mach_process_checkin -> %d", ci);

    // ② 标记 debugged（task_for_pid 的前提）
    if (p_set_debugged) {
        int dv = p_set_debugged(1);
        NSLog(@"[jb] set_process_debugged(1) -> %d", dv);
    } else {
        NSLog(@"[jb] 缺 set_process_debugged，task_for_pid 可能失败");
    }

    // ③ 提权
    if (p_steal_ucred) {
        int ru = p_steal_ucred();
        NSLog(@"[jb] steal_ucred -> %d  (uid=%d)", ru, getuid());
    }

    // ④ 把 payload 加进 trustcache，否则目标进程 dlopen 会被拒
    if (p_trust_file_path) {
        int tv = p_trust_file_path(payloadPath);
        NSLog(@"[jb] trust_file_by_path(%s) -> %d", payloadPath, tv);
    }

    return true;
}

// ---------------------------------------------------------------- 找 pid
static pid_t find_pid_by_name(const char* name) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t sz = 0;
    if (sysctl(mib, 4, NULL, &sz, NULL, 0) != 0) return -1;
    struct kinfo_proc* procs = (struct kinfo_proc*)malloc(sz);
    if (sysctl(mib, 4, procs, &sz, NULL, 0) != 0) { free(procs); return -1; }
    pid_t found = -1;
    int n = (int)(sz / sizeof(struct kinfo_proc));
    for (int i = 0; i < n; i++)
        if (strstr(procs[i].kp_proc.p_comm, name)) { found = procs[i].kp_proc.p_pid; break; }
    free(procs);
    return found;
}

// 对方进程里某个 dylib 的基址（按路径片段匹配）
static uintptr_t remote_image_base(task_t task, pid_t pid, const char* needle) {
    uint64_t addr = 0;
    while (true) {
        uint64_t size = 0;
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t obj = MACH_PORT_NULL;
        if (x_region(task, &addr, &size, VM_REGION_BASIC_INFO_64,
                     (vm_region_info_t)&info, &count, &obj) != KERN_SUCCESS) break;
        if (obj) mach_port_deallocate(mach_task_self(), obj);
        char path[PATH_MAX] = {0};
        fn_regionfilename rf = p_regionfilename();
        if (rf && rf(pid, (uint64_t)addr, path, (uint32_t)sizeof(path)) > 0 &&
            strstr(path, needle)) return (uintptr_t)addr;
        addr += size;
    }
    return 0;
}

// 本进程里某个 dylib 的基址
static uintptr_t local_image_base(const char* needle) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char* nm = _dyld_get_image_name(i);
        if (nm && strstr(nm, needle)) return (uintptr_t)_dyld_get_image_header(i);
    }
    return 0;
}

// 把"本进程的符号地址"换算成"目标进程里的地址"
// 必须传符号所在的库，否则跨库算出来的偏移是错的
static uintptr_t remote_symbol(task_t task, pid_t pid, const char* libNeedle, const char* sym) {
    uintptr_t lbase = local_image_base(libNeedle);
    uintptr_t rbase = remote_image_base(task, pid, libNeedle);
    void*     lsym  = dlsym(RTLD_DEFAULT, sym);
    if (!lbase || !rbase || !lsym) {
        NSLog(@"[inject] remote_symbol(%s,%s) lbase=%lx rbase=%lx sym=%p",
              libNeedle, sym, lbase, rbase, lsym);
        return 0;
    }
    return rbase + ((uintptr_t)lsym - lbase);
}

// ---------------------------------------------------------------- 远程 dlopen
// 生成一小段 arm64 壳：
//    movz/movk x8, <dlopen>
//    movz/movk x0, <path>
//    mov x1, #2              ; RTLD_NOW
//    blr x8
//    mov x0, #0
//    mov x8, <thread_exit>
//    blr x8
static void emit_mov64(uint32_t* p, int* n, int rd, uint64_t v) {
    p[(*n)++] = 0xD2800000u | ((uint32_t)(v & 0xFFFF) << 5) | rd;   v >>= 16;
    p[(*n)++] = 0xF2800000u | ((uint32_t)(v & 0xFFFF) << 5) | rd;   v >>= 16;
    p[(*n)++] = 0xF2800000u | ((uint32_t)(v & 0xFFFF) << 5) | rd;   v >>= 16;
    p[(*n)++] = 0xF2800000u | ((uint32_t)(v & 0xFFFF) << 5) | rd;
}

static bool remote_dlopen(task_t task, const char* path, uintptr_t dlopenAddr, uintptr_t threadExit) {
    size_t pathLen = strlen(path) + 1;

    uint64_t remotePath = 0, remoteCode = 0, remoteStack = 0;
    if (x_allocate(task, &remotePath, pathLen) != KERN_SUCCESS) return false;
    if (x_write(task, remotePath, path, pathLen) != KERN_SUCCESS) return false;

    uint32_t code[32] = {0};
    int n = 0;
    emit_mov64(code, &n, 8, dlopenAddr);          // x8 = dlopen
    emit_mov64(code, &n, 0, remotePath);          // x0 = path
    code[n++] = 0xD2800041u;                      // mov x1, #2 (RTLD_NOW)
    code[n++] = 0xD63F0100u;                      // blr x8
    emit_mov64(code, &n, 8, threadExit);          // x8 = thread_exit
    code[n++] = 0xD63F0100u;                      // blr x8

    kern_return_t kr = x_allocate(task, &remoteCode, n * 4);
    if (kr != KERN_SUCCESS) return false;
    if (x_write(task, remoteCode, code, n * 4) != KERN_SUCCESS) return false;
    x_protect(task, remoteCode, n * 4, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);

    if (x_allocate(task, &remoteStack, 0x8000) != KERN_SUCCESS) return false;

    thread_act_t th;
    if (thread_create(task, &th) != KERN_SUCCESS) return false;

    arm_thread_state64_t st;
    memset(&st, 0, sizeof(st));
    st.__pc = (uint64_t)remoteCode;               // arm64e 上这里理论上要 ptrauth 签名
    st.__sp = (uint64_t)(remoteStack + 0x8000 - 0x100);
    st.__lr = 0;
    st.__x[0] = (uint64_t)remotePath;

    if (thread_set_state(th, ARM_THREAD_STATE64, (thread_state_t)&st,
                         ARM_THREAD_STATE64_COUNT) != KERN_SUCCESS) {
        thread_terminate(th); return false;
    }
    if (thread_resume(th) != KERN_SUCCESS) { thread_terminate(th); return false; }

    NSLog(@"[inject] remote thread started, dlopen(%s)", path);
    return true;
}

// ---------------------------------------------------------------- 对外
extern "C" bool InjectPayload(const char* processName, const char* payloadPath) {
    if (!jb_prepare(payloadPath)) return false;

    pid_t pid = find_pid_by_name(processName);
    if (pid <= 0) { NSLog(@"[inject] 目标进程不存在: %s", processName); return false; }

    task_t task = MACH_PORT_NULL;
    kern_return_t kr = x_task_for_pid(pid, &task);
    if (kr != KERN_SUCCESS) {
        NSLog(@"[inject] task_for_pid 失败 kr=%d（检查 set_process_debugged 是否生效）", kr);
        return false;
    }

    // 关键修正：dlopen 在 libdyld，thread_exit 在 libsystem_pthread，
    // 两个符号必须各自按"自己所在的库"换算远端地址，不能都拿 libdyld 的基址算。
    uintptr_t remoteDlopen = remote_symbol(task, pid, "libdyld.dylib", "dlopen");
    uintptr_t threadExit   = remote_symbol(task, pid, "libsystem_pthread.dylib", "thread_exit");

    if (!remoteDlopen) { NSLog(@"[inject] 远端 dlopen 解析失败"); return false; }
    NSLog(@"[inject] remote dlopen=%lx thread_exit=%lx", remoteDlopen, threadExit);

    bool ok = remote_dlopen(task, payloadPath, remoteDlopen, threadExit);
    mach_port_deallocate(mach_task_self(), task);
    return ok;
}

extern "C" bool IsGameRunning(const char* processName) {
    return find_pid_by_name(processName) > 0;
}
