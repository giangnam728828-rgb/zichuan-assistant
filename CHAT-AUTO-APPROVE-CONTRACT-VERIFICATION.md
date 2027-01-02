# Chat 自动允许｜分离视口末行留白契约核证

ZA-P0-PR5-DIAG-003-CONTRACT-VERIFY-001 · C1 深色 / C2 浅色 · 编码 AI A · 2027-01-02（UTC+8）  
[来源与历史](SOURCE-AND-COMMIT-EVIDENCE.md) · [十问矩阵](CONTRACT-CONFLICT-MATRIX.md) · [边界结论](FINAL-BOUNDARY-DECISION.md)

**结论：`CONTRACT_UNSPECIFIED`。** 现有材料不足以确定普通聊天分离视口中，仅活动条及自动允许标记出现、消息可滚动且贴底、回底键隐藏、无宠物占位时，末行应离输入列上沿 14 还是至少 32 dp。**14 有明确的历史设计意图；32 有明确的现行实现和几何测试依据。两者都不能单独证明这个场景已获产品确认。** 见 C-03、C-05、C-08～C-14、C-16～C-21、C-24～C-26。

## 版本、口径与取证边界

- B（Base）=`f567728ac489115953ed7f110d2c3c39caaea68f`；H（HEAD）=`e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654`。
- C（目标提交）=`8b8701e4ab12376c3a960b36a049d651c1e3e2eb`；C 的直接父提交=`295ebd86df3135da48170ea9557db113814efb02`。下文路径均为仓库根相对路径，`#L` 为该版本的 1 起始行号；同一证据项内版本标记沿用至下一标记。提交正文以完整 SHA 定位，无文件行号；相邻文件引文另附行号。C-31 列出本篇引用的仓外前置报告；旧运行的三个原始键及观测见来源索引 S-03。
- **判定对象**是末行布局框底至 **composer 整列**顶的净距，不是到输入框玻璃顶、到屏幕底、到最后一个有色像素的距离，也不是渐隐遮罩长度。测试选择器与实际布局见 C-12、C-14、C-17、C-23。
- **判定方法**：先找能同时指定场景、量测边界和数值的设计或产品决定，再核其版本、替代关系及实施证据。版本执行记录能证明当时意图；提交、源码和测试能证明工程选择；Golden 能证明基准及偏离。只有同一条件下仍有效的相反产品要求才构成产品依据冲突，不能把不同容器、时代或证据层级直接相抵（C-02～C-10、C-16～C-22、C-31）。
- 对固定端点的 Markdown 检索 `32/14 dp`、`留白/呼吸/渐隐/末行/遮挡/接缝`、`bottomPad/bottomExtent/fadeTail`、`ChatList/Dock/活动条/自动允许/深浅色` 等，回读相关设计、版本记录、用户说明，并核 Dart 实现、测试及本地 Git 历史元数据。否定判断限于这些材料，不排除另有未入库的产品决定。没有运行测试、构建或性能实验，没有生成、修改或重新量取图片；前置观测只作交叉核对（C-01、C-31）。

## 一、五问逐项回答

