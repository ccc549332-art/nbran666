# 下一步执行手册（Frida 路线）

> 需要：一台越狱 iPhone（iOS 15.0–16.6.x，Dopamine 系）+ 电脑；App 本身自带 `Dopamine2/3`、`Relaxin` 三套越狱库，作者就是按这个环境发的包。

---

## 0. 结论先给

**是，下一步就是 Frida。** 原因很硬：

- 这壳的真实方法全是 `+load` 里 `class_replaceMethod(sel_registerName(...), imp)` 动态注入的，静态 class-dump 只有 `+load`；**只有运行时拦 `class_replaceMethod` 才能拿到「类名 → selector → IMP」全表**，这是后面所有定点 hook / patch 的地基。
- 卡密判定（签名校验、lease 有效性、`ready/expired` 比较、错误码映射）全在客户端，运行时改寄存器最省事。
- 静态改包也能做，但每次都要重签重装，试错成本高；先用 Frida 把判定点跑通，再固化成字节 patch。

---

## 1. 设备侧准备

```bash
# 1) 越狱：Dopamine (15.0–16.6.x) 或 TrollStore 环境
# 2) 装 Frida（推荐官方源）
#    Silex/Zebra 添加源: https://build.frida.re
#    或手动部署 frida-server：
scp frida-server-16.x.x-ios-arm64 /var/jb/usr/sbin/frida-server
ssh root@[DEVICE_IP] 'chmod +x /var/jb/usr/sbin/frida-server && /var/jb/usr/sbin/frida-server -D &'
```

PC 端版本必须与 server 一致：

```bash
pip install -U frida frida-tools
frida --version          # 与设备上 frida-server 版本对齐
frida-ps -U | head       # 能列进程就通了
```

装 App：把 `无畏契约-Release-1.tipa` 丢进 TrollStore 安装（自带越狱库，别用普通签名安装）。
装完**先手动启动一次**，让它停在登录页 —— 后面 attach 用。

---

## 2. 先只跑反调试中和（验证环境）

```bash
frida -U -n QBL-ESP-VLRM -l out/qbl-re/qbl_early.js
```

预期输出：

```
[*] neutralised brk #1: 679
[*] neutralised exit-svc: 674
[*] anti-debug neutralised, attach 安全
```

数字对不上说明镜像没加载完或进程不对（`frida-ps -U` 确认名字）。

**为什么必须这一步**：样本在 **2474 处**内联了 `svc #0x80`（裸系统调用，绕过 libc，hook `ptrace()` 无效），其中 674 处是 `exit(0x6c)` 自杀、679 处是 `brk #1` 主动崩溃。不中和就 `brk` 秒退。

---

## 3. 跑侦察（拿动态方法表）

```bash
frida -U -n QBL-ESP-VLRM -l out/qbl-re/qbl_early.js -l out/qbl-re/qbl_hook.js 2>&1 | tee qbl_recon.log
```

`qbl_hook.js` 默认 `CONF.dump = true, logAuth = true, hardBypass = false`，会输出两类行：

```
[INJECT] e4936852344c3342473cde  startHack  imp=0x13f0c4  types=v@:
[INJECT] 3fd8f3d65b6b85          qbl_v03    imp=0x0e2a80  types=B@:
[AUTH] -> authvm_dispatch("POST", "/api/v6/auth/login", ...)
[AUTH] <- authvm_dispatch ret=0x...
```

**这一步的产物就是这张表**（这壳唯一可靠的破点）。拿 `qbl_recon.log` 存好。

### 3.1 从表里挑目标

按优先级筛：

```bash
grep -E 'types=B@:' qbl_recon.log | grep -Ei 'valid|licen|session|lease|active|ready|verify|gate|unlock|login'
```

`types=B@:` = 返回 BOOL 的实例方法 → 最容易一刀切（强制返回 1）。
典型的几个类：
- `3fd8f3d65b6b85` —— 根容器（`_hasStartedApp`、loading、`qbl_v01..v19`）
- `e4936852344c3342473cde` —— 主面板（`userInfoLabel` / `statusLabel` / `startStopIndicator` / `logoutIndicator`）
- `ea3780` —— ESP 本体（`_memBox`、双线程、`SceneIdentity`）

---

## 4. 打开硬绕过再跑一次

编辑 `out/qbl-re/qbl_hook.js`：

```js
const CONF = {
    dump: true,
    logAuth: true,
    hardBypass: true,                     // ← 改成 true
    namePattern: /(valid|verify|licen|auth|session|lease|active|expire|gate|unlock|ready|logged)/i,
};
```

