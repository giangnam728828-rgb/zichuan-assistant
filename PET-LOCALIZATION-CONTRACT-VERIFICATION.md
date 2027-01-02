# P1｜Pet Settings 英文名称契约核验

ZA-P0-PR5-DIAG-003-CONTRACT-VERIFY-001 · 编码 AI A · 2027-01-02（UTC+8）  
[历史及原件索引](SOURCE-AND-COMMIT-EVIDENCE.md) · [冲突矩阵](CONTRACT-CONFLICT-MATRIX.md) · [决策边界](FINAL-BOUNDARY-DECISION.md)

**CONTRACT_CONFLICT** — 冲突在“是否有这个内置选项”这一命名前提，不是两份正式英文词表互相矛盾。

- 正式宠物规格说“没有内置宠物”；资产政策与中英指南同向（P-01～P-03、P-16～P-17）。设置首页的新规则却把“知川桌宠”与“导入包名”并列为两种值（P-18）。两套仍在案的文字，在同一用户选择能否代表内置项上无法直接兼容。首页条款有明确的局部优先级，未见跨文档废止条款。不能只因文件尚在就断定旧规定仍最终有效，也不能因较新实现已落地就宣告其作废。
- 英文 `Zichuan Mascot` 有明确的词条、代码和首页测试依据，**未找到独立的正式英文命名批准**（P-10、P-14、P-18、P-20、P-23、P-25）。选择器跟随首页是实现者有意为之；B4 原文没有给英文拼写。详见来源索引 HP-01～07。
- P1 的英文样例选中 `deepy.id`，改变的是另一项，并不是把默认选择改成了内置宠物。既有差异 1,972 px（0.15%），H 首跑和三次重复均失败，定位见 P-21、P-26 及来源索引 S-03；本轮未执行测试、制图或修改产品。

版本：H = `e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654`（应用 HEAD）；B = `f567728ac489115953ed7f110d2c3c39caaea68f`（应用 Base）。除标明 B 或历史版外，均按 H 行号。

## 五问逐项结论

### 1. “Zichuan Mascot”是否有正式产品命名依据？

**结论：有明确的英文实现词条和中文包名，未查到对这串英文的独立产品批准。**

- 资产 manifest 以 `id = zichuan-mascot`、`name = 知川桌宠` 固定中文名称（P-04）；`pubspec.yaml` 把该目录以“内置桌宠「知川桌宠」”加入 APK 资源（P-05）。Dart 和 Android 测试都把 manifest 名称断言为“知川桌宠”（P-06、P-07）。这些证据只锁定清单名，不指定英文 UI。
- 英文词条精确写为 `botsPetMascot: Zichuan Mascot`，中文精确写为 `botsPetMascot: 知川桌宠`（P-14）；picker 对 `defaultPetId` 走该 l10n key，而不是读取中文 pack name（P-10）。所以“Zichuan Mascot”是当前实现确定的英文显示名。
- 但 `PRODUCT.md` 只把应用品牌确定为“知川助手（Zhichuan Assistant）”，并要求不复用上游 mascot artwork，没有单独批准“Zichuan Mascot”作为宠物的正式产品命名条款（P-25）。同时旧宠物正式规格坚持无内置（P-01、P-02）。故可确认“实现命名已定”，不能确认“产品命名已正式批准”。

### 2. `docs/design/pets.md` 与 `ASSETS.md` 是否仍然有效？

**结论：它们在 H 中仍是可引用文档，本次未查到全局废止/替代声明；对内置策略而言与 B4/实现直接冲突，不能自行判定为失效。**

- `docs/design/pets.md:1-4` 标记为 2026-10-25“正式版”，并写明素材及运行时“只显示用户导入的宠物包”（P-01）。同文件 `:47-56` 把“用户导入的宠物包 + 不显示”列为选宠物内容，默认值为“无内置宠物（不显示）”（P-02）。
- `ASSETS.md:23-34` 记载上游 Deepy/Whale girl 已删除，并明确“桌宠改为只支持用户导入的宠物包；品牌改用自有 river mark”（P-03）。
- 反证是 H 的内置项登记、资源声明和测试指向同一单宠（P-04～P-09）。仅凭代码不足以认定两份产品依据冲突；关键是 B4 明文把“知川桌宠”与导入包区别开（P-18）。旧文档日期不等于条款日期：仅导入于 2026-12-12 明确写入；`docs/design/pets.md:290–291` 后来写入 V3 动画说明，并未改 §2.1（HP-02、HP-05）。
- 不能用“上游受限素材已删除”推导“知川自有 mascot 也禁止内置”：`ASSETS.md:11-21` 明确把知川角色源素材与运行时包区分；当前 `app/assets/pets/zichuan-mascot/pack.json` 和 pubspec 证明另有新单宠包（P-04、P-05），不是所有权、授权或发行许可的证明。但这仍不能把“已实现”升级为“已批准”。