| 问题 | 核证判断 | 反证与界限 |
|---|---|---|
| 1. 32 dp 有正式设计规范或产品要求支持吗？ | 有“可读、不遮挡、运行提示可操作”的目标；未找到把 **split 自动允许末行**明定为 32 dp 的正式条款。32 是旧输入栏高度补偿路径中的尾量，也是 H 为分离布局选取的最小值（C-02～C-06、C-12～C-14、C-26）。 | B 的测试已经写 32，H 更明确要求 split 32；这是强工程证据，不是产品签批。旧文档“实测高度 + 32”与分离视口的坐标原点不同；通用 4 的倍数也不唯一选出 32（C-02、C-05、C-16～C-18）。 |
| 2. 14 dp 只是偶然结果，还是曾经确认的产品契约？ | 不是纯偶然。V5.0.1 把 6+8、普通聊天公式和三模式 14 写成 P0 共用几何，另有提交及测试依据；可确认**历史工程目标**，未见对本场景的产品签批或永久固定值（C-08、C-09、C-11、C-20）。 | 早期“固定 14”在协作列；随后还出现过 0。后来的按钮及宠物策略改变了总留白算法。裸列表仍守 14 不等于有 Dock 的页面也必须 14（C-05、C-07、C-13、C-19～C-22）。 |
| 3. 深、浅色模式是否应保持相同几何？ | **相同输入条件下应沿用同一套几何规则。** 页面骨架、字体与密度、两色夹具、行距和尾隙路径同源；未见允许仅因亮度改末行距离的条款（C-02、C-12～C-14、C-24、C-27～C-29）。 | 同规则不等于两幅图同像素，也不是逐框相等已验。两色分别匹配各自基准；字体、字号、窗口、对比度或状态改变须另论。两色同向移动也不能选定 14 或 32（C-14、C-24、C-27～C-31）。 |
| 4. C 实际修改是否符合相关规范？ | 与分离布局不重复扣输入列、避免末行落入普通底部渐隐、维持同帧跟随和两色共用路径的方向相容；与现有 split 测试数值一致。**不能据此确认 32 符合已批准的数值规范**（C-01、C-03、C-06、C-11～C-18、C-28）。 | C 把旧覆盖式余量用于所有走该普通列表分支的会话，不按条数或自动允许开关分流。对保护项较小的情形改变了 V5.0.1 的基础几何，未在 C 中见相应规范替代决定。不是全部场景都上移 18，也不能保证每一行都完整可读（C-08～C-15、C-24、C-30、C-31）。 |
| 5. 有无其他文档、组件或测试提出相反要求？ | 有明确反向材料：三模式同数、对 −18 的旧定性、隐藏按钮回收空间、裸列表 14、旧视觉基准。反方向又有 B 已存在的 32 与 H 明确的 split 逐帧约束（C-08～C-10、C-13、C-16～C-21、C-31）。 | 旧公式并非原样生效，裸列表、协作、短会话和条内间距不是同一量。无 Todo/Goal 的 echo 仍测 32，不能据“一张卡”推出 14 例外。存在工程分歧，但不足以认定有两项仍有效、同条件且彼此矛盾的产品决定（C-15、C-18～C-23、C-26）。 |

## 二、设计与历史原文

**C-01｜对象归属 · Git 元数据与文件对照。** C 的唯一提交说明为 `fix(chat): retain the 32dp message clearance in the split dock viewport`。C 的直接父提交 → C 的 `diff-tree` 仅列下述六文件；各文件的旧、新 blob 与 B→H 同路径旧、新 blob 分别相同。故这些路径可用 B/H 行号核 C，而不能把整个 B→H 都算给 C：

- `app/lib/ui/chat/chat_list.dart#L896-L903`（B）→ `app/lib/ui/chat/chat_list.dart#L900-L907`（H）；`app/lib/ui/chat/chat_screen.dart#L2001-L2015`（B）→ `app/lib/ui/chat/chat_screen.dart#L2002-L2022`（H）。
- H `app/test/chat/dock/dock_chat_screen_test.dart#L43-L50`、`app/test/chat/dock/dock_stack_test.dart#L90-L99`、`app/test/chat/jump_hysteresis_test.dart#L50-L71`、`app/test/chat/scroll_settle_test.dart#L40-L47`。C 未改设计文档、共享引擎、EdgeFade、自动允许夹具或两张基准图。**限度**：标题的 `retain` 表明作者意图，不说明 split 已有产品授权（C-05、C-08、C-16）。

**C-02｜正式设计入口及通用间距。** H `docs/roadmap.md#L40` 明列“规范见”打磨及页面设计两文；`docs/design/page-design.md#L16-L26`：“同一种骨架的页面，顶部、间距、分组方式必须一致。”`docs/design/page-design.md#L65-L73`：“间距 | 4 的倍数。页面内容左右 16；分组之间 24；分组标题到卡片 8”。**限度**：页面骨架表未单列本末行。32 符合一般节奏但不是唯一倍数；14 不是 4 的整数倍 是真实反向信号，不等于历史组合量无效。H `app/lib/ui/theme/shapes.dart#L77-L88` 又写“4 的倍数为主,2/6 用于紧凑行内”、`sm = 8.0`、`xxxl = 32.0`，没有指定本净距取 `xxxl`（C-08、C-12）。

**C-03｜正式页面设计 · 可见性与卡片数。** H `docs/design/page-design.md#L143-L153`：“键盘弹起（高 < 480）”“最近的消息始终在输入条上方”“两张以上时默认叠起”“运行条右边的「自动允许中 ⓧ」「完全权限」在叠起时也能直接点”“只剩一张时就是普通的一行。”**限度**：第一句限定矮窗键盘；后文规定堆叠、露边、命中和动画，不规定一条或多条时的末行净距。不能把卡片露出的 6 当作正文尾隙，也不能由不折叠推出无输入列（C-18、C-23、C-26）。

