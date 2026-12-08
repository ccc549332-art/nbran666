// mem_task.hpp —— 跨进程 mach_vm 读写（独立 helper 进程模式）
// 用途：如果你不想注入游戏，而是做一个"helper"，用 task_for_pid 拿 task port 再读写。
// 前提：越狱 + amfid 签名绕过（否则 task_for_pid 对第三方 App 返回 KERN_FAILURE）
#pragma once
#include <mach/mach.h>
#include <stdint.h>
#include <string.h>

class TaskMem {
public:
    bool attach(const char* procName) {
        pid_t pid = find_pid(procName);
        if (pid <= 0) return false;
        kern_return_t kr = task_for_pid(mach_task_self(), pid, &task_);
        if (kr != KERN_SUCCESS) { task_ = MACH_PORT_NULL; return false; }
        base_ = find_image_base(pid);
        return base_ != 0;
    }

    void detach() {
        if (task_ != MACH_PORT_NULL) { mach_port_deallocate(mach_task_self(), task_); task_ = MACH_PORT_NULL; }
    }

    uintptr_t base() const { return base_; }

    bool read(uintptr_t addr, void* out, size_t len) {
        if (task_ == MACH_PORT_NULL || !addr) return false;
        vm_size_t got = 0;
        return mach_vm_read_overwrite(task_, (mach_vm_address_t)addr,
                                      (mach_vm_size_t)len,
                                      (mach_vm_address_t)out, &got) == KERN_SUCCESS && got == len;
    }

    bool write(uintptr_t addr, const void* in, size_t len) {
        if (task_ == MACH_PORT_NULL || !addr) return false;
        return mach_vm_write(task_, (mach_vm_address_t)addr,
                             (vm_offset_t)in, (mach_msg_type_number_t)len) == KERN_SUCCESS;
    }

    template <typename T> T rd(uintptr_t a) { T v{}; read(a, &v, sizeof(T)); return v; }
    template <typename T> bool wr(uintptr_t a, T v) { return write(a, &v, sizeof(T)); }

private:
    static pid_t find_pid(const char* name) {
        int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
        size_t sz = 0;
        if (sysctl(mib, 4, nullptr, &sz, nullptr, 0) != 0) return -1;
        auto* procs = (kinfo_proc*)malloc(sz);
        if (sysctl(mib, 4, procs, &sz, nullptr, 0) != 0) { free(procs); return -1; }
        pid_t found = -1;
        int n = (int)(sz / sizeof(kinfo_proc));
        for (int i = 0; i < n; i++) {
            if (strstr(procs[i].kp_proc.p_comm, name)) { found = procs[i].kp_proc.p_pid; break; }
        }
        free(procs);
        return found;
    }

    static uintptr_t find_image_base(pid_t pid) {
        // 简化：读 /proc 不存在于 iOS，实际用 vm_region_recurse 遍历找 __TEXT
        // 这里留接口，实现见 readme
        return 0;
    }

    task_t task_ = MACH_PORT_NULL;
    uintptr_t base_ = 0;
};
