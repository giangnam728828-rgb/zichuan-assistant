# x86_64 16KB 补充验证（不能替代 ARM64 结论）

> **请务必同时阅读 [`REVIEW-NOTES.md`](REVIEW-NOTES.md)**：其中对复跑轮次 A/F 的 logcat 系统应用误计、B 的导航实际表现以及本机 Runtime 引擎 `Android stopped the engine` 未连接现象做了逐条截图/日志核验说明；原始 CSV 未做改写。

所有 x86_64 子目录测试的 APK 均为固定 SHA `2e7f4fe...` 构建的 x64 flavor 产物 `app-x64-release.apk`（ABI `x86_64`）：
- APK size: `701764367` bytes，SHA-256: `05633a8fb3dcb3530660d6dc4faf7036af844da8c5d8c20b3fac47e401ba217c`
- 来源 Actions run `52673344643`，artifact ID `18212200329`，API digest `sha256:a4015c4de24b11e248f2df45e292a4135fb7fbca7fc274fea9e4eb8ae7e8e3c3`（详见 `../build/apk-artifact-verification.json`）。
- r3 x64 APK 静态审计 20/20 `x86_64` `.so` ELF `p_align` >= `0x4000`、RELRO PASS、`zipalign -P 16` PASS、`apksigner` PASS（见 `run-52673344643/static/static-summary.json`）。

#### x86_64 子目录 `x86_64-supplement/run-52673344643/`（run [52673344643](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52673344643)）
- 实装镜像/页大小：`SELECTED_IMAGE_PACKAGE=system-images;android-36;google_apis_ps16k;x86_64 | primary: CAPTURED_PAGE_SIZE=16384 GUEST_ABI=x86_64 |  | --- smoke.py gate re-verification --- | getconf PAGE_SIZE=16384 | ro.product.cpu.abi=x86_64 | expected APK ABI=x86_64 | `
| 用例 | 名称 | 结果 | 实际摘要 |
|---|---|---|---|
| A | 冷启动 | **PASS** | install=Success; initial_pid=5289; current_pid=5289; initial_ui_nodes=13; reached_home_shell=False; fatal_matches=0 |
| B | 页面导航 | **PASS** | pid_after=5289; subpage_opened=False; returned_to_chat_tab=True; fatal_matches=0; top=topResumedActivity=ActivityRecord{181944530 u0 app.zichuan.assistant/io.github.ccch1mneyyy.dsh_app.LauncherMist t8 |
| C | 本地 Runtime | **NOT_RUN** | terminal page not confirmed opened; Terminal UI entry not confirmed opened by automation; see UI XML and screenshots (not counted as product pass). |
| D | 前后台 | **PASS** | pid_before=5289 pid_bg=5289 pid_resumed=5289 same_pid_survived=True fatal_matches=0 top=topResumedActivity=ActivityRecord{181944530 u0 app.zichuan.assistant/io.github.ccch1mneyyy.dsh_app.LauncherMist  |
| E | 进程重启 | **PASS** | pid_before=5289 after_force_stop=none after_relaunch=11591 ui_nodes=15 fatal_matches=0 top=topResumedActivity=ActivityRecord{130533955 u0 app.zichuan.assistant/io.github.ccch1mneyyy.dsh_app.LauncherMi |
| F | 持续运行 | **PASS** | duration_s=601.9 iterations=30 process_alive_every_check=True initial_pid=11591 final_pid=11591 fatal_matches=0 |

#### x86_64 子目录 `x86_64-supplement/run-52687969423/`（run [52687969423](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52687969423)）
- 实装镜像/页大小：`SELECTED_IMAGE_PACKAGE=system-images;android-36;google_apis_ps16k;x86_64 | CAPTURED_PAGE_SIZE=16384 | GUEST_ABI=x86_64 | EXPECTED_ABI=x86_64 | GATE_PASS=True | `
| 用例 | 名称 | 结果 | 实际摘要 |
|---|---|---|---|
| A | 冷启动 | **FAIL** | install_ok=True; pid=['4133']; fatal_patterns=1; 首屏可见文案: Allow 知川助手 to send you notifications? / Allow / Don’t allow |
| B | 页面导航 | **FAIL** | home_after_onboarding=False (onboarding 914.4s); settings_ok=False; chat_ok=True; pid=['4133']; fatal=0 |
| C | 本地 Runtime | **NOT_RUN** | native_runtime_process_lines=15; terminal_opened=False; commands_typed=False; fatal=0 |
| D | 前后台 | **PASS** | pid_before=['4133'] pid_after=['4133']; fatal=0 |
| E | 进程重启 | **PASS** | pid_after_force_stop=[]; pid_after_restart=['8424']; ui_nodes=27; fatal=0 |
| F | 持续运行 | **FAIL** | elapsed=614.8s (target>=600); ticks=20; dead=False; fatal_or_linker_hits=1 |

