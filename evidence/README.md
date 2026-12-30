# PR #5 Stage 2 · 20 个插件消费者的直接依赖

**ZA-P0-PR5-STAGE2-FIX-001-REMOTE-LAND-001** · 编码 AI 交付，待 ChatGPT 主管独立复核  
**单提交已快进推送，指定合同 35/35 通过。** 截至 2026-12-30 20:26:45（Asia/Taipei，UTC+8），现有 Actions 共 6 次自动运行，其中 2 次没有最终结论。本报告不签收 PR #5 或 Phase 0。

## 1. 远端与提交

[PR #5](<https://github.com/giangnam728828-rgb/zichuan-assistant/pull/5>) · [本次提交](<https://github.com/giangnam728828-rgb/zichuan-assistant/commit/956733dce1615de4fc8ff1c631c00eec9b2e1953>) · [仅本次的比较](<https://github.com/giangnam728828-rgb/zichuan-assistant/compare/5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22...956733dce1615de4fc8ff1c631c00eec9b2e1953>)

| 对象 | 修改前 / 推送前 | 推送后 |
|---|---|---|
| `ai/phase0-pr5-complete-ci-gates` | `5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22` | `956733dce1615de4fc8ff1c631c00eec9b2e1953` |
| PR #5 Head | `5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22` | `956733dce1615de4fc8ff1c631c00eec9b2e1953` |
| PR #5 Base（baseRefOid） | `f567728ac489115953ed7f110d2c3c39caaea68f` | `f567728ac489115953ed7f110d2c3c39caaea68f` |
| 基线分支 `ai/phase0-pr4a-dsh-suite-security` 实际 tip | `2e7f4fe807c172395c43503135e7789500e84e48` | `2e7f4fe807c172395c43503135e7789500e84e48` |
| PR 状态 | OPEN · Draft · 未合并 | OPEN · Draft · 未合并 |

基线分支 tip 和 PR 固定比较基线不同，这是实施前已经存在的差异。没有改基线、变更 PR 状态或整理历史。GitHub 连接器 GraphQL 返回 HTTP 200；[执行前快照](<before.json>)、[推前和推后快照](<remote.json>)、[Actions 快照](<actions.json>)为字段转录，不冒充原始 HTTP 字节。Git 原始引用见 [执行前](<raw/03-refs/stdout>)、[推前](<raw/46-premote/stdout>)、[推送后即时](<raw/49-after/stdout>)、[PR 引用同步后](<raw/52-prsync/stdout>)。刚推完时合成的 `refs/pull/5/head` 暂未更新；后续 Git 和 GraphQL 均已同步到新提交。

- 唯一父提交 `5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22`；新树 `0ede87a7f7218745cacba8b00bea93b0c549138d`。2026-12-30 20:22:53（UTC+8）普通推送一次，退出 0。进程级 pre-push 检验唯一 ref、两端精确 SHA、单父、祖先关系、工作区和差异。36 个远端分支中只有目标分支变化。没有新增分支。
- [本提交只改两个文件](<raw/58-commit-files/stdout>)，+84 / −31。PR 累计 5 个文件中的 3 个 Workflow 是已有差异，[本次 Workflow 差异](<raw/60-workflows/result.json>)为 0。未改依赖/锁、Node/DSH 版本、runtime 补丁、产品/Flutter/Android、覆盖清单、其他依赖定义。未修超时隔离、market 父目录、Runtime 434、Flutter 分片或 Guest Mounts。未强推、变基、重置、修订历史、修改默认分支/保护、合并或发布；未手动调度任何 Workflow。证据和本机交接文档存放在仓库外。

## 2. 补丁与远端字节

来源：[RECOVERY-004 原始补丁](<https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/7a9030c7ab2f7c0f8a26a6898d97ab3d8d84e667/evidence/reference/fix001.full-index.diff>)。工作区、暂存区、提交差异逐字节等于候选。以下均为文件内容 SHA-256，不是 Git blob ID。远端两个文件已按新提交从公开原始地址回读，分别与本地受测文件 cmp 一致。

| 文件 | SHA-256 |
|---|---|
| [完整双文件差异 · 14,719 字节](<fix001.full-index.diff>) | `8428fb3cc86b9b7e70838fdc2220ec9e729e8a4d666e9086171355a111bbbac8` |
| [run-gates.py](<https://github.com/giangnam728828-rgb/zichuan-assistant/blob/956733dce1615de4fc8ff1c631c00eec9b2e1953/tooling/ohos/run-gates.py>) | `dd3e78db3372582cc3244e8e54f05cf755d929b063059cbf44564e35e91a1320` |
| [run-gates.test.py](<https://github.com/giangnam728828-rgb/zichuan-assistant/blob/956733dce1615de4fc8ff1c631c00eec9b2e1953/tooling/ohos/tests/run-gates.test.py>) | `5ae5a96d165f526ac99c590bfcd97efa439c0b42a6b5757d07662bd7555a27fd` |

## 3. 提交前真实验证

在手机 Ubuntu 24.04.5 LTS / Android 16 内核 aarch64 上执行，Python 3.12.15、Git 2.43.0、Node 24.22.1、G++ 13.3.0。不是 GitHub Hosted Runner。合同、差异、注册图和两文件范围检查均先于提交；最后一行是推送后的补充复核。

| 检查 | 结果 | 原始证据 |
|---|---|---|
| `python3 -I -B tooling/ohos/tests/run-gates.test.py -v` | 35/35 OK，3.685 秒，exit 0；无跳过 | [stdout](<raw/23-contract/stdout>) · [stderr](<raw/23-contract/stderr>) · [环境/命令](<raw/23-contract/result.json>) |
| `git diff --check` | exit 0，两条流均 0 字节 | [结果](<raw/24-whitespace/result.json>) |
| 独立注册图比较 | exit 0，精确新增 20 条，删除 0 条 | [原始输出](<raw/31-independent/stdout>) · [核验器](<verify.py>) |
| 文件范围及暂存复核 | 只两项；暂存差异完全一致 | [范围](<raw/32-status/stdout>) · [cmp](<raw/37-compare/result.json>) |
| 最终工作区 | 干净，含 ignored / 未跟踪 | [结果](<raw/62-clean/result.json>) |

合同中出现的 `FAIL`、`INCOMPLETE` 和 `BLOCKED_NOT_RUN` 是负例夹具输出，不能替代 unittest 总结。非消费者、producer 失败、producer 记录缺失和新增插件注册测试均为 ok。未将 460 个注册点表述为执行 460 个产品测试。

独立脚本未导入合同测试记录器：分别执行两版 `main()` 注册逻辑，保留真实 `node_tests → run` 参数传递，在执行入口记录而不运行产品命令；仅对两种指定 helper 检查 `DSH_PREFIX`。逐项比对有序 needs，用 `graphlib.TopologicalSorter` 独立验证 DAG。两版均 460 唯一标签，重复、缺失目标、自依赖、环均 0。总边数 802 → 822，直接依赖 `android-targets` 的组 114 → 134。原 34+99、其他 440 条注册和所有已有依赖顺序不变。三组动态模式及 helper 全部吻合。 [前图](<graph-before.json>) · [后图](<graph-after.json>) · [边差异](<graph-summary.json>)

## 4. 自动触发的现有 Actions

2026-12-30 20:26:45（Asia/Taipei，UTC+8），按新 SHA 查询。未结束的运行不能当成通过；现有 PR-5 Workflow 没有调用上述 Python 合同。

| Workflow | 事件 | Run ID | 状态 | 结论 |
|---|---|---:|---|---|
| PR-1 CI observability | push | [52749124053](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52749124053>) | COMPLETED | SUCCESS |
| PR-1 CI observability | pull_request | [52749131371](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52749131371>) | COMPLETED | SUCCESS |
| PR-2 test baseline | push | [52749124059](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52749124059>) | COMPLETED | SUCCESS |
| PR-2 test baseline | pull_request | [52749131311](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52749131311>) | COMPLETED | SUCCESS |
| PR-5 complete CI gates | push | [52749124117](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52749124117>) | IN_PROGRESS | 未产生 |
| PR-5 complete CI gates | pull_request | [52749131363](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52749131363>) | IN_PROGRESS | 未产生 |

## 5. 逐项核对

比较原 HEAD 与候选的实际注册序列；保留原顺序，之前均无 `android-targets`，之后均只在末尾追加一次。`DSH_PREFIX` 全部为 `<out>/targets/ohos-prefix`。行号为注册调用起始行。

| # | 消费者 | 环境 | 模式 | 行 | 原 needs（按序、全部保留） | 新增 |
|---:|---|---|---|---:|---|---|
| 1 | `plugin-package-lifecycle` | `plugin_contract_env` | strict | 1302 | prepared-inputs, ohos-test-helpers | `android-targets` ✓ |
| 2 | `plugin-registry-fallback` | `plugin_contract_env` | strict | 1304 | prepared-inputs, ohos-test-helpers | `android-targets` ✓ |
| 3 | `plugin-market-capabilities-native` | `plugin_contract_env` | plain | 1306 | prepared-inputs, ohos-test-helpers | `android-targets` ✓ |
| 4 | `plugin-profile-recovery` | `plugin_contract_env` | plain | 1308 | prepared-inputs, ohos-test-helpers | `android-targets` ✓ |
| 5 | `plugin-write-failure` | `plugin_contract_env` | plain | 1310 | prepared-inputs, ohos-test-helpers | `android-targets` ✓ |
| 6 | `plugin-generation-boundaries-plain` | `plugin_contract_env` | plain | 1359 | prepared-inputs, ohos-test-helpers | `android-targets` ✓ |
| 7 | `plugin-generation-boundaries-strict` | `plugin_contract_env` | strict | 1359 | prepared-inputs, ohos-test-helpers | `android-targets` ✓ |
| 8 | `plugin-installer-sim` | `plugin_hmr_env` | sim | 1341 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 9 | `plugin-installer-strict` | `plugin_hmr_env` | strict | 1341 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 10 | `plugin-linkless-resolution-sim` | `plugin_hmr_env` | sim | 1343 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 11 | `plugin-linkless-resolution-strict` | `plugin_hmr_env` | strict | 1343 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 12 | `plugin-linkless-worker` | `plugin_hmr_env` | strict | 1345 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 13 | `plugin-internal-workers` | `plugin_hmr_env` | strict | 1347 | prepared-inputs, ohos-test-helpers, native-loader, build-bash, build-regex | `android-targets` ✓ |
| 14 | `plugin-effect-dispose` | `plugin_hmr_env` | strict | 1350 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 15 | `plugin-hmr-update` | `plugin_hmr_env` | strict | 1352 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 16 | `plugin-generation-reinstall` | `plugin_hmr_env` | strict | 1354 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 17 | `plugin-locale-bom` | `plugin_hmr_env` | strict | 1356 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 18 | `plugin-hmr-write-failure` | `plugin_hmr_env` | plain | 1361 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 19 | `plugin-hmr-remove-failure` | `plugin_hmr_env` | plain | 1363 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |
| 20 | `plugin-hmr-restart` | `plugin_hmr_env` | plain | 1365 | prepared-inputs, ohos-test-helpers, native-loader | `android-targets` ✓ |

## 6. 原始记录说明

以下附录包含全套指定测试的两条完整输出流、退出码、独立核验和实际 diff，便于单文件转交。[命令索引](<commands.md>)列出取证、测试、提交、推送与回读；每项原始字节和起止时间位于 `raw/` 对应编号目录，环境为安全白名单而非进程全部变量。单独的复核器复现方式：在本次固定提交的干净工作树中，以复制到新目录的 `raw/26-original-runner/stdout`、`raw/27-original-tests/stdout` 两份原始文件为基准，执行 `python3 -I -B <核验器绝对路径> <新目录>`，输出文件须不存在。

非测试取证备注：04 可选匿名 REST 快照尝试时本机无 curl，子进程未启动，外层退出 1；04b Python 匿名请求 HTTP 403（公共 API 限流），退出 22。这两项不属于合同或代码检查，不当成功处理。其现场留在本机隔离根，公共 API 错误体含网络地址，未随交付复制。PR 信息来自成功的已连接 GitHub GraphQL 查询和 Git 引用，不依赖匿名 REST。只在仓库外生成交付资料，没有上推证据分支。

## 附录 A · 合同、独立检查与 Git 原始输出

### 23-contract · exit 0

```sh
python3 -I -B tooling/ohos/tests/run-gates.test.py -v
```

2026-12-30T20:18:18.410999+08:00 → 2026-12-30T20:18:22.241840+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 799 bytes

```text
RUN failed
FAIL failed
BLOCKED_NOT_RUN dependent
RUN flutter-generator-probe
PASS flutter-generator-probe
RUN flutter-consumers
INCOMPLETE flutter-consumers
RUN source-selection
FAIL source-selection
BLOCKED_NOT_RUN dart-consumer
RUN dart-bridge-inventory
INCOMPLETE dart-bridge-inventory
RUN skipped
INCOMPLETE skipped
{"status": "FAIL", "counts": {"PASS": 0, "FAIL": 0, "INCOMPLETE": 1, "BLOCKED_NOT_RUN": 0}, "summary": "/tmp/tmp9vw61vft/out/summary.json"}
RUN passed
PASS passed
{"status": "PASS_SCOPED_LINUX_MATRIX", "counts": {"PASS": 1, "FAIL": 0, "INCOMPLETE": 0, "BLOCKED_NOT_RUN": 0}, "summary": "/tmp/tmp8njyp60q/out/summary.json"}
RUN git-client-marker
INCOMPLETE git-client-marker
BLOCKED_NOT_RUN prefix-consumer
RUN android-targets
FAIL android-targets
BLOCKED_NOT_RUN prefix-consumer
```

**stderr** · 5807 bytes

```text
test_equal_and_verified_outer_procfs_pids_are_supported (__main__.ProcMappingContract.test_equal_and_verified_outer_procfs_pids_are_supported) ... ok
test_inconsistent_missing_and_unreadable_identity_is_blocked (__main__.ProcMappingContract.test_inconsistent_missing_and_unreadable_identity_is_blocked) ... ok
test_starttime_change_during_observation_is_blocked (__main__.ProcMappingContract.test_starttime_change_during_observation_is_blocked) ... ok
test_diagnostics_cli_requires_dart_before_running_native_work (__main__.RunnerContract.test_diagnostics_cli_requires_dart_before_running_native_work) ... ok
test_exit_zero_report_without_real_consumer_is_rejected (__main__.RunnerContract.test_exit_zero_report_without_real_consumer_is_rejected) ... ok
test_failed_prerequisite_blocks_child_without_executing_it (__main__.RunnerContract.test_failed_prerequisite_blocks_child_without_executing_it) ... ok
test_flutter_generated_android_files_cannot_pollute_native_identity_tree (__main__.RunnerContract.test_flutter_generated_android_files_cannot_pollute_native_identity_tree) ... ok
test_flutter_generated_failure_images_are_recorded_without_changing_inputs (__main__.RunnerContract.test_flutter_generated_failure_images_are_recorded_without_changing_inputs) ... ok
test_flutter_identity_rejects_changed_dart_or_new_test_code (__main__.RunnerContract.test_flutter_identity_rejects_changed_dart_or_new_test_code) ... ok
test_flutter_inputs_reject_untracked_symlink_files_and_directories (__main__.RunnerContract.test_flutter_inputs_reject_untracked_symlink_files_and_directories) ... ok
test_flutter_json_skipped_success_is_incomplete (__main__.RunnerContract.test_flutter_json_skipped_success_is_incomplete) ... ok
test_flutter_l10n_outputs_can_regenerate_but_other_code_and_missing_outputs_fail (__main__.RunnerContract.test_flutter_l10n_outputs_can_regenerate_but_other_code_and_missing_outputs_fail) ... ok
test_flutter_resolver_cannot_redirect_shared_package_to_an_old_tree (__main__.RunnerContract.test_flutter_resolver_cannot_redirect_shared_package_to_an_old_tree) ... ok
test_flutter_resolver_package_uri_must_select_each_private_lib (__main__.RunnerContract.test_flutter_resolver_package_uri_must_select_each_private_lib) ... ok
test_inherited_source_override_cannot_replace_private_candidate (__main__.RunnerContract.test_inherited_source_override_cannot_replace_private_candidate) ... ok
test_install_record_wire_rejects_absent_or_partial_producer (__main__.RunnerContract.test_install_record_wire_rejects_absent_or_partial_producer) ... ok
test_missing_tool_is_not_a_passing_consumer (__main__.RunnerContract.test_missing_tool_is_not_a_passing_consumer) ... ok
test_scoped_inventory_exit_zero_retains_full_inventory_incomplete (__main__.RunnerContract.test_scoped_inventory_exit_zero_retains_full_inventory_incomplete) ... ok
test_skipped_assertions_cannot_make_a_successful_group (__main__.RunnerContract.test_skipped_assertions_cannot_make_a_successful_group) ... ok
test_success_keeps_command_and_raw_output (__main__.RunnerContract.test_success_keeps_command_and_raw_output) ... ok
test_wrapper_hidden_skip_cannot_pass_on_parent_json_and_exit_zero (__main__.RunnerContract.test_wrapper_hidden_skip_cannot_pass_on_parent_json_and_exit_zero) ... ok
test_custom_ignored_names_cover_files_and_directory_links (__main__.SourceInventoryContract.test_custom_ignored_names_cover_files_and_directory_links) ... ok
test_empty_ignored_keeps_build_and_node_modules_source_and_rejects_links (__main__.SourceInventoryContract.test_empty_ignored_keeps_build_and_node_modules_source_and_rejects_links) ... ok
test_ignored_directory_link_remains_ignored_after_target_removal (__main__.SourceInventoryContract.test_ignored_directory_link_remains_ignored_after_target_removal) ... ok
test_nonignored_link_identity_and_file_bytes_and_mode_stay_protected (__main__.SourceInventoryContract.test_nonignored_link_identity_and_file_bytes_and_mode_stay_protected) ... ok
test_confirmed_non_consumers_do_not_declare_android_targets (__main__.Stage2DependencyClosureContract.test_confirmed_non_consumers_do_not_declare_android_targets)
FIX-001: injection of common() env vars is NOT consumption. Groups whose ... ok
test_dependency_graph_is_acyclic (__main__.Stage2DependencyClosureContract.test_dependency_graph_is_acyclic) ... ok
test_missing_producer_record_is_blocked_not_pass (__main__.Stage2DependencyClosureContract.test_missing_producer_record_is_blocked_not_pass) ... ok
test_needs_targets_exist_and_no_self_dependency (__main__.Stage2DependencyClosureContract.test_needs_targets_exist_and_no_self_dependency) ... ok
test_plugin_prefix_registrations_match_audited_readers (__main__.Stage2DependencyClosureContract.test_plugin_prefix_registrations_match_audited_readers) ... ok
test_producer_failure_blocks_consumer_without_executing_it (__main__.Stage2DependencyClosureContract.test_producer_failure_blocks_consumer_without_executing_it) ... ok
test_registration_covers_all_plan_labels_without_duplicates (__main__.Stage2DependencyClosureContract.test_registration_covers_all_plan_labels_without_duplicates) ... ok
test_rg_inputs_declares_android_targets_directly (__main__.Stage2DependencyClosureContract.test_rg_inputs_declares_android_targets_directly) ... ok
test_stage2_prefix_consumers_declare_android_targets_directly (__main__.Stage2DependencyClosureContract.test_stage2_prefix_consumers_declare_android_targets_directly) ... ok
test_structural_invariant_every_prefix_referencing_group_declares_producer (__main__.Stage2DependencyClosureContract.test_structural_invariant_every_prefix_referencing_group_declares_producer)
Any registration whose argv/env reaches targets/ohos-prefix directly, or ... ok

----------------------------------------------------------------------
Ran 35 tests in 3.685s

OK
```

### 24-whitespace · exit 0

```sh
git diff --check
```

2026-12-30T20:18:22.276876+08:00 → 2026-12-30T20:18:22.387681+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 0 bytes


**stderr** · 0 bytes


### 31-independent · exit 0

```sh
python3 -I -B ../verify.py ../out
```

2026-12-30T20:20:58.955025+08:00 → 2026-12-30T20:20:59.102629+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 2430 bytes

```text
before {"labels": 460, "unique": 460, "duplicates": {}, "missing": [], "self_dependencies": [], "cycles": 0, "topological_count": 460, "unique_edges": 802, "android_targets_direct": 114, "kinds": {"internal": 23, "run": 256, "node_tests": 181}}
after {"labels": 460, "unique": 460, "duplicates": {}, "missing": [], "self_dependencies": [], "cycles": 0, "topological_count": 460, "unique_edges": 822, "android_targets_direct": 134, "kinds": {"internal": 23, "run": 256, "node_tests": 181}}
plugin-package-lifecycle plugin_contract_env strict targets/ohos-prefix +android-targets OK
plugin-registry-fallback plugin_contract_env strict targets/ohos-prefix +android-targets OK
plugin-market-capabilities-native plugin_contract_env plain targets/ohos-prefix +android-targets OK
plugin-profile-recovery plugin_contract_env plain targets/ohos-prefix +android-targets OK
plugin-write-failure plugin_contract_env plain targets/ohos-prefix +android-targets OK
plugin-generation-boundaries-plain plugin_contract_env plain targets/ohos-prefix +android-targets OK
plugin-generation-boundaries-strict plugin_contract_env strict targets/ohos-prefix +android-targets OK
plugin-installer-sim plugin_hmr_env sim targets/ohos-prefix +android-targets OK
plugin-installer-strict plugin_hmr_env strict targets/ohos-prefix +android-targets OK
plugin-linkless-resolution-sim plugin_hmr_env sim targets/ohos-prefix +android-targets OK
plugin-linkless-resolution-strict plugin_hmr_env strict targets/ohos-prefix +android-targets OK
plugin-linkless-worker plugin_hmr_env strict targets/ohos-prefix +android-targets OK
plugin-internal-workers plugin_hmr_env strict targets/ohos-prefix +android-targets OK
plugin-effect-dispose plugin_hmr_env strict targets/ohos-prefix +android-targets OK
plugin-hmr-update plugin_hmr_env strict targets/ohos-prefix +android-targets OK
plugin-generation-reinstall plugin_hmr_env strict targets/ohos-prefix +android-targets OK
plugin-locale-bom plugin_hmr_env strict targets/ohos-prefix +android-targets OK
plugin-hmr-write-failure plugin_hmr_env plain targets/ohos-prefix +android-targets OK
plugin-hmr-remove-failure plugin_hmr_env plain targets/ohos-prefix +android-targets OK
plugin-hmr-restart plugin_hmr_env plain targets/ohos-prefix +android-targets OK
PASS: exact edge delta +20/-0; original ordered needs retained; all 440 other registrations unchanged; original 34+99 unchanged; all three dynamic families verified.
```

**stderr** · 0 bytes


### 32-status · exit 0

```sh
git status --porcelain=v1 --ignored -uall
```

2026-12-30T20:20:59.142421+08:00 → 2026-12-30T20:20:59.247907+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 69 bytes

```text
 M tooling/ohos/run-gates.py
 M tooling/ohos/tests/run-gates.test.py
```

**stderr** · 0 bytes


### 35-index-check · exit 0

```sh
git diff --cached --check
```

2026-12-30T20:22:08.639546+08:00 → 2026-12-30T20:22:08.709646+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 0 bytes


**stderr** · 0 bytes


### 37-compare · exit 0

```sh
cmp out/raw/06-patch/stdout out/raw/36-index/stdout
```

2026-12-30T20:22:08.836004+08:00 → 2026-12-30T20:22:08.856259+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz`

**stdout** · 0 bytes


**stderr** · 0 bytes


### 39-commit · exit 0

```sh
git -c 'user.name=Coding AI' -c user.email=coding-ai@example.invalid commit -m 'ci(phase0): declare android-targets for 20 PR5 plugin prefix readers' -m 'Preserve existing needs and check the audited helper registrations, dynamic modes and exact edge set in the Stage 2 contract.' -m 'Task: ZA-P0-PR5-STAGE2-FIX-001-REMOTE-LAND-001'
```

2026-12-30T20:22:08.957688+08:00 → 2026-12-30T20:22:09.135559+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 164 bytes

```text
[ai/phase0-pr5-complete-ci-gates 956733dc] ci(phase0): declare android-targets for 20 PR5 plugin prefix readers
 2 files changed, 84 insertions(+), 31 deletions(-)
```

**stderr** · 0 bytes


### 46-premote · exit 0

```sh
git ls-remote origin refs/heads/ai/phase0-pr5-complete-ci-gates refs/pull/5/head refs/heads/ai/phase0-pr4a-dsh-suite-security
```

2026-12-30T20:22:49.319370+08:00 → 2026-12-30T20:22:50.852750+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 228 bytes

```text
2e7f4fe807c172395c43503135e7789500e84e48	refs/heads/ai/phase0-pr4a-dsh-suite-security
5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22	refs/heads/ai/phase0-pr5-complete-ci-gates
5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22	refs/pull/5/head
```

**stderr** · 0 bytes


### 48-push · exit 0

```sh
git -c core.hooksPath=/root/za-pr5-land.ndyxcTPz/guard -c credential.helper= -c 'credential.helper=/root/.dsh/profiles/web/node_modules/.bin/dsh-connectors git-credential' -c push.followTags=false push --porcelain origin refs/heads/ai/phase0-pr5-complete-ci-gates:refs/heads/ai/phase0-pr5-complete-ci-gates
```

2026-12-30T20:22:50.988289+08:00 → 2026-12-30T20:22:53.856026+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 175 bytes

```text
To https://github.com/giangnam728828-rgb/zichuan-assistant.git
 	refs/heads/ai/phase0-pr5-complete-ci-gates:refs/heads/ai/phase0-pr5-complete-ci-gates	5b2a7e0f..956733dc
Done
```

**stderr** · 190 bytes

```text
pre-push: verified existing refs/heads/ai/phase0-pr5-complete-ci-gates; single fast-forward 5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22 -> 956733dce1615de4fc8ff1c631c00eec9b2e1953; exact patch
```

### 51-refcheck · exit 0

```sh
python3 -I -B -c 'from pathlib import Path; parse=lambda k:{ref:sha for sha,ref in (x.split() for x in Path("out/raw",k,"stdout").read_text().splitlines()) if ref.startswith("refs/heads/")}; a=parse("03-refs"); b=parse("49-after"); changed={k:(a[k],b[k]) for k in a if a[k]!=b[k]}; print(len(a),len(b),changed);assert a.keys()==b.keys() and changed=={"refs/heads/ai/phase0-pr5-complete-ci-gates":("5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22","956733dce1615de4fc8ff1c631c00eec9b2e1953")};print("PASS: no other branches changed")'
```

2026-12-30T20:23:19.698441+08:00 → 2026-12-30T20:23:19.725876+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz`

**stdout** · 175 bytes

```text
36 36 {'refs/heads/ai/phase0-pr5-complete-ci-gates': ('5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22', '956733dce1615de4fc8ff1c631c00eec9b2e1953')}
PASS: no other branches changed
```

**stderr** · 0 bytes


### 52-prsync · exit 0

```sh
git ls-remote origin refs/heads/ai/phase0-pr5-complete-ci-gates refs/pull/5/head refs/heads/ai/phase0-pr4a-dsh-suite-security
```

2026-12-30T20:23:19.760657+08:00 → 2026-12-30T20:23:20.801090+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 228 bytes

```text
2e7f4fe807c172395c43503135e7789500e84e48	refs/heads/ai/phase0-pr4a-dsh-suite-security
956733dce1615de4fc8ff1c631c00eec9b2e1953	refs/heads/ai/phase0-pr5-complete-ci-gates
956733dce1615de4fc8ff1c631c00eec9b2e1953	refs/pull/5/head
```

**stderr** · 0 bytes


### 55-remote-sha · exit 0

```sh
sha256sum out/raw/53-remote-runner/stdout out/raw/54-remote-tests/stdout
```

2026-12-30T20:23:23.410678+08:00 → 2026-12-30T20:23:23.423313+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz`

**stdout** · 195 bytes

```text
dd3e78db3372582cc3244e8e54f05cf755d929b063059cbf44564e35e91a1320  out/raw/53-remote-runner/stdout
5ae5a96d165f526ac99c590bfcd97efa439c0b42a6b5757d07662bd7555a27fd  out/raw/54-remote-tests/stdout
```

**stderr** · 0 bytes


### 58-commit-files · exit 0

```sh
git diff --name-status 'HEAD^' HEAD
```

2026-12-30T20:24:13.847717+08:00 → 2026-12-30T20:24:13.894602+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 67 bytes

```text
M	tooling/ohos/run-gates.py
M	tooling/ohos/tests/run-gates.test.py
```

**stderr** · 0 bytes


### 62-clean · exit 0

```sh
git status --porcelain=v1 -uall --ignored
```

2026-12-30T20:24:14.174638+08:00 → 2026-12-30T20:24:14.285207+08:00，工作目录 `/root/za-pr5-land.ndyxcTPz/repo`

**stdout** · 0 bytes


**stderr** · 0 bytes


## 附录 B · 两个文件完整差异

```diff
diff --git a/tooling/ohos/run-gates.py b/tooling/ohos/run-gates.py
index 0fff08b0eeed127368d063ffb4a115b2948f7d08..3d88f377daf7d6f0ac2823490b3ef326675a53b5 100644
--- a/tooling/ohos/run-gates.py
+++ b/tooling/ohos/run-gates.py
@@ -1300,15 +1300,15 @@ def main():
                 'DSH_PLUGIN_CAPABILITIES_MODULE': str(s / 'runtime/ohos/capabilities/snapshot.mjs'),
                 'DSH_PLUGIN_SIM_PRELOAD': str(s / 'runtime/ohos/sim/preload.mjs')}
     g.node_tests('plugin-package-lifecycle', [rt + 'plugin-package-lifecycle.test.mjs', rt + 'plugin-market-capabilities.test.mjs'],
-                 mode='strict', needs=('prepared-inputs', 'ohos-test-helpers'), extra=plugin_contract_env)
+                 mode='strict', needs=('prepared-inputs', 'ohos-test-helpers', 'android-targets'), extra=plugin_contract_env)
     g.node_tests('plugin-registry-fallback', [rt + 'plugin-registry-fallback.test.mjs'],
-                 mode='strict', needs=('prepared-inputs', 'ohos-test-helpers'), extra=plugin_contract_env)
+                 mode='strict', needs=('prepared-inputs', 'ohos-test-helpers', 'android-targets'), extra=plugin_contract_env)
     g.node_tests('plugin-market-capabilities-native', [rt + 'plugin-market-capabilities.test.mjs'],
-                 needs=('prepared-inputs', 'ohos-test-helpers'), extra=plugin_contract_env)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'android-targets'), extra=plugin_contract_env)
     g.node_tests('plugin-profile-recovery', [rt + 'plugin-profile-recovery.test.mjs'],
-                 needs=('prepared-inputs', 'ohos-test-helpers'), extra=plugin_contract_env)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'android-targets'), extra=plugin_contract_env)
     g.node_tests('plugin-write-failure', [rt + 'plugin-write-failure.test.mjs'],
-                 needs=('prepared-inputs', 'ohos-test-helpers'), extra=plugin_contract_env)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'android-targets'), extra=plugin_contract_env)
     for mode in ['plain', 'jitless']:
         g.node_tests('discovery-response-cleanup-' + mode, [rt + 'discovery-response-cleanup.test.mjs'],
                      mode=mode, needs=('prepared-inputs', 'android-targets'),
@@ -1339,31 +1339,31 @@ def main():
                 'NARB_DISABLE_NATIVE_CACHE': '1'}
     for mode in ['sim', 'strict']:
         g.node_tests('plugin-installer-' + mode, [rt + 'plugin-installer.test.mjs'],
-                     mode=mode, needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader'), extra=plugin_hmr_env)
+                     mode=mode, needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'android-targets'), extra=plugin_hmr_env)
         g.node_tests('plugin-linkless-resolution-' + mode, [rt + 'plugin-linkless-resolution.test.mjs'],
-                     mode=mode, needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader'), extra=plugin_hmr_env)
+                     mode=mode, needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'android-targets'), extra=plugin_hmr_env)
     g.node_tests('plugin-linkless-worker', [rt + 'plugin-linkless-worker.test.mjs'], mode='strict',
-                 imports=['runtime/ohos/plugins/preload.mjs'], needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader'), extra=plugin_hmr_env)
+                 imports=['runtime/ohos/plugins/preload.mjs'], needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'android-targets'), extra=plugin_hmr_env)
     g.node_tests('plugin-internal-workers', [rt + 'plugin-internal-workers.test.mjs'], mode='strict',
                  imports=['runtime/ohos/plugins/preload.mjs', 'runtime/ohos/process/node-worker-preload.mjs'],
-                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'build-bash', 'build-regex'), extra=plugin_hmr_env, timeout=180)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'build-bash', 'build-regex', 'android-targets'), extra=plugin_hmr_env, timeout=180)
     g.node_tests('plugin-effect-dispose', [rt + 'plugin-effect-dispose.test.mjs'], mode='strict',
-                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader'), extra=plugin_hmr_env)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'android-targets'), extra=plugin_hmr_env)
     g.node_tests('plugin-hmr-update', [rt + 'plugin-hmr-update.test.mjs'], mode='strict',
-                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader'), extra=plugin_hmr_env)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'android-targets'), extra=plugin_hmr_env)
     g.node_tests('plugin-generation-reinstall', [rt + 'plugin-generation-reinstall.test.mjs'], mode='strict',
-                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader'), extra=plugin_hmr_env)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'android-targets'), extra=plugin_hmr_env)
     g.node_tests('plugin-locale-bom', [rt + 'plugin-locale-bom.test.mjs'], mode='strict',
-                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader'), extra=plugin_hmr_env)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'android-targets'), extra=plugin_hmr_env)
     for mode in ['strict', 'plain']:
         g.node_tests('plugin-generation-boundaries-' + mode, [rt + 'plugin-generation-boundaries.test.mjs'],
-                     mode=mode, needs=('prepared-inputs', 'ohos-test-helpers'), extra=plugin_contract_env)
+                     mode=mode, needs=('prepared-inputs', 'ohos-test-helpers', 'android-targets'), extra=plugin_contract_env)
     g.node_tests('plugin-hmr-write-failure', [rt + 'plugin-hmr-write-failure.test.mjs'],
-                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader'), extra=plugin_hmr_env)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'android-targets'), extra=plugin_hmr_env)
     g.node_tests('plugin-hmr-remove-failure', [rt + 'plugin-hmr-remove-failure.test.mjs'],
-                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader'), extra=plugin_hmr_env)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'android-targets'), extra=plugin_hmr_env)
     g.node_tests('plugin-hmr-restart', [rt + 'plugin-hmr-restart.test.mjs'],
-                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader'), extra=plugin_hmr_env)
+                 needs=('prepared-inputs', 'ohos-test-helpers', 'native-loader', 'android-targets'), extra=plugin_hmr_env)
     publication = ['publication-atomic', 'publication-atomic-fuse', 'publication-ledger', 'publication-ledger-lifecycle', 'publication-capabilities']
     lifecycle = ['lifecycle-journal', 'lifecycle-budget', 'lifecycle-tool-budgets', 'lifecycle-transport', 'lifecycle-engine', 'lifecycle-explicit-resume', 'runtime-capabilities']
     for parking_mode in ['plain', 'jitless']:
diff --git a/tooling/ohos/tests/run-gates.test.py b/tooling/ohos/tests/run-gates.test.py
index 5ed870c09a7dbefbbc37754cce05d0101f7d0e69..49179410234eb23db0c9efc9797130284d7b847c 100644
--- a/tooling/ohos/tests/run-gates.test.py
+++ b/tooling/ohos/tests/run-gates.test.py
@@ -402,8 +402,14 @@ def _record_registration_plan():
                 if tests is None and kind == 'node_tests' and len(a) > 1:
                     tests = a[1]
                 label = a[0] if a else k.get('name')
+                extra = k.get('extra')
+                if getattr(extra, '__name__', None) in ('plugin_contract_env', 'plugin_hmr_env'):
+                    plugin_prefix = extra().get('DSH_PREFIX') == str(self.out / 'targets/ohos-prefix')
+                else:
+                    plugin_prefix = False
                 recorded.append({'site': sys._getframe(1).f_lineno, 'kind': kind,
-                                 'label': str(label),
+                                 'label': str(label), 'mode': k.get('mode', 'plain'),
+                                 'plugin_prefix': plugin_prefix,
                                  'needs': sorted(map(str, k.get('needs') or ())),
                                  'tests': sorted(map(str, tests or ()))})
             return method
@@ -644,6 +650,30 @@ STAGE2_NON_CONSUMER_GROUPS = [
     'workspace-shell-plain',
 ]
 STAGE2_ARTIFACT_CONSUMER_GROUPS = ['output-utf8', 'grep-description-jit', 'grep-description-strict', 'grep-description-android-old-env', 'grep-description-linux-old-env', 'grep-description-openharmony-no-marker']
+# Outside the 133 common-env groups. These read DSH_PREFIX in the test,
+# plugin-package-harness.mjs or a spawned actor, not merely via injection.
+STAGE2_EXTRA_PREFIX_READERS = [
+    'plugin-effect-dispose',
+    'plugin-generation-boundaries-plain',
+    'plugin-generation-boundaries-strict',
+    'plugin-generation-reinstall',
+    'plugin-hmr-remove-failure',
+    'plugin-hmr-restart',
+    'plugin-hmr-update',
+    'plugin-hmr-write-failure',
+    'plugin-installer-sim',
+    'plugin-installer-strict',
+    'plugin-internal-workers',
+    'plugin-linkless-resolution-sim',
+    'plugin-linkless-resolution-strict',
+    'plugin-linkless-worker',
+    'plugin-locale-bom',
+    'plugin-market-capabilities-native',
+    'plugin-package-lifecycle',
+    'plugin-profile-recovery',
+    'plugin-registry-fallback',
+    'plugin-write-failure',
+]
 
 
 class Stage2DependencyClosureContract(unittest.TestCase):
@@ -666,10 +696,28 @@ class Stage2DependencyClosureContract(unittest.TestCase):
         self.assertEqual(len(set(labels)), 460)
 
     def test_stage2_prefix_consumers_declare_android_targets_directly(self):
-        missing = [g for g in STAGE2_PREFIX_CONSUMER_GROUPS + STAGE2_ARTIFACT_CONSUMER_GROUPS
-                   if 'android-targets' not in self._needs(g)]
+        consumers = (STAGE2_PREFIX_CONSUMER_GROUPS + STAGE2_ARTIFACT_CONSUMER_GROUPS
+                     + STAGE2_EXTRA_PREFIX_READERS)
+        missing = [g for g in consumers if 'android-targets' not in self._needs(g)]
         self.assertEqual(missing, [])
 
+    def test_plugin_prefix_registrations_match_audited_readers(self):
+        # A new helper user requires semantic review, not an automatic edge.
+        observed = [r['label'] for r in self.recorded if r['plugin_prefix']]
+        self.assertCountEqual(observed, STAGE2_EXTRA_PREFIX_READERS)
+        self.assertTrue(set(observed).isdisjoint(STAGE2_PREFIX_CONSUMER_GROUPS + STAGE2_NON_CONSUMER_GROUPS))
+        for stem, modes in [('plugin-generation-boundaries', ('strict', 'plain')),
+                            ('plugin-installer', ('sim', 'strict')),
+                            ('plugin-linkless-resolution', ('sim', 'strict'))]:
+            script = 'runtime/tests/ohos/' + stem + '.test.mjs'
+            rows = [r for r in self.recorded if script in r['tests']]
+            self.assertCountEqual([(r['label'], r['mode']) for r in rows],
+                                  [(stem + '-' + mode, mode) for mode in modes])
+            for row in rows:
+                self.assertTrue(row['plugin_prefix'], row['label'])
+                self.assertIn('ohos-test-helpers', row['needs'])
+                self.assertIn('android-targets', row['needs'])
+
     def test_confirmed_non_consumers_do_not_declare_android_targets(self):
         """FIX-001: injection of common() env vars is NOT consumption. Groups whose
         test files, executed scripts, and transitively imported modules contain no
@@ -698,7 +746,16 @@ class Stage2DependencyClosureContract(unittest.TestCase):
                     literal[str(node.args[0].value)] = node
                 else:
                     positional.append(node)
-        embedded = set(STAGE2_PREFIX_CONSUMER_GROUPS) | set(STAGE2_ARTIFACT_CONSUMER_GROUPS) | {'rg-inputs'}
+        embedded = (set(STAGE2_PREFIX_CONSUMER_GROUPS) | set(STAGE2_ARTIFACT_CONSUMER_GROUPS)
+                    | set(STAGE2_EXTRA_PREFIX_READERS) | {'rg-inputs'})
+        # Resolve loop labels at their actual call site. Only audited modes may be
+        # inferred this way: a single site can select different paths per mode.
+        dynamic_sites = {node.lineno: node for node in positional}
+        registrations = dict(literal)
+        for row in self.recorded:
+            if row['site'] in dynamic_sites and row['label'] in embedded:
+                registrations[row['label']] = dynamic_sites[row['site']]
+
         def consumer_reason(node, label=None):
             segment = ast.get_source_segment(source_text, node) or ''
             env_kw = next((k for k in node.keywords if k.arg == 'env'), None)
@@ -708,26 +765,22 @@ class Stage2DependencyClosureContract(unittest.TestCase):
             if label in embedded:
                 return 'audit-confirmed Stage 2 consumer list'
             return None
-        violators, checked = [], 0
-        for label, node in literal.items():
+        violators, covered = [], set()
+        for label, node in registrations.items():
             reason = consumer_reason(node, label)
             if reason:
-                checked += 1
+                covered.add(label)
                 if 'android-targets' not in self._needs(label):
                     violators.append((label, reason))
-        # Dynamic loop sites register several labels whose env VALUES differ per mode
-        # (e.g. payload() for strict vs prefix() for marker) and whose consumption is
-        # decided by whether the test reads the variable at all; those are covered by
-        # the audit-verified KEEP / NON_CONSUMER lists above, not by a segment scan.
         self.assertEqual(violators, [])
-        scanned = {label for label, node in literal.items() if consumer_reason(node, label)}
+        scanned = covered & literal.keys()
         self.assertTrue(scanned)
+        self.assertEqual(embedded - covered, set())
         # Exact edge-set equality: the android-targets edge exists exactly for the
         # audit-verified consumers plus the groups whose ORIGINAL contract already
         # declared it (outside the 133 common-env scope). No mechanical additions.
         preexisting = set(STAGE2_ORIGINAL_EDGE_GROUPS)
-        expected_edges = (set(STAGE2_PREFIX_CONSUMER_GROUPS) | set(STAGE2_ARTIFACT_CONSUMER_GROUPS)
-                          | {'rg-inputs'} | preexisting)
+        expected_edges = embedded | preexisting
         actual_edges = {label for label in self.plan if 'android-targets' in self._needs(label)}
         self.assertEqual(actual_edges, expected_edges,
                          sorted(actual_edges ^ expected_edges))
```
