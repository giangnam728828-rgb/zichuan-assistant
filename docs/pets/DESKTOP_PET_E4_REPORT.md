# E4 报告：资源导入恶意样本安全测试

**日期：** 2026-12-13
**分支：** `feat/pet-integration-prep`
**性质：** 只增加测试与样本构造器。**未修改任何生产代码。**
**依据：** `DESKTOP_PET_ENGINEERING_SCOPE.md` §E4

---

## 1. 结果总览

| 项 | 值 |
|---|---|
| 新增测试文件 | 1 个（`test/pets/pet_import_hostile_test.dart`） |
| 新增用例 | **14**（12 类样本 + 2 个守卫） |
| 通过 | **14** |
| 失败 | **0** |
| 生产代码改动 | **0 行** |
| 新增依赖 | 无 |

全量回归：`flutter test --no-pub test/pets` → **442 passed, 0 failed**（E4 前为 428）。

---

## 2. 为什么需要自建 ZIP 构造器

标准 `ZipEncoder` 无法表达下列任何一种攻击：

- 伪造 `uncompressedSize`（炸弹与解压总量）
- symlink / FIFO 的 Unix mode
- 重复成员名（Map 键唯一，写不出两个同名）
- 错误的 CRC

因此新增 `_Member` + `_rawZip()`（约 80 行），直接写 local header / central directory / EOCD，逐字段可控。**构造器只存在于测试文件内，不进入 `lib/`。**

---

## 3. 12 类样本逐项结果

| # | 攻击场景 | 构造方式 | 预期拦截点 | 实际错误码 | 结果 |
|---|---|---|---|---|---|
| T1 | 解压总量超限 | 2 个成员各声明 40 MiB，ZIP 本体 < 1 KB | `PetArchive.read` 累计检查 | `archive-expanded-size` | **通过** |
| T2 | 压缩炸弹 | 单成员声明 70 MiB，ZIP 本体 < 1 KB | inflate 之前 | `archive-expanded-size` | **通过** |
| T3 | 重复 entry 同名 | 两个 `pack.json`，内容不同 | 目录逐条读取，去重前 | `archive-duplicate` | **通过** |
| T4 | ZIP CRC 错误 | `pack.json` 的 CRC 写死为 `0xDEADBEEF` | 成员读取时 | `archive-member-crc` | **通过** |
| T5 | symlink entry | `externalAttr = 0xA1FF`（S_IFLNK） | 类型检查 | `archive-type` | **通过** |
| T6 | FIFO 特殊文件 | `externalAttr = 0x1180`（S_IFIFO） | 类型检查 | `archive-type` | **通过** |
| T7 | JSON 嵌套过深 | 65 层容器 | `_checkJsonValue` 深度门 | `json-depth` | **通过** |
| T7b | 深度边界（守卫） | 59 层 | 不应触发深度门 | 报 `pack-schema` 而非 `json-depth` | **通过** |
| T8 | 重复 JSON key | `{"id":"safe","id":"evil"}` | JSON 读取器 | `json-duplicate-key` | **通过** |
| T9 | 单张 PNG 超尺寸 | `4097 × 16` | `_validatePng` | `sheet-decoded-size` | **通过** |
| T10 | 成员读取预算 | 声明 9 MiB，预算 8 MiB | `readFile(maxBytes:)` | `archive-member-size` | **通过** |
| T10b | 预算常量关系（守卫） | — | `8 MiB < 48 MiB` | 断言通过 | **通过** |
| T11 | 存储不可用 | library root 是普通文件 | `staging.create` 抛 `FileSystemException` | `PetImportProblem.storage` | **通过** |
| T12 | staging 残留 | 手工造 `.staging-999` | `_tidy` | 目录被删、不出现在 `list()` | **通过** |

---

## 4. 失败后的状态验证

E4 不只验证"被拒绝"，还验证拒绝之后现场是否干净：