**C-04｜宠物设计 · 独立避让对象。** H `docs/design/pets.md#L60-L67`：“当前最上面那条可见胶囊”“聊天列表的底部内边距加上宠物在站位之上的高度”“最后一行字不会被宠物盖住”。**反证**：文字确有“加上”，但有宠物才适用；后续代码改取最大值，未证明该旧文已正式改签。这里的按钮位置、脚线容差也不是无宠物时的 14/32 选择（C-13、C-30）。

**C-05｜版本执行记录 · 旧实测高度路径和协作路径。** B/H `docs/v4.5-leftovers.md#L15-L27` 的“根因”表，普通聊天 `ChatList` 为“按输入栏实测高度 + 32dp 淡出尾”，协作 `CollabTimeline` 才是“固定 14dp”；下一行另列“渐隐”。`docs/v4.5-leftovers.md#L38-L46` 再写共用 `bottomGap = 14`、`EdgeFade`。**反证**：此处描述两套旧容器与统一工作，不是迁移到 split 后给普通聊天签定 32。H `docs/v4.3-collab-rework-notes.md#L50-L57` 对已停在输入栏上沿的协作视口反而写“协作时间线传 0”，对象是 `bottomTail`，不是末行留白（C-14、C-22）。

**C-06｜版本记录 · 渐隐不是末行净距。** H `docs/v4.6-thinking-scroll-composer.md#L282-L305`：“渐隐保留，但不提前发灰”，表列 `EdgeFade.defaultBottomTail` 从 48 到 20、协作底部软边 8 到 6、协作顶部 24 到 14；又明说“按覆盖区估算”“不是「按像素实测」”。**限度**：“100% 不透明”是该文陈述的视觉目标，不能据此反算唯一间距；该处的 14 甚至是顶部渐隐，并非普通聊天末行（C-08、C-14）。

**C-07｜历史过渡 · 不把所有模式混成一条时间线。** H `docs/v5.0-parliament-team-rework.md#L40-L56` 在“协作消息”中写 `const bottomPad = 0.0;`、`const anchor = 1.0;`，`docs/v5.0-parliament-team-rework.md#L61-L71` 明写 `Expanded(ClipRect(body))` 与输入栏分区。**反证**：这既不是普通聊天的零距要求，也不是仍可覆盖下一版的规则；C-08 明示删除该固定值。

**C-08｜14 的最强历史依据 · P0 共用几何。** B/H `docs/v5.0.1-chat-frame-unification.md#L114-L142`：“三种模式共用一套聊天视口几何”，`static const breathing = gap + tail;`（上两行 6、8），普通聊天 `bottomPad = bottomInset + AppSpace.sm + headroom`，“三种模式的 `bottomPad` 都是 `14 + headroom`”，并记 `viewport.bottom - last.bottom ≈ 14`。该文 B/H blob 同为 `1f93a50da5c53045ea393a270883f30598cacaaa`。提交 `9f9b4ab559cf8466c957b4a0c820c268a7b58a4d` 正文也明确 `breathing = gap 6 + tail 8`、“底边距消息区底 = 14”。**限度**：文中真实布局例指协作测试，非 C1/C2；其“相加”已不同于 B/H 算法。不能把版本执行记录当成未变的产品核准书，也不能称 14 只是一次碰巧相加（C-11、C-13、C-20）。

**C-09｜−18 的历史反解释。** B/H `docs/v5.0.1-chat-frame-unification.md#L278-L291` 对 Dock 写“`_seam = -18`，是 `ChatList` 不再吃 `bottomExtent` 之后测试辅助公式的既有偏差”；`docs/v5.0.2-collab-experience-polish.md#L103-L107` 仍称“`_seam = -18` 既有偏差”。H `docs/v4.6-thinking-scroll-composer.md#L364-L370` 曾分开记录 Dock `-18.0` 和沉降“静止后接缝为 0”。**反证**：旧报告对测试偏差的解释不是废止测试的指令，更不能跨版本把静止与动画混作一次观测。B 的算式和 H 新增前提见 C-16～C-18。

**C-10｜后续冻结条款的时效。** H `docs/v5.0.4-interaction-visual-polish.md#L37-L41`：“P0 · 对话底部区域冻结”“没有改几何”“`DockStack`、`EdgeFade` 全部原样”“本轮未改这一区域”。**限度**：能反驳该轮已重定底部数字；不能推出永远不得变更，也不是对后续 C 的批准。另见 H `docs/v5.1-execution.md#L139-L144` 的 `padding.bottom + 32` 明属“任务工作台”，不是此聊天页。

