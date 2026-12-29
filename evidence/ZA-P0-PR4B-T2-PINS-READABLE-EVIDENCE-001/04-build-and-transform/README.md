# Runtime Pins｜原始字节证据补充

**任务** `ZA-P0-PR4B-POSTFIX-RECOVERY-001-T2-PINS-RAW-EVIDENCE-SUPPLEMENT-001`  
**角色** 编码 AI 采集，ChatGPT 主管独立审计。本文不是验收判定。所有目标内容来自既有文件，未生成替代目标。未重建 Runtime、安装依赖、执行产品或 Python 双基线测试。阅读时不要运行包内的产品、安装脚本、补丁或历史启动器。

## 1. 依据与独立性

仓库 `giangnam728828-rgb/zichuan-assistant`，固定 #4 Head `f567728ac489115953ed7f110d2c3c39caaea68f`。对象是基于该 Head 和原始两份差分的既有 Candidate 构建副本，不是裸 Head。历史构建 `arm64-v8a` / Android，DSH `0.2.2-rc.1`，版本 `r16-dsh0.2.2-rc.1-node24.22.1-ubuntu24.04.5-587d04b00412`。

- 原恢复依据包 SHA-256 `918bc18f8ff7f9e2bb76c0d6f0f55d1d1017b34010a11a799fae2c560108aa1c`；固定输入与源码清单在 `records/00/`、`records/03-source/`。
- 上次分层归档提交 `4110a4e436d34470c76199b49c5d60f37c4a3fdf`，ZIP SHA-256 `f437870063b9c52be63d3a54cdb0799b7f7ab60123a8dce661e990b39d294065`。`previous/` 中 CSV 和 JSON 为该 ZIP 原字节。上次归档只用来核对，不替代本次原件。不需要先取得旧 ZIP 才能核对本包的原始成员。
- `index/source-capture.json` 定位原件和采集哈希；`index/packages.json` 对照缓存包名、锁键、版本、路径、完整性与成员。`SHA256SUMS.txt` 覆盖除清单自身外的每份交付文件。新生成的是索引、扫描记录、说明和只读验证工具。`records/` 里的日志是原构建／回归的记录，不是本轮新跑的结果。

## 2. 逐条复核路径

先在 `index/targets-107.json` 按 P001–P107 定位。每条记录有绝对路径、锁键、名称和版本、SHA-512 integrity、原始 tarball 和成员、真实装配文件、转换序号、成品精确路径、出现次数、大小、偏移、索引行和各层完整 SHA-256。缺失项的成品大小和摘要是 null，不能当作空文件。

1. `npm/N001.tgz` 至 `npm/N088.tgz` 是 88 个原缓存对象直接复制，并非重新压缩。按 `runtime/locks/dsh-0.2.2-rc.1/package-lock.json` 的 integrity 计算缓存内容地址，核实 SHA-512，再从包内 `package/package.json` 核名称与版本。锁文件 SHA-256 `9809a7a64fd5d40df441a30fb4407c037802162d75e8a8e39dc0ef2569bec2ab`。`original/` 107 件为这些包内目标成员的原字节，不是逆向还原。
2. `assembled/` 107 件直接读取自历史 `build-1/source/runtime/.work/arm64-v8a/dsh-prefix`，合计 7,385,027 B。`assembly-support/` 补入三份包元数据及类型索引等辅助文件。此层不依赖最终压缩包来推断。
3. `runtime/patches/` 内是实际使用的 159 个 Android 差分、原 `series`、`pins.json`。201 个登记名中 42 个非 Android 差分未应用，故不分发其补丁体。`records/05-build-1/` 包含原 `dsh-patch-target.json`、`dsh-patches.json`、日志、开始和结束记录。锁定版本的 targetSets、选中顺序、补丁全 SHA、附属模块 SHA 与 `inputs` 规范化 SHA 一并核对。
4. `index/transitions-220.csv` 依应用顺序列出每个转换的 ID、补丁号和名称、补丁 SHA-256、块数、声明与重算的前后态、日志行和比对结果。重算从 npm 原件出发，555 个差分块仅在内存中计算，每块必须唯一命中；没有把计算出的末态写作原件。原构建 stderr 第 8–227 行仅有 12 位前缀，完整摘要从真实成员和差分独立得到。例：P044 的两步为 178、185，在旧日志中对应 185、192 行。
5. `archive/members/` 100 件为直接解码原 XZ 流读取的目标成员，合计 7,299,527 B；每条精确路径出现 1 次，逐字节比较实际装配文件。`archive/support/` 保存六件辅助材料（包括成品锁和运行时元数据等），不另算 pin 目标。与既有完整 tar 的第二个解码器及原解包目录交叉核过。

## 3. 完整路径与缺失项

