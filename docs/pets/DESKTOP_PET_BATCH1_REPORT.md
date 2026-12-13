# 第 1 批工程报告：E1 / E2 / E5 / E6

**日期：** 2026-12-13
**分支：** `feat/pet-integration-prep`（基于 `ui-chuan-shui@98fe46b8`）
**依据：** `DESKTOP_PET_ENGINEERING_SCOPE.md`（E1–E6 界定书）
**性质：** 骨架施工。**不代表 Phase 0 / 1 完成，Phase 0 正式素材门禁仍关闭。**

---

## 1. 完成情况

| 项 | 内容 | 提交 | 状态 |
|---|---|---|---|
| E1 | 协议解析双端一致 + 共享 fixtures | `8236565b` | 完成 |
| E2 | 三布局几何换算（双端同构纯函数） | `a7f22039` | 完成 |
| E5 | CI 兼容门禁重做 + JVM 用例统计 | `63318bfd` | 完成 |
| E6 | Kotlin 版本取证 | 含于 `63318bfd` | 完成（只取证，未改版本） |
| E3 | clipToken 生命周期 | — | 未开始（下一批） |
| E4 | 导入安全测试 | — | 未开始（下一批） |

---

## 2. E1：协议解析双端一致

### 2.1 修掉的三处实证分歧

这些不是"可能不一致"，是**同一份 JSON 两端会算出不同结果**：

| 分歧 | 修前 | 修后 | 影响 |
|---|---|---|---|
| 画布尺寸 | Dart `640.6` / Kotlin `toInt()` → `640` | 双端 `Double` 保留 `640.6` | 缩放、锚点、hitBox 全偏 |
| 毫秒取整 | Dart `round()` / Kotlin `toInt()` | 双端 `round`，`133.5 → 134` | 帧时长累积漂移 |
| clip 名 | Dart 拒绝未知名 / Kotlin 接受 | 双端白名单拒绝 | 一端加载一端回退 |

`133.5` 是 `round` 与 `toInt` 唯一会分叉的边界值，已专门写成用例。

### 2.2 共享 fixtures

```
app/test/fixtures/pet_visual/
  minimal.json          full_three_layouts.json   missing_optional.json
  unknown_layout.json   unknown_clip.json         string_number.json
  wrong_types.json      schema_2.json             zero_size_box.json
  fractional.json
  expected/*.json       ← 10 份，唯一真相，手工按协议表推导
```

Dart 与 Kotlin 读**同一物理文件**。Kotlin 只核对其职责内的 `ok / schemaVersion / defaultLayout / startMs / roam / layouts / clips`；`stateMapping` 归 Dart（VP §9.5 分工）。

### 2.3 测试

| 侧 | 文件 | 用例 |
|---|---|---|
| Dart | `test/pets/pet_visual_fixtures_test.dart` | 16 |
| Kotlin | `PetVisualFixturesTest.kt` | 10 |

含专门用例：分数毫秒必须进位、分数画布必须保留小数、字符串数字必须拒绝、`roam: "true"` 必须为假、旧包无 `visual` 必须不受影响。

---

## 3. E2：三布局几何

### 3.1 交付物

| 文件 | 性质 |
|---|---|
| `app/lib/pets/pet_layout_geometry.dart` | 纯函数，无 widget / 无状态 / 无时钟 |
| `app/android/.../pet/LayoutGeometry.kt` | 同公式，全 `Double` |

公式（双端逐字一致）：

```
scale = targetHeightPx / spec.canvasH
left  = footX - anchorX * scale
top   = footY - baseline * scale
canvasRect = (left, top, canvasW*scale, canvasH*scale)
contentRect / hitRect = left/top + box.left/top * scale, box.w/h * scale
```

**关键决策：**
- 以 **canvas 高度**为缩放基准，不以 contentBox。否则构图高度不同的三布局会得到不同缩放。
- 窗口尺寸取 **canvas** 而非 contentBox——裁到身体会把抬臂、椅子腿切掉。
- 脚点 `(anchorX, baseline)` 是跨布局**不变量**：切换 standing → typing 时脚不动。

### 3.2 期望值来源（避免自证）

`cases.json` 的 12 组期望值（3 布局 × 4 目标高度）由一份**独立的 Python 实现**按协议公式算出，再固化。Dart 与 Kotlin 各自对它比对，而不是互相比对。

这样通过意味着"两端都符合公式"，而不是"两端碰巧一样"。

### 3.3 测试

| 侧 | 用例 | 覆盖 |
|---|---|---|
| Dart | 16 | 12 组逐字段 + 脚点不变量 + 锚点比例 + 退化画布 |
| Kotlin | 5 | 同上（12 组在内聚为 1 个遍历用例） |

---

## 4. E5：CI 治理

```diff
  workflow_dispatch:
    inputs:
+     compat_check:
+       description: '运行 2.3.0 运行时兼容基线（发布前手动勾选；tag 构建始终运行）'
+       type: boolean
+       default: false
...
- if: startsWith(github.ref, 'refs/tags/v') || github.event_name == 'workflow_dispatch'
+ if: startsWith(github.ref, 'refs/tags/v') || inputs.compat_check
```