## 三、变更到底约束了哪条边

**C-11｜B 的实际分离布局。** B `app/lib/ui/chat/chat_screen.dart#L2001-L2016`：“列表已在输入栏上方结束”，只传 `bottomInset: _ChatLayout.overlap`，没有传 `bottomExtent`；`app/lib/ui/chat/chat_screen.dart#L2750-L2752`：“一点点空隙，最后一行不贴着玻璃边”，`overlap = 6.0`；`app/lib/ui/chat/chat_screen.dart#L2768-L2786` 先排输入列，正文只拿 `math.max(0, top)`。B `app/lib/ui/chat/chat_list.dart#L889-L907` 仅在 `bottomExtent != null` 时用 `composerHeight + ConversationScrollEngine.fadeTail`，否则 `widget.bottomInset + AppSpace.sm`。所以 **B 基础量**是 6+8=14（C-02、C-13）。**反证**：B 同段仍有“列表铺满整屏”的旧注释，不可越过实际装配和约束去解释 B 为覆盖式。

**C-12｜C/H 的作用域与最小值。** H `app/lib/ui/chat/chat_screen.dart#L1909-L1919` 和 `app/lib/ui/chat/chat_screen.dart#L1985-L2025` 区分协作、空白、普通列表，后者写 `same final-row clearance as the overlaid list`、`without adding the composer height a second time`，传 `minBottomClearance: ConversationScrollEngine.fadeTail`。`app/lib/ui/chat/chat_screen.dart#L2755-L2763`、`app/lib/ui/chat/chat_screen.dart#L2771-L2788` 中 `overlap = 6.0`，正文仍止于列顶。H `app/lib/ui/chat/chat_list.dart#L100-L135` 默认 `this.minBottomClearance = 0` 且 `not an inset for the jump button`；`app/lib/ui/chat/chat_list.dart#L887-L923` 的分离分支变为 `math.max(widget.minBottomClearance, widget.bottomInset + AppSpace.sm)`；`app/lib/ui/chat/chat_list.dart#L943-L947`、`app/lib/ui/chat/chat_list.dart#L993` 仍分别放按钮和同一个 `bottomPad` 尾部占位。**限度**：传的是下限，不是另加 32；不按审批、深浅、Todo/Goal 数量分支，亦未改所有 ChatList 的默认值。覆盖分支是可选 API，不是本夹具正在走的路径（C-19、C-22、C-24）。

**C-13｜共享算法演进 · 14 不再代表总留白。** H `app/lib/ui/chat/shared/conversation_scroll_engine.dart#L148-L186` 仍写“三种模式共用”“同一套数字”，`gap = 6.0`、`tail = 8.0`、`jumpSize = 44.0`；`app/lib/ui/chat/shared/conversation_scroll_engine.dart#L187-L218` 实际为 `jumpVisible ? jumpBottom + jumpSize + tail : 0.0`、`math.max(math.max(base, jump), headroom)`，`anchorFor` 对比例限界；`app/lib/ui/chat/shared/conversation_scroll_engine.dart#L281-L282` 另有 `fadeTail = 32.0`。提交正文可复核变更次序：

- `244ffd51d40944bf947f9fa9309adb2a790e947f`：“底部留白统一走 bottomPadFor：按钮高度 + 底距 + 视觉间隔”。
- `21e4f00d30f736da93c3d0cbfa3261f76c705006`：`bottomPad is max(breathing, visible jump key, pet headroom)`；`6e7c3b255a39af150367766c7679838659ea8e57`：`a hidden key releases space with or without a pet`。

据 C-11～C-13，令 `M=max(按钮保护量, 宠物抬头空间)`。同输入下 B 为 `max(14,M)`，H 为 `max(32,M)`。按钮距底 6+12=18，可见时保护量 18+44+8=70，隐藏为 0。于是 `M≤14` 才增加 18；`14<M<32` 增加 `32−M`；`M≥32` 不变。视口高 V 足够、内容溢出且贴底、列顶不变时，锚点 `V×clamp((V−bottomPad)/V,0,1)` 才相应上移。**反证**：共享的是算法，不保证调用方 `base`、`jumpVisible` 或最终数值相同（C-15、C-19～C-21、C-30）。

