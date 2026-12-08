// machcompat.hpp —— 内存/任务 API 的运行时解析层
//
// 为什么要这么写：
//   1) Xcode 16+/26 的 iPhoneOS SDK 里，<mach/mach_vm.h> 第一行就是 #error，
//      mach_vm_* 全部不可用；
//   2) vm_* 系列在不同 SDK 里声明位置不稳定（有的在 vm_map.h，有的挪进 mach_vm.h），
//      自己 extern 声明有"重复声明冲突"的风险；
//   3) task_for_pid 在 iOS SDK 里时有时无。
//
// 所以：全部通过 dlsym 运行时取函数指针。
//   · 不 include 任何会被 #error 的头
//   · 不产生重复声明
//   · 符号在 libsystem_kernel 里一直存在
#include <mach/mach.h>
#include <mach/vm_region.h>
#include <mach/vm_prot.h>
#include <mach/vm_statistics.h>
#include <stdint.h>
#include <stddef.h>
#include <dlfcn.h>
#include <string.h>

// ---------------------------------------------------------------- 函数指针类型
typedef kern_return_t (*fn_read_overwrite)(vm_map_t, vm_address_t, vm_size_t,
                                           vm_address_t, vm_size_t*);
typedef kern_return_t (*fn_write)(vm_map_t, vm_address_t, vm_offset_t, mach_msg_type_number_t);
typedef kern_return_t (*fn_read)(vm_map_t, vm_address_t, vm_size_t,
                                 vm_offset_t*, mach_msg_type_number_t*);
typedef kern_return_t (*fn_deallocate)(vm_map_t, vm_address_t, vm_size_t);
typedef kern_return_t (*fn_region64)(vm_map_t, vm_address_t*, vm_size_t*,
                                     vm_region_flavor_t, vm_region_info_t,
                                     mach_msg_type_number_t*, mach_port_t*);
typedef kern_return_t (*fn_allocate)(vm_map_t, vm_address_t*, vm_size_t, int);
typedef kern_return_t (*fn_protect)(vm_map_t, vm_address_t, vm_size_t, boolean_t, vm_prot_t);
typedef kern_return_t (*fn_task_for_pid)(mach_port_t, int, mach_port_t*);

struct MachAPI {
    fn_read_overwrite read_overwrite = nullptr;
    fn_write          write          = nullptr;
    fn_read           read           = nullptr;
    fn_deallocate     deallocate     = nullptr;
    fn_region64       region64       = nullptr;
    fn_allocate       allocate       = nullptr;
    fn_protect        protect        = nullptr;
    fn_task_for_pid   task_for_pid   = nullptr;
    bool              ok             = false;

    MachAPI() {
        void* h = dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY);
        if (!h) h = RTLD_DEFAULT;

        read_overwrite = (fn_read_overwrite)dlsym(h, "vm_read_overwrite");
        write          = (fn_write)dlsym(h, "vm_write");
        read           = (fn_read)dlsym(h, "vm_read");
        deallocate     = (fn_deallocate)dlsym(h, "vm_deallocate");
        region64       = (fn_region64)dlsym(h, "vm_region_64");
        allocate       = (fn_allocate)dlsym(h, "vm_allocate");
        protect        = (fn_protect)dlsym(h, "vm_protect");
        task_for_pid   = (fn_task_for_pid)dlsym(h, "task_for_pid");

        ok = read_overwrite && write && region64 && allocate && protect;
    }
};

static inline MachAPI& mc() {
    static MachAPI a;      // 每个编译单元一份，首次调用时初始化
    return a;
}

// ---------------------------------------------------------------- 包装
static inline kern_return_t x_read(task_t task, uint64_t addr, void* out, size_t len, size_t* got) {
    if (!len) return KERN_SUCCESS;
    if (mc().read_overwrite) {
        vm_size_t g = 0;
        kern_return_t kr = mc().read_overwrite((vm_map_t)task, (vm_address_t)addr,
                                               (vm_size_t)len,
                                               (vm_address_t)(uintptr_t)out, &g);
        if (got) *got = (size_t)g;
        return kr;
    }
    // 兜底：vm_read + memcpy + vm_deallocate
    if (!mc().read || !mc().deallocate) return KERN_FAILURE;
    vm_offset_t buf = 0;
    mach_msg_type_number_t cnt = 0;
    kern_return_t kr = mc().read((vm_map_t)task, (vm_address_t)addr, (vm_size_t)len, &buf, &cnt);
    if (kr != KERN_SUCCESS) return kr;
    size_t n = (cnt < len) ? cnt : len;
    memcpy(out, (void*)(uintptr_t)buf, n);
    if (got) *got = n;
    if (mc().deallocate) mc().deallocate((vm_map_t)task, buf, cnt);
    return (n == len) ? KERN_SUCCESS : KERN_FAILURE;
}

static inline kern_return_t x_write(task_t task, uint64_t addr, const void* in, size_t len) {
    if (!mc().write) return KERN_FAILURE;
    return mc().write((vm_map_t)task, (vm_address_t)addr, (vm_offset_t)(uintptr_t)in,
                      (mach_msg_type_number_t)len);
}

static inline kern_return_t x_region(task_t task, uint64_t* addr, uint64_t* size, int flavor,
                                     vm_region_info_t info, mach_msg_type_number_t* count,
                                     mach_port_t* obj) {
    if (!mc().region64) return KERN_FAILURE;
    vm_address_t a = (vm_address_t)*addr;
    vm_size_t    s = 0;
    kern_return_t kr = mc().region64((vm_map_t)task, &a, &s, (vm_region_flavor_t)flavor,
                                     info, count, obj);
    if (addr) *addr = (uint64_t)a;
    if (size) *size = (uint64_t)s;
    return kr;
}

static inline kern_return_t x_allocate(task_t task, uint64_t* addr, size_t size) {
    if (!mc().allocate) return KERN_FAILURE;
    vm_address_t a = (vm_address_t)*addr;
    kern_return_t kr = mc().allocate((vm_map_t)task, &a, (vm_size_t)size, VM_FLAGS_ANYWHERE);
    if (addr) *addr = (uint64_t)a;
    return kr;
}

static inline kern_return_t x_protect(task_t task, uint64_t addr, size_t size, int set_max,
                                      vm_prot_t prot) {
    if (!mc().protect) return KERN_FAILURE;
    return mc().protect((vm_map_t)task, (vm_address_t)addr, (vm_size_t)size,
                        (boolean_t)set_max, prot);
}

static inline kern_return_t x_task_for_pid(int pid, mach_port_t* out) {
    if (!mc().task_for_pid) return KERN_FAILURE;
    return mc().task_for_pid(mach_task_self(), pid, out);
}