### 3. B4 是否取代旧文档，还是只覆盖特定页面？B4 是否自动覆盖 Golden？

**结论：证据只支持 B4 覆盖设置首页的宠物状态行及其显示语义，不支持自动取代宠物系统正式规格、用户指南、宠物选择器契约或英文 Golden。不能假定 B4 自动覆盖。**

- B4 原文只说“设置首页”已经改版；“外观与交互中的宠物行”显示“知川桌宠”或导入包名，缺名/加载中回退“导入的宠物”，未启用/临时隐藏显示“不显示”；并明确“这一节其余段落是 2026 年初的初版设计，首页以以上 B4 规则为准”（P-18）。这是一条**首页局部优先规则**，不是宠物系统全局废止声明。
- 当前设置首页确实插入 `PetEntryTile`（P-19）；`PetEntryTile` 使用 `petDisplayName`，所以首页状态行按 B4 走本地化名（P-12）。
- B4 几何测试中的宠物状态断言针对设置首页 entry tile：中英内置名/None、临时隐藏不改选择、导入包 pending/resolved 的回退，并且明确不读取内置资产来显示名（P-20）。这不能证明完整 `PetSettingsPage` 的所有选项或 Golden 已获产品批准。
- 完整宠物页英文仍依赖 `pet_parts_test.dart` 的英文 Golden；该测试只在 `useEnglish`/`inEnglish` 后取图并匹配 `en_pet_settings_light.png`，紧随其后的另一个测试的名称断言仍是中文 Deepy、鲸娘、不显示（P-21）。因此 B4 key-by-key 首页测试不自动覆盖完整英文选择器 Golden。
- B4 规则与 `docs/design/pets.md`/`ASSETS.md` 的无内置政策没有给出版本优先级、废止记录或产品批准单。保守合同判断应保持冲突，不得刷 Golden 代替裁决。

### 4. 当前名称是否符合其他语种环境的命名策略？实际回退是什么？

**结论：首页与选择器的中英映射符合现行机制；不是所有入口都按同一规则取名。没有证据支持第三套正式译名。**

- `l10n.dart` 明确字符串来自 `parts/<area>_{zh,en}.arb`，支持 `zh_CN` 和 `en`，`resolve` 对显式 `en` 选 English、显式其他语言选 `zh_CN`；未显式选择时按系统列表顺序取首个 `zh` 或 `en`，列表非空但无匹配时回退英语，空列表或 null 则回退简体中文（P-15）。
- 生成 delegate 也只声明 `[Locale('en'), Locale('zh')]`，`isSupported` 只接受 `en`/`zh`，lookup 只构造 `L10nEn` 或 `L10nZh`（P-15）。因此当前仓库没有可据以审查的日文、繁中、西语等独立宠物命名策略。
- B 版 `app/lib/ui/pets/pet_picker.dart:29–31,277` 原有意遵循 “A built-in pet shows its pack's own `name` once it loads”。H 改为内置名本地化。英文词条为 `None / Zichuan Mascot / Imported pet`，中文对应 `不显示 / 知川桌宠 / 导入的宠物`（P-14）；生成英文/中文实现完全一致（P-14）。在两种现有语言里，“Zichuan Mascot”符合当前 key 对 key 的本地化策略。
- `petDisplayName` 的实际分支是：`if (id == noPetId) return l10n.botsPetNone;`；`if (id == defaultPetId) return l10n.botsPetMascot;`；导入包名 trim 后为空、等于 id 或等于 default ID 时 -> `botsPetImported`；其他有效导入名去除首尾空白后返回（P-10）。`PetPack.parse` 在 pack 缺名时才把 name 回退为 id（P-22），但 picker 又把这种 id 形态拦到 `Imported pet`，避免把内部 ID 显示给用户（P-10）。
- 交互菜单直接显示 `pack.name`（P-13），若传入此内置包，预览仍会读到中文，而切换弹层的 `PetPicker` 走本地化（HP-07）。这限制了“所有英文入口统一”的说法；导入包有效名称则按 P-10 保留。产品品牌文档只确定“知川助手 / Zhichuan Assistant”，未规定其他语种的 mascot 品牌译名（P-25）。