**C-14｜渐隐输入与末行几何分流。** B `app/lib/ui/chat/chat_list.dart#L921-L931`、H `app/lib/ui/chat/chat_list.dart#L925-L935` 都传 `bottom: const AlwaysStoppedAnimation<double>(0)` 和 `bottomTail: EdgeFade.defaultBottomTail`；H `app/lib/ui/chat/shared/conversation_scroll_engine.dart#L900-L909` 把这两项送入 `EdgeFade`，另把 `anchor` 送入 `CustomScrollView`。H `app/lib/ui/theme/edge_fade.dart#L49-L94` 写 `defaultBottomTail = 20.0`、`highContrastFade = 12.0`，普通长度是 `composerHeight + bottomTail`，高对比度取较小值，轻量路径改用盖色。**反证**：同文件注释建议停在列顶时传 0 尾长；H `app/lib/ui/chat/chat_screen.dart#L1998-L2001`、`app/lib/ui/chat/chat_screen.dart#L2746-L2748` 仍称“底部 48dp”“铺满整屏”，测试又称 `32dp fade`。三者均不能替代实际传值。一般高度下，14 的行框边界进入名义 20 软边 6 dp，32 则离软边起点尚有 12 dp；并非实测字形透明度，也不是“遮罩从 14 变为 32”。矮窗重叠还另分配渐变范围（H `app/lib/ui/theme/edge_fade.dart#L115-L118`；C-06、C-17）。

**C-15｜非贴底、短会话与前插的界限。** H `app/lib/ui/chat/chat_list.dart#L356-L369` 用 `_anchorPixels - rows - history - widget.topInset - AppSpace.sm` 算头界；`app/lib/ui/chat/shared/conversation_scroll_engine.dart#L86-L110` 先校正前插、再调整短内容边界，`app/lib/ui/chat/shared/conversation_scroll_engine.dart#L682-L703` 首次几何只记录，之后贴底 `follow()`、非贴底 `correctBy(shift)`。H `app/test/chat/chat_top_boundary_test.dart#L27-L40`、`app/test/chat/chat_top_boundary_test.dart#L62-L82` 要求短内容顶部对齐且无滚动区间。**限度**：该例是裸列表；H `app/lib/ui/chat/chat_list.dart#L780-L794` 分离时还只以 `widget.bottomInset` 筛选历史前插锚行，那是可见候选筛选，不是贴底公式。不能据 C 推出所有状态恒为 32 或证明可滚回、恢复位置已实测。

## 四、测试和其他组件：哪些能直接反驳

**C-16｜B 已断言 32，但解释依据是旧模型。** B `app/test/chat/dock/dock_chat_screen_test.dart#L40-L54` 明写 `composerHeight + _fadeTail`，算 `_columnTop(tester) - 32 - _lastRowBottom(tester)`；`app/test/chat/dock/dock_chat_screen_test.dart#L64-L70` 每帧 `epsilon: 0.5`。B `app/test/chat/scroll_settle_test.dart#L1-L4` 却称 `stays 8 above`，`app/test/chat/scroll_settle_test.dart#L36-L43` 真正算式仍减 32，`app/test/chat/scroll_settle_test.dart#L60-L75`、`app/test/chat/scroll_settle_test.dart#L143-L147` 动画部分用 `<16`，前者还跳过首帧，稳定后 `<2`。**限度**：B 已有可执行的 32，不能说 C 为迁就自己才创造该数字；但说明与实际 split 不合，`14−32=−18` 兼容“错用了旧量尺”的解释，不能只凭负数断定产品缺陷（C-09、C-11）。

**C-17｜H 明确锁 split，测的是行框。** H `app/test/chat/dock/dock_chat_screen_test.dart#L25-L56`：取 `ChatList` 下 `KeyedSubtree` 且 `ValueKey<String>` 的已挂载有尺寸框之最大 `r.bottom`；列顶是 Composer 祖先 `SafeArea` 的 `top`。先断 `bottomExtent, isNull` 和列表底 `closeTo(_columnTop(tester), 0.5)`，再返回 `_columnTop(tester) - 32 - _lastRowBottom(tester)`。H `app/lib/ui/chat/chat_list.dart#L1036-L1053` 的行包装确有 `ValueKey<String>(row.key)`。H `app/test/chat/dock/dock_chat_screen_test.dart#L67-L73`、`#L115-L149`、`#L152-L188`、`#L191-L216` 覆盖可滚动、旋转、折叠展开及条升降。**限度**：该量尺在这些例里要求约等于 32，不仅是不小于 32；选择器不是字形或遮罩采样。起始物理尺寸 780×1200，不是 C1/C2 的 780×1688，且不直接构造自动允许样本（C-14、C-24）。

