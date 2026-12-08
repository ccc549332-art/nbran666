// mem.hpp —— 进程内内存读写（注入到游戏进程后可直接访问）
#pragma once
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdint.h>
#include <string.h>
#include <mach-o/dyld.h>

class Mem {
public:
    static task_t task() {
        static task_t t = mach_task_self();
        return t;
    }

    static bool read(uintptr_t addr, void* out, size_t len) {
        if (!addr) return false;
        vm_size_t got = 0;
        kern_return_t kr = mach_vm_read_overwrite(
            task(), (mach_vm_address_t)addr, (mach_vm_size_t)len,
            (mach_vm_address_t)out, &got);
        return kr == KERN_SUCCESS && got == len;
    }

    static bool write(uintptr_t addr, const void* in, size_t len) {
        if (!addr) return false;
        return mach_vm_write(task(), (mach_vm_address_t)addr,
                             (vm_offset_t)in, (mach_msg_type_number_t)len) == KERN_SUCCESS;
    }

    template <typename T>
    static T rd(uintptr_t addr) { T v{}; read(addr, &v, sizeof(T)); return v; }

    template <typename T>
    static bool wr(uintptr_t addr, T v) { return write(addr, &v, sizeof(T)); }

    static bool readable(uintptr_t addr, size_t len = 8) {
        if (!addr) return false;
        vm_size_t got = 0;
        char buf[8];
        kern_return_t kr = mach_vm_read_overwrite(
            task(), (mach_vm_address_t)addr, (mach_vm_size_t)(len > 8 ? 8 : len),
            (mach_vm_address_t)buf, &got);
        return kr == KERN_SUCCESS;
    }
};

// 模块基址
static inline uintptr_t image_base_for(const char* name) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char* n = _dyld_get_image_name(i);
        if (n && strstr(n, name)) return (uintptr_t)_dyld_get_image_header(i);
    }
    return 0;
}