### 5. 有证据证明这是有意的产品变更，而非未经确认的实现偏差吗？

**结论：有充分证据证明这是有意的实现变更，但没有充分证据证明产品正式批准了它，也没有证据消除旧文档冲突。**

- `bdd8a0e734f18e5e39369d28fc77ab98f2a51945` 的只读提交标题是 `fix(settings): use one indexed model entry and readable B4 pet status without changing preferences`；其 diff-tree 明确涉及 `app/lib/l10n/*`、`app/lib/ui/pets/*`、`app/lib/ui/settings/*`、`docs/design/settings-ia.md` 和 B4 settings tests。当前 H 的 `petDisplayName`、B4 文档和测试与该意图相互印证（P-10、P-12、P-18、P-20）。
- `713b03404df97dcf4361b026ddf140386c589417`（2026-12-20）标题为 `feat(pet): ship the 知川桌宠 built-in pack`，只读 diff-tree 显示新增 `app/assets/pets/zichuan-mascot/pack.json`、修改 `pet_prefs.dart`/`pet_picker.dart`、新增 `builtin_pet_test.dart` 并更新宠物 Goldens；后续 `6ddc626573439a2290ce5394aa7406f134205882`、`da4b83927e9459f365a582ee74e1517c53d25e83`、`39d3645c31358f3e625136d5572a5ad8b939fe82` 继续演进该包。该历史证明“新增内置”不是偶然一行代码，但不证明与旧产品规范冲突已经得到正式批准（P-04～P-09及本段历史 SHA）。
- 当前存储实现还明确把显示与选择分离：`petDisplayName` 只返回字符串（P-10）；`PetPrefs` 保存的是 `packId`，旧 upstream ID 迁移到 default mascot，显式“不显示”和用户导入包保持（P-09）。因此不能把这次英文文本差异反证为存储污染或选择动作失败。
- 反证/限制仍在：旧正式规格、资产说明和多套用户指南未同步为内置 mascot（P-01～P-03、P-16、P-17），也未在本次资料中找到针对英文选择器的产品批准记录或“B4 全局取代旧规格”声明。故“有意实现”不等于“正式批准产品合同”。

## 证据表（供主管引用）

> 版本说明：除特别标明的历史 commit 外，除仓外 P-26，文件证据取自 H=`e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654`；Base 对照为 B=`f567728ac489115953ed7f110d2c3c39caaea68f`。P-01～03、18、25 为正式契约或局部政策；P-16、17 为用户说明；P-06、07、20、21、26 为测试预期或旧观察；其余为历史实现（含 H）及提交意图。五问裁断为综合推断。“性质”说明它能证明什么，“反证/限制”说明不能推出什么。

