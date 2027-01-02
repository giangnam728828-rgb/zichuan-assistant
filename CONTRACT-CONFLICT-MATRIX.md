# 契约冲突矩阵｜十问，两个待决事项

ZA-P0-PR5-DIAG-003-CONTRACT-VERIFY-001 · PR #5 · 编码 AI A · 2027-01-02（UTC+8）

**区分两种情形。** 同一场景只有实现、旧测量或截图互相矛盾，不足以构成两份产品契约；同一选择在两个现行文档中一处被要求展示、另一处被排除，且未明示哪条让位，则须报告产品依据冲突。以下“判断”均为综合推断，不是产品负责人签批。

**版本键**（行号从 1 开始，均为仓库根相对路径）：

- B = `f567728ac489115953ed7f110d2c3c39caaea68f`，H = `e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654`。
- C = `8b8701e4ab12376c3a960b36a049d651c1e3e2eb`，P = `bdd8a0e734f18e5e39369d28fc77ab98f2a51945`。C/H 或 P/H 表示所引路径两版内容相同，非整树相同。
- [C-xx：Chat 逐条证据](CHAT-AUTO-APPROVE-CONTRACT-VERIFICATION.md) · [P-xx：Pet 逐条证据](PET-LOCALIZATION-CONTRACT-VERIFICATION.md) · [HC/HP/S：历史原文与取证范围](SOURCE-AND-COMMIT-EVIDENCE.md)。旧运行定位见 S-03，授权范围见 S-04。

## C1/C2｜Chat Auto-Approve 深、浅色：`CONTRACT_UNSPECIFIED`

量的是内容已溢出且贴底时，**最后一行布局框底边到整个输入列顶边**的距离。先扣除输入列的分离视口和铺在输入栏后方的覆盖视口不能互换。讨论基本间距时固定为回底键隐藏、宠物不额外占位。

|问题|支持证据（性质、最小原文）|反证、作用域与判断|
|---|---|---|
|C1/C2-1 · 有无正式 32？|H `docs/design/page-design.md:65–69,143–153`（正式设计）“4 的倍数”“最近的消息始终在输入条上方”“只剩一张时就是普通的一行”；H `docs/design/settings-ia.md:794–798`（正式设计）“和活动条同一行、同高”。|H `docs/v4.5-leftovers.md:19–24`（历史实现）确有“按输入栏实测高度 + 32dp 淡出尾”，指旧覆盖路径。当前要求能约束可见性和同排，**不能选定 split 的 32**；“一行”也不指定 14。C-02、03、05、26；HC-02～04。|
|C1/C2-2 · 14 是偶然的吗？|B/H `docs/v5.0.1-chat-frame-unification.md:114–142,289–291`（历史工程目标）“三种模式……`14 + headroom`”，`_seam = -18` 被记为“测试辅助公式的既有偏差”。B `app/lib/ui/chat/chat_list.dart:896–903` 是 `widget.bottomInset + AppSpace.sm`。|H `app/lib/ui/chat/shared/conversation_scroll_engine.dart:161–207`（实现）改用 `math.max(math.max(base, jump), headroom)`。**14 有明确设计史，不是偶然；未证实曾获产品定值签批，亦非现行总量恒等式。** C-08～13；HC-07～09。|
|C1/C2-3 · 明暗几何是否应一致？|H `app/test/chat/chat_golden_test.dart:51–52,80–86`（测试预期）`Brightness.values`、同一 `autoApproveState()`；H `app/lib/ui/theme/app_theme.dart:34–65,126–145`（实现）共用 `_build`、`VisualDensity.standard`。H `docs/design/polish-guide.md:115–119`（正式流程）“浅色 + 深色 golden”。|分开比图不是跨主题矩形相等断言；H `app/lib/ui/theme/edge_fade.dart:62–83` 另有高对比度限制，非按亮度分流。**其余条件一致应共用几何规则**，未见亮度例外，也未实测逐框相等。C-14、24、27～31。|
|C1/C2-4 · C 符合规范吗？|C/H `app/lib/ui/chat/chat_screen.dart:2007–2013,2771–2787`、`app/lib/ui/chat/chat_list.dart:893–912,932–935`（实现）“without adding the composer height a second time”、`math.max(widget.minBottomClearance, widget.bottomInset + AppSpace.sm)`；H `app/lib/ui/chat/shared/conversation_scroll_engine.dart:281–282` 为 `32.0`。|C 沿用了覆盖式尾量，**对分离布局是新下限而非恢复 B**。符合避免重复扣高的方向与 H 的几何断言，偏离旧基础量；无证据证明产品批准该数值。默认遮罩仍 20；保护量已 ≥32 时无增量。C-11～15、17；HC-05、10。|
|C1/C2-5 · 反证是否同场景？|C/H `app/test/chat/dock/dock_chat_screen_test.dart:43–56,67–73` 断 `bottomExtent, isNull` 且 `_columnTop(tester) - 32 - _lastRowBottom(tester)`；`app/test/chat/scroll_settle_test.dart:40–47,64–79,97–131` 连无 Todo/Goal 的 echo 都用此尺（测试预期）。|同 C/H `app/test/chat/jump_hysteresis_test.dart:41–65` 的 `hiddenPad = 6.0 + 8` 是无此参数的独立列表；H `app/test/chat/chat_screen_test.dart:399–432,577–600` 的自动允许专测约束同排与状态，未量其末行。**存在工程分歧，不是两条同时适用的正式定值要求**；不推出按卡片数或审批开关特判。C-16～26；HC-03、11。|

