# §122 Android 桌宠读屏名称｜隔离核验

**2027-01-02，UTC+8。结果：Kotlin/JVM 76/76，Dart ↔ Kotlin 114/114；Android 完整构建、AAPT、设备与 instrumentation 均未运行。**

## 边界与结论

以同级 `../before/status.txt` 第 3–6 行的四个 Android 文件为边界。`delta.diff` 仅比较本次接手后的增量，非整个 PR 的差异。

- `PetOverlay.kt:66–71` 按精确 ID `zichuan-mascot` 使用内置名；其他包只去掉首尾 Dart 空白。空名、等于导入后 ID 或内置 ID 的名字用本地化导入兜底。有效原名（含与品牌同名、名称内部空白）保留。新修复是 Kotlin `trim()` 与 Dart 对 NEL、BOM 和 U+001C–001F 的不同处理。举例：`name` 仅含 U+FEFF 原本会成为不可见的读屏名，现回退 `Imported pet` / `导入的宠物`。这是字符串内的字符，不是被导入器拒绝的文件头 BOM。
- `PetOverlay.kt:1140–1148,1172,2417–2421` 统一从 `AppStrings.context(app)` 获取本应用语言；装载为空时保留 `pet_label`。系统只切换语言时，之前 `diff and relevant == 0` 直接返回，已有窗口的名称不更新；现只刷新原视图 `contentDescription`，不新增轮询、重建窗口或修改可见性决策、存储。显式应用选择仍由 `AppStrings` 按 `flutter.app_language` 解析；回前台隐藏、离开后重新附着的原机制不变。**该接线仅静态核对**，不宣称实际读屏或切换已在 Android 运行。
- `BuiltInMascotTest.kt:124–150` 扩充双语、固定 ID 优先、用户同名与近似名、首尾空白和内部 BOM 回归用例。
- `values/i18n_strings.xml:126–128`、`values-zh/i18n_strings.xml:121–123` 上窗已经正确，不再改写。每份 291 个不重名 string、53 个 `pet_*` 键，两套 pet 键相同。仅将 `pet_mascot` 和 `pet_imported` 的中英文共四个值逐项与对应 `botsPetMascot`/`botsPetImported` ARB 和生成 Dart 比较，另断言原 `pet_label`。没有声称整套应用翻译均经人工审核。
- 对照：`pet_library.dart:40–43,264–269,328–334,416–424` 导入重写为 `user-…` 并保留 name，`PetPack.kt:413–414` 缺名回退为 id。`PetSprites.kt:223–233` 优先内置包。`OverlayPolicy.kt:193,428–432` 将 `none` 转为 null 并隐藏，因而不在实际浮窗显示名分支中添加 None。未改变选择、迁移或导入协议。

## 实测证据

|证据|结果|
|---|---|
|`environment.log`, `plan.log`, `fetch.log`, `jars.lock.json`|arm64 OpenJDK 21；未见 SDK 环境变量、常见 Android SDK 目录、Gradle 或可运行的项目 wrapper。通过已有 Flutter SDK 中的 Dart 3.14.0 可执行文件直接运行 Dart，不调用 Flutter 工程工具。官方 Maven Central HTTPS 下载 10 个临时 JAR，共 67,966,643 字节（上限 85,000,000）；首取逐件核对发布侧 `.sha1`、长度和 ZIP CRC，计算本地 SHA-256 供锁定与重跑复核。未验证独立签名。|
|`resource-before.log`, `resource-after.log:1–23`, `oracle.json`|两次真实 Dart 输出逐字节相同；最终静态检查增加应用语言上下文、入参顺序、挂接及保留视图时的 locale 更新。|
|`jvm-before.log:48–77`|接手时既有 75 个 JUnit 全通过，但跨语言样本 20/114 分歧。单个 UTF-16 码元：Dart 单独去除 U+0085、U+FEFF；旧 Kotlin 单独去除 U+001C 到 U+001F。|
|`jvm-red.log:69–115`|新测试 + 原实现：76 个 JUnit 中仅 `overlayTrimsImportedLabelsLikeDart` 失败，确实抓到不可见标签。`red` 驱动检查**预期的失败**才退出 0，并非测试全绿。|
|`jvm-after.log:50–59`|最终 114 个对照无分歧，65,536 个单 UTF-16 码元的空白集合相同。JUnit 76 个、0 失败、0 忽略、0 假设跳过：BuiltInMascotTest 10、PetPackTest 26、PetPushTest 11、OverlayMachineTest 19、PetVisualFixturesTest 10。|

`contract.py` 从工程逐字提取 Dart 的 `decodePetJson`、`_checkJsonValue`、`overlayPackProblem`、`petDisplayName` 等，以实际 XML/ARB 同值数据构造只包含 3 个 getter 的记录。使用真实内置 manifest 在内存变换 2 语言 × 3 ID × 19 个名字，并由上述 JSON/字段门检查。不运行 Flutter UI、完整 ZIP 导入、PNG 导入校验或 marketplace。`Matrix.kt` 将同一批字段交给真实 Kotlin `Json`、`PetPack.parse`、`PetPush.fromMap` 和 `overlayPetName`。单码元扫描是额外的字符行为实验，不表示所有码元都能单独作为有效 JSON 文本导入。

`jvm.py` 用 Kotlin 2.4.0 JVM target 17，JUnit 4.13.2。五个测试类完整编译、不删测试；`Json.kt`、`PetPack.kt`、`PetVisual.kt`、`OverlayPolicy.kt` 整文件。仅从依赖 Android 的 `PetOverlay.kt` 提取 `overlayPetName`，从 `PetSprites.kt` 提取 `SHEET_BYTES`、`perLogicalFor`（加容器和 import）；每轮日志打印源码片段与输入哈希。`BuiltInMascotTest` 读取实际清单和 PNG，未写图。原有 `PetPack.kt:205` 有一处 `expression is unused` 警告，修前后相同且超范围，未改。未编译整个 `PetOverlay`、`AppStrings` 或 Android 类型，不能据此判断宿主窗口、TalkBack、系统资源解析或 APK 能否工作。

## 复现

维持 `<工作根>/repo` 与 `<工作根>/align123/android` 同级结构，在本资料目录执行。Python 3.11+、JDK 21；`--dart` 是 SDK VM 的真实路径；不传时仅运行静态检查，JVM 仍可比对保存的 `oracle.json`。原机 Dart 路径在下方。工具下载只到资料目录，重跑会检查已存的 SHA-256 锁。

```sh
sha256sum -c SHA256SUMS
python3 -B contract.py --dart /root/za-r002.8JsG8uMf/continue77/flutter/bin/cache/dart-sdk/bin/dart
python3 -B fetch.py --plan
python3 -B fetch.py --fetch
python3 -B -u jvm.py before
python3 -B -u jvm.py red
python3 -B -u jvm.py after
```

`*.before.kt` 是接手快照，供前两轮对照；`after` 读取当前仓库原文件。`jvm.py` 和 `contract.py` 只在资料目录建立并回收各自临时输出。临时 JAR 已在本轮结束前核对绝对路径、清单、大小和 SHA-256 后逐一清理（`cleanup.log`），未删除共享依赖。`SHA256SUMS` 不含自身。未调用 Git、变更构建/依赖、操作设备、发布或改动其他工程文件。