| ID | 准确仓库路径#行号；原文最小摘录 | 性质 | 反证/限制 |
|---|---|---|---|
| **P-01** | `docs/design/pets.md:1-4`：`2026-10-25...正式版`；`知川助手不再内置桌宠`；`运行时只显示用户导入的宠物包`。 | 旧/正式宠物系统规格的无内置政策。 | 同一 H 有后续内置包与 B4 设计；未见废止记录，故与实现冲突。 |
| **P-02** | `docs/design/pets.md:47-56`：选宠物为“用户导入的宠物包 + 不显示，...没有内置宠物”；默认“无内置宠物（不显示）”。 | 旧规格把可选范围和默认值都限定为 imported/none。 | 不能解释 H 的 `builtInPets` 和默认 `zichuan-mascot`。 |
| **P-03** | `ASSETS.md:23-34`：上游宠物已删除；`桌宠改为只支持用户导入的宠物包；品牌改用自有 river mark`。 | 资产/品牌政策的 imported-only 明文。 | 上游受限美术删除不等于知川自有 mascot 禁止内置；P-04/P-05 显示另有单宠包。 |
| **P-04** | `app/assets/pets/zichuan-mascot/pack.json:1-4`：`"id": "zichuan-mascot"`；`"name": "知川桌宠"`。 | 当前实际内置 manifest 的 ID 与中文名称。 | 证明资产存在及实现名，不单独证明产品批准；与 P-01～P-03 冲突。 |
| **P-05** | `app/pubspec.yaml:189-190`：`内置桌宠「知川桌宠」`；`- assets/pets/zichuan-mascot/`。 | 应用资源声明，非只供测试的 fixture。 | 声明不等于本轮实测 APK，更非正式签批。 |
| **P-06** | `app/test/pets/builtin_pet_test.dart:80-85`：`pack.id ... defaultPetId`；`pack.name, '知川桌宠'`。 | Dart 运行时加载及名称契约。 | 测试契约不等于产品意图批准。 |
| **P-07** | `app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt:124-127`：`parsesTheShippedManifest`；`assertEquals("知川桌宠", pack.name)`。 | Android 侧也读取同一 shipped manifest 名称。 | 跨端一致仍不解决文档冲突。 |
| **P-08** | `app/lib/pets/pet_prefs.dart:15-24`：`builtInPets = <String>['zichuan-mascot']`；`defaultPetId = 'zichuan-mascot'`；旧 ID 列表。 | 运行时注册内置项及默认项。 | 与 P-02/P-03 的无内置、默认不显示直接相反。 |
| **P-09** | `app/lib/pets/pet_prefs.dart:190-220`：旧 upstream ID 迁移到 `defaultPetId`；显式 `noPetId`/导入包保持；未显式时按性能默认选择 mascot 或 none。 | 选择、回退、存储链；显示名不参与写入。 | 仅证明实现行为，不证明该默认策略获产品批准。 |
| **P-10** | `app/lib/ui/pets/pet_picker.dart:29-37`：`if (id == noPetId) return l10n.botsPetNone;`；`if (id == defaultPetId) return l10n.botsPetMascot;`；异常导入名 -> `botsPetImported`；其余返回原名。 | 真实显示名来源、英文/中文 key 分离、导入回退。 | 只证明 picker 实现契约；不能自动覆盖 B4 之外的产品规范。 |
| **P-11** | `app/lib/ui/pets/pet_picker.dart:176-188,282-290`：built-in、导入包、None 组成 tiles；`pack` 异步读取；`petDisplayName` 作为 label。 | 选择器确实列出内置、导入和 None，并为异步包名提供显示 helper。 | `tiles` 存在不能证明产品应保留内置项；Golden 仍是视觉证据而非意图裁决。 |
| **P-12** | `app/lib/ui/pets/pet_settings_page.dart:51-60`：`PetEntryTile` 读取 selected id/pack name 后调用 `petDisplayName`，显示 `Text(name)`。 | 设置首页宠物行与 picker 共享显示语义。 | 共享 helper 不能扩大 B4 的文档范围。 |
| **P-13** | `app/lib/ui/pets/pet_menu.dart:42-48,99-117`：menu 接收 `PetPack pack`；预览直接显示 `pack.name`。 | 长按菜单的跨入口名称限制：pack 自有名原样显示。 | 不证明英文翻译策略；用户导入名不是产品内置名。 |
| **P-14** | `app/lib/l10n/parts/bots_en.arb:326-328`：`None / Zichuan Mascot / Imported pet`；`app/lib/l10n/parts/bots_zh.arb:740-742`：`不显示 / 知川桌宠 / 导入的宠物`；生成实现 `app/lib/l10n/gen/app_localizations_en.dart:3128-3134`、`app/lib/l10n/gen/app_localizations_zh.dart:2945-2951` 同值。 | 源 ARB→生成实现的双语一致性和英文确切拼写。 | 词条存在不等于命名已获产品批准；只有 en/zh。 |
| **P-15** | `app/lib/l10n/l10n.dart:7-8,20-55`：分片只有 `{zh,en}`；supported `[zhCN,en]`；显式非 en 归 zh；非空系统列表未命中归 en，空或 null 归 zh_CN；生成 delegate `app/lib/l10n/gen/app_localizations.dart:92-94,43832-43846` 只支持 en/zh。 | 实际语言策略和回退边界。 | 不能据此推导日文/繁中/西语的命名；未知显式选择被归 zh 是策略实现，不是新增语言。 |
| **P-16** | `docs/guide/en/06-pets.md:8-16` 与 `docs/guide/zh/06-pets.md:8-16`：`This version ships with no built-in pets` / `当前版本不附带内置宠物`。 | 面向用户的英文/中文指南仍宣传 imported-only。 | 可视为未同步或仍有效的旧产品依据；无版本废止标记，不能忽略。 |
| **P-17** | `docs/guide/harmony/en/06-pets.md:8-16`、`docs/guide/harmony/zh/06-pets.md:8-16` 以及对应 `app/assets/skills/dsh-go-guide/harmony-{en,zh}-06-pets.md:10`：仍写 no built-in/不附带内置。 | 跨平台用户指南同样未切换为内置 mascot。 | 文案同步不代表额外的独立批准；不能用 Android 实现自动覆盖。 |
| **P-18** | `docs/design/settings-ia.md:364-371`：§4.2 设置首页（:362）“显示「知川桌宠」或导入包名”“首页以以上 B4 规则为准”。 | B4 的明确优先级和作用域：设置首页局部规则。 | 没有“替代 docs/design/pets.md、ASSETS.md、指南或全部宠物页”的措辞。 |
| **P-19** | `app/lib/ui/settings/settings_screen.dart:220-236`：外观分组插入 `const PetEntryTile()`。 | B4 UI 实际落点是设置首页外观分组。 | 不代表完整选择器、菜单和 Golden 自动采用 B4 产品策略。 |
| **P-20** | `app/test/settings/settings_hub_geometry_test.dart:38-79,82-109`：B4 中英 `知川桌宠/Zichuan Mascot`、`不显示/None`；pending/missing 导入回退 `导入的宠物`；选择对象保持不变。 | B4 key-by-key 行为与回退测试边界。 | 仅测 `PetEntryTile`；不测完整 `PetSettingsPage` 英文 Golden，也不裁决旧文档。 |
| **P-21** | `app/test/pets/pet_parts_test.dart:269-295`：`useEnglish` + `inEnglish(const PetSettingsPage())`，`packId: deepy.id`，匹配 `goldens/en_pet_settings_light.png`；`:297-309` 名称断言仍是中文 Deepy/鲸娘/不显示。 | 英文完整宠物页的视觉检测边界及断言缺口。 | Golden 不能单独证明产品想要哪一个文本；本报告不刷新图。 |
| **P-22** | `app/lib/pets/pet_pack.dart:527-530`：`name: _string(json['name']) ?? id`；`app/lib/ui/pets/pet_picker.dart:34-36` 将空/ID形态改为 `botsPetImported`。 | pack name 缺失的实际回退链，避免内部 ID 直接成为用户文案。 | 不是对所有语言的翻译；有效用户自定义名按原文保留。 |
| **P-23** | 历史元数据：`bdd8a0e734f18e5e39369d28fc77ab98f2a51945`，标题 `fix(settings): use one indexed model entry and readable B4 pet status without changing preferences`；只读 `diff-tree` 涉及 l10n、`pet_picker.dart`、`pet_settings_page.dart`、settings hub、B4 tests、`settings-ia.md`。当前对应实现行见 P-10/P-12/P-18/P-20。 | 证明实现者有意做“可读 B4 状态且不改偏好”的变更。 | commit 标题是工程意图，不是产品或主管批准；旧文档仍冲突。 |
| **P-24** | 历史元数据：`713b03404df97dcf4361b026ddf140386c589417`（2026-12-20），标题 `feat(pet): ship the 知川桌宠 built-in pack`；只读 `diff-tree` 新增 pack、prefs/picker、builtin tests、更新 Goldens；后续 `6ddc626573439a2290ce5394aa7406f134205882`、`da4b83927e9459f365a582ee74e1517c53d25e83`、`39d3645c31358f3e625136d5572a5ad8b939fe82` 继续演进。 | 证明内置 mascot 是连续的、明确命名的实现历史，不是随机偏差。 | 历史实现链仍不能替产品签批；更早历史见来源索引 HP-01～HP-05。 |
| **P-25** | `PRODUCT.md:27-34`：保留原生能力，替换受限品牌 artwork；`Do not reuse upstream DSH Go marks or mascot artwork.`；操作者选择品牌 `知川助手 (Zhichuan Assistant)`。 | 品牌/资产边界：应用品牌与上游素材分离。 | 未给出“Zichuan Mascot”独立产品批准名，也未规定第三语言译名。 |
| **P-26** | 同级前置报告 `ZA-P0-PR5-DIAG-003-REGRESSION-ANALYSIS-001/PET-LOCALIZATION-GOLDEN-ANALYSIS.md:9-15`：固定 HEAD-only 英文 Golden 差异；文本变化候选与 B4 相符但“不能仅凭候选源码断言应更新 Golden”。 | 既有静态 Golden 定位可作为范围背景。 | 不把 Golden 当产品合同；本轮未跑测试、未改图、未宣布通过。 |

**语言范围补证。** H `docs/i18n-static.md:5,9,27,35`：“默认仍只生成中文、英文”“不自动用英文补齐缺失译文，也不将机器生成的文案标成已审核”。这是语言接入规则，不是词条审批；也不等于设备没有匹配语言时的运行时回退（P-15）。

**待裁决。** 先确认单宠是否属仅导入政策的明确例外，再确认包名、英文显示名、适用入口与保留用户自定义名的边界。首启默认、迁移策略、资源权利及 Golden 许可均须分开，不从本次核验推断。