**C-18｜无 Todo/Goal 也有 32 的反例。** H `app/test/chat/scroll_settle_test.dart#L36-L58` 也先验证 split，使用同一 32 算式和 780×1200；`app/test/chat/scroll_settle_test.dart#L62-L79` 从首帧起 `lessThan(0.5)`，稳定 `<2` 并检查移动方向。`app/test/chat/scroll_settle_test.dart#L97-L131` 的 echo 先发 `pending`、再发 `running: true`，两次 `ChatState` 均未传 todos/goal，均 `_settle`；`app/test/chat/scroll_settle_test.dart#L134-L164` 引用展开/收回也逐帧守同量。**限度**：这直接反驳“只有多张卡才有 32 的测试要求”，但 echo 不是 `autoApproveState()`，不能补成对 C1/C2 的正式批准（C-24～C-26）。

**C-19｜同一 C 明确保留另一种 14。** H `app/test/chat/jump_hysteresis_test.dart#L41-L71` 直接 `Scaffold(body: ChatList(... bottomInset: 6))`，由 `p.viewportDimension * (1 - view.anchor)` 反算，断言 `hiddenPad = 6.0 + 8`、`shownPad = 18.0 + 44 + 8`，还检查重新贴底和偏移修正。**反证**：这里没有经 ChatScreen 传下限，证明 14 与 32 在 H 可以有意并存，不能替有输入列的自动允许页裁决（C-12）。

**C-20｜协作测试保留“同数”措辞，断言对象已变。** H `app/test/collab/shared_viewport_test.dart#L39-L53`：“以后谁改了单边，这里先红”，实际断 `ConversationViewportMetrics.breathing, 6 + AppSpace.sm`；`app/test/collab/shared_viewport_test.dart#L78-L125` 在显式 `base: 14` 下分别断隐藏 14、可见 70、宠物取大；`app/test/collab/shared_viewport_test.dart#L152-L192` 写“必须与普通聊天同一个数”，但实际比较的是 `ConversationTranscript` 的矩形差和 `ConversationViewportMetrics.bottomPad()`。**限度**：没有在同一测试装配 ChatScreen 比较两者。措辞与 C-08 对当前分流构成实质反向证据，不是一个能捕获所有调用方差异的断言（C-21）。

**C-21｜协作正文调用方。** H `app/lib/ui/chat/shared/conversation_transcript.dart#L284-L328` 写“底部留白**不再**叠加输入栏高度”，调用 `ConversationViewportMetrics.bottomPad(headroom: headroom)`，绘制侧另传 `showJump: widget.showJump`。按 C-13 中 `bottomPad()` 转发、`jumpVisible = true` 默认值，无宠物时保护结果为 70，不是今天协作实测仍固定 14；也未传 H 普通聊天的最小 32。**限度**：这里说的是参数推导，不推断按钮当帧真的显示，也不把协作正文当作 C1/C2。

**C-22｜兼容列表及其他入口。** H `app/lib/ui/chat/shared/conversation_timeline.dart#L145-L155`、`app/lib/ui/chat/shared/conversation_timeline.dart#L217-L228`、`app/lib/ui/chat/shared/conversation_timeline.dart#L242-L252`：正序行 `bottomGap = ConversationViewportMetrics.breathing`，末尾另有该高度占位；`defaultRowBottomFade = 6.0`。H `app/test/chat/conversation_timeline_test.dart#L57-L68` 标题仍称 8，但断 `fade.bottomTail, 0` 并读上述常量；`app/test/chat/conversation_timeline_test.dart#L103-L132` 的 slivers 则断 `EdgeFade.defaultBottomTail`。H `app/lib/ui/bots/bot_details_page.dart#L441-L449` 另直接装 `ChatList`，传 `bottomInset: padding.bottom + 16`。**限度**：正序行还可能自带 gap；Bot 入口没传 32。均非普通 ChatScreen 的反向段贴底实测，不能推出全局统一固定值（C-12、C-14）。

**C-23｜卡片之间的 6 与正文到列顶不是同一距离。** H `app/lib/ui/chat/dock/dock_pill.dart#L23-L46`：“上下相邻两根条之间”，`gap = 6.0`；`app/test/chat/dock/dock_geometry_test.dart#L73-L87` 测 `goal.top - todo.bottom`、`strip.top - goal.bottom`、`composer.top - strip.bottom`。`app/test/chat/dock/dock_stack_test.dart#L243-L255`：“one bar is never a deck”，单条可点击、无折叠键。**限度**：只约束列内布局；不能取代 C-17 的列外量尺。H `app/lib/ui/chat/widgets/tool_row.dart#L34-L41` 的“32dp 单行”也只是工具行自身高度。

