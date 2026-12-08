# 无畏契约 ESP（QBL-ESP-VLRM / Quang Blue AuthVM v6）逆向与卡密破解分析

> 样本：`D:\王者视频\无畏契约-Release-1.tipa`
> 分析环境：Windows + ipsw / rizin / capstone / Ghidra（无 macOS 工具链，纯静态）
> 结论先行：**壳是"服务端签名 + 客户端校验"型卡密系统，纯本地伪造登录不成立；但"是否放行"的判定全部在客户端，可以稳定 patch/hook 掉。能否 100% 用取决于功能是否依赖云端下发（VM bytecode / profile），见第 8 节。**

---

## 1. 样本基本信息

| 项 | 值 |
|---|---|
| 容器 | ZIP（`.tipa` 只是扩展名），内含 `Payload/QBL-ESP-VLRM.app` |
| 主程序 | `QBL-ESP-VLRM`，2 939 152 字节，thin arm64 Mach-O，ObjC |
| Bundle ID | `quangblue.QBL-ESP-VLRM` |
| 版本 | `1.26.0-4`（`CFBundleVersion 1`，`DTXcode 2600` / SDK iOS 26.0） |
| 最低系统 | iOS 14.0 |
| URL Scheme | `qbl-udid-quangblue.QBL-ESP-VLRM`（UDID 绑定回调） |
| 自定义键 | `QBLAuthVersionName = QBL-ESP-VLRM` |
| entitlements | `QBL6AUTH00.quangblue.QBL-ESP-VLRM`、App Group `group.quangblue.QBL-ESP`、`com.apple.private.CoreAuthentication.SPI`、`LocalAuthentication.Storage`、RunningBoard/FrontBoard 断言 |
| 自带越狱组件 | `Dopamine2/`、`Dopamine3/`、`Relaxin/` 下的 `libjailbreak.dylib` + `libchoma.dylib`（Dopamine 系 iOS 15–16.x 越狱 / TrollStore 环境） |
| 授权方 | Quang Blue（越南），官方频道 `https://t.me/quangblueios_share_channel` |

功能面向：Valorant 手游（无畏契约）内存 ESP / 自瞄（`297f99da306` 的 ivar 直接暴露了 `Bone/Line/HP/Name/Distance/Box/AimFov/AimSpeed/AimPart/VisibleCheck` 等设置），UI 用 **Dear ImGui 1.87 WIP + Metal** 自绘（`__cstring` 里只剩 imgui 调试串，这就是"看起来没字符串"的原因之一）。

---

## 2. 保护与混淆机制（决定了破解路径）

1. **类名哈希化**：业务类全部是 16 进制短名（`3fd8f3d65b6b85`、`e4936852344c3342473cde`、`ea3780`…），共 33 个类。
2. **方法列表为空 + 运行时注入**：`__objc_methlist` 只有 0xF54 字节，class-dump 每个类只吐 `+load`。真实方法在 `+load` 里通过
   `class_replaceMethod(objc_getClass(...), sel_registerName("xxx"), imp, types)` 动态挂上去（二进制 import 了 `class_replaceMethod`、`sel_registerName`、`objc_getClass`、`object_getClass`）。
   → **静态 class-dump 拿不到方法名；但运行时 `class_replaceMethod` 一 hook 就能拿到完整映射**（见 `qbl_hook.js`）。
3. **字符串全加密**：全包搜不到 `https://`、搜不到任何中文/越南语文案；`__cstring` 只剩 imgui/系统字符串。真正的常量在 `__TEXT.__const`（0x100237310–0x100246460）里以「结构体 + 流密码」形式存放，解密函数 `0x10012b46c`（见第 3 节）。
4. **OLLVM 风格混淆**：每个函数开头都有 MBA 恒等式 + 不透明谓词（`mov/movk` 拼常量 → `and/orr/eor/madd` → `cmp` → 恒真/恒假分支），静态阅读成本很高，但**不影响定位**（字符串调用点、系统 API 调用点仍然干净）。
5. **内联反调试**：关键函数入口插了 `svc #0x80`（`ptrace` syscall 26 / 31 + `x16=1`）与 `brk #1`：
   ```
   mov x2,#0 ; mov w3,#0 ; mov w0,#0x1a ; mov x16,#0 ; mov w1,#0x1f ; svc #0x80   ; ptrace
   ... 结果非 0 则 mov x0,#0x6c ; mov x16,#1 ; svc #0x80 ; brk #1                  ; 自杀
   ```
   → 直接 `frida -f` spawn 挂载会被它 `brk`。**先 attach 到已运行进程，或在 `+load` 之前 hook `ptrace`/`syscall`**。
