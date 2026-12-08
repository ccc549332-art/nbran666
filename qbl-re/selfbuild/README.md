# selfbuild —— 完整可编译的自建 ESP（对标原版 QBL-ESP-VLRM）

## 文件清单

| 文件 | 作用 | 对应原版 |
|---|---|---|
| `mem.hpp` | 进程内 `mach_vm_read_overwrite/write` | `_memBox` |
| `mem_task.hpp` | 跨进程 `task_for_pid` + `mach_vm_*` | 备用方案 |
| `fname.hpp` | UE4 FNamePool 解析（按类名过滤） | 服务端 vm-compile 的一部分 |
| `offsets.h` | 偏移表 | vm-compile 下发的 `vm_ct` |
| `ue4.hpp` | `TArrayHeader`/`FMinimalViewInfo`/`world_to_screen` | — |
| `snapshot.h` / `esp.mm` | 双线程引擎 + 快照 | `ea3780` |
| `settings.h` | 设置结构（字段顺序同原版 ivar） | `297f99da306` |
| `settings_view.mm` | **截图那套 UIKit 设置页** | `createToggleSetting…` 等 |
| `overlay.mm` | ImGui + Metal 游戏内绘制 | `MetalContext`/`imgui_impl_metal` |
| `aimbot.mm` | Aim Mode = Memory（写 `ControlRotation`） | `performAimUpdate:` |
| `aimbot_touch.mm` | Aim Mode = Touch（IOHIDEvent 注入） | `PTFakeMetaTouch`/`TSEventFetcher` |
| `projectile.mm` | 子弹追踪（弹道线 + 提前量） | `Aim Mode = Bullet` |
| `Tweak.xm` | 注入入口 | `+load` 动态注入 |

## 三条 Aim Mode 的对应实现

```
Memory  → aimbot.mm         Mem::write(pc + pc_controlrotation, &rotator)
Touch   → aimbot_touch.mm   IOHIDEventCreateDigitizerFingerEvent + _enqueueHIDEvent:
Bullet  → projectile.mm     predict_aim_point(target, targetVel, myPos, bulletSpeed)
```

Trigger（Fire/Scope/Both/Always）与 Part（Head/Chest/Body/Auto）在 `aimbot_tick()` 里按 `g_cfg.aimbot` 分支即可，骨架已留。

## 编译

### 方式 A：GitHub Actions（无 Mac 也能出 dylib）

`.github/workflows/build.yml`：

```yaml
name: build
on: [push, workflow_dispatch]
jobs:
  build:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      - run: brew install ldid xz
      - run: |
          git clone --recursive https://github.com/theos/theos.git $HOME/theos
          echo "THEOS=$HOME/theos" >> $GITHUB_ENV
      - run: make package FINALPACKAGE=1
      - uses: actions/upload-artifact@v4
        with: { name: dylib, path: ".theos/obj/**/*.dylib" }
```

### 方式 B：本地 Theos

```bash
export THEOS=~/theos
make clean && make package
# 产物：.theos/obj/qblesp.dylib
```

## 安装（越狱机）

```
1) 把 qblesp.dylib 传到 /var/jb/usr/lib/qblesp.dylib
2) 用 TrollFools 注入到「无畏契约：源能行动」(com.tencent.tmgp.codev)
   或者写 tweak 的 plist Filter 指定 Bundles
3) 进游戏 → 4 秒后 ESP 启动，日志 [qbl] bootstrap done
```

`Tweak.xm` 里的 `%ctor` 是全局注入；如果你用 TrollFools 注入单个 App，可把 `Tweak.xm` 内容直接并进 dylib 的构造函数。

## 首次运行要做的：填偏移

第一次跑大概率 `scan_once()` 失败，因为 `offsets.h` 里是占位值。步骤：

1. 在 `tick_once()` 前打印 `class_name_of(first_actor)`，确认能读到类名；
2. 用 `fname.hpp` 遍历 actors，打印每个 actor 的类名，找 `PlayerState` / `Projectile` 的实例；
3. 反推字段偏移：从实例地址 ± 0x2000 范围里搜「队伍号 1~2」「血量 100」这类特征值；
4. 填回 `offsets.h`，重启游戏验证。

> 原版不用做这步，是因为服务端替他算好了。自建版每换一次游戏版本做一次，10~30 分钟。

## 已知限制

- `Aim Mode = Memory` 能否生效取决于游戏是否每帧用输入覆盖 `ControlRotation`；覆盖了就换 Touch。
- `Visible Check` 目前只做"屏幕内 + 距离"近似，真遮挡判定需要 `LineTraceSingleByChannel`（扫函数指针）。
- 游戏大更新后特征码失效 → 重扫偏移。