| 场景 | 验证点 | 结果 |
|---|---|---|
| T11 存储不可用 | 作为 root 的那个普通文件**仍在**，未被误删 | 通过 |
| T12 staging 残留 | `.staging-999` 被 `_discard` 删除；其内容（伪造的 `pack.json`）从未被当作宠物列出 | 通过 |
| T5/T6 类型攻击 | 拒绝发生在写入任何文件之前（`PetArchive.read` 阶段，`_install` 尚未建 staging） | 由调用顺序保证 |
| T1/T2/T3 容器攻击 | 同上，均在创建 staging 之前 | 由调用顺序保证 |

`_install` 的结构是"先完整校验，再建 staging"（`pet_library.dart:397` 之后才 `staging.create`），因此容器级拒绝不会留下半成品目录。

**T12 另有一组既有覆盖**：`test/pets/pet_library_test.dart` 的 `an interrupted install or removal, put right before the next look` 分组含 6 个用例，覆盖"两次 rename 之间被杀 → 旧宠回来"、"已完成的替换不会被回滚"、"删除后的残留备份不复活"、"trash 清理"。本处只补一个**显式 staging 残留**用例，不重复既有场景。

---

## 5. 两处必须如实说明的边界

### 5.1 `sheet-total-size` 未被直接触发

`petTotalSheetByteCap = 48 MiB` 的检查在 `validateParts` 中：

```dart
total += bytes.length;
_require(total <= petTotalSheetByteCap, 'sheet-total-size');
```

要让它真正触发，需要 7 张各约 7 MiB 的**合法 PNG**（因为前 6 张必须先通过 `_validatePng`）。构造 49 MiB 真实图像会让单测常驻内存翻倍，且运行时间以秒计。

**实际拦截路径**：单张上限 8 MiB 在 `readFile(maxBytes:)` 处递减预算，第 7 张的 `maxBytes` 会被压到 0 附近，先报 `archive-member-size`。这正是 T10 覆盖的行为。

**结论**：48 MiB 总量规则有代码、有常量守卫（T10b），但**没有一条直接命中 `sheet-total-size` 的用例**。这是已知的测试覆盖缺口，记入 R13，不假装已覆盖。

### 5.2 T10b 是常量守卫，不是行为测试

它断言 `petSheetByteCap == 8 MiB`、`petTotalSheetByteCap == 48 MiB`、且前者小于后者。目的只有一个：**如果有人为了"让测试变绿"去放宽常量，这条会先红。**

---

## 6. 修改文件清单

| 文件 | 类型 | 行数 |
|---|---|---|
| `app/test/pets/pet_import_hostile_test.dart` | 新增 | 全部 |

```
git diff --name-only  →  空
git status --short    →  仅 ?? app/test/pets/pet_import_hostile_test.dart
```

`pet_library.dart` / `pet_archive.dart` / `pet_pack_validator.dart` / `pet_json.dart` / `pet_png.dart` 的字节内容**未变**（可由 `git diff` 证明）。

---

## 7. 与 R13 的关系

| R13 子项 | 状态 |
|---|---|
| 解压总量上限 | 有用例（T1） |
| 压缩炸弹 | 有用例（T2） |
| 重复 entry | 有用例（T3） |
| ZIP CRC | 有用例（T4） |
| symlink | 有用例（T5） |
| 特殊文件 | 有用例（T6） |
| JSON 最大深度 | 有用例（T7/T7b） |
| 重复 JSON key | 有用例（T8） |
| 超大 PNG | 有用例（T9） |
| PNG 总量 | **间接覆盖**（T10 + T10b），未直接命中 `sheet-total-size` |
| 磁盘不足 | 有用例（T11） |
| 安装/替换中断 | 既有 6 例 + 本处 T12 |

**R13 状态**：从「等待自动化测试」降为「等待自动化测试（10/12 直接覆盖，1 项间接，1 项依赖既有用例）」。**仍不标为已解除**——它还需要在真实设备与真实 ZIP 样本上跑一遍。

---

## 8. 边界声明

> 本轮**未启动 Phase 0**，**未启动 Phase 1**，**未接入正式素材**，**未合并到 `ui-chuan-shui`**。
> 本报告只补齐导入路径的安全证据，不改变任何用户可见行为。