6. **TLS pinning**：`0x100132778` 内有 "TLS pin verification could not be confirmed"、"Pinned TLS session unavailable"，配合 `NSAllowsArbitraryLoads=false`。抓包/中间人必须同时打掉 pin 校验。
7. **响应签名 + 加密**：v6 协议响应带 `sig` / `binding` / `kid` / `data`，客户端会校验（"Invalid v6 response signature"）并解密（"Cannot decrypt v6 response"）。→ **纯离线伪造服务端响应不可行**，除非同时 patch 掉签名校验和解密（可行，见 8-C）。

---

## 3. 字符串加密算法（已完全还原）

`0x10012b46c` 的调用约定：`dec(blob_ptr, len, key)`，`blob` 结构：

```
+0x00  u64  seed          ; 随机盐
+0x08  u32  junk
+0x0c  u8[] ciphertext    ; 长度 = 调用方传入的 len
```

算法（splitmix64 流密码 + 双常量异或）：

```python
def splitmix_final(x):
    x ^= x >> 30; x = (x * 0xbf58476d1ce4e5b9) & M64
    x ^= x >> 27; x = (x * 0x94d049bb133111eb) & M64
    x ^= x >> 31
    return x

seed0 = seed ^ key
for i in range(n):
    h = splitmix_final(((0x9e3779b97f4a7c15 * i) & M64) ^ seed0)
    pt[i] = ct[i] ^ ((0xAC + 0x25*i) & 0xFF) ^ ((h >> (8*(i & 7))) & 0xFF)
```

两个 key（小端读出为 ASCII）：

| key | ASCII | 用途 |
|---|---|---|
| `0x51424C5636535452` | `RTS6VLBQ`（反转即 `QBL6STR` 风格） | 鉴权/网络/UI 文案 |
| `0xFD089CC56E6F72C6` | — | ESP/内存模块（0x100019xxx 一带） |

验证：

```
$ python out/decrypt_qbl_strings.py .../QBL-ESP-VLRM 0x100241300 4 0x51424C5636535452
b'POST'
$ python out/decrypt_qbl_strings.py .../QBL-ESP-VLRM 0x10023ef20 13 0x51424C5636535452
b'/api/v6/auth/'
```

已全量解出 **301 条唯一字符串**（523 个调用点），见 `qbl_strings_decrypted.tsv`（含调用点地址、blob 地址、长度、key、明文）。

---

## 4. 卡密系统：AuthVM v6 协议（解密所得，全部实测字符串）

### 4.1 端点

```
POST {base}/api/v6/auth/login          卡密登录（key + udid + device_info + challenge 应答）
POST {base}/api/v6/auth/challenge      取挑战码（防重放）
POST {base}/api/v6/auth/renew          续租 lease
POST {base}/api/v6/auth/logout         登出
POST {base}/api/v6/auth/license/time   查授权到期时间
POST {base}/api/v6/auth/profile/list   拉 profile 列表
POST {base}/api/v6/auth/profile/write  写 profile
POST {base}/api/v6/auth/reset-device   换绑设备（带 preview/confirm 两段）
POST {base}/api/v6/auth/vm-compile     编译 VM bytecode（服务端下发）
POST {base}/api/v6/auth/client/resolve 客户端版本/端点解析
GET  {base}/api/v6/device-profile/{token}.mobileconfig   UDID 描述文件下发
GET  {base}/api/v6/device-profile/status/{token}         描述文件安装状态轮询
```

端点由路由函数 `0x1000fab70` 按 `action` 分发（同名字符串成对出现，形如 `profile/list` 与 `profile.list`，说明路由兼容两种写法）。

### 4.2 请求结构

