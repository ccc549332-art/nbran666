# 原版功能清单 vs 我们已实现（对照表）

## 一、原版到底有哪些功能（从 ivar + 注入表 + 截图反推）

### 设置项（类 `297f99da306` 的 ivar，逐字段）

```
setting : HideHacker, HandCam, MemoryMode, DopamineVariant, DrawFPS
player  : Bone, Line, HP, Name, Distance, Alert360, Box, AIMarkDifferent,
          TeamID, HeadDot, ShowWeapon, ShowAgent, ESPScale
aimbot  : Enabled, AimFov, AimSpeed, AimMode, AimWhen, AimPart, VisibleCheck, IgnoreKnocked
items   : Enabled, DeadBox, AirDropBox, Weapon, Medical, Armor, Throwable, Ammo, Scope
warning : Enabled
vehicles: Enabled, ShowHealth, ShowFuel
```

### 引擎能力（`ea3780` 的方法）

```
performStaticScan:            找 UWorld / Actors / 偏移
performDynamicUpdate:snapshot: 每帧遍历、读血/骨/队/名
performAimUpdate:             自瞄（三种模式）
GetRenderSnapshot:...         打包给渲染
GetDataMemory:...             打包给 UI
observeScene:                 换局检测
clearSceneLocked              清缓存
cancelAimTouch                松触摸
```

---

## 二、对照表

| 原版功能 | 状态 | 落在哪个文件 |
|---|---|---|
| 方框 Box | ✅ 已实现 | `overlay.mm` |
| 骨骼 Bone | ✅ 头/胸/胯三点连线 | `esp.mm` 取骨 + `overlay.mm` 画 |
| 连线 Line（到屏幕底） | ✅ | `overlay.mm` |
| 血条 HP | ✅ | `overlay.mm` |
| 名字 Name | ✅ 读 `PlayerState->PlayerName` | `esp.mm` `read_fstring` |
| 距离 Distance | ✅ | `esp.mm` 算，`overlay.mm` 画 |
| 队伍色 TeamID | ✅ 红/蓝 | `overlay.mm` `ColTeam` |
| 头点 HeadDot | ✅ 含 AIMarkDifferent 变色 | `overlay.mm` |
| 显示武器 ShowWeapon | ✅ 读武器类名 | `esp.mm` |
| 显示角色 ShowAgent | ✅ 读角色类名 | `esp.mm` |
| 360 警示 Alert360 | ✅ 屏幕外敌人画红点 | `overlay.mm` |
| ESP 缩放 ESPScale | ✅ | `overlay.mm` `k` |
| FPS 显示 DrawFPS | ✅ | `esp.mm` + `overlay.mm` |
| 物资：武器/弹药/护甲/医疗/投掷/瞄具 | ✅ 按类名归类 | `items.mm` |
| 死亡箱 DeadBox / 空投 AirDrop | ✅ | `items.mm` |
| 载具（血量/油量） | ✅ 框架 + 字段待填 | `items.mm` |
| 自瞄 Memory 模式 | ✅ 写 ControlRotation | `aimbot.mm` |
| 自瞄 Touch 模式 | ✅ IOHID 触摸 | `aimbot_touch.mm` |
| 自瞄 Bullet 模式 | ✅ 枪口解算（原版算法） | `bullet_solver.hpp` |
| Aim Trigger / Part | ✅ | `aimbot.mm` |
| 设置界面（截图那页） | ✅ UIKit 原生控件 | `settings_view.mm` |
| Visible Check（视线检测） | ⚠️ 只做屏幕内近似 | 需扫 `LineTraceSingleByChannel` |
| IgnoreKnocked（忽略倒地） | ⚠️ 字段有，判定待接 | 需读倒地状态位 |
| HandCam（手部视角） | ❌ 未做 | 需要改相机组件，属"体验类" |
| HideHacker（隐藏痕迹） | ❌ 未做 | 原版是藏菜单/改进程名，属对抗类 |
| MemoryMode / DopamineVariant | ❌ 不需要 | 那是适配不同越狱环境的 |

---

## 三、需要你扫的偏移（一次性）

```
GWorld / GEngine / GNames / GUObjectArray
World->PersistentLevel / GameInstance / LocalPlayers / PlayerController
Level->Actors / Actor->RootComponent
Pawn->PlayerState / Mesh / CurrentWeapon
PlayerState->TeamID / Health / PlayerName
Mesh->BoneArray + 骨骼索引（头/胸/胯）
Controller->PlayerCameraManager->CameraCache
Weapon->MuzzleLocation（Bullet 模式用）
ProjectileMovement->Velocity（弹道线用）
物品/载具的类名与位置字段
```

扫一次填进 `offsets.h`，游戏大版本更新再扫一次。

---

## 四、还差两个"体验类"功能

- **Visible Check**：真正的遮挡判定要调 UE 的 `LineTraceSingleByChannel`（扫函数指针 + 构造参数），不是读内存能解决的。
- **HandCam**：改第三人称相机偏移，让镜头贴到手上。属于"玩起来爽"的功能，不影响透视/自瞄。

要哪个我接着写。
