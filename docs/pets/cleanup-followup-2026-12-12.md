# 宠物回退后的清理收尾记录（2026-12-12）

> **历史记录（2027-01-02 补注）**：“当前无内置宠物”仅描述 2026-12-12 的基线。现行唯一内置项为知川桌宠（Zichuan Mascot），不恢复 Deepy、鲸娘等上游受限美术。入口规则见[宠物规格](../design/pets.md)和[设置首页](../design/settings-ia.md)。

## 基线与范围

- 基线：`a1f031c081e81400abf951a79b3e168bef078905`
- 分支：`ui-chuan-shui`
- 本轮只处理宠物回退后的文档、注释和失效 Q 版专用工具；不修改 `main`，不改 PetLayer、Android overlay、用户导入、伙伴小屋运行时代码。

## 已完成

1. 四份用户指南（普通版 / HarmonyOS，中英文）及四份内置技能副本，已改为说明当前无内置宠物，需先导入兼容宠物包。
2. `pet_picker.dart` 顶部注释已改为“导入宠物 + 不显示”，不再把 Deepy / 鲸娘写成内置选项。
3. `app/assets/mascot/README.md` 已标明知川双子素材为归档源素材，不属于当前运行时资源；旧生成器不再被描述为当前有效构建步骤。
4. `ASSETS.md` 已更新工具链状态及保留项说明。
5. 删除失效的 Q 版专用构建器 `tooling/pets/q_action_pipeline.py`、依赖已删除运行时资源的 `test_q_p2_assets.py`，以及仅供该测试使用的 `p2_asset_baseline.json`。

## 明确保留

- `PetLayer`、用户导入宠物、Android 悬浮窗与伙伴小屋功能未改。
- `app/assets/mascot/`、`artwork/pets/` 和仍可供源素材处理使用的工具保留。
- 已移除 `docs/assets/pet-deepy-*.gif`、`docs/assets/pet-girl-*.gif` 共 32 个旧展示 GIF，以及 `app/tool/whale_src/` 中 4 个无调用方的旧鲸鱼源图。对当前文档 Markdown（包括中英文/鸿蒙指南、设计、维护、插件、测试和总览文档）与 `app/tool/` 文本工具完成文件名引用扫描，未发现实际引用。知川自有双子原创源图仍保留在 `app/assets/mascot/` 和 `artwork/pets/`。

## 验证边界

- 已通过 GitHub Compare 核对本轮改动文件清单。
- 已逐一核对八份指南 / 技能副本，旧角色仅出现在“当前不再内置”的说明中。
- 需要由本次 Android CI 完成 Dart analyze、相关测试、APK 构建与资源验证；CI 结果以本文件对应提交的 Actions run 为准。
- 这是一轮文档与工具链收尾，不构成对所有历史素材引用、许可来源或全部仓库孤立文件的百分之百证明。