## 五、自动允许夹具与深浅色同构证据

**C-24｜两色同夹具、分开比较。** H `app/test/chat/chat_golden_test.dart#L20-L30` 固定时钟，`app/test/chat/chat_golden_test.dart#L51-L52` 遍历 `Brightness.values`，`app/test/chat/chat_golden_test.dart#L80-L86` 两色同用 `autoApproveState()`、`pumpFrames(tester, 10)`，各比 `goldens/auto_approve_$suffix.png`。H `app/test/chat/support/harness.dart#L32-L65`：`Size(780, 1688)`、DPR 2、上下物理安全区 48/32、`Locale('zh', 'CN')` 和相同字体回退，明暗由 `themeMode` 选取。**限度**：逻辑 390×844、上/下 24/16；这一用例没有测末行矩形、可滚范围、跳转键或跨主题几何相等（C-17、C-29～C-31）。

**C-25｜活动条场景，而不是待人审批卡。** H `app/test/chat/support/sample_chat.dart#L135-L150`、`app/test/chat/support/sample_chat.dart#L178-L190`：尾工具 `ToolStatus.awaitingApproval`，保留 `approvals: base.approvals`，同时 `running: true`、`autoApprove: true`、`autoAnswered: {approval.eventId}`。H `app/lib/state/chat_state.dart#L270-L300` 的 `this.todos`、`this.goal` 未传；`app/lib/ui/chat/dock/todo_bar.dart#L25-L27`、`app/lib/state/goal_dock_state.dart#L173-L182`、`app/lib/state/goal_dock_state.dart#L189-L207`、`app/lib/ui/chat/dock/chat_dock.dart#L42-L70` 对应无投影时空槽。H `app/lib/ui/chat/run_info.dart#L399-L403` 排除 `autoAnswered`，`app/lib/ui/chat/run_info.dart#L432-L450` 仍可投影 `ActivityKind.tool`；`app/lib/ui/chat/chat_list.dart#L1525-L1539` 下发已答集合，`app/lib/ui/chat/widgets/tool_row.dart#L129-L141`、`app/lib/ui/chat/widgets/tool_row.dart#L355-L360` 有 `pending = auto ? null : request` 与 `autoAllowing => 'spinner'`。**限度**：仅描述该样本的状态与呈现路径；“仅活动条”指三个 Dock 卡槽，不是整列无输入框、无附件位置，亦非运行时逐帧量高（C-26）。

**C-26｜自动允许的直接产品语义及几何守卫。** H `docs/guide/zh/01-chat.md#L77-L79`：“输入框上方会出现**自动允许中**，点它即可关闭”；`docs/changelog.md#L414`：“自动允许、插件胶囊不再各占一行”；B `docs/design/settings-ia.md#L790-L794` / H `docs/design/settings-ia.md#L794-L798`：“回复生成中挪到活动条右边，和活动条同一行、同高”。H `app/lib/ui/chat/chat_screen.dart#L1871-L1883`、`app/lib/ui/chat/chat_screen.dart#L2275-L2302`、`app/lib/ui/chat/chat_screen.dart#L2464-L2478` 在运行且非矮窗打字时走 `_stripRisk`、`StripRiskChip.autoApprove`；`app/lib/ui/chat/widgets/permission_pill.dart#L96-L119`、`app/lib/ui/chat/widgets/permission_pill.dart#L143-L151` 指定同排、36 高、文字显示 3 秒。H `app/test/chat/chat_screen_test.dart#L399-L432` 直接断 `chip.top, strip.top`、`chip.height, strip.height`、右缘、读屏与关闭；`app/test/chat/chat_screen_test.dart#L577-L600` 对近同审批样本断不再出卡、不再等人。**限度**：这些是强于纯截图的自动允许专门要求，却均未指定列外净距；不能由“同高”推导 14 或 32（C-03、C-23）。

**C-27｜配色设计与审查规则。** H `docs/design/polish-guide.md#L7-L16`：“量出来，别目测”“关键布局写几何测试”；`docs/design/polish-guide.md#L18-L20`：“一套配色 = 强调色的浅深两套色阶 + 中性色往哪个色调上染 + 左下角光晕的邻近色”；`docs/design/polish-guide.md#L115-L119` 要求“浅色 + 深色 golden”并看图。H `docs/guide/zh/09-appearance.md#L10-L15`、`docs/guide/zh/09-appearance.md#L17-L22` 分列明暗、配色与对话字号，壁纸提亮和压暗可分开记。**限度**：这是配色分工与双模式审查规范，不是“深浅每个矩形必须逐像素相等”的原文；其中一般流程也不是本轮改图授权。

