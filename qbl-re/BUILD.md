# 一行命令出 tipa（GitHub Actions）

## 你要做的（5 分钟）

1. 在 GitHub 建一个**空仓库**（Private 也行）；
2. 把 `out/qbl-re/` 这个文件夹**整个**传上去（网页拖拽上传就行）；
3. 进仓库 → **Actions** 标签 → 左边选 `build-tipa` → 右边 **Run workflow**；
4. 等 3~5 分钟 → 进这次运行 → 页面底部 **Artifacts** → 下载 `QBLESP-tipa.zip`。

里面有三个文件：

```
QBLESP-Release-1.tipa     ← 装这个
libespcustom.dylib        ← 注入游戏的那块（已经打进 tipa，单独留一份备用）
QBLESP                    ← App 主程序（备用）
```

## 它自动干了什么

```
1. 拉 imgui v1.87（原版用的就是这个版本）
2. 编 payload：esp/overlay/aimbot/items/visibility/projectile/scanner → libespcustom.dylib
3. 编 App  ：main.mm + inject_libjailbreak.mm + settings_view.mm → QBLESP
4. 打包    ：Payload/QBLESP.app/{QBLESP, Info.plist, libespcustom.dylib, PkgInfo}
5. 压成    ：QBLESP-Release-1.tipa
```

## 装到手机上

**TrollStore**（推荐）：
把 tipa 传进手机 → 用 TrollStore 打开 → Install。它自己伪签名。

**或者 Filza**：
解压后把 `Payload/QBLESP.app` 丢到 `/var/containers/Bundle/Application/`，respring。

## 第一次运行会发生什么

1. 打开 App，界面是「QBL ESP HACK」+ START HACK（没登录、没卡密）；
2. 先开游戏（`druid`），App 状态会从 `INACTIVE` 变 `READY`；
3. 点 **START HACK** → 它会用 libjailbreak 注入 payload：
   ```
   mach_process_checkin → set_process_debugged → steal_ucred → trust_file
   → task_for_pid(druid) → 远程线程 dlopen(libespcustom.dylib)
   ```
4. 游戏里出现 ESP 绘制；同时日志会打印 `[scan]` 开头的**自动扫描结果**。

## 关于自动扫描

第一次跑 `offsets.h` 里是占位值（`g_off.gworld == 0`），所以它会自己扫一遍，日志长这样：

```
[scan] base=104b08000 regions=...
[scan] actor-array candidates: 3
[scan]   arr=... num=57
[scan] HIT arr=... num=57  actorRef=...  levelRef=...
```

把这些数字发我，我帮你换算成 `offsets.h` 的值（或者你自己按注释填也行）。

## 如果编译报错

最常见的三种：

| 报错 | 原因 | 处理 |
|---|---|---|
| `imgui.h not found` | imgui 没拉下来 | 看第 2 步日志，git clone 是否成功 |
| `Use of undeclared identifier 'g_off'` | 头文件顺序 | 检查 `selfbuild/offsets.h` 里 `g_off` 的定义没被改坏 |
| `undefined symbol: _OBJC_CLASS_$_ESPSettingsVC` | 设置页没链进 App | `ci/build_app.sh` 里要有 `settings_view.mm` |

把报错日志贴给我，我直接改。