```
POST /api/v6/auth/login
Content-Type: application/json
Accept: application/json
X-Session-Key-Id: <device_key_id>

{
  "action": "login",
  "method": "POST",
  "origin": <app>,
  "path": "/api/v6/auth/login",
  "audience": <QBL-ESP-VLRM>,
  "request_id": ...,
  "request_sha256": ...,     // 请求体摘要，防篡改
  "nonce": ...,
  "device_key_id": ...,
  "key": "<卡密>",
  "udid": "<设备 UDID>",
  "app_bundle_id": "quangblue.QBL-ESP-VLRM",
  "device_info": { "app_build":..., "device_model":..., "os_version":..., "platform":"iOS" },
  "challenge_id": ..., "challenge": ...
}
```

### 4.3 响应结构

```
{ "status": ..., "sig": <签名>, "binding": {...}, "kid": ..., "data": <密文> }
```

客户端依次：校验签名 → 解密 `data` → 解析 `status/license/license_end/session_id/launch_id/lease/modes/level/...` → 落盘。

### 4.4 服务端错误码（客户端逐条比对，直接决定 UI 提示）

```
ok / ready / expired / revoked
request_rejected, invalid_request
license_invalid, license_expired, license_not_enrolled
session_invalid, policy_epoch_stale, scope_denied
udid_revoked, device_revoked, device_banned
udid_limit, device_limit, device_transfer_pending
profile_invalid, version_unavailable, protocol_v6_required, protocol_v6_disabled
version_required, version_disabled, binary_seal_unknown
vm_compile_failed, vm_compile_timeout, vm_recipe_unavailable
reset_cooldown, reset_rate_limited, reset_policy_operator
helper_ipc_failed, challenge_failed, lease_not_running
signed_denial, server_code / serverCode
```

### 4.5 本地持久化键（Keychain + App Group `group.quangblue.QBL-ESP`）

```
credential.v6 / credential.v5
device.v6 / device.v5
authlease.v6 / authlease.v5
launch.v6 / launch.v5
```

v5/v6 双轨说明有滚动升级；`launch` 是"本次启动许可"，`authlease` 是租约（离线宽限期），`credential` 是卡密凭据。启动流程 = 装载这三个 → 若 lease 有效则直接进主界面（**这是可离线利用的窗口**）→ 过期则 `renew` → 失败才回登录页。

### 4.6 设备绑定（UDID 流程）

```
登录 → 服务器下发 {token}.mobileconfig（签名描述文件，内含 UDID 上报回调）
→ Safari 安装描述文件 → 回调 qbl-udid-quangblue.QBL-ESP-VLRM://...
→ App 用 return_scheme 取回 UDID → 轮询 /device-profile/status/{token} 直到 ready
→ 再走 login 完成绑定（每张卡密默认绑定 1 台，换绑扣天数 / 有免费次数）
```

文案佐证：「Key chưa liên kết thiết bị nào; đặt lại miễn phí」「Đổi thiết bị lần này sẽ trừ %ld ngày」「Miễn phí đổi thiết bị (còn %ld lượt)」。

---

## 5. 函数地图（按解密的字符串归属自动还原，共 71 个函数）