原 XZ 554,325,164 B，SHA-256 `43d279dcee8a551d908fcb293c6c9b9cd57acf8b06e8f518e5e71b76d29aa7b1`；解压 tar 2,467,297,280 B，SHA-256 `fbf7a4010e8cfcdfb772090c635421092ae8c9d2cbe7258ba327ae408418e5be`。不是用旧摘要代替新扫描。扫描时间及统计在 `archive/scan.json`。

- `archive/paths.jsonl` 每个逻辑成员按原顺序一行（序号从 1 开始、偏移以 0 为基准）。实际 58,794 个不同路径：49,268 个普通文件、7,426 个目录、2,100 个符号链接。含头、数据偏移，路径、类型、权限、链接目标、大小和普通文件内容 SHA-256。目录去掉末尾斜杠，保留 tar 内相对路径，绝对路径另见总表。无重复路径。
- `archive/headers.gnu.bin` 是原 tar 的头记录顺序拼接，非完整 tar，不能用 tar 解包。含 GNU 长路径和长链接扩展的原始负载与填充、全部真实头、归档末尾连续零块；只跳过普通文件数据和相应数据填充。每个头的 `header_index_offset` 和 `header_bytes` 对应此文件。可据此独立解析目录、校验头校验和，并利用原始大小推导每个 tar 偏移，逐项对比 JSONL，避免仅依赖打印出来的七个路径。每段头也已与原先留存的完整 tar 逐字节比较。
- 在全量路径表中按精确路径查无 P037、P039、P041、P043、P044、P094、P095，7 件装配声明合计 85,500 B。`index/absent-7.json` 列完整路径、实算装配摘要、类型内容与行、类型索引引用、包导出条件、保留的 JS 实物及哈希。`EXPECTED_PRUNED` 是上一轮分层分类，不是本次签收。原严格检查 exit 1 和 `NOT_SATISFIED` 见 `records/06-artifacts/initial-discrepancy.json` 与 `identity.json`，未覆盖。

**实际环境与推导要区分：** `records/05-build-1/start.json` 的 `env` 没有 `PRUNE_DEV_METADATA` 这一键。历史启动器原文 `records/historical-launcher.py.original` 第 38、41 行把同一 env 记入 start 并传给构建。`runtime/build-runtime.sh:63` 取默认 1，515、517–521 行传 `--prune-dev-metadata`。`runtime/lib/rtbuild.py:1693` 绑定 DSH 规则，945–947、1675–1678 行说明非 `/typescript/` 声明文件归入 `dev-metadata` 并不写入 tar。`records/build-report.json` 同类合计 79,510,109 B，并非这七件的大小。没有发现带显式值的环境行或构建时七条逐项裁剪日志，此类额外原始记录为 **UNAVAILABLE**；不把推导结果写成历史输出。判断同时依据真实装配字节、声明和索引内容、包的 types/default 分离、成品 JS 保留、实际默认规则和完整扫描，非只看后缀。

## 4. 独立使用方式与边界

先从外部核对本 ZIP 的 SHA-256。用可信 Python 3.11+，先审阅 `verify-raw.py`；可仅取出此文件，并对仍未展开的 ZIP 执行下列命令，也可将第一个参数替换为完整解压目录。不要加 `-O`。

```sh
python3 -IB verify-raw.py /path/to/evidence.zip
python3 -IB verify-raw.py /path/to/evidence.zip --rootfs /path/to/rootfs-arm64-v8a.tar.xz
```

第一种只需本包，核清单、原始 npm、107 对原件、全部转换、头部和全索引、成品目标及告警。第二种可选：如另持原始 XZ，再独立完整解码，核 XZ/tar 全摘要、所有普通文件摘要、全部头和选中成员。**本包按任务要求提供成员实际字节与全量索引，并非整份 rootfs 的镜像**；仅凭选中成员和文件头无法重新计算未附载荷的全 tar/XZ 摘要，也不能脱离原件独立证明头序列未曾被替换。采集方已在保有原件的本地执行第二种方式。核验器不调用原构建程序、npm、产品或测试，不解压写入目标目录。

`records/06-artifacts/metadata/arm64-v8a/assets/runtime/manifest.review.json` 是原恢复包中已遮蔽三处静态说明的转交副本，非原 ABI manifest。采集时核对了本地原件及差别，原 SHA 见 `records/06-artifacts/artifact-manifest.json`。装配与归档目标、补丁、npm 原件没有脱敏或替换。`records/06-artifacts/warnings.json` 保留构建 23 条 ELF 16 KiB 对齐告警；`records/08-regression/t6/D1/stdout.log` 保留历史驱动已落盘的回环地址遮蔽版原流，第 22、23 行是事件 15、16 两条 HMR 告警，未再次编辑。历史 ARM64 chroot smoke 不替代真机验收。

本轮只交付证据。Python 双基线和失败签名仍阻塞；不宣布 Pins、T2、PR-4B 或其他阶段通过。
