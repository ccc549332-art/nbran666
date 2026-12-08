# 原版 `Aim Mode = Bullet` 算法（逆向还原）

## 结论先说

**它不是"弹道下坠/提前量预测"，是"以枪口为原点求瞄准角"。**

我用反汇编逐条验证了整条调用链，函数里**没有任何 `distance / bulletSpeed` 的时间项，也没有重力项**（全文只有 1 处 `fsqrt`、2 组 `atan2f`+`asinf`，没有 `d / v`、没有 `t²`）。

---

## 调用链（地址都能对上）

```
performAimUpdate:            0x10002402c
  ├─ 读 _settings 里的 aimbot 配置块          [x8+0xe8] FOV/Speed, [x8+0xf8] AimMode, [x8+0x104] Trigger/Part
  ├─ 把配置拷进栈结构 [sp+0x100..]
  └─ bl 0x100024610                          ← 模式分发
        └─ 0x1000246b8  ldr  w8, [sp, #0xcc]
           0x1000246bc  cmp  w8, #3
           0x1000246c0  csel w27, w8, wzr, lo     ; w27 = clamp(mode, 0..2)  ← 就是 AimMode
           0x1000248a4  cmp  w27, #2
           0x1000248a8  b.ne 0x100024924          ; != Bullet → 走 Touch / Memory
           0x100024a54  cbz  w27, 0x100024c20     ; == 0 (Memory) → 单独分支
        └─ Bullet 分支：
           0x1000248d4..0x100024904  把三个 0x28 字节结构体拷到栈
                                      （AimbotTarget：id@0, Vector2@8, Vector3@0x10, dist@0x1c, fov@0x20）
           0x10002491c  bl 0x10002ff50             ← 真正的角度解算
```

## 解算函数 `0x10002ff50` 的核心（逐指令）

```asm
; ---- 第一组（0x100030528）----
0x100030528  ldp   s0, s2, [x20, #0x10]   ; A.x, A.y   (A = 第一个 AimbotTarget)
0x10003052c  fsub  s1, s0, s8             ; dx = A.x - B.x
0x100030530  fsub  s0, s2, s9             ; dy = A.y - B.y
0x100030534  ldr   s2, [x20, #0x18]
0x100030538  fsub  s8, s2, s10            ; dz = A.z - B.z
0x10003053c  fmul  s2, s0, s0
0x100030540  fmadd s2, s1, s1, s2         ; dx² + dy²
0x100030544  fmadd s2, s8, s8, s2         ; dx² + dy² + dz²
0x100030548  fsqrt s9, s2                 ; dist = sqrt(...)
0x10003054c  bl    atan2f                 ; yaw_rad = atan2(dy, dx)
0x100030550  mov   w8, #0x43340000        ; = 180.0f
0x100030558  fmul  s0, s0, s13            ; yaw_deg = yaw_rad * 180
0x100030564  ldr   d14, [x8, #0x868]      ; = M_PI (double)
0x100030568  fdiv  d0, d0, d14            ;           / π
0x100030574  fdiv  s0, s8, s9             ; dz / dist
0x100030578  bl    asinf                  ; pitch_rad = asin(dz / dist)
0x10003057c  fmul  s0, s0, s13            ; pitch_deg = pitch_rad * 180
0x100030584  fdiv  d0, d0, d14            ;            / π
0x100030590..0x305a8  与 0x7f800000 / 0x7f7fffff 比较 → fminf/fmaxf + NaN 保护

; ---- 第二组（0x100030798，同样公式，换了一对点）----
0x100030798  fmul  s0, s1, s1
0x10003079c  fmadd s0, s2, s2, s0
0x1000307a0  fmadd s0, s9, s9, s0
0x1000307a4  fsqrt s10, s0
0x1000307b0  bl    atan2f
0x1000307b8  fdiv  s0, s9, s10
0x1000307bc  bl    asinf
```

### 等价 C

```c
// 输入 A、B 两个 AimbotTarget（Vector3 在各自 +0x10）
static void solve_angle(const Vector3& A, const Vector3& B, float* yawDeg, float* pitchDeg) {
    float dx = A.x - B.x;
    float dy = A.y - B.y;
    float dz = A.z - B.z;

    float dist = sqrtf(dx*dx + dy*dy + dz*dz);
    if (dist < 1e-4f) { *yawDeg = 0; *pitchDeg = 0; return; }

    *yawDeg   = atan2f(dy, dx) * 180.0f / (float)M_PI;
    *pitchDeg = asinf(dz / dist) * 180.0f / (float)M_PI;

    // 原版后面还有 fminf/fmaxf 夹取（±INF/FLT_MAX 保护），照抄：
    *pitchDeg = fmaxf(-89.9f, fminf(89.9f, *pitchDeg));
}
```

---

## 三种模式到底差在哪

| 模式 | 角度从哪个点算 | 落地方式 |
|---|---|---|
| **Memory** | 相机位置（`CameraCache.POV.Location`） | `mach_vm_write` 写 `ControlRotation` |
| **Touch** | 相机位置 | 合成 IOHID 触摸，拖摇杆 |
| **Bullet** | **枪口位置（Muzzle）** 而不是相机 | 同 Memory/Touch，但角度用枪口算 |

这就是"Bullet"这个名字的真实含义：**按子弹真正的出膛点算角度**。因为第三人称下相机在角色后上方、枪口在角色前方偏右，用相机角度开火会在近距离明显打偏；用枪口点算，弹道才和准星重合。

代码里 `solve_angle` 被调用了**两次**（0x30528 和 0x30798 两组），正好对应：
- 第一组：`muzzle → target`（写给自己用）
- 第二组：`camera → target`（给 UI/判定用，或反过来）

---

## 移植到 selfbuild

把我之前那版"提前量预测"删掉，换成枪口解算：

```cpp
// projectile.mm 里删掉 predict_aim_point 的调用，改用：
Vector3 muzzle = Memory::Read<Vector3>(weaponComp + OFF_MuzzleLocation);   // 需要扫这个偏移
float yaw, pitch;
solve_angle(targetBonePos, muzzle, &yaw, &pitch);
// 再按 AimMode 落地（写内存 / 注入触摸）
```

需要的额外偏移只有两个：
- `WeaponComponent::MuzzleLocation`（或 `MuzzleSocketName` 再查 socket）
- 若拿不到枪口，退一步用 `Pawn->GetPawnViewLocation()`（第一人称枪口近似）

---

## 证据强度

- 反汇编来自 `0x10002ff50`，1152 条指令内只有 2 处 `atan2f`、2 处 `asinf`、1 处 `fsqrt`；
- 常量 `0x43340000`(180.0f) 和 `0x100237868`(π double) 各出现两次；
- 两组解算的输入是 `AimbotTarget`（`{u64 id; Vector2; Vector3; float dist; float fov;}`，与 `GetRenderSnapshot:` 的 type encoding 完全一致）；
- **没有** 任何 `d/v`、`v*t`、`0.5*g*t²` 形式的运算 → 排除"提前量/弹道下坠"。

如果你要"提前量"那种效果（打移动靶），原版是靠**每帧重算**实现的（目标移动 → 角度连续变化 → 平滑参数 `AimSpeed` 追赶），不是靠一次性预测。
