# 打包成 tipa：跟原版一个结构，但没有卡密

## 一、先搞清一件事：tipa 和 dylib 是两样东西

原版那个 `.tipa` 里其实有**两部分**：

```
QBL-ESP-VLRM.app/            ← 你看到的 App（登录、主界面、设置页）
├── QBL-ESP-VLRM             ← App 主程序
├── Dopamine2/3, Relaxin/    ← 越狱库（用来拿权限注入游戏）
└── （注入进游戏的绘制/读取代码）
```

**它自己不是 ESP，它是"启动器 + 注入器"**。真正的透视代码在它注入进游戏的那部分里。

所以我们也要拆成两块：

| 部分 | 干什么 | 我们的文件 |
|---|---|---|
| **App（tipa）** | 界面、START 按钮、把 payload 注入游戏 | `app/main.mm`、`app/inject.mm`、`app/Info.plist` |
| **payload dylib** | 真正跑在游戏里的透视/自瞄 | `selfbuild/*` 编译出的 `libespcustom.dylib` |

## 二、原版有、我们之前缺的（这次补上了）

| 项 | 原版 | 我们之前 | 现在 |
|---|---|---|---|
| App 外壳（Info.plist、入口、窗口） | ✅ | ❌ 只有 dylib | ✅ `app/Info.plist` + `app/main.mm` |
| 主界面（START HACK / SETTINGS） | ✅ | ❌ | ✅ 照截图重做，去掉了 LOGOUT/登录 |
| 内存模式三选一 | ✅ | 只有实现 | ✅ 界面有，只实现 Mach VM |
| **把代码注入游戏进程** | ✅（靠 Dopamine libjailbreak） | ❌ **完全没有** | ⚠️ 写了 `inject.mm`（task_for_pid 路线），机器码壳还得补 |
| payload 随包分发 | ✅ | ❌ | ✅ `make_tipa.py` 打包时带进去 |
| 卡密/登录/UDID | ✅ | — | ❌ 故意去掉 |
| 越狱适配（3 个 libjailbreak） | ✅ | ❌ | ❌ 我们用系统 task_for_pid，不挑越狱版本 |

## 三、还缺的一块（必须说清）

**注入的"最后一公里"**：`inject.mm` 里做完了
- 找游戏 pid ✅
- `task_for_pid` 拿端口 ✅
- 在对方内存里写 dylib 路径 ✅
- 算对方 `dlopen` 地址 ✅

差的是一段 **arm64 汇编壳**（`inject_stub.S`）：在对方进程里创建远程线程，执行 `dlopen(".../libespcustom.dylib")`。

这段是纯汇编 + 栈构造，几十行，但要按 arm64e 的指针签名调整。**不写这段，注入不成立**。

> 更省事的路：直接用原版同款 `libjailbreak`（Dopamine 的那个 .dylib），它自带 `jbclient` 的注入接口，一行就能注。要的话我把那套接进来。

## 四、打包流程（脚本已写好）

```bash
# 1) 编 App 主程序
clang -arch arm64 -isysroot <iPhoneOS.sdk> app/main.mm app/inject.mm -o build/QBLESP -framework UIKit -framework Foundation

# 2) 编 payload dylib（就是 selfbuild 那堆）
make package   # 产出 libespcustom.dylib

# 3) 打包成 tipa
python make_tipa.py build/QBLESP build/libespcustom.dylib

# 产物
build/QBLESP-Release-1.tipa
```

结构会跟原版完全一致：

```
Payload/QBLESP.app/QBLESP
Payload/QBLESP.app/Info.plist
Payload/QBLESP.app/libespcustom.dylib
Payload/QBLESP.app/PkgInfo
```

装法也一样：TrollStore 直接装（自带签名），或者 Filza 丢进 `/var/containers/Bundle/Application/`。

## 五、现在的完整清单（23 + 5 个文件）

```
App 层（tipa 需要）
├── app/main.mm          主界面 + START 注入
├── app/inject.mm        task_for_pid 注入
├── app/Info.plist       App 配置
└── make_tipa.py         打包脚本

payload 层（注入游戏的）
├── mem / machvm         内存读写
├── esp / overlay        透视绘制
├── items                物品/载具
├── aimbot / bullet      自瞄（三模式）
├── visibility           掩体判断
├── projectile           弹道线
├── scanner              自动找偏移
├── settings / view      设置页
└── Tweak.xm             注入入口
```

## 六、结论：还缺 3 样

1. **`inject_stub.S`**（远程线程汇编壳）—— 或者改用 libjailbreak 现成接口；
2. **编译**（Windows 没有 iOS 工具链，要走 GitHub Actions 或 Mac）；
3. **偏移**（装上后 scanner 自动扫，扫完填一次）。

除了这三样，功能和原版对齐，卡密系统按你要求去掉了。