还原了 `5d98c4cf` 造成的单向削弱：tag 仍强制，手动构建恢复为**可选**而非**完全不可用**。

**新增 JVM 用例统计**（`Runtime upgrade JVM tests` 步骤末尾）：

```
JVM tests: 205 total, 0 failed, 18 classes
```

路径为 `../build/app/test-results/testArm64DebugUnitTest/*.xml`——因为 `build.gradle.kts` 的 `newBuildDir` 把构建目录重定向到了 `<flutter>/build`。

**两处 `continue-on-error` 保留，理由已写入注释：**

| 步骤 | 理由 | 判定 |
|---|---|---|
| Flutter engine widget tests | golden 对字体与平台敏感 | 非阻塞，合理 |
| Upload APK | artifact 配额满时仍可从 Release 取 | 非阻塞，合理 |

**`pet_golden_test.dart` 仍被排除**，但注释已写明属 R26 已知缺口，Phase 1 正式素材到位后接入硬门槛。

---

## 5. E6：Kotlin 版本取证

| 证据 | 值 |
|---|---|
| `settings.gradle.kts` 声明 | `org.jetbrains.kotlin.android` **2.4.0** |
| Gradle 缓存中存在的 KGP | `1.8.22 / 2.1.0 / 2.2.0 / 2.2.20 / 2.3.0 / 2.3.20 / **2.4.10**` |
| 编译 classpath | `org.jetbrains.kotlin:kotlin-stdlib:**2.4.10**` |
| Flutter 自身诊断 | "your project's Kotlin version (**2.4.10**)" |
| 缓存中 2.4.0 | **不存在** |

**结论：真实生效版本是 2.4.10，`settings.gradle.kts` 的 2.4.0 是一句被 Flutter Gradle 插件静默覆盖的失效声明。**

按 E6 约定：**未修改任何版本号**。版本升级属独立议题，不与桌宠改造混合。

---

## 6. 冻结验证

| 检查 | 结果 |
|---|---|
| `pet_signals.dart` / `pet_mood.dart` | 未改 |
| `pet_library.dart` / `pet_archive.dart` / `pet_pack_validator.dart` | 未改 |
| `PetStage` / `PetView` / `PetSheets` / `PetSprites` / `FrameClock` | 未改 |
| `AndroidManifest.xml` | 未改 |
| `pubspec.yaml` / Gradle / `gradle.properties` | 未改 |
| 素材文件 | 未创建、未替换 |
| 新增依赖 | 无 |

E2 提交前 `git diff --name-only` 为空，证明只新增文件、零修改既有渲染代码。

---

## 7. 测试汇总

| 套件 | 命令 | 结果 |
|---|---|---|
| Dart 桌宠全量 | `flutter test --no-pub test/pets` | **428 passed, 0 failed** |
| Kotlin 桌宠全量 | `gradle :app:testX64DebugUnitTest --tests "io...pet.*"` | **205 passed, 0 failed, 18 classes** |
| Dart 静态检查 | `dart analyze lib/pets test/pets` | No issues |

基线对照：Dart 396 → 428（+32），Kotlin 190 → 205（+15），**原有用例零回归**。

---

## 8. 未完成与下一步

| 项 | 内容 | 依赖 |
|---|---|---|
| E3 | `clipToken` 进播放器 + 真实播放结束回调 | 需改 `FrameClock.kt`（`PetPlayer`）、`PetOverlay`、`pet_presentation_controller.dart` |
| E4 | 12 类恶意样本导入测试 | 只加测试，不改校验逻辑 |

两项均属下一批，**本批未开始**。

---

## 9. 与 Phase 门禁的关系（必须随报告引用）

> 本批只交付**协议一致性**与**几何函数**。
>
> - Phase 0 正式素材门禁 **仍关闭**：无静态素材包、无动态图、无授权确认、无三布局规格冻结。
> - Phase 1 **未开始**：没有任何 Renderer 读取 `layouts`/`clips`，用户可见外观与基线完全一致。
> - 本轮**没有**任何风险被标记为"已解除"。
>
> 本轮价值在于：正式素材到位时，只需替换数据（`pack.json.visual` + 正式 PNG），无需再改解析、几何或协议代码。

---

## 10. 产物清单

| 文件 | 行数 / 数量 |
|---|---|
| `app/lib/pets/pet_visual.dart` | 371 |
| `app/lib/pets/pet_layout_geometry.dart` | 111 |
| `app/android/.../PetVisual.kt` | 158 |
| `app/android/.../LayoutGeometry.kt` | 96 |
| `app/test/fixtures/pet_visual/` | 10 fixture + 10 expected |
| `app/test/fixtures/layout_geometry/cases.json` | 12 组 |
| Dart 测试 | 2 个文件 / 32 用例 |
| Kotlin 测试 | 2 个文件 / 15 用例 |
| `.github/workflows/android.yml` | +12 −3 |
