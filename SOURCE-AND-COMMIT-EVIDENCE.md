# 来源与提交证据｜PR #5 两项产品契约

ZA-P0-PR5-DIAG-003-CONTRACT-VERIFY-001 · 编码 AI A · 2027-01-02（UTC+8）  
[边界结论](FINAL-BOUNDARY-DECISION.md) · [十问矩阵](CONTRACT-CONFLICT-MATRIX.md) · [Chat 专题](CHAT-AUTO-APPROVE-CONTRACT-VERIFICATION.md) · [Pet 专题](PET-LOCALIZATION-CONTRACT-VERIFICATION.md)

**读法。** 本文保存可核对的版本、原文、反证与历史顺序。B/H 是应用的两个固定快照，T 是诊断工具。下文 `H 路径:行` 等价于对应 40 位提交下的仓库根路径及 1 起行号。用 GitHub `blob/<完整 SHA>/<路径>#L起-L止` 定位。提交标题、父子关系、树与二进制对象本身没有源码行号，给出对象号及相应文字锚点。仓外材料不伪造 Git 归属，用原文件行号、摘要和对应的应用/工具版本绑定。历史实现包括当时的执行记录及提交意图，不冒充产品签批。

## S-01｜核验对象与停线条件

仓库 [giangnam728828-rgb/zichuan-assistant](https://github.com/giangnam728828-rgb/zichuan-assistant) · [PR #5](https://github.com/giangnam728828-rgb/zichuan-assistant/pull/5) · [固定应用比较](https://github.com/giangnam728828-rgb/zichuan-assistant/compare/f567728ac489115953ed7f110d2c3c39caaea68f...e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654)

|别名|完整 commit SHA|核验结果|
|---|---|---|
|T · PR 工具 Head|`797964772d3dd0628dd99c409a7743ccefe50eb3`|`refs/heads/ai/phase0-pr5-complete-ci-gates`，不是应用 H|
|B · 应用 Base|`f567728ac489115953ed7f110d2c3c39caaea68f`|tree `61890f8a25789af7945d33fb63429a642f7f6590`，亦是本次返回的 `base.sha`|
|H · 应用 HEAD|`e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654`|tree `ace490904ce9c9852f8cd7a3c2d4706988436721`；B 到 H 共 28 个提交，0 个合并|
|C · 布局变更|`8b8701e4ab12376c3a960b36a049d651c1e3e2eb`|父 `295ebd86df3135da48170ea9557db113814efb02`，区间第 14 个|
|P · 显示名变更|`bdd8a0e734f18e5e39369d28fc77ab98f2a51945`|父 `258a5c43ec8e657032d08cd8aadb1d155c3001de`，区间第 12 个|
|G · 旧首页两图|`27c9294b2afb42e365a8cb5233da58541e03c2f7`|父 `2d0818f0cac891adf93cdcea2f471e826ac4d124`，区间第 25 个|

- **基线事实，非契约。** 11:12:41 +08 GitHub 只读 `GET /repos/giangnam728828-rgb/zichuan-assistant/pulls/5`：`state=open`、`draft=true`、`merged=false`、`merged_at=null`，`head.sha=T`、`base.sha=B`。另核 `git/ref/heads/ai/phase0-pr5-complete-ci-gates` 指向 T，`git/commits/{B,H}` 的 SHA/tree 与本地固定对象及 [T · tooling/ci/pr5_flutter_base_head_triage.py:31–34](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/797964772d3dd0628dd99c409a7743ccefe50eb3/tooling/ci/pr5_flutter_base_head_triage.py#L31-L34) 的 `PINS` 两对值吻合。不是拿最新分支 tip 替换 H，也不对 PR #4 状态作保证。任一指定对象漂移即停。
- **反向查证，限本次可见范围。** 本次 GitHub GET `pulls/5/reviews`、`pulls/5/comments`、`commits/{C,P,713b03404df97dcf4361b026ddf140386c589417}/comments` 均返回 `[]`；`issues/5/comments` 仅 [机器人留言](https://github.com/giangnam728828-rgb/zichuan-assistant/pull/5#issuecomment-8085958823) “Draft PR not reviewed”。未在这些来源找到两项产品签批，不代表仓外没有决定。PR 描述的 “Not approved for merge” 也不是对某个数值或词条的裁决。

### S-01 补记｜封口复核及停止报告

本地约 11:30 +08 再核时，公共匿名接口对 `/pulls/5` 返回 `403 rate limit exceeded`，该响应不作为状态证据。GitHub 连接器的只读 GET 均返回 200：`issues/5` 给出 `state=open`、`draft=true`、`pull_request.merged_at=null`；按上述 head 筛选的 `pulls` 列表返回 #5、`head.sha=T`、`base.sha=B`，执行分支 ref 仍为 T，B/H 的远端 commit 与 tree 仍分别等于表中值。两次 PR `updated_at` 均为 `2027-01-01T11:38:45Z`。

**另有仓库级变化，已停查。** 首次 `/pulls/5` 的 `head.repo.pushed_at` 为 `2027-01-02T02:41:14Z`，封口 `pulls` 列表中同一仓库字段为 `2027-01-02T03:16:12Z`（UTC+8 为 10:41:14 → 11:16:12）。这是 GitHub API 元数据，非仓库文本行。它不是 PR 的 head SHA，也不标注此次推送对应分支。**指定的四项冻结值未见漂移，但不能宣称整个远端未变。** 按停止规则报告，不再追查其他分支、采纳新版本或追加产品取证。下文只汇编此前完成的固定对象证据。若需再开工，应由主管确认范围及冻结值。

## S-02｜取证范围与证据独立性

- 离线读取固定 Git 对象，不切分支、不补写对象库。B/H 各校验 3,646 个目标文本路径（`.md`、`.arb`、库/测试下选定文本等），其中 H 有 555 份 Markdown，`docs/` 内 346 份 Markdown。检索 14/32、`bottomPad`、`bottomExtent`、`fadeTail`、`_seam`、底部留白、渐隐、深浅色、品牌拼写、内置/导入、B4、`botsPetMascot` 等，精读命中及其引用链，并补看清单与 Android 解包路径。是范围检索，不声称逐字审阅全仓或所有外部资料。H 可达的本地历史为浅克隆，不把浅边界当首次出现。对 Pet 历史缺失的 7 份文本，以固定祖先 SHA 只读获取并核对 `blob <字节数>\0<内容>` 的 Git 对象号，未取新图片。
- [C 提交](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/8b8701e4ab12376c3a960b36a049d651c1e3e2eb) 标题 “retain the 32dp message clearance in the split dock viewport”。共 6 路径：`app/lib/ui/chat/{chat_list,chat_screen}.dart` 与 `app/test/chat/{dock/dock_chat_screen_test,dock/dock_stack_test,jump_hysteresis_test,scroll_settle_test}.dart`。所有 6 项均为父对象 = B、变更后对象 = H。无设计文档变更。**历史实现 + 测试预期**：旧测试已有 `- 32`，但 H 新增的 split 断言与实现同源，不能重复计作独立批准（B Dock:43–47、H Dock:43–49）。
- [P 提交](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/bdd8a0e734f18e5e39369d28fc77ab98f2a51945) 标题 “use one indexed model entry and readable B4 pet status without changing preferences”。共 14 路径：7 份 l10n 源/合并/生成物、2 份宠物 UI、2 份设置 UI/索引、2 份测试、1 份设置设计。14 项变更后对象均与 H 一致；13 项父对象与 B 一致，例外为 `app/lib/ui/settings/index/spots.dart`，未用其证明宠物命名。**历史实现 + 局部正式契约**：B→H 的 `docs/` 唯一变化是 `docs/design/settings-ia.md`。该页 §4.2 新条款、英文键和首页断言一起提交，不是三份独立产品决定。反证见 HP-01 至 HP-06。
- 两条提交标题均未附独立产品批复正文。前置包将两者列为强候选；这不是排他因果实验。反例：旧场景测试先于 C 要求 32、内置单宠先于 P 存在；不能把前者说成 C 才发明，也不能把后者说成 P 才内置。

## S-03｜三项已发生的差异：不是本轮运行

前置 `ZA-P0-PR5-DIAG-003-REGRESSION-ANALYSIS-001-DELIVERY.zip`，73,371 B，SHA-256 `b03d768249f754a09bfbae125f42512fe0174ccffa742b4f11e223e891293014`，其 `SHA256SUMS` 为 `0d4043c798b48bdff894ba1c789d2ac493a29dc317332f09580ddfcb7d5a695d`。成员 7/7 与同级目录一致，内部 6/6 摘要复算一致。既有 [Run 53133190166 / attempt 1](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/53133190166) 用 T 比较 B/H；下表 R 指 `ZA-P0-PR5-DIAG-003-FIX-002/53133190166-1/comparison/per-test-results.csv`，SHA-256 `e664158faf278ccb3a95e13439851ed6e0fcb321dea0812923a605717892f0c2`。三行均已回读，B 首跑和三次 repeat 全 PASS，H 首跑和三次 repeat 全 FAIL。repeat 是多文件命令，不是假设逐例单跑。

|证据 · 测试预期/旧观察|原文定位与最小摘录|Golden 路径（B 与 H 的 Git blob 相同）|反证或限制|
|---|---|---|---|
|C1 深|R:1173 `22.89%, 75352px diff detected`；H `app/test/chat/chat_golden_test.dart:80–85`|`app/test/chat/goldens/auto_approve_dark.png` · `ef21075eb0eda9755234d36d6cb808bc26d4ffb4`|旧 PNG 只代表像素预期，未签批 14|
|C2 浅|R:1174 `22.99%, 75675px diff detected`；同文件:51–52,80–85|`app/test/chat/goldens/auto_approve_light.png` · `937ffbb52c5e0dc445d54764ed05a5a4d4749545`|同夹具，不等于颜色和每个像素相同|
|P1 英|R:8087 `0.15%, 1972px diff detected`；H `app/test/pets/pet_parts_test.dart:269–295`|`app/test/pets/goldens/en_pet_settings_light.png` · `ad5da2606c6e339ba13b15083e6cc774572eeb4c`|选中 `deepy.id`，变化在同屏的内置选项；不是改选或首页|

三图在 H 历史中最后变动分别为 Chat 两图 `53c9f4a236bb09f05e6370614b5a6d5a77f39071`、Pet `39d3645c31358f3e625136d5572a5ad8b939fe82`。前置包 `CHAT-AUTO-APPROVE-GOLDEN-ANALYSIS.md:170–192` 的 390×844 图中 `[165,675)` 消息带两色均上移 18 px，`[721,844)` 不动；`PET-LOCALIZATION-GOLDEN-ANALYSIS.md:9–14,28–32,65–67` 的 780×1688 图仅 `[75,255)×[542,566)` 有差。**引用既有计算**；本轮不渲染、不测像素、不假设整屏平移。`REGRESSION-ROOT-CAUSE-REPORT.md:5,11–13` 的“建议”属于推断，不算正式依据。

## S-04｜前一轮授权与误读校正（只作历史旁证）

1. 旧工作备忘录 `ZA-MASTER-001_工作备忘录.md:3447–3453,3469`（§117 封存本 SHA-256 `aa0d2f6e5ba459f07ecd2497f50f245fe78fb4f2198f856ec20612a3feb45b9d`）转述的 P0-B 是“设置首页”“宠物值给人可读名字或本地化‘不显示’”“不能泄露内部 `zichuan-mascot`”，未给出选择器英文拼写。`ZA-P0-PR5-RECOVERY-003-20261231/continue85/B4-visual-review.md:3–6,15,18,27`（SHA-256 `1e8d04e419a76884629e24594fd48301815c125ab77b4f4a4446ac01ed94a7c7`）审的是 G 父版的中文首页“知川桌宠”，明说 “not an independent supervisor sign-off”。[G 的变更清单](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/27c9294b2afb42e365a8cb5233da58541e03c2f7) 仅 `app/test/settings/goldens/settings_hub_full_{dark,light}.png`。无 P1 授权。
2. 同一备忘录:3459 的早期横向归因被 :3503,3525–3526 纠正。B `app/test/chat/dock/dock_chat_screen_test.dart:109,112` 分别为 `fold.left - todo.right` 对 `accessoryGap`、`_seam` 对 `0`。`ZA-P0-PR5-RECOVERY-003-20261231/continue83/README.md:27,42`（SHA-256 `6fd61019fd633c1716e8f9da34d4857e45ff5bbfd3bef83737af8bd1a699f16a`）记载“垂直 `columnTop - 32 - lastRowBottom` 期望 0±0.5、实际 −18”、仅改生产源码的控制树原六例通过；不是本轮复测。**不改 0 的要求不等于批准覆盖所有 split 场景的 32**。H `app/test/chat/compact_composer_test.dart:138,180,235` 的 `height, greaterThan(32)` 是列表高度，不是尾隙。
3. H [docs/design/polish-guide.md:115–119](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654/docs/design/polish-guide.md#L115-L119) 的“浅色 + 深色 golden”“看图”是一般视觉验收要求，不指定 32 或英文名，更不覆盖本任务的禁止事项。上述阶段记录不能重新激活旧权限。

## Chat 历史

本节的 **14** 是分离布局下的基础留白，**20** 是默认渐隐尾长，**32** 先用于覆盖布局，后来才成为普通 `ChatScreen` 分离布局的下限。**14 有明确的历史设计和实现依据；在所核材料中，未见把 14 或 32 签批为当前分离布局产品定值的记录。** 不能用提交标题、旧测试或金图代替批准。

版本键：B = `f567728ac489115953ed7f110d2c3c39caaea68f`；H = `e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654`。下列行号按标注版本；历史差异的删除行按父提交、新行按子提交。提交说明及文档中的运行结果均为历史记录，不是本次复现。只在可见提交链与固定 SHA 差异内追溯，不把浅仓边界当作起源。

### 先有两种量法，再有布局分离

- **HC-01｜测试预期。** `a94cd56767d3b9ece505c7a17bd802081b6574f4` 的 `app/test/chat/chat_prepend_anchor_test.dart:62–74` 已有 `bottomInset: 6`、`bottom - 14, .5`；该文件与 B、H 同一 blob。它把 `ChatList` 单独放入 `Scaffold`，量回答底边到**列表底**，不是到输入栏列顶。A1 父版 `54efc98a9c66336140f6321e900831ea1797d148` 的 `app/lib/ui/chat/chat_screen.dart:2586–2593,2606–2615` 以 `top + overlap` 排列表，`overlap = 6.0`。故旧布局列表底距 14 与列顶距 8 可以同时成立（几何推断）。
- **HC-02｜历史实现。** `cd41e1b9ea7f22b09c60cc7dcfab761b509a4ed3`（A1）`app/lib/ui/chat/chat_screen.dart:1914–1925,2606–2616` 改为全屏列表，传 `bottomExtent: _veilHeight`；`app/lib/ui/chat/chat_list.dart:260–265,978–990` 新增 `_fadeTail = 32.0`，非空分支才用 `composerHeight + _fadeTail + headroom`；空分支仍为 `widget.bottomInset + AppSpace.sm + headroom`。同次 `app/lib/ui/theme/edge_fade.dart:40–56` 另有 `_bottomTail = 32.0`。两常量当时同值，不是同一参数。
- **HC-03｜测试预期。** `9c4c7bc441416eeae45c810210eef1787ea29306` → `7edd83d93f30cf8b0401d0b8cb13513032922153`（B2），`app/test/chat/dock/dock_chat_screen_test.dart:43–44 → 43–47`、`app/test/chat/scroll_settle_test.dart:40–41 → 40–43` 将 `_columnTop(tester) - 8 - _lastRowBottom(tester)` 中的 8 改成 32，理由明写 `composerHeight + _fadeTail`。这是**追随 A1 的覆盖布局**；两文件在分离提交及 B 仍分别为 B2 的原 blob。B 的后者第 1 行甚至仍写 `stays 8 above`，不能只读注释。
- **HC-04｜历史实现与相反记录。** `08fd3504c3dc1b2173752e01781f2583587aa95c` → `1d8a3f1b7500ff33ded60aa32517bfcada00d1a3`，`app/lib/ui/chat/chat_screen.dart` 删父版第 1970 行 `bottomExtent: _veilHeight`，新版 `1985–1995,2726–2728,2758–2761` 保留 `overlap = 6.0`，改为 `Size(width, math.max(0, top))`；提交正文明确「把消息区裁到输入栏上沿」。该提交仍用 HC-02 的列表公式，实参删除后走空分支。反证：H `docs/v4.5-leftovers.md:15–24,38–46` 仍把「按输入栏实测高度 + 32dp 淡出尾」列在**改造前普通聊天**栏，「固定 14dp」列在**协作**栏；该表不能覆盖此前已删除的实参，也不是分离布局的 32 验收条款。该文 `:243–248` 另记「停靠态布局断言与当前实现不一致」。

### 遮罩、金图与 14 的历史意图

- **HC-05｜历史实现与文档。** B2 后、布局分离前，`16938ba9d0b0356fb385f1c8a69e135503e31802` 提交正文「底尾 32→48」，改 `app/lib/ui/theme/edge_fade.dart`，未改列表公式；分离后 `53c9f4a236bb09f05e6370614b5a6d5a77f39071`（V4.6）正文「EdgeFade 尾长 48 → 20」，该文件 `:49–69,79–83` 与 B/H 同 blob：`defaultBottomTail = 20.0`，高对比限制为 12。B `app/lib/ui/chat/chat_list.dart:928–931` 传 `bottom: const AlwaysStoppedAnimation<double>(0)` **并**传默认尾长，故不是 0，也不是 B `app/lib/ui/chat/chat_screen.dart:1997–2000` 旧注释的「底部 48dp」。B `docs/v4.6-thinking-scroll-composer.md:282–305` 虽写「十几 dp 时是 **100% 不透明**的」，又自限「按覆盖区估算」，不是像素实测，更未指定必须留 32。
- **HC-06｜历史基线，不是数值批准。** C1/C2 在 B/H 的基准图对象见 S-03。分离后，V4.6（HC-05）又修改 `app/test/chat/goldens/` 下 27 张 PNG，提交说明「chat 金图按新输入栏高度重生成」。自该次到 B、H 该目录 tree 均为 `c6707cf9cc29baa58dc078bb017c8f4367f86b8b`。B `app/test/chat/chat_golden_test.dart:4–6,62–86`、`app/test/chat/run_info_golden_test.dart:146–164` 比对的是整屏 `matchesGoldenFile`，不是接缝标尺。反证：H `docs/v4.6-thinking-scroll-composer.md:368–369` 同期仍记 Dock「实得 `-18.0`」，另记滚动动画超差、静止后为 0。不能从同批金图推认断言通过、读出 dp，或把不同场景混成一次测量。
- **HC-07｜历史设计、实现及测试预期。** `9f9b4ab559cf8466c957b4a0c820c268a7b58a4d`（V5.0.1）`app/lib/ui/chat/chat_list.dart:778–784` 仍分两支，分离时 `breathingRoom: widget.bottomInset + AppSpace.sm`；`app/lib/ui/chat/shared/conversation_scroll_engine.dart:153–166` 定义 `gap = 6.0`、`tail = 8.0`、`breathing = gap + tail`。`44fbc2a4e8fa955685552dbf3e30b4ef9b4f0891` 正文和 B `docs/v5.0.1-chat-frame-unification.md:114–142` 均明指三种模式 `14 + headroom`。这不是偶然差值。但前一提交新增的 `app/test/collab/shared_viewport_test.dart:42–45,72,92–93` 量 `ConversationTranscript` 的 `viewport.bottom - last.bottom`，不是普通 `ChatScreen` 的 Dock。
- **HC-08｜相反证据与批准边界。** B 同一 V5.0.1 记录 `docs/v5.0.1-chat-frame-unification.md:21,278,286–291,321–330` 的基线是 `d64fb9530407f51d2643ea7f838751225c053c69`，不是 B；其称 Dock 两版均 `_seam = -18`，归为「测试辅助公式的既有偏差」，并列出 Chat 金图 13、`scroll_settle` 3 项既有失败及「真机验收（10 项）没有做」。H `docs/v5.0.2-collab-experience-polish.md:106` 再记该偏差。`14 − 32 = −18` 与此相符，仅为推断。B `docs/design/page-design.md:143–153` 对矮窗键盘态要求「最近的消息始终在输入条上方」；叠卡「露出 6」是卡片之间，不是末行净距。这些记录既未批准旧测试，也未正式废止它。

### 从基础留白到分离布局下限

- **HC-09｜后续历史实现，限制 HC-07 的适用期。** `244ffd51d40944bf947f9fa9309adb2a790e947f` 正文「按钮高度 + 底距 + 视觉间隔」；`21e4f00d30f736da93c3d0cbfa3261f76c705006` 正文 `max(breathing, visible jump key, pet headroom)`。B `app/lib/ui/chat/chat_screen.dart:2001–2017,2750–2752,2782–2786`、`app/lib/ui/theme/shapes.dart:80–83`、`app/lib/ui/chat/chat_list.dart:889–906`、`app/lib/ui/chat/shared/conversation_scroll_engine.dart:161–168,174–207` 合读：分离基础 `6 + 8 = 14`，实际留白取基础、可见回底键保护区（`18 + 44 + 8 = 70`）、宠物空间三者最大值。故非恒 14，也不再总是相加。H `app/test/collab/shared_viewport_test.dart:41–52,78–106,182–192` 区分上述条件，协作布局比较的已是 `bottomPad()` 而非固定 14。
- **HC-10｜提交原文与实现变化。** 父 `295ebd86df3135da48170ea9557db113814efb02` → `8b8701e4ab12376c3a960b36a049d651c1e3e2eb`，全部提交说明为 `fix(chat): retain the 32dp message clearance in the split dock viewport`，无正文。所改两份实现、四份测试的父版各与 B 同 blob，子版各与 H 同 blob。H `app/lib/ui/chat/chat_screen.dart:2002–2014,2755–2763,2784–2788` 仍分离，显式传 `minBottomClearance: ConversationScrollEngine.fadeTail`；H `app/lib/ui/chat/shared/conversation_scroll_engine.dart:281–282` 为 `32.0`。相对 B `app/lib/ui/chat/chat_list.dart:896–903`，H 同路径 `:102–104,127–135,900–907,932–935` 新增默认 0 的下限，空分支改为 `math.max(widget.minBottomClearance, widget.bottomInset + AppSpace.sm)`，非空分支、回底键和宠物保护仍在，遮罩未改。`retain` 表达作者意图，不能证明父版分离路径已经用 32。
- **HC-11｜同次测试预期，非独立批准。** H `app/test/chat/dock/dock_chat_screen_test.dart:40–56,67–72,118–149`、`app/test/chat/scroll_settle_test.dart:36–55,64–74,146–150` 保留减 32，新增 `bottomExtent, isNull` 和列表底对齐列顶检查；后者相较 B `:65–71,147` 将动画容差从 `<16` 收紧至逐帧 `<0.5`。注释 `32dp fade` 不能反证 HC-05 的 20。H `app/test/chat/dock/dock_stack_test.dart:90–98` 核的是点击命中；`app/test/chat/jump_hysteresis_test.dart:41–45,50–70` 仍用独立 `ChatList`，明确 `hiddenPad = 6.0 + 8`。同次保留 14 与 32 的预期，适用对象不同。

## Pet 历史｜把「内置」「包名」「面向用户的译名」分开

以下先核对时间顺序，再看哪些句子有权规定 P1。日期按 UTC+8。HP-01 至 HP-05 的历史提交均在 B 的可见祖先链中；HP-06 为 B→H，HP-07 是 H 的交叉证据。旧版本只解释意图，不替代 B/H。

**HP-01 · 11 月 24 日｜B4 原条款没有指定宠物拼写。** [d99c7e3feffc3802a65e488db5453a929f4ef564 · docs/design/settings-ia.md:362–367](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/d99c7e3feffc3802a65e488db5453a929f4ef564/docs/design/settings-ia.md#L362-L367)：“首页现在是 5 张 panel”“分组数与配色以 B4 为准”。该路径 blob `d2911d3e12ab0d93ea06900d24f8a1af43a485f1` 与 B 一致。**性质：正式契约（旧版首页范围）。反证：** 后来 P 扩充了首页值规则，不能把 H 的新增语句倒签为最初就有的英文命名。

**HP-02 · 12 月 12 日｜仅导入是有意写入，不是漏看一个旧例子。** 父 `096c37e75a4b1d62ba927e8bc1b8bbe4cffd8982` 的 `docs/design/pets.md:50,55` 尚写“Deepy 小鲸鱼、鲸娘、不显示”“默认值：Deepy 小鲸鱼”。[05b9201943bda2c4284c45e9da6942f9935c2834 · docs/design/pets.md:4,45–55](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/05b9201943bda2c4284c45e9da6942f9935c2834/docs/design/pets.md#L45-L55) 改成“运行时只显示用户导入的宠物包”“没有内置宠物”“无内置宠物（不显示）”。[同提交 ASSETS.md:21–30](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/05b9201943bda2c4284c45e9da6942f9935c2834/ASSETS.md#L21-L30) 新写“桌宠改为只支持用户导入的宠物包”；H `ASSETS.md:23–34` 仍保留于第 32 行。**性质：正式契约（产品规则）+ 历史资产政策。反证：** HP-04 的新角色并非被移除的上游角色；禁复用美术与“一切内置都不允许”须分别判断，不能把新内置读成恢复旧素材的许可。

**HP-03 · 12 月 12–13 日｜用户说明与决策边界。** H `docs/pets/cleanup-followup-2026-12-12.md:5–14` 指明“四份用户指南……及四份内置技能副本”改为无内置；H `docs/guide/{zh,en}/06-pets.md:10–12` 的“当前版本不附带内置宠物”与 “This version ships with no built-in pets” 紧接着才单说不再附带 Deepy/鲸娘；`docs/guide/harmony/{zh,en}/06-pets.md:10` 同向。不能把多份同步副本计成多次独立批准。H `docs/pets/DESKTOP_PET_INTEGRATION_PREP.md:3–7,457–466` 当时把“是否随 APK 内置”“首次启动是否默认有一只宠物”列为两项用户决策。**性质：用户说明 + 历史决策记录。反证：** 后者针对当时的桌宠集成方案，早于单宠交付，不足以断言后续未获批准；更不能推导英文名、目前默认开关或对本轮授权。

**HP-04 · 12 月 20 日｜单宠内置、最初按包名显示。** [713b03404df97dcf4361b026ddf140386c589417](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/713b03404df97dcf4361b026ddf140386c589417) 标题 “ship the 知川桌宠 built-in pack”。同提交 `app/pubspec.yaml:189–190` “内置桌宠「知川桌宠」”与 `assets/pets/zichuan-mascot/`；`app/assets/pets/zichuan-mascot/pack.json:3–4` 是 `id: zichuan-mascot`、`name: 知川桌宠`；`app/lib/pets/pet_prefs.dart:17,20` 登记 `builtInPets` 与 `defaultPetId`。特别是 [app/lib/ui/pets/pet_picker.dart:29–31,277](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/713b03404df97dcf4361b026ddf140386c589417/app/lib/ui/pets/pet_picker.dart#L29-L31) 明写 “A built-in pet shows its pack's own `name` once it loads, like an imported one.”，英文路径 `petNames[id] ?? pack?.name ?? id`，字典只含 `noPetId`。B 同行仍如此。**性质：有意的历史实现。反证：** 该提交未改 Markdown；原包中文名不等于产品批准“英文 UI 必须显示中文”，也没有核准新的英文译名。

**HP-05 · 12 月 22 日｜技术规格更新没有撤销产品规则。** V2 父 `da4b83927e9459f365a582ee74e1517c53d25e83` 的 `docs/design/pets.md:290` 已写“目前仅 V2 知川桌宠使用”。[39d3645c31358f3e625136d5572a5ad8b939fe82 · 同文:289–294](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/39d3645c31358f3e625136d5572a5ad8b939fe82/docs/design/pets.md#L289-L294) 记“V3 知川桌宠使用”“rotationPools”，内容为动画轮替。父版、V3、B、H 的 :4,50,55 仍然写无内置。V3、B、H 的该文件对象同为 `4340e68dcd8b1876f53a8029365d43deec3c66ae`。**性质：技术规格 + 历史实现。反证：** 同一份设计既谈新宠，也未删旧范围；描述某包参数不能独立证明随包分发，更非英文命名表。

**HP-06 · 12 月 31 日｜同一提交新增 B4 值规则和跨页面译名。** [P · docs/design/settings-ia.md:362–371](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/bdd8a0e734f18e5e39369d28fc77ab98f2a51945/docs/design/settings-ia.md#L362-L371) 在“设置首页”下增加“显示「知川桌宠」或导入包名”及“首页以以上 B4 规则为准”。同 P 的 `app/lib/ui/pets/pet_picker.dart:29–36,283,290,326` 解释 “Keep the picker, its semantics and the hub consistent” 和 “Storage keys are not display names.”；`app/lib/l10n/parts/bots_en.arb:327` 选 `Zichuan Mascot`；`app/test/settings/settings_hub_geometry_test.dart:54–78` 断言的宿主是 `PetEntryTile()`。**性质：正式契约（仅首页）+ 有意实现 + 测试预期。反证：** HP-01、02、04；译名是明确写入的，不是失手裸露 ID，但没有从 B4 找到指定这一英文拼写、改全局内置政策或批准 P1 图片的条款。

**HP-07 · 横向核对｜用户界面、清单和应用品牌有三种含义。** H `PRODUCT.md:33–34` 选定 “知川助手 (Zhichuan Assistant)” 并保留 `zichuan-assistant` slug；H `app/lib/l10n/parts/hub_en.arb:147` “About Zhichuan Assistant”，`app/lib/l10n/parts/shell_en.arb:132` “Zhichuan Violet”。H `docs/changelog.md:5,9,20` 的 “Zhichuan duo desktop pet” 指已回退的双子，非新单宠。H `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetPack.kt:414` 读取 `root["name"]`，`app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt:125–127` 锁定 ID 和 `assertEquals("知川桌宠", pack.name)`，并非英文 UI 断言。H `app/lib/ui/pets/pet_stage.dart:1191–1195` → `app/lib/ui/pets/pet_menu.dart:42–48,81–84,99–117` 的“换一只”复用选择器，但菜单预览直接读 `pack.name`。**性质：正式应用品牌 + 实现 + 测试预期 → 推断。反证：** 品牌拼写差异是需确认的理由，不是自动纠正依据；既不能从技术 ID 推出英文，也不能擅自把单宠改成应用名的拼法。入口不全同源，不声称英文全局一致。
