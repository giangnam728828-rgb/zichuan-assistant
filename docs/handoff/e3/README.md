# E3 交接材料索引（审计与验收记录）

**整理时间：** 2026-12-15（GMT+8）
**基线提交：** `cea558f3d535c6cc0acec1d42f69675fd4e1ee2e`（`feat/pet-integration-prep`）
**分支：** `handoff/e3-audit-records`（仅追加文档与证据，不改代码、不改冻结文件、不改写历史）

> 本目录保存 E3-Native 收尾审计与 E3 Dart Stage 4 实施前审计的本地文档、测试日志与验收记录，供后续 AI 接手查阅。
> **这些材料不构成 E3 Dart Stage 4 的实施批准。** E3-Native 阶段 1–3 仍为有条件通过；E3-Dart 阶段 4 仍挂起，G1 未签署，U1/U2/U3 未批准。

## 目录

### `plans/`：设计与预审文档

| 文件 | 说明 | SHA-256 |
|---|---|---|
| `E3_DART_STAGE4_PREAUDIT_REPORT.md` | 首次实施前审计报告 | `d60502c1b876907748b1d8e1818aec7cfdc14b5b2a52695ce620a11ecaf5e8c3` |
| `E3_DART_STAGE4_PREAUDIT_REPORT_REV2.md` | 预审复核报告 | `48f05111ad00afda57182935de50d15ff58b7dc0937d13673edf54d10b8e5c7d` |
| `E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV3.md` | 架构决策与全周期实施方案 Rev.3 | `41260e8e507c87b304499d89b482605ad2d93542c115ad561fab75cdf613ccf5` |
| `E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV4.md` | Rev.4 | `34ddc0c1bbfb46502248e2f37d34c66f8849379bee2a0d15f7c2480de065e228` |
| `E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV4_1.md` | Rev.4.1（含测试矩阵与审批材料） | `57c0c1f4402e403772e7bb15c23b38bc3ac5ca741d5e94d68f302913cc9859fc` |
| `E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV4_2.md` | Rev.4.2（最新设计审核材料） | `36d577f38122420243071e0986fc021e80a3a43a147d8a345de50d4611631279` |

### `reports/`：E3-Native 审计与收尾报告

| 文件 | 说明 |
|---|---|
| `E3_NATIVE_AUDIT_REPORT.md` | E3-Native 阶段 1–3 收尾审查报告 |
| `E3_NATIVE_SUPPLEMENT_AUDIT.md` | 补充审计报告 |
| `E3_NATIVE_R6_FINAL_REPORT.md` | 收尾整改 R1–R6 最终报告 |
| `E3-Native-纯文字报告.txt` | E3-Native 纯文字版报告 |

### `evidence/`：原始证据目录（文本日志/XML/清单）

- `e3-native-r6-evidence/`：R1–R6 测试日志、JUnit XML、commit 统计、冻结差异等
- `e3-dart-stage4-preaudit-evidence/`：首次预审基线、日志、命令结果、SHA256SUMS
- `e3-dart-stage4-recheck-evidence/`：复核审计证据
- `e3-dart-stage4-rev3-evidence/`：Rev.3 审计证据
- `e3-dart-stage4-rev4-evidence/`：Rev.4 审计证据
- `e3-dart-stage4-rev4-1-evidence/`：Rev.4.1 审计证据
- `e3-dart-stage4-rev4-2-evidence/`：Rev.4.2 审计证据

各证据目录内保留原始 `SHA256SUMS.txt`；`e3-dart-stage4-rev4-2-evidence/` 校验通过。

## 当前测试状态（最近一次本地复跑）

- Kotlin：`./gradlew testX64DebugUnitTest --tests 'io.github.ccch1mneyyy.dsh_app.pet.*'`，退出码 0，`BUILD SUCCESSFUL`；JUnit XML 统计 26 个测试类 / 283 tests / 0 failures / 0 errors / 0 skipped。
- Dart：`DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets`，退出码 0，**442 passed**。
- 静态分析：`flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets`，退出码 0，0 errors / 0 warnings / **19 infos**。
- 未执行：Instrumentation / 真机测试（当前环境无 `adb` 命令、无设备）；APK 构建与全项目测试未执行。

## 已知未完成与风险

- E3-Native 阶段 1–3 为**有条件通过**：生产调用链尚未携带身份，Dart 接收端未接入；Plugin attach/detach、真实手势、Choreographer/WindowManager 生命周期未做设备级验证。
- E3-Dart 阶段 4 **未启动**：批准基线中不存在 `PetPresentationController` / `ClipTokenSequence` / `runGeneration` / `presentationRevision`；G1 未签署，U1/U2/U3 未批准。
- 不得宣称 E3 完成、E3 全链路闭环或任何 Phase 完成；Phase 0 正式素材门禁仍关闭。
- 冻结边界与实施顺序以 `docs/pets/DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`（v3-final）为准：阶段 0 文档冻结 → 阶段 1 播放器 → 阶段 2 协调器 → 阶段 3 事件转发 → 阶段 4 挂起。

## 未纳入本分支的大型文件

以下文件保留在原工作区 `/workspace`，因体积超过 GitHub 单文件限制或属于重复归档而未提交：

- `e3-native-full.bundle`（约 2.4 GB）
- `e3-native-audit.bundle`（约 304 MB）
- `e3-native-e3.patch`（约 107 KB，已被后续 R1–R6 提交取代）
- 各 evidence `.zip` 压缩包（内容已解压保存在 `evidence/` 目录）
- `e3-delivery.zip`（较早阶段的交付快照，已被 R6 最终报告取代）
