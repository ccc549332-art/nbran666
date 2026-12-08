// offsets_io.hpp —— 运行时读偏移文件
#pragma once

// 按候选路径找 qbl_offsets.json 并应用到 g_off；找到并成功解析返回 true
bool LoadOffsetsFromFile(void);

// 直接解析一段文本（JSON 或 key=value 都行）
bool ApplyOffsetsText(const char* text);
