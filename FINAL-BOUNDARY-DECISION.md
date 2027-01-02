# PR #5｜产品契约核验与停止边界

**ZA-P0-PR5-DIAG-003-CONTRACT-VERIFY-001** · ZA-MASTER-001 / Phase 0 · 编码 AI A · 2027-01-02（UTC+8）  
供 ChatGPT 独立复核。**三项视觉差异保持原记录；两项产品问题都没有达到可直接修复或刷新基准的条件。**

|对象|本轮证据结论|仍须明确的产品决定|
|---|---|---|
|C1 深色 / C2 浅色 · Chat Auto-Approve|`CONTRACT_UNSPECIFIED`|分离视口贴底、只有活动条和自动允许标记、回底键隐藏且无宠物占位时，末行净距的基值与下限。|
|P1 · Pet Settings 英文选择器|`CONTRACT_CONFLICT`|新单宠是否为“只支持导入”的明确例外；若是，英文显示名及适用入口。冲突在内置前提，精确英文拼写本身尚无独立批准依据。|

## 远端复核与停止报告

[PR #5](https://github.com/giangnam728828-rgb/zichuan-assistant/pull/5) 两次均为 **Open / Draft / 未合并**。PR Head `797964772d3dd0628dd99c409a7743ccefe50eb3`；应用 B `f567728ac489115953ed7f110d2c3c39caaea68f`；应用 H `e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654`。诊断脚本 `tooling/ci/pr5_flutter_base_head_triage.py:31–34` 将 B/H 分别绑定到固定树。未将工具 Head 或移动分支用作应用 H。

**四项冻结值均相符，但仓库级推送时间变化。** GitHub `head.repo.pushed_at` 从 10:41:14 变为 11:16:12（UTC+8）。它没有指明变动分支，不能当作 PR #5 已漂移，也不能保证其他分支未动。发现后停止远端和进一步产品取证，仅封存此前核实的固定对象结果；没有切换基线。接口、取样时间及匿名接口限流后的连接器回读见[来源索引 S-01](SOURCE-AND-COMMIT-EVIDENCE.md)。

## 1. 为什么 Chat 不是“直接保留 32”或“直接回到 14”

- **历史实现及反证。** [B/H · docs/v5.0.1-chat-frame-unification.md:114–142](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654/docs/v5.0.1-chat-frame-unification.md#L114-L142) 明写“三种模式”的 `14 + headroom`，[同文:289–291](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654/docs/v5.0.1-chat-frame-unification.md#L289-L291) 又把 `_seam = -18` 归为“测试辅助公式的既有偏差”。14 有历史意图，但不是当前不可变的产品签批。旧测试的 32 原来对应覆盖式输入栏；分离后量尺未同步改变。见 HC-02～09。
- **工程变更和测试预期。** `8b8701e4ab12376c3a960b36a049d651c1e3e2eb` 在 `app/lib/ui/chat/chat_screen.dart:2007–2013` 传 `minBottomClearance`，`app/lib/ui/chat/chat_list.dart:900–907` 将分离基础量由 6+8 改成 `max(32,14)`，并非另加 32。`app/test/chat/dock/dock_chat_screen_test.dart:43–49` 明确断言 `bottomExtent, isNull` 并减 32；但同提交 `app/test/chat/jump_hysteresis_test.dart:41–65` 的独立列表仍断 `hiddenPad = 6.0 + 8`。容器不同，不能把二者当作同场景的相反产品签批。见 C-11～21。
- **正式条款与推断。** H `docs/design/settings-ia.md:794–798` 要求回复中“和活动条同一行、同高”；`docs/design/page-design.md:143–153` 关注可见性和叠卡。两者不指定列外末行净距。H `app/test/chat/chat_golden_test.dart:51–52,80–86` 两色共用 `autoApproveState()`，`app/lib/ui/theme/app_theme.dart:126–145` 共用文字与密度。相同输入应采用同一几何规则，**不等于已验证每个矩形相等**。默认渐隐是 20，而非 32（H `app/lib/ui/theme/edge_fade.dart:62–83`）。既有深/浅 75,352 / 75,675 px 差异和消息带上移 18 px 能由下限变化解释，不能证明产品选择。见 C-24～31、S-03。

**请裁决：** 以“最后一行布局框底 → 整个输入列顶”为度量，在上述条件下指定批准的净距或公式，并说明是否允许按模式或卡片数量例外。若有已批准稿，请提供版本及适用范围。不要用“接缝为零”代替净距定义。

## 2. 为什么 Pet 有明确实现，仍不能定名

- **相反的产品依据。** H [docs/design/pets.md:45–55](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654/docs/design/pets.md#L45-L55) 明列“没有内置宠物”；`ASSETS.md:32` 说“只支持用户导入”；`docs/guide/en/06-pets.md:10` 说 “no built-in pets”。但 [H · docs/design/settings-ia.md:362–371](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654/docs/design/settings-ia.md#L362-L371) 让首页显示“知川桌宠”或导入包名，且只写“首页以以上 B4 规则为准”。不能由首页优先推断全局废止，也不能只凭旧文删掉新角色。见 HP-01～06。
- **有意实现，不等于独立批准。** B `app/lib/ui/pets/pet_picker.dart:29–31,277` 曾明确按包名。`bdd8a0e734f18e5e39369d28fc77ab98f2a51945` 同文件:29–36,283,290,326 改为统一 `petDisplayName`；同提交 `app/lib/l10n/parts/bots_en.arb:327` 写入 `Zichuan Mascot`。首页说明和 `app/test/settings/settings_hub_geometry_test.dart:54–78` 的双语断言也由此提交增加，不能当作独立批准。H `app/test/pets/pet_parts_test.dart:269–295` 选中 `deepy.id`；1,972 px 差异是另一选项的标签，不是选择或偏好变化。见 P-10～15、18～26、S-02～04。
- **反证与限制。** H `PRODUCT.md:33–34` 把应用显示品牌 `Zhichuan Assistant` 与保留的技术名 `zichuan-assistant` 区分；`app/assets/pets/zichuan-mascot/pack.json:3–4` 的包名是“知川桌宠”。`app/lib/ui/pets/pet_menu.dart:111–117` 仍直接用 `pack.name`。这些既不证明新拼写错误，也不批准该拼写在全部英文入口使用。见 HP-07。

**请裁决：** 是否允许这个单宠作为内置选项、旧规格与资产说明如何适用；若允许，请给出准确英文拼写并注明首页、选择器、读屏和预览菜单的范围。首启默认、用户迁移、素材许可和视觉基准授权分别处理，不能从显示名称倒推。

## 3. 交付和权限

- **已完成**：两项静态契约核验及十问正反证归档。先看[冲突矩阵](CONTRACT-CONFLICT-MATRIX.md)，再看[Chat 专篇](CHAT-AUTO-APPROVE-CONTRACT-VERIFICATION.md)、[Pet 专篇](PET-LOCALIZATION-CONTRACT-VERIFICATION.md)和[完整证据索引](SOURCE-AND-COMMIT-EVIDENCE.md)。[SHA256SUMS](SHA256SUMS) 覆盖五份报告，不自哈希。
- **未执行**：改应用、设计文档、测试、Golden；运行测试、构建、性能实验或工作流；处理 F1–F9；变更 PR、证据分支、提交、推送、合并、发布或上传。CPU-06 与 PR #4 保持独立冻结。
- **下一步**：交 ChatGPT 独立复核远端范围和上述两项决策。未取得足够产品依据与另行授权前，不进入修复决策，不把 PR #5 标记为通过或可合并。
