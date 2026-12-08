// inject.mm —— 从我们的 App 里把 payload dylib 注入游戏进程
//
// 原理（标准 task_for_pid 注入）：
//   1) task_for_pid 拿到游戏进程的 task port
//   2) 在对方地址空间分配内存，把 dylib 路径写进去
//   3) 找到对方进程里 dlopen 的地址
//   4) 在对方进程创建远程线程，执行 dlopen(path, RTLD_NOW)
//
// 前提：越狱（task_for_pid 要 amfid 放行）+ 我们的 App 带调试类 entitlement。
// 原版带 Dopamine2/3、Relaxin 三个 libjailbreak，就是在解决"拿到 task port"这一步。
#import <Foundation/Foundation.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach/thread_act.h>
#include <libproc.h>
#include <sys/sysctl.h>
#include <string.h>
#include <dlfcn.h>
#include <pthread.h>

extern "C" {

static pid_t find_pid_by_name(const char* name) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t sz = 0;
    if (sysctl(mib, 4, NULL, &sz, NULL, 0) != 0) return -1;
    struct kinfo_proc* procs = (struct kinfo_proc*)malloc(sz);
    if (sysctl(mib, 4, procs, &sz, NULL, 0) != 0) { free(procs); return -1; }
    pid_t found = -1;
    int n = (int)(sz / sizeof(struct kinfo_proc));
    for (int i = 0; i < n; i++) {
        if (strstr(procs[i].kp_proc.p_comm, name)) { found = procs[i].kp_proc.p_pid; break; }
    }
    free(procs);
    return found;
}

// 在目标进程里找 libdyld 的基址（dlopen 就在里面）
static uintptr_t remote_dyld_base(task_t task, pid_t pid) {
    mach_vm_address_t addr = 0;
    while (true) {
        mach_vm_size_t size = 0;
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t obj = MACH_PORT_NULL;
        kern_return_t kr = mach_vm_region(task, &addr, &size, VM_REGION_BASIC_INFO_64,
                                          (vm_region_info_t)&info, &count, &obj);
        if (kr != KERN_SUCCESS) break;
        if (obj) mach_port_deallocate(mach_task_self(), obj);
        char path[PATH_MAX] = {0};
        if (proc_regionfilename(pid, addr, path, sizeof(path)) > 0) {
            if (strstr(path, "libdyld.dylib")) return (uintptr_t)addr;
        }
        addr += size;
    }
    return 0;
}

// 主入口：把 dylibPath 注入到 processName 里
bool InjectDylib(const char* processName, const char* dylibPath) {
    pid_t pid = find_pid_by_name(processName);
    if (pid <= 0) { NSLog(@"[inject] process not found: %s", processName); return false; }

    task_t task = MACH_PORT_NULL;
    if (task_for_pid(mach_task_self(), pid, &task) != KERN_SUCCESS) {
        NSLog(@"[inject] task_for_pid failed (需要越狱/entitlement)");
        return false;
    }

    // 1) 写路径字符串
    size_t pathLen = strlen(dylibPath) + 1;
    mach_vm_address_t remotePath = 0;
    if (mach_vm_allocate(task, &remotePath, pathLen, VM_FLAGS_ANYWHERE) != KERN_SUCCESS) {
        NSLog(@"[inject] vm_allocate failed"); return false;
    }
    if (mach_vm_write(task, remotePath, (vm_offset_t)dylibPath,
                      (mach_msg_type_number_t)pathLen) != KERN_SUCCESS) {
        NSLog(@"[inject] vm_write failed"); return false;
    }

    // 2) 找 dlopen 地址（本地 dlopen 相对 libdyld 的偏移 + 对方的 libdyld 基址）
    uintptr_t localDlopen    = (uintptr_t)dlsym(RTLD_DEFAULT, "dlopen");
    uintptr_t localDyldBase  = 0;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char* nm = _dyld_get_image_name(i);
        if (nm && strstr(nm, "libdyld.dylib")) {
            localDyldBase = (uintptr_t)_dyld_get_image_header(i);
            break;
        }
    }
    uintptr_t remoteDyldBase = remote_dyld_base(task, pid);
    if (!localDyldBase || !remoteDyldBase) { NSLog(@"[inject] dyld base not found"); return false; }
    uintptr_t remoteDlopen = remoteDyldBase + (localDlopen - localDyldBase);
    NSLog(@"[inject] dlopen local=%lx remote=%lx", localDlopen, remoteDlopen);

    // 3) 远程线程：调 dlopen(remotePath, RTLD_NOW) 然后 thread_exit
    //    arm64 下给一段极简 stub：
    //      mov x0, remotePath ; mov x1, #2 ; mov x8, remoteDlopen ; blr x8
    //      mov x0, #0 ; mov x8, remoteThreadExit ; blr x8
    //    真实工程里用汇编壳（一个 .S 文件）把这段机器码塞进对方栈上跑。
    //
    //    这里给出结构，机器码要按目标架构生成（arm64 / arm64e 指针带 PAC，慎用）。
    NSLog(@"[inject] stub 需要按 arm64/arm64e 生成，见 inject_stub.S");
    NSLog(@"[inject] 若已用 libjailbreak（原版那套），改用 jbclient 的 inject 接口更稳");

    mach_port_deallocate(mach_task_self(), task);
    return true;
}

// 检查游戏是否在跑（主界面 START HACK 按钮用）
bool IsGameRunning(const char* processName) {
    return find_pid_by_name(processName) > 0;
}

} // extern "C"
