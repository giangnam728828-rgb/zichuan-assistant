# PR #5 · 聊天与桌宠复核

**ZA-P0-PR5-DIAG-003-CONTRACT-ALIGN-001**　·　2027-01-02　·　**部分通过，等待独立复核**

[完整报告](review/REPORT.md)　·　[28 份文件逐项看差异](CHANGES.md)　·　[十问契约矩阵](MATRIX.md)　·　[逐文件说明](review/FILES.md)　·　[完整 ZIP ↓](https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/refs/heads/evidence/za-p0-pr5-diag-003-contract-align-001/ZA-P0-PR5-DIAG-003-CONTRACT-ALIGN-001-REVIEW.zip)

**直接看图：** [聊天深色](#c1) / [聊天浅色](#c2) / [桌宠英文](#p1) / [中文对照](#zh)。如需同一位置切换画面，请[下载独立交互页](https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/refs/heads/evidence/za-p0-pr5-diag-003-contract-align-001/review/review.html)后用浏览器打开；不需要联网或另外下载图片。

> **状态更新**　原报告和交互页封存后，已确认产品规则：按视口分别计算，普通分离视口的最小净距为 32 dp，明暗同规则；知川桌宠是唯一内置例外，英文为 **Zichuan Mascot**，适用于设置、选择器及宠物展示入口。待定的是三张参考图能否替换、采用哪套标准输出，以及代码提交和推送顺序。本分支只供查阅，没有更新原参考图，也没有提交产品改动到 [PR #5](https://github.com/giangnam728828-rgb/zichuan-assistant/pull/5)。

## 结果速览

|核验|实测结果|
|---|---|
|[Flutter 事件统计](review/logs/results.json) / [逐条记录](review/logs/tests.csv)|101 项中 96 通过，5 项截图比较失败。终版 [7 项几何复测](review/logs/viewport-final.log)通过，不重复计数。|
|[同机对照](review/logs/compare.json)|修复后的五张图与原应用 HEAD **全部 0 像素差异**。不等于通过仓库参考图比较。|
|[Android 隔离验证](review/android/README.md)|JVM 76/76、Dart ↔ Kotlin 114/114 一致；不是整包编译或真机读屏结果。|
|[文档核验](review/logs/docs-final.log) / [补丁校核](review/logs/patch.log)|17 份说明和契约核对完成；28 份候选文件重新应用后字节一致。|

## 五组截图

每组左边是**仓库原参考**，右边是**本机修复后**。点击图片看大图。展开可查看历史 CI、上窗草稿或差异图。红色仅用于定位差异，没有使用容差。这里比较的是测试夹具，不是手机真实聊天记录。

### C1

深色聊天。消息带最佳匹配为上移 18 px，y ≥ 721 的底部不动。 对仓库参考差 **76,999 px**。

|仓库原参考|本机修复后|
|:---:|:---:|
|![C1 参考](review/after/chat/auto_approve_dark_masterImage.png)|![C1 修复后](review/after/chat/auto_approve_dark_testImage.png)|

<details>
<summary>展开：历史 CI · 应用 HEAD 与差异定位</summary>

|历史 CI · 应用 HEAD|本机修复后 vs 参考 · 差异位置|
|:---:|:---:|
|![C1 对照](review/formal-H/auto_approve_dark_testImage.png)|![C1 差异](review/pixels/final-main/diffs/auto_approve_dark/candidate_vs_reference.png)|

[同机 Base](review/base/chat/auto_approve_dark_testImage.png) · [本机原应用 HEAD](review/local-H/auto_approve_dark_testImage.png) · [测试生成的遮罩差异](review/after/chat/auto_approve_dark_maskedDiff.png)

</details>

### C2

浅色聊天。两色实测末行布局框到底部输入列顶的净距均为 32 dp；增大安全区后净距不变。 对仓库参考差 **76,092 px**。

|仓库原参考|本机修复后|
|:---:|:---:|
|![C2 参考](review/after/chat/auto_approve_light_masterImage.png)|![C2 修复后](review/after/chat/auto_approve_light_testImage.png)|

<details>
<summary>展开：历史 CI · 应用 HEAD 与差异定位</summary>

|历史 CI · 应用 HEAD|本机修复后 vs 参考 · 差异位置|
|:---:|:---:|
|![C2 对照](review/formal-H/auto_approve_light_testImage.png)|![C2 差异](review/pixels/final-main/diffs/auto_approve_light/candidate_vs_reference.png)|

[同机 Base](review/base/chat/auto_approve_light_testImage.png) · [本机原应用 HEAD](review/local-H/auto_approve_light_testImage.png) · [测试生成的遮罩差异](review/after/chat/auto_approve_light_maskedDiff.png)

</details>

### P1

英文宠物选择器。对同机 Base 仅名称区域变 1,972 px，选中的仍是另一项。 对仓库参考差 **1,979 px**。

|仓库原参考|本机修复后|
|:---:|:---:|
|![P1 参考](review/after/pets/en_pet_settings_light_masterImage.png)|![P1 修复后](review/after/pets/en_pet_settings_light_testImage.png)|

<details>
<summary>展开：历史 CI · 应用 HEAD 与差异定位</summary>

|历史 CI · 应用 HEAD|本机修复后 vs 参考 · 差异位置|
|:---:|:---:|
|![P1 对照](review/formal-H/en_pet_settings_light_testImage.png)|![P1 差异](review/pixels/final-main/diffs/en_pet_settings_light/candidate_vs_reference.png)|

[同机 Base](review/base/pets/en_pet_settings_light_testImage.png) · [本机原应用 HEAD](review/local-H/en_pet_settings_light_testImage.png) · [测试生成的遮罩差异](review/after/pets/en_pet_settings_light_maskedDiff.png)

</details>

### ZH

中文深色。上窗来源栏多出的 5,184 px 差异已消除；残余 20 px 在本机 Base 已存在。 对仓库参考差 **20 px**。

|仓库原参考|本机修复后|
|:---:|:---:|
|![ZH 参考](review/after/pets/pet_settings_dark_masterImage.png)|![ZH 修复后](review/after/pets/pet_settings_dark_testImage.png)|

<details>
<summary>展开：上窗草稿 与差异定位</summary>

|上窗草稿|本机修复后 vs 参考 · 差异位置|
|:---:|:---:|
|![ZH 对照](review/before/pets/pet_settings_dark_testImage.png)|![ZH 差异](review/pixels/final-main/diffs/pet_settings_dark/candidate_vs_reference.png)|

[同机 Base](review/base/pets/pet_settings_dark_testImage.png) · [本机原应用 HEAD](review/local-H/pet_settings_dark_testImage.png) · [测试生成的遮罩差异](review/after/pets/pet_settings_dark_maskedDiff.png)

</details>

### ZH-light

中文浅色。残余 7 px 在本机 Base 已存在；建议保留中文两张参考图。 对仓库参考差 **7 px**。

|仓库原参考|本机修复后|
|:---:|:---:|
|![ZH-light 参考](review/after/pets/pet_settings_light_masterImage.png)|![ZH-light 修复后](review/after/pets/pet_settings_light_testImage.png)|

<details>
<summary>展开：上窗草稿 与差异定位</summary>

|上窗草稿|本机修复后 vs 参考 · 差异位置|
|:---:|:---:|
|![ZH-light 对照](review/before/pets/pet_settings_light_testImage.png)|![ZH-light 差异](review/pixels/final-main/diffs/pet_settings_light/candidate_vs_reference.png)|

[同机 Base](review/base/pets/pet_settings_light_testImage.png) · [本机原应用 HEAD](review/local-H/pet_settings_light_testImage.png) · [测试生成的遮罩差异](review/after/pets/pet_settings_light_maskedDiff.png)

</details>

## 取证与下载

- [五图分区报告](review/pixels/final-main/five-image-report.md) · [历史 CI 来源](review/logs/formal-H.json) · [旧 Run 53133190166](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/53133190166/attempts/1)。旧 CI 不是本次新运行。
- [报告原件](review/REPORT.md) · [原始补丁](review/changes.patch) · [全部 141 件材料](review/) · [140 项摘要清单](review/SHA256SUMS)（不含清单自身）。
- [ZIP 文件页](ZA-P0-PR5-DIAG-003-CONTRACT-ALIGN-001-REVIEW.zip) · [ZIP 校验文件](ZA-P0-PR5-DIAG-003-CONTRACT-ALIGN-001-REVIEW.zip.sha256) · [独立交互页文件](review/review.html)。GitHub 不直接运行 HTML，交互页请保存后打开。原报告、补丁、截图和压缩包保持原样。
- ZIP 大小：15,582,707 字节。SHA-256：`73525ed47c8414f3f9b78e97883d2faf94233b7cd322f20dd30c587afd8b13d8`。