```bash
frida -U -n QBL-ESP-VLRM -l out/qbl-re/qbl_early.js -l out/qbl-re/qbl_hook.js 2>&1 | tee qbl_bypass.log
```

`hardBypass` 会做两件事：

1. **地标改写**（改寄存器，最小改动面，不需要函数边界）：
   ```
   0x133d44  x23 = 0   → v6 响应签名校验视为通过
   0x133e18  x23 = 0   → 校验结果二次判定视为通过
   ```
   依据（静态已确认）：
   ```
   0x100133d34  cmp  x23, #0        ; x23 = 校验结果对象 (NSError*)，nil = 通过
   0x100133d38  cset w19, eq
   0x100133d44  cbnz x23, 0x100133dfc
   0x100133e18  cbnz x23, 0x100134b34
   0x100133e50  cbz  w19, 0x100134bb0
   ```
2. **门禁强制**：把命中正则、返回 `BOOL/char` 的实例方法一律返回 1（`[FORCE] 类 -sel @off -> 1`）。

看日志判断走到了哪：
- 出现 `[LANDMARK] 0x133d44 x23=0` → 说明进了响应校验路径；
- `[AUTH] <- lease_install ret=0x0` （nil = 成功）→ lease 过了；
- 主面板出现 = 成功。

---

## 5. 没一次成功时怎么收敛

1. 在 `qbl_recon.log` 里找**真正决定 UI 分支**的那个 BOOL 方法：登出/登录前后各跑一次，看哪几个方法只在"已登录"时返回 1。
2. 只 hook 那一个（不要一上来全量 force，容易把 UI 逻辑打乱）。
3. 若卡在 `TLS pin verification could not be confirmed` → 走第 7 节的静态改法（pin 在 `0x100132778` 内，同款"结果寄存器置 0"手法）。
4. 若卡在 `Cannot decrypt v6 response` → 说明必须自建服务端（`/api/v6/auth/*`），客户端这边造不出会话密钥。

---

## 6. 纯静态路线（没设备 / 要分发时）

```bash
# 1) 反调试中和（674 exit-svc + 679 brk → nop）
python out/qbl-re/make_antidbg_patch.py \
    x/Payload/QBL-ESP-VLRM.app/QBL-ESP-VLRM \
    QBL-ESP-VLRM.nodbg
# 产物: QBL-ESP-VLRM.nodbg  +  .noplist（1353 条改写清单，可回滚）

# 2) 覆盖回 app 包
copy QBL-ESP-VLRM.nodbg  x\Payload\QBL-ESP-VLRM.app\QBL-ESP-VLRM

# 3) 再按报告第 7 节 B 打签名/lease 补丁
#    文件偏移 = VA - 0x100000000
#    返回 true : 20 00 80 52  C0 03 5F D6   (mov w0,#1 ; ret)
#    返回 nil  : 00 00 80 52  C0 03 5F D6   (mov w0,#0 ; ret)
#    nop       : 1F 20 03 D5

# 4) 重打包（zip 结构保持 Payload/）
#    越狱机: Filza 覆盖 /var/containers/... 或 TrollStore 重装
#    TrollStore 会自己伪签，不用 codesign
```

---

## 7. 现实预期（别踩坑）

| 目标 | 能不能 |
|---|---|
| 跳过登录页、跳过卡密校验 | ✅ 客户端判定，patch/hook 即可 |
| 到期时间随便显示 | ✅ 显示与比较都在本地 |
| 复用缓存 `authlease.v6` 离线跑 | ✅ 就是给离线宽限设计的 |
| ESP 内存读写 / 自瞄 / 触摸注入 | ✅ 本地实现（`ea3780` 的 `_memBox` + 双线程） |
| `vm-compile` 下发的 VM bytecode / profile | ❌ 服务端算的，解锁 UI 也拿不到数据 |
| 用别的人卡密 / 绕过封号 | ❌ UDID 绑定 + `binding` 签名 + `device_banned` 黑名单 |

---

## 8. 常见故障

| 现象 | 处理 |
|---|---|
| `frida -f` spawn 秒退 | 带 `-l qbl_early.js`；或改 attach：先手动开 App 再 `-n` |
| attach 后 3 秒崩 | 说明还有非 exit 型 `svc` 路径，把 `0x1001159c8`（拒绝分类）也加进 LANDMARKS 观察 |
| `[!] module not found` | 脚本已内建轮询（`waitModule`），仍失败则确认进程名 `QBL-ESP-VLRM` |
| `Memory.scan` 报错 | 用 `-l` 顺序保证 early 先跑；或改成 `.patchCode` 已内置 |
| 崩溃进 safe mode | 关掉 `hardBypass` 先只 dump，逐步加 |
