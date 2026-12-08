// visibility.hpp —— 掩体判断对外接口
#pragma once
#include <stdint.h>
#include "ue4.hpp"

// 真射线可用则用射线，否则退回"隐藏标志+距离"近似
bool IsVisible(uintptr_t world, const FMinimalViewInfo& cam,
               const Vector3& target, uintptr_t targetActor);

// 启动时扫一次射线函数（扫不到就一直是近似模式）
void InitVisibility(uintptr_t moduleBase, uintptr_t moduleEnd);