**反事实边界（推断，C-11～15、30～31）。** 令 M 为浮动按钮和宠物所需保护量的最大值，则普通分离路径 `Δ = max(32,M) − max(14,M)`。M≤14 时 Δ=18；14<M<32 时为 32−M；M≥32 时为 0。旧运行两色消息带上移 18 px 与第一种情形一致；不证明每一行都刚性平移、首行丢失或可滚回。历史基准和现存断言都不应被单方提升为产品裁决。

## P1｜Pet Settings 英文选项：`CONTRACT_CONFLICT`

判定对象是**英文选择器应否出现这个内置项及其应显示的名称**。对内置前提有相反产品依据；单独看英文拼写，则未找到两种已批准译名，也没有找到批准现词的独立记录。

|问题|支持证据（性质、最小原文）|反证、作用域与判断|
|---|---|---|
|P1-1 · 英文名称有正式依据吗？|P/H `app/lib/l10n/parts/bots_en.arb:326–328`、`app/lib/l10n/parts/bots_zh.arb:740–742`（实现）`Zichuan Mascot` / `知川桌宠`；P/H `app/test/settings/settings_hub_geometry_test.dart:51–78`（测试预期）`(AppLocale.en, 'Zichuan Mascot', 'None')`。|H `PRODUCT.md:33–34`（正式应用品牌）“Zhichuan Assistant”与 `zichuan-assistant` 明确分开。H `app/assets/pets/zichuan-mascot/pack.json:3–4`（实现）仅有中文 `name`。**确定了实现字符串，没有找到正式英文命名条款**；不能据应用名或 ID 代拟译名。P-04～07、14、20、25；HP-07。|
|P1-2 · 旧规定仍有效吗？|H `docs/design/pets.md:3–4,45–55`（正式规格）“运行时只显示用户导入的宠物包”“没有内置宠物”；H `ASSETS.md:23–34`（资产政策）“只支持用户导入”；H `docs/guide/en/06-pets.md:10–12`（用户说明）“no built-in pets”。|H `docs/design/settings-ia.md:368–371`（正式首页规则）把“知川桌宠”与导入包区分；H `docs/design/pets.md:290–291` 同文也记 V3，技术段未改产品条款。**不能自行宣告旧规失效，亦不能据旧文删新宠**。移除上游角色与是否可附带新单宠分属两个问题。P-01～09、16～18；HP-02～05。|
|P1-3 · B4 是否明示取代？|B `docs/design/settings-ia.md:362–367` “分组数与配色以 B4 为准” → P/H 同文件:362–371 “首页以以上 B4 规则为准”“展示不改选择、性能默认值或隐藏期限”（正式契约）。|P/H `app/lib/ui/pets/pet_settings_page.dart:42–60,85` 的 `PetEntryTile` 打开 `PetSettingsPage`，不是同一组件。H `app/test/pets/pet_parts_test.dart:269–295` 才是 P1。**局部优先≠全局取代**；共享显示函数也不是对选择器、菜单或 Golden 的授权。P-12、18～21；S-04、HP-01、06。|
|P1-4 · 其他语言与入口一致吗？|H `docs/i18n-static.md:5–9,27`（语言接入规则）“默认仍只生成中文、英文”；H `app/lib/l10n/l10n.dart:23–28,48–55`（实现）`supported = [zhCN, en]`；P/H `app/lib/ui/pets/pet_picker.dart:31–36,283–290,326` 区分内置、导入和不显示。|H `app/lib/ui/pets/pet_menu.dart:42–48,81–84,111–117` 的预览仍用 `pack.name`。**中英键对应，但不能称每个入口均本地化或拼写已合规**。不虚构第三语言；有效导入名保留，未知/缺名与系统语言回退另见 P-10～15、22；HP-07。|
|P1-5 · 有意修改还是实现偏差？|B `app/lib/ui/pets/pet_picker.dart:29–31,277` “shows its pack's own `name`” → P/H:29–36 “Keep the picker, its semantics and the hub consistent”，`defaultPetId` 返回 `l10n.botsPetMascot`（历史实现）。|P 同时改了设计、词条、选择器和首页测试，不是四份独立签批。H `app/test/pets/pet_parts_test.dart:278–293` 仍用 `packId: deepy.id`；旧设置首页两图审查也未批准此页。**有意扩大显示逻辑；产品有无批准该扩大与拼写，未证实。** P-09～12、20～26；S-02～04、HP-04～06。|

## 对主管的最小请求

1. 指定普通分离视口在上述条件下的基础净距、度量端点和适用范围；如沿用或废止旧规则，请给出对应记录。不要从“同排”或“接缝应为零”反推数值。
2. 先裁定新单宠是否为仅导入规则的明确例外，再给出中文包名与批准的英文显示名、应覆盖的入口、旧规格与指南的优先级。显示名不等于首启默认、迁移或发行许可。

[最终边界](FINAL-BOUNDARY-DECISION.md)：以上两问回答之前，保留三个原始差异，停止在只读阶段。
