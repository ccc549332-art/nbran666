# 自瞄改造记录（已按原版算法落地）

## 改了什么

| 文件 | 改动 |
|---|---|
| `bullet_solver.hpp` | **新增**：原版 `SolveAimAngle()` —— 从 `0x10002ff50` 逐指令还原（`atan2f` yaw + `asinf` pitch + 有限性夹取） |
| `aimbot.mm` | **重写**：删掉原来的"提前量预测"，改成三模式分发（Memory/Touch/Bullet）+ 枪口取点 + 选骨 + Trigger |
| `snapshot.h` | `Ent` 增加 `actor` 和 `world`（自瞄需要世界坐标，原来只有屏幕坐标） |
| `esp.mm` | 填 `actor/world`；每帧调用 `AimbotTick()`；补 `g_isFiring/g_isScoped` 状态位 |
| `offsets.h` | 新增 `pawn_current_weapon` / `weapon_muzzle` / `pawn_view_location` |

## 核心算法（原版，无提前量）

```cpp
dx,dy,dz = target - origin;          // origin = 枪口(Bullet) 或 相机
dist     = sqrt(dx²+dy²+dz²);
yaw      = atan2f(dy, dx) * 180/PI;
pitch    = asinf(dz / dist) * 180/PI;
```

## 三种模式

```cpp
case 0 (Memory): Mem::write(pc + pc_controlrotation, &Rotator{pitch,yaw,0}, 12);
case 1 (Touch) : QBLAimTouch.dragFromCenter(c, dx, -dy);   // IOHID 触摸
case 2 (Bullet): 同上，但 origin = muzzle_location(pawn, cam);
```

`muzzle_location()` 三级回退：
1. `Pawn->CurrentWeapon->MuzzleLocation`
2. `Pawn->ViewLocation`（含眼睛高度）
3. `cam.Location`

## Trigger / Part / 平滑

```cpp
Trigger: 0=开火键 1=开镜 2=两者 3=常开      → trigger_ok()
Part   : 0=Head 1=Chest 2=Body 3=Auto(近头远胸) → pick_bone()
平滑   : cur += NormDeg(target-cur) * min(1, speed*dt)   → ApproachAngle()
首次锁定直接吸附，避免从 0 度扫过去
```

## 还需要你扫的 3 个偏移

```c
pawn_current_weapon   // Pawn -> 当前武器组件
weapon_muzzle         // 武器组件 -> MuzzleLocation
pawn_view_location    // Pawn -> 视点（拿不到枪口时的退化）
```

扫法：拿一个敌人 actor 地址，在 ±0x2000 范围内找"指向另一个对象、且那个对象里有连续 3 个 float 像坐标（量级 100~10000）"的指针 —— 那就是 CurrentWeapon；进去再找同样特征的 3 个 float 就是 MuzzleLocation。

## 编译

`Makefile` 已包含 `aimbot.mm`；`bullet_solver.hpp` 是头文件，无需加入。