**C-28｜同构的实现链。** H `app/lib/ui/theme/app_theme.dart#L34-L65` 两模式默认 `AppAccent.chuanqing`，分别传 light/dark 色系、语义色及表面进入同一 `_build`；`app/lib/ui/theme/app_theme.dart#L118-L145` 取 `AppType.tracked(AppType.textTheme)`，`apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface)`、`visualDensity: VisualDensity.standard`。H `app/lib/ui/theme/typography.dart#L127-L134` 聊天正文按 `scale`、`height` 取值，`app/lib/ui/chat/chat_screen.dart#L2816-L2842` 调 `chatTextScale` 和系统 `textScaler`；`app/test/support/test_fonts.dart#L65-L75` 补字体族。结合 C-12～C-14，**未见 brightness 参与本下限、锚点或列顶运算**。**反证**：主题确实分两套表面和颜色；高对比度不是深色的同义词，平台字体也未被此链证明跨设备等宽。

**C-29｜邻近组件也做双模式覆盖。** H `app/test/chat/dock/dock_golden_test.dart#L102-L131` 两色跑同一 `DockHarness` 的 stack、folded、spread；`app/test/chat/activity_strip_golden_test.dart#L304-L313` 两色跑相同 `states`。**限度**：这些都是分图比对，并非自动允许两色间用同一坐标断言；C-17、C-18 的 `_open` 未传 brightness，C-24 的 `testApp` 默认是浅色，不能把它们算成深浅两套 32 的实测。

**C-30｜18 的条件有静态旁证而非同帧日志。** H `app/test/flutter_test_config.dart#L11-L14`、`app/test/support/bundle_widgets.dart#L9-L12`、`app/test/support/bundle.dart#L18-L24` 均通向 `applyTestDefaults()`；`app/test/support/test_defaults.dart#L16-L22` 设 `PetSheets.enabled = false`；`app/lib/pets/pet_signals.dart#L256-L265` 初值 `double build() => 0`，`app/lib/ui/pets/pet_stage.dart#L532-L543` 写 `shown && pack != null ? … : 0`。H `app/lib/ui/chat/shared/conversation_scroll_engine.dart#L248-L249`、`app/lib/ui/chat/shared/conversation_scroll_engine.dart#L301-L302` 初始贴底、`jumpVisible = ValueNotifier<bool>(false)`。**限度**：与 C-24 无上翻操作、C-31 位移吻合，不把初值当第十帧读数。

**C-31｜既有工件结论，非本轮重测。** B/H `app/test/chat/chat_golden_test.dart#L80-L86` 对应的两端 `ls-tree` 对象各自不变：`app/test/chat/goldens/auto_approve_dark.png` 为 `ef21075eb0eda9755234d36d6cb808bc26d4ffb4`，`app/test/chat/goldens/auto_approve_light.png` 为 `937ffbb52c5e0dc445d54764ed05a5a4d4749545`（Git blob，不是 CI 实际输出的 SHA-256）。同级前置 `ZA-P0-PR5-DIAG-003-REGRESSION-ANALYSIS-001/CHAT-AUTO-APPROVE-GOLDEN-ANALYSIS.md#L14-L19` 记录 B 两色通过、H 两色首跑及重复失败；该报告 `#L68-L75` 记 Dock/沉降反向改善，`#L170-L194` 记 390×844 输出中消息主体 `[165,675)` 两色最优上移 18 px、`[721,844)` 底带不变，另有局部残差。**限度**：仅转引既有像素与运行数据，非整图刚性平移、非可滚回证明；同一前置报告 `#L114-L122` 所述保留方向是建议，不作产品契约。

## 六、未闭合的产品问题

仍缺能明确回答这一句的有效产品依据：**普通聊天的分离视口已在输入列上沿结束时，运行中只有活动条及自动允许标记，长内容贴底、无按钮及宠物占位，末行布局框应沿用 6+8 的基础呼吸位，还是继承旧覆盖式的 32 下限；是否存在按卡片数或模式区分的明文例外？** 现有证据可核实同排和可关闭、解释几何变化、识别反向测试，但不能代替这项决定（C-03、C-08～C-14、C-16～C-21、C-24～C-31）。两项视觉失败保留原证据属性；本核证不判新布局正确，不据失败要求回滚，也不授权刷新基准。
