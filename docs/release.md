# 构建与发布（当前仓库流程）

> 本文按 2026-12-12 的 `ui-chuan-shui` 分支和已检入的 GitHub Actions 核对。旧版 DSH Go / Cloudflare Worker 发版手册不再适用于当前仓库。

## 1. 当前自动化入口

当前仓库只检入两个 Actions workflow：

| Workflow | 触发 | 用途 |
|---|---|---|
| `.github/workflows/android.yml` | push 到 `main`、`ui-chuan-shui`；推送 `v*` 标签；手动 dispatch | 构建 ARM64 Runtime 和签名 APK，运行指定 JVM、Flutter/Pet 测试，校验签名并打 ZIP / SHA256 |
| `.github/workflows/collab-tests.yml` | `ui-chuan-shui` 上协作相关路径变化；手动 dispatch | 协作聊天相关 Flutter 专项测试 |

普通分支 push 只运行构建并上传名为 `zichuan-assistant-arm64` 的 Actions artifact，不自动创建 Release。推送 `v*` 标签才会创建 GitHub Release，并附上：

- `dist/zichuan-assistant-*.apk`
- `dist/zichuan-assistant-*.zip`
- `dist/SHA256SUMS.txt`

手动运行 `android.yml` 默认也只上传 artifact。只有明确勾选 `publish_preview` 才会创建预览 Release。不要把 artifact 上传成功与正式 Release 创建混为一谈。

## 2. 版本与指南同步

- App 版本名来自 `app/pubspec.yaml` 的 `version:`，当前为 `2.6.0+1`；`+1` 是占位构建号。
- 发版标签使用 `v<versionName>`，例如 `v2.6.0`。
- 实际 Android `versionCode` 由 `tooling/build_number.py` / 构建脚本按 UTC+8 构建时间生成，不要把 pubspec 中的 `+1` 当成最终安装版本号。
- 更新用户指南后，运行 `python3 app/tool/guide_sync.py --check`；普通版与 HarmonyOS 指南索引里的 `> dsh-go X.Y.Z` 必须与 pubspec 的版本名一致。指南正文和内置技能由 `app/tool/guide_sync.py` 管理。

## 3. 本地 ARM64 构建

运行时构建需要 x86_64 Linux 主机及 Android SDK / JDK / Flutter 工具链；手机端不作为这一步的构建主机。

在仓库根目录：

```sh
bash runtime/build-runtime.sh arm64-v8a

export KEYSTORE=/仓库外路径/zichuan-release.jks
export KEYSTORE_PASSWORD='…'
export KEYSTORE_ALIAS=zichuan
export KEY_PASSWORD='…'
bash build-apk.sh
```

根目录的 `build-apk.sh` 使用固定 release signer 并以 `--no-companion` 构建，不会把仓库外的 Live2D 角色包自动塞入 APK。若要使用其他构建变体，先检查 `tooling/build-apk.sh` 的实际参数，不要沿用旧手册里的 `/root/dsh-go-upstream` 等机器专属路径。

## 4. 签名与完整性

CI 从 GitHub Secrets 临时还原 keystore，签名材料不应提交到仓库。当前 APK 签名门槛是：

- v1（JAR signing）必须为 `true`；
- v2（APK Signature Scheme v2）必须为 `true`；
- v3 必须不存在（vivo 安装器兼容要求）；
- release 证书 SHA-256 必须保持与已安装版本一致。

当前固定证书指纹：

```text
05:D1:26:5D:87:0C:5B:72:E5:3C:8A:74:5D:BE:8F:E1:2E:DB:79:1E:A1:7F:7B:DA:F4:02:34:90:4C:4D:50:57
```

该私钥曾在 2026-11 以前进入仓库历史，应继续按已暴露密钥处理；为避免破坏现有安装用户的覆盖升级，不可直接更换证书。密钥轮换必须先另行设计迁移方案。

CI 会在 `dist/` 内对 APK 生成 ZIP，并将 APK、ZIP 的 SHA-256 写入 `SHA256SUMS.txt`。手机下载优先取 ZIP，解压后安装 APK；也可核对 SHA-256。

## 5. GitHub Release 操作

1. 确认 `app/pubspec.yaml`、两套指南索引、更新日志和签名配置一致。
2. 确认 `ui-chuan-shui` 上的 Android CI 通过，且产物是目标版本。
3. 在已验证的发布提交上创建并推送版本标签，例如：

   ```sh
   git tag v2.6.0
   git push origin v2.6.0
   ```

4. 标签触发 `android.yml`，由 workflow 构建并创建 Release。检查 Release 中 APK、ZIP、`SHA256SUMS.txt` 的文件名、大小与校验和。
5. 在装有上一版本的 Android 真机上验证覆盖安装、启动和核心功能。CI 不能替代真机验收。

Release 正文目前由 `android.yml` 中的固定说明生成，不会自动把 `docs/changelog.md` 对应版本章节拼进正文；需要版本化说明时，应在发布后核对并补齐 Release notes。

## 6. App 内更新与旧下载服务

更新代码位于 `app/lib/update/`。当前仓库地址由 `update_config.dart` 指向 `giangnam728828-rgb/zichuan-assistant`。品牌构建默认关闭自动网络更新检查；只有在构建时明确传入 `DSH_UPDATE_FEED`、`DSH_UPDATE_MIRROR`、`DSH_UPDATE_MIRRORS` 或 beta channel 参数，才会接入相应来源。

`go.dshtui.com`、`dl.dshtui.com` 是保留给显式配置构建的兼容地址；Cloudflare Worker / R2 的部署源码和发布脚本不在当前仓库文件树中。因此，本仓库的发版步骤不再执行旧版 `services/share-worker/scripts/publish-release.sh`、R2、香港桶或旧账号命令。需要维护那些外部服务时，应以对应服务的独立仓库和当前服务端证据为准。

`tooling/release_assets.py` 是一个可选的本地清单/增量包辅助工具，不是 `android.yml` 的一部分。它只把 GitHub 上的非草稿、非预发布 Release 当作历史版本；`preview-*` 预览包不会用作增量基线。它使用当前仓库的 GitHub Releases 查询历史 ARM64 APK，并以每个 Release 自带的 `SHA256SUMS` 或 `SHA256SUMS.txt` 找出实际 APK 文件名（历史 `v2.0.2` 的 tag 和资产版本名不一致）；并且 `gh` 必须已登录到当前仓库。若不需要增量包，使用 `--delta-from 0`。不要把它生成的 `SHA256SUMS` / `update.json` 与 CI 的 `SHA256SUMS.txt` artifact 混为同一套发布流程。
