[返回复核首页](README.md) · [原矩阵](review/CONTRACT-CONFLICT-MATRIX.md)

> 网页版：已改变的文件链接定位到候选补丁；其他链接指向固定仓库版本。

# 契约冲突矩阵：普通聊天净距与内置宠物名称

现行规则见[页面设计](CHANGES.md#change-18)、[宠物规格 §2.1、§9](CHANGES.md#change-19)、[设置首页 §4.2](CHANGES.md#change-20)和[素材说明](CHANGES.md#change-01)。下表把冲突、适用条件和可复核的断言放在一起。测试列说明**测什么**，不表示已运行、通过或批准更新基准图。

B、H 是[固定的两个应用版本](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/tooling/ci/pr5_flutter_base_head_triage.py#L31-L34)，分别为 `f567728ac489115953ed7f110d2c3c39caaea68f` 和 `e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654`，不是当前工作树。下文的版本差异只解释历史，链接指向仓库中的维护位置。

## C1 / C2 · 普通聊天自动允许，深色 / 浅色

只量**普通聊天分离视口、消息溢出且贴底**时的净距：整个输入列顶边的纵坐标减去末行布局框底边的纵坐标，不量文字墨迹或输入框玻璃边。令 `M = max(回底键保护区, 宠物抬头空间)`，单位为 dp。回底键可见时保护区为 `18 + 44 + 8 = 70`，隐藏时为 0；宠物未显示时抬头空间为 0。

| 冲突 / 问题 | 现行规则 | 依据与差异 | 测试覆盖 |
|---|---|---|---|
| C1/C2-1 · 32 是渐隐还是净距？ | 净距下限 **32 dp**，不以渐隐长度计算。 | [旧覆盖布局](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/docs/v4.5-leftovers.md)把列高算进留白；[分离布局](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/lib/ui/chat/chat_screen.dart)已扣除输入列。H 虽复用 `fadeTail` 数值，[绘制遮罩](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/lib/ui/theme/edge_fade.dart)的默认底尾是 20 dp。 | [自动允许视口](CHANGES.md#change-12)核对溢出、贴底、列表底边、列顶和末行底边。 |
| C1/C2-2 · 14 是否应保留？ | 保留 `6 + 8` 呼吸位，取 `max(32, 6 + 8, M)`，不叠加。 | [旧工程记录](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/docs/v5.0.1-chat-frame-unification.md)曾写 `14 + headroom`；[共享计算](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/lib/ui/chat/shared/conversation_scroll_engine.dart)的 `bottomPadFor` 对基础、键和宠物取最大值。 | [共享几何](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/test/collab/shared_viewport_test.dart)分别检查键的显隐和宠物高低；[普通聊天](CHANGES.md#change-12)再检查 32 的下限及上翻时的保护区。 |
| C1/C2-3 · 两种主题是否不同？ | 同条件下共用几何规则。生成中活动条可见时，自动允许标记与它同排、同高，不多占一行。 | [权限胶囊](CHANGES.md#change-20)约束同排，不决定净距；[明暗基准图用例](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/test/chat/chat_golden_test.dart)使用同一个 `autoApproveState()`。 | [跨主题测量](CHANGES.md#change-12)直接比较列顶和末行底边；[状态条用例](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/test/chat/chat_screen_test.dart)检查标记位置、读屏及操作。 |
| C1/C2-4 · H 是恢复 B 吗？ | 不是。按当前帧实测输入列，包含可见控件和外壳未扣的底部安全区，只扣一次。H 的分离布局下限符合现行规则。 | `8b8701e4` 为[普通列表](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/lib/ui/chat/chat_list.dart)引入 `minBottomClearance`。B 为 `max(14, M)`，H 为 `max(32, M)`；没有再加列高。 | [Dock 动画](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/test/chat/dock/dock_chat_screen_test.dart)、[输入列变化](CHANGES.md#change-13)量逐帧接缝；[安全区变化](CHANGES.md#change-12)核对列位移和净距。 |
| C1/C2-5 · 旧断言是否同场景？ | 32 不是审批开关或卡片数量的特例。短内容顶部对齐，上翻保留阅读位置。 | [独立列表](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/test/chat/jump_hysteresis_test.dart)未传页面下限，隐藏键时测 14；不能套在整个普通聊天页上。 | [短内容与键盘](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/test/chat/chat_top_boundary_test.dart)覆盖独立列表；[上翻与回底](CHANGES.md#change-12)检查首行可见、保护区变化不挪动阅读位置、主动回底恢复净距。 |

因此 B → H 的留白增量在 `M ≤ 14` 时为 18 dp，在 `14 < M < 32` 时为 `32 − M`，在 `M ≥ 32` 时为 0。不能从一张图推断全屏恒移 18 像素。上翻后末行可能已在屏幕外，此时检查列表的预留量，不要求末行仍然贴底。

## P1 · 宠物设置英文选择器

| 冲突 / 问题 | 现行规则 | 依据与差异 | 测试覆盖 |
|---|---|---|---|
| P1-1 · 英文名按包名还是应用名？ | 唯一内置项 `zichuan-mascot` 显示 **知川桌宠 / Zichuan Mascot**。ID 仅作识别。 | [运行时清单](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/assets/pets/zichuan-mascot/pack.json)的 `name` 是中文；以[中文](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/lib/l10n/parts/bots_zh.arb)、[英文](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/lib/l10n/parts/bots_en.arb)的 `botsPetMascot` 为准，不从[应用品牌](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/PRODUCT.md)推译。 | [选择器](CHANGES.md#change-14)同时查内置项、导入名和不显示；[设置页](CHANGES.md#change-15)核对文本和读屏标签。 |
| P1-2 · “仅导入”是否仍排除它？ | 仅此一个内置例外，与导入包并列。不恢复 Deepy、鲸娘等上游受限美术。 | [清理记录](CHANGES.md#change-28)是当时快照；现行[打包声明](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/pubspec.yaml)与[注册列表](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/lib/pets/pet_prefs.dart)均指向单宠。 | [内置包用例](CHANGES.md#change-14)检查包加载和单元素列表；[Android 清单解析](CHANGES.md#change-05)检查打包 ID。 |
| P1-3 · B4 是否覆盖全部入口？ | B4 只规定首页摘要；未启用或临时隐藏显示「不显示 / None」，不改用户选择或隐藏期限。其他入口按宠物规格。 | [首页与宠物页](CHANGES.md#change-11)分别由 `PetEntryTile` 与 `PetSettingsPage` 渲染。 | [首页摘要](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/test/settings/settings_hub_geometry_test.dart)覆盖中英名称、隐藏到期、异步导入名和偏好不变；不替代选择器用例。 |
| P1-4 · 中英文及各入口如何一致？ | [首页、选择器及读屏](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/lib/ui/pets/pet_picker.dart)、[长按预览与换宠物](CHANGES.md#change-10)、[Android 悬浮读屏](CHANGES.md#change-02)按 ID 区分。有效导入名即使同名也保留；加载中、缺名、空白或仅为自身或内置 ID 时用「导入的宠物 / Imported pet」。 | [应用语言](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/lib/l10n/l10n.dart)为中、英；Flutter 使用 `petDisplayName`，Android 使用 `overlayPetName`。 | [选择器、菜单与署名](CHANGES.md#change-15)核对两种语言；[悬浮名称](CHANGES.md#change-05)检查同名导入及无效名称回退，不等于真机读屏验收。 |
| P1-5 · B → H 是改选还是改显示？ | 是显示逻辑变化，不是新增内置包或自动改选。内置项页脚不冒用上游署名；导入包只用实际元数据。 | B 的选择器沿用清单名；`bdd8a0e7` 让 H 的内置选项使用本地化名称。H 的菜单预览仍直读包名，现[菜单预览](CHANGES.md#change-10)与[选择器](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/app/lib/ui/pets/pet_picker.dart)一致。 | [英文宠物页基准图用例](CHANGES.md#change-15)中选中的是导入夹具，内置项同屏可见；另有页脚断言。[偏好用例](CHANGES.md#change-14)单独检查显式选择。 |

## 未决范围与维护

- 未在这里规定覆盖式视口、议会、团队或其他独立列表的新净距，也不据此修改权限行为。图像差异及基准图是否更新须另行评审。
- 名称规则不决定首启、设备性能策略、迁移、新语言或其他素材的发行许可。[旧计划](CHANGES.md#change-25)、[接入准备](CHANGES.md#change-26)和[风险登记](CHANGES.md#change-27)的空列表记录不覆盖现行单宠规则，也不因此关闭其他历史风险。
- 修改显示规则时同步核对普通版[中文](CHANGES.md#change-24)、[英文](CHANGES.md#change-21)与鸿蒙版[中文](CHANGES.md#change-23)、[英文](CHANGES.md#change-22)，并与[随包指南](https://github.com/giangnam728828-rgb/zichuan-assistant/tree/797964772d3dd0628dd99c409a7743ccefe50eb3/app/assets/skills/dsh-go-guide)的对应副本保持一致。
