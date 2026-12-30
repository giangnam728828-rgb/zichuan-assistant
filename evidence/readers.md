# 20 个直接依赖逐项核验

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
