# Memory Mode = Mach VM（只要这一个）

## 大白话：这张图上的三个模式是啥

| 模式 | 干什么 | 我们 |
|---|---|---|
| **Mach VM** | 用任务端口 + `mach_vm_read_overwrite` / `mach_vm_write` 读写游戏内存。现代 API，快、稳、够用 | ✅ 已实现 `machvm.hpp` |
| Legacy VM | `vm_read` / `vm_write`，iOS 早期接口，64 位下已被限制，慢 | ❌ 丢掉 |
| Kernel R/W | 直接读内核内存，得靠内核漏洞，权限最高也最容易把手机搞崩 | ❌ 丢掉 |

## 一个概念别混

**Mach VM 是"读内存"，不是"注入"。**

- 读血、读骨骼、读坐标、读敌人列表 → 全走 Mach VM；
- 要在游戏画面上画框 → 还是得有个渲染层（dylib 注入，或者系统的窗口服务）。

原版是两条腿：**注入一个渲染层 + 用 Mach VM 读内存**。我们现在也是这两条腿。

## 代码在哪

```c
// machvm.hpp —— 完整实现
MachVM vm;
if (!vm.attach("druid")) { NSLog(@"attach failed"); return; }
uintptr_t base = vm.image_base();          // 自动扫 region + proc_regionfilename 找主模块

float hp = vm.rd<float>(actor + off.health);      // 读
vm.wr<float>(pc + off.control_rotation, 12.5f);    // 写

// 批量读（ESP 每帧几百次读，必须批量，否则卡）
MachVM::BatchItem batch[] = {
    { actor + off.playerstate, &ps,  8, false },
    { actor + off.mesh,        &mesh,8, false },
};
vm.read_batch(batch, 2);
```

## 两种用法

### 用法 A：注入游戏进程（推荐，就是原版的做法）
游戏进程里直接 `mach_task_self()`，等价于 `Mem::` 那套（`mem.hpp`）。不用 `task_for_pid`，零权限问题，最快。

### 用法 B：独立 App 跨进程读
用 `machvm.hpp` 的 `attach("druid")`，里面做了：
- `sysctl(KERN_PROC_ALL)` 找 pid
- `task_for_pid`（失败自动退 `task_name_for_pid`）
- 遍历 `mach_vm_region_recurse` + `proc_regionfilename` 找主模块基址
- `read_batch()` 批量读，避免每帧几百次 syscall 卡死

> 注意：iOS 上 `task_for_pid` 对第三方 App 默认拒绝，要靠越狱的 amfid 绕过（Dopamine 自带）。所以原版才把 `Dopamine2/3`、`Relaxin` 三个版本的 `libjailbreak.dylib` 一起打包。

## 设置里对应哪个字段

原版设置结构里有 `setting.MemoryMode`，就是图上那个分段控件：

```c
setting.MemoryMode = 0;   // 0=Mach VM（默认，我们只支持这个）
                       // 1=Legacy VM（已弃用）
                       // 2=Kernel R/W（已弃用）
```

我们的 `settings.h` 保留字段但只实现 0，界面上另外两项可以留着显示（跟原版一致），选了也走 Mach VM。