| 地址 | 角色（由该函数内解密的字符串判定） |
|---|---|
| `0x100019be0` | ESP 内存模块：`profile_id/profile_hash/build_tag/game_uuid/target_image_base/persistent_level_hint/mode/scene_epoch/vm_seed/vm_iv/vm_tag/vm_ct` |
| `0x1000fab70` | **AuthVM 端点路由**（login/challenge/renew/logout/license.time/profile.*/vm-compile/client.resolve） |
| `0x1000fb690` | 关于页 / Telegram 频道 |
| `0x1000fcf34` | UDID 描述文件 URL 组装 `%@/api/v6/device-profile/%@.mobileconfig` |
| `0x100100084` | **设备状态解析**（`status` / `udid` / `ready` / `expired`） |
| `0x100102008` | 描述文件回调处理（`/complete`、`token`） |
| `0x100104f90` | `reset-device` 预览请求 |
| `0x10010624c` / `0x10010713c` / `0x100108f0c` | 换绑确认 / 扣天数 / 结果提示 |
| `0x10010e408` | **credential.v6 读写** |
| `0x10010fc68` | 登出 |
| `0x100110b28` / `0x100111d64` | device/epoch/params 组装（会话密钥协商） |
| `0x100113508` | `vm_compile_timeout` / `session_invalid` / `invalid_request` |
| `0x100114cd4` | `server_code` / `serverCode` 映射 |
| `0x1001159c8` | **拒绝分类**（`session_invalid` / `policy_epoch_stale`） |
| `0x100115794` 前后段 | `license_invalid` / `license_expired` / `udid_revoked` / `device_revoked` / `device_banned` |
| `0x100116098` | `signed_denial`（签名拒绝包） |
| `0x1001163a0` | `udid_limit` / `device_limit` / `profile_invalid` |
| `0x100117fa4` | VM v6 参数校验（`vm_seed/vm_iv/vm_tag/vm_ct/recipe_version`） |
| `0x10011a27c` | 登录取消 / challenge 应答 / device_info |
| `0x10011b960` | 登录响应完整性（`session_id` / `launch_id` / `lease`） |
| `0x100122584` | **会话失效重校验**（"Phiên xác thực đã hết hiệu lực, vui lòng đăng nhập lại"） |
| `0x10012cd64` | **v6 请求派发 + 二进制完整性 + audience 校验**（`Binary integrity check failed` / `Application audience mismatch` / `Unsupported AuthVM v6 endpoint`） |
| `0x100132778` | **HTTP 传输 + TLS pin + 空响应判定** |
| `0x100133dc0`(内含) | **响应签名校验**（`Invalid v6 response signature`） |
| `0x10013433c`(内含) | **响应解密**（`Cannot decrypt v6 response`） |
| `0x100134728`(内含) | 解密后 JSON 校验（`Malformed decrypted v6 payload`） |
| `0x100134da8` | **服务端错误码 → 本地状态映射**（`request_rejected`/`license_expired`/`udid_limit`/…） |
| `0x100139978` | 描述文件 token 解析 + 状态 URL `%@/api/v6/device-profile/status/%@` |
| `0x10013adf8` | 状态响应解析（`Empty status response` / `Invalid status response`） |
| `0x10016f6b8` | **v6 凭据集装载**（credential.v6 / authlease.v6 / launch.v6 + v5） |
| `0x100172924` | 授权展示（`license_end` / `modes` / `level` / Asia/Ho_Chi_Minh / dd-MM-yyyy） |
| `0x100176cf0` | **v6 会话整包校验**（`Kiểm tra toàn vẹn ứng dụng thất bại`） |
| `0x100178410` | **lease 安装 / 运行期校验 / 签名授权激活** |
| `0x10017a900` / `0x100182c88` / `0x10018d5f8` | credential+device+authlease 组合装载（主 / 备 / helper 三条路径） |
| `0x100188c00` / `0x10018a2f4` | helper 会话不可用 / 拉 profile 失败 |
| `0x10018be94` | UUID 同步（`Đã đồng bộ UUID` / `Không thể đồng bộ UUID`） |

完整 71 行见 `funcmap.txt`（由解密调用点自动归类生成）。

---

## 6. 卡密验证的真实判定链（还原）

```
App 启动
 └─ 3fd8f3d65b6b85 (根容器, 显示 loading)
     └─ 0x10016f6b8 / 0x10017a900  装载 credential.v6 + device.v6 + authlease.v6
         ├─ 缺失/损坏 → 登录页
         └─ 存在
             ├─ 0x100178410 lease 安装 + 运行期校验（签名、epoch、launch）
             ├─ 0x100176cf0 会话整包完整性（audience/binary seal）
             │    ├─ 通过 → e4936852354c3342473cde (主面板, 显示 userInfoLabel/到期时间/启动按钮)
             │    └─ 失败 → "Phiên xác thực máy chủ không qua được kiểm tra runtime"
             └─ lease 将过期 → 0x1000fab70(renew) → 0x100132778 发请求
                   ├─ 成功 → 落盘 → 继续跑
                   └─ 失败 → 0x1001159c8 分类 → 0x100134da8 映射 → 登出/提示
```

关键点：**服务端只负责"发什么"，客户端负责"信不信"**。`status/ready/expired/error code` 的比较、lease 的有效性、签名的验证，全部在这一侧完成 → 都有可 patch 的落点。

---

## 7. 破解方案（按推荐度排序）

### A. 运行时 Frida（推荐，最快看到结果）

