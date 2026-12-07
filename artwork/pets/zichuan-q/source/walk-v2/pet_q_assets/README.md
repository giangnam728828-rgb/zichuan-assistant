# PET-Q-ASSET-2 · P1 行走循环（已完成）

A 晓楠 / B 星遥，各自左向、右向行走循环，每循环 8 帧，共 32 帧。
以 2026-12-07 用户确认的 v2 样品为基准，续画锁定形象制作。

## 目录

- `character_a/walk_left/` — A 左向 000–007
- `character_a/walk_right/` — A 右向 000–007
- `character_b/walk_left/` — B 左向 000–007
- `character_b/walk_right/` — B 右向 000–007
- `preview/contact_sheets/` — 每循环一张联系表（棋盘格底 = 真透明证明）+ 全量总表

## 规格（每帧）

- PNG，RGBA 真透明，640×720
- 角色包围盒高 560px，脚底基线 y=712（距画布底 8px），水平中心 x=320
- 每动作一个 `frames.json`（alphaBounds / hitBounds / durationMs）
- 建议帧时长 90–130ms（8 帧一循环约 0.7–1.0 秒）
- 触地点：000 与 004 为左右脚互换的触地帧

## 已知小问题（不影响使用）

- 生图模型画不出“鞋底完全平贴地面”，各帧最低的脚已统一压到基线 y=712，运行时不飘
- A 的开衫带一点针织纹理（基准样品自带，已确认接受）
- B 左向 000 与 003 两帧的脸朝向略偏 3/4（其余为侧面），序列里可读

## v2 返修（2026-12-07，详见 CORRECTION-REPORT.md）

- B walk_left 004–007 原帧面朝右，已重画为朝左，8 帧全程朝左
- A walk_right 007 长发最左端发梢已收，alphaBounds 宽 433→422px（006 为 401px）
- 其余 27 帧未动；四组 GIF 循环预览在 `preview/gifs/`
