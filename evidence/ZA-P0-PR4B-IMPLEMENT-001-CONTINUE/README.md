# ZA-P0-PR4B-IMPLEMENT-001-CONTINUE｜公开证据入口

**状态：真实集成矩阵退出 1，未验收，停止在白名单边界。** 真实 DSH Profile Loader 接受批准的绝对路径；
未触发“绝对路径被拒绝”停点。错误包名、错误版本仍可激活；重复加载、重启及部分失败后的关闭存在
5 秒超时强退，普通双轮也有进程监听器累积。未推送产品分支、未改 PR、未改工作流或 Runtime 补丁。

## 直接阅读

- [主管复核报告（主文档）](<主管复核报告.md>)
- [离线复核完整版（可展开全部日志）](<离线复核.html>)
- [完整代码差异](<PR4B-full.diff>)
- [16 项真实 Profile 测试矩阵](<10-profile/matrix.json>)
- [双轮生命周期完整追踪](<15-review/pair-trace.json>)
- [完整 overlay YAML](<03-build/dsh-web.patch.yml>) · [组合后的 web Profile](<fixture/composed-web.yml>)
- [完整 Profile fixture](<fixture/profiles/web/package.json>)
- [修改前后 SHA-256 对照](<11-checks/changes.json>)

## 单个 ZIP

[ZA-P0-PR4B-IMPLEMENT-001-CONTINUE.zip](<https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/refs/heads/evidence/za-p0-pr4b-implement-001-continue-review/evidence/ZA-P0-PR4B-IMPLEMENT-001-CONTINUE/ZA-P0-PR4B-IMPLEMENT-001-CONTINUE.zip>)

ZIP 含本目录全部可读证据（不含下面的 529 MiB Runtime 归档）。下载后：

```sh
sha256sum -c ZA-P0-PR4B-IMPLEMENT-001-CONTINUE.zip.sha256
unzip ZA-P0-PR4B-IMPLEMENT-001-CONTINUE.zip
cd ZA-P0-PR4B-IMPLEMENT-001-CONTINUE
sha256sum -c SHA256SUMS.txt
```

## 未包含的完整 Runtime 归档

`fixture/rootfs-arm64-v8a.tar.xz` 为 **554,348,716 B（约 529 MiB）**，SHA-256
`ecaf93c90ecf0c0e4c4ac8b5c6098f022147b76323c706a44668b566daf487c7`。
GitHub 普通仓库单文件上限为 100 MiB，因此没有放入本目录或 ZIP；它仍保留在手机本地，
可用上面的 SHA-256 核对。详见 [归档排除说明](<EXCLUDED-runtime-archive.json>)。

## 公开副本说明

- 本目录是本轮手机本地交付的公开副本；正文中的本机私有路径（工作根、手机目录）已替换为占位符，
  逐文件原/公开摘要见 [redactions.json](<redactions.json>)。
- 原始日志里的临时 URL 凭据值已由测试驱动替换为 `[REDACTED]`；无凭据内容。
- `LOCAL-DELIVERY-SHA256SUMS.txt` 是手机本地原始交付（606 项，含未上传的 529 MiB 归档）的原始清单，
  SHA-256 `04c8e5de7e502083df4cc1f157ee21802aa08150df26ad40ac15242c8b51262d`；因脱敏与排除大归档，
  不适用于公开副本，仅供对照。
- 本分支只新增本目录，父提交为 `f567728ac489115953ed7f110d2c3c39caaea68f`（PR #4 Head），未改任何现有分支、PR、工作流或产品代码。
- 本报告不是 ChatGPT 主管的验收结论；编码 AI 不自行宣布 PR-4B PASS。