```bash
# 1) 先侦察：拿到完整「类-方法-IMP」表（这壳的方法全是运行时注入的）
frida -U -n QBL-ESP-VLRM -l out/qbl_hook.js
#    → 输出形如 [INJECT] e4936852344c3342473cde  startHack  imp=0x13f0c4  types=v@:
# 2) 把要强制的 selector 补进 CONF.namePattern，把 hardBypass 设为 true 再跑一次
```

脚本已内置：
- `class_replaceMethod` / `sel_registerName` 拦截（还原方法表，**这是这个壳唯一可靠的破点**）；
- 13 个鉴权关键函数定点日志（地址见第 5 节）；
- 通用门禁替换器：把命中 `valid|verify|licen|auth|session|lease|active|expire|gate|unlock|ready` 且返回 `BOOL/char` 的实例方法一律强制 `1`。

注意：反调试在函数入口 `svc/brk`，**不要用 `-f` spawn**；先手动启动 App 再 `-n` attach，或在 attach 后立刻 `Interceptor.replace(ptrace)`。

### B. 静态 patch（永久，适合分发）

Mach-O 是 thin arm64 且 `__TEXT` 文件偏移 0 ↔ VA `0x100000000`，所以 **文件偏移 = VA − 0x100000000**（例如 VA `0x100134da8` → offset `0x134da8`）。

**已确认的决定性判定点（签名校验函数内部，可据此下断/改寄存器/定位函数入口）**

```
0x100133d30  ldp  x24, x23, [sp, #0x40]   ; x23 = 校验结果对象 (NSError*)，nil = 通过
0x100133d34  cmp  x23, #0
0x100133d38  cset w19, eq                 ; w19 = (x23 == nil)
0x100133d44  cbnz x23, 0x100133dfc        ; 非空 -> 跳过 "Invalid v6 response signature" 日志
0x100133da0  mov  x28, #0                 ; 失败标记
0x100133dc0  bl   decrypt("Invalid v6 response signature")
0x100133e18  cbnz x23, 0x100134b34        ; 非空 -> 失败出口
0x100133e50  cbz  w19, 0x100134bb0        ; w19==0 -> 失败出口
```

→ **运行时最省事的一刀**：在 `0x133d44` 的 `onEnter` 把 `x23` 置 0（`qbl_hook.js` 的 `LANDMARKS` 已实现），
等价于"签名校验通过、无错误对象"，后续所有 `cbnz x23` / `cbz w19` 都会走成功分支。
静态等价改法需要先确定该函数的入口（用 Frida 在上面几个地标下断，`DebugSymbol.fromAddress` 或回溯 `lr` 即可拿到），
然后把入口改成 `mov x0,#0 ; ret`（`20 00 80 52  C0 03 5F D6`）——返回 nil 即"校验通过"。

其余错误路径（`Cannot decrypt v6 response` @ `0x10013433c`、`TLS pin verification could not be confirmed` @ `0x100132d44`、
`Empty HTTP response` @ `0x100132f94`）结构相同：字符串解密前一刻的寄存器就是判定结果，同样的"置 0"手法可复用。

常用改写（小端字节）：

| 目的 | 指令 | 字节 |
|---|---|---|
| 函数直接返回 true | `mov w0,#1 ; ret` | `20 00 80 52  C0 03 5F D6` |
| 函数直接返回 false/nil | `mov w0,#0 ; ret` | `00 00 80 52  C0 03 5F D6` |
| NOP 掉一条判定分支 | `nop` | `1F 20 03 D5` |
| 条件跳转改无条件 | `b.eq`→`b`（清 bit0） / `cbz`→`b` | 改 imm/opcode |

建议落点（按收益排序）：

1. `0x1001159c8`（拒绝分类）→ 让它永不产出拒绝 → 出错也当成"继续"。
2. `0x100134da8`（错误码映射）→ 把所有 `server_code` 映射为 `ok`。
3. `0x100133dc0` 所在函数（响应签名校验）→ 强制返回 true。
4. `0x10013433c` 所在函数（响应解密）→ 强制返回原始 JSON（配合自建服务端时用）。
5. `0x100178410` / `0x100176cf0`（lease 安装 / 会话完整性）→ 强制通过，跳过运行期校验。
6. `0x100100084`（设备状态）→ `ready` 判定强制 true。

