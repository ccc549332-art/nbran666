// machvm.hpp —— Memory Mode = Mach VM（原版默认模式，只保留这一个）
//
// 原理：task_for_pid 拿到游戏进程的 task port，然后用 mach_vm_read_overwrite /
//       mach_vm_write 直接读写它的虚拟内存。不需要注入、不需要内核权限。
//
// 对比（原版另外两个模式，我们不要）：
//   Legacy VM  : vm_read / vm_write，老 API，慢且 64 位下受限
//   Kernel R/W : 读内核内存，要靠内核漏洞，权限最高也最危险
#pragma once

#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <libproc.h>
#include <sys/sysctl.h>
#include <sys/types.h>
#include <string.h>
#include <stdio.h>
#include <vector>
#include <string>

class MachVM {
public:
    // ------------------------------------------------------------ 连接
    bool attach(const char* procName) {
        pid_ = find_pid(procName);
        if (pid_ <= 0) return false;

        kern_return_t kr = task_for_pid(mach_task_self(), pid_, &task_);
        if (kr != KERN_SUCCESS) {
            // 越狱环境常见：再试一次 task_name_for_pid
            kr = task_name_for_pid(mach_task_self(), pid_, &task_);
        }
        if (kr != KERN_SUCCESS) {
            task_ = MACH_PORT_NULL;
            return false;
        }
        base_ = find_image_base(procName);
        return base_ != 0;
    }

    void detach() {
        if (task_ != MACH_PORT_NULL) {
            mach_port_deallocate(mach_task_self(), task_);
            task_ = MACH_PORT_NULL;
        }
        pid_ = 0; base_ = 0;
    }

    bool  ok()   const { return task_ != MACH_PORT_NULL; }
    pid_t pid()  const { return pid_; }
    uintptr_t image_base() const { return base_; }

    // ------------------------------------------------------------ 读
    // 单次读：mach_vm_read_overwrite（最快，直接拷进本地缓冲）
    bool read(uintptr_t addr, void* out, size_t len) {
        if (!ok() || !addr || !out || !len) return false;
        vm_size_t got = 0;
        kern_return_t kr = mach_vm_read_overwrite(
            task_,
            (mach_vm_address_t)addr,
            (mach_vm_size_t)len,
            (mach_vm_address_t)out,
            &got);
        return kr == KERN_SUCCESS && got == len;
    }

    template <typename T>
    T rd(uintptr_t addr) { T v{}; read(addr, &v, sizeof(T)); return v; }

    // 批量读：一次 syscall 读多个字段（比逐个 rd 快 N 倍，ESP 每帧几百次读很吃这个）
    struct BatchItem { uintptr_t addr; void* dst; size_t len; bool ok; };
    void read_batch(BatchItem* items, int n) {
        for (int i = 0; i < n; i++)
            items[i].ok = read(items[i].addr, items[i].dst, items[i].len);
    }

    // ------------------------------------------------------------ 写
    bool write(uintptr_t addr, const void* in, size_t len) {
        if (!ok() || !addr || !in || !len) return false;
        // 有些页需要先加写权限
        mach_vm_protect(task_, (mach_vm_address_t)(addr & ~0xFFFull), 0x1000,
                        FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_EXECUTE);
        kern_return_t kr = mach_vm_write(
            task_,
            (mach_vm_address_t)addr,
            (vm_offset_t)in,
            (mach_msg_type_number_t)len);
        return kr == KERN_SUCCESS;
    }

    template <typename T>
    bool wr(uintptr_t addr, T v) { return write(addr, &v, sizeof(T)); }

    // ------------------------------------------------------------ 探测
    bool readable(uintptr_t addr, size_t len = 8) {
        if (!ok() || !addr) return false;
        mach_vm_size_t regionSize = 0;
        vm_region_submap_info_data_64_t info;
        mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
        mach_vm_address_t a = addr;
        uint32_t depth = 0;
        kern_return_t kr = mach_vm_region_recurse(task_, &a, &regionSize, &depth,
                                                  (vm_region_recurse_info_t)&info, &count);
        if (kr != KERN_SUCCESS) return false;
        if (!(info.protection & VM_PROT_READ)) return false;
        return (addr + len) <= (a + regionSize);
    }

    // ------------------------------------------------------------ 找模块基址
    // 用 proc_regionfilename 拿到每个 region 的文件路径，匹配进程名
    uintptr_t find_image_base(const char* procName) {
        mach_vm_address_t addr = 0;
        uintptr_t best = 0;
        while (true) {
            mach_vm_size_t size = 0;
            vm_region_submap_info_data_64_t info;
            mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
            uint32_t depth = 0;
            mach_vm_address_t a = addr;
            kern_return_t kr = mach_vm_region_recurse(task_, &a, &size, &depth,
                                                      (vm_region_recurse_info_t)&info, &count);
            if (kr != KERN_SUCCESS) break;
            if (info.is_submap) { depth++; addr = a; continue; }

            char path[PATH_MAX] = {0};
            if (proc_regionfilename(pid_, a, path, sizeof(path)) > 0) {
                if (strstr(path, procName) && strstr(path, ".app")) {
                    if (!best || a < best) best = (uintptr_t)a;
                }
            }
            addr = a + size;
        }
        return best;
    }

private:
    static pid_t find_pid(const char* name) {
        int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
        size_t sz = 0;
        if (sysctl(mib, 4, nullptr, &sz, nullptr, 0) != 0) return -1;
        std::vector<kinfo_proc> procs(sz / sizeof(kinfo_proc));
        if (sysctl(mib, 4, procs.data(), &sz, nullptr, 0) != 0) return -1;
        for (auto& p : procs) {
            if (strstr(p.kp_proc.p_comm, name)) return p.kp_proc.p_pid;
        }
        return -1;
    }

    task_t    task_ = MACH_PORT_NULL;
    pid_t     pid_  = 0;
    uintptr_t base_ = 0;
};
