# E3 Dart Stage4 架构决策与全周期实施方案 Rev.4.2

**日期：** 2026-12-15
**性质：** 定向架构修订（只读）；未修改任何生产代码、测试、Native 文件、协议文件、主文档或 CI，未创建/修改提交，未推送/合并/发布，未启动 Phase 0/1 或 S3
**仓库：** `/workspace/repo`
**分支：** `feat/pet-integration-prep`
**审计 HEAD：** `cea558f3d535c6cc0acec1d42f69675fd4e1ee2e`
**远端：** `origin/feat/pet-integration-prep` = `cd9ef203a178c006cc707e3c32551c0d331d6726`
**关系：** 本地 ahead 10 / behind 0；工作区 clean；冻结清单 diff 空
**基准文档：** `E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV4_1.md`（1591 行，SHA-256 `57c0c1f4402e403772e7bb15c23b38bc3ac5ca741d5e94d68f302913cc9859fc`）
**目标文档：** `E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV4_2.md`
**默认审批状态：** **未批准**。本报告等待下一轮架构复核签署；获批前不启动 S3、不改 Native、不开始生产实现、不解冻 U1/U2/U3。

**结论摘要：** 保留 Rev.4 已通过逻辑复核的核心架构（Native 执行、Dart 授权、`requestClip → grant → tokenized playback`、失败回退 tokenless、独立 `OverlayClipRuntime` 不接入 PetStage、`RunInstanceKey + RunGenerationAuthority`、Native 活动时钟驱动 Dart 活动预算、无第二 Channel/TIMEOUT 事件/`reactionToken`/`presentationRevision`、S1–S14 顺序）。针对 Rev.4 复核发现的 **P0-A 并发 `requestClip` 竞态、P0-B Riverpod 重算与 Runtime 所有权、P0-C Companion 接管状态一致性、P0-D `settle(started)` 后无法确认 Native 启动、P0-E 双消息丢失生命周期跟踪、P1-A 非法请求与 fallback 旧状态一致性**，以及 status 协议专项 12 项逐一给出源码核实、明确裁决与测试：Dart 请求操作改用 `requestSerial` + 每个 `await` 后二次校验 + early-settle；Authority/Runtime 改为**零动态 watch**的 root Provider，动态业务观察移到独立 binding Provider（`ref.listen` / `ref.read`）；Companion 接管采用 **方案 A（立即静默终止 tokenized clip）**并将 `companionRendering` 提升为常驻必填 status 字段；`settle(started)` 后引入携带 `baselineStatusVersion` 的**启动确认状态机**（1s 查询、最长 3s fail-closed）；Provisional TTL 到期进入**有限期 Reconciliation**（2s、500ms 查询、可确认转正/确认消失/超时退出）；**任何 malformed `requestClip` 先清旧状态再抛错**，与 Native tokenless fallback 替换旧 clip 的实际行为一致。测试矩阵扩展为 **T01–T56**（新增 T49–T56），风险表更新 R53/R60 并新增 R61–R68，门禁 G0–G8 同步修订。**Rev.4 中关于 Companion 暂停、非法请求保留旧 active、运行时 `watch` Authority、Active 启动确认无期限、R60 低风险等表述已被本版取代。**

---

## 0. Rev.4 → Rev.4.1 修订对照与 P0/P1 关闭状态

### 0.1 Rev.4 → Rev.4.1 差异表

| 问题/主题 | Rev.4 状态（缺口） | Rev.4.1 修订位置与结论 |
|---|---|---|
| **P0-A** Dart 并发 `requestClip` 竞态 | handler `await ensureStatus(80ms)` 期间可被新请求交错；`lastSeenRequestId` 只保护 ID 不保护旧协程；旧请求恢复后可能创建 Provisional/覆盖新状态 | §4.6 比较；§6.4 四种时序；§7.2/§7.12 引入 `requestSerial`（操作代数）+ `_RequestOp`：**每个 `await` 后重新验证 `serial`/disposed**；新请求入口同步递增 serial 并清旧；旧请求恢复只能返回 `{accept:false}`；early settle fallback 记录；dispose 同步失效；T49 覆盖；S5 |
| **P0-B** Riverpod 重算与 Runtime/Authority 所有权 | Rev.4 只写“root non-autoDispose”，S3/S5 写“Authority 供 Runtime watch / runtime 只读 watch 业务 Provider”；Riverpod **非 autoDispose 仍会随 `ref.watch` 依赖变化而重算重建**，会丢状态/重复订阅 | §2.7 源码证据；§4.7 比较；§7.1/§8.4 裁决：`runGenerationAuthorityProvider` 与 `overlayClipRuntimeProvider` **零动态 `watch`**（仅 `ref.read` 取 channel/authority/pack 读取器），动态观察移至独立 `overlayClipBindingProvider`（`ref.listen<PetState/PetSignals/currentPetPackProvider>` + 初始 `ref.read` 同步）；补完整场景表；T54 覆盖；S3/S5 |
| **P0-C** Companion 接管与退出 | Rev.4 §8.3 写“token 可能保留”、§7.8 写“companionRendering=true 清 Active”，两处矛盾；`startCompanion()` 实际仅 `stopLoop()`，未清 reaction；`status()` 的 `companionRendering` 仅在 endpoint 配置时条件输出 | §2.7/§4.8 基于真实 `startCompanion/stopCompanion/retarget/FrameClock.setState` 比较两方案；**采用方案 A：Companion 接管即静默终止 tokenized clip**（`broker.reset` + `player.endReaction()` 丢弃 + `clips.reset()` + `publishStatus`）；`companionRendering` 提升为**第五个常驻必填 status 字段**（bool，默认 false，参与 statusVersion，查询/事件同源，缺失→`hasClipStatusFields=false`）；Companion 退出不恢复旧 clip；T51；S7/S8 |
| **P0-D** `settle(started)` 后无法确认 Native 启动 | Active 仅 `seenNativeActive=false` 等 status；若 status 事件丢失且后续查询返回更新版本 token 不匹配，旧规则“启动前忽略 token 差异”导致 Active 无限停留（clock=false、不耗预算、查询成功不触发 unhealthy） | §4.9；§7.11 启动确认状态机：Active 携带 `startConfirmed`、`startBaselineVersion`、启动截止；status 新版本匹配→确认；新版本不匹配→标记 suspect 并立即显式查询，查询仍不匹配→清 Active；1s 首次查询、500ms 重试、**最长 3s fail-closed 清除**；T50；S5/S9 |
| **P0-E** R60 双消息丢失 | Provisional TTL 600ms 到期即丢弃；若 Native 已播放但 settle+status 均丢失，Dart 无任何跟踪；R60 误标“低风险” | §4.10；§7.9/§8.2 引入 **Reconciliation** 状态（不计作 Active，不耗预算、不阻塞新请求）：TTL 到期进入，2s 窗口、500ms 显式 `status()` 查询；status 新版本 token 匹配→转正 Active（剩余预算从确认时起算），token 不匹配→退出，`onClipDone` 匹配→清理，超时→退出；解释无幽灵/有界；R60 重评 **中**（设计已缓解，保留残留）；T56；S9 |
| **P1-A** 非法 `requestClip` 与 Native fallback 旧状态 | Rev.4 P03–P06/P09 同时写“Dart 旧 active 不变”与“Native fallback tokenless”，但 `player.react(tokenless)` 实际覆盖旧 tokenized reaction，导致 Dart 旧 active 成为幽灵 | §7.2/§7.3/§7.7：**结构非法请求先同步清除旧操作/Provisional/Active/Reconciliation 与 timers，再抛 `invalid_clip_request`**（不更新 lastSeen）；Native 对 error/notImpl/null/非Map/错Map/异常统一 `finishFallback`，tokenless 覆盖旧 reaction（无 cancelled）；旧 `requestId<=lastSeen` 才不改状态；P01–P20 重写为“Dart 状态+Native 状态”双列并新增 P21–P28；T53；S5/S6 |
| **status 协议专项** | 同版本异内容未定义；`windowAttached=false` 旧版快照可能绕过版本排序；`clipClockRunning` 未显式含 `windowAttached`；溢出/requestId 上限未定义；Dart/Kotlin 数值边界无证据；pack/reload 与 duration 竞争未收口；Broker 状态与 Playing 混用；timer 回调身份未统一 | §7.6/§7.8/§7.9/§7.13–§7.15 逐项冻结：同版本异内容=协议违规拒绝并计失败；低版本先丢弃再谈字段；`clipClockRunning` 显式含 `windowAttached && alive(ticket)`；`statusVersion/windowEpoch` 不回绕、饱和 fail-closed；`requestId==Long.MAX` 不再分配；codec 证据（Integer/Long→Dart int，`7.0 is int=false`）；pack change 监听清状态 + grant 前复验 animation/duration/packKey；Broker 独立 `IDLE/PENDING/RESOLVED` 与播放分离；统一 timer serial/identity 复核；T52/T55 |
| **测试矩阵** | T01–T48 | 扩展 **T01–T56**（新增 T49 并发逆序、T50 启动确认恢复、T51 Companion 一致性、T52 同版本冲突、T53 非法请求一致性、T54 Provider 身份稳定、T55 溢出 fail-closed、T56 双消息丢失 reconciliation）；每项注明目标/前置输入时序/Native/Dart/断言/层级/S 阶段/不能证明 |
| **风险与门禁** | R35–R60；G0–G8（G1 条件较泛） | R53/R60 重评，新增 R61–R68；标注实施阻塞风险与未来非阻塞风险；G1 增加并发/Provider/Companion/启动确认/双消息/非法 fallback/T49–T56 六项硬条件；G2–G7 将新测试落入对应阶段 |
| **S1–S14** | 已有阶段骨架 | 保留顺序与独立提交原则；S3 Authority 零 watch + 稳定实例；S4 五字段解析；S5 请求操作 serial/Provider/binding/启动确认骨架；S6 broker 异常回复与 fallback 一致性；S7 Companion 终止与 reload；S8 五字段/companion/statusVersion/clock；S9 启动确认恢复、Reconciliation、预算/溢出；S10 T49–T56 跨端；S11 保留真机门槛；S12–S14 回归/文档/交付 |

### 0.2 P0/P1 逐项关闭状态（设计层）

| 项 | 状态 | 设计结论 | 仍需实现/设备验证 |
|---|---|---|---|
| P0-A | **设计已解决（待实现验证）** | `requestSerial` + 每 await 后身份复核；新请求同步 supersede；malformed 同步清旧；early settle；dispose 失效；T49 | S5 Dart fake timer/MethodChannel；S10 集成 |
| P0-B | **设计已解决（待实现验证）** | 两个 root Provider 零动态 watch；binding Provider 独立 `ref.listen`；pack 通过 listener 通知；complete 生命周期/场景表；T54 | S3/S5 ProviderContainer 测试 |
| P0-C | **设计已解决（待实现验证）** | **方案 A**：接管即静默终止 tokenized；`companionRendering` 常驻第五字段参与版本；查询/事件同源；退出不恢复旧 clip；T51 | S7/S8 Kotlin+Dart；S11 真机 |
| P0-D | **设计已解决（待实现验证）** | Active 携带 baseline/confirmed/截止；匹配确认；新版本不匹配→立即查询确认后清除；最长 3s fail-closed；T50 | S5/S9 fake timer + 查询 fake；S11 真机 |
| P0-E | **设计已解决（待实现验证）** | TTL 到期→Reconciliation 2s/500ms 查询；可转正/退出/onClipDone/超时；无 Ghost/有界；R60=中；T56 | S9 fake clock；S10/S11 通道异常验证 |
| P1-A | **设计已解决（Rev.4.2 §0.3 修订：三段式规则取代无条件清旧）** | stale/unproven malformed 零修改；仅新候选 malformed 清旧+lastSeen+error；Native 所有异常回复统一 fallback tokenless 覆盖旧 clip（无 cancelled/无旧 active）；P01–P31 双状态；T53 | S5/S6 Kotlin+Dart 契约测试 |
| 专项 12 项 | **设计已解决（待实现验证）** | 见 §7.6–§7.15 逐项；T52/T55 及 P 系列 | S4/S5/S8/S9/S10 |

> “设计已解决”仅指报告内的协议/状态机/所有权无歧义；**不代表代码已实现或测试已通过**。本报告默认**未批准**，不得据此启动 S3。

### 0.3 Rev.4.1 → Rev.4.2 差异表

| 问题/主题 | Rev.4.1 状态（缺口/冲突） | Rev.4.2 最小修订与位置 |
|---|---|---|
| **P0-1** 五字段 Status 与 `windowAttached` 冲突 | 五字段合同（statusVersion/windowEpoch/activeClipToken/clipClockRunning/companionRendering）未把既有 `windowAttached` 纳入必填/严格类型校验；`clipClockRunning`、请求策略、清状态都依赖它；Companion 时 `windowAttached=true` 与 `companionRendering=true` 语义未澄清；内容变化是否包含 `windowAttached` 未明示 | §4.11.1；§7.6 将版本化合同冻结为 **5 新字段 + 既有必填 bool `windowAttached`（六键合同；`hasClipStatusFields` 六键校验）**；明确 `windowAttached` 定义/与 `showing`/Companion 关系、参与 `statusVersion`、同快照同版本；`clipClockRunning` 与策略使用同一快照字段；§7.7 P20 更新、§7.8 顺序、§12 T37/T51/T52/T54；S4/S8 |
| **P0-2** 过期 malformed `requestClip` 清掉更新请求状态 | Rev.4.1 §7.2/S5 规则为“任何结构错误先同步 supersede 清旧 op/provisional/active/reconcile+timers 再抛错”，未区分旧 requestId；延迟/重放的 malformed 请求可清掉较新的请求状态 | §4.11.2；§7.2/§7.12 改为**三段式**：先做 stale 探针——`requestId` 为合法 int 且 `<=lastSeen`（无论其余字段）→ stale，零修改返回 `{accept:false}`；仅 `requestId` 合法且 `>lastSeen` 的新候选结构非法才清旧+更新 lastSeen+抛错；`requestId` 缺失/类型非法/越界（无法证明更新）不清任何状态/不清 timers/不改 lastSeen，仅抛错（旧状态由 status/TTL/启动确认收敛）；P03–P06/P09/P21/P29–P31；T53/T49；S5 |
| **P0-3** Provider 初始化、`ref.listen`、初始快照读取竞态 | Rev.4.1 只说“初始 ref.read sync + ref.listen”，未冻结安装顺序、初始 pack 基线、runtime 通道 handler 安装与初始 `status()` 查询的先后；`ref.listen` 默认 `fireImmediately=false`（源码证实）可能漏/重复首帧或初始 pack 误触发 onPackChanged | §4.11.3；§7.17 冻结初始化协议：runtime 创建同步安装 handler/订阅且 `ref.onDispose` 先注册，再启动单次初始 status 查询（无 await 阻塞 provider）；binding 先注册 `ref.listen`（均 `fireImmediately:false`）→ 同步执行一次 `ref.read` 初值 observe → 记录 `initialPackBaseline`（不触发 onPackChanged）→ 之后变化才推送；业务回调读取最新 state/signals；§6.3/§8.4/T54；S5 |
| **P0-4** `settle(started)`、启动确认、Reconciliation 交汇 | Rev.4.1 settle 表只处理 Provisional/Active，Reconciliation 收到匹配 `settle(started)` 落入“无匹配忽略”，延迟 settle 与 TTL 边界未定义；状态转换优先级/定时器竞态未唯一化 | §4.11.4；§7.4 增加 Reconciliation 匹配规则：`started`→Active(unconfirmed，取消 reconcile timers，诊断 `clip_settle_after_ttl`，随后启动确认 3s 上限)；`fallback`→NoGrant；同刻 TTL 先到或 settle 先到都收敛到同一 Active unconfirmed（TTL 串号失效）；§7.9/§7.11/§8.2 明确优先级与串号；P23/T50/T56 |
| **P0-5** 饱和时已有 Active Clip 安全清理 | Rev.4.1 写 Native “到 MAX 不再改变内容/不发新 status”，Dart 收到 MAX 才清；两者矛盾——已有 Active 可能无事件可收，只能等预算/grace；无法确定清理完成 | §4.11.5；§7.14 冻结 **MAX/MAX 终止哨兵**：正常快照只用 0..MAX-1；任何需要到达 MAX 的版本/epoch 变化触发 Native 终止序列（broker 禁用、`endReaction` 丢弃、`clips.reset`、`stopCompanion`/`removeWindows` 静默清理、`saturated=true`），发布且 `status()` 持续返回终止快照 `{statusVersion:MAX, windowEpoch:MAX, activeClipToken:null, clipClockRunning:false, companionRendering:false, windowAttached:false, showing:false,...}`；不再跟踪/接受 tokenized；Dart 收到任一 MAX 即进入饱和只读、清全部状态+timers、拒绝新 grant，不按冲突循环；查询/事件均可清理 Active；P28/T55/S8/S9 |
| **P1-1** Broker Pending 替换/timeout/迟到回调 | 规则已有但未写明同主线程竞争顺序 | §4.12；§8.1 明确同一主线程谁先执行谁赢（timeout 先到→RESOLVED fallback 后 grant 忽略；grant 先到→取消 timer 后 timeout 不触发）；begin 替换旧 Pending 先 settle fallback+取消旧 timer+新 id；旧 id 回调忽略；T25/T34–T36；S6 |
| **P1-2** Companion 正常/失败接管、detach、退出竞态 | Rev.4.1 只在 startCompanion 成功路径终止；geometry 返 null 或 renderer 构造异常时 `stopLoop` 已执行但未接管，可能留下冻结 clip/停止 loop；未定义失败接管规则 | §4.12；§6.5/§8.1/§8.3：startCompanion 重排为“先算几何/构造 renderer，成功后一次性 stopLoop+broker.reset+endReaction+clips.reset+assigned+publish”；geometry/构造失败不终止 clip、不发布 companion=true、恢复/保持可用 loop，由 companionFailed 既有 fallback/removeWindows 或下次 evaluate 处理；detach 顺序/退出不恢复不变；T16/T17/T51；S7/S11 |
| **P1-3** TokenSequence/requestId 作用域与生命周期 | 未集中成表 | §4.12；§7.18 表：TokenSequence runtimeInstance 进程/isolate 静态 + seq 每 runtime；requestId 属 PetOverlay 单例 broker 进程作用域，reset/removeWindows/reload/detach 不重置，仅进程重启归零；Dart `lastSeen` 属 runtime 生命周期（Container propose/recreate 归零，可接受当前 Native 递增 id）；溢出饱和规则不变；T46/T47/T55 |
| **P1-4** 双 Engine 旧实例异步任务污染新实例 | 依赖 detachProducer 拥有者 token；源码已确认旧 token detach 被 `producer.detach(token)` 拒绝；broker 为进程单例 reset；需成文 | §4.12/§8.1/§8.4：旧 Engine detach 若晚于新 attach，旧 token 无法清掉新 listener（`detachProducer` 校验）；broker reset 清 pending/timer；旧 Plugin forwarder/handler null；旧 Dart runtime disposed + serial；迟到 reply requestId 不匹配新 pending 被忽略；T16/T29/T45 |
| **P1-5** pack reload/listener 与 windowEpoch 协作 | 未定义 listener 初始基线与双清顺序 | §4.12；§7.13/§7.17：初始 pack 读取只记基线不清状态；后续变化 `next!=prev` 通知 `onPackChanged`：清 clip 状态+`_packGeneration++` 使 in-flight op 失败；与 windowEpoch 独立且幂等（先到先清，后到 no-op）；同 packId reload 即使 listener 未触发仍由 windowEpoch 清；T23/T42/T54 |
| **P1-6** `duration+2500` 预算与 pending grace/启动确认时间关系 | 未给最坏时间公式 | §4.12；§7.16：pending 19×100=1900ms + 调度余量→2000ms grace；500ms delivery slack；budget=duration+2500 覆盖 native 播放+pending 重试+状态/事件延迟；Active unconfirmed 不耗预算、3s 上限清；确认后满预算；Recon adopt 从确认起满预算；最坏总保留上界明确（3s+budget / 2.6s+budget）；T12/T27/T50/T56 |
| **P1-7** Reconciliation 查询次数/单次超时/最终期限 | 写“约4次”且 `Channel.status()` 现状无超时包装 | §4.12；§7.9/§7.11：所有显式 status 调用统一包 `STATUS_QUERY_TIMEOUT_MS=500` 单 in-flight 复用；Reconcile 固定 t0/500/1000/1500 最多 4 次 + t=2000 硬截止（取消 timer/串号作废迟到回复）；Startup 固定 1000/1500/2000/2500 最多 4 次查询 + 3000 硬清；T50/T56；S4/S5/S9 |
| **P1-8** T01–T56 覆盖核对 | 未逐项映射 P0/P1 | §4.12/§12.2 更新 T23/T33/T37/T38/T42/T49–T56 等行，保留 56 项并补充覆盖映射；新增 P29–P31 协议样本；S5–S10 落位更新 |

### 0.4 Rev.4.2 P0/P1 关闭表

| 项 | Rev.4.2 结论 | 证据/测试 | 是否阻断 G1 |
|---|---|---|---|
| **P0-1** Status 与 windowAttached | **设计已关闭（待 S4/S8 实现验证）** | §7.6 六键合同、§7.7 P20/P25/P29、T37/T51/T52/T54 | 否（关闭后不阻断） |
| **P0-2** 过期 malformed 清除 | **设计已关闭（待 S5 实现验证）** | §7.2/§7.12/§7.7 P03–P09/P21/P29–P31、T49/T53 | 否 |
| **P0-3** Provider 初始化竞态 | **设计已关闭（待 S5/T54 实现验证）** | §7.17/§8.4/T54（Riverpod 3.4.3 源码：`fireImmediately=false` 默认） | 否 |
| **P0-4** settle/启动确认/Reconcile 边界 | **设计已关闭（待 S5/S9 实现验证）** | §7.4/§7.9/§7.11/§8.2、P23/T50/T56 | 否 |
| **P0-5** 饱和 Active 安全清理 | **设计已关闭（待 S8/S9 实现验证）** | §7.14 终止哨兵、P28/T55 | 否 |
| **P1-1** Broker 竞争顺序 | **设计已明确，S6 实施验证** | §8.1/T25/T34–T36 | 否 |
| **P1-2** Companion 失败/退出/detach | **设计已修订，S7/S11 实施+设备验证** | §6.5/§8.1/§8.3/T16/T17/T51 | 否（设备证据仍为 G6 门槛） |
| **P1-3** Token/requestId 作用域 | **设计已冻结** | §7.18/T46/T47/T55 | 否 |
| **P1-4** 双 Engine 旧任务隔离 | **设计/源码已确认，S10 实施验证** | §8.4/`PetOverlay.kt:288-292`/T16/T29/T45 | 否 |
| **P1-5** pack listener/windowEpoch | **设计已冻结，S5/S7/S8 实施** | §7.13/§7.17/T23/T42/T54 | 否 |
| **P1-6** 时间关系 | **设计已量化** | §7.16/T12/T27/T50/T56 | 否 |
| **P1-7** 查询次数/超时/期限 | **设计已量化** | §7.9/§7.11/T50/T56 | 否 |
| **P1-8** 矩阵覆盖 | **设计已更新（T01–T56 保留并更新）** | §12.2/§12.3 覆盖映射 | 否 |

> **Rev.4.2 结论：** 五个 P0 全部在设计层闭合，P1 全部有明确处置（设计已冻结或实施/设备验证项）；无新的实质性阻断问题，**可直接提交 G1 审批材料**。默认审批状态仍为**未批准**，须审批人签署后方可批准 U1/U2/U3 与启动 S3。

---

## 1. 审计基线与证据索引

### 1.1 本轮重新核验（2026-12-15，原始命令/输出）

```text
$ git rev-parse --abbrev-ref HEAD
feat/pet-integration-prep
$ git rev-parse HEAD
cea558f3d535c6cc0acec1d42f69675fd4e1ee2e
$ git status --porcelain
(空)  EXIT=0
$ git rev-parse origin/feat/pet-integration-prep
cd9ef203a178c006cc707e3c32551c0d331d6726
$ git rev-list --left-right --count origin/feat/pet-integration-prep...HEAD
0	10
$ git status -sb
## feat/pet-integration-prep...origin/feat/pet-integration-prep [ahead 10]
$ git ls-remote origin refs/heads/feat/pet-integration-prep
cd9ef203a178c006cc707e3c32551c0d331d6726	refs/heads/feat/pet-integration-prep
$ git diff --name-only HEAD -- <pet Native/Dart/UI/.github/docs/pets 冻结清单>
(空 = 冻结清单无未提交差异)
$ sha256sum E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV4.md
34ddc0c1bbfb46502248e2f37d34c66f8849379bee2a0d15f7c2480de065e228
```

提交链不变：`cd9ef203 → c041b409 → 000b7a91 → 1ebc058b → eb2a10b8 → 5ad9ec39 → 4c21ebee → 95457ec0 → 650cfe69 → d8bd9f84 → cea558f3`；全部为本地提交，远端仍 `cd9ef203`。

### 1.2 本轮重新执行测试基线

```text
$ cd app && DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets
01:22 +442: All tests passed!        DART_TEST_EXIT=0
$ flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets
19 issues found.                      ANALYZE_EXIT=0; errors=0 warnings=0 infos=19
$ cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"
BUILD SUCCESSFUL in 3m 25s           KOTLIN_EXIT=0
KOTLIN_PET classes 26 tests 283 failures 0 errors 0 skipped 0
$ adb devices
List of devices attached（空）
```

**仅为 Stage4 实施前回归基线，不是 Stage4 已实现证据。** Flutter 3.50.1；CI（`.github/workflows/android.yml:8-22`）仅 `main`/`ui-chuan-shui`/tags 触发，不跑本分支；pet job（249-266）只跑 analyze + `test/pets`，无 instrumentation；`androidTest` 仅 3 个 phone/shell 文件；`integration_test` 仅 `ios_engine_check.dart`。

### 1.3 证据包目录（`/workspace/e3-dart-stage4-rev4-1-evidence/`）

| 文件 | 内容 |
|---|---|
| `baseline.txt` | 分支/HEAD/status/ahead-behind/远端/冻结 diff/log/Rev.4 SHA-256 |
| `p0a-concurrency.txt` | `PetOverlayChannel._listen` handler 分发与 Flutter `setMethodCallHandler` 源码；当前无 `requestClip` 实现 |
| `p0b-provider-lifecycle.txt` | Riverpod 3.4.3 `Provider` 默认 `isAutoDispose=false`、`invalidateSelf` 重算/`runOnDispose` 源码；Provider 声明、Bridge 挂载、ProviderContainer 测试模式 |
| `p0c-companion.txt` | Companion 字段、`status()` 条件输出、`evaluate` 分支、`startCompanion/stopCompanion/retarget/startLoop/tick/drawStill/onPoke`、`companionCanRender`、`FrameClock.setState/endReaction` |
| `p0d-e-p1a-status.txt` | status 现状、Plugin 方法表、`FrameClock.react` 覆盖语义、Dart status 解析、`PetAnimation.durationMs` |
| `protocol-codec-boundaries.txt` | Flutter `StandardMessageCodec` Integer/Long 分支与 Dart `is int` 实测输出 |
| `dart-pet-tests.log`、`dart-pet-analyze.log`、`kotlin-pet-tests.log`、`flutter-version.json`、`adb-devices.txt`、`command-results.txt`、`SHA256SUMS.txt` | 本轮重新执行日志与校验清单 |


### 1.4 Rev.4.2 追加核验（2026-12-15）

```text
$ cd /workspace/repo && git rev-parse HEAD
cea558f3d535c6cc0acec1d42f69675fd4e1ee2e
$ git status --porcelain
(空)  $ git rev-list --left-right --count origin/feat/pet-integration-prep...HEAD
0	10
$ git diff --name-only HEAD -- <冻结清单>
(空)
$ flutter test test/pets
01:21 +442: All tests passed!        EXIT=0
$ flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets
19 issues found.                     EXIT=0; errors=0 warnings=0 infos=19
$ ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"
BUILD SUCCESSFUL                     EXIT=0; 26 classes / 283 tests / 0 failures / 0 errors / 0 skipped
$ adb devices
List of devices attached（空）
```

**证据包：** `/workspace/e3-dart-stage4-rev4-2-evidence/`（`baseline.txt`、`p0-1-window-status.txt`、`p0-2-malformed-stale.txt`、`p0-3-provider-init.txt`、`p0-4-settle-boundary.txt`、`p0-5-saturation.txt`、`p1-evidence.txt`、`dart-pet-tests.log`、`dart-pet-analyze.log`、`kotlin-pet-tests.log`、`flutter-version.json`、`adb-devices.txt`、`command-results.txt`、`SHA256SUMS.txt`、`REPORT_SHA256.txt`）。Rev.4.1 基线日志与本轮结果一致（同一 HEAD/clean/冻结空），仅重新执行确认无漂移。

---

## 2. 当前架构事实（逐项源码核实）

### 2.1 Surface 与状态

| Surface | 输入/驱动 | 状态容器 | 是否消费 `onClipDone` | 证据 |
|---|---|---|---|---|
| Native Android Overlay | `push(PetState)` + 悬浮窗手势 | `PetOverlay` / `PetPlayer`（`FrameClock`）/`ClipFrameCoordinator` | 否（是生产者） | `PetOverlay.kt:799-821`；`FrameClock.kt:140-236` |
| Flutter `PetStage`（App 内） | `petScopedStateProvider` + 本地点击/拖拽 | Widget 局部 `_reaction`/`_reactionTimer` 等；`_play` 用 `pack.playOf` | **否**（Rev.4 继续不接入） | `pet_stage.dart:724-740,744-820,856-895` |
| WebView Companion | `companionView?.tap(x,y)` 拦截 `onPoke` | WebView JS stage | 否；Native sprite 不启动 reaction | `PetOverlay.kt:1269`；`CompanionFloatView.kt:127-130` |

### 2.2 生产 reaction 链（全部 tokenless）

- 全仓 `grep "\breact("`：仅 `PetOverlay.kt:231`（drag 配置）、`799`（定义）、`1269`（tap）与 `FrameClock.kt:140` 定义。
- Tap：`onPoke`（`PetOverlay.kt:1264-1269`）→ `companionView?.tap(x,y) ?: react(kind, loop=false)` → `react`（799-805）→ `pack.reaction(kind, Random)` → `player.react(a, loop, uptimeMillis, clip=null)` → `restartLoop()`。
- Drag：`onDragStart`（1189-1208）→ 设置 dragging 等 → `dragReactions.begin()`（1206）→ `DragReactionSequence.begin()` 先 `cancelAndPublish()`（`onDragStart` 配置 `cancelAndPublish={cancelReaction(notify=true)}`, 230）再 `startDragReaction={react("drag", loop=true, random=false)}`（231）；`onDragEnd` 1233/`onDragCancel` 1256 → `dragReactions.end()/cancel()` = `cancelAndPublish()`；drag 为 tokenless loop。
- 替换：Native `react()` 直接 `player.react` 覆盖旧 reaction，不调用 `endReaction`；因此 tap 替换 tap 静默无 CANCELLED。
- `removeWindows()`（1024-1052）：`windows.retire()`、`stopLoop()`、移除窗口、`player.endReaction()`（**丢弃返回值**）、`clips.reset()`；无 CANCELLED。
- `PetPush.fromMap`（`OverlayPolicy.kt:174-215`）无 clip 字段；`PetOverlayPlugin.onMethodCall`（110-145）无 react 命令；Dart `PetState.toMap`（`pet_state.dart:360-375`）无 clip；`PetOverlayChannel.invokeMethod` 无 clip 启动命令。

### 2.3 Native 时钟/暂停/生命周期事实（P0-1/P0-4）

1. **两个 loop 概念不同：** `PetOverlay.looping` 是 overlay 渲染循环开关（`startLoop()` 824-835 设 true，`stopLoop()` 843-845 设 false；`tick()` 867-873 检查 `looping` 并设 `player.still = !animationsOn()`）；`FrameClock.reactionLoops` 是 reaction 是否 loop（`react()` 140-148 写入；`confirmShown()` 169-185 拒绝 loop；`frame()` 201-236 对 loop 不 pending/不自然结束）。
2. **Tokenized 状态私有：** `FrameClock` 的 `reaction`/`reactionClip`/`reactionLoops`/`reactionPending`/`still` 使外部无法直接读 token/one-shot 状态；目前只能通过 `PetPlayer.frame`/`confirmShown`/`endReaction` 交互（`FrameClock.kt` 106-115, 140-236）。**U1 需增加只读 getter**，不改行为。
3. **`still` 来源：** `player.still = !animationsOn()` 仅在 `tick()`（870）；`animationsOn() = machine.last?.reduceMotion != true && ValueAnimator.areAnimatorsEnabled()`（1136）。`clipElapsed` 在 `still` 冻结（`FrameClock.kt:188-199`）；`frame()` 在 still 返回首帧、`pending=null`（201-215）。`PAUSED` 只是 `stopLoop()`（`evaluate` 518-524），不冻结 `clipElapsed`；`HIDDEN` 走 `removeWindows()`（514-517）。`SHOWN` 时若 `dimmed`（仅 `userPaused`）、`!systemShown` 或 `companionView != null` → `stopLoop()`，否则 `startLoop()`（525-543）；`evaluate` 每 2s（`POLL_MS=2000`, 104）在 SHOWN 时重跑（549-554）。
4. **One-shot 与 drag loop：** `playReaction(anim, false, clip)` 的 `loop=false` 只影响 `reactionLoops`，不影响 `PetOverlay.looping`；正常 one-shot tap 在 SHOWN 且 `loop=true (overlay)`、`still=false` 时 tick 正常推进。drag 的 `loop=true` 是 `reactionLoops=true`，且 `clip=null`，不是 tokenized clip。
5. **Pending 放弃无事件：** `ClipFrameCoordinator.pendingShowFailed`（118-145）在 20 次总尝试失败后 `diagnose("clip_pending_abandoned...")`、`player.endReaction()`（丢弃）、`pendingClip=null`、`drawBase(schedule)`，**不触发 `onClipEnd`/不通知 PetOverlay**；此时 `reactionClip` 变 null，但现有 `status` 没有活动 token 字段。
6. **Reload 同 packId：** `reloadPack(id)`（330-346）若 id==当前 pack：`ensurePack(id, size, reload=true)`（724-769）→ 加载完成后 `loaded?.release(); loaded=新; loadedKey=key; stateKey=null; if (petView != null) removeWindows()`（758-765）→ `evaluate()`。`removeWindows` 清 player/clip，但 `evaluate` 紧接着可重新 attach 窗口；`publishStatus` 仅在 evaluate 末尾调用（555），**可能不会出现 `windowAttached=false` 的中间 status 事件**；因此必须新增 `windowEpoch`（removeWindows 每次自增）。
7. **Status 现状：** `status()`（419-458）无 `statusVersion/windowEpoch/activeClipToken/clipClockRunning`；`publishStatus()`（558-564）只在 `s != lastStatus` 时通过 `listener?.onStatus(s)` 发送；`attachProducer`（278-284）先 `resetProducer()` 后 `listener=nextListener; lastStatus=null`，所以 attach 当下不会推初始 status（需 Dart 主动 `status()` 或后续 evaluate/poll）。
8. **Producer/plugin 生命周期：** Plugin attach（`PetOverlayPlugin.kt:52-97`）attachProducer 后建 sender/forwarder 并设 handler；detach（99-107）`channel.setMethodCallHandler(null)` → `clipForwarder=null` → `detachProducer(token)`（`PetOverlay.kt:288-292`：`listener=null; resetProducer()`）→ `resetProducer`（294-312）最终 `removeWindows()+evaluate()`；`ownsProducer(token)` 是转发门控。

### 2.4 Dart Provider / Bridge / Channel 事实（P0-4/P0-5）

- App 根为 `ProviderScope`（`main.dart:54`），没有自定义 `ProviderContainer` 销毁钩子；默认 Riverpod Provider/NotifierProvider **非 autoDispose**，一旦创建即存活到 ProviderContainer 销毁（无显式 `autoDispose` 标注）。
- `petOverlayChannelProvider` 是普通 `Provider<PetOverlayChannel>`（`overlay_channel.dart:417`），无 dispose；`_listen()`（374-393）仅由 `statusChanges`/`settingsRequests`/`setActionHandler` 触发且 `_listening` 只执行一次；`setMethodCallHandler` 安装后，`setActionHandler(null)` 只清 `_actions`，**不卸载 handler**。`_listen` 的 `default: return _actions?.call(call)` 会把未知方法（旧 Dart 的 `onClipDone`/`requestClip`）交给 actions。
- `petOverlayBridgeProvider` 是 `Provider<void>`（`pet_overlay_bridge.dart:25`），`PetOverlayBridge` widget（44-84）与 `PetStage:178`/`home_shell:463`/`web_home:214` 的 `ref.listen` 挂载；Bridge widget `dispose` 只清 `_channel.voiceFallback`（70-73）。
- `petStateProvider`（`pet_signals.dart:680`）= `petScopedStateProvider(global)`；`petSignalsProvider`（562）返回 `PetSignals`（含 `runs`）；`petRunsProvider`（471）为 `NotifierProvider<PetRunsController,List<PetRun>>`；`petClockProvider`（34）是 `DateTime.now` 墙钟。
- `PetOverlayStatus`（`overlay_channel.dart:40-140`）当前无新字段；`PetOverlayStatus.fromMap` 对可选字段缺失安全。

### 2.5 `PetRun.since` / 快照 / Host 规范化事实（P0-6）

- `PetRun`（`pet_mood.dart:67-95`）：`host`(HostRef), `sessionId`, `subagent`, `root`（顶层会话，默认 sessionId）, `since`(DateTime?), `title`；`==` 包含全部字段；无 `attemptId`。
- `HostRef`（`hosts_state.dart:33-73`）：`kind`(local/ssh/relay), `id`, `name?`；`==`/`hashCode` **只看 kind+id**；`encode()`（48）是 `jsonEncode({'kind','id', if name!=null 'name'})` —— **name 变化会改变 encode 但不改变身份**；规范化必须用 `[kind.name, id]` 而非 `encode()`。
- `_HostRuns._running`（`pet_signals.dart:301`）是 `Map<String, DateTime?>`：
  - `SessionStatusEvent(sessionId, running)`（340-351）：若 `running == _running.containsKey(id)` 直接 return；`running=true` 时 `_running[id] = clock()`（设备/测试时钟），`false` 时 remove；`onChange()`。
  - `SessionRemovedEvent`（359-366）：移除 `_running` 并通知。
  - `_list()` 快照（384-405）：先保存 `was = {..._running}`；随后对 `list` 中 `s.running && !_statusDuringList.contains(id)` 用 `was[id] ?? s.updatedAt`（385-391）——**已知 running 会话保留原 since，不用新 updatedAt 覆盖**；只有无本地记录的运行会话才用 `s.updatedAt`；期间收到新状态事件的会话优先 (`changedStatus`)。这意味着普通快照刷新不改变 since；但 `_HostRuns` 重建（host 重连/Provider重建）或会话消失后重现时，since 可能来自 `updatedAt` 或新 `clock()`，与旧值不同 → key 变化。
  - `runs`（319-327）按 `_running.entries` 构造，`root=_root(key)` 沿 `_info[parentSessionId]` 向上最多 8 层（311-317）；`_info` 后加载可能改变 subagent 的 `root` → key 变化（保守自增）。
  - `petMood` 的 `recent` 选择（745-753）用 `since` 最新顶层 run，说明 `since` 是「最近开始时间」语义。

### 2.6 Drag 取消真实链与 reload 事实（P1-1/P1-2）

- 真实链：`PetOverlay.petListener.onDragStart`（1189-1208）设置状态 → `dragReactions.begin()`（1206）→ `cancelAndPublish()`（230）→ `cancelReaction(notify=true)`（808-811）→ `player.endReaction()`（`FrameClock.kt:154-167`：若 `reactionClip != null` 返回 `ClipEnd(CANCELLED)` 并清 state）→ `publishClipEnd`（813-821）→ `ClipEventForwarder` → `onClipDone`；随后 `startDragReaction`（231）→ `react("drag", loop=true, random=false)` → tokenless。`onDragEnd`/`onDragCancel` 仅对 tokenless drag 调 `cancelReaction` → `endReaction()` 返回 null → 无事件。因此「tap 被 drag 打断」恰好 1 次 cancelled；tap 替换 tap 0 次；drag 自身 0；removeWindows 0。
- 同 packId reload：见 §2.3 第 6 点；`reloadPack` 加载后调用 `removeWindows()`（丢弃 endReaction/clips.reset）然后 `evaluate()` 可能立即重新显示，status 中间态可能缺失；必须靠 `windowEpoch`。

---

### 2.7 Rev.4.1–Rev.4.2 新增源码核实（P0-A..P0-E/P1-A/P0-1..P0-5/P1）

1. **Riverpod 3.4.3 语义（`p0b-provider-lifecycle.txt`）：**
   - `pubspec.yaml:45` `flutter_riverpod: ^3.4.3`；`Provider` 构造默认 `isAutoDispose = false`（`riverpod-3.4.3/lib/src/providers/provider.dart:17-32`）。
   - 但依赖变化会调用 `invalidateSelf`：设置 `_mustRecomputeState`、执行 `runOnDispose()`、schedule refresh（`core/element.dart:816-855`），随后 `create(ref)` 重新执行（`element.dart:751`）生成**新值对象**。因此“非 autoDispose”只保证**无人监听时不立即销毁**，**不保证**依赖变化时不重建。
   - 结论：`runGenerationAuthorityProvider` 与 `overlayClipRuntimeProvider` 若内部 `ref.watch(petStateProvider/petSignalsProvider/currentPetPackProvider)`，会随业务状态更新被反复重建，导致 timers/subscriptions 泄漏与状态丢失；必须采用零动态 watch + 独立 binding Provider `ref.listen`（§7.1/§8.4）。
2. **Companion 真实链（`p0c-companion.txt`）：**
   - `companionCanRender = selected && !fallback && shown && interactive && systemShown && !capturing && !powerSave`（`CompanionFloatPolicy.kt:71-74`）。
   - `evaluate()` SHOWN 分支：`if (companionAllowed()) startCompanion() else stopCompanion()`（`PetOverlay.kt:533`）；`startCompanion()` 先 `stopLoop()`（582）并创建 WebView renderer；`companionView != null` 时 `retarget()` 仅 `companionView.state(...)` 后 return（777），`startLoop()`/`tick()`/`drawStill()` 都因 `petView?.companionGeometry != null` 直接 return（825/876/800）。
   - `FrameClock.setState()`（121-134）**不清 reaction**；`startCompanion()` **未调用** `endReaction()`；`stopCompanion()` 清 `stateKey` 后 `retarget()` + `drawStill()`（644-665）。因此当前实现下 tokenized reaction 在 Companion 期间被冻结保留，退出后会恢复——与 Rev.4 §7.8“companionRendering=true 清 Active”不一致，属真实缺口。
   - `status()` 当前仅在 `companionEndpoint != null` 时条件附带 `companionRendering/companionFallback/companionProblem`（`PetOverlay.kt:458-462`）；`onPoke` 在 companionView 非空时只调用 `companionView?.tap(x,y)`，不启动 sprite reaction（1269）。
   - Dart `PetOverlayStatus.fromMap` 已解析 `companionRendering`（`overlay_channel.dart:90`），默认 false，但旧 Native 可能缺键。
3. **status/版本/时钟现状（`p0d-e-p1a-status.txt`）：**
   - `status()`（419-463）无 `statusVersion/windowEpoch/activeClipToken/clipClockRunning`；`publishStatus()`（558-564）仅在 `s != lastStatus` 时回调 `onStatus`；`attachProducer` 重置 `lastStatus=null` 且不立即推送初始 status；`status()` 查询与事件都由同一 `status()` 计算但目前无版本。
   - `windowAttached = (petView?.isAttachedToWindow == true)`（447），与 `alive(petTicket)` 不完全等价（视图脱离窗口过渡期可为 false），故 `clipClockRunning` 必须显式包含两者。
   - `animationsOn() = machine.last?.reduceMotion != true && ValueAnimator.areAnimatorsEnabled()`（1136）。
4. **帧/播放覆盖语义（`p0d-e-p1a-status.txt`）：**
   - `PetOverlay.react()`（799-805）：`player.react(a, loop, uptimeMillis(), clip)` 直接覆盖 `reaction/reactionClip/reactionPending`（`FrameClock.kt:140-148`），**不调用 `endReaction`、不产生 CANCELLED**。tokenless fallback 播放在旧 tokenized reaction 正在播放时会直接覆盖它 → Dart 旧 Active 必须被清，印证 P1-A。
5. **编解码边界（`protocol-codec-boundaries.txt`）：**
   - `StandardMessageCodec.writeValue` 对 `Integer` 走 32 位 int、`Long` 走 64 位 int；读取 int 时 32 位内返回 `Integer`、64 位返回 `Long`；Dart `int` 为 64 位有符号，`7.0` 是 `double`（`7.0 is int == false`，实测输出）。Kotlin 侧接受 `Byte/Short/Int/Long`，拒绝 `Double/Float/BigInteger/String/Boolean`；范围 1..`Long.MAX_VALUE` 两端一致。
6. **pack/animation/reload（既有证据 + §2.3/§2.6）：**
   - Dart `PetAnimation.durationMs = frames.fold(0, (s,f)=>s+f.ms)`（`pet_pack.dart:50-55`）；Native `PetAnimation.totalMs` 为帧 ms 和；`reloadPack` 同 packId 走 `ensurePack(reload=true)` → 替换 loaded 后 `removeWindows()` → `evaluate()`，可能无 `windowAttached=false` 中间事件（已由 `windowEpoch` 覆盖）；Dart 侧需通过 binding Provider `ref.listen(currentPetPackProvider)` 通知 runtime 清状态，不能依赖 `ref.watch`。

### 2.8 Rev.4.2 新增源码核实与证据映射

1. **`windowAttached` 现状：** `PetOverlay.status()` 已有 `windowAttached = (petView?.isAttachedToWindow == true)`（`PetOverlay.kt:447`），`showing = lastVisibility==SHOWN && attached && !capture.inFlight`（446）；两者语义不同。Dart `PetOverlayStatus.fromMap` 对 `windowAttached` 为 `m['windowAttached']==true`，缺键静默默认 false（`overlay_channel.dart:97`）。Rev.4.1 的 `hasClipStatusFields` 未把 `windowAttached` 列入校验，且 `clipClockRunning`/策略/清理依赖该字段，构成合同缺口（P0-1）。
2. **请求校验现状/旧规则：** Rev.4.1 §7.2 规定任何结构错误先 `_supersedeAll()` 清旧再抛错，未先做 stale 判定；`Player.react` 覆盖语义（``FrameClock.kt:140-148`）不变——Native error 回复会 fallback tokenless 覆盖旧 clip。故需以 requestId 证明新旧后再决定是否清旧（P0-2）。
3. **Riverpod/初始化事实：** `flutter_riverpod ^3.4.3`；`Provider` 默认 `isAutoDispose=false`，但 `ref.watch` 依赖失效会 `invalidateSelf`→`runOnDispose`→重新 `create`（已见 Rev.4.1 证据）。`Ref.listen` 文档确认 `fireImmediately = false` 默认（`riverpod-3.4.3/lib/src/core/ref.dart:745-767`）；`Provider` 内 `ref.listen` 随 provider 销毁自动移除，非 autoDispose provider 无监听时不立即销毁（但依赖 watch 才会重建，零 watch 则稳定）。`currentPetPackProvider`（`pet_signals.dart:136-140`）依赖 `petPrefsProvider.packId` 与 `petPackProvider(id).value`；`PetPack` 未重写 `==`（`pet_pack.dart:80-150` 无 `operator ==`），reload/重建产生新对象 identity；`pubspec.yaml:103-106` dev_dependencies 仅 `flutter_test`、`flutter_lints`、`shared_preferences_platform_interface`，无 `fake_async` 直接依赖→测试须用注入时钟/调度器而非新增依赖。
4. **`PetOverlayChannel.status()` 现状：** `status() => _call('status')`（`overlay_channel.dart:309`），`_call` 直接 `await channel.invokeMethod`，**当前无超时包装**（395-403）；Rev.4.2 要求 S4/S5 为显式 status 查询增加可注入超时（500ms）与单 in-flight 复用，不修改既有 `setEnabled` 等方法语义。
5. **producer 所有权/双 Engine：** `PetOverlay` 单例 `producer = OverlayProducerOwner`；`attachProducer(next)` 先 `producer.attach()` 新 token 再 `resetProducer()`；`detachProducer(token)` 先 `if (!producer.detach(token)) return`（`PetOverlay.kt:288-292`）——旧 Engine 的迟到 detach 不能清除新 Engine 的 listener；`resetProducer()` 清 companion 配置并 `removeWindows()+evaluate()`（294-311）。P1-4 旧异步隔离依据成立，仍需 S10 双 Engine 实测。
6. **Companion 启动现状重排依据：** `startCompanion` 现顺序为 `stopLoop()`（582）→ `geometry = fit(...) ?: return`（586-589）→ 构造 renderer（593-625）→ 赋值 `companionView`（626）。geometry 失败或构造抛异常时已 stopLoop 但无 companionView；`companionFailed` 调 `stopCompanion()` 在 `companionView==null` 时直接返回（644-646）。Rev.4.2 要求把 `stopLoop/终止 clip` 移到 renderer 成功构造之后，失败不终止 clip、不发布 companion=true（P1-2）。
7. **包/listener 事实：** `PetPack` 无 `==`；`currentPetPackProvider` 值变化会以新对象身份通知；`ref.listen` 回调需自行区分初次基线与真实变化。S5 初始化协议须记录 `initialPackBaseline`，避免首次订阅/初值读取误触发 `onPackChanged` 清状态。
8. **饱和终态现状：** `publishStatus()`（558-564）仅在 map 变化时通过 listener 发送；`status()` 可被任意时刻查询；无版本计数器。Rev.4.2 终止哨兵必须同时保证：事件发出（若 listener 在）+ `status()` 查询始终返回同一终止快照（MAX/MAX），即使事件丢失 Dart 也可经查询/健康查询清理（P0-5）。
9. **测试与设备环境：** `adb devices` 空；CI `.github/workflows/android.yml` 仅 main/ui-chuan-shui/tags，pet job 249-266 无 instrumentation；`androidTest` 仅 3 个 phone/shell 文件；S10 instrumentation 与 S11 真机为唯一设备证据来源，Fake/JVM 不可替代。

---

## 3. B1–B8 独立裁决（Rev.4.2 最终）

| 编号 | 最终裁决 | Rev.4.1 关键补充 | 解冻 |
|---|---|---|---|
| **B1** | 保留 **Request-Grant**：仅 tap（`tapLeft`/`tapRight`）走 `requestClip`；Dart 独占 `ClipIdentity`；Native 单决策 broker（150ms 超时）回退 tokenless；drag 保持 tokenless | Dart 请求处理加 `requestSerial` 防并发交错；**Rev.4.2 三段式**：stale/unproven malformed 零修改，仅新候选 malformed 清旧+lastSeen+error；broker 对 error/notImpl/null/非Map/异常统一 fallback；P01–P31 双状态样本 | U1+U2 |
| **B2** | 保留独立 **`OverlayClipRuntime`**；不引入历史 `PetPresentationController`/Adapter；`PetStage` 不接入；Native Overlay 是唯一渲染消费方；两个 surface 只共享 `PetState`/`runGeneration`，不共享 clipToken | `Authority`/`Runtime` 变为**零动态 watch** root Provider；新增 `overlayClipBindingProvider` 以 `ref.listen` 观察业务并驱动 authority/runtime；pack 变化经 listener 清 clip 状态；生命周期由 ProviderContainer 唯一拥有 | U2 |
| **B3** | 保留 **组合身份**（`RunInstanceKey` + `RunGenerationAuthority`）；无 FNV/时间戳/随机；R04 限制保留 | Authority 由 binding Provider 通过 `ref.read` 获取并调用 `observe`，Provider 本体无依赖因此实例稳定；generation/token 溢出 fail-closed 不变 | U2 |
| **B4** | 保留 **Native 活动时钟驱动 Dart 活动预算**：`statusVersion`、`windowEpoch`、`activeClipToken`、`clipClockRunning`、`companionRendering` + **既有必填 `windowAttached`（六键合同）**；one-shot 正常 true；drag loop null/false；PAUSED/still 暂停；HIDDEN/reload 清 | `clipClockRunning` 显式包含同快照 `windowAttached && alive(ticket)`；`windowAttached` 定义/Companion 关系/参与版本；Companion 成功接管 **方案 A 终止 clip**（失败接管不终止）；`statusVersion/windowEpoch` 正常 0..MAX-1，MAX/MAX 为终止哨兵并安全清 Active；查询/事件同源同版本；同版本异内容拒收；Active 启动确认，Provisional+Reconciliation | U1+U2 |
| **B5** | 保留退出路径原则；细化每条路径的清理者与信号；不假设 CANCELLED；`windowEpoch`+`activeClipToken`+`windowAttached`+`companionRendering` 覆盖 reload/window rebuild/Companion | Companion 进入即静默终止（不恢复旧 clip、不发 cancelled）；malformed 请求清旧状态；dispose 与异步 handler 并发时同步失效；broker reset 覆盖 companion/reload/detach | U1+U2 |
| **B6** | 保留成套 APK 升级（无版本握手）；`ClipChannelOutcome { SUCCESS_ENVELOPE, NOT_IMPLEMENTED, ERROR_ENVELOPE }`；`onClipDone` 三键不变；old Dart 无合法 grant 不启动 tokenized | 统一异常回复表：error/notImpl/null/非Map/错Map/异常→fallback；malformed request 的 Dart error envelope 与 Native fallback 形成一致旧状态清理；新增 status 六键合同（五字段+windowAttached）与冲突/终止规则 | U1+U2 |
| **B7** | 保留 5 层证明边界；矩阵扩展为 **T01–T56**（新增 T49–T56），每项含目标/前置时序/双端预期/断言/层级/S 阶段/不能证明；Fake/JVM 不冒充设备验收 | T49 并发逆序、T50 启动确认、T51 Companion、T52 同版本冲突、T53 非法请求一致性、T54 Provider 稳定、T55 溢出、T56 双消息丢失 reconciliation | 无（不改 CI） |
| **B8** | 保留历史冲突清单；文档/注释在 S13 同步；`pet_visual.dart:7` 可选 U4 | 补充 Rev.4→Rev.4.1 差异；需在 S13 将 Rev.4 的 Companion 暂停/非法请求保留旧 active/R60 低风险等旧表述一并更新 | U3（+U4 可选） |

---

## 4. 架构方案比较与最终身份/时钟设计

### 4.1 B1：Native 生产事件源（保留 Request-Grant，补充竞态方案）

| 方案 | 身份所有权 | 时序/调用链 | 失败/竞态 | 兼容性 | 维护成本 | 结论 |
|---|---|---|---|---|---|---|
| **A. Request-Grant + Provisional/Settle（推荐）** | Dart 独占；Native 只保存/比较/回传 | tap → `requestClip` → Dart Provisional grant → Native 校验并启动 `playReaction(anim,false,ActiveClip)` → `publishStatus` → `onClipRequestSettled(started)` → 播放 → `onClipDone`；失败/超时 → `settle(fallback)` + tokenless | 单决策 broker：超时/迟到/重复 grant 绝不启动；Dart TTL 600ms→Reconciliation；不残留幽灵 active；Dart 并发由 requestSerial 保护 | 新 Native+旧 Dart → 立即 null/notImplemented → tokenless；旧 Native+新 Dart → 不调用 requestClip；旧行为零改 | 中（broker + settle + 5 个 status 字段） | **采用** |
| B. Dart 预发 lease/token 池 | Dart 预建、Native 消费 | 零往返但池耗尽/补货/消费序号同步复杂 | 池竞态/幽灵 active 更难闭合 | 兼容性一般 | 高 | 不采用 |
| C. Native 生成本地 token | 双重所有权 | 零往返但 Dart 无法验证具体 token；违反「原生不生成 token」 | 旧/新事件碰撞风险 | 破坏冻结协议 | 中 | 拒绝 |
| D. Dart 全量播放命令（Native 只报手势） | Dart 独占 | 两段往返；重复实现动画选择/变体/时长；Native 失去即时反馈 | 异步竞态更多 | 改 Native/presentation | 高 | 不采用 |

### 4.2 B2：Presentation 消费者

| 方案 | active clip 所有者 | 消费 `onClipDone` | 修改范围 | 评价 |
|---|---|---|---|---|
| **A. 独立 `OverlayClipRuntime`（推荐）** | Dart root runtime（仅 overlay lane） | Runtime；Native Overlay 为渲染消费方 | 新增 runtime + `overlay_channel.dart` 接收/请求/status + Bridge 首读挂载（U2） | 单一职责；不改 PetStage/PetState/Mood；有真实消费者（Native 播放 grant 并回 `onClipDone`/status 六键合同） |
| B. 让 `PetStage` 成为消费者 | PetStage Widget | PetStage | 需改冻结 `pet_stage.dart`；Native tap 与 Stage 本地手势无对应，跨 surface 误清 | 拒绝 |
| C. 历史 `PetPresentationController`/Adapter | presentation layer | PetStage/Native 共用 | 需恢复历史协议/presentationRevision，范围爆炸 | 拒绝 |
| D. 无 Dart 状态，仅 Native 自管 | Native | Native | Dart 无法校验旧 token/gen；D14/D15 无对象 | 拒绝 |

### 4.3 B3：运行代次身份方案

| 方案 | 说明 | 结论 |
|---|---|---|
| 1. 上游 attemptId | 根治 R04 同会话无间隙重试；需改冻结 Host/Session 协议 | 未来增强由上游负责；当前不可用 |
| 2. 仅 Dart observed authority | 观察 `PetState.target` + `PetSignals.runs` 的 key 变化，确定性计数 | 当前实现基线 |
| **3. 组合身份（采用）** | `RunInstanceKey(host, session, root, attemptId?, since?)`；attemptId 存在时优先并忽略 since；否则用 observed since；Authority 只对该 key 变化分配单调 generation | **采用**（接口对未来 attemptId 兼容；当前降级语义明确） |

### 4.4 B4：暂停/时钟方案比较

| 方案 | 机制 | 问题/结论 |
|---|---|---|
| 固定 wall timeout | 从 grant 起按墙钟扣 budget | PAUSED/still/长暂停误清；Rev.3 已否定作为唯一判据 |
| 仅 `looping && animationsOn` | overlay loop + 动画开关 | 未区分 tokenized 存在/反应 loop；pending abandon 后 `looping` 仍 true（无 event）无法清 ghost；drag loop 也 true |
| **五字段状态 + 活动预算（采用）** | `statusVersion` 排序/冲突拒绝、`windowEpoch` 生命周期、`activeClipToken` 身份/存在、`clipClockRunning` 精确预算时钟（显式含 windowAttached/alive）、`companionRendering`；Dart 活动预算 + Provisional TTL + Reconciliation + 显式失败 grace | one-shot 正常 true；drag loop false；PAUSED/still pause；companion 接管清；HIDDEN/reload/token 消失清；正常 status 静默不清理；仅查询显式失败进入 unhealthy 并 grace 清理 |

### 4.5 P0-3 请求竞态方案比较

| 方案 | 机制 | 竞态结果 | 评价 |
|---|---|---|---|
| 仅 Dart TTL（无 settle） | Dart grant 后 600ms 未确认则丢 provisional | 幽灵 active 有界（≤600ms），但无法区分「已启动」与「超时回退」；若 Native 在 600ms 后才启动？Native 150ms 已 fallback；可保证不长期残留，但确认语义弱、诊断不足 | 作为兜底可，作为完整协议不足 |
| 无超时、Native 无限等 Dart | tap 等 Dart 回复 | Dart 挂起时 tap 永不播放，UX 不可接受 | 拒绝 |
| 两阶段 reserve/commit | Native 先 reserve，Dart 确认后 commit | 两次往返/复杂 | 拒绝 |
| **Provisional + Settle + TTL（采用）** | Dart 回 grant 但标记 provisional（不消费预算）；Native 单决策后发 `onClipRequestSettled{requestId,outcome}`（started/fallback）；Dart 按 requestId 匹配 promote/clear；TTL 600ms 到期转 Reconciliation（§4.10）；状态匹配 token 亦可 promote | 一次请求只有最终决策；迟到/重复 grant 不启动；fallback/超时不会留 active；channel 中断最多 provisional 600ms + 有限 reconciliation；budget timeout 不掩盖协议不一致 | **采用**（Rev.4.1 增补） |

### 4.6 P0-A：Dart 并发 `requestClip` 方案

**事实：** MethodChannel handler（`overlay_channel.dart:377-392`）在 root isolate 逐消息调用；Dart 单 isolate 内异步 handler 在 `await` 处可交错——请求 1 等待 `ensureStatus(80ms)` 或 `status()` 时，请求 2 可进入 handler 并先完成；若旧请求恢复后仍修改 runtime，则会影响新请求或生成幽灵 Provisional。Native broker 只忽略迟到 grant，**无法阻止 Dart 内部状态已被旧协程覆盖**。

| 方案 | 机制 | 评价 | 裁决 |
|---|---|---|---|
| 仅依赖 `lastSeenRequestId` | 每个 await 后仅比较 requestId | 请求 1 已通过入口检查后 await；请求 2 到达后请求 1 恢复仍满足自身校验，可创建旧 provisional | 不足 |
| 将所有 requestClip 串行队列 | 新请求排队等旧完成 | 旧请求完成会消耗 status 时间、产生旧 grant/状态；仍需丢弃过期，延迟最新 tap；队列还需取消/清理 | 不采用 |
| **操作代数 `requestSerial` + 同步 supersede（采用）** | 入口（结构合法且新 requestId）同步 `serial++`、清旧状态、记录 `_RequestOp`；每个 `await` 后与创建 Provisional 前检验 `op.serial==_serial && !disposed`；旧 op 一律返回 `{accept:false}` 且零状态修改；dispose 使 serial 失效；early settle 记录在 op | 简单、可证明、无队列延迟；旧协程物理上无法写入；可与 early settle/超时竞态组合 | **采用** |

### 4.7 P0-B：Provider 所有权与观察策略

| 方案 | 机制 | 问题 | 裁决 |
|---|---|---|---|
| Authority/Runtime Provider 内 `ref.watch` 业务状态 | 直接响应变化 | Riverpod 依赖失效会 `invalidateSelf` → runOnDispose → 重新 create：对象身份改变、timers/subscriptions 丢失或重复、Authority generation 重置 | 拒绝 |
| 用 `Notifier` 状态承载 runtime | Notifier `build` 可被依赖重建 | 同样受 watch 失效影响，且状态对象生命周期绑定重建；需额外保护 | 不采用 |
| **零动态 watch root Provider + 独立 binding Provider（采用）** | `runGenerationAuthorityProvider`/`overlayClipRuntimeProvider` 内部不 `watch` 任何动态状态（仅 `ref.read` 稳定依赖）；新增 `overlayClipBindingProvider` 用 `ref.listen<PetState/PetSignals/currentPetPackProvider>` 并把变化推给 authority/runtime；Bridge 仅负责首次读取与保活 | 所有对象身份稳定至 Container dispose；监听只安装一次；pack 变化由 listener 通知；无重建泄漏 | **采用** |

### 4.8 P0-C：Companion 接管策略比较（方案 A vs B）

| 维度 | 方案 A：接管即终止 tokenized clip | 方案 B：接管仅暂停、退出恢复 |
|---|---|---|
| Companion 渲染本质 | 代码事实：`retarget()` 在 companionView 非空时仅 `companionView.state(...)`；`startLoop/tick/drawStill` 全被 `companionGeometry` 拦截（`PetOverlay.kt:777,825,876,800`）；sprite reaction 不可见 | 同一事实：sprite reaction 在 Companion 期间被隐藏，退出后才重新可见 |
| 需要改动 | `startCompanion` 成功建立 renderer 后：`broker.reset(companion)`（pending fallback settle）、`player.endReaction()` 丢弃、`clips.reset()`、`publishStatus()`；`activeClipToken=null`、`companionRendering=true`、clock=false；退出 `stopCompanion` 照常 `stateKey=null; retarget(); drawStill()`，不恢复旧 reaction | 需在 Companion 期间保持 reaction 与 pending/retry 不推进，且状态字段须同时表达 `companionRendering=true`、`activeClipToken=t`、`clipClockRunning=false`；退出时恢复原 reaction 的 elapsed/pending，需保证 WebView 生命周期/fallback/窗口重建期间不丢失；Dart 需在 companion 期间保留 Active/预算冻结 |
| 状态语义一致性 | 简单：可见 surface 切换→旧 clip 终止；`companionRendering=true` 与 `activeClipToken=null` 一致；Dart 无条件清 Active/Provisional/Reconciliation | 需同时支持“非 Active 但 native token 仍非空”，否则 `activeClipToken!=null` + companion 与 §7.8 “companion 清 Active”冲突；退出恢复旧 tap 在 UX 上突兀（用户已看 WebView 交互） |
| 与 `onPoke` 关系 | Companion 期间 tap 只走 WebView `companionView.tap`，不会创建 tokenized；接管时已有旧 tap 直接丢弃最一致 | 旧 tap 在 WebView 退出后继续播放，与用户期间在 Companion 的交互无因果关系 |
| 失败/丢失路径 | status 丢失时 Dart Provisional TTL/Active budget/health query 或 token 消失清除；无幽灵；旧 clip 不恢复 | 需处理 Companion 意外崩溃/页面 reload/`companionFailed`/PAUSED/HIDDEN 全程保活；复杂且易残留 |
| **裁决** | **采用方案 A**：Companion 接管即终止 tokenized clip；**不发 CANCELLED/onClipDone**（静默，与 HIDDEN/removeWindows 一致）；退出不恢复旧 clip；后续 tap 新 requestId/新 token | 拒绝 |

**`companionRendering` 定义（冻结）：** 既有 status 字段但原实现仅在 `companionEndpoint != null` 时条件附带（`PetOverlay.kt:458-462`）；Rev.4.1 提升为**常驻必填字段**：类型 bool，默认 false，值 `companionView != null`，由 `PetOverlay.status()` 同一构造生成；**参与 statusVersion 内容变化判断**；查询 `status()` 与事件 `publishStatus()` 同源同版本；旧 Native 缺失该键→`hasClipStatusFields=false`（与其余四字段一起判定）→ 新 Dart 永不创建 Active/拒绝 grant。

### 4.9 P0-D：`settle(started)` 启动确认方案

| 方案 | 机制 | 问题 | 裁决 |
|---|---|---|---|
| 仅用活动预算/固定 wall timeout 清 | 等 budget 到期 | clock=false 不耗预算，Active 永不到期；固定 wall 违背 B4 且掩盖状态同步问题 | 拒绝 |
| 新版本 token 不匹配立即清（不查询） | 见更高版本无 token 就清 | 可能误清：grant 回调前主线程已发布的旧 status 事件（更高版本但无 token）延迟到达，若先清会打断真正开始的播放 | 需防误清 |
| **baselineStatusVersion + 启动确认状态机（采用）** | Active 记录 `startBaselineVersion`（Provisional 观测到的最新已应用版本）；仅版本严格更大的 status 参与判断：token 匹配→确认；token 不匹配→置 `startSuspect` 并立即显式 `status()` 核对（结果版本仍不匹配→清；匹配→确认；失败→继续）；1s 首次查询、500ms 重试、**最长 3s 未确认强制清除**（无 Channel） | 既避免旧事件误清，又不无限等待；有界诊断清晰 | **采用** |

### 4.10 P0-E：R60 双消息丢失策略

| 方案 | 机制 | 评价 | 裁决 |
|---|---|---|---|
| 方案二：明确接受降级 | TTL 到期直接 NoGrant，不跟踪；提高风险等级 | 无幽灵但 Native 可能仍在播放且不受 Dart 监督；预算/暂停恢复完全失效，诊断不可见 | 可作为极端兜底，但不作为首选 |
| **方案一：有限期 Reconciliation（采用）** | TTL 600ms 到期后进入 `Reconciliation`（非 Active、不耗预算、无 budget timer、不阻塞新请求）：记录 token/identity/baselineVersion，2s 窗口内每 500ms 显式查询 `status()`；接受新版本 status：token 匹配→转正 Active（`remaining=budgetMs` 从确认时起算，记录 `clip_reconcile_adopted`），token 不匹配（含 null）→退出（`clip_reconcile_absent`）；`onClipDone` 匹配 token/gen→清理（`clip_reconcile_done`）；windowEpoch/windowAttached/companion→退出；2s 到期→退出（`clip_reconcile_expired`） | 不产生幽灵 Active（状态本身非 Active）；资源有上限（最多约 4 次 status 查询 + 单 timer）；Native 仍播放时若通道恢复可被正确接管并恢复跟踪；若通道持续失效则有限退出并把 R60 作为残余风险如实保留 | **采用** |

### 4.11 Rev.4.2 五个 P0 的独立裁决

#### 4.11.1 P0-1：版本化 Status 合同与 `windowAttached`

**冲突事实：** 五字段（新增）合同没有把既有 `windowAttached` 纳入必填/类型/版本内容约束；而 §7.2 请求策略、§7.6 `clipClockRunning` 公式、§7.8 清状态都依赖它；Companion 激活时 `petView` 仍 attached（`windowAttached=true`）但 `companionRendering=true`；`showing` 又包含 `lastVisibility/capture`。若协议不明确，可产生“五字段齐全但 windowAttached 缺失默认 false / 与 showing 混用 / 变化不升版本”等不一致。

**唯一规则：**

1. **版本化状态合同 = 5 个新增字段 + 既有 `windowAttached`**，共 **6 个必验键**；`hasClipStatusFields` 要求六键全部存在且类型严格正确：`statusVersion:int≥0`、`windowEpoch:int≥0`、`activeClipToken:String?（键存在，null 合法）`、`clipClockRunning:bool`、`companionRendering:bool`、`windowAttached:bool`。任一缺失/类型错/为非 int（含浮点）/旧 Native → `false`，新 Dart 拒绝 grant；异常已有状态 fail-closed 清（无 Channel）。
2. `windowAttached` **定义沿用既有**：同一状态快照中 `petView != null && petView.isAttachedToWindow == true`；表示原始 overlay 窗口附着，不等同 `showing`（后者为旧 UI 字段，不进入 clip 合同）。Companion 接管时可 `windowAttached=true, companionRendering=true`（sprite 窗口被 companionGeometry 隐藏但窗口仍附着）；PAUSED/dimmed 可 `windowAttached=true, clipClockRunning=false`；HIDDEN/removeWindows 后 `windowAttached=false`。
3. **同源同版本：** `statusContent()` 统一计算全部字段（含 windowAttached）→ `currentStatus()` 负责版本递增与冻结快照；`status()` 查询与 `publishStatus()` 事件返回同一快照同一 `statusVersion`。任何字段变化（包括 windowAttached、companionRendering、accessibility 等既有字段）都改变内容 → 版本递增；同版本异内容仍为协议违规拒收（§7.6/§7.8）。
4. **时钟公式：** `clipClockRunning = activeClipToken != null && lastVisibility==SHOWN && windowAttached && looping && !dimmed && systemShown && companionRendering==false && animationsOn() && alive(petTicket)`（使用同一快照字段）。
5. **Dart 消费：** `clockForActive` 必须同时检查已解析快照的 `windowAttached==true && companionRendering==false && activeClipToken==token && clipClockRunning==true`；`requestClip` 策略要求 `windowAttached==true && companionRendering==false`；不得用 `showing` 推导。
6. **applyStatus 优先级：** 版本门控（低版本丢弃、同版本冲突拒收）→ 终止哨兵（任一 MAX）→ windowEpoch 增加 → `windowAttached==false` 清 → `companionRendering==true` 清 → token/clock 状态机。
7. **责任：** Native 负责六键生成/版本/同一快照与发布触发（S8）；Dart 负责六键严格解析/`hasClipStatusFields`/派生与版本应用（S4/S5/S8）。
8. **测试：** P20 六键样本（新增 P29 缺 windowAttached/错误类型）；T37/T38/T51/T52/T54 更新；S4 解析测试 + S8 真值表/版本测试。

#### 4.11.2 P0-2：stale malformed `requestClip` 不得清除更新状态

**问题：** Rev.4.1 中 malformed 分支无条件 `_supersedeAll()`；若一条旧请求（requestId 已被后来请求超过）以 malformed 形式迟到/重放，会清掉当前新请求的 Provisional/Active/Reconciliation。

**唯一规则（三段式，先探针后变更）：**

1. **stale 探针（先于任何状态修改，纯解析）：**
   - 入参是 Map 且 `requestId` 是严格 int 且 `1 <= id <= Long.MAX_VALUE` 且 `id <= _lastSeenRequestId` → **stale**（即使其余字段 malformed）。**零状态修改**（不动 op/serial/timers/provisional/active/reconcile/lastSeen），返回 success `{accept:false}`（不抛 error，避免触发旧请求 fallback 影响当前 Native 状态；当前 pending 不可能拥有旧 id，Native 回调即使到达也会被 broker 忽略）。
   - 无法取得合法整数 requestId（缺失/类型错/0/负/越界/入参非 Map）→ **无法证明更新**：不改任何状态/timers/serial/lastSeen，抛 `PlatformException('invalid_clip_request')`（error envelope）。若它恰是 Native 当前 pending（仅协议 bug/异常构建可能），Native 会 fallback tokenless 并覆盖旧 reaction；Dart 旧状态由随后新版本 status（activeClipToken null）或启动确认/Reconcile/TTL 收敛，不会因迟到损坏消息清掉新状态。
2. **新候选结构校验：** `id > _lastSeenRequestId`（合法整数）→ 它是可证明的新请求；执行完整结构与范围校验：
   - 合法 → 合法新请求：`serial++`、同步 supersede 清旧 op/provisional/active/reconcile+timers、`lastSeen=id`、创建 `_RequestOp`（§7.12）。
   - 非法 → **唯一允许因 malformed 清旧的路径**：`serial++`、清旧 op/provisional/active/reconcile+timers、`lastSeen=id`（记住已见 id，防重放），抛 `invalid_clip_request` error envelope。Native broker 收到 error → `finishFallback`（settle fallback + tokenless 覆盖旧 reaction，0 cancelled），Dart 已无旧状态，两端一致（P1-A）。
3. **后续：** Native 把 malformed 新请求 fallback tokenless；旧 `onClipDone` token 不匹配忽略；新请求重新从 0 开始。
4. **责任：** Dart 解析与状态分类（S5）；Native 只负责对 error envelope 执行既有 `finishFallback`（S6，不改）。
5. **测试：** P03–P06/P09/P21/P29/P30/P31；T53（新增 stale malformed、unproven malformed 子例）、T49（并发与 stale 交错）。 

#### 4.11.3 P0-3：Provider 初始化、`ref.listen` 与初始快照

**依据：** Riverpod 3.4.3 `Provider` 默认 non-autoDispose 但 `ref.watch` 依赖失效会重建；`ref.listen` 默认 `fireImmediately=false`；`Provider` 内 `ref.listen` 随 Provider dispose 自动移除；`PetPack` 无 `==`，新对象 identity 变化。必须冻结顺序，避免：listener 晚装漏首变更、fireImmediately 重复回调、初始 pack 读取触发 onPackChanged 清状态、初始 status 查询与事件乱序、通道 handler 晚装丢请求。

**唯一初始化协议（同步段无 await）：**

- **Runtime Provider 创建（`overlayClipRuntimeProvider`，零 watch）：**
  1. 读取稳定依赖 `channel = ref.read(petOverlayChannelProvider)`、`authority = ref.read(runGenerationAuthorityProvider)`；构造 `runtime`，`packReader = () => ref.read(currentPetPackProvider)`。
  2. **先注册 `ref.onDispose(runtime.dispose)`**。
  3. **同步安装 channel 集成**：`channel.setClipRequestHandler(runtime.handleRequest)`、`channel.setClipSettledHandler(runtime.handleSettled)`、订阅 `clipDoneEvents`/`statusChanges`（触发 `_listen` 一次）；保存订阅以便 dispose 取消。
  4. 标记 `_initialized=true`；`unawaited(runtime.startInitialStatusQuery())` 发起**单次**初始 `status()`（包 500ms 超时；加入 `_inFlightStatus` 复用），不阻塞 provider 构造。
  5. 返回 runtime。
- **Binding Provider 创建（`overlayClipBindingProvider`，零 watch）：**
  1. `runtime = ref.read(overlayClipRuntimeProvider)`（确保 runtime/channel 已同步初始化）、`authority = ref.read(runGenerationAuthorityProvider)`。
  2. **先安装 `ref.listen`（全部 `fireImmediately:false`，不产生回调）**：`ref.listen<PetState>(petStateProvider, ...)`、`ref.listen<PetSignals>(petSignalsProvider, ...)`、`ref.listen<PetPack?>(currentPetPackProvider, ...)`。
  3. **紧接着同步读取初值**：`state=ref.read(petStateProvider); signals=ref.read(petSignalsProvider); authority.observe(state.target, signals.runs); runtime.observeBusinessSnapshot(...)`；读取 `initialPack=ref.read(currentPetPackProvider)` 设为 `_packBaseline`（**仅记录，不调用 onPackChanged、不清状态**）。
  4. 此后回调：PetState/PetSignals 回调统一 `final s=ref.read(petStateProvider); final g=ref.read(petSignalsProvider); authority.observe(s.target, g.runs);`（幂等，不依赖闭包旧值）；pack 回调仅当 `!identical(prev,next)` 且 `next != _packBaseline` 时执行 `_packBaseline=next; runtime.onPackChanged(next)`。
  5. 因 Dart 单 isolate 同步初始化，步骤 2→3 之间不可能插入业务变更；步骤 3 后任何变化都会触发已安装 listener；`observe` 对相同 key 幂等，故无漏无重。
- **Bridge Widget：** `ref.watch(overlayClipBindingProvider)` 仅首读/保活；不拥有/不 dispose runtime。若 Bridge 从未挂载且 Native 发 `requestClip`：channel handler 未安装 → 无 handler/notImplemented → Native tokenless fallback；无状态；Bridge 挂载后按上述顺序初始化。
- **初始 status 乱序：** 初始查询与事件共用 `applyStatus` 版本排序；事件版本高则查询结果旧版本丢弃；查询延迟在 500ms 超时后计失败，不影响后续事件。
- **dispose 并发：** runtime dispose 同步置 disposed、注销自己的 handler（校验 handler 身份）、取消订阅/timers/serial++；若初始查询随后返回，applyStatus 见 disposed 直接忽略。
- **测试：** T54 增加初始化顺序子例（预置 PetState/Signals/Pack 后创建 Bridge：observe 恰一次、初始 pack 不清状态不递增 packGeneration；挂载后立即变更 PetState/Signals 均可观察；pack 变更恰通知一次；初始 status 查询晚于事件被丢弃；创建后立刻 requestClip handler 已可用；dispose 后初始查询返回零回写）；T39/T40 复用；S5。

#### 4.11.4 P0-4：`settle(started)` / 启动确认 / Reconciliation 交界

**唯一规则：**

1. **Provisional TTL 与 settle 的同刻竞争：** TTL 定时器与 settle 回调都在 Dart 单线程事件循环。TTL 先执行 → 状态变 Reconciliation（取消 TTL、启动 Reconcile 查询/截止）；随后到达的匹配 `settle(started)` **仍有效**：promote Active（`startConfirmed=false`、`startBaselineVersion=latestApplied`、剩余=budgetMs、启动启动确认定时 1s/500ms/3s，取消 Reconciliation timers，诊断 `clip_settle_after_ttl`）。若 settle 先执行 → Active unconfirmed 且取消 TTL；旧 TTL 回调因 serial/状态不匹配被丢弃。两者最终都收敛到同一 Active unconfirmed（无论顺序）。
2. **Reconciliation 收到匹配 settle：** `started` → 按上条 promote Active unconfirmed；`fallback` → 立即退出 Reconciliation→NoGrant（取消 timers，诊断 `clip_reconcile_settled_fallback`）；其他 requestId/outcome 静默忽略。
3. **Active 收到 settle：** `started` 匹配当前 Active（unconfirmed/confirmed）→ 幂等忽略，**不重置**启动定时/预算/remaining；`fallback` 匹配当前 Active 且 requestId/token 均匹配（异常乱序防御）→ 清 Active+timers（诊断 `native_clip_settled_fallback`），随后若 Native 仍在播放会由 onClipDone/status；不匹配忽略。
4. **启动确认与 Reconciliation 互斥：** Active unconfirmed 不再持有 Reconcile state；进入 Active 时取消所有 Reconcile timers；进入 Reconciliation 时取消 TTL/旧 op timers。启动确认中收到 status 新版本匹配→confirmed=true 并取消启动定时；新版本不匹配→suspect+立即显式查询（单 in-flight 复用/500ms 超时）；查询仍不匹配→清 Active；3s 上限硬清；`onClipDone` 匹配直接清；terminal/epoch/window/companion/pack 按 §8.2 清。
5. **状态清除优先级（status 同快照多条件）：** 终止哨兵 → windowEpoch↑ → windowAttached=false → companionRendering=true → token 匹配/消失/clock；任一步清状态后不再执行后续 timer/预算动作，所有清除幂等。
6. **测试：** T33（fallback/timeout）、T50（启动确认查询/3s）、T56（TTL→Reconcile→迟到 started 转正 unconfirmed、迟到 fallback 退出、查询成功 adopt/absent/done/expired、查询超时与硬截止）；S5/S9。

#### 4.11.5 P0-5：饱和终止哨兵与现有 Active 清理

**问题：** Rev.4.1 “到 MAX 不改内容不发新 status”与 Dart 靠收到 MAX 清理矛盾；已有 Active 可能等不到事件。

**唯一规则（MAX/MAX 终止哨兵）：**

1. 正常业务快照的 `statusVersion` 与 `windowEpoch` 只使用 `0 .. Long.MAX_VALUE-1`；**`Long.MAX_VALUE` 保留为终止饱和哨兵值**，正常内容变化绝不产生。
2. **触发：** 当 `statusContent()` 需要递增版本而当前 `statusVersion == MAX-1`，或 `removeWindows()` 需要递增 epoch 而当前 `windowEpoch == MAX-1`（或防御性地任一已为 MAX 仍需变化）→ Native 进入终态饱和（`statusSaturated=true`）。
3. **Native 终止序列（主线程原子，幂等）：**
   a. broker 禁用：`saturated=true`；若 Pending 则取消 timer、RESOLVED(fallback)、best-effort settle fallback；此后不再调用 Listener.requestClip/grant，不接受新 tokenized。
   b. 安全清理现有 clip/surface：`player.endReaction()` 丢弃（无 onClipDone/CANCELLED）、`clips.reset()`、`stopCompanion(restorePixels=false)`、`stopLoop()`、`windows.retire()`/移除窗口（避免再走会递归递增 epoch 的普通 removeWindows；`evaludate()` 后续若仍 SHOWN 在饱和态不得重新 attach/request）；`activeClipToken=null`、`clipClockRunning=false`、`companionRendering=false`、`windowAttached=false`。
   c. 构建并冻结终止快照：`statusVersion=Long.MAX_VALUE`、`windowEpoch=Long.MAX_VALUE`、`activeClipToken=null`、`clipClockRunning=false`、`companionRendering=false`、`windowAttached=false`、`showing=false` 及其余现有字段实际值（此后不再变化）。`status()` 永远返回该快照（同版本同内容）；若 listener/producer 存在则发送该快照一次。
   d. 饱和后仅保留无 tokenized 的旧基础行为（窗口已移除，直至进程重启；不再接受 tokenized；绝不回绕为 0）。
4. **Dart 处理：** 在 `applyStatus` 版本逻辑之前识别 **任一 `statusVersion==MAX` 或 `windowEpoch==MAX`（以六键可解析为前提）→ 终止哨兵**：立即清 Provisional/Active/Reconciliation+全部 timers；`_saturated=true`；记录 lastApplied=MAX；此后所有 `requestClip` 返回 `{accept:false}`（若通道仍可达）；忽略后续同 MAX 快照（幂等，不报冲突死循环）；诊断 `status_saturated`/`window_epoch_saturated`。事件丢失时，下一次 `status()` 查询（健康查询/启动确认/Reconcile 查询，均返回终止快照）同样触发清理；若连线彻底失败，既有预算/健康 grace 仍兜底，但不再依赖预算作为主清理。
5. **责任：** Native `ClipStatusPolicy`/PetOverlay 生成/发送/保存终止快照（S8）；Dart 识别/清理/饱和只读（S5 基本解析 + S8/S9 行为）；两端都不回绕。
6. **测试：** P28（终止快照）、T55（已有 Active + 版本/epoch 到 MAX-1 触发；事件收到/事件丢失仅查询/查询失败兜底三路径均清、无 Ghost、后续 tap tokenless、不溢出）；S8/S9/S10。

### 4.12 Rev.4.2 P1 一次性核实结论（不扩张审计）

| # | P1 项 | 结论 | 明确规则/证据 | 处置 |
|---|---|---|---|---|
| P1-1 | Broker Pending 替换、timeout、迟到 callback | **设计已覆盖，S6 实施验证** | 同一主线程执行顺序决定：timeout 先到→RESOLVED(fallback)，迟到 grant id 不匹配/非 Pending 被忽略；grant 先到→取消 timer，后续 timeout 不触发；begin 替换旧 Pending 先 settle fallback+取消旧 timer+新 id；旧回调忽略（§8.1） | 无需新架构决策；T25/T34–T36 |
| P1-2 | Companion 正常/失败接管、detach、退出竞态 | **设计修订已明确，S7/S11 验证** | 正常接管顺序重排：几何/构造 renderer 成功后才 stopLoop+broker.reset(companion)+endReaction 丢弃+clips.reset+赋值 companionView+publishStatus；失败（geometry null/构造异常/companionAllowed 变 false）不终止 clip、不发布 companion=true、恢复/保持 loop，交由 companionFailed 既有 fallback/removeWindows 或 evaluate；detach 顺序不变（forwarder null→detachProducer token gate→resetProducer/removeWindows）；退出不恢复旧 clip（§6.5/§8.1/§8.3） | 设计修订已落入 S7；T16/T17/T51 + S11 真机 |
| P1-3 | TokenSequence/requestId 作用域与生命周期 | **设计已冻结** | 见 §7.18：TokenSequence runtimeInstance 静态+seq 每 runtime；requestId 进程内 PetOverlay broker 作用域，reset/removeWindows/reload/detach 不重置，仅进程重启归零；Dart lastSeen 属 runtime 生命周期，重建归零可接受新 Native id；溢出均 fail-closed | 无需修改；T46/T47/T55 |
| P1-4 | 双 Engine 旧异步任务污染新实例 | **设计/源码已确认，S10 验证** | `detachProducer(oldToken)` 校验 token（`PetOverlay.kt:288-292`），迟到旧 detach 不能清新 listener；broker 单例 reset 清 pending/timer；旧 Plugin handler/forwarder 置空；旧 Dart runtime disposed/serial；迟到 reply requestId 不匹配新 pending 被忽略（§8.4） | 实施阶段双 Engine 测试；T16/T29/T45 |
| P1-5 | pack reload、pack listener 与 windowEpoch 协作 | **设计已冻结** | binding 初始 pack 仅记基线不触发；后续 `next!=prev` 才 `onPackChanged`：清状态+`_packGeneration++`，in-flight op 因 packGeneration 变化失败；windowEpoch 独立生效；先到先清后到幂等；同 packId reload 即使 listener 未触发由 epoch 清（§7.13/§7.17） | S5/S7/S8；T23/T42/T54 |
| P1-6 | `duration + 2500ms` 与 pending grace、启动确认关系 | **设计已量化** | §7.16：pending 19×100=1900ms+调度余量覆盖于 2000ms grace；500ms delivery slack；budget=duration+2500 覆盖 Native 播放+pending 重试+状态/事件延迟；启动确认最多 3s 且期间不耗预算，之后满预算 → 最坏保留 3s+budget；Reconcile 最坏 2.6s+budget；均有 onClipDone/status 提前清 | 无需改算法；T12/T27/T50/T56 |
| P1-7 | Reconciliation 查询次数/单次超时/退出期限 | **设计已量化** | §7.9/§7.11：显式 status 统一单 in-flight、每次 500ms 超时；Reconcile 固定 t=0/500/1000/1500 最多 4 次查询，t=2000 硬截止取消/作废迟到回复；Startup 固定 t=1000/1500/2000/2500 最多 4 次查询，t=3000 硬清；迟到结果因 serial/state 不匹配忽略 | 实施 S4/S5/S9；T50/T56 |
| P1-8 | T01–T56 是否覆盖上述行为 | **已覆盖（更新后）** | §12.2 更新 T23/T33/T37/T38/T42/T49–T56 等，56 项保持；覆盖映射见 §12.3；P01–P31 样本同步 | 无需增加 T 编号；S5–S10 落位 |


---

## 5. 最终推荐架构与职责边界（Rev.4.2）

### 5.1 架构图

```text
                 ┌────────────────────────── Flutter App (Dart) ──────────────────────────┐
                 │ PetState / PetMood / PetSignals / currentPetPack （冻结，只读来源）        │
                 │        │ target/runs/pack（只读）                                         │
                 │        ▼                                                               │
                 │  overlayClipBindingProvider (root, 无 watch；ref.listen + ref.read 同步) │
                 │        │ observe(target,runs)                  │ onPackChanged(pack)     │
                 │        ▼                                       ▼                        │
                 │  runGenerationAuthorityProvider          overlayClipRuntimeProvider      │
                 │  (root, zero-watch, stable instance)     (root, zero-watch, stable)     │
                 │   - generation>=1 / key / saturated       - RequestOp(serial, requestId)│
                 │                                           - Provisional / Active        │
                 │                                           - Reconciliation (2s, 500ms)  │
                 │                                           - startup confirm / status    │
                 │                                           - timers (serial-checked)     │
                 │        │   ▲                                   ▲                        │
                 │        ▼   │                                   │                        │
                 │  petOverlayChannelProvider (plain Provider, no dispose, _listen once)   │
                 │   onClipDone / requestClip(serial guard in runtime) / onClipRequestSettled
                 │   statusChanges / status() / push / clipClock from 5-field status       │
                 └────────|────────────────────────────────────┼────────────────────────┘
                          │ requestClip (Native→Dart)  │ grant reply / settle (same channel)
                          ▼                             │
        ┌──────────── Native Android Overlay (PetOverlay / Plugin) ──────────────────────┐
        │ ClipRequestBroker: IDLE / PENDING(reqId,150ms) / RESOLVED(lastOutcome)           │
        │   valid grant → playReaction(anim, loop=false, ActiveClip) → publishStatus()    │
        │                 → send onClipRequestSettled(started)                            │
        │   reject/error/notImpl/null/nonMap/timeout → settle(fallback) → tokenless play  │
        │   播放状态独立由 FrameClock.reacting/reactionClip 表示，broker 相位不等于 Playing  │
        │ FrameClock: reactionClip / reactionLoops / still；getter: tokenizedClipToken    │
        │ Coordinator: pending/base retries；onClipCleared→publishStatus                  │
        │ Companion takeover (方案A): broker.reset + endReaction 丢弃 + clips.reset +     │
        │   publishStatus(activeClipToken=null, companionRendering=true)                  │
        │ status(): statusVersion, windowEpoch, activeClipToken, clipClockRunning,         │
        │           companionRendering, windowAttached（六键合同；同快照同版本；MAX 终止哨兵）│
        └─────────────────────────────────────────────────────────────────────────────────┘
Flutter PetStage（冻结）：只读 PetState + 本地 reaction；不订阅 onClipDone，不共享 clipToken。
WebView Companion：独立 surface；接管时终止 tokenized clip（不恢复、不 CANCELLED）；tap 只进 WebView。
```

### 5.2 原则

1. **单一身份所有权：** 仅 Dart `OverlayClipRuntime` 创建 `ClipTokenSequence` 值，并读取 `RunGenerationAuthority`；Native 只保存/比较/回传，不生成身份。
2. **授权先于播放且双确认：** Dart grant 只是 provisional；Native 通过 `settle(started)` 或 status `activeClipToken` 匹配成为 Active；Active 还必须经过启动确认（是否 settle 驱动）才成立预算时钟；任何失败/超时/旧版本回退 tokenless，不混入状态机。
3. **单 surface 单 lane：** Native Overlay 唯一 active lane；`PetStage` 独立保留；Companion 接管即终止 tokenized clip（方案 A），退出不恢复；不共享 clipToken。
4. **暂停/销毁分离：** PAUSED/still/dimmed → 暂停预算不清理；HIDDEN/removeWindows/Engine detach/reload/Companion 接管 → 静默销毁 + status epoch/token/companion/window 清理；不假设一定发 CANCELLED；非法请求 fallback 也按“新 tap 覆盖旧 clip”清旧状态。
5. **证明分层：** JVM/Dart fake/MethodChannel/instrumentation/真机证据不可互替；`SUCCESS_ENVELOPE` 不代表消费或 UI。
6. **并发与所有权可证明：** 每个异步请求操作有代数身份，每个 `await` 后与写入前复核；Runtime/Authority 零动态 watch，所有跨 Provider 观察经独立 binding Provider；所有 timer 带 serial 与状态身份复核。

### 5.3 解冻申请（U1–U4；必须单独批准）

| 编号 | 范围 | 理由/新增（相对 Rev.4） | 风险 | 批准条件 |
|---|---|---|---|---|
| **U1 Native E3 扩展** | `PetOverlay.kt`、`PetOverlayPlugin.kt`、`FrameClock.kt`（只读 getter）、`ClipFrameCoordinator.kt`（Host.onClipCleared 默认回调）、新增 `ClipRequestBroker.kt`、新增 `ClipStatusPolicy.kt`（纯 Kotlin 状态派生/版本计数）、`ClipEventForwarder.kt`/`ClipChannelSender.kt`（枚举更名/settle 发送）、对应 Kotlin 测试 | B1 requestClip/settle/broker（含异常回复统一 fallback、requestId 上限）；B4 **六键 status 合同**（五字段+`windowAttached` 必填 bool 同快照；statusVersion/windowEpoch 正常 0..MAX-1、MAX/MAX 终止哨兵安全清理；clock 含同快照 windowAttached/alive）与 publish 触发；B5 same-packId `windowEpoch`/reset/**Companion 接管终止**；B6 命名 | 触及 Native 手势/主线程/Channel；必须保持 tokenless 旧路径、pending/base 语义、Companion 旧页面行为不变 | 保留 R6 N1–N38/283 tests；新增 broker/status 派生/clock/sender 测试；不改 Manifest/Service/OverlayPolicy 语义/PetPush/CompanionFloat*；单独提交/可 revert |
| **U2 Dart Channel/Bridge 与 Stage4 runtime** | `overlay_channel.dart`、`pet_overlay_bridge.dart`；新增 `clip_done.dart`、`clip_identity.dart`、`run_generation.dart`、`overlay_clip_runtime.dart`、**`overlay_clip_binding.dart`** 等；对应测试及 `fake_overlay_native.dart` helper | 接收/请求/settle/status **六键（五字段+windowAttached）**解析与 runtime；**requestSerial/三段式 malformed/after-await guard/early settle/Reconciliation/启动确认/终止哨兵**；零 watch root Provider + binding Provider 先 listen→sync read→pack baseline；只读观察 `PetState`/`PetSignals`/`PetPack` | 修改既有 Channel/Bridge；不得改业务模块/展示层 | 不改 `PetStage`/`PetState`/`PetMood`/`PetSignals`/`PetPack`/`PetVisual` 文件；442 回归；独立提交 |
| **U3 文档收尾** | `DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`、历史文档标注 | S13 同步 Rev.4.2 协议/六键/三段式 malformed/初始化/边界/Companion 失败/终止哨兵/风险（含修正 Rev.4/4.1 旧表述） | 文档与代码一致性 | 代码验收后更新；不夸大完成状态 |
| **U4 可选注释** | `pet_visual.dart:7` 单行过时注释 | B8 | 触碰冻结解析文件 | 非阻塞；默认不改 |

未获 U1/U2 批准：**不进入编码、不启动 S3、不改 Native**。禁止：第二 MethodChannel、TIMEOUT Channel 事件、`reactionToken`、`presentationRevision`、P1–P7 cherry-pick、Phase 0/1、PetStage/Phase1/业务模块/Manifest/Service/CI 改动。

---

## 6. 组件职责与完整时序

### 6.1 组件职责表

| 组件 | 层 | 持有/职责 | 依赖（只读/调用） | 生命周期/清理 |
|---|---|---|---|---|
| `runGenerationAuthorityProvider` / `RunGenerationAuthority` | Dart（root Provider，**零 watch**） | 当前 generation、`RunInstanceKey?`、`saturated`；`observe(target,runs)` 与 `current` | 无动态 Provider 依赖；输入由 binding Provider 传入 | ProviderContainer 拥有；widget/Bridge 重建/业务变化不重建；容器销毁丢弃；无 timer |
| `overlayClipBindingProvider`（新增） | Dart（root Provider，无 watch） | 初始化同步一次 `observe`；`ref.listen<PetState>` / `ref.listen<PetSignals>` 更新 authority；`ref.listen<PetPack?>(currentPetPackProvider)` → `runtime.onPackChanged`；无自身状态/资源 | `ref.read` authority/runtime；`ref.listen` 业务 Provider | 非 autoDispose；Container 销毁时自动移除 listener；Bridge 卸载不销毁；监听只安装一次 |
| `ClipTokenSequence` | Dart（root runtime 持有） | runtime 实例前缀（进程静态 int）+ 单调序号；`tryNext()` | 无 | 同 runtime；overflow fail-closed；不复用 |
| `overlayClipRuntimeProvider` / `OverlayClipRuntime` | Dart（root Provider，**零 watch**，non-autoDispose） | 当前 `_RequestOp(serial,requestId)`、Provisional/Active/Reconciliation/NoGrant、identity、budget、TTL、启动确认、status 应用/冲突拒绝、health query、幂等/清理；唯一 overlay active lane | Channel（stream/handler/status）、Authority（ref.read 取得）、`PackReader`（`() => ref.read(currentPetPackProvider)`） | ProviderContainer 拥有；`ref.onDispose` cancel 全部 timers/subscriptions、清状态、注销 request handler；Bridge 卸载不销毁；dispose 后异步回调 no-op |
| `PetOverlayChannel`（扩展） | Dart（root plain Provider） | 现有 push/status/actions；新增 `clipDoneEvents` Stream（严格解析/error）、`requestClip`、`onClipRequestSettled` handler 分发、status 查询与**六键（五字段+windowAttached 必填）**解析/单 in-flight 超时 helper；requestClip handler null 时显式返回 `{accept:false}` | MethodChannel `dsh/pet_overlay` | 无 dispose；`_listen` 安装一次；runtime 注册/注销自己的 handler 槽；不得卸载全局 method handler |
| `PetOverlayBridge`（扩展 widget） | Dart（现有 Bridge） | 继续推 `PetState`；`ref.watch(overlayClipBindingProvider)` 首读触发 runtime/binding 创建；不拥有/不销毁 runtime | Channel、binding Provider、`petStateProvider` | widget unmount 仅清 voiceFallback；runtime/binding 由 Container 保留 |
| `PetStage`（冻结） | Dart | App 内宠物旧渲染/本地 reaction | PetState/PetPack/本地 timer | 不改；不订阅 clip 事件 |
| `ClipRequestBroker` | Native（U1） | `IDLE/PENDING/RESOLVED` 相位、requestId 单调（>0，MAX 不再分配）、单 pending、150ms 超时、严格 grant 校验、exactly-once decision、settle 发送、`reset(reason)`；**不表示 Playing**（播放由 FrameClock 表示） | Listener `requestClip`/`sendClipSettled`、主线程调度/clock（可注入） | removeWindows/reload/detach/companion reset；无 timer 泄漏；requestId 溢出后停止 tokenized |
| `PetOverlay`（U1） | Native | `onPoke` 接 broker；`playReaction(anim,loop,clip)`；同 packId reload/reset `windowEpoch`；**Companion 接管终止 tokenized**；`status()` 六键合同与 publish 触发（同一快照/版本/终止哨兵）；`removeWindows` 清 broker/clip/epoch；drag 保持 tokenless | FrameClock/Coordinator/Sprites/Broker/Companion | 现有单例；detach 清 producer/listener |
| `PetOverlayPlugin`（U1） | Native | Listener `requestClip`→Channel；`onClipRequestSettled` 发送（经统一 sender/专用方法）；ownsProducer；detach 顺序保持 | MethodChannel、PetOverlay | 现有 attach/detach |
| `FrameClock`/`ClipFrameCoordinator`/`ClipEventForwarder`/`ClipChannelSender` | Native（R6 已有；U1 小改） | 只读 getter（`tokenizedClipToken`/`hasTokenizedOneShot`）；Host `onClipCleared` 默认回调；枚举更名/settle 发送；不改变 pending/base 时序/7 guard | ActiveClip/ClipEnd | 不改变旧时序 |
| `ClipStatusPolicy`（U1 新增纯 Kotlin） | Native（U1） | 从标志集合派生 `activeClipToken/clipClockRunning/companionRendering`；`MonotonicVersion`/`MonotonicEpoch` 不溢出计数器（到 MAX 后饱和并报告饱和，不环绕） | 无 Android 依赖 | 可 JVM 真值表/溢出测试；由 PetOverlay 使用 |
| `PetState`/`PetMood`/`PetSignals`/`PetStage`/`PetVisual`/`PetPack` | Dart（冻结） | 业务/App内展示/包解析 | — | 一行不改（U4 可选注释除外）；runtime 只读观察，禁止写 |

### 6.2 关键时序（含 P0-3/P0-4/P0-5）

**A. 单次 Tap 自然结束（新 Native + 新 Dart）**

```text
onPoke → 若 companionView != null → companionView.tap(x,y)（不请求身份）；否则：
→ 选 animation = pack.reaction(kind, Random)；若 null 直接 return（旧行为）
→ ClipRequestBroker.begin(kind, animation, durationMs): requestId 若<MAX 则 ++（MAX 时不再发请求，诊断+tokenless 一次）；Pending，150ms timer
→ Plugin.Listener.requestClip(requestId, kind, animation, durationMs)
→ Dart _listen('requestClip') → Runtime.handleRequest:
    1) 若 disposed → 返回 {accept:false}（若 handler 尚在）
    2) 三段式：stale 探针（Map 且 requestId 严格 int 1..MAX 且 <=lastSeen）→ 零修改返回 {accept:false}（无论其余 malformed）
       若 requestId 合法且 >lastSeen：完整校验；非法 → serial++/清旧/timers/lastSeen=id/抛 invalid_clip_request；合法→合法新请求
       若 requestId 缺失/非 int/0/负/越界/非 Map（不可证明更新）→ 零修改/不清旧/不改 lastSeen，仅抛 invalid_clip_request
    3) 合法新请求：serial++；同步清旧状态/timers；lastSeen=requestId；创建 _RequestOp(serial,requestId,...,baselineStatusVersion,packGeneration)
       ensureStatus(80ms)（复用 in-flight 查询）；每个 await 后检查 op 是否仍 current 且 !disposed
    5) 非 current → {accept:false}；op.earlyOutcome==fallback → 清 op/NoGrant → {accept:false}
    6) 策略检查：status 六键（五字段+windowAttached）可用/latestStatus 可用/windowAttached==true/companionRendering!=true/pack 匹配/durationMs 匹配/packGeneration 未变/authority 不饱和/token tryNext 成功
    7) 通过：再次确认 op 仍 current → 创建 Provisional{requestId, identity(token,gen), durationMs, budgetMs, ttl=600ms, baselineStatusVersion=max(latestApplied)} → 回 grant
      拒绝：NoGrant → 回 {accept:false}
→ Native broker reply 回调：
    not current Pending(requestId) → 完全忽略（迟到/重复/旧请求）
    异常回复（error envelope/notImplemented/null/非Map/错Map/非法grant/{accept:false}）→ finishFallback
    valid grant 且 alive(ticket)/loaded/packKey 未变/animation+durationMs 仍匹配/!companion →
      playReaction(anim, loop=false, clip=ActiveClip)   // player.react 覆盖旧 reaction
      publishStatus()                                    // activeClipToken=t, clipClockRunning 按公式, statusVersion++
      send onClipRequestSettled{requestId,outcome:"started"}
      broker → RESOLVED(started)（之后该 id 永久忽略）
→ FrameClock 播放到末帧 → pending → Coordinator show 成功 → confirmShown(NATURAL) → onClipDone
→ Dart onClipDone gen→token 匹配 active/provisional/reconcile → 清状态/timers
```

**B. 150ms 超时竞态（P0-3/early settle）**

```text
Dart 收到 request → 已创建 Provisional（非 Active；不耗预算）→ 回复 grant（可能晚于 150ms 才到）
Native 150ms 到期 resolve:
  → broker RESOLVED(fallback)；send onClipRequestSettled{id,"fallback"} best effort；
  → 窗口/包/ticket 有效且 !companion：playReaction(anim,false,clip=null) tokenless 一次（覆盖旧 reaction）
  → 迟到 grant 到达：requestId 不匹配/相位非 Pending → 完全忽略，不启动 tokenized
Dart 收到 fallback settle：若匹配 Provisional → 丢弃；若匹配 in-flight op（Native 比 Dart 回复更早落定）
  → op.earlyOutcome=fallback；后续恢复时不再创建 Provisional，返回 {accept:false}
若 settle 丢失 → Provisional TTL 600ms 到期 → Reconciliation（§4.10，2s 查询）→ 无长期 active、无预算泄漏
若 Native 在超时前已 started 但 status 也丢失 → TTL→Reconciliation；查询见 token 则转正 Active，否则退出
```

**C. Tap 替换、Drag 取消与非法请求（P1-A）**

```text
Tap 替换 tap：tap2 requestClip 到达 Dart → 先清旧 active/provisional/reconcile/timers → 新 op/provisional；
  Native tap2 grant → playReaction(新 anim, false, 新 ActiveClip) 覆盖旧 reaction（不调 endReaction）
  → cancelled 数量 = 0；新 natural 一次；旧事件 token 不匹配忽略
Drag 打断 tap：onDragStart → dragReactions.begin：
  cancelAndPublish() → cancelReaction(notify=true) → player.endReaction() 返回 CANCELLED → onClipDone(cancelled) 恰好 1 次
  startDragReaction() → react("drag", loop=true, random=false, clip=null) tokenless；无 requestClip
onDragEnd/onDragCancel → dragReactions.end/cancel → endReaction() 返回 null → 0 事件
HIDDEN/removeWindows → endReaction 丢弃 + clips.reset + windowEpoch++ → 0 CANCELLED
Malformed requestClip（旧 active t1 存在；Rev.4.2 三段式）：
  A) stale（requestId 合法且 <=lastSeen，其余字段 malformed）：
     Dart 零修改（t1/op/timers/lastSeen 不变）→ 返回 {accept:false}；Native 当前 pending 非此旧 id → 忽略，无 fallback
  B) 新候选（requestId 合法且 >lastSeen）malformed：
     Dart serial++ → 同步清 t1/timers → lastSeen=id → 抛 invalid_clip_request error；Native finishFallback:
       settle(fallback) + tokenless play（覆盖旧 t1 reaction）→ 0 CANCELLED；publishStatus(activeToken=null, version++)
     → Dart 无旧 active；旧 onClipDone(t1) 迟到不匹配忽略；无幽灵
  C) 不可证明（requestId 缺失/非 int/0/负/越界/非 Map）：
     Dart 零状态修改 → 抛 invalid_clip_request；若为当前 pending（异常构建）Native fallback tokenless；
     Dart 旧 t1 由后续 status v↑ activeToken null / 启动确认 / TTL/Reconcile 收敛；绝不因损坏/过期消息清更新状态
```

**D. 暂停/恢复/销毁/重载/Companion（P0-1/P1-2/P0-C）**

```text
PAUSED (screen off): evaluate → stopLoop(); 窗口/reaction 保留; status: activeClipToken=t, clipClockRunning=false, windowEpoch 不变
  → Dart 暂停预算（remaining 保存），保留 Active
still (reduceMotion / system animator off): animationsOn=false; tick sets player.still=true; clipElapsed 冻结; frame 首帧/pending=null
  → status: activeClipToken=t, clipClockRunning=false → Dart 暂停
dimmed(userPaused)/!systemShown: evaluate stopLoop → clipClockRunning=false → Dart 暂停
Companion 接管（方案 A）:
  evaluate SHOWN → companionAllowed → startCompanion:
    geometry ok/renderer 创建成功 → broker.reset("companion")（pending settle fallback；无 tokenless 播放）
    → player.endReaction() 丢弃（无 CANCELLED/onClipDone）→ clips.reset()
    → companionView = renderer → stopLoop/start WebView
    → publishStatus(): activeClipToken=null, clipClockRunning=false, companionRendering=true, statusVersion++
  Dart 收 status(version↑) → 清 Provisional/Active/Reconciliation + timers（诊断 companion_takeover，无 Channel）
  Companion 退出（stopCompanion）：stateKey=null → retarget() → drawStill()（base 状态）→ evaluate/publishStatus(companionRendering=false)
    → 旧 clip 不恢复；新 tap 走新 requestId/新 token
SHOWN 恢复: startLoop → status clipClockRunning=true → Dart 从 remaining 继续
HIDDEN/removeWindows: stopLoop; removeWindows 清窗口; endReaction 丢弃; clips.reset; windowEpoch++ → status activeClipToken=null, windowAttached=false, clock=false
  → Dart windowEpoch 变化或 windowAttached=false 或已见 token 后 activeClipToken≠t → 清 active（无事件）
same packId reloadPack: ensurePack(reload=true) 完成后 loaded 替换 + removeWindows(channel epoch++) + evaluate（可能无中间 windowAttached=false）
  → status windowEpoch 变化 → Dart 清旧 active；Dart binding 同时监听到 pack 更新主动清 provisional/active/reconcile
```

**E. Engine detach / 新 Engine / Provider 销毁（P0-4）**

```text
old plugin.onDetachedFromEngine:
  channel.setMethodCallHandler(null); clipForwarder=null; detachProducer(token)
  → PetOverlay.detachProducer: listener=null; resetProducer → broker.reset + removeWindows (endReaction 丢弃/clips.reset/windowEpoch++) + evaluate
  → Dart isolate/ProviderContainer 正常销毁：runtime ref.onDispose cancel timers/subscriptions、清状态、注销 requestClip handler；binding provider listeners 移除
  → 若容器意外存活：无 Native 新事件；status 查询显式失败→unhealthy grace；旧 token 不再出现在 status；引擎重建通常新 Container
new engine attach: 新 plugin listener/token/forwarder；attachProducer resetProducer（reset 在 listener 赋值前）→ 新 runtime 首次 status() 查询/后续 evaluate 发布新 statusVersion/windowEpoch
```

### 6.3 单条 Bridge 挂载规则（消除 Rev.3 矛盾）

- `overlayClipRuntimeProvider`、`runGenerationAuthorityProvider`、`overlayClipBindingProvider` 都是 **root、非 autoDispose、零 watch** 的 Provider：由 `ProviderContainer`（`main.dart` 的 `ProviderScope`）拥有。`PetOverlayBridge`（widget）`ref.watch(overlayClipBindingProvider)` 仅**首次读取触发创建**；Bridge 页面/Widget 卸载或 rebuild **不会**销毁 runtime/authority/binding（非 autoDispose 且无依赖失效）。业务 Provider 更新由 binding Provider 的 `ref.listen` 回调推送，绝不触发 authority/runtime provider 重建。**Rev.4.2 初始化顺序（P0-3，详见 §7.17）：** Runtime Provider 先注册 `ref.onDispose` → 同步安装 channel handler/订阅 → 启动单次初始 status 查询；Binding Provider 先安装 `ref.listen`（`fireImmediately:false`）→ 同步 `ref.read` 初值 observe → 记录 `initialPackBaseline`（不触发 onPackChanged）；Dart 单线程同步段无插入窗口。详见 §8.4 生命周期表。

### 6.4 并发 `requestClip` 四种时序（P0-A）

**时序 1 — 正序完成（串行点击）：**

```text
t0 tap1 → Native Pending(1) → requestClip(1)
t1 Runtime: serial=1; lastSeen=1; clear old; await ensureStatus...
t2 status ok → op1 current → Provisional(1) → reply grant1
t3 Native started(1) → settle started → Dart Active(1)（启确认/预算）
t4 tap2 → Native Pending(2) → requestClip(2)
t5 Runtime: serial=2; 同步清 Active(1)+timers; lastSeen=2; await ensureStatus（可复用）
t6 op2 current → Provisional(2) → reply grant2; 旧 active 已清，旧事件 token 不匹配忽略
```

**时序 2 — 逆序完成（并发等待同一 status 查询）：**

```text
t0 requestClip(1)：serial=1, lastSeen=1, 清旧, op1 await ensureStatus（启动共享 status 查询）
t1 requestClip(2) 到达（tap2 在 status 返回前）：serial=2, lastSeen=2, 同步清旧(op1 若已建 provisional 也清), op2 await 同一 in-flight status 查询
t2 status 完成，continuations 调度：
   - 若 op1 先恢复：检查 op1.serial(1) != _serial(2) → 不写任何状态 → 返回 {accept:false}；op2 恢复通过 → Provisional(2)+grant2
   - 若 op2 先恢复：通过 → Provisional(2)+grant2；op1 后恢复 → stale → {accept:false}，不清 op2/不新建 provisional
结果：只有 request2 可创建 Provisional/返回 grant；request1 的任何迟到回复返回 false；Native pending(2) 忽略 grant1
```

**时序 3 — 旧请求等待期间新请求到达（旧已过校验后 await）：**

```text
t0 op1 已通过入口检查，await ensureStatus
t1 requestClip(2) 到达：serial 变 2，清旧，lastSeen=2
t2 即使 op1 的 status await 晚于 op2 完成：op1 恢复先检查 _serial → stale → 返回 false，零写入
    （绝不在任何 await 之后仅依赖局部变量或 requestId 判断当前性）
```

**时序 4 — Runtime dispose 与请求等待同时发生：**

```text
t0 op1 await ensureStatus；Runtime dispose()：
   _disposed=true；_serial++；cancel all timers；清 provisional/active/reconcile；unregister request handler（通道后续无 handler→{accept:false} 或 notImplemented）；取消订阅
t1 若 op1 的 await 仍完成：恢复后检查 _disposed/_serial → 返回 {accept:false}（若 handler 已在通道层注销则无回调），零状态写入
t2 迟到 settle/onClipDone/status 回调：_disposed → no-op（或未注册），不影响新 Container/新 Runtime
```

### 6.5 Companion 进入/退出时序（P0-C）

```text
进入：
evaluate SHOWN → companionCanRender true → startCompanion()
  先计算 geometry 并构造 renderer；仅两者成功后一次性执行：
  stopLoop() → broker.reset("companion")（pending settle fallback，不播 tokenless）
  → player.endReaction() 丢弃（无 CANCELLED/onClipDone）→ clips.reset() → companionView=renderer; v.setCompanion(...); renderer.state(...); renderer.start()
  → publishStatus(): activeClipToken=null, clipClockRunning=false, companionRendering=true, statusVersion 增
  失败接管（geometry=null / renderer 构造异常 / companionAllowed 变 false）：不执行上述终止、不发布 companion=true、
    不修改现有 tokenized clip/预算；若尚未 stopLoop 则保持 loop；由 companionFailed 既有 fallback/removeWindows 或下次 evaluate 处理；
    若 fallback 触发 removeWindows 则按 HIDDEN/windowEpoch 路径清 clip（0 CANCELLED）
Dart：
  status(version>last, companionRendering=true) → clear Provisional/Active/Reconciliation + cancel timers
  诊断 companion_takeover；不发送任何 MethodChannel
  若 status 丢失：Provisional TTL→Reconcile→查询见 companionRendering 退出；Active 预算/健康查询/超时兜底
持续：
  onPoke → companionView.tap(x,y)（不 requestClip、无 tokenized）；startLoop/tick/drawStill 因 companionGeometry 直接 return
退出：
stopCompanion() → companionView=null; companionEpoch++; close/clearCompanion; stateKey=null; retarget() 到 base 状态; drawStill()
  → evaluate/publishStatus(): companionRendering=false, activeClipToken=null, clock=false
  → 旧 clip 不恢复；新 tap → 新 requestId/新 token
失败接管（geometry null/构造异常）：startCompanion 不执行终止、不置 companionView、不发布 companionRendering=true；
  现有 tokenized clip 保留并由启动确认/status/预算继续跟踪；companionFailed 的 fallback/removeWindows 或下次 evaluate 接管
```

### 6.6 启动确认失败与双消息丢失（P0-D/P0-E）

```text
启动确认（settle started 到达，status 事件/onClipDone 丢失）：
  Active(startConfirmed=false, baselineVersion=Vb, startDeadline=+3000ms, remaining=budgetMs, clock paused)
  status 事件(version>Vb) token 匹配 → 确认；version>Vb token 不匹配 → 立即显式 status() 查询：
     查询版本仍不匹配 → 清 Active（native_clip_not_started）；查询匹配 → 确认；查询失败 → 继续等待/重试
  若一直无匹配：+1000ms 查询一次；失败/无结论每 500ms 重试；+3000ms 未确认 → 清 Active（clip_start_unconfirmed），无 Channel
  onClipDone 匹配 token/gen 到达 → 直接清 Active
  期间 clock 不成立、不消耗预算；不以 budget wall timeout 清除

双消息丢失（grant 后 Native 播放，settle started 与 status 事件均丢失）：
  Provisional grant → 600ms TTL 到期 → 转 Reconciliation(token, identity, baselineVersion, deadline=+2000ms)
    （诊断 clip_grant_unconfirmed → clip_reconcile_started）
  每 500ms 显式 status() 查询（单 timer/serial）：
    - version>baseline 且 activeClipToken==token → 转正 Active（confirmed=true, remaining=budgetMs，时钟按当前 status；诊断 adopted）
    - version>baseline 且 token!=token（含 null）→ 退出（clip_reconcile_absent）
    - onClipDone 匹配 gen/token → 退出（clip_reconcile_done）
    - windowEpoch 变化/windowAttached=false/companionRendering=true → 退出
    - 2000ms 到期 → 退出（clip_reconcile_expired）；之后 onClipDone 到达按无状态合法 no-op
  新合法 requestClip 到达：同步清 Reconciliation；malformed：同样清旧再抛错
```

---

## 7. 数据结构、协议与统一算法（Rev.4.2：含 P0-1..P0-5/P0-A..P0-E/P1-A/P1-1..P1-8）

### 7.1 Dart 身份：ClipIdentity / ClipTokenSequence / RunGenerationAuthority

```dart
class ClipIdentity {
  final String clipToken;     // String 非空白（含 NBSP/Tab/LF/CRLF 拒绝）；保留原值；不 trim/lowercase/Unicode 归一化；长度 1..256
  final int runGeneration;    // 严格 int；1 <= g <= 0x7FFFFFFFFFFFFFFF（Long.MAX）
}

class ClipTokenSequence {
  // runtimeInstance：进程/isolate 内静态 int 计数器（0→1→2... 每次 OverlayClipRuntime 创建 +1）；
  // 溢出（达到 0x7FFFFFFFFFFFFFFF）时该 runtime fail-closed：tryNext() 永远返回 null（不再签发任何 token）
  // seq：每 runtime 从 1 开始，严格递增；tryNext() 在 seq==MAX 时返回 null（不环绕/不复用）；
  // token = "ov-<runtimeInstance>-<seq>"；只由 Dart 生成、仅做字符串相等匹配，Native 不解析格式。
  String? tryNext();
}
```

**RunInstanceKey 规范化（P0-6 不变）：**

```text
RunInstanceKey {
  hostKind: String            // HostRef.kind.name: "local" | "ssh" | "relay"
  hostId: String              // HostRef.id（不含 HostRef.name！name 变化不影响身份）
  sessionId: String           // target.sessionId（原值）
  rootSessionId: String       // PetRun.root（_root() 顶层会话；默认 sessionId）
  attemptId: String?          // 未来上游提供时优先；当前恒 null
  observedSinceMs: int?       // 仅 attemptId==null 时使用；来自 PetRun.since（opaque key 分量，非 generation 数值）
}
canonical = jsonEncode([hostKind, hostId, sessionId, rootSessionId,
                        attemptId ?? "", attemptId == null ? (observedSinceMs?.toString() ?? "") : ""])
```

规则（源码依据见 §2.5）：

1. **来源：** 正向目标来自 `PetState.target`（host 为 HostRef，sessionId）；对应运行实例从 `PetSignals.runs` 中筛选 `run.host == target.host && run.sessionId == target.sessionId`（优先非 subagent；无匹配视为无运行实例）。`rootSessionId` 取 `PetRun.root`；`since` 取 `PetRun.since`。
2. **规范化：** host 用 `[kind.name, id]`，**不使用 `HostRef.encode()`**（含 relay `name`，而 `HostRef.==` 仅比较 kind+id；`hosts_state.dart:48,69-72`）。其余字段原值；JSON 数组避免分隔符碰撞。
3. **attemptId 优先级：** 未来若 PetRun 提供 attemptId，key 进入 attemptId 分支，observedSinceMs 不参与；新 attemptId 立即分配新 generation。当前恒 null，走 observed since 分支（R04 保留）。
4. **since 来源与稳定性：** 实时边沿 `SessionStatusEvent(running=true)` 且此前不在 `_running` → `_running[id]=clock()`（`pet_signals.dart:341-351`）；普通快照 `_list()` 对已知 running 用 `was[id] ?? s.updatedAt`，不覆盖已知值（384-401）；`_HostRuns` 重建/host 重连/首次见用 `updatedAt`（可能变化→保守 gen++）；`root` 因 `_info` 后加载变化→key 变→gen++；缺失/空字段不形成 key、不改 generation/lastKey，仅诊断；不得用系统时间补造。
5. **Authority 规则（数据与算法不变）：** 初值 1；首个可观察 run key 1→2；key 变化自增；相同 key 不变；无 run 保持当前值（≥1）；饱和时 `saturated=true` 且不再签发新 grant。
6. **Authority 持有者（Rev.4.1 修正）：** `runGenerationAuthorityProvider = Provider<RunGenerationAuthority>((ref) => RunGenerationAuthority())`，**内部零 `ref.watch`/`ref.listen`**，root 非 autoDispose；实例身份从创建起稳定至 ProviderContainer dispose。`overlayClipBindingProvider` 通过 `ref.read(runGenerationAuthorityProvider)` 取得同一实例，在初始同步与 `ref.listen<PetState>/ref.listen<PetSignals>` 回调中调用 `observe(target, runs)`；`OverlayClipRuntime` 通过 `ref.read` 取得 authority 并读取 `current`。**不得**把业务 Provider 放进 authority/runtime 的 `watch` 依赖（§2.7/§8.4）。
7. **Provider 重建/Engine 重连：** Widget/Bridge/业务状态更新均不重建 Authority；仅 ProviderContainer 销毁后重建（新 Engine/新 isolate）从 1 开始；旧 Native producer 已失效且旧 token 前缀不同。
8. **饱和 fail-closed：** 需要分配且 `_generation == 0x7FFFFFFFFFFFFFFF` 时 `saturated=true`；此后 requestClip 一律 `{accept:false}`，绝不继续用饱和值签发新 clip、绝不回绕；已有 active 可正常结束；诊断 `clip_generation_saturated`。
9. **Token 溢出：** `tryNext()` 在 `seq==MAX` 或 runtimeInstance 饱和返回 null → `{accept:false}`（tokenless），诊断 `clip_token_saturated`；绝不重置/复用。
10. **只读边界：** 只读观察 `PetState`/`PetSignals`/`PetPack` 允许；禁止调用其 notifier 修改业务状态或改冻结文件。

### 7.2 `requestClip`（Native→Dart，同一 `dsh/pet_overlay`；Rev.4.2 P0-2 冻结）

**冻结 schema（精确 4 键，缺失/多余均非法）：**

```json
{
  "requestId": 17,            // int, 1..Long.MAX, 严格递增，不重用
  "kind": "tapLeft",          // String, 仅 "tapLeft" | "tapRight"
  "animation": "react-left",  // String, 非空白, 长度<=128, 必须属于当前 pack 的 kind 反应列表
  "durationMs": 2000          // int, 1..600000, 必须等于该 animation 的 durationMs/totalMs
}
```

**三段式分类与旧状态规则（P0-2/P1-A 冻结；先探针后变更）：**

| 阶段/情形 | 规则 | Dart 状态效果 | Native 结果 |
|---|---|---|---|
| **1. stale 探针（纯解析，无状态修改）** | 入参是 Map 且 `requestId` 是严格 int 且 `1..Long.MAX` 且 `requestId <= _lastSeenRequestId` | **stale（无论其余字段是否 malformed）：零修改**（不动 op/serial/timers/provisional/active/reconcile/lastSeen），返回 success `{accept:false}`；不抛 error（避免旧请求触发 fallback 影响当前状态） | 当前 pending 不可能拥有旧 id；旧回调被 broker 相位/requestId 忽略；无新播放/无 settlement |
| **2a. 新候选（合法 id>lastSeen）+ 完整校验通过** | Map 且 keys 精确 `{requestId,kind,animation,durationMs}`；kind 精确 tapLeft/tapRight；animation 非空白 String 1..128；durationMs int 1..600000 | `_requestSerial++`；同步清旧 op/provisional/active/reconcile+timers；`lastSeen=requestId`；创建 `_RequestOp`（baseline=latestApplied）；进入异步 ensureStatus/策略检查（§7.12） | 等 grant 或 150ms 超时 |
| **2b. 新候选（合法 id>lastSeen）+ 结构非法** | 上述任一结构/类型/范围不符（不含 pack 归属/duration 匹配，后者是策略拒绝） | **唯一允许因 malformed 清旧的分支：** `_requestSerial++`；清旧 op/provisional/active/reconcile+timers；`lastSeen=requestId`（防重放）；抛 `PlatformException('invalid_clip_request')`；无新 active | error envelope → `finishFallback`：settle fallback best effort + tokenless 覆盖旧 reaction（0 cancelled）；status version++/activeToken null |
| **3. 不可证明为更新的请求（requestId 缺失/非 int/0/负/越界/入参非 Map）** | 无法证明 id 比已见请求新 | **零状态修改**（不清旧 op/provisional/active/reconcile/timers，不改 serial/lastSeen）；抛 `invalid_clip_request` error envelope | 若为 Native 当前 pending（仅异常/测试）：error→fallback tokenless 覆盖旧 reaction；Dart 旧状态由后续 status（activeToken null/version↑）、启动确认、TTL/Reconciliation 收敛；不会清掉较新状态 |
| **RequestOp 每个 `await` 之后** | 复核 `!_disposed && op.serial == _requestSerial` | 不通过立即返回 `{accept:false}` 且零状态修改；旧 op 永不创建 Provisional/清理新状态 | broker 若已 fallback 则忽略/已 settle |
| **Early settle fallback** | settle(fallback) 匹配 in-flight op.requestId 且无 Provisional/Reconcile | `op.earlyOutcome=fallback`；恢复后不建 Provisional，返回 `{accept:false}` | 已 fallback，无 tokenized |
| **策略拒绝** | op current；status 五字段+windowAttached 六键不可用/缺失、`windowAttached!=true`、`companionRendering==true`、ensureStatus 失败/超时、authority 饱和、token null、pack 缺失/animation 不属于 kind/duration 不匹配、packGeneration 变化 | 清 op→NoGrant；返回 `{accept:false}` | fallback tokenless |
| **策略通过** | 再次确认 current 且同步原子段 | 创建 Provisional{requestId, identity(token,gen), budgetMs, baselineStatusVersion=max(latestApplied), ttl=600ms, serial}；启动 TTL（serial） | 收 grant 启动或超时 fallback |
| **意外异常** | op 仍 current | 清 op→NoGrant；诊断 `clip_request_failed`；抛 `PlatformException('clip_request_failed')`（error envelope→fallback） | fallback tokenless |
| **requestId 边界** | Kotlin `Long.MAX_VALUE`：broker 在 `begin` 前若 id==MAX 不再递增/不发请求（诊断 exhausted，直接 tokenless 一次）；Dart 若收 `requestId==MAX` 且 >lastSeen 可正常处理一次，之后 lastSeen=MAX，任何后续 id 都 ≤ → stale 返回 false；绝不回绕/重用 | 无回绕 | 无回绕 |
| **dispose 并发** | dispose 置 `_disposed=true`、`_requestSerial++`、取消 timers/订阅、清状态、注销自己的 handler；等待中的 op 恢复返回 `{accept:false}` 零写入；通道无 handler 时 requestClip 返回 `{accept:false}` | 零写入 | success(false)→fallback；旧 Dart 无 handler→null/notImpl→fallback |

**策略前置顺序（Dart 侧）：**

1. runtime 已 dispose：返回 `{accept:false}`（若 handler 尚在）或通道层直接返回 `{accept:false}`。
2. `hasClipStatusFields != true` 或 `latestStatus == null` 且 `ensureStatus(80ms)` 失败（六键：五字段+windowAttached）→ `{accept:false}`。
3. `latestStatus.windowAttached != true` 或 `latestStatus.companionRendering == true` → `{accept:false}`。
4. `runGenerationAuthority.saturated`、`tokenSequence.tryNext()==null` → `{accept:false}`。
5. pack 校验失败（缺失 / animation 不属于 kind / pack 无该动画 / durationMs 与 `pack.animations[animation]!.durationMs` 不等）→ `{accept:false}`。
6. 以上通过 → 建 Provisional 并回 grant。

**旧状态语义总则：** stale 或不可证明请求绝不清除更新状态；只有“可证明的新候选”才允许 supersede；malformed 新候选清旧与 Native error→fallback tokenless 覆盖一致，不产生幽灵 active；unproven malformed 的旧状态由状态通道自然收敛。

### 7.3 grant / reject reply（Dart→Native）与 Native broker 异常回复处理

| 结构 | 精确 schema | 说明 |
|---|---|---|
| **Grant** | `{"accept": true, "clipToken": "<ov-...>", "runGeneration": 2}`（精确 3 键） | clipToken 非空白 String 1..256；runGeneration 严格整数 1..Long.MAX；Dart 不附加字段 |
| **Reject** | `{"accept": false}`（精确 1 键） | 任何额外字段/缺失/类型错误均非法 reply |

**Native broker 对所有 reply 的统一决策（P1-A 冻结）：**

| reply 结果 | 判别 | broker 动作 | Native 播放/状态 | Dart 侧配合 |
|---|---|---|---|---|
| 合法 grant 且当前 Pending 且窗口/pack/animation/duration/非companion 均仍有效 | success Map `{accept:true,...}` 校验通过 | 取消 150ms timer；`playReaction(anim,false,ActiveClip)`；`publishStatus()`（activeToken=t、clock 按公式、version++）；`sendSettled(id,"started")`；→ `RESOLVED(started)` | 旧 reaction 被覆盖（不调 endReaction，0 cancelled） | settle started 或 status 匹配 → Active（启动确认） |
| 合法 grant 但 ticket/loaded/pack 已变或 companion 接管或 animation 不再匹配/duration 不等 | success 合法但运行态失效 | 不播放；`sendSettled(id,"fallback")` best effort；→ `RESOLVED(fallback)` | 不改播放（若窗口失效由 removeWindows 已清） | Provisional 收 fallback→清；丢失则 TTL/Reconcile/status 清 |
| 合法 `{accept:false}` | success Map 精确 1 键 | `finishFallback` | settle(fallback)+tokenless 一次（若窗口/pack 有效且非 companion）覆盖旧 reaction | 新请求入口已清旧；无 active |
| 非法 grant（缺/多键、token 空白/类型错、gen 非 Byte/Short/Int/Long 或 ≤0、accept 非 bool） | success Map 但 schema/值非法 | `finishFallback`，诊断 `clip_grant_invalid` | 同 fallback（tokenless 覆盖旧） | 同上 |
| error envelope（Dart 抛 `PlatformException`，如 invalid_clip_request/clip_request_failed） | MethodChannel error 回调 | `finishFallback`，诊断 `clip_reply_error:<code>` | settle(fallback) best effort + tokenless 一次（覆盖旧；0 cancelled） | malformed 时 Dart 已同步清旧（§7.2）；意外异常也清 NoGrant |
| notImplemented（旧 Dart 无 handler/未监听） | `notImplemented()` | `finishFallback`，诊断 `clip_reply_not_implemented` | tokenless 一次 | 旧 Dart 无 active；新 Dart handler 缺失只会是 dispose 后（已清） |
| success null（旧 Dart default→actions→null） | success 但 payload null | `finishFallback`，诊断 `clip_reply_invalid` | tokenless 一次 | 同上 |
| success 非 Map / 错 Map | payload 类型不符 | `finishFallback`，诊断 `clip_reply_invalid` | tokenless 一次 | 同上 |
| invokeMethod 抛异常 | 调用异常 | `finishFallback`，诊断 `clip_reply_channel_exception` | tokenless 一次（若仍可播） | Dart 可能无回复/已清入口旧状态 |
| 150ms 超时 | timer 到期且 Pending | `finishFallback`，诊断 `clip_reply_timeout` | settle(fallback)+tokenless 一次 | Provisional→fallback/TTL→Reconcile；迟到 grant 被忽略 |
| 迟到/重复/旧 requestId 的 reply | `requestId != pending.requestId` 或相位非 Pending/RESOLVED | **完全忽略**（不播放、不发 settle、不改状态） | 当前播放不变 | 旧 op 已被 supersede/stale 返回 false，不写状态 |
| companion 接管时 Pending | broker.reset(companion) | `RESOLVED(fallback)`；尽力 settle fallback；**不播放 tokenless** | Companion surface 接管；activeToken null | 旧状态清（status companion 或 settle） |

**`finishFallback` 不变量：** 每个 requestId 至多一次 fallback/started；tokenless 播放最多一次；无 cancelled 事件；播放前再次校验 `alive(ticket) && loaded!=null && packKey 未变 && !companion`；若旧 reaction 为 tokenized，被 `player.react(tokenless)` 直接覆盖，旧 Dart Active 必须已清或随 status token 消失/启动确认失败清除（P1-A）。

**Rev.4.2 补充不变量：** ① 同主线程中 timeout/grant/begin 按实际执行顺序决定，先到先生效（§7.15）；② 失败/拒绝的 Companion 接管不调用 broker.reset(companion)、不播放也不终止 clip；仅成功建立 companionView 才执行方案 A；③ 饱和终止序列禁用 broker（取消 timer/若 Pending 则 settle fallback）并永不接受新 request；④ `resetProducer`/detach 后旧 producer token 的迟到 detach 被 `producer.detach(token)` 拒绝（`PetOverlay.kt:288-292`），不影响新 listener。

### 7.4 `onClipRequestSettled`（Native→Dart，新增方法，同一 `dsh/pet_overlay`）

**冻结 schema（精确 2 键）：**

```json
{"requestId": 17, "outcome": "started"}   // 或 "fallback"
```

| 项 | 规则 |
|---|---|
| requestId/outcome | int 1..Long.MAX；仅 `"started"`/`"fallback"`；缺/多/类型错→Dart 抛 `PlatformException('invalid_clip_settled')`（error envelope），不改变状态 |
| 发送时机 | 每次 Pending 得到最终决策后恰好一次（best effort）：started = 校验通过且已 playReaction+publishStatus；fallback = 拒绝/非法/异常 reply/150ms 超时/窗口失效/companion reset（若 listener/producer 可用则发；不可用不发，Dart TTL/Reconcile 兜底） |
| Dart 处理（Provisional） | 当前 Provisional 且 requestId 匹配：started→promote Active（startConfirmed=false，baseline=latestApplied，启动确认定时 1s/500ms/3s，剩余=budgetMs；取消 TTL）；fallback→丢弃 Provisional→NoGrant（取消 TTL） |
| Dart 处理（in-flight op） | 当前 `_RequestOp` 且 requestId 匹配且尚无 Provisional：fallback→`op.earlyOutcome=fallback`（恢复后不建 Provisional 返回 false）；started 不可能先于 grant，若出现按 mismatch 忽略 |
| Dart 处理（Reconciliation，P0-4 新增） | 当前 Reconciliation 且 requestId/token 匹配：**started→promote Active**（startConfirmed=false, baseline=latestApplied, remaining=budgetMs, 启动确认定时，取消 Reconciliation 查询/截止 timers，诊断 `clip_settle_after_ttl`）；**fallback→退出 Reconciliation→NoGrant**（取消全部 timers，诊断 `clip_reconcile_settled_fallback`）；其他 id 忽略 |
| Dart 处理（Active） | 匹配当前 Active 且 requestId/token 一致：started→幂等忽略（不重置启动定时/预算/remaining）；fallback（异常乱序防御）→清 Active+timers（诊断 `native_clip_settled_fallback`）；不匹配忽略 |
| 重复/迟到 | 同 requestId 重复幂等忽略；旧 requestId 不影响新状态；malformed 只报错不改变任何状态（含当前 Active/Provisional/Reconciliation） |
| 备用 promote | settle started 丢失时，status（版本更新、已接受）出现 `activeClipToken == provisional.clipToken` → promote Active 且 startConfirmed=true（该 status 即证明） |
| 边界竞争 | TTL timer 与 settle 回调同一单线程事件循环：TTL 先执行→Reconciliation→随后匹配 started 仍可 promote Active unconfirmed；settle 先执行→Active unconfirmed 并取消 TTL，旧 TTL 回调因 serial/状态不匹配丢弃；两种顺序最终同一状态。见 §7.9/§7.11/§8.2 |

### 7.5 `onClipDone`（冻结不变）

```json
{"clipToken": "ov-1-1", "runGeneration": 2, "reason": "natural" | "cancelled"}
```

- 精确 3 键；token 非空白 String 保留原值；generation 严格整数 >0（Dart 侧同样严格 int）；reason 仅两种；多余/缺键/非法类型/未知 reason → 抛 `PlatformException('invalid_clip_done')` → error envelope（Native `ERROR_ENVELOPE`，不重试）。
- Dart runtime：先匹配 generation，再匹配 token；匹配 Active / Provisional / Reconciliation 才清对应状态/cancel 全部 timers（Reconciliation 清时诊断 `clip_reconcile_done`）；不匹配/重复/无状态 → 合法 no-op（仍 success envelope）；绝不复改 `PetState`。

### 7.6 `status` 版本化合同：五字段 + `windowAttached`（Rev.4.2 P0-1/P0-5）

**新 Native 的 `status` map 必含以下五个新增字段及既有 `windowAttached`（六键合同；旧 Dart 忽略新增键）：**

| 字段 | 类型 | 定义 | 变化/语义 |
|---|---|---|---|
| `statusVersion` | Long（Dart int）≥0 | 状态快照版本号；Native 主线程维护；查询与事件同源同版本 | 任何 status 内容（除 statusVersion 自身）变化时自增；正常快照范围 `0..MAX-1`；**`MAX` 保留为终止哨兵（§7.14）**；Dart 仅应用严格大于当前版本的快照；**同版本不同内容=协议违规拒收并计失败**（T52） |
| `windowEpoch` | Long ≥0 | 窗口/播放器生命周期 epoch；初值 0 | 每次 `removeWindows()` 自增（HIDDEN、权限/包失效、same-packId reload、engine reset）；Companion 接管不递增；正常范围 `0..MAX-1`，**MAX 为终止哨兵**；Dart 见 epoch 增加即清 provisional/active/reconcile |
| `activeClipToken` | String?（键必须存在） | `FrameClock.reactionClip?.clipToken`：当前 tokenized reaction 的 clipToken；无则 null（drag/主状态 tokenless 不设；pending 期间仍为 t；abandon/confirm/end/remove/Companion 终止后 null） | 仅 tokenized one-shot 播放/pending 期间非 null；**不是 reactionToken，只是回显 Dart 已签发 token** |
| `clipClockRunning` | bool | 当前 tokenized one-shot 的预算时钟是否推进：`activeClipToken!=null && lastVisibility==Visibility.SHOWN && windowAttached && looping && !dimmed && systemShown && companionRendering==false && animationsOn() && alive(petTicket)` | `looping` 是 `PetOverlay` render loop 标志（startLoop/stopLoop），不是 `reactionLoops`；`hasTokenizedOneShot = reaction!=null && reactionClip!=null && !reactionLoops`；必须使用**同一快照**的 `windowAttached` 与 `companionRendering`；one-shot tap 正常=true；drag loop=false；PAUSED/still/dimmed/companion/HIDDEN=false |
| `companionRendering` | bool（**常驻必填**） | `companionView != null`；默认 false | 参与 statusVersion 内容变化；Companion 接管时与 `activeClipToken=null` 同一快照发布；查询/事件同源；旧 Native 缺键→`hasClipStatusFields=false` |
| **`windowAttached`（既有必填，P0-1 纳入合同）** | bool（键必须存在且严格 bool） | 同一快照中 `petView != null && petView.isAttachedToWindow == true`；**不等同于 `showing`**（`showing` 仍为旧 UI 字段，不参与 clip 合同）；Companion 激活时可同时 `windowAttached=true, companionRendering=true`；PAUSED/dimmed 可 `windowAttached=true, clipClockRunning=false`；HIDDEN/removeWindows 后 false | 参与 status 内容与 statusVersion 递增；`hasClipStatusFields`、请求策略、`clipClockRunning`、Dart `clockForActive` 均必须读取同一快照的该字段；缺失/类型错（含非 bool）→ `hasClipStatusFields=false` |

**六键合同（`hasClipStatusFields`）判定：** 六键（statusVersion、windowEpoch、activeClipToken、clipClockRunning、companionRendering、windowAttached）**全部存在且类型正确**（activeClipToken 可为 null 但必须 containsKey；其余 int/bool 不得为 double/字符串/null）→ true；任一缺失/错误 → false（旧 Native/异常构建）→ 新 Dart `requestClip` 策略拒绝 `{accept:false}`，且若 runtime 异常已有 clip 状态则 fail-closed 清除（诊断 `status_fields_missing`，无 Channel）。旧 Native 不调用 requestClip，正常路径无 active。

**同一状态构造与版本（冻结实现要求，S8）：**

1. 单一 `statusContent()` 生成完整 map（含五字段内容、windowAttached 等全部现有字段，不含 `statusVersion`）；单一当前快照 `currentStatus()` 维护 `statusVersion`：内容与上次快照不同才递增并更新；`status()` 查询返回该当前快照；`publishStatus()` 使用**同一快照**：内容变化→版本递增→更新快照→若与 `lastSent` 不同则发送事件。查询与事件绝不各自计算不同版本。
2. 内容比较确定性规范化（key 排序或逐字段相等）；重复 evaluate 不改内容不递增、不重发；任何字段变化（含 windowAttached/companionRendering/既有字段）均递增版本。
3. 终止饱和（任一计数器将到 MAX）走 §7.14 终止序列，生成并冻结 `statusVersion=MAX, windowEpoch=MAX, activeClipToken=null, clipClockRunning=false, companionRendering=false, windowAttached=false, showing=false,...` 终止快照；`status()` 与事件都返回/发送该快照。
4. 发布触发点：`evaluate()` 末尾；`playReaction` 启动 tokenized 后、发送 started settle 前；`confirmShown`/`cancelReaction`/pending abandon（`Host.onClipCleared`）后；`tick()` 检测 `player.still`/`animationsOn()` 变化；`startLoop/stopLoop`/dimmed/systemShown/window 附着变化；**Companion start/stop 成功改变 companionView 后**；broker fallback/reset；`removeWindows` 后；饱和终止序列后。
5. 责任：Native 生成/版本/快照（S8）；Dart 六键严格解析/`hasClipStatusFields`/版本门控/终止处理/派生时钟（S4/S5/S8/S9）。

### 7.7 协议样本（P01–P31，Dart 状态 + Native 状态双列）

| 样本 | 输入/方向与数值 | Dart Runtime 结果与状态 | Native 状态/结果 |
|---|---|---|---|
| P01 | `requestClip {requestId:1,kind:"tapLeft",animation:"react-left",durationMs:2000}`（pack 匹配，无旧 active） | shape 合法；serial++；await ensureStatus；策略通过 → Provisional(id=1, token ov-1-1, gen 2)；回 grant | broker Pending(1)→收 grant→校验通过→playReaction tokenized→publishStatus(v↑ activeToken=t clock=true 若 SHOWN)→settle started→RESOLVED(started) |
| P02 | 同 P01 `requestId:2 tapRight` | 新请求清旧；Provisional(2, 新 token) | Pending(2)；启动 tap2；旧 reaction 被覆盖（0 cancelled） |
| P03 | `{requestId:3, kind:"tickle", animation:"react-left", durationMs:2000}`（新 id>lastSeen，结构非法） | 新候选 malformed：serial++；同步清旧 active/provisional/reconcile+timers；lastSeen=3；抛 invalid_clip_request | error→finishFallback：settle fallback best effort + tokenless 覆盖旧 reaction；status v↑ activeToken null；0 cancelled |
| P04 | `{requestId:3, kind:"tapLeft", durationMs:2000}`（缺 animation；新 id） | 同 P03（清旧+lastSeen=3+抛错） | 同 P03 fallback tokenless |
| P05 | `{requestId:3, kind:"tapLeft", animation:"react-left", durationMs:2000, extra:1}`（多键；新 id） | 同 P03 | 同 P03 |
| P06 | `{requestId:3, kind:"tapLeft", animation:"react-left", durationMs:0/-1/3.5/"2000"}`（非法 duration；新 id） | 同 P03 | 同 P03 |
| P07 | `animation:"unknown-anim"`（shape 合法，pack 不含，id 新） | 入口清旧→RequestOp→策略拒绝→NoGrant；回 `{accept:false}` | fallback：settle fallback+tokenless；status activeToken null |
| P08 | `durationMs:1999`（与 pack 2000 不符，id 新） | 入口清旧→策略拒绝 NoGrant→false | 同 P07 fallback |
| P09 | `{requestId:0/负数/"1", kind:"tapLeft", ...}`（requestId 非法，无法证明更新） | **不清任何旧状态/timers/lastSeen/serial**；抛 invalid_clip_request error | error→broker finishFallback tokenless 覆盖旧 reaction（若为当前 pending）；旧 Dart 状态随后由新版本 status（activeToken null）或启动确认/TTL/Recon 收敛；无新 active |
| P10 | `requestId == lastSeenRequestId`（结构合法） | 不改状态（保留当前 active/provisional/timers）；回 `{accept:false}` | 当前 pending 不会出现重复 id；若测试直投忽略/由当前 pending 状态处理 |
| P11 | `requestId < lastSeenRequestId`（结构合法旧请求） | 不改当前状态；回 `{accept:false}` | 同 P10（不影响新 pending/播放） |
| P12 | Grant `{accept:true,clipToken:"ov-1-1",runGeneration:2}`（当前 pending 匹配） | 无变化（等待 settle/status） | 校验通过→playReaction tokenized→publishStatus(v↑ activeToken=t)→settle started→RESOLVED(started) |
| P13a | Grant `{accept:true,clipToken:" ",runGeneration:2}` | 无变化 | `clip_grant_invalid`→finishFallback；settle fallback+tokenless；不启动 tokenized |
| P13b | Grant gen 0/-1/2.5/"2"/null | 无变化 | 同 P13a fallback |
| P13c | Grant 多 `"x":1` 或 `{accept:false,"x":1}` | 无变化 | 同 P13a fallback |
| P14 | Grant `{accept:false}`（当前 pending） | 无变化 | finishFallback→settle fallback+tokenless |
| P15 | `onClipRequestSettled {requestId:1,outcome:"started"}` | 匹配 Provisional(1)→Active（startConfirmed=false, baseline=latestApplied, 启动定时/预算停止）；不匹配/重复忽略 | 已 RESOLVED(started) |
| P16 | `settle {requestId:1,outcome:"fallback"}` | 匹配 Provisional(1)→NoGrant；若匹配 in-flight op→earlyOutcome=fallback | 已 fallback/tokenless |
| P17 | settle 缺/多字段、outcome "ok"、requestId 非法 | 抛 invalid_clip_settled error；**不改变状态** | 诊断忽略，不重试 |
| P18 | `onClipDone {clipToken:"ov-1-1",runGeneration:2,reason:"natural"}` | 匹配 Active/Provisional/Reconciliation→清状态/timers；success envelope | 已 confirmShown/结束后 status v↑ activeToken null |
| P19 | onClipDone 空/空白 token、3.5 gen、多键、未知 reason | 抛 invalid_clip_done error；不改变状态 | ERROR_ENVELOPE 诊断，不重试 |
| P20 | status 六键（五新增字段+windowAttached）齐全且类型严格 vs 缺任一（含 windowAttached/companion）或类型错 | 齐全→hasClipStatusFields=true；任一缺失/类型错（含 windowAttached 非 bool）→false；拒绝新 grant；若异常已有状态 fail-closed 清（无 Channel） | 旧 Native 不发 requestClip；新 Native 六键常驻同一快照同版本 |
| P21 | 旧 active(t1) 存在 + **新 requestId(>lastSeen)** malformed requestClip | 新候选 malformed：同步清 t1/timers→lastSeen=id→抛 invalid_clip_request error | error→finishFallback：settle fallback+tokenless 覆盖原 t1 reaction；status v↑ activeToken null；0 cancelled；旧 t1 onClipDone 迟到无匹配忽略 |
| P22 | grant reply 为 error envelope（如 handler 抛 clip_request_failed） | 若为当前 op 已清 NoGrant；handler 已返回 error | finishFallback：settle fallback+tokenless；不启动 tokenized |
| P23 | settle fallback 早于 Dart 请求 handler 恢复（in-flight op） | op.earlyOutcome=fallback；恢复后不建 Provisional，回 `{accept:false}`；NoGrant | 已 timeout fallback/tokenless；迟到 grant 忽略 |
| P24 | status 版本 V 已应用，再来同 V 但内容不同 | 协议违规：拒绝覆盖、保持原 baseline/state、诊断 status_version_conflict、计入显式失败（T52） | （协议违规样本，正常 Native 不应产生；测试注入） |
| P25 | status 版本↑ `companionRendering:true, activeClipToken:null, clock:false` | 清 Provisional/Active/Reconciliation+timer；诊断 companion_takeover；无 Channel | Companion 接管已 broker.reset + endReaction 丢弃 + clips.reset；旧 clip 终止不恢复 |
| P26 | 新 active(t2) 存在时收到 old `requestId:1`（<=lastSeen） | 不改 t2/timers；回 `{accept:false}` | 当前 pending 非 1；旧回复忽略；t2 不受影响 |
| P27 | `requestId == Long.MAX_VALUE` 作为新请求 | 若 >lastSeen 可接受一次；lastSeen=MAX；之后任何 id 均 <= 返回 false | broker 已无法再递增/发新请求；诊断 exhausted；此请求 grant 正常/超时按原规则；后续 tap 直接 tokenless |
| P28 | statusVersion 或 windowEpoch 到 MAX-1 后仍需变化（含已有 Active） | Native 终止序列：broker 禁用、endReaction 丢弃、clips.reset、companion/窗口静默清理；发布并冻结终止快照 `{statusVersion:MAX, windowEpoch:MAX, activeClipToken:null, clipClockRunning:false, companionRendering:false, windowAttached:false, showing:false,...}`；status() 永远返回该快照 | Dart 收到任一 MAX（事件或查询）→清全部 clip 状态+timers、`_saturated=true`、lastApplied=MAX、拒绝新 grant、忽略后续同 MAX；事件丢失可由查询清理；不回绕/不冲突循环（T55） |
| P29 | 旧 active(t2) 存在 + stale malformed `{requestId:1, kind:"bad"}`（1<=lastSeen，缺字段） | **stale 探针优先：零状态修改**（t2/op/timers/lastSeen 均不变）；返回 success `{accept:false}`（不抛错） | 当前 pending 非 1，旧回调被忽略；不触发 fallback；t2 继续正常 |
| P30 | 旧 active(t2) 存在 + 新 id malformed `{requestId:3, kind:"bad"}` | 同 P03/P21：清 t2+timers、lastSeen=3、抛 invalid_clip_request | error→fallback tokenless 覆盖旧 t2；status v↑ activeToken null；0 cancelled；旧 t2 active 已清 |
| P31 | 新 active(t2) 存在 + 不可证明 malformed（缺 requestId 字段 / 非 Map / requestId:"1"） | 零状态修改（保留 t2/op/timers/lastSeen）；抛 invalid_clip_request | 若为当前 pending（异常构建）error→fallback tokenless 覆盖 Native 旧 reaction；Dart t2 随后由 status v↑ activeToken null/启动确认/TTL 收敛；过期损坏消息不会清掉更新状态 |

> 双方测试使用完全相同的样本值（P01–P31）；建议共享 fixture `app/test/fixtures/pet_clip_protocol_samples.json`（S4 新增）；Dart 与 Kotlin 均须验证，样本同时断言两端状态而非仅返回值。

### 7.8 Initial status、版本排序、冲突与健康判定（P0-5/P0-D/P0-1/P0-5）

**初始化：** 见 §7.17 的同步初始化协议。Runtime 创建时同步安装 channel handler/订阅，然后启动单次初始 `status()`（`STATUS_QUERY_TIMEOUT_MS=500ms`，单 in-flight 复用）；`ensureStatus(80ms)` 复用同一 in-flight；结果经 `applyStatus` 按版本排序。

**`applyStatus(map,{fromQuery})` 唯一入口：**

1. **解析：** 六键存在性与严格类型 → `hasClipStatusFields`；同时解析现有字段（windowAttached/showing/userPaused/packKey 等）。旧 Native（`hasClipStatusFields=false`）：只更新 `legacyStatus`；若 runtime 存在任何 clip 状态（Provisional/Active/Reconciliation）则 fail-closed 清除（诊断 `status_fields_missing`，无 Channel）；旧 Native 永不产生新 active。
2. **终止哨兵（先于常规版本逻辑）：** 若六键可解析且 `statusVersion == Long.MAX_VALUE` 或 `windowEpoch == Long.MAX_VALUE` → 进入饱和终止：清 Provisional/Active/Reconciliation+全部 timers；`_saturated=true`；`lastAppliedVersion=MAX`；诊断 `status_saturated`/`window_epoch_saturated`；忽略后续同 MAX 快照（幂等，不报 conflict）；此后 requestClip→`{accept:false}`。快照其余内容按终止合同（activeToken null/clock false/companion false/windowAttached false）校验；不再应用任何更早/同 MAX 变更。
3. **版本门控（hasClipStatusFields==true）：**
   - `version < lastAppliedVersion` → **直接丢弃**（任何字段包括 windowAttached=false/companion=true 都不产生副作用，不更新 baseline）。
   - `version == lastAppliedVersion`：规范化内容相同 → 重复无副作用；内容不同 → **协议违规**：不覆盖、不改 baseline/state，诊断 `status_version_conflict`，若为显式查询回复计入健康失败（T52）。
   - `version > lastAppliedVersion` → 接受（且若 version 到 MAX 按第 2 步终止处理，不进入普通应用）；更新 lastAppliedVersion/latestStatus；按顺序应用：
     1. **windowEpoch：** 若已有基线且新值 < 旧值 → 协议违规（拒绝整个快照，诊断 `window_epoch_regression`）；新值 > 旧值 → 清 provisional/active/reconcile + timers，诊断 `window_epoch_changed`，更新 lastWindowEpoch；首个新 Native 快照仅记录基线不清理（初装防误清）。
     2. **`windowAttached == false`** → 清 provisional/active/reconcile + timers（诊断 `window_detached`），仅在版本接受后。
     3. **`companionRendering == true`** → 清 provisional/active/reconcile + timers（诊断 `companion_takeover`）。
     4. **activeClipToken / clipClockRunning → 状态机（§8.2）：** Provisional 匹配→promote；Active 启动确认/暂停/恢复/见 token 消失清除；Reconciliation 匹配→转正/不匹配退出；clock 派生更新（含 windowAttached/companion=false 校验）。
   - 事件 handler 中 `applyStatus` 失败不得使 Dart isolate 崩溃；协议冲突/查询失败按规则计显式失败。

**情况对照（更新）：**

| # | 情况 | 行为 |
|---|---|---|
| 1 | Runtime 刚挂载尚无 status | `latestStatus=null`；requestClip 需 ensureStatus 成功才 grant；否则 false→tokenless |
| 2 | Native 已 SHOWN 用户立即 tap | ensureStatus 成功且六键可用/windowAttached/非companion → Provisional/grant；失败/超时→false，无幽灵 |
| 3 | 初始 status 查询成功 | 接受并记录版本/epoch 基线；后续直接用 latestStatus（仍受 TTL/确认约束） |
| 4 | 初始 status 查询失败/超时 | 不崩溃；latestStatus 保持 null；请求时重试；仍失败→reject；无 active/timer |
| 5 | status 事件先于查询结果 | 事件 V2 应用；查询 V1≤V2 丢弃；预算只按最终语义处理一次 |
| 6 | 查询结果晚于更新事件 | 版本比较；更高接受；同版本同内容 no-op；同版本异内容拒收；不同版本派生 clock 同值不重置 running/remaining |
| 7 | 长时间无新事件但 Channel 正常 | 不清理、不判失联；暂停可无限持续；健康查询 30s 成功（版本不变）只重置失败计数 |
| 8 | 显式查询失败/异常/协议冲突 | 记录 unhealthySince；有 Active/Provisional 时 2s 重试；连续≥10s 清状态（`status_unavailable_cleared`，无 Channel）；成功清零；Reconcile 有自己的 2s 窗口/查询超时 |
| 9 | `windowAttached=false` | 仅在接受的新版本快照生效；低版本/同版本冲突的 false 不影响新状态 |
| 10 | 旧 Native 缺任一六键 | `hasClipStatusFields=false`；拒绝 grant；异常已有状态 fail-closed 清（status_fields_missing）；无 active |
| 11 | 同 statusVersion 不同内容 | 协议违规：拒绝覆盖、保留原状态、诊断、计失败（T52） |
| 12 | Companion 接管/退出 | 进入：新版本 companion=true → 清；退出：companion=false、activeToken=null、windowAttached 按实际，不恢复旧 clip，新 tap 新 token |
| 13 | 终止哨兵 MAX | 清全部状态 + timers、进入饱和只读、拒绝 grant、不冲突循环（§7.14/T55） |
| 14 | `windowAttached` 缺失/类型错 | 六键校验失败→hasClipStatusFields=false；策略拒绝；异常已有状态按旧 Native fail-closed 清（P0-1） |

### 7.9 统一活动预算、启动确认与 Reconciliation 算法（唯一权威定义，Rev.4.2）

**常量（可注入 clock/timer，生产默认）：**

```text
NATIVE request timeout          CLIP_REQUEST_TIMEOUT_MS = 150     (Native 等 grant 上限)
Dart provisional TTL            GRANT_CONFIRM_TTL_MS      = 600     (从 grant 发送起算)
Native pending grace            NATIVE_PENDING_GRACE_MS   = 2000    (R3 pending 20 次总尝试 19*100=1900 + 调度余量)
Delivery slack                  DELIVERY_SLACK_MS         = 500
budgetMs = durationMs + NATIVE_PENDING_GRACE_MS + DELIVERY_SLACK_MS  (= durationMs + 2500)
Per explicit status call        STATUS_QUERY_TIMEOUT_MS   = 500     (单次调用超时；单 in-flight 复用，见 §7.17)
Initial status query            (同 STATUS_QUERY_TIMEOUT_MS = 500)
Request status ensure           ENSURE_STATUS_TIMEOUT_MS  = 80      (外层等待上限；复用 in-flight)
Health interval (active)        STATUS_HEALTH_INTERVAL_MS = 30000
Health retry                    STATUS_HEALTH_RETRY_MS    = 2000
Explicit failure grace          STATUS_FAIL_GRACE_MS      = 10000
Startup confirm first check     START_CONFIRM_FIRST_MS    = 1000
Startup confirm retry           START_CONFIRM_RETRY_MS    = 500     (1000,1500,2000,2500 最多 4 次查询)
Startup confirm max             START_CONFIRM_MAX_MS      = 3000    (硬清除上限)
Reconciliation window           RECONCILE_WINDOW_MS       = 2000
Reconciliation query interval   RECONCILE_QUERY_MS        = 500     (t=0,500,1000,1500 最多 4 次查询)
Reconciliation max              RECONCILE_WINDOW_MS       = 2000    (t=2000 硬退出，取消/作废迟到查询)
```

**规则：**

1. **Provisional：** 合法新请求通过策略后进入；TTL 600ms；不消耗 budget、不启动 budget timer；`settle(started)` 或 status 匹配 → Active；`fallback`/新合法请求/malformed 新候选/stale 不清/epoch 变化/windowAttached=false/companion=true/dispose → 清理。
2. **Provisional TTL 到期：** 若 identity/token/duration 有效 → 进入 **Reconciliation**（诊断 `clip_grant_unconfirmed`→`clip_reconcile_started`；取消 TTL timer）；否则 NoGrant。Reconciliation **不是 Active**：无 budget timer、不消耗预算、不阻塞新请求。
3. **Reconciliation（P1-7 精确化）：**
   - 进入时记录 token/gen/requestId/durationMs/baselineVersion；启动**单一 query timer**（按固定 cadence：立即/0ms 发起第 1 次，随后在 500/1000/1500ms 各一次，最多 4 次；每次 `status()` 单 in-flight 复用并单独 500ms 超时；若上一次仍 in-flight则跳过该 tick，不并发）与**硬截止 timer 2000ms**（另发；两者共用一个 serial family，退出时全部取消并递增 serial 使迟到 query 回调失效）。
   - 接受任何 status 事件/查询回复（经 §7.8 版本门控与六键合同）：
     * 新版本 `activeClipToken == reconcile.token` → 转正 Active（`startConfirmed=true, remainingMs=budgetMs` 从确认时刻起算，取消 reconcile timers，诊断 `clip_reconcile_adopted`），按当前 status 立即处理 pause/run。
     * 新版本 `activeClipToken != token`（含 null）→ 退出 Reconciliation（诊断 `clip_reconcile_absent`，取消 timers）。
     * `onClipDone` 匹配 gen/token → 退出（`clip_reconcile_done`，取消 timers）。
     * **匹配 `settle(started)` → promote Active unconfirmed**（§7.4；取消 reconcile timers；启动确认 1s/500ms/3s；诊断 `clip_settle_after_ttl`）；匹配 `settle(fallback)` → 退出（`clip_reconcile_settled_fallback`）。
     * `windowEpoch↑` / `windowAttached=false` / `companionRendering=true` / **终止哨兵 MAX** / dispose / 新合法请求 / malformed 新候选 / 六键缺失 → 退出（对应清理）。
     * 2000ms 到期 → 退出（`clip_reconcile_expired`），取消 timers、作废 in-flight query 结果；此后旧 onClipDone 为无状态合法 no-op。资源上界：最多 4 次查询、单 timer、无预算 timer。
4. **Active 建立：**
   - status 匹配 promote：`startConfirmed=true`、`remainingMs=budgetMs`，按当前 status 派生 clock 启停。
   - `settle(started)` promote（Provisional 或 Reconciliation）：`startConfirmed=false`、`remainingMs=budgetMs`、`startBaselineVersion` = 当前 `latestAppliedVersion` 的最大值（Promote 时读取）、启动启动确认状态机（§7.11）；budget 不运行；**不因 clock=false 无限等待**（3s 硬上限）。
5. **启动确认（§7.11）：**
   - 仅 `version > startBaselineVersion` 的已接受 status 参与：token 匹配 → `startConfirmed=true`，取消 start timers，按 clock 启停预算；token 不匹配 → `startSuspect=true` 并立即发起显式 `status()` 查询（单 in-flight/500ms 超时）；查询（接受后）仍不匹配 → 清 Active（`native_clip_not_started`）；查询匹配 → 确认；查询失败/版本≤baseline → 继续按 cadence 重试。
   - 定时查询：+1000ms 首次，随后 +1500/+2000/+2500ms（最多 4 次，单 in-flight 复用、每次 500ms 超时）；+3000ms 仍未确认 → 清 Active（`clip_start_unconfirmed`，无 Channel）；onClipDone 匹配/terminal/epoch/window/companion/pack 清理优先；不因相同版本或失败误判成功。
6. **clock 派生值（唯一）：** `clockForActive = latestStatus可用 && hasClipStatusFields（六键） && latestStatus.activeClipToken==active.token && latestStatus.windowAttached==true && latestStatus.clipClockRunning==true && latestStatus.companionRendering==false`。仅 `startConfirmed==true && clockForActive==true` 预算运行；unconfirmed 期间即使旧 status clock=true 也不运行。
7. **true→运行：** 若此前 paused：`runningSince=monotonicNow()`；按 `remainingMs` arm budget timer（新 serial）。同语义更新不重置 runningSince/timer/remaining。
8. **false→暂停：** 若此前 running：`elapsed=monoNow()-runningSince`；`remainingMs=max(0, remainingMs-elapsed)`；`runningSince=null`；cancel timer；若 remaining==0 → `expireLocally`。
9. **恢复：** 再次 true 且 confirmed：从当前 remaining 重新 arm；新 request 才重置满预算。
10. **timer 回调复核：** 每个 timer arm 时 `serial=++_timerSerial` 并捕获 serial+状态身份(active/reconcile/op/start)+requestId+token+expected kind；回调先校验 `serial==_timerSerial && !_disposed` 与状态身份匹配；不匹配丢弃。通过后读取最新 status/clock：若状态已替换/清除、clockForActive=false、启动确认到期逻辑→按最新状态处理；若仍 running 且 `monoNow()-runningSince >= remainingMs` → `expireLocally(serial, identity)`：cancel timer、清 active，**绝不向 MethodChannel 发送 TIMEOUT**。
11. **status 去重/冲突：** 同版本同内容丢弃；同版本异内容协议违规拒收并计失败；低版本丢弃；不同版本但派生 clock 相同仅更新快照字段，不触碰 timer/remaining。
12. **token 消失：** Active 且 confirmed 或 suspect 后新版本 `activeClipToken != token`（含 null）→ 立即静默清 active；启动确认阶段按 §7.11；Reconciliation 按规则 3。
13. **windowEpoch↑ / windowAttached=false / companion=true / 新请求(malformed 新候选或合法) / pack 变化 / 终止哨兵：** 立即清对应状态+timers（无 Channel）；stale malformed 不清。
14. **健康查询：** 仅 Active/Provisional 时按 30s interval 调 `status()`（500ms 超时/单 in-flight）；成功（版本不变/clock=false）只重置失败计数，不因静默清理；显式查询失败/协议冲突累计≥10s → 清 active/provisional（`status_unavailable_cleared`）；Provisional 另有独立 TTL；Reconciliation 独立 2s/4 次查询。
15. **旧 Native 缺字段：** `hasClipStatusFields=false` 不接受新 grant；异常已有状态立即 fail-closed 清（`status_fields_missing`），不发 Channel。
16. **loop/无 run：** loop 不创建 tokenized active/预算；drag 永不 requestClip；无任务时 authority 当前 generation 仍可用。

### 7.10 Channel 结果语义、应答表与版本契约（B6）

**枚举更名（U1）：** `ClipChannelOutcome { SUCCESS_ENVELOPE, NOT_IMPLEMENTED, ERROR_ENVELOPE }` 替代 `ClipSendResult { SENT, NOT_IMPLEMENTED, ERROR }`；`ClipChannelSender` 支持发送 `onClipRequestSettled`（方法名/payload 显式参数，不重试，异常仅诊断）。

**六层区分：** L1 平台往返 success/error/notImplemented → L2 Dart handler 存在 → L3 严格解析 → L4 匹配当前 provisional/active/reconcile（gen 先、token 后）→ L5 清状态/cancel timer → L6 Native 真实显示。`SUCCESS_ENVELOPE` 只覆盖 L1（+handler 执行完毕），**不代表 L4/L5/L6**。

**`onClipDone` 应答表（冻结不变，增加 Reconcile 匹配）：**

| 场景 | Dart 行为 | 平台回复 | Native Outcome/诊断 | 真实含义 |
|---|---|---|---|---|
| 合法且匹配 Active（gen/token 相等） | 解析→emit→匹配→清 active/cancel timers | success(null) | `SUCCESS_ENVELOPE` | L1–L5 成立 |
| 合法且匹配 Provisional | 解析→匹配→清 provisional/timer（Record if reconcile） | success(null) | `SUCCESS_ENVELOPE` | 片段已结束；清理 |
| 合法且匹配 Reconciliation | 解析→匹配→清 reconcile/timers（clip_reconcile_done） | success(null) | `SUCCESS_ENVELOPE` | 片段已结束；退出跟踪 |
| 合法但过期（gen/token 不匹配） | 解析→emit→丢弃 | success(null) | `SUCCESS_ENVELOPE` | 合法 no-op |
| 重复（状态已清） | 解析→no state 丢弃 | success(null) | `SUCCESS_ENVELOPE` | 幂等 |
| 无 active/provisional/reconcile | 解析→丢弃 | success(null) | `SUCCESS_ENVELOPE` | 合法无须处理 |
| 非法 token（null/非String/空/空白含 NBSP/Tab/LF/CRLF） | 抛 `PlatformException('invalid_clip_done')`，不 emit | error envelope | `ERROR_ENVELOPE` + 诊断 | 协议违规，不崩溃/不重试 |
| 非法 generation（0/负/3.5/7.0/NaN/±Inf/String/bool/null/越界） | 同上 | error envelope | `ERROR_ENVELOPE` | 协议违规 |
| 未知 reason（done/timeout/空/非String） | 同上 | error envelope | `ERROR_ENVELOPE` | 协议违规 |
| handler 未注册（`_listen` 未调用/engine teardown） | 无 handler | 空回复→notImplemented | `NOT_IMPLEMENTED` | Dart 未就绪 |
| Dart runtime 已 dispose（handler 已注销或残留） | 无 handler→notImplemented；若残留→解析合法丢弃/非法 error | notImplemented / success / error | 对应 Outcome | 合法 no-op；无状态变化 |
| Native 插件不存在 | Dart `push` 捕获 MissingPluginException；无 Native 调用 | 无 | 无 | 不崩溃；不把无事件当 natural |
| Channel 发送异常 | 未到 Dart | invokeMethod throw | `ERROR_ENVELOPE` 诊断 `clip_done_channel_failed:*` | 不重试不重播 |
| 旧 Dart default→actions→null（若收到） | default 返回 null | success(null) | 旧 Native 误记；新 Native 无合法 grant 不启动 tokenized，正常升级不触发 | 遗留兼容说明 |

**`requestClip` 处理应答表（更新 P1-A/P0-A）：**

| 场景 | Dart handler | 平台回复 | Native 结果 |
|---|---|---|---|
| 合法新请求 + 策略通过 | 清旧→serial/op→ensureStatus→Provisional→grant | success(`{accept:true,clipToken,runGeneration}`) | 校验通过→started 路径 |
| 合法新请求 + 策略拒绝（字段缺失/windowAttached=false/companion=true/pack 不符/饱和/token 溢出/ensureStatus 失败） | 清旧→NoGrant→`{accept:false}` | success(`{accept:false}`) | fallback tokenless |
| stale malformed（Map 且 requestId 合法 int 1..MAX 且 <=lastSeen，其余任意） | **零状态修改**→返回 `{accept:false}` | success(`{accept:false}`) | 当前 pending 非旧 id，旧回调/回复忽略；不影响新状态 |
| 新候选 malformed（requestId 合法 int > lastSeen，其余非法） | **唯一 malformed 清旧分支：** serial++、清旧状态+timers、lastSeen=id→抛 `invalid_clip_request` | error envelope | finishFallback tokenless（覆盖旧 reaction；0 cancelled）；旧 Dart active 已清 |
| 不可证明 malformed（requestId 缺失/非 int/0/负/越界/非 Map） | **零状态修改**（不清旧/timers/serial/lastSeen）→抛 `invalid_clip_request` | error envelope | 若为当前 pending fallback tokenless；旧 Dart 状态由新版本 status/启动确认/TTL 收敛；无新 active |
| 请求处理意外异常 | 若 op current 清 op/NoGrant→抛 `clip_request_failed` | error envelope | finishFallback |
| 旧/重复 requestId（≤lastSeen，结构合法） | 不改状态→`{accept:false}` | success(`{accept:false}`) | 当前 pending 不受影响 |
| 旧 Dart（default→actions→null） | 返回 null | success(null) | 视为非法 grant→立即 fallback tokenless |
| 旧 Dart 无 handler / 未监听 | 无 handler | notImplemented | fallback tokenless |
| 新 Dart runtime dispose 后（handler 注销但通道仍有 dispatch） | channel 明确返回 `{accept:false}`（若 handler null）；或 notImplemented（若未 listen） | success(false)/notImplemented | fallback；迟到 grant 忽略 |
| handler 挂起/通道异常 | 无回复/异常 | 150ms 超时/error | fallback + settle fallback；迟到 grant 被忽略 |
| 结构合法并发请求（旧请求 await 中） | 新请求同步 supersede；旧请求恢复返回 false | success(false) 对旧，grant/false 对新 | 仅最新 requestId 的 grant 匹配 pending |

**`onClipRequestSettled` 处理：** 合法匹配 → promote/clear/earlyOutcome；不匹配 requestId 忽略；malformed → `invalid_clip_settled` error（Native 只诊断，不重试）；重复忽略。

**版本协商裁决：** 保持 Rev.3 结论——**成套 APK 升级，无版本握手方法**。Native 仅拿到新 Dart 合法 grant 才启动 tokenized；旧 Dart 无法给合法 grant → 新 Native 永不发 onClipDone；状态六键合同新增字段旧 Dart 忽略；新 Dart 遇旧 Native 缺任一六键（含 windowAttached）→拒绝 grant/无 active。开发混装仅保证 fallback 不崩、不误报。

### 7.11 启动确认状态机（P0-D/P0-4/P1-7）

**Active 启动字段：** `startConfirmed: bool`、`startBaselineVersion: int`（promote 时读取 `latestAppliedVersion`）、`startSuspect: bool`、`startDeadlineAt`（created + 3000ms）、`startTimer`（serial 校验）、`startQueryTimer`（与 startTimer 共用 serial family）、`startQueryInFlight`。

| 事件 | 前置 | 动作 | 后继 |
|---|---|---|---|
| status（已接受，version > baseline）token 匹配且非 terminal/companion/window 失效 | Active unconfirmed | `startConfirmed=true`；取消全部 start timers；按当前 clock 启动/暂停预算；诊断 `clip_start_confirmed` | Active 正常 |
| status（已接受，version > baseline）token 不匹配（含 null） | Active unconfirmed | `startSuspect=true`；若 `startQueryInFlight==false` 立即发起显式 status()（单 in-flight/500ms 超时，复用 inFlight）；不立即清（防迟到旧事件误清） | 等待查询/新事件 |
| 显式查询结果（已接受，version > baseline）token 匹配 | Active unconfirmed | 确认并取消全部 start timers | Active 正常 |
| 显式查询结果（已接受，version > baseline）token 不匹配 | Active unconfirmed | 清 Active+timers（诊断 `native_clip_not_started`，无 Channel） | NoGrant |
| 显式查询结果 version≤baseline 或查询失败/超时 | Active unconfirmed | 保持 unconfirmed；失败计入显式健康失败；按 cadence 重试直至 max | 继续等待 |
| `onClipDone` 匹配 token/gen | Active unconfirmed | 清 Active+timers | NoGrant |
| terminal MAX / windowEpoch↑ / windowAttached=false / companion=true / pack 变化 / malformed 新候选 | 任意 | 清 Active+timers（无 Channel） | NoGrant |
| 启动查询 cadence：+1000ms 首次，随后 +1500/+2000/+2500ms（最多 4 次；单 in-flight；每次 500ms 超时） | unconfirmed | 到点且未 in-flight 发起 status()；到点仍 in-flight 则跳过本次（不并发）；继续安排下一次直至 +3000ms | 继续 |
| 启动定时到 +3000ms 仍未确认 | unconfirmed | 清 Active+timers（诊断 `clip_start_unconfirmed`，无 Channel）；作废 in-flight 查询结果（serial 失效） | NoGrant |
| Active 已 confirmed 后 | — | 启动确认结束，走正常 token/clock/预算规则 | — |
| 迟到/乱序查询结果（serial 不匹配或状态已非 Active unconfirmed） | 任意 | 丢弃（零状态修改） | 不变 |

**硬要求：** 不允许 Active 无限等待启动确认；启动期限独立于 budget；不用 fixed wall budget 掩盖；旧版本 status 不参与判定；同版本异内容协议违规拒收；所有查询单 in-flight、每调用 500ms 超时、总查询最多 4 次；3s 硬清。

### 7.12 并发请求操作模型与 stale malformed 分类（P0-A/P0-2）

```dart
class _RequestOp {
  final int serial;          // _requestSerial 快照
  final int requestId;
  final ParsedClipRequest parsed;
  int packGeneration;        // 入口时快照；await 后必须相等
  String? earlyOutcome;      // "fallback" if settle(fallback) arrived before provisional
  bool get isCurrent => !runtime._disposed && serial == runtime._requestSerial;
}
```

**规则（Rev.4.2 更新）：**

1. **入口分类（固定顺序）：**
   a. `disposed` → 返回 false（若 handler 尚在；通道层无 handler 同）。
   b. **stale 探针：** 纯解析 args；若 Map 且 requestId 是严格 int 1..MAX 且 `<= lastSeenRequestId` → **stale**：零写入返回 `{accept:false}`（无论其余字段是否 malformed）。
   c. **新候选：** requestId 合法 int 且 `> lastSeenRequestId`：执行完整结构与数值范围校验；
      - 非法 → `serial=++_requestSerial`；同步清旧 op/provisional/active/reconcile+`_supersedeTimers()`；`lastSeen=requestId`；抛 `invalid_clip_request`（唯一 malformed 清旧分支）。
      - 合法 → `serial=++_requestSerial`；同步清旧状态/timers；`lastSeen=requestId`；创建 `_RequestOp(serial,requestId,parsed,packGeneration=_packGeneration)`；进入异步 ensureStatus。
   d. **不可证明（requestId 缺失/非严格 int/越界/args 非 Map）：** 零状态写入（不动 serial/lastSeen/旧状态/timers）；抛 `invalid_clip_request`；后续旧状态由 status/TTL/启动确认收敛。
2. **每个 `await` 后与创建 Provisional 前的原子检查：** 必须 `op.isCurrent && op.packGeneration == _packGeneration && !_saturated`；否则返回 `{accept:false}` 零写入（不清新状态、不删新 timer、不改 lastSeen）。
3. **写状态原子段：** 检查 current 与创建 Provisional、启动 TTL、启动 pended/记录 baseline 在同一同步段完成（中间无 await）；Dart 单线程保证无插入。
4. **early settle：** `settle(fallback)` 匹配当前 in-flight `op.requestId` 且尚无 Provisional/Reconcile → `op.earlyOutcome='fallback'`；op 恢复后不建 Provisional 返回 false；settle 匹配已有 Provisional/Reconcile 按 §7.4。
5. **旧 op 的 Reject/异常/超时：** 一律返回 `{accept:false}`（或通道已注销），零状态修改；不清理新请求状态；当前 op 超时 ensureStatus → NoGrant false；当前 op 意外异常 → 清 op/NoGrant 抛 `clip_request_failed`；新候选结构错误按规则 1c。
6. **dispose：** `_disposed=true; _requestSerial++; cancel 全部 timers; clear state; unregister own handler; cancel subscriptions`；之后任何 continuation/回调检查 disposed → no-op/false；初始 status 查询等异步结果一律零回写。
7. **packGeneration：** binding pack 变更 listener 使 `_packGeneration++`；in-flight op 恢复检查失败→false（不建 Provisional）；新请求重新读取 pack。
8. **测试基线：** T49（逆序并发）、T53（stale malformed / unproven malformed / 新 malformed）、T33（early settle）、T22/T44/T54（dispose/Provider）。

### 7.13 Pack / animation / duration / reload 与 windowEpoch 协作（专项 10 + P1-5）

1. **校验两端一致：** `durationMs` 必须 1..600000 且等于 Dart `currentPetPackProvider` 中 `animations[animation]!.durationMs`；Native 构造请求用 `loaded.pack.reaction(kind)` 的 `anim.totalMs`；broker 在 grant 前再次校验 `loadedKey` 未变、pack 仍含该 animation 且 kind 映射仍为该 animation、`totalMs==request.durationMs`、`!companion`，否则 `finishFallback`（不启动 tokenized）。
2. **Dart 监听与初始基线（P0-3/P1-5）：** `overlayClipBindingProvider` 先 `ref.listen<PetPack?>(currentPetPackProvider)`（`fireImmediately:false`），再同步 `ref.read` 初值设为 `_packBaseline`，**初值只记基线不调用 onPackChanged**。后续仅当 `!identical(prev,next)` 且 `next != _packBaseline`（`PetPack` 无 `==`，新对象即变化）时更新基线并调用 `runtime.onPackChanged(next)`：清 Provisional/Active/Reconciliation + timers（诊断 `pack_changed`），`_packGeneration++`；runtime 的 `packReader` 仍用 `() => ref.read(currentPetPackProvider)` 动态读取最新。
3. **不得 watch：** 不得将 `currentPetPackProvider` 放进 runtime/authority provider 本体的 `ref.watch`（触发 Provider 重建，见 §8.4）。
4. **在途请求：** op 记录入口 `packGeneration`；await 后若 `_packGeneration` 改变 → 返回 `{accept:false}` 不建 Provisional（诊断 `pack_changed_during_request`）；Native 侧可能已 fallback tokenless，一致。
5. **同 packId reload 与 windowEpoch：** Native `reloadPack` → `ensurePack(reload=true)` 完成后 `removeWindows()`（`windowEpoch++`）→ `evaluate()`；即使无 `windowAttached=false` 中间事件，新 status 版本带新 epoch → Dart 清旧；Dart pack listener 若收到新 pack 对象亦清；两者独立且幂等（先到先清，后到无状态 no-op）。即使 listener 未触发（pack对象未变），epoch 仍清。
6. **旧 Active 与新 pack：** pack change 清所有状态，旧 onClipDone 无匹配忽略；新请求新 token；Native 新窗口/新 epoch。

### 7.14 终止饱和哨兵、requestId 边界与数值边界（专项 7/8/9 + P0-5）

1. **终止哨兵（MAX/MAX；P0-5）：** 正常快照只用 `statusVersion`、`windowEpoch ∈ [0, Long.MAX_VALUE-1]`；`Long.MAX_VALUE` 保留为终止饱和哨兵，正常内容变化绝不产生。触发条件：需要递增 statusVersion 而当前为 MAX-1；或需要递增 windowEpoch 而当前为 MAX-1；或任一已为 MAX 仍需变化（防御）。
2. **Native 终止序列（主线程原子、幂等）：**
   a. `statusSaturated=true`；broker 禁用（取消 pending timer；若 Pending → RESOLVED(fallback) + best-effort settle fallback）；停止调用 requestClip/grant，不再接受新 tokenized。
   b. 安全清理现有 clip/surface：`player.endReaction()` 丢弃（无 onClipDone/CANCELLED）、`clips.reset()`、`stopCompanion(restorePixels=false)`、`stopLoop()`、退出/移除窗口（`windows.retire()`/移除视图，不递归调用会递增 epoch 的普通 removeWindows）、`activeClipToken=null`、`windowAttached=false`、`companionRendering=false`、`showing=false`；饱和态下 `evaluate()` 不再 attach 窗口/请求身份（保持无窗口、无 tokenized，直至进程重启）。
   c. 生成并冻结终止快照：`statusVersion=Long.MAX_VALUE`、`windowEpoch=Long.MAX_VALUE`、`activeClipToken=null`、`clipClockRunning=false`、`companionRendering=false`、`windowAttached=false`、`showing=false` 及其余现有字段实际值；保存为 `terminalStatus`；`status()` 永远返回该快照；若 listener/producer 可用发送事件一次。
   d. 不环绕 0/负数；不重用；不产生任何新 status 内容（终止快照固定）。
3. **Dart 终止处理（§7.8 第 2 步）：** 六键可解析且任一 `statusVersion==MAX` 或 `windowEpoch==MAX` → 清 Provisional/Active/Reconciliation+全部 timers；`_saturated=true`；`lastAppliedVersion=MAX`；诊断 `status_saturated`/`window_epoch_saturated`；此后 `requestClip` 返回 `{accept:false}`；忽略后续 MAX 快照（幂等不报冲突）；事件丢失时下一次显式 `status()` 查询（健康/启动/Reconcile）返回终止快照同样清理；若查询也失败，预算/健康 grace 兜底但仍进入 saturated 状态（最后一次查询/失败计数）。绝不把 MAX 当普通版本继续应用。
4. **requestId 边界：** Native broker `begin` 前若当前 id==`Long.MAX_VALUE` 不再递增/不发请求（诊断 `clip_request_id_exhausted`，直接 tokenless 一次）；Dart 收到 `requestId==MAX` 且 >lastSeen 可正常处理一次，随后 lastSeen=MAX，任何后续合法 id 均 stale 返回 false；不回绕/重用。
5. **codec/数值边界：** Flutter `StandardMessageCodec`：Integer(int32)/Long(int64) 写出均解码为 Dart `int`（64 位有符号）；Dart 传入 32 位内为 Kotlin `Integer`、超出为 Kotlin `Long`；Kotlin 校验接受 `Byte/Short/Int/Long` 并统一 Long>0，拒绝 `Float/Double`（3.5/7.0/NaN/±Inf）、`BigInteger`、`String`、`Boolean`、null；Dart `is int` 拒绝 `double`（`7.0 is int == false` 实测）；协议范围 1..`Long.MAX_VALUE` 两端一致；status 六键 int 字段严格整数。旧 Native 缺字段不伪造默认值参与合同，只置 `hasClipStatusFields=false`。
6. **token/generation 溢出：** 见 §7.1（token seq MAX / runtimeInstance 饱和→null→reject→tokenless；generation 饱和→reject→tokenless；不回绕/不复用）。

### 7.15 Broker 相位与播放分离 + Timer 身份复核（专项 11/12）

1. **Broker 相位：** `enum BrokerPhase { IDLE, PENDING, RESOLVED }`（`RESOLVED` 记录 `lastResolvedId/outcome` 并在下一次 `begin` 或 reset 时回到 IDLE；任何状态都可 `begin` 新请求，先处理旧 Pending/RESOLVED）。**Broker 相位不表示播放状态**：`Playing` 由 `FrameClock.reacting/reactionClip` 判定；broker 为 IDLE 时 player 仍可能在播放 tokenized clip（已 started）；broker 为 PENDING 时旧 clip 可能仍在播放直到新决策/reset；禁止用 `phase==IDLE` 推断“当前无播放”。
2. **Timer 身份：** Dart 所有异步定时均走统一 `_armTimer(serial family, delay, callback)`：每次 arm/cancel 递增 `_timerSerial`；回调闭包捕获 `serial` 与期望状态身份（op/reconcile/active token/requestId）；执行前校验 `serial == _timerSerial && !_disposed && state identity 匹配`；不匹配直接丢弃。`remainingMs/runningSince` 仅在 running 状态更新；pause/resume 按 §7.9 规则；`expireLocally` 只能由匹配当前串号的 budget timer 触发；TIMEOUT 永不出站 MethodChannel。
3. **Native broker timer：** 150ms 超时 timer 同样捕获 `requestId` 并与当前 Pending id 对比；旧 timer 回调不得结算新 pending；`reset`/新 begin/companion/detach 取消 timer。
4. **同主线程竞争顺序（P1-1）：** broker begin/timeout/grant 回调均在主线程串行：若 timeout 回调先执行 → 状态 RESOLVED(fallback)、取消/忽略此后 grant；若 grant 回调先执行且通过校验 → 取消 150ms timer，之后 timeout 不再触发；begin 替换旧 Pending 时先结算旧 id fallback + 取消旧 timer + 分配新 id，旧 id 的任何迟到回调因 id/相位不匹配忽略。失败/拒绝 Companion 接管不走“暂停”，见 §6.5/§8.1。

### 7.16 预算、pending grace 与启动确认/Reconciliation 的时间关系（P1-6）

| 组成 | 最坏时间/规则 | 与预算关系 |
|---|---|---|
| Native pending 重试 | `PENDING_RETRY_LIMIT=20` 为总失败 show 尝试（含首次）；19 次 100ms 重试 ≈1900ms；末次尝试后有 100ms 余量 → `NATIVE_PENDING_GRACE_MS=2000` | 覆盖 pending 重试窗口（实测 1.9s + 调度/帧延迟 100ms 余量） |
| delivery slack | 状态发布/settle 发送/Channel 往返/确认帧展示余量 500ms | `DELIVERY_SLACK_MS=500` |
| budget | `budgetMs = durationMs + 2500ms` | 覆盖 Native 正常播放 `durationMs` + pending grace 2000ms + 500ms 延迟余量；正常 confirmed 后从确认时刻起算 |
| 启动确认 | Active unconfirmed 不消耗预算、不启动 budget timer；查询 +1000/1500/2000/2500ms（最多 4 次，单 in-flight/500ms 超时），+3000ms 硬清 | 确认成功后 `remainingMs=budgetMs` 全新起算；最坏 Active 保留时间（自 settle started）= `START_CONFIRM_MAX_MS + budgetMs = 3000 + duration + 2500`；期间无预算消耗但由 3s 硬上限约束；提前核验 status 匹配/onClipDone/状态清除则远小于该上界 |
| Reconciliation | TTL 600ms 后进入；窗口 2000ms，查询 t=0/500/1000/1500（最多 4 次，每次 500ms 超时），t=2000 硬退出；adopt 时 `remainingMs=budgetMs` 从确认时刻起算 | 最坏 Active 保留（自 grant 起）= `GRANT_CONFIRM_TTL_MS(600) + RECONCILE_WINDOW_MS(2000) + budgetMs`；期间无 Active/无预算 timer；adopt 前未观察时间不扣预算（保守上界），由 onClipDone/后续 status 提前清 |
| 健康 grace | 显式查询失败累计 10000ms 才清（有 Active/Provisional）；普通无事件静默不计失败 | 作为通道失效兜底，不替代正常 token/status 清理；不影响 startup/reconcile 自身期限 |
| 计时器串号 | 所有 TTL/startup/reconcile/budget/health timer 共用 serial family；arm/cancel 递增并捕获状态身份 | 旧 timer 回调（包括 saturate/exit 后迟到）一律丢弃，不触发误清/误停 |

**结论：** `duration+2500ms` 足以覆盖 Native 播放+pending 重试+状态/事件延迟；启动确认与 Reconciliation 期间的额外保留均被各自 3s/2s 硬期限界定，不会无限悬挂；所有超时只做 Dart 本地清理，绝不向 Native 发送 TIMEOUT 事件。

### 7.17 Provider/binding 初始化与初始快照顺序（P0-3）

**冻结协议（全部同步段无 await，Dart 单 isolate）：**

1. **Runtime Provider（`overlayClipRuntimeProvider`，零 watch，non-autoDispose）创建顺序：**
   1) `channel=ref.read(petOverlayChannelProvider)`；`authority=ref.read(runGenerationAuthorityProvider)`；构造 `OverlayClipRuntime(channel, authority, packReader: () => ref.read(currentPetPackProvider))`。
   2) **先注册 `ref.onDispose(runtime.dispose)`**。
   3) **同步安装 channel 集成**：`channel.setClipRequestHandler(runtime.handleRequest)`；`channel.setClipSettledHandler(runtime.handleSettled)`；订阅 `clipDoneEvents`、`statusChanges`（触发 `_listen` 一次）；保存 subscriptions。**必须在返回前完成**，避免此后到达的 requestClip 无 handler 或首个 status 事件丢失。
   4) 启动单次初始 `status()` 查询（`unawaited`；每次调用 500ms 超时、单 in-flight 复用；`_initialQuerySerial` 随 dispose 失效）；不阻塞 provider 构造。
   5) 返回 runtime。Runtime 所有状态字段仅在构造后同步初始化完成（`_initialized=true`）。
2. **Binding Provider（`overlayClipBindingProvider`，零 watch，non-autoDispose）创建顺序：**
   1) `runtime=ref.read(overlayClipRuntimeProvider)`；`authority=ref.read(runGenerationAuthorityProvider)`（同一实例）。
   2) **先安装监听（全部 `fireImmediately:false`，不产生同步回调）：** `ref.listen<PetState>(petStateProvider, ...)`、`ref.listen<PetSignals>(petSignalsProvider, ...)`、`ref.listen<PetPack?>(currentPetPackProvider, ...)`。
   3) **同步初值同步：** `state=ref.read(petStateProvider)`；`signals=ref.read(petSignalsProvider)`；`authority.observe(state.target, signals.runs)`；`runtime.observeBusinessSnapshot(state/signals)`；读取 `initialPack=ref.read(currentPetPackProvider)`，设 `_packBaseline=initialPack`（**仅记录，不调用 onPackChanged，不清 clip 状态，不递增 packGeneration**）。
   4) 后续回调：PetState/PetSignals 任一回调 → `final s=ref.read(petStateProvider); final g=ref.read(petSignalsProvider); authority.observe(s.target, g.runs);`（幂等，避免闭包旧值）；Pack 回调 → 仅当 `!identical(prev,next)` 且 `next != _packBaseline` 时 `_packBaseline=next; runtime.onPackChanged(next)`（`PetPack` 无 `==`，新对象即变化）。
   5) Provider dispose 时 Riverpod 自动移除 ref.listen；无需手工 cancel；runtime 清理独立由 runtime provider onDispose 执行。
3. **Bridge Widget：** `ref.watch(overlayClipBindingProvider)` 仅触发首次创建/保活；不拥有/不 dispose runtime；`petOverlayBridgeProvider` 继续推 PetState，互不依赖顺序。Bridge 未挂载时无 runtime handler：Native requestClip → 无 handler/notImplemented → tokenless fallback，无状态；挂载后按上述顺序就绪。
4. **初始 status 乱序：** 初始查询结果与事件都走 `applyStatus`；事件版本高则旧查询结果丢弃；查询超时计显式失败；重复版本内容相同 no-op；同版本不同内容拒绝（T40/T52）。
5. **dispose 并发：** dispose 同步 `_disposed=true; serial++; cancel timers/subscriptions; clear state; unregister own handler（校验身份）`；之后初始查询返回、status/settle/done 回调、timers 均零写入（T54/T22）。
6. **测试（T54）：** 预置 PetState/Signals/Pack 后创建容器+绑定：observe 恰一次、初始 pack 不触发 onPackChanged/不清状态/不递增 packGeneration；挂载后立即变更 PetState/Signals 都命中 authority.observe；pack 变化恰通知一次并清状态+packGeneration++；初始 status 查询晚于事件被丢弃；runtime 创建后立即 requestClip handler 可用；dispose 期间/之后初始查询结果零回写；Provider identity 稳定/监听唯一/dispose 顺序独立。

### 7.18 作用域、生命周期与双 Engine 隔离表（P1-3/P1-4/P1-5）

| 对象/字段 | 作用域 | 创建/初值 | 重置/递增 | 溢出/失效 | 跨 Engine/Container |
|---|---|---|---|---|---|
| `ClipTokenSequence.runtimeInstance` | Dart 进程/isolate 静态 | 首次 runtime 创建递增（1,2,...） | 每次 OverlayClipRuntime 新实例 +1 | 到 MAX 饱和→tryNext null→reject tokenless | 同 isolate 多 Container 亦不同前缀；新 isolate 从 1 重新 |
| `ClipTokenSequence.seq` | 单个 runtime | 1 | 每次签发 +1 | 到 MAX→null；不重置/不复用 | disposed runtime 不再签发；新 runtime 新前缀 |
| `requestId` | Native `PetOverlay` 单例 broker，进程作用域 | 1 | 每次 `begin` +1 | 到 MAX 不再分配/不发请求→tokenless 一次；不回绕 | `removeWindows/reloadPack/resetProducer/detach/companion` 均不重置；仅进程死亡/新进程归零 |
| Dart `_lastSeenRequestId` | 单个 runtime 实例 | 0 | 合法新候选（含 malformed 新候选）更新为该 id；stale 更新不改 | MAX 后所有请求 stale false | Container dispose 后新 runtime 归零，可接受当前 Native 新递增 id；旧 isolate 事件不可达 |
| `_requestSerial` | runtime | 0 | 每次入口分类变更（stale probe 不算）在合法新候选/malformed 新候选/dispose +1 | 不回绕（理论上 int 64 位极大；饱和不再变化） | 旧 runtime continuation 因 disposed+serial 失效 |
| `_packGeneration` | runtime | 0 | 每次真实 pack 变化（不含初始基线） +1 | — | 旧 op 检查失败；pack 变化清状态 |
| `windowEpoch` | Native PetOverlay | 0 | 每次 removeWindows +1 | MAX-1 触发终止哨兵（§7.14），不回绕 | detachProducer resetProducer→removeWindows 使 epoch++；新 Engine 继续递增 |
| `statusVersion` | Native PetOverlay | 0 | 每次 status 内容变化 +1 | MAX-1 变化触发终止哨兵，不回绕 | 进程持续；Dart lastApplied 随 runtime 新实例归零但终止哨兵仍识别 |
| producer token | Native 每 Engine Plugin | `attachProducer` 生成 | `attach` 新 token；`detachProducer(token)` 仅拥有者生效 | 旧 token 失效 | 旧 Engine 迟到 detach 被 `producer.detach(token)` 拒绝（`PetOverlay.kt:289`），不能清新 listener（T16/T29/T45） |
| Broker 相位/定时器 | Native PetOverlay | IDLE / 无 | begin→PENDING；决策→RESOLVED；reset/companion/detach 取消 timer | 迟到回调按 id/相位忽略 | 进程单例；新 Engine attach producer reset 不重置 requestId；旧回调不匹配新 pending |

**双 Engine 隔离要点：** 旧 Engine 的 Dart runtime 随 isolate/容器销毁执行 dispose（serial++/timers cancel/handler unregister）；若容器异常存活，旧回调因 disposed/serial 零写入；旧 Plugin detach 先 `setMethodCallHandler(null)`/`clipForwarder=null` 再 `detachProducer(oldToken)`（token 校验防误清新 listener）；`resetProducer` 清 broker pending/timer/removeWindows；新 Engine attach 用新 token/listener/forwarder，requestId 继续递增，旧迟到 reply 在 broker 回调因 id/相位不匹配忽略；旧 Dart onClipDone 无法跨 isolate 到达新 Engine。以上为设计/源码确认，S10 需双 Engine instrumentation 实测（T16/T29/T45）。

---

## 8. 生命周期状态机（双方，含 Rev.4.2 P0-1..P0-5 与 P0-A..P0-E/P1-A）

### 8.1 Native `ClipRequestBroker` 状态机（唯一决策；相位≠播放）

**相位：** `IDLE`（无 pending/无待决响应）、`PENDING(requestId, kind, animation, durationMs, ticketRef, packKey, deadline)`、`RESOLVED(requestId, outcome)`（记录 lastResolved 用于拒收旧回复；下一次 begin/reset 回 IDLE）。**播放状态独立**由 `PetPlayer.reacting/reactionClip` 表示（见 §7.15），broker 不提供 `isPlaying` 语义。

| 事件（主线程/可注入单线程调度） | 前置 | 动作 | 后继 |
|---|---|---|---|
| `begin(kind,anim,duration)` | 任意相位 | 若旧 Pending：尽力 `settle(old,"fallback")` 并作废；若当前 id == Long.MAX → 不发请求，诊断 exhausted，若窗口/pack 有效且非 companion 则 tokenless 播放一次；否则 id=++；建 Pending；150ms timer（带 id）；调用 Listener.requestClip | PENDING |
| `onGrant(requestId, payload)` | PENDING 且 id 匹配 | 校验 exact grant（§7.3）；invalid / accept:false / 非Map / null → `finishFallback`；有效且 ticket/loaded/pack/animation/duration 未变且 !companion → `playReaction(anim,false,ActiveClip)`（覆盖旧 reaction）→ `publishStatus()` → `sendSettled(id,"started")` → RESOLVED(started)；有效但窗口/pack/companion 失效 → 不播放，`sendSettled(id,"fallback")` best effort → RESOLVED(fallback) | RESOLVED |
| `onReplyError/NotImplemented/Exception(requestId)` | PENDING 且 id 匹配（或任意迟到） | 匹配当前：`finishFallback`（诊断对应）；不匹配：忽略 | RESOLVED/不变 |
| 迟到/重复/旧 requestId 回调 | 任意 | 完全忽略（不播放、不 settle、不改状态） | 不变 |
| timeout(150ms) | PENDING 且 id 匹配 | `finishFallback`：RESOLVED(fallback)；settle(fallback) best effort；若窗口/ticket/pack 有效且 !companion → `playReaction(anim,false,clip=null)` tokenless 一次；否则不播 | RESOLVED |
| `finishFallback`（拒绝/非法/异常 reply） | PENDING | 取消 timer；RESOLVED(fallback)；settle(fallback) best effort；窗口/pack 有效且 !companion → tokenless 播放一次；无 cancelled；Dart 旧 active 由请求入口/status 清除（Native tokenless 覆盖旧 reaction） | RESOLVED |
| `reset(reason)`（removeWindows/reload/engine detach/pack 失效/**Companion 接管**） | PENDING | 取消 timer；RESOLVED(fallback)；若 listener/producer 可用 → settle(fallback) best effort；**不播放 tokenless**（companion 接管场景） | RESOLVED/IDLE |
| `reset` | RESOLVED/IDLE | 清 lastResolved 可选；broker 归 IDLE；播放仍由 PetOverlay/removeWindows/Companion 按各自路径清 | IDLE |
| `companion takeover` | 任意 | 由 PetOverlay 调 `reset("companion")` + `player.endReaction()` 丢弃 + `clips.reset()` + publishStatus | IDLE；播放清 |

**不变量：** ① 每 id 至多一个 started/fallback 决策；② 超时/fallback/reset 后任何 grant 不可启动；③ 重复 grant 不重复启动；④ 新请求作废旧 pending/回复；⑤ reset 不产生播放/不发 CANCELLED；⑥ broker 相位与 FrameClock 播放独立，不得互相混用；⑦ 到 MAX 不回绕。

### 8.2 Dart `OverlayClipRuntime` 状态机（Rev.4.2：并发/启动确认/Reconciliation/终止哨兵）

**核心状态：** `_disposed`、`_saturated`、`_requestSerial`、`_currentOp(serial,requestId,earlyOutcome,packGeneration)`、`_lastSeenRequestId`、`_state ∈ {NoGrant, Provisional, Active(startConfirmed/startSuspect/startBaseline/remaining/runningSince/requestId), Reconciliation(requestId,token,gen,baseline,deadline)}`、`_lastAppliedVersion/lastWindowEpoch`、`_packGeneration/_packBaseline`、`_timers(serial family)`。

| 事件 | 前置 | 动作（每步先校验 current/disposed） | 后继 |
|---|---|---|---|
| stale malformed（合法 int requestId ≤ lastSeen，无论其余字段） | 任意非 disposed | 零状态修改（不动 serial/lastSeen/旧状态/timers）；返回 `{accept:false}` | 不变 |
| 不可证明请求（requestId 缺失/非 int/0/负/越界/非 Map） | 任意 | 零状态修改；抛 `invalid_clip_request` | 不变（旧状态待 status/TTL 收敛） |
| 新候选（合法 id>lastSeen）结构非法 | 任意 | `serial++`；同步清旧 op/provisional/active/reconcile+timers；`lastSeen=id`；抛 `invalid_clip_request` | NoGrant（Native fallback tokenless 覆盖旧） |
| 新候选结构合法 | 任意非 disposed | `serial++`；同步清旧状态/timers；lastSeen=id；建 RequestOp；`await ensureStatus`（单 in-flight/500ms 超时复用）；每个 await 后校验 current/packGeneration/disposed | RequestOp→Provisional 或 NoGrant |
| op 恢复时非 current/disposed/packGeneration 变 | await 后 | 零写入；返回 `{accept:false}` | 不变 |
| op.earlyOutcome==fallback | op current | 清 op→NoGrant；返回 false | NoGrant |
| ensureStatus 失败/超时/策略拒绝/饱和 | op current | 清 op→NoGrant；返回 false；诊断对应 | NoGrant |
| 策略通过（同步原子段） | op current | 再校验 current/packGen/!saturated；创建 Provisional{requestId, identity, budgetMs, baseline=lastAppliedVersion, ttl=600ms}；启动 TTL(serial) | Provisional |
| `settle(started)` 匹配 Provisional | Provisional | promote Active：`startConfirmed=false; startBaseline=lastAppliedVersion; remaining=budgetMs; startDeadline=+3000ms; start timers(1000/1500/2000/2500)`；取消 TTL | Active unconfirmed |
| `settle(fallback)` 匹配 Provisional/op | Provisional/op | 清状态 / 记录 op.earlyOutcome；取消 timers | NoGrant |
| TTL 600ms 到期（serial 匹配 Provisional） | Provisional | 取消 TTL；诊断 grant_unconfirmed→reconcile_started；进入 Reconciliation{token,gen,requestId,baseline=lastAppliedVersion,deadline=+2000ms}；启动 query cadence(0/500/1000/1500)/deadline timers | Reconciliation |
| status 新版本匹配 `activeClipToken==provisional.token` | Provisional | promote Active（`startConfirmed=true, remaining=budgetMs`，按 clock 启停）；取消 TTL | Active |
| Reconciliation 收到匹配 `settle(started)` | Reconciliation | promote Active unconfirmed（baseline=lastAppliedVersion，remaining=budgetMs，启动确认 timers，取消 reconcile timers，诊断 `clip_settle_after_ttl`） | Active unconfirmed |
| Reconciliation 收到匹配 `settle(fallback)` | Reconciliation | 退出→NoGrant；取消 reconcile timers；诊断 reconcile_settled_fallback | NoGrant |
| Reconcile 查询/事件：新版本 token 匹配 | Reconciliation | 转正 Active（confirmed=true, remaining=budgetMs 从当前时刻，取消 reconcile timers，诊断 adopted；按 clock 运行/暂停） | Active |
| Reconcile：新版本 token 不匹配（含 null） | Reconciliation | 退出，诊断 absent，取消 timers | NoGrant |
| Reconcile `onClipDone` 匹配 | Reconciliation | 退出，诊断 reconcile_done，取消 timers | NoGrant |
| Reconcile 2000ms 到期 | Reconciliation | 退出，诊断 reconcile_expired，取消/作废 timers/in-flight query | NoGrant |
| status 新版本匹配且非 terminal/companion/window | Active unconfirmed | 确认：startConfirmed=true; suspect=false；取消 start timers；按 clock 启停预算 | Active |
| status 新版本 token 不匹配（含 null） | Active unconfirmed | suspect=true；若未 in-flight 发起显式 status()（单 in-flight/500ms 超时）；不立即清 | Active unconfirmed |
| 显式查询接受后版本>baseline 仍不匹配 | Active unconfirmed | 清 Active+timers；诊断 native_clip_not_started；无 Channel | NoGrant |
| 显式查询失败/版本≤baseline | Active unconfirmed | 保持 unconfirmed；失败计入健康失败；cadence 重试至 +3000ms | Active unconfirmed |
| 启动到 +3000ms 未确认 | Active unconfirmed | 清 Active+timers；诊断 clip_start_unconfirmed；作废 in-flight；无 Channel | NoGrant |
| status 新版本 token 匹配/clock=true | Active confirmed | paused→running（runningSince=now，arm remaining）；同语义不重置 | Active running |
| status 新版本 token 匹配/clock=false | Active confirmed | running→扣 elapsed 保存 remaining；cancel timer；remaining==0→expireLocally | Active paused |
| status 新版本 token 不匹配且 confirmed/suspect | Active | 静默清 Active+timers；诊断 native_clip_cleared；无 Channel | NoGrant |
| 匹配 `settle(fallback)` 到 Active（requestId/token 一致） | Active | 清 Active+timers（诊断 native_clip_settled_fallback，异常乱序防御） | NoGrant |
| `settle(started)` 到 Active/unconfirmed 重复 | Active | 幂等忽略（不重置预算/启动定时） | 不变 |
| status terminal：statusVersion==MAX 或 windowEpoch==MAX（六键可解析） | 任意 | 清 Provisional/Active/Reconciliation+全部 timers；`_saturated=true`；lastApplied=MAX；诊断 status_saturated/window_epoch_saturated；此后拒绝 grant；忽略后续 MAX 快照 | NoGrant(saturated) |
| status `windowEpoch↑` / `windowAttached=false` / `companionRendering=true` / pack 变化 / 新请求 / malformed 新候选 | 任意有状态 | 清对应状态+timers（诊断对应；无 Channel） | NoGrant |
| status `hasClipStatusFields=false`（缺任一六键含 windowAttached） | 有状态 | fail-closed 清全部；诊断 status_fields_missing | NoGrant |
| status 同版本异内容 / 低版本 | 任意 | 同版本异内容拒收+诊断 conflict+计失败；低版本直接丢弃；均不改状态 | 不变 |
| status 新版本普通应用 | 任意 | 版本门控→epoch→windowAttached=false→companion=true→token/clock 状态机（§7.8） | 按规则 |
| `onClipDone` 匹配 Active/Provisional/Reconcile | 对应状态 | 清状态+全部 timers；记录诊断 | NoGrant |
| `onClipDone` malformed | 任意 | 抛 invalid_clip_done error；不改状态 | 不变 |
| `onClipDone` 不匹配/重复/无状态 | 任意 | 合法 no-op；success | 不变 |
| budget timer 到期（serial/身份匹配且 confirmed+running） | Active | expireLocally：清 Active+timers；**无 MethodChannel** | NoGrant |
| 任意迟到 timer/query 回调 | 任意 | serial 不匹配/状态身份不匹配/disposed → 丢弃零写入 | 不变 |
| 健康查询失败累计≥grace | Active/Provisional | 清状态+timers；诊断 status_unavailable_cleared；无 Channel | NoGrant |
| `dispose` | 任意 | `_disposed=true; _requestSerial++; cancel 全部 timers/subscriptions; clear state; 注销 own handler`；后续回调零写入 | Disposed |

### 8.3 Native 可见性/暂停/重载/Companion 与 status 真值表（Rev.4.1）

| 场景 | `lastVisibility` | overlay `looping` | `reactionLoops`/activeToken | `animationsOn`/dimmed/systemShown/companion | `activeClipToken` | `clipClockRunning` | `companionRendering` | Dart 行为 |
|---|---|---|---|---|---|---|---|---|
| one-shot tap 正常播放 | SHOWN | true | false / token=t | true / false / true / null | `t` | **true** | false | 确认后预算 running |
| tap pending 重试（≤20 次） | SHOWN | true | false / token=t | 同上 | `t` | **true** | false | 预算继续（覆盖 grace） |
| tap natural confirm/end | SHOWN | true | reaction 清 | true | `null` | false | false | onClipDone 已清；status 再确认 |
| pending abandon（无事件） | SHOWN | true | reaction 清 | true | `null` | false | false | confirmed 后 token 消失→立即清 |
| drag tokenless loop | SHOWN | true | reactionLoops=true / clip=null | true | `null` | **false** | false | 无 Active；不耗预算 |
| PAUSED（screen off） | PAUSED | false | false / token=t 保留 | true / ... | `t` | **false** | false | 暂停预算；保留 Active |
| still（reduceMotion 或系统动画关） | SHOWN | true | false / token=t | **false**(animationsOn) | `t` | **false** | false | 暂停；保留 |
| dimmed（userPaused） | SHOWN | false | token=t | dimmed=true | `t` | **false** | false | 暂停；保留 |
| **Companion 接管（方案 A）** | SHOWN | false（companion 启动 stopLoop） | **reaction 清 / activeToken=null**（startCompanion 显式 endReaction+clips.reset） | animationsOn true / companion=true | **`null`** | **false** | **true** | **清 Provisional/Active/Reconciliation（companion_takeover）；无 Channel** |
| Companion 退出 | SHOWN | 重新 startLoop/drawStill | base 状态；无旧 token | companion=false | `null` | false（base） | **false** | 旧 clip 不恢复；新 tap 新 token |
| Companion 失败接管（geometry/构造失败） | 原状态 | 不 stopLoop/不终止 clip/不置 companionView（除非已在更早路径 stopLoop 则恢复条件 loop） | 原 token 保留（若存在）；无 companion=true 发布 | animationsOn/... | 原 token | 原值 | **false** | 不清理状态；继续正常跟踪；companionFailed/fallback 按既有路径处理 |
| 终止饱和（MAX/MAX） | 任意→无窗口 | false（停止） | 全清（broker 禁用/endReaction 丢弃/clips.reset/stopCompanion/removeWindows 静默） | — | `null` | **false** | false | 收终止快照或查询→清全部状态+timers、饱和只读、拒绝新 grant（T55） |
| HIDDEN/权限/包失效/removeWindows | HIDDEN | false | reaction 清 | — | `null` | false | false | windowEpoch↑/windowAttached false/token null → 清 |
| 同 packId reload 完成 | 重新 SHOWN 或 HIDDEN | 重新 startLoop | 新 player 无旧 token | — | `null` | false | false | windowEpoch↑（+pack listener）→ 清旧 |
| SHOWN 恢复（screen on/解除 still） | SHOWN | true | false / token=t | true | `t` | **true** | false | 从 remaining 恢复预算 |
| 启动确认中（settle started 已到，status 未匹配） | SHOWN | true | false / token=t（最新 status 可能仍旧版本） | — | 最新 status 值 | 按最新 status | false | Active unconfirmed；不耗预算；1s 查询/3s 上限 |

**windowAttached 合同注：** 上表 `windowAttached` 为同一快照字段（`petView != null && isAttachedToWindow`），必须与五字段一起通过六键校验并参与 statusVersion；Companion 激活可 `windowAttached=true, companionRendering=true`；`showing` 仅旧 UI 字段不参与时钟/策略（§7.6）。

### 8.4 生命周期所有权表与 Provider 场景表（P0-4/P0-B/P0-3）

**源码事实（§2.7）：** Riverpod 3.4.3 `Provider` 默认 `isAutoDispose=false`，但 `ref.watch` 依赖变化会 `invalidateSelf`→`runOnDispose`→重新 `create(ref)`。因此“稳定实例”必须由**零 watch** 保证，而非仅靠非 autoDispose。

**Provider 场景矩阵（P0-B 必需）：**

| 场景 | Runtime 是否重建 | Authority 是否重建 | 是否 dispose/清理 | 实际行为 |
|---|---|---|---|---|
| PetState 更新 | **否** | **否** | **否** | `overlayClipBindingProvider` 的 `ref.listen<PetState>` 回调调用 `authority.observe(state.target, runs)`；runtime 不改对象 |
| PetSignals 更新 | **否** | **否** | **否** | 同上 listener 读取最新 signals 调 `observe`；runtime/authority 同一实例 |
| target 切换 | **否** | **否** | **否** | listener 观察到新 target/run key → `authority.observe` 必要时 generation++；runtime 对象不重建、当前 clip 状态不因 target 改变自动清（由业务/请求/状态规则处理） |
| pack 更新（含同 id reload） | **否** | **否** | **否** | `ref.listen<PetPack?>(currentPetPackProvider)` → `runtime.onPackChanged` 清 Provisional/Active/Reconcile + timers，`_packGeneration++` |
| Bridge 卸载 | **否** | **否** | **否**（只停 widget 自身 `ref.listen`/voiceFallback） | 非 autoDispose root Provider 保留；binding provider 仍存活其 `ref.listen` 继续工作（容器不销毁） |
| Widget rebuild | **否** | **否** | **否** | `ref.watch`/`ref.read` 复用同实例；订阅不重复安装 |
| ProviderContainer dispose | 销毁（disposed） | 销毁（丢弃） | **是**：runtime `ref.onDispose` 取消 timers/subscriptions、清状态、注销 handler；binding provider 自动撤销 listeners；authority 无资源随容器丢弃 | 不依赖 Provider 销毁顺序；runtime dispose 不访问 authority；dispose 后异步回调 no-op/false |

**对象生命周期表：**

| 对象 | 拥有者 | 创建 | 销毁/清理 | Widget rebuild | Bridge 卸载 | ProviderContainer dispose | Flutter Engine detach |
|---|---|---|---|---|---|---|---|
| `RunGenerationAuthority`（`runGenerationAuthorityProvider`，零 watch） | ProviderContainer | 首次 `ref.read`（binding/runtime 首读） | 容器销毁丢弃（无 timer） | 不重置 | 不销毁 | 丢弃（重建从 1） | isolate 销毁；新引擎新容器从 1 |
| `overlayClipBindingProvider`（零 watch） | ProviderContainer | Bridge `ref.watch`/首次读 | 容器销毁撤销 listeners | 不重建 | 不销毁（listener 持续） | 撤销全部 ref.listen | 随 isolate 销毁 |
| `OverlayClipRuntime`（`overlayClipRuntimeProvider`，零 watch，non-autoDispose） | ProviderContainer | binding Provider `ref.read`/Bridge 首读 | `ref.onDispose`：cancel 全部 timers/subscriptions、清状态、注销 request handler、Disposed | 不销毁 | 不销毁 | 完整 dispose | isolate/容器销毁同 dispose；若容器异常存活：无新事件，显式查询失败/epoch/饱和清理 |
| `PetOverlayChannel`（plain Provider） | ProviderContainer | 首次读取 | 无 dispose；`_listen` 安装一次；容器销毁失效 | 不重建 | 不销毁 | 无额外清理；不卸载全局 method handler | isolate 销毁；Native detach 清平台 handler；新 isolate 新 channel |
| `PetOverlayBridge`（widget） | Widget 树 | 页面挂载 | widget dispose 仅 voiceFallback=null；不触发 runtime dispose | 不销毁 runtime | 仅停自身挂载；其它挂载点仍可 | 随容器销毁 | 随引擎销毁 |
| `ProviderContainer`（`ProviderScope` main.dart:54） | Flutter App/Engine | 引擎启动 | 引擎销毁/测试 dispose → 所有非 autoDispose Provider dispose（顺序无依赖假设） | 不受影响 | 不受影响 | 自身销毁触发 runtime dispose | 随引擎 |
| `Flutter Engine` | Android embedding | 插件 attach | detach：Dart isolate 销毁（容器 dispose）+ Native plugin 清理 | 不适用 | 不适用 | 随引擎 | 触发双端清理；无 Dart 显式 detach 回调 |
| Native producer / `PetOverlayPlugin` | 每 Engine Plugin | onAttachedToEngine | onDetachedFromEngine：handler null→forwarder null→detachProducer（listener=null+resetProducer→broker.reset+removeWindows/clips.reset/windowEpoch++）+ evaluate | 不适用 | 不适用 | 不适用 | 清理；新 Engine 新 token/listener/窗口；旧 producer/forwarder 不能发送 |
| `ClipRequestBroker` / `PetPlayer` | PetOverlay 进程单例 | init/首次 | removeWindows/reload/companion/detach reset；进程存活直至杀进程 | 不适用 | 不适用 | 不适用 | detach reset；新 attach reset；requestId 进程内单调（MAX 不回绕） |

**单一规则（冻结）：** `runGenerationAuthorityProvider`、`overlayClipRuntimeProvider` **内部禁止 `ref.watch`/`ref.listen` 任何动态业务 Provider**（仅 `ref.read` 稳定依赖）；动态观察统一放 `overlayClipBindingProvider`：**先安装 `ref.listen`（`fireImmediately:false`）→ 同步 `ref.read` 初值 observe → 记录 `initialPackBaseline`（不触发 onPackChanged/不递增 packGeneration）**；之后变化回调读最新 state/signals、pack 变化才 `onPackChanged`（§7.17）。Runtime Provider 创建先 `ref.onDispose` → 同步安装 channel handler/订阅 → 单次初始 status 查询。`PetOverlayBridge` 仅首次读取/保活，页面卸载/Widget rebuild **不销毁** runtime/authority/binding。不得实现“Bridge unmount 即 dispose”。`ProviderContainer` dispose 时 runtime onDispose 全清；binding `ref.listen` 自动移除；dispose 后初始查询/迟到回调零写入。

### 8.5 请求/授权/生命周期不变量（测试断言基线，Rev.4.2）

1. 每次 `requestClip` 最多一个最终决策（started 或 fallback，二选一且仅一次）；Dart 一次调用最多回一个 grant/false/error。
2. 请求操作串行身份：任何 `await` 后与写状态前必须验证 `op.serial==_requestSerial && !disposed`；旧 op 永不创建 Provisional/覆盖/清理新状态；**三段式 malformed**：stale/unproven 零修改，仅合法新 requestId 的 malformed 清旧+lastSeen+抛错。
3. Dart Provisional 不消耗 budget；未获 started/status 匹配前不升级为 Active；Active 必须经启动确认（settle 路径）或在 3s 内 fail-closed 清除。
4. Provisional TTL 到期必须进入有界 Reconciliation（2s/500ms 查询）或直接退出，不无限保留；Reconciliation 不产生 Ghost Active、不阻塞新请求、有明确 deadline 与单 timer。
5. Native 超时/fallback/reset/companion 后到达的 grant 绝不启动 tokenized；重复/迟到 grant 不重复启动；异常回复统一 fallback；tokenless fallback 覆盖旧 reaction 不产生 cancelled，Dart 旧 active 必须已清或随 status/启动确认清。
6. 新 request/malformed 使旧 pending/provisional/active/reconcile 失效；旧回复/旧 settle/旧 onClipDone 不污染新请求（requestId/token/gen 双校验）。
7. 相同 packId reload / removeWindows / Companion：`windowEpoch`、`activeClipToken=null`、`companionRendering=true`、pack listener 共同保证 Dart 清旧状态；不依赖 packId/windowAttached 中间态。
8. 状态版本：低版本丢弃、同版本同内容幂等、同版本异内容协议违规拒收、窗口字段（windowAttached=false）仅在版本接受后生效；`statusVersion/windowEpoch` 不环绕。
9. Provider 身份：PetState/PetSignals/target/pack 更新及 Bridge 卸载/Widget rebuild 均不重建 Runtime/Authority；dispose 只在 Container 销毁；dispose 后迟到回调零写入。
10. 所有 Provisional/Active/Reconciliation 的清除永不调用 MethodChannel（无 TIMEOUT/取消事件）；Native 只发 `onClipRequestSettled`（best effort）与 `onClipDone`。
11. **stale/unproven malformed 绝不修改状态**：仅合法新 requestId (>lastSeen) 的结构非法候选才清旧+更新 lastSeen；stale malformed 返回 false；不可证明抛错但零写入（T53/P29–P31）。
12. **初始化无竞态**：Runtime 先 onDispose→handler/订阅→初始查询；Binding 先 listen→sync read→initialPackBaseline 不触发 onPackChanged；同步段无 await；dispose 后初始查询/回调零回写（T54）。
13. **边界收敛唯一**：TTL→Reconcile 后匹配 settle started→Active unconfirmed（或 fallback→NoGrant）；启动 1s/500ms 查询最多4次、500ms 单次超时、3s硬清；Reconcile 0/500/1000/1500最多4次查询、2s硬截止；所有 timer/query serial 校验（T50/T56）。
14. **终止哨兵唯一**：正常快照只用 0..MAX-1；任一 MAX/MAX 快照触发 Native 静默清理并冻结；Dart 事件或查询收到任一 MAX 立即清全部+饱和只读+拒绝 grant，不按冲突循环（T55/P28）。
15. **六键合同唯一**：hasClipStatusFields 校验五新增字段+windowAttached 必填 bool；windowAttached 参与内容/版本/同源快照；缺失/类型错按旧 Native 处理（T37/T51/T52/P20/P29）。

---

## 9. 兼容性与升级策略

### 9.1 版本组合矩阵（同 APK 原子升级，不做版本握手）

| Native | Dart | 行为 |
|---|---|---|
| 新（六键/settle/Companion A/终止哨兵） | 新 | tap requestClip→Provisional grant→Native 校验启动→settle started/status→Active（启动确认）→播放→onClipDone；drag tokenless；Companion 接管清旧 clip；完整生命周期 |
| 旧（R6，无 requestClip/新 status 字段） | 新 | 旧 Native 不调 requestClip；Dart `hasClipStatusFields=false`；永不创建 Active；tap/drag 按旧行为；不崩 |
| 新 | 旧（无 requestClip handler/新 onClipDone case） | 旧 `_listen` default→actions→null → Native 视为无效 grant → **立即 tokenless fallback**；不启动 tokenized，不向旧 Dart 发 onClipDone；旧行为保持 |
| 旧 | 旧 | 当前基线行为 |
| 任一 | 桌面/无插件 | `push` 捕获 MissingPluginException；无事件；无 active；不崩 |
| 任一 | WebView Companion 活跃 | `onPoke` 走 companionView.tap，不请求身份；新 Native 若从 sprite tap 接管则终止旧 tokenized（方案 A），旧 Native 保持旧冻结行为；Companion 页面行为不变 |
| 混装新 Native+新 Dart 但 status 缺任一六键（五字段+windowAttached，异常构建） | 新 | `hasClipStatusFields=false` → 拒绝 grant（tokenless）；若异常已有状态立即 fail-closed 清（status_fields_missing）；无 active |

### 9.2 旧包/旧行为

- 旧包（无 `visual`）：不依赖 `PetVisual`；`PetPack.visual` 可空不影响；PetStage/Native 旧渲染保持。
- tokenless：`FrameClock` 以 `reactionClip==null` 分流；N1–N38/283 tests 语义不变。
- drag：永远 tokenless loop；打断 tap 仅旧 tap 一次 CANCELLED；drag end/cancel 0 事件；removeWindows 0 事件。
- Companion 旧 surface：页面内交互/渲染不变；新行为仅是在新 Native 下接管时清理不可见的 sprite tokenized clip（不恢复、不事件）。
- 旧 `playMs`/`playOf`：仅 PetStage/旧路径；tokenized 时长用 Native `anim.totalMs` 经 request，不读 playMs。
- 无新磁盘格式/无迁移；无 `presentationRevision`/`reactionToken`/第二 Channel/TIMEOUT 事件。
- **Status 六键合同（Rev.4.2）：** 旧 Native 缺 `windowAttached` 或任一五字段 → hasClipStatusFields=false；旧 Dart 忽略新增字段；新 Native 正常快照只用 0..MAX-1，MAX/MAX 仅终止饱和哨兵。
- **饱和降级：** 达到终止饱和后 Native 静默清理 tokenized clip/窗口并冻结终止快照，Dart 饱和只读、拒绝 grant；仅进程重启恢复，不回绕/不复用。

### 9.3 升级/重启/重连

- 升级：整套 APK 替换；无跨版本组件混装；六键合同新增字段旧 Dart 忽略；新 Dart 缺任一六键（含 windowAttached）拒绝 grant/清状态。
- 进程被杀/重启：双端同进程状态丢失；新 runtime generation=1、token runtime 前缀新；Native 不重放旧 clip；requestId/statusVersion/windowEpoch 进程内重置（与旧进程事件不可能跨进程到达）。
- Engine detach/attach：§8.4；旧 forwarder/producer 失效；Dart 容器销毁；旧事件不达新 Engine；新 Engine 新 runtime 新 token 前缀。
- Host 重连/快照：`since` 保留/替换规则见 §7.1；变化保守自增；无变化不增（R04 保留）。
- 同 packId reload：`windowEpoch` 递增 + status 新快照 + Dart pack listener 清状态；新请求新 token；旧事件 token 不匹配丢弃。
- Companion 切换：方案 A 终止 tokenized；退出后保持 base 状态；不重放旧 clip。

### 9.4 B8 历史文档冲突（本轮不改，S13 更新）

| 位置 | 冲突 | Rev.4.2 处理 |
|---|---|---|
| `pet_visual.dart:7` | 引用不存在的 `pet_presentation.dart` | 标过时；U4 可选单行注释；不引入该文件 |
| `RISK_REGISTER.md:83-96` R04 | `hash(...)`、无 run 保持 0、`presentationRevision` | 更新为 §7.1 Authority/组合身份；无 run≥1；删除 revision 兜底；保留 R04 限制 |
| `RISK_REGISTER.md:35-57` 等 | 历史 `pet_presentation.dart`/`endTap`/600ms `_tapTimer` | 标历史/废弃；当前无这些符号 |
| `RISK_REGISTER.md:456-464` R31 | “不新建第二套播放命令” | 说明同 Channel 新增 `requestClip`/settle 为授权握手，不是第二 Channel/第二播放链路；更新 R31 |
| `INTEGRATION_PREP.md:88-119,201-202,291-310,341` | 历史 controller/600ms/revision/`clipDone` 拼写 | 标历史调研；协议以 `onClipDone`/Rev.4.1 为准 |
| `FINAL_IMPLEMENTATION_PLAN.md:36,218-219,580,620-635,721-722` | presentationRevision/600ms/hash 方案 | 标被 Rev.4.1 取代 |
| `E3_CLIP_LIFECYCLE_DESIGN.md` §0 B1-a/B2-a/§8.6/§11.3/11.4/§12 | 阶段 4 挂起/生产全 tokenless/旧状态；Rev.4/4.1 旧 Companion/非法请求表述 | S13 更新：保留三键 onClipDone；新增 requestClip/settle/status 六键合同/所有权/状态机/并发/Companion A+失败接管/Reconciliation/终止哨兵；B1-a/B2-a 标被阶段 4 决策取代 |
| `BATCH1_REPORT.md:183` | 引用历史 controller | 标历史 |
| `ClipEventForwarder.kt:3` | “Only SENT means Dart heard it” | U1 随枚举更名修正为平台 envelope 语义 |
| Rev.1–Rev.4.1 报告 | 旧方案/旧字段/固定 wall timeout/旧 Companion、非法请求、R60、无条件 malformed 清旧/MAX 不发状态/五字段缺 windowAttached 表述 | 附录 A 记录差异；以 Rev.4.2 为准 |

---

## 10. 全周期实施计划（S1–S14；顺序/提交边界/回滚原则不变；Rev.4.2）

> **执行前提：** Rev.4.2 经 G1 针对性复核通过并签署，且批准 U1、U2、U3（U4 可选）。每阶段独立提交；不得 push/merge/reset/rebase/amend/cherry-pick；不得改冻结范围；遇到必须越界先提出解冻申请并停止。S1–S14 顺序不变；以下为 Rev.4.2 修订后的完整阶段任务（每阶段全部证据/依赖/接口已在本次审计收集，编码阶段不再补架构调查）。

### 10.0 S1–S14 全周期依赖图、输入输出与阶段接口（Rev.4.2）

**依赖图：**

```text
S1 基线与冻结核验
 └─► S2 架构冻结与 U1/U2/U3 批准
      └─► S3 Dart 身份/Authority（零 watch）
           └─► S4 Channel 解析/六键 status 合同
                └─► S5 Runtime/并发/Provider/binding/初始化
                     └─► S6 Native Broker/Plugin/异常回复 (U1)
                          └─► S7 Native 生命周期/epoch 内部计数/Companion 接管/失败路径 (U1)
                               └─► S8 六键 status/五字段+windowAttached/Companion 发布/终止哨兵 (U1+U2)
                                    └─► S9 启动确认/Reconciliation/预算/查询超时/溢出/边界 (U2)
                                         └─► S10 跨端/协议/双 Engine 集成测试
                                              └─► S11 真机验收（设备/权限/Companion/PAUSED/录屏/logcat）
                                                   └─► S12 全量回归
                                                        └─► S13 文档/风险/协议收尾 (U3)
                                                             └─► S14 交付验收/提交链/证据包
```

**阶段接口与输入/输出矩阵（每阶段含验证命令、验收、失败回滚见 §10 S1–S14 正文）：**

| 阶段 | 前置 | 输入 | 输出/修改文件 | 验证命令（摘） | 验收要点 | 失败/回滚 |
|---|---|---|---|---|---|---|
| S1 | 无 | 2026-12-15 审计基线文档/证据包 | 只读基线日志 | 三条基线 + git 检查 | 与 §1 一致，clean/冻结空 | 停止报告；无提交 |
| S2 | S1 | Rev.4.2、G1 条件 | G1 签署记录/U1–U4 批准结论 | 无 | 人工/ChatGPT 明确批准；未批停 | 停在审计 |
| S3 | S2/U2 | §7.1 身份规则 | 新增 `clip_identity.dart`、`run_generation.dart` + 两测试 | Dart 定向+全量+analyze | 身份/溢出/Authority 零 watch/身份稳定/442 | revert S3 |
| S4 | S3 | §7.2–§7.5、§7.6 六键合同、P01–P31 | 新增协议解析文件；修改 `overlay_channel.dart`（handler/status 解析/查询超时包装在 S5? 见下）；扩展 fake + tests | Dart 定向+全量+analyze | P01–P31 Dart 解析/六键严格/error envelope/不落 actions | revert S4 |
| S5 | S3/S4/U2 | §7.12 三段式/§7.17 初始化/§7.9 边界 | 新增 runtime/binding；改 bridge；新增 runtime/binding 生命周期测试 | Dart 定向+全量+analyze | 并发 T49、stale malformed T53、Provider 初始化 T54、无幽灵/零回写/442 | revert S5（重开 R61/R65） |
| S6 | S4/S5/U1 | §7.3 broker/异常回复、§8.1 | 新增 `ClipRequestBroker.kt`；改 `PetOverlay.kt`/`PetOverlayPlugin.kt`/`ClipEventForwarder.kt`/`ClipChannelSender.kt`；Kotlin tests | Kotlin pet 全量 | broker 单决策/异常回复 fallback/Pending 竞争/T34–T36/283 回归 | revert S6（Native 回落 tokenless） |
| S7 | S6/U1 | §6.5 Companion/§7.13 reload/§8.1 | 改 `PetOverlay.kt`/Plugin/Broker；`windowEpoch` 内部计数；Companion 接管重排；Kotlin tests | Kotlin pet 全量 | reload 同 id/epoch 内部递增、drag 计数、Companion 成功终止/失败不终止、T16/T17/T48/T51 | revert S7（重开 R63） |
| S8 | S5/S6/S7/U1+U2 | §7.6/§7.14、§8.3 | 新增 `ClipStatusPolicy.kt`；改 FrameClock/Coordinator/PetOverlay（六键/版本/终止哨兵/发布触发）；Dart status 应用/派生；tests | Kotlin + Dart 定向 + 全量 | 六键/同源版本/同版本冲突/Companion 状态/终止哨兵清 Active/T37/T38/T52/T55 | revert S8（重开 R58/P0-1/P0-5） |
| S9 | S5/S8/U2 | §7.4/§7.9/§7.11/§7.16/§7.17 | 改 runtime/binding（启动确认、Reconcile 查询 cadence/超时/迟到 settle、预算、terminal/饱和、packGeneration）；fake + tests | Dart 定向+全量+analyze | T50/T55/T56/T52/T27/边界与查询上界/无泄漏 | revert S9（重开 R60/R64） |
| S10 | S6–S9 | P01–P31、T01–T56 | 新增跨端测试 + instrumentation（若设备） | Dart/Kotlin 全量 + connected test（无设备记录未执行） | 协议样本一致/跨端竞态/双 Engine 或明确未执行 | 回对应阶段修复；仅回退测试提交 |
| S11 | S10/设备 | 设备/权限/APK | 设备证据（logcat/录屏/记录） | adb logcat/screenrecord | S11 矩阵全证据；未执行标注 | 回 S6–S9 修复重跑 S10/S11 |
| S12 | S1–S11 可执行项 | 全部提交 | 回归日志/XML/analyze/git 检查 | §12.4 全量 | 全绿/冻结仅批准文件/clean | 修复后重跑；回退缺陷提交 |
| S13 | S12/U3 | 文档同步项/风险/Rev.4.2 规则 | 三份主文档+历史标注（+U4 可选） | analyze/test/diff --check | 文档与代码/测试/风险一致 | revert 文档提交 |
| S14 | S1–S13 | 提交链/证据包 | 最终四部分报告/证据包 | 构建与 git 检查 | 硬验收满足或如实标注未执行；未 push | 不适用 |

**阶段接口核对结论：**
- 无未声明的跨阶段接口：S3 只产出身份/Provider，S4 只产出解析/Channel 分发（含 `windowAttached` 六键严格解析与可注入 status 查询超时 helper，S5 使用），S5 产出 runtime/并发/binding 初始化（依赖 S4 解析模型），S6 产出 Native broker/发送（不依赖 Native status 新字段，Dart 在 S10 前用 fake），S7 产出内部 epoch 计数/Companion 终止（**不发布** status 字段；发布统一 S8），S8 产出六键 status/版本/终止哨兵，S9 产出启动确认/Reconciliation 查询与预算边界，S10 联合验证；S13 仅文档。
- 同一文件修改均跨连续阶段且独立提交：`PetOverlay.kt`（S6→S7→S8）、`PetOverlayPlugin.kt`（S6→S7）、`overlay_channel.dart`（S4→S8/S9 如需查询超时/helper，按 S4 先定义）、`overlay_clip_runtime.dart`（S5→S9）、`overlay_clip_binding.dart`（S5→S9 如需 pack baseline 已在 S5）、`fake_overlay_native.dart`（S4→S8→S10）；无并行提交冲突。
- 测试依赖：无新 pubspec/Gradle 依赖；`flutter_riverpod 3.4.3`、现有 `ProviderContainer`/`TestDefaultBinaryMessengerBinding` 可覆盖 Dart；注入 clock/timer scheduler 代替新增 fake_async；Kotlin JVM 纯逻辑（Broker/StatusPolicy/FrameClock/Coordinator）；Android instrumentation 仅 S10 设备/模拟器，S11 真机；当前环境 `adb devices` 空、CI 不触发本分支且 pet job 249-266 无 instrumentation→S10 instrumentation/S11 必须记为未执行前置，不阻断 G1 审批但阻断最终通过。
- 回滚与风险重开关系见 §15；各阶段失败不跨阶段合并提交。



### S1 — 基线与冻结核验

- **目标：** 确认起点与 Rev.4.2 基线一致。**前置依赖：** 无。**允许修改：** 无（只读记录）。**禁止修改：** 全部。
- **实施步骤：** 核对 branch/HEAD（应为 `cea558f3` 或经批准的后续交付基线）/status/origin/ahead-behind；重跑 Dart `test/pets`、analyze、Kotlin pet；记录 `adb devices`；确认冻结 diff 空；保存原始日志。
- **必须新增/更新测试：** 无新增；保存基线日志。**测试命令：** §12.4 三条基线命令 + `git status --short` + `git diff --name-only`。
- **通过条件：** 与 §1.1/§1.2 一致（442 / 283 / analyze 0 errors 0 warnings 19 infos）；不一致停止报告，不切分支/不改历史。**失败处理：** 停止并报告差异。**回滚：** 不适用。**提交边界：** 无提交。

### S2 — 架构决策冻结与解冻批准

- **目标：** 冻结 Rev.4.2 全部协议/状态机/生命周期/测试矩阵，批准 U1/U2/U3（及可选 U4）。**前置依赖：** S1。**允许修改：** 无。**禁止修改：** 全部。
- **实施步骤：** 批准 Rev.4.2 与 U1/U2/U3；逐项确认 Rev.4.2 五个 P0（六键 status、三段式 malformed、初始化顺序、边界收敛、终止哨兵）与 P1-1..P1-8 结论、P0-A..P0-E/P1-A 保持关闭、requestClip/grant/settle P01–P31、Provisional+Reconciliation、requestSerial、零 watch Provider+binding、启动确认状态机、Companion 方案 A/失败接管、T01–T56、G0–G8；确认无新增冻结范围。
- **必须新增/更新测试：** 无。**测试命令：** 无。**通过条件：** 人工/ChatGPT 明确签署；G1 八项条件（§14）全部满足；未批 U1/U2 → 停在审计，不编码。**失败处理：** 返回补充审计，不进入 S3。**回滚：** 不适用。**提交边界：** 无代码提交。

### S3 — Dart 身份层与 Authority 稳定 Provider（P0-6/P0-B 部分）

- **目标：** `ClipIdentity`、`ClipTokenSequence`（溢出 fail-closed）、`RunInstanceKey`、`RunGenerationAuthority` 及**零 watch** `runGenerationAuthorityProvider`。**前置依赖：** S2（U2 批准）。**允许修改：** 新增 `app/lib/pets/clip_identity.dart`、`app/lib/pets/run_generation.dart`；新增 `app/test/pets/overlay/clip_identity_test.dart`、`run_generation_test.dart`。**禁止修改：** 冻结文件、Native、`overlay_channel.dart`、`overlay_clip_runtime.dart`（S5 才建）。
- **实施步骤：** ① ClipIdentity 严格校验；② TokenSequence：静态 runtime 计数 + seq，`tryNext()` 溢出 null，测试可注入起始值；③ RunInstanceKey：`[hostKind,hostId,sessionId,root,attemptId?,since?]`，attemptId 优先、host 不含 relay name；④ Authority：初值 1、首 run 2、相同 key 稳定、变化自增、无 run 保持、缺失忽略、饱和 fail-closed；⑤ `runGenerationAuthorityProvider` 定义：**内部零 watch/listen**，仅返回 `RunGenerationAuthority()`，root 非 autoDispose；任何输入都由未来 binding Provider 调用 `observe` 传入。
- **必须新增/更新测试：** `clip_identity_test.dart`（空白/NBSP/Tab/LF/边界/越界/原值保留）；`run_generation_test.dart`（初值/首 run/重复/无 run/相同 vs 不同 since/快照 updatedAt 替换/root 变化/relay name 不影响/缺失/饱和/Token 溢出/**ProviderContainer 内 Provider 多次读取与业务无关的 identity 稳定**）。
- **测试命令：** `cd app && flutter test test/pets/overlay/clip_identity_test.dart test/pets/overlay/run_generation_test.dart` + `flutter analyze --no-fatal-infos lib/pets test/pets` + `flutter test test/pets`。
- **通过条件：** 身份/稳定性/溢出测试通过；Provider identity 单测证明同一 Container 多次读取为同一对象；不修改冻结文件；442 回归；analyze 0 errors/0 warnings。**失败处理：** 失败不提交；需改冻结→停止申请；若出现依赖重建→检查是否零 watch。**回滚：** revert 本提交（纯新增）。**提交边界：** `feat(pet): 阶段4 S3 Dart clip 身份与 runGeneration 权威`。

### S4 — Channel 接收、六键 status 解析与错误语义（P0-1/P0-2/P0-D 解析）

- **目标：** 冻结 `onClipDone`/`requestClip`/`onClipRequestSettled`/status **六键合同（五字段+`windowAttached` 必填 bool）**严格解析与 error/success/notImplemented 语义；提供显式 status 查询单 in-flight/500ms 超时可注入 helper（S5/S9 使用）；不接业务 runtime。**前置依赖：** S3；U2 批准 `overlay_channel.dart`。**允许修改：** 新增 `app/lib/pets/clip_done.dart`、`clip_protocol.dart`（或合并）；修改 `overlay_channel.dart`（`clipDoneEvents` Stream、`setClipRequestHandler`（handler null 时 `requestClip` 明确返回 `{accept:false}` success）、`setClipSettledHandler` 或统一 settle stream、`_listen` 显式 case `onClipDone`/`requestClip`/`onClipRequestSettled`，均不进 `_actions`；`PetOverlayStatus` 新增 `statusVersion/windowEpoch/activeClipToken/clipClockRunning/companionRendering/hasClipStatusFields` 解析，**`windowAttached` 作为六键必填严格 bool 纳入 hasClipStatusFields，缺失/类型错即 false**；添加 `statusWithTimeout`/单 in-flight helper；既有方法不变）；扩展 `fake_overlay_native.dart`（emit/reply/status/六键 helper/错误注入）；新增 `clip_done_test.dart`、扩展 `overlay_channel_test.dart`。
- **禁止修改：** 冻结文件、PetStage、Native、pubspec。
- **实施步骤：** ① 严格解析三类消息与 P01–P31 Dart 侧（malformed 分类由 runtime 实现，channel 只做 shape/类型解析与分发）；② requestClip handler 分发（null handler→`{accept:false}`；handler error propagate error envelope；handler 抛错不崩溃）；③ onClipRequestSettled 分发（malformed→`invalid_clip_settled` error）；④ onClipDone 合法 emit/非法 error；⑤ status 六键严格判定 `hasClipStatusFields`（六键全部存在且类型严格；activeClipToken 可 null 但必须 containsKey；windowAttached 必须存在且 bool）；旧 Native 缺任一→false；⑥ 查询 helper 单 in-flight 复用/500ms 超时（不修改既有 setEnabled 等方法）；⑦ 测试确认三类方法不调用 actions handler。
- **必须新增/更新测试：** `clip_done_test.dart`（P18/P19/Reconcile 匹配解析边界）；`overlay_channel_test.dart`（P01–P31 解析/应答/error envelope/notImplemented/六键含 windowAttached/缺任一或类型错→false/不落 actions/handler null 返回 false/查询超时与 in-flight 复用）。
- **测试命令：** `cd app && flutter test test/pets/overlay/clip_done_test.dart test/pets/overlay/overlay_channel_test.dart` + 全量 + analyze。
- **通过条件：** P01–P31 Dart 解析侧全部通过；六键校验含 windowAttached 严格类型；旧 status/actions 不回归；442 全通过；analyze 0 errors/0 warnings。**失败处理：** 不提交；协议歧义回 S2。**回滚：** revert 本提交。**提交边界：** `feat(pet): 阶段4 S4 接收并冻结校验 clip 协议与六键 status`。

### S5 — Presentation 状态层、Provider 所有权与并发请求（P0-A/P0-B/P0-2/P0-3）

- **目标：** `OverlayClipRuntime` 核心：Provisional/Active（`startConfirmed`/`startBaselineVersion` 骨架）/NoGrant、`requestSerial` 并发保护、**三段式 stale/malformed 分类**、early settle、requestId/settle/TTL→Reconciliation 骨架、initial status 与版本排序、`overlayClipBindingProvider` 初始化顺序与 `PackReader`/packGeneration；不含完整 budget/health/启动查询 cadence/Reconcile 查询 cadence/终止饱和（S8/S9 收口；但需识别 MAX 终止哨兵并清状态，见 §7.17/S8）。**前置依赖：** S3、S4；U2 批准 `pet_overlay_bridge.dart` 与新增文件。**允许修改：** 新增 `overlay_clip_runtime.dart`、`overlay_clip_binding.dart`；修改 `pet_overlay_bridge.dart`（widget `ref.watch(overlayClipBindingProvider)`；push/voiceFallback 不变）；新增 `overlay_clip_runtime_test.dart`、`clip_provider_lifecycle_test.dart`。
- **禁止修改：** `PetState/PetMood/PetSignals/PetStage/PetPack/PetVisual` 文件、Native、Manifest/Service/CI。**允许只读观察：** binding Provider 可 `ref.listen` 业务 Provider，runtime 仅通过 `PackReader`/`observe` 接收；不得写业务状态。
- **实施步骤：** ① `overlayClipRuntimeProvider`（root 非 autoDispose，零 watch；`ref.read` channel/authority；`ref.onDispose` **先注册**；同步装 request/settle handler + 订阅 status/done；启动单次初始 status 查询（500ms 超时/单 in-flight）；§7.17）；② `overlayClipBindingProvider`（零 watch；**先安装 `ref.listen<PetState>/<PetSignals>/<PetPack?>`（fireImmediately:false）→ 同步 `ref.read` state/signals 初值 observe → 读取 `initialPack` 记 `_packBaseline`（不触发 onPackChanged/不清状态/不递增 packGeneration）**；后续回调读最新 state/signals；pack 变化 `!identical && next!=baseline` 才 `onPackChanged`；§7.17）；③ `handleRequest` 三段式：stale probe（合法 int id≤lastSeen 零修改返回 false，无论其余 malformed）→ 合法新 id 完整校验（非法：serial++/清旧/lastSeen=id/抛错；合法：serial++/清旧/lastSeen/建 op）→ 不可证明（缺失/非法 id：零修改只抛错）；每个 await 后 current/packGeneration/disposed 校验；earlyOutcome；策略检查含**六键含 windowAttached**、!companion、authority 饱和、token、pack+duration；原子段建 Provisional；④ Settle/TTL/status 匹配 promote/clear；TTL 到期进入 Reconciliation 骨架；启动确认字段初始化，匹配 status 置 true；支持 Reconcile 匹配 settle started/fallback（P0-4 边界）；⑤ initial query/`ensureStatus(80ms)` 复用 in-flight、`statusVersion` 排序/同版本异内容拒绝/低版本丢弃/**六键/终止哨兵清状态与饱和只读**；⑥ dispose 完整清理与 own handler 注销；旧 op 零写入；⑦ Bridge 仅首读/保活，不 dispose。
- **必须新增/更新测试：** `overlay_clip_runtime_test.dart`：T33–T36/T38/T39/T41/T43/T44/T45/T46/T47/T49（并发逆序）/T53（含 stale malformed、unproven malformed）/T54（Provider 场景表+Dart 初始化）/T55 Dart 侧；`clip_provider_lifecycle_test.dart`：T54 全部子例（identity 稳定、订阅唯一、初始化顺序/listen 先装、initialPack baseline 不触发 onPackChanged、挂载即变更可观察、初始查询晚于事件丢弃、requestClip handler 即用、dispose 次序独立/迟到回调零写入）。
- **测试命令：** `flutter test test/pets/overlay/overlay_clip_runtime_test.dart test/pets/overlay/clip_provider_lifecycle_test.dart test/pets/overlay/overlay_channel_test.dart` + 全量 + analyze。
- **通过条件：** 无幽灵 active（超时/TTL/fallback/并发旧 op）；stale/unproven malformed 零修改；Provider 初始化顺序/identity/订阅/dispose 测试全过；dispose 后零回写；六键含 windowAttached 校验通过；冻结 diff 仅批准文件；442 回归。**失败处理：** 需改冻结/PetStage→停止申请；provider 依赖重建→修正为零 watch/binding；初始化竞态→按 §7.17 重排。**回滚：** revert 本提交（重开 R61/R62/R65）。**提交边界：** `feat(pet): 阶段4 S5 OverlayClipRuntime 并发/Provider 初始化与所有权`。

### S6 — Native 生产入口、broker 与异常回复一致性（P0-2/P0-3/P1-A；U1）

- **目标：** `requestClip` 请求-授权、单决策 broker（IDLE/PENDING/RESOLVED 与播放分离）、150ms 超时、requestId MAX 边界、grant 严格校验、所有异常回复统一 fallback、settle 发送、tokenless 回退、Companion 期间不请求。**前置依赖：** S4、S5；**U1 批准**。**允许修改（U1 清单）：** 新增 `ClipRequestBroker.kt`；修改 `PetOverlay.kt`（`onPoke` 接 broker、`playReaction(anim,loop,clip)`、`removeWindows` broker.reset、Companion 检查）、`PetOverlayPlugin.kt`（Listener `requestClip` + `sendClipSettled`/错误/notImplemented 回调处理、detach 清理）、`FrameClock.kt`（仅只读 getter `tokenizedClipToken`/`hasTokenizedOneShot`）、`ClipEventForwarder.kt`/`ClipChannelSender.kt`（枚举更名、settle 发送；不改 onClipDone 三键）；Kotlin 测试。
- **禁止修改：** 冻结文件；`OverlayPolicy` 状态语义；`PetPush`；Manifest/Service；Dart。
- **实施步骤：** ① broker 状态机 §8.1：相位分离、exactly-once、requestId 单调/MAX 不发送直接 tokenless 一次、旧 pending 替换 settle fallback+取消旧 timer+新 id、grant exact 校验、error/notImpl/null/非Map/错Map/异常全部 `finishFallback`（settle fallback+tokenless 一次）、迟到/重复忽略、reset；**同一主线程顺序先到先生效（§7.15）**；② `PetOverlay.onPoke`：companion 优先；无 pack/reaction 旧行为 return；broker.begin；valid grant → `playReaction(anim,false,ActiveClip)` + publishStatus + settle started；fallback → `playReaction(anim,false,null)`；③ 播放前 alive(ticket)/loaded/packKey/animation/duration 未变/!companion 校验；④ Plugin Listener 增加 requestClip（成功/错误/notImplemented→统一 map/null/错误类型）；sendSettled 单次、诊断；⑤ detach/removeWindows/reload 清 broker pending（S7 补 companion reset/失败接管）。
- **必须新增/更新测试：** `ClipRequestBrokerTest.kt`（P01–P31 Native 侧、超时/迟到/重复/旧 requestId/新请求替换/reset/invalid grant/error/notImpl/null/非Map/异常回复/requestId MAX/播放一次/exactly-once/同线程 timeout 先到 vs grant 先到/替换旧 Pending）；`ClipChannelSenderTest`/`ClipEventForwarderTest`（更名/settle/onClipDone 不变）；全量 Kotlin pet。
- **测试命令：** `cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"`。
- **通过条件：** broker 单决策/无重复启动/无迟到启动/所有异常回复 fallback/同线程竞争顺序正确；tokenless 旧 tap/drag 与 N1–N38/283 全回归；无新 Channel；onClipDone payload 不变。**失败处理：** 回归失败/需改 OverlayPolicy 语义→停止；不擅改架构。**回滚：** revert 本提交（重开 R53/R65/P1-1）；Native 无 grant 自动 tokenless。**提交边界：** `feat(pet): 阶段4 S6 Native requestClip broker 与异常回复一致性`。

### S7 — Native 生命周期、取消、同 packId reload 与 Companion 接管（P1-2/P0-C 部分；U1）

- **目标：** 退出路径清理、`windowEpoch` **内部计数器**（发布统一在 S8）、broker reset、same-packId reload 识别、drag 事件计数、**Companion 成功接管方案 A 终止 / 失败接管不终止**。**前置依赖：** S6。**允许修改：** `PetOverlay.kt`（`windowEpoch` 内部计数（removeWindows 自增，S8 才进 status）；reloadPack/ensurePack/removeWindows/broker reset；**startCompanion 重排：先 geometry+构造 renderer 成功→stopLoop→broker.reset("companion")+endReaction 丢弃+clips.reset→companionView 赋值/renderer.start；geometry/构造失败不改 clip/不置 companionView/不发布 companion=true/恢复条件 loop**；stopCompanion/onPoke 保持；诊断）、`PetOverlayPlugin.kt`（detach 顺序/pending 清理确认）、`ClipRequestBroker.kt`；Kotlin 测试。
- **禁止修改：** 冻结模块；不改 Visibility/OverlayPolicy 决策语义；不改 removeWindows 丢弃 CANCELLED 语义；不改 drag tokenless；不改 CompanionFloat* 页面行为。
- **实施步骤：** ① `windowEpoch` 内部计数在 `removeWindows()` 自增（S8 放入 status 快照）；② `reloadPack/ensurePack` 完成后 removeWindows→evaluate 发布（S8 后带新 epoch）→Dart 清旧 active（即使 packId 相同/窗口立即重建）；③ broker.reset 覆盖 removeWindows/resetProducer/reloadPack/pack 变化/detach/companion；迟到 grant 无效；④ 核对并测试 drag 真实链：tap 替换 0 cancelled、drag 打断 1、drag end/cancel 0、removeWindows 0；⑤ detach/pending 回调无效化；⑥ Companion：geometry/renderer 成功后一次性终止旧 tokenized（`endReaction` 丢弃、`clips.reset`、broker reset fallback 不播 tokenless），发布在 S8；退出不恢复旧 clip；失败接管（geometry null/构造异常/companionAllowed=false）不终止、不置 companionView、不发布 companion=true、恢复/保持 loop，由 companionFailed 既有 fallback/removeWindows 或下次 evaluate 处理。
- **必须新增/更新测试：** `ClipRequestBrokerTest.kt`（teardown/reload/companion reset、窗口失效、迟到 grant、pending 替换/同线程顺序）；`DragReactionSequenceTest`/`ClipReactionFlowTest.kt`（事件计数/顺序）；Companion 生命周期纯逻辑/状态测试（可注入 fake renderer：成功接管终止、geometry/构造失败不终止不置 companion、退出不恢复、Pending reset）；status windowEpoch 内部计数/集成（发布相关 S8/T42）。
- **测试命令：** `./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"`。
- **通过条件：** same-packId reload 后（S8）status epoch 变化/active token null；teardown 零新事件；drag 计数精确 0/1/0/0；Companion 成功接管清 tokenized/不恢复/无事件，失败接管保留 clip 且不发布 companion=true；283 旧测全回归。**失败处理：** 若需改 removeWindows 取消语义/OverlayPolicy/Companion 页面→停止申请。**回滚：** revert 本提交（重开 R63/R42/R56）。**提交边界：** `fix(pet): 阶段4 S7 Native 生命周期/windowEpoch 内部计数与 Companion 接管`。

### S8 — 六键 Status、Companion 状态、活动时钟与终止哨兵（P0-1/P0-5/P0-C；U1+U2）

- **目标：** 实现 `statusVersion`/`windowEpoch`/`activeClipToken`/`clipClockRunning`/`companionRendering`/**`windowAttached`（既有必填）六键合同**精确语义、同一构造/版本、发布触发、**MAX/MAX 终止哨兵**、Dart 六键解析/派生/暂停恢复/Companion 清理/饱和只读；`onClipCleared` 回调。**前置依赖：** S5、S6、S7。**允许修改：** 新增 `ClipStatusPolicy.kt`（纯 Kotlin 六键内容派生/单调版本/epoch 计数/终止哨兵标志，正常只用 0..MAX-1）；`FrameClock.kt`（getter，如 S6 未加）；`ClipFrameCoordinator.kt`（`Host.onClipCleared()` 默认空实现；pending abandon 调用）；`PetOverlay.kt`（`status()` 六键合同/`currentStatus()` 单快照/版本递增/查询事件同源/publish 触发点：playReaction 后/confirm/endReaction/onClipCleared/tick still 变化/startStopLoop/Companion start stop/fallback/removeWindows；`companionRendering` 常驻；`clipClockRunning` 公式含同快照 windowAttached/companion/alive(ticket)；**饱和触发序列**（§7.14）：broker 禁用/endReaction 丢弃/clips.reset/stopCompanion/removeWindows 静默/冻结终止快照 MAX/MAX/active null/clock false/companion false/windowAttached false/showing false，`status()` 恒返回，evaluate 饱和态不再 attach）；`overlay_channel.dart`（六键解析完善）；`overlay_clip_runtime.dart`（六键派生/低版本/同版本异内容拒绝/Companion/epoch/windowAttached/paused/MAX 终止清理+饱和只读骨架）；`fake_overlay_native.dart`；双方测试。
- **禁止修改：** 冻结模块；不得改变 FrameClock tokenized/tokenless 时序或 7 guard；不改 OverlayPolicy 决策语义；不改 PetStage。
- **实施步骤：** ① `ClipStatusPolicy` 纯函数/计数器：输入 `(hasTokenizedOneShot, activeToken, lastVisibility, windowAttached, looping, dimmed, systemShown, companionView!=null, animationsOn, aliveTicket, ...)` → 六键内容；`MonotonicVersion`/`MonotonicEpoch` 正常上限 MAX-1，到界触发终止哨兵（不环绕）；② status 六键按 §7.6 实现；`status()`/`publishStatus()` 同一 `currentStatus()` 快照与版本；查询与事件同源同版本；同版本异内容拒收；低版本先丢弃；windowAttached=false/companion=true 仅在接受版本后生效；③ 旧 Native 缺任一六键（含 windowAttached）→ hasClipStatusFields=false；④ Companion 接管/退出发布 companion/activeToken 状态；Dart 清状态；⑤ 终止哨兵：Native 静默清理+冻结 MAX/MAX 快照；Dart 事件或查询收到任一 MAX→清全部+timers、饱和只读、拒绝 grant、不计冲突循环；⑥ 溢出/版本/epoch 均不回绕；⑦ 测试 §8.3 真值表全场景含终止/失败 Companion。
- **必须新增/更新测试：** Kotlin：`ClipStatusPolicyTest.kt`（六键真值表含 windowAttached 合同、one-shot true、drag loop false、PAUSED/still/dimmed/companion/失败companion/HIDDEN/恢复、statusVersion 内容变化含 windowAttached/companion、查询/事件同源同版本、同版本不递增、版本/epoch 到 MAX-1 触发终止哨兵并冻结 MAX/MAX 快照、不回绕）；`FrameClockTest`；`ClipFrameCoordinatorTest`（onClipCleared 无事件）；Dart：`overlay_channel_test.dart`（六键解析/缺失任一含 windowAttached→false/companion）、`overlay_clip_runtime_test.dart`（T12–T15/T37/T38/T40/T42/T51/T52/T55 Dart 侧、Companion 成功/失败、windowAttached 合同、版本冲突拒收、终止哨兵清 Active/饱和只读）。
- **测试命令：** `cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"` + `cd app && flutter test test/pets/overlay/overlay_channel_test.dart test/pets/overlay/overlay_clip_runtime_test.dart` + 全量。
- **通过条件：** one-shot 正常 clock=true；drag loop=false；Companion 成功接管 activeToken null/companion=true 且 Dart 清，失败接管不发布；windowAttached 六键合同/同源版本/同版本冲突拒收；终止哨兵 MAX/MAX 清理已有 Active（事件/查询两路径）且不溢出；五键+windowAttached 缺失旧 Native 拒绝 grant；旧测试全回归；无 600ms。**失败处理：** 若无法在不改 Visibility 下取可靠时钟→停止并申请扩展，不伪造字段。**回滚：** revert 本提交（重开 R58/R63/R66/R67/P0-1/P0-5）。**提交边界：** `feat(pet): 阶段4 S8 六键 status/终止哨兵与 Companion/活动时钟`。

### S9 — 启动确认恢复、Reconciliation、边界收敛与统一预算（P0-4/P0-5/P0-D/P0-E/P1-6/P1-7）

- **目标：** 按 §7.9/§7.11/§7.16/§7.17 完成启动确认状态机、Reconciliation 查询 cadence/超时/迟到 settle 边界、预算/去重/健康查询/显式失败 grace/旧字段 fallback/packGeneration/timer serial 全算法；统一测试口径。**前置依赖：** S5、S8。**允许修改：** `overlay_clip_runtime.dart`（常量/预算 timer serial、启动确认定时+单 in-flight 500ms 超时查询+3s fail-closed、Reconciliation TTL→查询 t0/500/1000/1500 最多4次+2000硬截止+迟到 settle started/fallback 边界、同版本冲突计失败、pack generation、饱和只读完善、dispose 全清）、`overlay_clip_binding.dart`（pack listener 初始基线完整）、`overlay_channel.dart`（如需暴露 status 查询/health/timeout）、`overlay_clip_runtime_test.dart`/`overlay_channel_test.dart`/`fake_overlay_native.dart`。
- **禁止修改：** 冻结文件；Native（若需 Native 改动→停止申请）；不得用 fixed wall timeout 作为主判据；不得发 TIMEOUT Channel；不新增测试依赖。
- **实施步骤：** ① 实现 §7.9 全部常量与算法：Provisional TTL→Reconcile；Active 启动确认（baseline/suspect/查询 cadence 1000/1500/2000/2500 最多4次/单次500ms timeout/3s硬清）；Reconcile（查询 t0/500/1000/1500 最多4次/单次500ms timeout/2s硬截止/迟到 settle started→Active unconfirmed、fallback→NoGrant）；budget 只在 confirmed+derived true 消耗；paused 扣减/恢复；timer serial+identity 复核；status 去重/冲突；token 消失/epoch/windowAttached/companion/pack/terminal 清理；健康查询与失败 grace；旧 Native 缺字段；② 全场景 fake clock 测试；③ 泄漏检查（fake timer 队列空、in-flight query 失效、无 Channel 出站）。
- **必须新增/更新测试：** `overlay_clip_runtime_test.dart`/`clip_timeout_test.dart` 覆盖 T12–T15/T19/T20/T27/T33/T35/T36/T38/T39/T40/T41/T44/T45/T46/T47/T50/T52/T55/T56 及 §7.9/§7.16 全规则（含 TTL 后迟到 settle started/fallback、查询次数上限/超时/硬截止、启动查询 cadence/3s、双消息丢→adopt/absent/done/expired、旧 timer/query serial 忽略、无残留 timer、无 MethodChannel）。
- **测试命令：** `cd app && flutter test test/pets/overlay/overlay_clip_runtime_test.dart`（或 timeout 文件）+ 全量 + analyze。
- **通过条件：** 启动确认不会无限悬挂且新版本 mismatch 经查询确认后清除；Reconciliation 有界无 Ghost 且查询≤4/单次超时/2s；预算只在 confirmed clockRunning 消耗；长暂停不清理；静默不清理；显式失败 grace 清理；同版本冲突拒收；溢出/终止规则；无泄漏/无 TIMEOUT Channel；旧测试全绿。**失败处理：** 语义争议回 S2；不得用 sleep 真时间测试。**回滚：** revert 本提交（重开 R60/R64/P0-4/P1-7）。**提交边界：** `feat(pet): 阶段4 S9 启动确认/Reconciliation 边界与活动预算恢复`。

### S10 — 跨端与协议集成测试（T01–T56 完善）

- **目标：** 用 fake Native/MethodChannel、Kotlin JVM、Android instrumentation 覆盖完整协议/竞态/并发/初始化/Companion/饱和/双 Engine；明确各层证明边界。**前置依赖：** S6–S9。**允许修改：** 新增 Dart 集成测试（`clip_protocol_integration_test.dart` 等）；新增/扩展 Android instrumentation（现有 `android.test` 风格，不新增依赖；如 `ClipProtocolInstrumentationTest.kt`）；如有缺陷回对应阶段修复并单独提交。**禁止修改：** 生产逻辑混入、冻结配置（`pubspec.yaml`/`build.gradle.kts`/`.github`）。
- **实施步骤：** ① P01–P31 双端样本一致性测试（含 stale/unproven malformed、六键/终止快照）；② fake 完整链路：request/provisional/settle/status/natural/cancelled/timeout/late/duplicate/new request/epoch/dispose/**T49 并发/T50 启动确认/T51 Companion 成功+失败接管/T52 同版本冲突/T53 三段式 malformed/T54 初始化/T55 终止哨兵/T56 Reconciliation 迟到 settle**；③ 双 Engine/producer instrumentation（A detach→B attach；A 回调不达；B 成功）；④ 记录证明层级；⑤ 无设备则编译并标记未执行。
- **必须新增/更新测试：** `clip_protocol_integration_test.dart`、Android instrumentation（T16/T24/T29/T44/T48/T51/T53/T54 独立层等）、Kotlin broker/sender 集成。
- **测试命令：** 全量 Dart/Kotlin + `./gradlew connectedX64DebugAndroidTest`（有设备/对应任务名确认；无设备记录未执行）。
- **通过条件：** 协议/竞态/并发/初始化/Companion/饱和测试通过或明确未执行；Fake/JVM 不被当作真实设备结果。**失败处理：** 回对应阶段修复，不跳过/删除测试。**回滚：** 仅回退测试提交。**提交边界：** `test(pet): 阶段4 S10 跨端协议与双 Engine 集成测试`。

### S11 — 真机验收（不放低门槛）

- **目标：** 真实 Android 设备验证窗口/手势/Choreographer/暂停/权限/reload/Companion/双 Engine/边界。**前置依赖：** S10；有设备与 overlay 权限/accessibility。**允许修改：** 默认无生产修改；缺陷回对应阶段修复另提交；证据外部/报告。**禁止修改：** 冻结范围；不得为过测改行为/放宽校验。
- **实施步骤：** ① 安装 debug APK，配置宠物/悬浮窗权限；② 单 tap→logcat `DshPet` 确认 requestClip/grant/settle started/status 六键（含 windowAttached）activeClipToken/clipClockRunning=true/onClipDone natural 一次；③ 快速连点/替换/并发压力/stale 回放（若可注入）；④ drag loop/end/cancel/打断 tap（cancelled 1 次）；⑤ 息屏 PAUSED/亮屏恢复、reduceMotion、系统 animator scale 0、app 前后台、HIDDEN；⑥ 权限撤销/恢复、切包、同 packId reloadPack、窗口重建；⑦ **Companion 正常接管/持续/退出+失败接管场景**（正常接管旧 clip 终止不恢复、tap 走 WebView、退出新 tap 新 token；失败保留 clip）；⑧ Engine detach/attach（若 instrumentation/probe 可用）；⑨ 记录 logcat/录屏/延迟 p50/p95/设备型号版本。
- **必须新增/更新测试：** 无新增单测；设备证据（T31 及 §12 设备项）必须有 logcat/录屏/记录；未执行项单列。**测试命令：** 手动 + `adb logcat -s DshPet` + `flutter logs`（若连接）+ `adb shell screenrecord`。
- **通过条件：** 设备矩阵全部有真实证据；无重复/错配/幽灵/卡死；同 packId reload 清旧；Companion 成功/失败行为符合；old pack/tokenless 不变；request→grant 延迟记录。**失败处理：** 记录复现日志→回 S6–S9 修复→重跑 S10/S11。**回滚：** 无提交/修复提交单独 revert。**提交边界：** 无生产提交；证据入最终报告/证据包。

### S12 — 回归测试

- **目标：** 全量回归/冻结核对。**前置依赖：** S1–S11 可执行项完成。**允许修改：** 无（缺陷回对应阶段）。**禁止修改：** 冻结；不得跳过/删除测试或用 `--no-fatal-infos` 掩盖新增 error/warning。**实施步骤：** 重跑 §12.4 全命令；diff/冻结/clean 检查；协议禁止项检查；记录退出码/数量。**必须新增/更新测试：** 无；归档原始日志。**测试命令：** §12.4。**通过条件：** Dart 442+新增、analyze 0 errors/0 warnings、Kotlin 283+新增全通过、冻结 diff 仅批准文件、clean。**失败处理：** 不放行，修复后重跑。**回滚：** 回退缺陷提交。**提交边界：** 无提交（缺陷单独提交）。

### S13 — 文档和协议收尾（U3；U4 可选）

- **目标：** 同步三份主文档/历史引用/协议字段/风险/测试基线；**修正 Rev.4/Rev.4.1 中已被 Rev.4.2 取代的表述**。**前置依赖：** S12；U3 批准。**允许修改：** `DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`；历史文档仅标历史/过时；U4 可选 `pet_visual.dart:7` 注释。**禁止修改：** 代码逻辑/测试/冻结模块（除 U4）。**实施步骤：** 更新 E3 设计（onClipDone 三键保留 + requestClip/settle/status **六键合同（五字段+windowAttached）**/Provisional+Reconciliation/生命周期/时钟/并发 serial/Provider 初始化/Companion A+失败接管/三段式 malformed/终止哨兵/异常 fallback 语义/真实状态）；更新 SCOPE 任务/文件/验收；更新 RISK（R04/R31/历史描述/新风险 R61–R68/阻塞性标注）；记录实际命令/测试数/设备证据/未执行项。**必须新增/更新测试：** 无；复跑 analyze/test 编译回归 + `git diff --check`。**测试命令：** `flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets` + `flutter test test/pets`。**通过条件：** 文档/代码/协议/风险一致；无过度声明。**失败处理：** 修正文档。**回滚：** revert 文档提交。**提交边界：** `docs(pets): 阶段4 S13 同步 Rev.4.2 协议/风险/历史说明与验收状态`。

### S14 — 最终提交与交付验收

- **目标：** 核对提交链/证据/工作区/最终报告；结项。**前置依赖：** S1–S13。**允许修改：** 无生产/测试/文档；外部交付报告/证据包。**禁止修改：** 仓库；不得 push/merge/release。**实施步骤：** 核对每阶段独立提交 SHA/diff stat/父链；收集测试日志/XML/analyze/设备录屏/logcat；核对验收标准；输出四部分报告（做了什么/结果/遗留/下一步）；确认未推送。**必须新增/更新测试：** 无；核对 §12.4 证据。**测试命令：** 复核日志与 `git status --porcelain` 空。**通过条件：** 全部硬验收满足或未满足项明确标注不宣称通过；工作区 clean；提交历史清晰。**失败处理：** 保持真实状态（有条件通过/未通过）。**回滚：** 不适用。**提交边界：** 无新提交。

---

## 11. 文件级修改清单（Rev.4.2）

### 11.1 新增文件

| 文件 | 阶段 | 说明 |
|---|---|---|
| `app/lib/pets/clip_identity.dart` | S3 | `ClipIdentity`、`ClipTokenSequence`（溢出 fail-closed） |
| `app/lib/pets/run_generation.dart` | S3 | `RunInstanceKey`、`RunGenerationAuthority`、`runGenerationAuthorityProvider`（**零 watch**） |
| `app/lib/pets/clip_done.dart` / `clip_protocol.dart` | S4 | 三类消息严格解析/模型/错误码 |
| `app/lib/pets/overlay_clip_runtime.dart` | S5/S9 | `OverlayClipRuntime`、Provider（零 watch）、RequestOp/serial、Provisional/Active/Reconciliation、启动确认、budget/health/status/overflow |
| `app/lib/pets/overlay_clip_binding.dart` | S5 | `overlayClipBindingProvider`（`ref.read` 初始同步 + `ref.listen<PetState/PetSignals/currentPetPackProvider>`） |
| `app/test/pets/overlay/clip_identity_test.dart` | S3 | 身份/溢出/原值边界 |
| `app/test/pets/overlay/run_generation_test.dart` | S3 | key 稳定性/快照/缺失/饱和/Provider 身份稳定 |
| `app/test/pets/overlay/clip_done_test.dart` | S4 | 解析/P01–P31 Dart 侧 |
| `app/test/pets/overlay/overlay_clip_runtime_test.dart` | S5/S9 | 状态机/并发/启动确认/Reconciliation/预算/生命周期 |
| `app/test/pets/overlay/clip_provider_lifecycle_test.dart` | S5 | Provider 场景矩阵/identity 稳定/订阅唯一/dispose 次序/迟到回调 |
| `app/test/pets/overlay/clip_protocol_integration_test.dart` | S10 | fake Native 全链路 + T49–T56 |
| `app/android/.../pet/ClipRequestBroker.kt` | S6 | 纯 Kotlin broker（相位/超时/异常回复/fallback/MAX） |
| `app/android/.../pet/ClipStatusPolicy.kt` | S8 | 纯 Kotlin 六键合同派生（含 windowAttached）+ 单调版本/epoch（正常 0..MAX-1）+ MAX/MAX 终止哨兵触发/冻结快照 |
| `app/android/.../pet/ClipRequestBrokerTest.kt` | S6 | broker JVM / P01–P31 Native 侧 |
| `app/android/.../pet/ClipStatusPolicyTest.kt` | S8 | 六键真值表/同源/失败 Companion/MAX 终止哨兵/溢出 JVM |
| `app/android/app/src/androidTest/.../pet/ClipProtocolInstrumentationTest.kt` | S10 | 双 Engine/Channel（现有 android.test 风格；无新依赖；无设备标注未执行） |
| `app/test/fixtures/pet_clip_protocol_samples.json`（可选共享） | S4/S6 | P01–P31 双端样本镜像 |

### 11.2 修改文件（需批准）

| 文件 | 阶段 | 修改内容 | 解冻 |
|---|---|---|---|
| `app/lib/pets/overlay_channel.dart` | S4/S8/S9 | `clipDoneEvents`、`requestClip`（handler null→`{accept:false}`）/`onClipRequestSettled` 分发、`PetOverlayStatus` **六键（五字段+windowAttached）**/`hasClipStatusFields`、显式 status 查询单 in-flight/500ms 超时 helper；既有方法不变 | U2 |
| `app/lib/pets/pet_overlay_bridge.dart` | S5 | widget `ref.watch(overlayClipBindingProvider)`；push/voiceFallback 不变 | U2 |
| `app/android/.../pet/FrameClock.kt` | S6/S8 | **仅只读 getter**（`tokenizedClipToken`、`hasTokenizedOneShot`）；不改任何时序/guard | U1 |
| `app/android/.../pet/ClipFrameCoordinator.kt` | S8 | `Host.onClipCleared()` 默认空实现；pending abandon 调用；不改 pending/base 逻辑 | U1 |
| `app/android/.../pet/PetOverlay.kt` | S6/S7/S8 | `onPoke` broker、`playReaction`、broker reset/clean、`windowEpoch`（S7 内部计数/S8 发布）、**六键 status 与同一快照/版本/发布触发/MAX 终止哨兵静默清理**、onClipCleared、Companion 成功接管终止/失败接管不终止（startCompanion 顺序重排）、诊断 | U1 |
| `app/android/.../pet/PetOverlayPlugin.kt` | S6/S7 | Listener `requestClip`/异常结果映射/settle 发送、detach 清理；顺序保持 | U1 |
| `app/android/.../pet/ClipEventForwarder.kt`、`ClipChannelSender.kt` | S6 | `ClipChannelOutcome` 更名、注释修正、支持 settle 发送；onClipDone 三键不变 | U1 |
| `app/test/pets/overlay/fake_overlay_native.dart` | S4/S8/S10 | emitClipDone/emitRequestClip/reply/emitSettle/status **六键（五字段+windowAttached）**/错误注入 helper | U2 测试 |
| `app/test/pets/overlay/overlay_channel_test.dart`、`ClipChannelSenderTest.kt`、`ClipEventForwarderTest.kt` | S4/S6/S8 | 协议/更名/settle/六键（含 windowAttached）/冲突/超时 helper 测试 | U2/U1 |
| `docs/pets/...` 三份主文档 + 历史文档标注 | S13 | Rev.4.1 协议/五字段/Companion/并发/风险 | U3 |
| `app/lib/pets/pet_visual.dart:7`（可选） | S13 | 单行注释 | U4 |

### 11.3 禁止修改

`app/lib/pets/pet_state.dart`、`pet_mood.dart`、`pet_signals.dart`、`pet_library.dart`、`pet_archive.dart`、`pet_pack_validator.dart`、`pet_pack.dart`、`app/lib/ui/pets/pet_stage.dart`、`app/android/.../PetSprites.kt`、`PetView.kt`、`PetState.kt`、`PetMood.kt`、`PetSignals.kt`、`OverlayMachine` 状态转移、`PetPush`/`OverlayPolicy` 状态语义、`CompanionFloatView.kt`/`CompanionFloatPolicy.kt`（除非单独批准，当前设计无需修改）、`AndroidManifest`、Overlay Service 生命周期、`.github/**`、`main`、`ui-chuan-shui`、Phase 0/1、`pubspec.yaml`/Gradle 测试依赖。禁止新增 `reactionToken`、第二 MethodChannel、TIMEOUT Channel 事件、`presentationRevision`、P1–P7 cherry-pick。

---

## 12. 测试矩阵与验收方法（B7；统一 T01–T56）

### 12.1 测试层级与证明能力（不得互替）

| 层 | 工具/位置 | 能证明 | 不能证明 |
|---|---|---|---|
| Kotlin JVM | `app/android/app/src/test/kotlin/.../pet/`（基线 26 类 283） | FrameClock/Coordinator/Broker/StatusPolicy/Forwarder/Sender 纯逻辑、协议样本、状态机 | Android Looper/Choreographer/WindowManager/WebView Companion 真实切换/真实 Engine attach/触摸 |
| Dart 单元 | `app/test/pets/overlay/clip_*_test.dart`、`run_generation_test.dart`、`clip_provider_lifecycle_test.dart` | 解析/身份/Authority/Runtime 状态机/并发 serial/Reconciliation/预算（fake clock）/Provider 生命周期 | 真实 MethodChannel 平台编解码/Engine 生命周期/设备 UI |
| Dart MethodChannel fake | `overlay_channel_test.dart` + fake native（`TestDefaultBinaryMessengerBinding`） | handler 注册/分发、success/error/notImplemented envelope、乱序/重复/并发注入、handler null 行为 | 真实双 Engine/真实 Native producer/真实 Companion/设备 UI |
| Android instrumentation | `androidTest`（现有 `android.test` 风格，无新依赖） | 真实 Android 组件/双 Engine attach-detach/plugin producer 门控/WebView Companion 生命周期（设备/模拟器上） | 真实悬浮窗视觉/手势体验/系统动画设置全覆盖/长时间功耗 |
| 真实设备 | 手动+adb logcat/录屏 | 真实触摸/窗口/Choreographer/PAUSED/still/reload/权限/Companion/延迟 | CI 可重复性（需人工证据） |
| 既有 Dart 442 / Kotlin 283 | 回归基线 | 旧行为不回归 | 不是 Stage4 证据 |

**Fake BinaryMessenger/JVM 测试不得冒充真实双 Engine/Companion/设备验收；`SUCCESS_ENVELOPE` 不代表消费或 UI。** 无 CI 修改（冻结）；本环境 `adb devices` 空。

### 12.2 测试矩阵（T01–T56；Rev.4.2 保持 56 项并更新边界/初始化/饱和行）

| ID | 验证目标 | 前置条件与输入/时序 | Native 预期 | Dart Runtime 预期 | 关键断言/诊断 | 层级 | 阶段 | 本测试不能证明 |
|---|---|---|---|---|---|---|---|---|
| T01 | 单次 Tap 自然结束 | overlay SHOWN、pack 载入、status 六键（五字段+windowAttached）可用、runtime ready | tap→requestClip→grant→started→播放末帧确认→status activeToken null/clock false | Provisional→Active(confirmed)→自然 onClipDone 匹配→清 active/timers；PetState 不变 | requestClip 1、grant 合法、onClipDone `{t,g,natural}` 恰 1 次、无重复 | JVM+Dart fake+Device | S5/S6/S8/S9 | 真实触摸/真实 Choreographer 呈现 |
| T02 | 快速连续点击（tap 替换 tap） | T01 基础；50–100ms 两次 tap | tap2 requestId 新；旧 grant 被忽略/新 reaction 覆盖旧（0 cancelled）；tap2 播完 natural | tap2 入口同步清旧 active/provisional/timers；旧 op stale；仅新 active；旧事件 token 不匹配忽略 | cancelled=0；requests=2；仅 tap2 natural 1 次；旧 timer 无残留 | Dart fake+JVM+Device | S5/S6/S10 | 极低端机主线程调度/延迟 |
| T03 | 多次 reaction 替换（tap→tap→drag） | active t1；随后 tap2/drag | 每次合法新请求清旧；drag 不 requestClip；drag 打断当前 tap 仅 1 cancelled | 旧 active 失效；drag 无 active/预算 | requestId/token 日志；旧事件不匹配；无重复 | Dart fake+JVM+Device | S5/S6/S7 | 复杂手势组合全覆盖 |
| T04 | Drag loop | SHOWN 无 active；onDragStart | 无 requestClip/settle/onClipDone；drag tokenless loop；status activeToken null/clock false | NoGrant；无预算/timer | requestClip 0、事件 0、NoGrant | JVM+Dart fake+Device | S6/S7 | 真实拖拽手感/窗口跟随 |
| T05 | Drag 正常结束 | drag active tokenless；onDragEnd | endReaction 返回 null；无事件 | NoGrant；无残留 timer | onClipDone 0、cancelled 0 | JVM+Device | S7 | 真实手势结束速度/吸附动画 |
| T06 | Drag 中途取消/打断 tap | tap tokenized active；onDragStart→onDragCancel | tap cancelled 恰 1 次；drag 自身 0；cancel 0 | 清 tap active；drag 无 active | cancelled 计数=1；无重复 | JVM+Dart fake+Device | S6/S7 | 真机 WindowManager 触摸取消链（需 S11） |
| T07 | 旧事件晚于新事件 | 新 active t2/g2；旧 t1/g1 迟到 natural/cancelled | 无（测试注入） | 解析合法但匹配失败丢弃；新 active/timer 不变 | 平台 success；active 仍 t2；清理次数 0 | Dart | S5/S9 | 真实跨进程消息延迟分布 |
| T08 | 重复结束事件 | active t1，natural 先到；同事件再发 | 无 | 第 1 次清 active；第 2 次无状态幂等 no-op；均 success | 清理恰 1 次；无异常 | Dart | S5 | Native 不会重复发送之外的平台重放 |
| T09 | generation 变化 | authority 观察 run1(gen=2)→新 run2(gen=3) | grant gen=3 | 旧 gen=2 事件被拒；新 active gen=3 | grant runGeneration=3；旧事件 dropped | Dart 单测+Device | S3/S5 | 上游真实新 run 识别（R04） |
| T10 | 无间隙重试（R04） | 同会话 running 无 false→true 边；since 不变 | 可发多个 request 新 token | generation 不增；新 tap 新 token；旧事件由 token 过滤 | gen 不变；token 唯一；文档保留限制 | Dart | S3 | 无法证明新执行实例（R04 限制） |
| T11 | 快照重建稳定性 | host 重连/`listSessions`：已知 running 用 `was[id]`；新记录用 updatedAt | 无 | 已记录 since 不变→key/gen 不变；新记录/updatedAt 不同→保守 gen++；相同不变 | key/gen 断言；旧事件正确拒绝 | Dart | S3 | 上游 attemptId 语义 |
| T12 | still 冻结与恢复 | active t1；status activeToken=t1, clock=false(still) | still 不推进 elapsed | 暂停期推进 1h 不 expireLocally；恢复 true 按 remaining 继续；natural 可接受 | remaining 不变；无 Channel 出站；恢复后正常到期 | Dart fake+Device | S8/S9 | 系统 animator 切换真实时序 |
| T13 | reduceMotion | `reduceMotion=true` | animationsOn=false；clipClockRunning=false | 预算暂停不提前清；恢复继续 | status clock=false；remaining 保持 | Dart fake+Device | S8/S9 | 无障碍设置全厂商差异 |
| T14 | 系统动画关闭 | `ValueAnimator.areAnimatorsEnabled=false`（adb scale 0） | still 首帧/冻结；clipClockRunning=false | 预算暂停 | adb 设置/日志；无提前清 | JVM+Device | S8/S9 | JVM 模拟真实系统属性 |
| T15 | HIDDEN/PAUSED/SHOWN | active t1；三态切换 | HIDDEN removeWindows 无 CANCELLED，windowEpoch↑/activeToken null/windowAttached false；PAUSED 保留 token clock false；SHOWN 恢复 | 仅 HIDDEN 清；PAUSED 保持暂停 | 状态断言；无事件 HIDDEN | JVM+Dart fake+Device | S8/S9 | 息屏/亮屏真实系统延迟 |
| T16 | Engine detach 双 Engine | 旧 engine attached active t1 | detach：handler null→forwarder null→detachProducer→broker.reset+removeWindows 丢 clip 无事件；旧 producer 不可发 | 容器销毁/runtime dispose 无回写；新 engine 新 token/listener | 旧事件不达新 engine；新正常 | Instrumentation/JVM | S10/S7 | 无设备时仅 JVM/fake 模拟 |
| T17 | Window 销毁重建 | active t1/窗口；权限撤销/恢复、包重载、remove/attach | removeWindows 丢 ClipEnd/clips.reset/windowEpoch++；无事件 | 经 epoch/token/windowAttached 清旧；新窗口新 token | epoch 变化；无旧 token 复用 | JVM+Device | S7/S8 | 各厂商 WindowManager 行为 |
| T18 | Channel handler 未注册 | 新 Dart 未 listen/handler null | requestClip 无 handler→notImplemented→tokenless；onClipDone→NOT_IMPLEMENTED | 无 active/无异常 | notImplemented 结果；不崩溃 | Dart fake+JVM | S4/S6 | 真实 Engine teardown 路径 |
| T19 | Dart 返回异常 | handler 抛异常 | requestClip error→fallback；onClipDone error→ERROR_ENVELOPE 诊断不重试 | 请求异常清 op NoGrant；onClipDone malformed 不改状态 | error envelope；retry=0 | Dart fake+JVM | S4/S5/S6 | 原生平台线程异常传播细节 |
| T20 | Native 发送失败 | channel 不可用/抛异常 | Outcome.ERROR_ENVELOPE/诊断；不重播/不二次 NATURAL | 靠 status/Reconcile/budget 清理 | 发送次数；无重复；无崩溃 | JVM+Dart fake | S6/S9 | 真实 Binder/引擎崩溃 |
| T21 | Widget/Bridge 卸载与重建 | root runtime/binding 存在，active/provisional | 无 | runtime/authority **不 dispose/不重建**；subscriptions 唯一；重新挂载复用；状态保留 | identity hashCode 相同；handler/stream 订阅数 1；无 timer 重装 | Dart ProviderContainer/widget | S5 | 真实路由切换动画期间行为 |
| T22 | ProviderContainer dispose | root runtime + timers/subscriptions + provisional/active/reconcile | 无 | 完整 dispose：cancel timers/订阅、清状态、注销 request handler、Disposed；迟到回调零写入；新 Container 新 runtime gen=1/token 新前缀 | fake timer 队列空；late callback no-op；新实例不同 | Dart | S5 | 真实 Engine isolate 销毁 |
| T23 | 资源切换/删除/重新加载 + pack listener/windowEpoch 协作 | active t1，pack A；切 pack B/删除/reloadPack；binding 初始 pack 基线已有 | 切包/reload：removeWindows/epoch++ 丢 clip 无事件；原生 fallback 一致 | pack listener 仅真实变化（非初值）→clear+packGeneration++；旧事件拒；新请求新 token/预算；epoch 独立幂等 | 无旧 active 残留；epoch 变化；初始 pack 不触发 onPackChanged | Dart+JVM+Device | S5/S7/S8 | 导入大 pack/磁盘 IO 时序 |
| T24 | 旧版本兼容 | 新 N+旧 D；旧 N+新 D；旧包 | 新 N+旧 D：null/notImpl→tokenless；旧 N 不调用 requestClip/无新字段 | 新 D+旧 N：hasClipStatusFields=false，拒绝 grant/无 active；旧包旧时序 | 无崩/无假 SENT/旧测试全绿 | Dart fake+JVM+Device | S4/S6/S10 | 商店灰度混合版本全部组合 |
| T25 | requestClip 超时/迟到 reply | 新 Native，Dart 挂起>150ms | 150ms 后 fallback settle+tokenless；迟到 grant 忽略不启动 | Provisional→fallback 或 TTL→Reconcile；无 Active | broker 播放 1 次 tokenless；tokenized 0 | JVM fake clock+Dart fake | S6/S9 | 设备主线程卡顿分布 |
| T26 | 重复/非法 grant | Dart 返回空白 token/gen 0/负/非整数/多键/重复回调 | 首回调 invalid→finishFallback；重复回调同 id 忽略；不二次启动 | 无 Active；Provisional 清/Reconcile | playReaction tokenized 0；settle fallback 1 | JVM | S6 | 平台编解码真实往返（另 T19） |
| T27 | 长暂停/status 静默/显式失败 | active；PAUSED 超长或 status 无变化；另模拟查询失败 | 静默无事件仍健康 | 推进 1h 静默不清；长暂停不耗预算；显式查询失败≥10s grace 才清（无 Channel）；provisional 独立 TTL→Reconcile | timer 队列；无提前清；grace 后清 | Dart fake | S9 | 系统 Doze/后台挂起真实行为 |
| T28 | 未知方法/actions 隔离 | actions 已注册 | 无 | onClipDone/requestClip/onClipRequestSettled 不进 `PetOverlayActions.handle`（计数 0）；既有 status/actions 不变 | actions 调用 0 | Dart Channel | S4 | 其它插件方法全覆盖 |
| T29 | 双 Engine producer 门控 | Engine A attach→B attach | A `ownsProducer=false`/forwarder null 不发送；B 正常 requestClip/onClipDone；旧回调不能污染 B | A runtime disposed 忽略；B runtime 只接受 B requestId/token/statusVersion/epoch | A 发送 0；B 正常；无旧污染 | Instrumentation/JVM+Device | S10 | 真机双 Engine 并发时序 |
| T30 | 请求期间窗口失效 | Pending 未回复；removeWindows/权限撤销后 Dart 回复 | broker.reset 已清；迟到 grant 忽略不播不回退 | Provisional TTL→Reconcile（查询 windowEpoch/windowAttached 退出）；无 Active | 无新 reaction/事件/active | JVM+Dart fake | S6/S7/S9 | 权限对话框系统时序 |
| T31 | 真实设备综合验收 | 完整 APK/设备/权限 | S11 清单（含 Companion 进入退出） | 设备 logcat 无重复/错配/幽灵；暂停/reload/权限/延迟/Companion 记录 | 设备项全有录屏/logcat | Device | S11 | CI 可重复性 |
| T32 | 包/测试/CI/冻结完整性 | 所有提交 | — | — | 冻结 diff 仅批准文件；无新依赖/CI 改动；命令全绿；clean/独立提交 | 命令输出归档 | S1/S12/S14 | 运行时功能正确性 |
| T33 | 请求超时/early settle 无幽灵 active | Dart 已回 grant（Provisional）或 op in-flight；Native 150ms 先超时 fallback；settle 可能丢失或先于 op 恢复到达 | 超时发/不发 fallback；不启动 tokenized | settle fallback→准清 provisional 或 op.earlyOutcome=fallback→恢复返回 false；丢失→TTL→Reconcile→查询退出；**无 Active/预算** | NoGrant；无 budget timer；无 TIMEOUT Channel；无 stale 清理新状态 | Dart fake+JVM | S5/S6/S9 | 真实通道乱序概率 |
| T34 | 迟到 grant 不启动 Native | Native 已超时/fallback/RESOLVED | requestId 不匹配/相位非 Pending→完全忽略；不 playReaction tokenized、不 settle | 无 active | Native 播放仅 tokenless 1 次；tokenized 0 | JVM fake clock | S6 | 真实 Binder 延迟 |
| T35 | 重复 grant 不重复启动 | 同 id 已 started/RESOLVED | 再次投递相同 grant 忽略；无二次 play/settle | 无变化 | 播放/事件仅一次 | JVM broker 计数 | S6 | 平台重复回调 |
| T36 | requestId 被替换后旧回复无效 | req1 Pending→新 tap req2 Pending | req1 迟到回调忽略；不影响 req2 | Dart req1 op stale 返回 false；req2 正常 | req2 grant/fallback 正常；旧播放 0 | JVM+Dart fake | S5/S6 | 高并发多 tap 压力 |
| T37 | one-shot 正常 clockRunning=true 与六键合同 | SHOWN，tap tokenized 播放中，非 still/dimmed/companion，ticket/窗口有效；status 含五字段+windowAttached | status activeClipToken=t；windowAttached=true；clipClockRunning=true；六键可严格解析；同快照同版本 | hasClipStatusFields=true；derived clock 使用同快照 windowAttached/companion；启动确认后预算运行 | 真值表/六键断言；budget 消耗；natural 正常；缺 windowAttached/类型错→false（P20/P29） | JVM+Dart fake+Device | S8/S9 | 低端机帧时序稳定性 |
| T38 | drag loop 不消耗 clip budget；Companion/失败接管状态 | 旧 tap 被 drag 打断后 drag tokenless loop；另 Companion 正常/失败接管分支 | status activeToken null；clock=false；companion=false；成功 Companion 清旧；失败不置 companionView/保留 clip | NoGrant；无 active/timer；成功 Companion 清状态无 Channel；失败保持跟踪 | clock=false；预算 0；drag 无事件；失败接管无 companion=true 发布 | JVM+Dart fake+Device | S8/S9/S7 | 真实拖拽/WebView 时序 |
| T39 | 初始 status 未到达立即 tap | runtime 刚挂载 latestStatus=null；Native tap | 等待 grant/150ms fallback；无 status 字段时 fallback | handler ensureStatus(80ms)：成功→Provisional/grant；失败/超时→`{accept:false}` NoGrant；无幽灵 | 查询次数；结果分支；无残留 timer | Dart fake | S5 | 真机冷启动查询延迟 |
| T40 | status 查询与事件乱序 | 初始查询 in-flight；Native 先推 V2 | — | V1≤V2 丢弃；V3 应用；同 derived clock 不重置 running/remaining | 版本只进不退；预算不重算 | Dart fake | S5/S8/S9 | 平台消息真实顺序 |
| T41 | status 静默但 Channel 正常 | active，clock=false 长时无事件；健康查询成功同版本 | 无 | 不清理；不判失联；失败计数 0 | Active 保持 paused；无 timer 误发 | Dart fake | S9 | 系统长时间省电模式 |
| T42 | 同 packId reloadPack 清理旧 clip（listener+epoch 双保险） | active t1，pack A；reloadPack(A)；分别覆盖 Dart pack 对象变化/不变化 | 新 loaded→removeWindows(epoch++)→evaluate；发布新 epoch/activeToken null；无 onClipDone | 见新版本 epoch 或真实 pack 变化→清 old active；两路先到先清后到幂等；小请求新 token | epoch 递增；NoGrant；旧事件拒；listener 不触发时 epoch 仍清 | JVM+Dart fake+Device | S7/S8 | 真实文件替换/解码耗时 |
| T43 | Bridge 卸载但 root Runtime 存活 | runtime/binding 已创建（Container） | — | 卸载 PetOverlayBridge/相关 Widget：runtime/binding 不 dispose；订阅/timers/state/authority/token seq 保留；重新挂载不重复初始化 | identity 相同；listener 唯一；状态连续 | Dart widget/ProviderContainer | S5 | 多页面组合真实路由栈 |
| T44 | ProviderContainer 销毁完整 dispose | runtime 有 provisional/active/reconcile/timers/subscriptions | — | cancel 所有 timer/subscription；清状态；注销 handler；Disposed 后旧回调 no-op | fake timer 空；新 Container gen=1/token 新前缀 | Dart | S5 | 真实引擎销毁竞态 |
| T45 | Engine detach 旧 Runtime/旧 producer 不污染新 Engine | Engine A active/provisional；A detach；B attach | A forwarder null/owns false；B 新 listener/token | A runtime disposed 忽略迟到 settle/onClipDone/status；B runtime 只接受新 requestId/token/statusVersion/epoch | B 正常；A 无状态变更 | 双 Engine instrumentation+Dart fake | S10/S5 | 无设备时仅模拟 |
| T46 | generation 饱和拒绝新 grant | authority 注入接近/达到 Long.MAX 并触发新 key | 收到 `{accept:false}`/fallback tokenless | authority.saturated=true；不签新 token/gen；诊断 clip_generation_saturated；已有 active 可结束 | NoGrant/无回绕；fallback | Dart+JVM | S3/S5 | 极端生命周期真实触发 |
| T47 | token sequence 溢出拒绝新 token | 注入 seq=Long.MAX 或 runtimeInstance 饱和 | 收到 false/fallback tokenless | tryNext()==null→reject；诊断 clip_token_saturated；不重用/不环绕 | NoGrant；无重用 | Dart+JVM | S3/S5 | 同上 |
| T48 | Tap 替换/Drag 取消精确计数 | tap1 active；分别 tap2 替换/drag 打断/drag end/drag cancel/removeWindows | tap 替换 cancelled 0、新 natural 1；drag 打断 cancelled 1、drag 自身 0；drag end/cancel 0；removeWindows 0 | 每路径 active 正确清/换；无重复/错配 | 事件计数精确；无重复/旧 active | JVM 事件计数+Dart fake+Device | S6/S7 | 真机手势系统取消原因 |
| **T49** | **Dart 并发 requestClip 逆序完成 + stale 交错** | 可控 status future：requestClip(1) 进入 await 后 requestClip(2) 到达；两 continuation 任意顺序完成；插入 stale 旧请求/旧 malformed | 无（Dart handler 侧；fake Native 记录回复） | serial=2；仅 request2 可建 Provisional/回 grant；request1 恢复 stale→false 零写入；stale 旧请求（含 malformed）零修改；new malformed 按三段式；无旧 timer | op1 不创建/不清 op2；grant 仅 id2；timer 仅 1；fake status 单 in-flight 复用；stale 不触发 fallback | Dart unit + MethodChannel fake | S5/S10 | 真实平台线程调度/多 isolate |
| **T50** | **settle(started) 后启动确认、查询 cadence 与 3s fail-closed** | Active(unconfirmed, baseline V)；(a) status 事件丢失，显式查询新版本 token 不匹配；(b) 查询新版本 token 匹配；(c) 全无消息至 3s；(d) TTL 后 settle started 转 Active unconfirmed（边界） | (a) Native 已不持有 token；(b) 持有 token 播放；(c) 通道全断/状态不更新；(d) Native 已播放但 settle 迟到 | (a) suspect→立即查询（单 in-flight/500ms 超时）→仍不匹配→清（native_clip_not_started）；(b) 确认 true→按 clock 预算；(c) +1000/1500/2000/2500 最多4次查询→+3000 硬清（clip_start_unconfirmed）；(d) 转 Active unconfirmed 启动同 cadence；onClipDone 可直接清；期间不耗预算 | Active 不无限悬挂；查询≤4/单次超时/3s 硬清；无 ghost；clock 仅在 confirm 后；无 TIMEOUT Channel | Dart fake clock + MethodChannel fake | S5/S9 | 真实通道丢包概率/设备延迟 |
| **T51** | **Companion 正常/失败接管、退出、Pending 与 mode 一致性** | active t1（或 Provisional/Pending）与 Native SHOWN；触发正常接管→退出→再 tap；另 geometry null/renderer 构造异常/companionAllowed=false 失败接管 | 正常：geometry+renderer 成功后 stopLoop→broker.reset(companion) settle fallback 不播 tokenless→endReaction 丢弃→clips.reset→companionView→publishStatus(active null/clock false/companion true/windowEpoch 不变)；退出 companion=false 不恢复旧 clip；失败：不终止 clip、不置 companionView、不发布 companion=true、恢复/保持 loop | 正常收 status 清 Provisional/Active/Reconcile+timers（无 Channel）；失败不清理状态、继续跟踪；tap 走 WebView 不 requestClip；退出后新 tap 新 requestId/token | 六键真值表；真假接管分支断言；取消/onClipDone 计数 0；旧 clip 不恢复；statusVersion 增；失败不出现 companion=true | JVM StatusPolicy/Coordinator + Dart fake + Device(WebView) | S7/S8/S11 | JVM 不能证明 WebView 真实接管/崩溃时序；需 S11 |
| **T52** | **同 statusVersion 异内容拒收 + windowAttached 合同** | 已接受 status(V, 内容A)；注入同 V 内容B（active/companion/windowAttached/showing 不同）；另注入 windowAttached 缺失或非 bool 的 status | 正常 Native 不应产生同版本异内容；测试注入异常 | 同版本异内容：拒绝覆盖、保持 A/baseline/状态、诊断 conflict、计失败、高版本可恢复；windowAttached 缺失/类型错：hasClipStatusFields=false、拒绝 grant、异常已有状态清 | 状态不变；冲突计数+1；六键校验 false；查询/事件同源同版本 | Dart unit/MethodChannel fake | S5/S8/S9 | 真实 Native 版本递增正确性（另 Kotlin 测试） |
| **T53** | **三段式 requestClip 与 fallback 旧状态一致性** | 旧 active t2 存在；分别注入：(a) stale malformed id≤lastSeen+bad kind；(b) 新 id>lastSeen malformed；(c) 缺 requestId/非法 id/非 Map；(d) 合法新请求策略拒绝；覆盖 Native handler error | (b) broker error→finishFallback tokenless 覆盖旧（0 cancelled）；(a) 旧回调被忽略无 fallback；(c)/(d) 若为当前 pending→fallback tokenless | (a) 零修改返回 false，t2 保持；(b) 清 t2/lastSeen=id/抛 error；(c) 零修改只抛 error，t2 由 status/TTL 收敛；(d) 清旧→NoGrant false | 无 stale 清更新状态；b 分支旧 active 已清；tokenless 播放≤1；cancelled 0；无幽灵 | Dart fake+JVM+integration | S5/S6/S10 | 真机异常请求触发概率 |
| **T54** | **Provider 初始化顺序、身份稳定、订阅唯一与 dispose** | ProviderContainer；顺序断言：Runtime 先 onDispose→装 handler/订阅→初始查询；Binding 先 listen→sync read→initialPackBaseline；预置 PetState/Signals/Pack；随后更新状态/pack/卸载 Bridge/rebuild/挂载后立即变更/dispose 期间初始查询返回 | 无关（纯 Dart 生命周期） | observe 恰一次；初始 pack 不触发 onPackChanged/不清状态/不递增 packGeneration；后续 PetState/Signals 变化均命中；真实 pack 变化恰通知一次清状态+packGeneration++；初始化后立即 requestClip handler 可用；PetState/Signals/target/pack 更新及 Bridge 卸载/rebuild 均不重建/不 dispose runtime/authority；dispose 全清、listener 移除、迟到 op/settle/status/初始查询零写入 | identity/hash 相同；订阅数 1；初始化顺序行为；authority 值随 key 变；dispose 后 no-op；442 回归 | Dart ProviderContainer/widget | S5/S10 | 真实 Flutter 页面栈极端重组/OS 页面恢复 |
| **T55** | **MAX/MAX 终止哨兵安全清理与溢出 fail-closed** | 已有 Active clip + statusVersion 或 windowEpoch 达 MAX-1 后再需变化；分母事件收到/事件丢失仅查询/查询失败三路径；另 requestId MAX、Dart 侧解析 | 触发终止序列：broker 禁用（pending settle fallback）、endReaction 丢弃/clips.reset/stopCompanion+removeWindows 静默；冻结终止快照 statusVersion=MAX、windowEpoch=MAX、active null/clock false/companion false/windowAttached false/showing false；status() 恒返回；不再 requestClip/attach | 收到任一 MAX（事件或查询）→清全部状态+timers、`_saturated=true`、拒绝 grant、忽略后续同 MAX、不报冲突死循环；事件丢失由查询清；requestId MAX 边界不回绕 | 无回绕；Active 被清；无 Ghost；后续 tap tokenless/无 tokenized；查询返回终止快照；无 TIMEOUT Channel | Kotlin JVM + Dart unit+Meth. fake | S8/S9/S10 | 极端计数真实达到（注入模拟） |
| **T56** | **双消息丢失 TTL→Reconciliation 查询/超时/迟到 settle 边界** | Provisional 已发 grant；Native 已启动（或未启动）；settle started+status 事件丢失；推进过 600ms；路径：(a) t=0/500 查询见 token 匹配；(b) 查询更新版本无 token；(c) onClipDone 先到；(d) 2s 内查询失败/无新版本；(e) 迟到 settle started/fallback；(f) 查询 hang 到 500ms 超时 | (a) Native 持 token；(b) 已清/未启动；(c) 已结束；(d) 通道失效/无状态；(e) 已 started/fallback；(f) 平台挂起 | 600ms 后进 Reconcile（非 Active/无 budget timer/不阻塞）；查询固定 t0/500/1000/1500 最多4次、单 in-flight 每次 500ms 超时、t=2000 硬截止并作废迟到结果；(a) adopt Active remaining=budgetMs 从确认起、按 clock；(b) 退出 absent；(c) 退出 done；(d) expired；(e) started→Active unconfirmed（启动确认），fallback→退出；(f) 超时不并发，deadline 退出；新请求/malformed 新候选清；无 Ghost | 查询≤4/单次超时/无重叠/2s硬退；无 budget timer；状态/诊断正确；退出后回调 no-op；timer 唯一 | Dart fake clock + MethodChannel fake | S5/S9/S10 | 真实双消息丢失概率/长时通道中断 |


### 12.3 T01–T56 与 P0/P1 覆盖映射（Rev.4.2）

| Rev.4.2 问题 | 主要测试 | 辅助测试/样本 |
|---|---|---|
| P0-1 六键 status/windowAttached | T37/T52/T54/T20（六键解析） | P20/P29；S4 解析测试 |
| P0-2 stale/unproven malformed | T53/T49/T33 | P03–P09/P21/P29–P31 |
| P0-3 Provider/binding 初始化 | T54/T39/T40/T43/T44 | P01/P25；S5 初始化子例 |
| P0-4 settle/TTL/Reconcile/启动确认边界 | T50/T56/T33 | P15/P16/P23；§7.11 状态表 |
| P0-5 MAX/MAX 终止哨兵清理 Active | T55/T28 | P28；ClipStatusPolicy 单测 |
| P1-1 Broker Pending/timeout/迟到 | T25/T34/T35/T36 | T49；P12/P14/P26 |
| P1-2 Companion 正常/失败/退出/detach | T51/T16/T17 | T38；S11 WebView 设备项 |
| P1-3 TokenSequence/requestId 作用域 | T46/T47/T55 | §7.18 表锁定 |
| P1-4 双 Engine 旧异步隔离 | T16/T29/T45/T44 | instrumentation（若设备） |
| P1-5 pack listener/windowEpoch | T23/T42/T54 | P07/P08 |
| P1-6 时间关系 | T12/T27/T50/T56 | 注入 fake clock 验证上界 |
| P1-7 查询次数/超时/期限 | T50/T56/T39/T41 | fake status query 超时注入 |
| P1-8 矩阵覆盖 | 本表 + T01–T56 全矩阵 | §12.4 命令 |

> 矩阵实际编号为 **T01–T56 共 56 项**（Rev.4.2 未新增 T 编号，扩展子路径与断言）。

### 12.4 测试命令

```bash
# Kotlin pet（基线 26 类 283 tests；S6/S8 起含新增）
cd /workspace/repo/app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"

# Dart pet 全量（基线 442；S3 起含新增）
cd /workspace/repo/app && DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets

# analyze（CI 同款门禁范围）
cd /workspace/repo/app && flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets

# 定向示例
cd /workspace/repo/app && flutter test test/pets/overlay/clip_identity_test.dart test/pets/overlay/run_generation_test.dart
cd /workspace/repo/app && flutter test test/pets/overlay/clip_done_test.dart test/pets/overlay/overlay_channel_test.dart
cd /workspace/repo/app && flutter test test/pets/overlay/overlay_clip_runtime_test.dart test/pets/overlay/clip_provider_lifecycle_test.dart

# Android instrumentation（有设备时；任务名以实际 tasks 为准；无设备必须记录未执行）
cd /workspace/repo/app/android && ./gradlew connectedX64DebugAndroidTest

# 设备日志/录屏
adb logcat -s DshPet
adb shell screenrecord /sdcard/pet_stage4.mp4
```

### 12.5 门禁速查（与 §14 一致）

| 门禁 | 通过条件 | 阻塞 |
|---|---|---|
| G0 基线 | S1 与 §1 一致 | 全部 |
| G1 Rev.4.2 审批 + 解冻 | 人工/ChatGPT 批准 Rev.4.2 与 U1/U2/U3；确认五个 P0（六键 status、stale malformed、初始化顺序、边界收敛、MAX/MAX 终止哨兵）与 P1-1..P1-8 处置；P0-A..E/P1-A 保持关闭；P01–P31/T01–T56 更新；无新阻断 | S3–S14 |
| G2 Dart 身份/协议/Runtime/Provider | S3–S5 全测通过；T21/T22/T33–T36/T39/T43/T44/T46/T47/T49/T52/T53/T54/T55 Dart 通过；无幽灵/旧 op 零写入；442 回归；零 watch/identity 证据 | S6 |
| G3 Native 入口/生命周期/Companion | S6–S7 Kotlin 283+新增；T25/T26/T34–T36/T42/T48/T51/T53 JVM 通过；tokenless 回归；Companion 接管终止 | S8 |
| G4 五字段时钟/启动确认/预算/Reconcile | S8–S9 真值表/T12–T15/T27/T37/T38/T40/T41/T50/T52/T55/T56 通过；one-shot=true、drag=false、Companion 清；启动确认 3s 上限；Reconcile 有界；无 600ms；无 Channel 出站；无泄漏 | S10 |
| G5 跨端 | S10 P01–P31 双端样本、T01–T56 适用项、双 Engine instrumentation（有设备则跑，无设备编译并标注未执行） | S11 |
| G6 真机 | S11 设备矩阵全部有 logcat/录屏/延迟记录；同 packId reload、暂停/still、权限、窗口重建、快速点击、drag、Companion 进入退出、双 Engine（若可）通过 | S12–S14 |
| G7 回归/文档/交付 | S12 全量回归+冻结 diff 仅批准文件+clean；S13 文档/协议/风险一致（含 Rev.4.1 已取代表述修正）；S14 提交链完整/独立/证据齐全 | 结项 |
| G8 状态口径 | 仅 G0–G7 全满足可称「E3 Dart 阶段 4 通过」；否则保持挂起/有条件/未通过；E3 全链路仅在 X9–X12+设备证据齐全后可称闭环 | 结项 |

---

## 13. 风险登记表（长期 + 原有风险复核）

> 原有风险 R04（同会话无间隙重试无 attemptId）仍保留：当前由 `clipToken` 兜底，上游 attemptId 属未来立项；R28–R34 原生风险沿用 R6 状态；R31 E3-Dart 未闭环在本方案实施并通过验收前不解除。以下为 Rev.4 修订/新增风险（R35–R60）及 Rev.4.1 补充（R61–R68）。

| 编号 | 风险 | 严重程度 | 触发条件 | 影响 | 预防措施 | 检测方法 | 回滚策略 | 阶段/责任方 |
|---|---|---|---|---|---|---|---|---|
| R35 | 多 Native reaction 竞争/快速点击 | 中 | 快速 tap、tap 中 drag、替换 | 旧事件清掉新 clip；请求/grant 错配 | 合法新请求先清旧；broker 旧 requestId 忽略；gen→token 双匹配；provisional TTL | T02/T03/T36/T48；Dart+JVM+Device | 回退 S6/S5；fallback tokenless | S6/S7；Native+Dart |
| R36 | 多宠物/多 Overlay surface | 高（未来） | 多悬浮窗/多宠物 | 单 active lane 冲突；token/预算串扰 | 当前基线单 overlay，runtime 明确单 lane；未来需按 surface key 扩展并新协议评审 | 代码审查/需求评审 | 禁用多实例；回退 | 架构/产品（非阻塞） |
| R37 | 多 Host/多 session 切换 | 中 | target 切换/多 run 并发 | 旧 generation 污染/过早失效 | RunInstanceKey 只跟随 `PetState.target`；host 规范化 `[kind,id]`；key 变化自增 | T09–T11；Dart | 回退 S3 | S3；Dart |
| R38 | 多 Engine / Engine 重连 | 高 | attach/detach/双 Engine | 旧 Engine 回调污染新宿主；token 碰撞 | detach 顺序+forwarder null+producer gate+removeWindows/clips.reset/windowEpoch++；Dart 容器 dispose；token runtime 前缀 | T16/T29/T45；JVM+Instr+Device | 回退 S6/S7 | S6/S7/S10；Native |
| R39 | Flutter 页面切换/Bridge 卸载 | 中 | 路由切换、home shell/Web 模式切换 | 误以为 runtime 被销毁/重复订阅 | root non-autoDispose Container 拥有；Bridge 仅首读；单订阅 | T21/T43；widget/ProviderContainer test | 回退 S5 | S5；Dart |
| R40 | 系统进程回收/Service 重启 | 高 | 低内存/省电杀进程 | 双端状态丢失；无事件 | 同进程重启 generation=1/token 新前缀；Native 不重放；Dart 无 old active（新 runtime） | T17/T47；Device 杀进程 | 重启后 tokenless 重建 | S7/S11；Android+Dart |
| R41 | Overlay 权限变化 | 中 | 撤销/恢复权限 | HIDDEN/removeWindows 静默丢 clip | `windowEpoch++` + `windowAttached=false` + `activeClipToken=null` → Dart 清；不假设 CANCELLED | T15/T17；Device | 恢复后重新请求 grant | S7/S11；Native |
| R42 | 资源更新/包替换/删除/同 packId reload | 中 | reloadPack、切包、删除 | 旧 clip sheet 失效；Dart 预算失配；同 packId 无 windowAttached 中间态 | request 携带 animation/durationMs；reload 完成 `removeWindows` → `windowEpoch++`；Dart 见 epoch/token 清旧；旧事件 token 拒 | T23/T42；Dart+JVM+Device | 回退 S6/S7 | S6/S7/S9；Native+Dart |
| R43 | Channel 中断/发送失败/应答丢失 | 高 | engine 未 attach、exception、handler 挂起 | 请求/事件丢失；悬空 active | grant-before-play；150ms 超时+settle fallback；Provisional TTL 600ms；onClipDone 失败仅诊断；status 健康查询 grace | T18–T20/T25/T27/T33–T35/T45；FakeChannel+Device | 回退 S6/S9；tokenless | S4/S5/S6/S9；双方 |
| R44 | 事件丢失/重复/乱序 | 中 | 主线程延迟、重放、旧回调 | active 残留/重复清理 | gen→token 匹配；无状态幂等；单线程；provisional TTL+settle；statusVersion 排序 | T07/T08/T19/T40；Dart | 回退 S5/S9 | S5/S9；Dart |
| R45 | 长时间暂停/屏幕关闭/Doze | 中 | PAUSED/still/长暂停 | wall timeout 误清或 active 悬挂 | `clipClockRunning` 活动预算；PAUSED/still 暂停；HIDDEN 清；静默不清理；健康查询仅显式失败计数 | T12–T15/T27/T40/T41；Dart+Device | 回退 S8/S9 | S8/S9；Native+Dart |
| R46 | Timer/订阅泄漏 | 中 | 替换/暂停/dispose/容器销毁 | 旧回调清新 clip/资源泄漏 | 单 timer + serial/身份复核；每次清旧 cancel；root provider 单订阅；dispose 全清；测试 fake queue | T21/T22/T43/T44；Dart | 回退 S5/S9 | S5/S9；Dart |
| R47 | 状态恢复/重启旧 clip | 中 | 进程/Engine 重启、Container 重建 | 旧事件污染新状态；token 复用 | 双端重启清；token runtime 实例前缀；authority 从 1；Native detach 清 clips/windowEpoch；旧事件 token/gen 不匹配 | T16/T17/T44/T45；JVM+Device | 重启重新授权；回退 | S3/S5/S7；双方 |
| R48 | 旧版本混用/旧 Dart 假 SENT | 中 | 新 Native+旧 Dart / 旧 Native+新 Dart | 误报消费成功/无事件/旧行为变化 | 成套 APK 升级；无 grant 不启 tokenized；旧 Dart requestClip→null→tokenless；旧 Native 缺字段→无 active | T24/T28；Fake+Device | 回退版本；保持 tokenless | S2/S4/S6；发布 |
| R49 | 新增 reaction 类型扩展成本 | 低 | 未来 tickle/annoyed 等 | 需同步 kind 白名单/动画归属/时长/测试 | 协议冻结 kind 集合；新增类型需修订+双方样本+测试；禁止 Native 自造身份 | 扩展评审/测试 | 未支持类型回退 tokenless | 架构；未来 |
| R50 | still/暂停时钟信号不完整 | 中 | 系统 animator scale 变化、透明/遮挡、companion 切换 | 短暂误判 clock；预算早/晚 | `clipClockRunning` 含 animationsOn/dimmed/systemShown/companion/ticket；tick 变化即时发布 + 2s poll 兜底；P0-5 显式失败策略 | T12–T15/T37/T40；Device | 回退 S8；fallback | S8/S9；Native+Dart |
| R51 | requestClip 往返延迟影响手感 | 中 | Flutter 主线程繁忙/低端机 | tap 反馈延迟/回退率 | 同进程通道快路径；150ms fallback；S11 记录 p50/p95；超阈值回 S2 评估 | S6/S11 日志/录屏；Device | 回退 tokenless；不改冻结架构 | S6/S11；Native+Dart+QA |
| R52 | 上游无 attemptId（R04 残留） | 高 | 同会话无间隙重试 | generation 不变；旧/新执行视觉可能混用 | token 保片段；authority 明确降级；不伪造时间戳/随机/哈希；R04 保留 | T10；Dart | 文档/验收不宣称解决 | 上游 Host 协议；未来 |
| **R53** | 150ms 超时后 Dart 幽灵 active/并发旧 op 写入 | 高（阻塞，设计已关闭；实现待验证） | grant 慢于 Native 超时/fallback；settle 丢失；并发 requestClip await 交错 | Dart 保留 active/旧 op 覆盖新 provisional/窗口错配 | Provisional 不耗预算；Native 单决策+settle fallback；`requestSerial`+每 await 复核+earlyOutcome；TTL 600ms 转 Reconciliation；status 匹配可 promote；compose stale 返回 false 零写入 | T33–T36/T45/T49/T53；Dart+JVM | 回退 S5/S6；tokenless fallback | S5/S6；双方 |
| **R54** | 初始 status/查询与事件乱序 | 中（已缓解） | 查询 V1 晚于事件 V2；立即 tap 无 status；查询失败 | 旧快照覆盖新状态；误用 clock；错误 grant | `statusVersion` 单调应用；`ensureStatus(80ms)` 授权前检查；查询/事件同源；无 status 拒绝 grant→tokenless | T39/T40/T44；Dart | 回退 S4/S5/S9 | S4/S5/S9；Dart |
| **R55** | 正常 status 静默被误判为 Channel 失联 | 中（已缓解） | 长暂停无 status 事件 | 正常长暂停被误清 active | 静默不清理；仅显式 `status()` 查询失败计入 unhealthy；health interval 30s 成功即清零；失败 grace 10s | T27/T41；Dart+Device | 回退 S9 | S9；Dart |
| **R56** | 同 packId reload 未识别旧 clip 失效 | 中（已缓解） | reloadPack 后窗口立即重建，无 windowAttached=false 事件 | Dart 残留旧 active；旧事件错配 | `removeWindows()` 递增 `windowEpoch` 进 status；`activeClipToken=null`；Dart 见 epoch/token 变化清旧；不依赖 packId | T23/T42；JVM+Dart+Device | 回退 S7 | S7/S8；Native+Dart |
| **R57** | Runtime/Bridge 生命周期误实现 | 中（已缓解） | 开发者把 Bridge 卸载当 dispose，或重复创建 runtime | active 丢失/重复订阅/旧回调进入新 runtime | 单一所有权表 §8.4：root ProviderContainer 拥有；Bridge 仅首读；dispose 只在容器销毁；token runtime 前缀隔离 | T21/T22/T43/T44；Dart | 回退 S5 | S5；Dart |
| **R58** | one-shot/overlay-loop/drag loop 时钟语义回归 | 中（已缓解） | 用 `looping` 误当 `reactionLoops` 或反之 | tap 不扣预算 / drag 误耗预算 / 永久卡死 | 字段定义唯一公式；`FrameClock` 只读 getter 定义 `hasTokenizedOneShot`；Kotlin 真值表测试 + Dart derived clock | T37/T38/T12–T15；JVM+Dart+Device | 回退 S8 | S8；双方 |
| **R59** | requestId/generation/token 溢出 | 低（已缓解） | 极端长生命周期/注入 | 回绕/重用导致旧事件碰撞 | 三者均 fail-closed：requestId 溢出停止 tokenized；generation 饱和拒绝新 grant；token tryNext null 拒绝；不回绕 | T46/T47；Dart+JVM | 回退 S3/S5 | S3/S5；双方 |
| **R60** | Provisional grant 启动后 settle 与 status 均丢失（双消息丢失） | 中（阻塞，设计已关闭；残余风险保留） | 极端通道丢消息：Native 已播放但 settle(started) 与 status 事件均丢失 | 旧设计 TTL 后毫无跟踪；Reconcile 窗口外/通道持续断时 Native 仍可播放至自然结束（无 Ghost、无 Dart Active） | TTL 到期进入有界 Reconciliation（2s/500ms 显式查询）：token 匹配转正 Active、token 不匹配退出、onClipDone 清理、超时退出；不耗预算/不阻塞新请求；诊断 adopted/absent/done/expired；R60 从低改中并保留残差 | T56/T50/T33/T39/T40；Dart+JVM+Device | 回退 S5/S9；保持风险披露 | S5/S9；双方 |
| **R61** | Dart 并发 `requestClip` 旧 op 覆盖新状态/幽灵 Provisional | 高（阻塞，设计已关闭；实现待验证） | 请求1 await ensureStatus/查询期间请求2到达；continuation 逆序恢复 | 旧 op 创建 provisional/覆盖新状态/清理新请求状态/timers 泄漏 | `requestSerial`+`_RequestOp`；每个 await 后与写入前校验 current/disposed/packGeneration；合法新请求入口同步 supersede；早 settle 记录；dispose serial 失效；malformed 三段式（仅新 id 候选清旧） | T49/T53/T33/T22/T44；Dart provider/fake timer+MethodChannel | 回退 S5；保持 P0-A 未关闭不得发布 | S5/S10；Dart |
| **R62** | Riverpod 重算导致 Authority/Runtime 重建、订阅/状态丢失、初始化竞态 | 高（阻塞，设计已关闭；实现待验证） | Provider 内 watch 动态业务状态；Bridge 生命周期误实现；binding 先读后 listen/初始 pack 误触发 onPackChanged；通道 handler 晚装 | Authority generation 重置/对象身份变化/timers 泄漏/active 丢失/首变更漏/初始 query 与事件乱序 | Authority/Runtime Provider 零动态 watch（仅 ref.read）；binding 先 listen（fireImmediately:false）→sync read 初值 observe→initialPackBaseline 不触发 onPackChanged；Runtime 先 onDispose→同步装 handler/订阅→单次初始查询（500ms 超时/单 in-flight）；Bridge 仅首次读取/保活；Container dispose 唯一清理 | T54/T21/T43/T44/T22/T39/T40；ProviderContainer/widget test | 回退 S3/S5；若误加 watch/顺序错误必须修正 | S3/S5；Dart |
| **R63** | Companion 正常/失败接管、退出与 tokenized clip 状态不一致 | 中（阻塞，设计已关闭；设备待验证） | 正常接管冻结保留旧 clip/退出恢复；geometry/构造失败仍 stopLoop 或终止 clip/发布 companion=true；status 条件字段缺失 | Dart/Native 状态分叉；幽灵/退出意外播放；失败接管丢 clip；companionRendering 未参与版本 | 方案 A 但顺序重排：先 geometry+构造 renderer 成功→stopLoop→broker.reset(companion) settle fallback 不播→endReaction 丢弃→clips.reset→companionView→publishStatus(active null/clock false/companion true/windowEpoch 不变)；失败（geometry null/构造异常/companionAllowed=false）不终止 clip、不置 companionView、不发布 companion=true、恢复/保持 loop；退出不恢复；companionRendering 常驻第五字段参与六键/statusVersion/同源 | T51/T42/T15/T37/T16/T17；JVM StatusPolicy+Dart fake+Device(WebView) | 回退 S7/S8（按依赖 S8→S7）；旧 Companion 冻结行为 | S7/S8/S11；Native+Dart+Android |
| **R64** | `settle(started)` 后无法确认 Native 启动导致 Active 无限停留 | 高（阻塞，设计已关闭；实现待验证） | status 事件丢失；后续查询更新版本 token 不匹配；TTL/Reconcile 与 settle 交界未定；查询无超时 | Active clock=false 不耗预算、查询成功不触发 unhealthy、永不清除；迟到 settle 丢弃或重复启动 | Active 携带 startBaselineVersion/startConfirmed/startSuspect；新版本匹配确认；新版本 mismatch 立即显式 status 查询（单 in-flight/每次500ms超时）确认后清；启动定时 1000/1500/2000/2500 最多4次查询、+3000 硬清（clip_start_unconfirmed）；TTL→Reconcile 后匹配 settle started 仍 promote Active unconfirmed、fallback 立即退出；期间不耗预算；onClipDone 可直接清 | T50/T33/T40/T27/T56；Dart fake clock+status fake | 回退 S5/S9；保持未通过 | S5/S9；Dart |
| **R65** | 非法/过期 `requestClip` 与 Native fallback 旧状态不一致 | 中（阻塞，设计已关闭；实现待验证） | 旧 active 存在时收到 stale malformed/unproven malformed/新候选 malformed 或 Dart 返回 error/notImpl/null/非Map/错Map/异常 | 过期 malformed 清掉新状态；或新 malformed 未清旧导致幽灵；异常回复处理不一致 | 三段式：stale probe（合法 int id≤lastSeen，无论其余 malformed）零修改返回 `{accept:false}`；合法新 id>lastSeen 的 malformed 才 serial++/清旧/timers/lastSeen=id/抛 invalid_clip_request；缺失/非法 id 零修改只抛错（旧状态由 status/启动确认/TTL 收敛）；Native 所有异常回复统一 finishFallback（settle fallback+tokenless 覆盖旧，0 cancelled）；status activeToken null；P01–P31 | T53/T25/T26/T48/T19/T49/P03–P09/P21/P29–P31；Dart fake+JVM+集成 | 回退 S5/S6；不得发布旧 malformed 规则 | S5/S6；双方 |
| **R66** | 六键 status/同版本冲突/低版本 windowAttached=false 乱序污染 | 中（阻塞，设计已关闭；实现待验证） | windowAttached 未纳入六键校验；同版本内容不同；低版本旧快照含 windowAttached=false/companion=true；版本顺序错误 | 旧快照清掉新 active；错误内容覆盖；合同缺口导致策略误判/时钟误算 | Status 合同=五字段+windowAttached 六键严格；同一 statusContent/currentStatus 快照，查询/事件同源同版本，任一字段变化升版本；低版本直接丢弃无副作用；同版本同内容幂等、异内容协议违规拒收并计失败；windowAttached=false/companion=true 仅在接受版本后生效；applyStatus 顺序：版本门控→终止哨兵→epoch→windowAttached→companion→token/clock | T52/T37/T40/T51/T54/P20/P24/P29；Dart unit/MethodChannel fake+Kotlin StatusPolicy | 回退 S4/S5/S8/S9 | S4/S5/S8/S9；双方 |
| **R67** | statusVersion/windowEpoch/requestId 溢出与饱和 Active 清理 | 低（阻塞，设计已关闭；极端触发） | 极端长生命周期/注入到 Long.MAX；饱和时已有 Active 但“不发新状态”矛盾 | 回绕导致排序/epoch/请求碰撞；已有 Active 无法感知饱和而悬挂 | 正常快照只用 0..MAX-1；任一计数器需到 MAX 触发终止哨兵：Native broker 禁用/endReaction 丢弃/clips.reset/stopCompanion+removeWindows 静默清理，冻结并发布/可查询终止快照 MAX/MAX、active null、clock false、companion false、windowAttached false、showing false，不再 attach/请求；Dart 收到任一 MAX（事件或查询）→清全部+timers/饱和只读/拒绝 grant/不报冲突循环；requestId MAX 不分配/不回绕；ClipStatusPolicy 单调测试 | T55/T46/T47/P27/P28/P31；JVM+Dart | 回退 S8/S9；进程重启恢复 | S8/S9；双方 |
| **R68** | pack/animation/duration/reload、listener 初始化与 windowEpoch 协作 | 低（阻塞，设计已关闭；实现待验证） | 初始 pack 误触发 onPackChanged；reloadPack 同 packId/切包/删除；request 等待期间 pack 变化；duration 不一致 | 初始挂载误清状态；Native 动画/时长与 Dart 身份不一致；旧 clip 残留 | Dart 请求 durationMs 与 pack 一致；binding 初值只记 baseline 不触发 onPackChanged，仅真实变化 `ref.listen` → clear+`_packGeneration++`；in-flight op 记录 packGeneration 失败；Native grant 前复验 loadedKey/pack/animation/duration/!companion；reload 完成 removeWindows→windowEpoch++→status；listener/epoch 先到先清后到幂等；初始 pack 不清状态 | T23/T42/T54/T55/P07/P08/P21；Dart+JVM+Device | 回退 S5/S6/S7；保持未通过 | S5/S6/S7；双方 |

**阻塞性分类（Rev.4.2）：**
- **实施阻塞风险（Rev.4.2 设计层已关闭，需经阶段测试验证）：** R53、R57、R58、R59、R60、R61、R62、R63、R64、R65、R66、R67、R68（均已给出唯一设计裁决，实现前保持“阻塞未验证”口径；具体测试见 §12）。
- **既有风险、按阶段验证/设备补证（非本轮新增设计阻塞）：** R35、R37、R38、R39、R41–R52、R54–R56（规则沿用 Rev.4 并受本节新规则补充）。
- **未来非阻塞：** R36（多宠物/多 surface）、R49（新增 reaction 类型扩展成本）、R52（上游无 attemptId，R04 保留）、R40（系统回收设备验证）、R51（requestClip 延迟待真机测量）。
- **测试证据边界：** R63 需 S11 真实 WebView Companion 设备证据；R60/R64/R61 需 fake clock/通道 fake + S10；R62 需 ProviderContainer widget test；KVM/JVM/Dart fake 结论不得冒充真机验收。


### 13.1 风险表与门禁/测试一致性核对（Rev.4.2）

| 风险/问题 | 设计状态 | 对应阶段 | 对应测试 | 门禁 |
|---|---|---|---|---|
| R53/P0-3 | 设计关闭（Provisional+settle/TTL/early settle） | S5/S6/S9 | T33–T36/T49 | G2/G3/G4 |
| R57/R62/P0-3 | 设计关闭（零 watch+初始化顺序绑定） | S3/S5 | T54/T21/T43/T44 | G2 |
| R58/R66/P0-1 | 设计关闭（六键合同/windowAttached/版本顺序） | S4/S5/S8 | T37/T38/T52/T54 | G2/G4 |
| R60/P0-E | 设计关闭（Reconciliation 2s/4次/500ms 超时） | S5/S9 | T33/T56 | G4/G5 |
| R61/P0-2/P0-A | 设计关闭（requestSerial+三段式 stale/malformed） | S5 | T49/T53 | G2 |
| R63/P0-C/P1-2 | 设计关闭（Companion 正常/失败接管重排） | S7/S8/S11 | T51/T16/T17 | G3/G4/G6 |
| R64/P0-4/P1-7 | 设计关闭（启动确认 1s/4次/3s；边界收敛） | S5/S9 | T50/T56 | G4 |
| R65/P1-A | 设计关闭（三段式+统一 fallback） | S5/S6 | T53/T25/T26 | G2/G3 |
| R67/P0-5/P1-3 | 设计关闭（MAX/MAX 终止哨兵+requestId/token 边界） | S3/S5/S8/S9 | T55/T46/T47 | G2/G4 |
| R68/P1-5/P1-6 | 设计关闭（pack baseline/packGeneration/时间上界） | S5/S6/S7 | T23/T42/T54/T12 | G2/G4 |
| R04/O1 | 已知限制（非 G1 阻断） | 上游未来 | T10 | 保留披露 |


## 14. 阶段门禁（Rev.4.2）

| 门禁 | 通过条件 | 阻塞阶段 | 未通过处理 |
|---|---|---|---|
| **G0 — 基线与审计一致** | S1 核对 HEAD/status/remote/frozen 与 §1 一致（`cea558f3`、ahead 10/behind 0、clean、冻结 diff 空、Rev.4.2 证据包/哈希核对） | 全部 | 停止报告差异；不切分支/不改历史 |
| **G1 — Rev.4.2 审批与解冻** | 人工/ChatGPT 复核通过并明确签署：① 五个 P0（P0-1 六键 status 含 windowAttached、P0-2 stale malformed 不清更新状态、P0-3 Provider/binding 初始化顺序、P0-4 settle/启动确认/Reconcile 边界、P0-5 MAX/MAX 终止哨兵安全清理）全部设计关闭；② P1-1..P1-8 均有明确处置（设计已冻结或实施/设备验证项），无内部矛盾；③ 协议样本 P01–P31、T01–T56 更新完成且每项标注目标/前置时序/双端预期/断言/层级/S 阶段/不能证明；④ 无未批准的冻结范围修改；⑤ 批准 U1+U2+U3（U4 可选）；⑥ S1–S14 顺序/依赖图/文件边界一致，无未声明阶段依赖；⑦ 无新的实质性阻断问题，G1 审批材料完整；⑧ 默认状态未批准→经签署后生效 | S3–S14 | 不进入编码；若 U1/U2 被拒→方案终止于审计，Stage4 保持挂起；若发现新的实质架构错误才允许增加新 P0，否则不得重开整体审计 |
| **G2 — Dart 身份/协议/Runtime/Provider** | S3–S5 单测 + 全量 442 + analyze 0 errors/0 warnings 全绿；T21/T22/T33–T36/T39/T43/T44/T46/T47/T49/T53/T54 Dart 侧通过；无幽灵 active；旧 op 零写入；stale malformed 不清新状态（T53）；Provider 初始化顺序/identity 稳定/订阅唯一/dispose 后零回写（T54）；六键解析严格（含 windowAttached）；无 `PetState/Mood/Signals` 写入或冻结文件修改 | S6 | 修复/回滚 S3–S5；不得先写 Native |
| **G3 — Native 入口/生命周期/Companion** | S6–S7 Kotlin 283+新增全绿；T25/T26/T34–T36/T42/T48/T51/T53（Native 侧）JVM 通过；异常回复统一 fallback 且不二次播放；Pending 替换/timeout/迟到 callback 同线程顺序正确；Companion 成功接管终止、失败接管不终止；tokenless/N1–N38 全回归；无 Channel 新增/无 TIMEOUT/reactionToken | S8 | 回退 S6/S7；若需改 OverlayPolicy/Visibility/Service/CompanionFloat* → 停下申请 |
| **G4 — 六键时钟/启动确认/预算/Reconciliation/饱和** | S8–S9 真值表/T12–T15/T27/T37/T38/T40/T41/T50/T52/T55/T56 全通过；one-shot=true、drag=false、Companion 状态与清状态、windowAttached 合同与同源版本/同版本冲突、终端哨兵清 Active（T55）、启动确认有界（1s 查询/3s 上限、不无限停留）、Reconciliation 有界（4 查询/2s 截止）、同版本异内容拒收、溢出无回绕、暂停不误清、无 600ms、无 Channel 出站、无 timer/subscription 泄漏 | S10 | 回退 S8/S9；重新评审时钟/预算/启动确认/饱和，不硬写假信号 |
| **G5 — 跨端自动化** | S10 P01–P31 双端样本一致、T01–T56 适用项通过或诚实未执行；T49–T56 全部有对应层级证据（含 T53 stale/unproven、T54 初始化、T55 终端哨兵）；双 Engine instrumentation（有设备则跑，无设备编译并标注未执行）；Fake/JVM 不冒充设备验收 | S11 | 修复或注明未执行；不得跳过/删除测试 |
| **G6 — 真机验收** | S11 设备矩阵全部有 logcat/录屏/延迟记录；同 packId reload、暂停/still、权限、窗口重建、快速点击、drag 计数、Companion 正常/失败接管与退出、双 Engine（若可）通过；未执行项明确标注 | S12–S14 | 回 S6–S9 修复后重走 S10/S11；门槛不降 |
| **G7 — 回归/文档/交付** | S12 全量回归 + 冻结 diff 仅批准文件 + clean；S13 文档/协议/风险一致（含 Rev.4.2 规则与历史修正）；S14 提交链完整/独立/证据齐全 | 结项 | 不交付“通过”结论 |
| **G8 — 最终状态口径** | 仅 G0–G7 全满足可称「E3 Dart 阶段 4 通过」；否则保持挂起/有条件/未通过；E3 全链路仅在 X9–X12+设备证据齐全后可称闭环 | 结项 | 如实标注未完成/阻塞项 |

---

## 15. 回滚策略（Rev.4.2）

1. **阶段独立提交：** S3–S13 每阶段独立提交；`git revert <sha>` 回退；不改历史、不 reset/rebase/amend、不 push。
2. **协议天然降级：**
   - 只回退 Dart runtime/协议扩展：新 Native 调 `requestClip` 无合法 grant → 立即/150ms fallback tokenless；`onClipDone` 旧 Dart/default 仅在无 grant 时不发生；旧行为保持。
   - 只回退 Native：旧 Native 不调 `requestClip`，不要求新 status 字段；新 Dart `hasClipStatusFields=false`，无 active；旧视图保持。
3. **字段/方法新增向后兼容：** `requestClip`/`onClipRequestSettled` 新方法；status 六键合同（五新增字段+`windowAttached` 必填 bool）由新 Dart 严格校验，旧 Dart 忽略未知字段；`onClipDone` 三键不变；回退不破坏旧版（旧 Dart 忽略未知 status 字段；旧 Native 缺字段由新 Dart 拒绝 grant/清状态）。
4. **Rev.4.2 局部回滚风险重开映射：**
   - 回退 S5（requestSerial/三段式 stale malformed/binding 初始化）：重开 **R61（并发旧 op）与 R65/P0-2（stale malformed 清更新状态）**，且 Provider 初始化竞态（T54）恢复未验证；不得发布。
   - 回退 S6（broker 异常回复/Pending 竞争）：重开 R53/R65 与 P1-1 迟到回调风险；Native 无 grant 自动 tokenless 可作临时降级，但不得宣称 Stage4 通过。
   - 回退 S7（Companion 接管/失败路径/reload）：重开 **R63（Companion 冻结/恢复旧 clip）** 与 R42/R56；Companion 页面旧行为恢复但不得发布 tokenized Companion 共存。
   - 回退 S8（六键合同/版本/终止哨兵）：重开 **R58/R66/R67/P0-1/P0-5**（windowAttached 合同缺失、同版本冲突/终止清理失效）；旧 Dart 仍可工作但新 Dart 必须停止 grant。
   - 回退 S9（启动确认/Reconciliation/查询超时/预算）：重开 **R60/R64/P0-4/P1-7**（Active 启动悬空、TTL 后无跟踪、查询无超时）；保持未通过状态并恢复旧 TTL 兜底风险披露。
   - 回退 S10/S11：仅失去自动化/设备证据，不放宽 G5/G6 门槛。
5. **缺陷修复：** S10/S11 发现缺陷回对应阶段单独修复提交，不混入测试/文档阶段；失败提交不保留。
6. **回滚触发：** 冻结越界、旧回归失败、协议不一致、幽灵 active/重复事件、并发旧 op 写入、Provider 重建、Companion 残留、启动确认悬空、Reconciliation 泄漏、终端哨兵未清 Active、设备项失败、拒绝 U1/U2 → 停止并回退相关阶段。
7. **无数据迁移：** 无新磁盘格式/存储键，回滚无数据兼容问题。

---

## 16. 最终验收标准（Rev.4.2）

只有同时满足才可将 **E3 Dart 阶段 4** 标为**通过**：

1. **G0–G8 全部通过**；B1–B8 与 Rev.4.2 的 P0-1..P0-6/P1-1..P1-4/P0-A..P0-E/P1-A 及 Rev.4.2 P0/P1 按批准方案实施，无未审计偏离。
2. **协议（P0-2/P0-3/P1-A）：** `onClipDone` 三键冻结；`requestClip` 精确四键/严格类型/kind 白名单/animation 归属/durationMs 两端一致；grant/reject/settle schema 不变；三段式请求分类：stale malformed 零修改、malformed 新候选清旧+lastSeen+error、unproven 零修改；异常回复统一 fallback；tokenless 覆盖旧（0 cancelled）；无第二 Channel/TIMEOUT/`reactionToken`/`presentationRevision`。
3. **Status 六键合同（P0-1/P0-5）：** `hasClipStatusFields` 校验 statusVersion/windowEpoch/activeClipToken/clipClockRunning/companionRendering/**windowAttached** 六键存在且类型严格；windowAttached 定义/Companion 关系/同快照同版本；查询与事件同源同版本；`clipClockRunning` 与 Dart 派生均使用同快照 windowAttached/companion；版本门控→epoch→windowAttached=false→companion=true→状态机顺序；同版本异内容拒收；低版本丢弃；`statusVersion/windowEpoch` MAX/MAX 终止哨兵触发 Native 安全清理+冻结快照，Dart 收到任一 MAX 清状态+饱和只读+拒绝 grant，不回绕；事件丢失可由查询清理。
4. **并发/请求/Provider（P0-2/P0-3/P0-A/P0-B）：** requestSerial+每 await 后校验+early settle+dispose 失效；stale/unproven malformed 绝不清更新状态（T53/T49）；Authority/Runtime 零 watch root Provider；binding 先 ref.listen→sync ref.read→initialPackBaseline；订阅唯一/identity 稳定/Container dispose 全清且不依赖顺序/dispose 后零回写（T54）；packGeneration/初始 pack 不清状态。
5. **生命周期边界（P0-4/P1-2）：** Provisional TTL 与 settle 同刻竞争统一收敛；Reconciliation 匹配 settle started 转 Active unconfirmed / fallback 退出；启动确认 1s/1500/2000/2500 最多4查询、每次500ms超时、3s硬清；Reconciliation 0/500/1000/1500 最多4查询、2s硬截止；Companion 成功接管终止/失败接管不终止不发布 companion=true/退出不恢复；detach/双 Engine 隔离；同一主线程 broker Pending/timeout 顺序；T33/T50/T56/T51/T16/T17/T29/T45 通过。
6. **时长与预算（P1-6/P1-7）：** pending 20 总尝试/1900ms+余量=2000ms grace；budget=duration+2500ms 覆盖；unconfirmed 不耗预算且 3s 上限；Reconcile 不耗预算且 2s/4 查询；最坏保留上界明确；timer serial/身份复核；无 600ms；超时仅本地清理无 Channel。
7. **身份（P0-6）：** Dart 独占创建；RunInstanceKey/Authority 规则/溢出 fail-closed/R04 保留；TokenSequence/requestId 作用域与生命周期符合 §7.18；逐项测试通过。
8. **测试（B7）：** T01–T56 适用项全部在对应层级通过（T49–T56 不得缺项，含 T53 stale/unproven、T54 初始化、T55 终止哨兵）；Dart 全量 442+新增全绿；Kotlin 283+新增全绿；analyze 0 errors/0 warnings（infos 如实记录）；旧测试不跳过/不删除；P01–P31 双端一致；证明层级区分明确。
9. **设备：** S11 设备矩阵（单 tap/快速连点/替换/drag 0/1、PAUSED/still/系统动画关闭/HIDDEN/SHOW 恢复、同 packId reload、权限/切包/窗口重建、Companion 正常/失败接管与退出、Engine detach/attach、延迟记录）均有 logcat/录屏证据；未执行/未通过不得写通过。
10. **兼容：** 旧 Native+新 Dart、新 Native+旧 Dart、旧包、tokenless、drag、旧 Companion 旧包行为全回归不变；旧 Native 缺 windowAttached/任一键→拒绝 grant/清状态；无假 SENT 新路径；成套 APK 升级语义验证。
11. **范围与交付：** 仅 U1/U2/U3（及可选 U4）批准文件变化；冻结区 0 diff；工作区 clean；每阶段独立提交、父链清晰；无 push/merge；未启动 Phase 0/1；S1–S14 依赖图/输入输出齐全；报告含实际命令/退出码/数量/设备证据/未完成项；三份主文档与代码/测试/风险一致。

**状态口径：** E3 Native 阶段 1–3 沿用「有条件通过」；E3 Dart 阶段 4 当前仍「未实施/挂起」；E3 全链路未闭环；Phase 0/1 门禁不变；远端未推送。

---

## 17. 尚未解决的问题与明确责任方

| # | 问题 | 状态 | 影响 | 责任方/路径 |
|---|---|---|---|---|
| O1 | 上游无可靠 `attemptId`（R04）：同会话无间隙重试 generation 不变 | 已知限制；保留 | 极端快速重试同 gen；由 token 兜底；不得宣称解决 | Host/Session 协议所有者（未来立项，需审批冻结业务协议） |
| O2 | WebView Companion surface 未接入 E3 身份 | 明确 out of scope；Rev.4.1 方案 A 仅清理旧 sprite clip | Companion 页面自身仍无 clipToken/onClipDone；其内部交互外部不可见 | iOS/Web Companion 负责人（未来独立协议） |
| O3 | Phase 1 Renderer / 统一 visual presentation | 冻结，不引入 PetPresentationController/Adapter | 未来跨 surface 统一视觉呈现需新设计 | Phase 1 架构负责人（解冻后立项） |
| O4 | 真机设备与 CI 自动化缺口 | `adb devices` 空；CI 不触发本分支/无 instrumented job | S11 与部分 S10 当前环境无法执行；不能写 CI/设备通过 | QA/发布负责人（提供设备/审批 CI 解冻） |
| O5 | U1/U2/U3 解冻批准 | **未批准（默认）**；待 Rev.4.1 下一轮复核签署 | 未批则不得进入 S3/不改 Native/不改 Dart | 架构审批人/ChatGPT；本报告仅提交审计结果 |
| O6 | requestClip 往返延迟 p95 未在真机测得 | 待 S11；150ms 为失败上限；启动查询/Reconcile 查询增加 IPC | 低端机主线程繁忙可能增加 fallback/迟滞/查询延迟 | S11 Native+Dart+QA；超阈值回 S2 重新评估 |
| O7 | 多宠物/多 Overlay 实例 | 当前单实例，未支持 | 单 lane 不适用多实例 | 产品/架构负责人（未来 surface-key 化） |
| O8 | `pet_visual.dart:7` 注释与历史文档冲突 | 已识别未改（只读） | 文档准确性 | U4/U3 批准人；S13 处理 |
| O9 | Android instrumentation 依赖/风格 | 现有 `android.test` 风格、无新依赖；无 pet 设备测试 | S10 instrumentation 受设备限制 | Android 构建负责人+QA；禁新依赖除非批准 |
| O10 | 进程/Overlay Service 被系统回收后的状态恢复 | 设计依赖重启新 runtime/Native 重初始化/不重放 | 极端场景仅能靠 status/TTL/Reconcile/epoch 清理 | Android 平台负责人（S7/S11 验证，R40） |
| O11 | status 六键合同（五字段+windowAttached 必填）为协议新增（需 U1/U2 同步发布） | 纳入 U1/U2 批准 | 新 Dart+旧 Native 缺任一六键（含 windowAttached）只能拒绝 grant/tokenless 并清异常状态；已设计 | 审批人/发布负责人；S2 明确 |
| O12 | 初始 status 查询失败/极慢设备下的 tap 回退体验 | ensureStatus 80ms 失败→tokenless；未实测失败率；启动查询 1s/3s 增加 IPC | 低端机首次 tap 可能回退旧行为（无事件但视觉正常） | S11 QA/性能负责人；若不可接受回 S2 评估预取/超时，不擅改协议 |
| O13 | 双消息丢失后通道持续失效的残留（R60） | 有限 Reconciliation 只能覆盖通道可恢复的窗口；通道持续断时 Native 仍可能播放至自然结束 | Dart 无 Active/预算/暂停跟踪；Native clip 有限时长后自行结束；无幽灵 Active；R60 保持中风险 | Native+Dart+S11；评估设备断连场景；不得宣称已彻底消除 |
| O14 | Companion 真实 WebView 生命周期与方案 A 的设备验证 | JVM 只能测状态派生/调用顺序；真实 WebView 启动/崩溃/reload/退出需 S11 | 若真实设备 startCompanion 顺序与假设不一致可能残留 status/token | Android/Companion 负责人 + QA（S11 T51 设备证据） |
| O15 | Provider 零 watch 架构的 lint/团队约定与测试约束 | Rev.4.1 仅设计；需 S3/S5 测试锁定 identity/订阅唯一 | 后续开发者误加 watch 会导致重建（R62 回归） | Dart 负责人（S3/S5 测试 + 文档）；Code Review 检查 |
| O16 | Kotlin/Dart 数值边界仅在 JVM/Dart 单测验证 | 平台 codec 证据已采集；真机跨端往返（Long.MAX 等）仍需 S10 集成 | 极端数值在真实平台编码路径若有差异需发现 | Native+Dart+S10；不得用假设替代 |
| O17 | P0-1..P0-5 与 P1-1..P1-8 的设计关闭需 S3–S10 实现与测试验证；S11 真实设备未执行 | 设计已关闭；实现/设备验证待阶段执行；不作为 G1 设计阻断 | 若实现偏离设计或设备发现差异，按 S10/S11 回对应阶段修复；不放宽门槛 | Native+Dart+QA（S3–S11）；G1 审批人 |
| O18 | Rev.4.2 未修改仓库/测试/文档，仅提交审计与方案 | 只读交付；证据包与报告哈希已生成；未启动 S3/U1–U3 | 代码/测试实现须待 G1 签署后按阶段独立提交执行 | 审批人/编码 AI；遵守冻结与提交纪律 |

> **P0/P1 关闭状态：** Rev.4.2 的五个 P0（P0-1..P0-5）与 P1-1..P1-8 在设计中均已给出唯一裁决/明确处置并落到协议/状态机/测试；Rev.4.1 的 P0-A..P0-E/P1-A 保持关闭。剩余 O1–O18 为上游增强、设备/CI 证据、批准/文档/性能/真实 Companion 与 codec 验证及实施阶段验证类，**无设计层阻断 G1 事项**；但 G1 默认未签署前不得进入编码，U1/U2/U3 默认未批准。

---

## 18. 最终审批建议与四部分交付摘要（Rev.4.2）

### 18.1 最终审批建议（G1 审批材料）

**建议：Rev.4.2 已满足进入 G1 签署的条件——建议审批人做一次最终复核后签署 G1，并批准 U1/U2/U3（U4 可选），随后由编码 AI 从 S1 开始按阶段执行。默认审批状态仍为「未批准」，本报告不自行签署。**

**G1 材料清单：**
1. Rev.4.2 完整架构与实施方案（本报告）及 §0.3/§0.4 修改差异/P0-P1 关闭表；
2. 代码/协议/测试证据索引（§1.4/§2.8/证据包）；
3. 协议样本 P01–P31；
4. 更新后的测试矩阵 T01–T56（§12）及覆盖映射（§12.3）；
5. R 风险表与 G0–G8 门禁一致性核对（§13/§14）；
6. S1–S14 依赖图与每阶段输入/输出/修改文件/验证/验收/回滚（§10/§10.0）；
7. 尚未解决问题列表（§17）与阻断判定（无设计层阻断 G1 项）；
8. 冻结范围/解冻 U1–U4 边界（§5.3/§11）。

**签署前重点核对：**
- P0-1：六键 status 合同（五字段+windowAttached 必填 bool）、`windowAttached` 定义/Companion 关系/参与版本/同源快照；
- P0-2：三段式请求分类（stale probe 零修改、新候选 malformed 才清旧+lastSeen、unproven 零修改）；P03–P09/P21/P29–P31 与 T53 一致；
- P0-3：Runtime 先 onDispose→同步装 handler/订阅→初始查询；Binding 先 listen→sync read→initialPackBaseline 不触发 onPackChanged；
- P0-4：TTL↔Reconcile↔settle started/fallback↔启动确认/3s↔onClipDone 的状态收敛表与定时器串号；
- P0-5：MAX/MAX 终止哨兵触发/终止序列/冻结快照/Dart 饱和只读，事件丢失也可查询清理；
- P1-1..P1-8：§4.12 结论；§7.16 时间上界；§7.18 作用域；T49–T56 覆盖；
- U1/U2/U3 文件清单与冻结边界不变；无新依赖/CI 修改。

**不建议的选项：** 跳过 U1 仅做机制层；把 PetStage 接入；恢复历史 P1–P7 presentation/`presentationRevision`；固定 wall timeout 代替活动时钟；保留条 4.1 旧规则（无条件 malformed 清旧、MAX 不发状态、Companion 暂停旧 clip、Provider watch 重建）。**若拒绝 U1/U2：** 停在审计，维持 Stage4 挂起。

### 18.2 交付摘要（四部分）

1. **做了什么：** 以 Rev.4.1 为基础逐项核实五个 P0 与八个 P1，检查当前仓库源码（`PetOverlay.kt` status/windowAttached/producer 所有权/startCompanion 顺序；`overlay_channel.dart` status 无超时；Riverpod 3.4.3 `ref.listen`/Provider 重算；`PetPack` 无 ==；pubspec dev deps；CI/设备事实）并重跑基线（Dart test/pets 442、analyze 0 errors/0 warnings/19 infos、Kotlin 26 类 283 tests）。形成完整 `E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV4_2.md`：P0-1 六键 status 合同；P0-2 三段式 stale/malformed 分类；P0-3 初始化顺序；P0-4 settle/启动确认/Reconcile 交界；P0-5 MAX/MAX 终止哨兵；P1-1..8 结论；协议样本扩至 P01–P31；T01–T56 更新与覆盖映射；风险/门禁/回滚/验收/未决项/审批材料同步；新增 §7.16–§7.18、§10.0 全周期依赖与输入输出矩阵；证据包与 SHA-256。
2. **结果如何：** 五个 P0 全部在设计层闭合（§0.4），P1 全部有明确处置（设计冻结或实施/设备验证项）；未发现新的实质性阻断问题；协议/状态机/并发/生命周期/测试之间一致性已核对；S1–S14 无未声明依赖；本轮未修改仓库（clean，HEAD 未变）、未提交/推送/合并、未启动 S3、未解冻 U1/U2/U3、未改任何生产/测试/文档仓库文件。
3. **遗留什么：** 仍需审批人签署 G1 与 U1/U2/U3（默认未批准）；所有设计需 S3–S10 实现与测试验证；S10 Android instrumentation 与 S11 真机证据缺失（`adb devices` 空、CI 不触发本分支）；R60 通道持续失效残差、R04 无 attemptId 限制保留；真实 Companion WebView/失败接管、Choreographer/WindowManager、双 Engine、Long.MAX 真实往返与延迟 p95 待 S11/S10；文档/历史引用需 S13 在 U3 后更新；`pet_visual.dart:7` 仅 U4 可选。
4. **下一步：** ① 审批人按 §18.1 对 Rev.4.2 做最终复核并签署 G1；② 签署后编码 AI 从 S1 开始，按 §10/§10.0/§14 每阶段独立提交与门禁执行，不得跳阶段/合提交/越界；③ S10/S11 准备设备/CI 证据；④ 全部 G0–G8 通过后再评估 Stage4 通过与 E3 全链路闭环；未获批前保持「不启动 S3、不改 Native、不改 Dart、不开始生产实现」。

---

## 附录 A：Rev.1 → Rev.2 → Rev.3 → Rev.4 → Rev.4.1 → Rev.4.2 差异摘要

- **Rev.1：** 初版预审；确认 Stage4 未实现、B1–B3 阻塞、600ms 不成立、初步测试矩阵。
- **Rev.2：** 修正 ahead/behind 为 ahead 10/behind 0；B1 仅机制层/阻塞、B2 无消费者架构阻塞、B3-A Authority、固定 wall timeout、D0–D6。
- **Rev.3：** 定案 Request-Grant、独立 `OverlayClipRuntime`（PetStage 不接入）、组合 RunInstanceKey/Authority、Native `clipClockRunning` 活动预算、应答表/32 项矩阵、S1–S14、U1–U4。
- **Rev.4：** P0-1 四字段时钟与真值表；P0-2 协议/样本 P01–P20；P0-3 Provisional+Settle+TTL；P0-4 root Container 所有权；P0-5 初始 status/版本/静默/失败；P0-6 RunInstanceKey/溢出；P1-1..P1-4；T01–T48；R35–R60。
- **Rev.4.1：** P0-A requestSerial/并发；P0-B 零 watch+binding Provider；P0-C Companion 方案 A+第五字段；P0-D 启动确认；P0-E Reconciliation；P1-A malformed 清旧+统一 fallback；P01–P28（Rev.4.2 扩至 P01–P31）；T01–T56；R61–R68；G1 十项。
- **Rev.4.2（本文）：**
  1. **P0-1：** 版本化 Status 合同明确为 **5 新字段 + 既有必填 bool `windowAttached`（六键）**；`hasClipStatusFields` 六键严格校验；`windowAttached` 定义/Companion/`showing` 区分/同快照同版本；`clipClockRunning` 与 Dart 派生使用同快照；请求策略/清状态顺序；P20/P29；T37/T51/T52/T54。
  2. **P0-2：** `requestClip` 三段式分类：stale 探针（合法 int id ≤ lastSeen，无论其余字段）零修改 `{accept:false}`；合法新 id 的 malformed 才清旧+lastSeen+error；id 缺失/非法/越界不清状态只抛错；§7.2/§7.12、P03–P09/P21/P29–P31、T53/T49。
  3. **P0-3：** Runtime/Binding 初始化顺序冻结（onDispose→handler/订阅→初始查询；listen 先装→sync read→initialPackBaseline 不触发 onPackChanged；回调读最新值；dispose 零回写）；§7.17/§6.3/§8.4、T54/T39/T40。
  4. **P0-4：** TTL/Reconciliation/settle/启动确认交汇唯一化：TTL→Reconcile 后匹配 settle started 仍 promote Active unconfirmed、fallback 退出；Active 重复 settle 幂等；查询 cadence/超时（500ms，单 in-flight）；启动 3s/Reconcile 2s 硬上限；§7.4/§7.9/§7.11/§8.2、P23/T50/T56。
  5. **P0-5：** `MAX/MAX` 终止哨兵：正常仅用 0..MAX-1；触发时 Native broker 禁用/endReaction 丢弃/clips.reset/stopCompanion/removeWindows 静默清理并冻结终止快照；`status()`/事件均可让 Dart 清 Active 并饱和只读；§7.14/§7.8/§8.2、P28/T55。
  6. **P1 全部结论：** Broker 同线程竞争；Companion 失败接管不终止+startCompanion 顺序重排；TokenSequence/requestId/作用域表；双 Engine producer token 校验；pack listener 初始基线/双清；时间上界（duration+2500 与 3s/2s/4 次查询）；§4.12/§7.16/§7.18/§10.0。
  7. **全周期证据：** §10.0 依赖图与阶段 I/O/文件/验证/验收/回滚矩阵；S1–S14 阶段细则同步；T01–T56 保持并更新行/覆盖映射；风险表补充 R62–R68 修订；G0–G8、回滚、验收、未决项更新；证据索引与 SHA-256。

## 附录 B：证据包 SHA-256

见 `/workspace/e3-dart-stage4-rev4-2-evidence/SHA256SUMS.txt` 与 `REPORT_SHA256.txt`。本轮未执行设备测试、未修改仓库、未提交/推送；所有“已解决”均为设计层结论，代码/测试实现待 G1 签署后按 S1–S14 执行。