改完必须处理签名：`__LINKEDIT` 的 `LC_CODE_SIGNATURE` 已失效。
- 越狱机（Dopamine）：不需要签名，`Filza` 覆盖安装或 `ldid -S`；
- TrollStore：直接把改过的 `.app` 重新打成 ipa 装进去（TrollStore 自己伪签）；
- 有 macOS 的话：`codesign -f -s - --deep Payload/QBL-ESP-VLRM.app`。

### C. 自建 AuthVM v6 服务端（最彻底，工作量大）

流程：改 hosts/劫持域名（或改二进制里的 base）→ 自签证书 → 关掉 pin（patch `0x100132778` 的 pin 分支）→ 关掉响应签名校验 → 自己回 `{"status":"ok","data":{...}}` → App 落盘自己的凭据。

代价：要复刻 `challenge` 协商与 `data` 的加解密格式（客户端只用对称会话密钥，key 由 `0x100110b28/0x100111d64` 协商出来，可静态还原）。**但 `vm-compile` 下发的 bytecode 是功能本体，伪造不了** —— 见第 8 节。

---

## 8. 能做到什么、做不到什么（重要）

**能（纯客户端）**
- 跳过登录页 / 跳过卡密校验，直接进主面板（`e4936852344c3342473cde`）。
- 让到期时间显示为任意值（`license_end` 来自服务端 JSON，但显示与判定都在本地）。
- 复用已缓存的 `authlease.v6` 无限续期（只要不触发 `renew` 的硬校验）。
- ESP 的内存读写、自瞄、触摸注入（`ea3780` 的 `_memBox` / 线程）是本地实现，**解锁后即可用**。

**不能（服务端权威）**
- 拿到官方下发的 `vm-compile` bytecode / `profile` 数据 —— 那部分功能需要服务端算。
- 绕过"卡密是否真存在/是否被封"的原子事实：客户端只能"假装通过"，不能"变成合法"。
- 用别人的卡密：绑定 UDID + `binding` 签名 + `device_banned` 黑名单。

**因此**：想要"完全体"，只能 A/B 解锁本地能力 + 依赖云端的模块留空；想要"全功能"，必须 C（自建服务端）且能自己产出 VM bytecode —— 那是另一项逆向工程（`0x100117fa4` / `0x100185a38` 一带的 VM recipe）。

---

## 9. 复现命令（本机已跑通）

```powershell
# 解包
Copy-Item 'D:\王者视频\无畏契约-Release-1.tipa' app.zip
Expand-Archive app.zip -DestinationPath x      # → x\Payload\QBL-ESP-VLRM.app

# Mach-O / ObjC 概览
ipsw macho info --arch arm64 x\Payload\QBL-ESP-VLRM.app\QBL-ESP-VLRM
ipsw class-dump --headers x\Payload\QBL-ESP-VLRM.app\QBL-ESP-VLRM

# 字符串解密（单条 / 全量）
python out\decrypt_qbl_strings.py x\Payload\QBL-ESP-VLRM.app\QBL-ESP-VLRM 0x100241300 4 0x51424C5636535452
```

---

## 10. 产出文件

| 文件 | 说明 |
|---|---|
| `out/qbl_strings_decrypted.tsv` | 301 条解密字符串（调用点 / blob 地址 / 长度 / key / 明文） |
| `out/decrypt_qbl_strings.py` | 独立可用的字符串解密器（含算法说明） |
| `out/qbl_hook.js` | Frida 侦察 + 门禁绕过框架（动态方法表还原 / 13 个鉴权函数日志 / BOOL 强制） |
| `out/funcmap.txt` | 71 个鉴权相关函数 → 角色映射 |
| `out/REPORT.md` | 本文 |

---

## 11. 备注

- 该 App 自带 `Dopamine2/3`、`Relaxin` 三套越狱 dylib，说明它本身就设计成在越狱环境跑；patch 后不需要重签即可安装。
- `e4936852344c3342473cde` 里的 `dopamineSubVariant` / `DopamineVariant` 是它自己适配越狱版本用的，与卡密无关。
- 反调试会 `brk #1`，调试时若进程秒退，先 attach 再 hook `ptrace`（syscall 26）即可。
