# 五图像素证据差异与校核记录

- **运行模式：** `final-main-tree`
- **候选来源：** 最终主树候选（仅按实际存在文件）
- **运行时间：** `offline exact comparison; no Git/network/Flutter/test operation`
- **精确性规则：** 不使用阈值；只有 `PASS_EXACT`（changed pixels = 0）才是逐像素通过。消息位移 18、底部带、英文名带只作诊断，不能覆盖 `FAIL_EXACT`。
- **主树声明：** 本记录不把隔离 metadata 运行称为主树终测；主树候选缺图时明确列为 `MISSING_SOURCE`。

## 来源与 H 证据

- 原参考：`/root/za-pr5-triage91/repo/app/test/*/goldens/*.png`。
- 原 H：`/root/za-pr5-triage91/contract-evidence-tests/images/before/*_testImage.png`，以隔离 `metadata-report.json` 的 `before` 摘要核对。
- 上轮错误来源：`/root/za-pr5-triage91/align123/before`（只读，不推断为 H）。
- 候选：`/root/za-pr5-triage91/align123/after`；当前候选标签为 **最终主树候选（仅按实际存在文件）**。

- reference SHA-256 校核：`MATCHED`。
- 原 H 与 metadata-report 校核：`MATCHED`。

> 这是主树候选模式；每一图仍按存在性和逐像素结果判定，缺图不视为通过。

## 五图汇总

| 图 | 尺寸 | 原 H | 上轮错误来源 | 候选 | 关键诊断 |
|---|---:|---|---|---|---|
| `auto_approve_dark` | `[390, 844]` | `FAIL_EXACT (76999)` | `SOURCE_UNAVAILABLE (-)` | `FAIL_EXACT (76999)` | shift=18 (18:EXACT_18_OBSERVED)；bottom=0 |
| `auto_approve_light` | `[390, 844]` | `FAIL_EXACT (76092)` | `SOURCE_UNAVAILABLE (-)` | `FAIL_EXACT (76092)` | shift=18 (18:EXACT_18_OBSERVED)；bottom=0 |
| `en_pet_settings_light` | `[780, 1688]` | `FAIL_EXACT (1979)` | `FAIL_EXACT (6912)` | `FAIL_EXACT (1979)` | 英文名=1972 / 区域外=7 |
| `pet_settings_dark` | `[780, 1688]` | `FAIL_EXACT (20)` | `FAIL_EXACT (5204)` | `FAIL_EXACT (20)` | 英文名=0 / 区域外=20 |
| `pet_settings_light` | `[780, 1688]` | `FAIL_EXACT (7)` | `FAIL_EXACT (5191)` | `FAIL_EXACT (7)` | 英文名=0 / 区域外=7 |

## 逐图详情

### `auto_approve_dark` — auto-approve mode (dark)

- 参考：`/root/za-pr5-triage91/repo/app/test/chat/goldens/auto_approve_dark.png`；尺寸 `[390, 844]`；SHA-256 `f2477b52f1fb1d793430bb58840feca969c8ac8896eb99cadeba8a29e455afbc`。
- **原 H**：`/root/za-pr5-triage91/contract-evidence-tests/images/before/auto_approve_dark_testImage.png`；文件 `READABLE`；尺寸 `[390, 844]`；SHA-256 `311f064f572b8ccddda28079054a5227b94ff43c57fedfd27bf543bc1f5f38dc`；结果 `FAIL_EXACT`；差异像素 `76999`；包围区 `[3, 9, 374, 721]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/contract-evidence-tests/images/before/auto_approve_dark_masterImage.png`。
  - 区域：message `57932`；bottom `0`；英文名 `-`；英文名区域外 `-`；消息与底部区域外 `19067`。
  - 消息边缘诊断：最佳上移 `18`；error@0 `2481974`；error@18 `49268`；原始像素@18 `57284`；`EXACT_18_OBSERVED`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/auto_approve_dark/h_vs_reference.png`。
- **上轮错误来源**：`/root/za-pr5-triage91/align123/before/chat/auto_approve_dark_testImage.png`；文件 `MISSING`；尺寸 `MISSING`；SHA-256 `MISSING`；结果 `SOURCE_UNAVAILABLE`；差异像素 `-`；包围区 `-`。
  - masterImage 精确校核：`SOURCE_UNAVAILABLE`；路径 `/root/za-pr5-triage91/align123/before/chat/auto_approve_dark_masterImage.png`。
- **候选来源**：`/root/za-pr5-triage91/align123/after/chat/auto_approve_dark_testImage.png`；文件 `READABLE`；尺寸 `[390, 844]`；SHA-256 `311f064f572b8ccddda28079054a5227b94ff43c57fedfd27bf543bc1f5f38dc`；结果 `FAIL_EXACT`；差异像素 `76999`；包围区 `[3, 9, 374, 721]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/align123/after/chat/auto_approve_dark_masterImage.png`。
  - 区域：message `57932`；bottom `0`；英文名 `-`；英文名区域外 `-`；消息与底部区域外 `19067`。
  - 消息边缘诊断：最佳上移 `18`；error@0 `2481974`；error@18 `49268`；原始像素@18 `57284`；`EXACT_18_OBSERVED`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/auto_approve_dark/candidate_vs_reference.png`。

### `auto_approve_light` — auto-approve mode (light)

- 参考：`/root/za-pr5-triage91/repo/app/test/chat/goldens/auto_approve_light.png`；尺寸 `[390, 844]`；SHA-256 `de21b65c839018d16a80eff3966b142125a8903616ebc9f7cb71be2551f43997`。
- **原 H**：`/root/za-pr5-triage91/contract-evidence-tests/images/before/auto_approve_light_testImage.png`；文件 `READABLE`；尺寸 `[390, 844]`；SHA-256 `2e730e8d162e2958873c251dff9ebe0ac5f6722be777e04e261c05251e6b2afe`；结果 `FAIL_EXACT`；差异像素 `76092`；包围区 `[3, 3, 374, 719]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/contract-evidence-tests/images/before/auto_approve_light_masterImage.png`。
  - 区域：message `58217`；bottom `0`；英文名 `-`；英文名区域外 `-`；消息与底部区域外 `17875`。
  - 消息边缘诊断：最佳上移 `18`；error@0 `2129550`；error@18 `50128`；原始像素@18 `57411`；`EXACT_18_OBSERVED`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/auto_approve_light/h_vs_reference.png`。
- **上轮错误来源**：`/root/za-pr5-triage91/align123/before/chat/auto_approve_light_testImage.png`；文件 `MISSING`；尺寸 `MISSING`；SHA-256 `MISSING`；结果 `SOURCE_UNAVAILABLE`；差异像素 `-`；包围区 `-`。
  - masterImage 精确校核：`SOURCE_UNAVAILABLE`；路径 `/root/za-pr5-triage91/align123/before/chat/auto_approve_light_masterImage.png`。
- **候选来源**：`/root/za-pr5-triage91/align123/after/chat/auto_approve_light_testImage.png`；文件 `READABLE`；尺寸 `[390, 844]`；SHA-256 `2e730e8d162e2958873c251dff9ebe0ac5f6722be777e04e261c05251e6b2afe`；结果 `FAIL_EXACT`；差异像素 `76092`；包围区 `[3, 3, 374, 719]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/align123/after/chat/auto_approve_light_masterImage.png`。
  - 区域：message `58217`；bottom `0`；英文名 `-`；英文名区域外 `-`；消息与底部区域外 `17875`。
  - 消息边缘诊断：最佳上移 `18`；error@0 `2129550`；error@18 `50128`；原始像素@18 `57411`；`EXACT_18_OBSERVED`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/auto_approve_light/candidate_vs_reference.png`。

### `en_pet_settings_light` — 宠物设置 golden (en)

- 参考：`/root/za-pr5-triage91/repo/app/test/pets/goldens/en_pet_settings_light.png`；尺寸 `[780, 1688]`；SHA-256 `45fe1496b1b27521818e0d94b915815e1cec861fbedb80601bc06c63f3f59949`。
- **原 H**：`/root/za-pr5-triage91/contract-evidence-tests/images/before/en_pet_settings_light_testImage.png`；文件 `READABLE`；尺寸 `[780, 1688]`；SHA-256 `8e83c02b1b3869b822cc3452a26f993bac10b02aee263db650abe4070ccdae8f`；结果 `FAIL_EXACT`；差异像素 `1979`；包围区 `[9, 76, 771, 1091]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/contract-evidence-tests/images/before/en_pet_settings_light_masterImage.png`。
  - 区域：message `-`；bottom `-`；英文名 `1972`；英文名区域外 `7`；消息与底部区域外 `-`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/en_pet_settings_light/h_vs_reference.png`。
- **上轮错误来源**：`/root/za-pr5-triage91/align123/before/pets/en_pet_settings_light_testImage.png`；文件 `READABLE`；尺寸 `[780, 1688]`；SHA-256 `bf91d7ad32adeca81e7d2b92372adef71e53cd6182bc2ad0250937f83d1605e9`；结果 `FAIL_EXACT`；差异像素 `6912`；包围区 `[9, 76, 771, 1091]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/align123/before/pets/en_pet_settings_light_masterImage.png`。
  - 区域：message `-`；bottom `-`；英文名 `1972`；英文名区域外 `4940`；消息与底部区域外 `-`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/en_pet_settings_light/previous_vs_reference.png`。
- **候选来源**：`/root/za-pr5-triage91/align123/after/pets/en_pet_settings_light_testImage.png`；文件 `READABLE`；尺寸 `[780, 1688]`；SHA-256 `8e83c02b1b3869b822cc3452a26f993bac10b02aee263db650abe4070ccdae8f`；结果 `FAIL_EXACT`；差异像素 `1979`；包围区 `[9, 76, 771, 1091]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/align123/after/pets/en_pet_settings_light_masterImage.png`。
  - 区域：message `-`；bottom `-`；英文名 `1972`；英文名区域外 `7`；消息与底部区域外 `-`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/en_pet_settings_light/candidate_vs_reference.png`。

### `pet_settings_dark` — 宠物设置 golden (dark)

- 参考：`/root/za-pr5-triage91/repo/app/test/pets/goldens/pet_settings_dark.png`；尺寸 `[780, 1688]`；SHA-256 `400bf7b86ea0ca22246bb143e7c77aaee061e716286f448cfd82a2366ece3c61`。
- **原 H**：`/root/za-pr5-triage91/contract-evidence-tests/images/before/pet_settings_dark_testImage.png`；文件 `READABLE`；尺寸 `[780, 1688]`；SHA-256 `52434a202b9fbfa93a4564a96977fa258338b837f2b908c8fe00ad99036adc4e`；结果 `FAIL_EXACT`；差异像素 `20`；包围区 `[64, 320, 716, 759]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/contract-evidence-tests/images/before/pet_settings_dark_masterImage.png`。
  - 区域：message `-`；bottom `-`；英文名 `0`；英文名区域外 `20`；消息与底部区域外 `-`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/pet_settings_dark/h_vs_reference.png`。
- **上轮错误来源**：`/root/za-pr5-triage91/align123/before/pets/pet_settings_dark_testImage.png`；文件 `READABLE`；尺寸 `[780, 1688]`；SHA-256 `df568444a71bd0c321dc124507fa09a038913c05b4649175cc0bbe7aa8a9a7ea`；结果 `FAIL_EXACT`；差异像素 `5204`；包围区 `[49, 320, 716, 943]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/align123/before/pets/pet_settings_dark_masterImage.png`。
  - 区域：message `-`；bottom `-`；英文名 `0`；英文名区域外 `5204`；消息与底部区域外 `-`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/pet_settings_dark/previous_vs_reference.png`。
- **候选来源**：`/root/za-pr5-triage91/align123/after/pets/pet_settings_dark_testImage.png`；文件 `READABLE`；尺寸 `[780, 1688]`；SHA-256 `52434a202b9fbfa93a4564a96977fa258338b837f2b908c8fe00ad99036adc4e`；结果 `FAIL_EXACT`；差异像素 `20`；包围区 `[64, 320, 716, 759]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/align123/after/pets/pet_settings_dark_masterImage.png`。
  - 区域：message `-`；bottom `-`；英文名 `0`；英文名区域外 `20`；消息与底部区域外 `-`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/pet_settings_dark/candidate_vs_reference.png`。

### `pet_settings_light` — 宠物设置 golden (light)

- 参考：`/root/za-pr5-triage91/repo/app/test/pets/goldens/pet_settings_light.png`；尺寸 `[780, 1688]`；SHA-256 `6f2595dfa96ad6bf7695f826b45c6aeb174f55b54b1554b427bcc75c87303fcf`。
- **原 H**：`/root/za-pr5-triage91/contract-evidence-tests/images/before/pet_settings_light_testImage.png`；文件 `READABLE`；尺寸 `[780, 1688]`；SHA-256 `cc5cd617c606c81d4c555f43b954e3cfed28e741c536033d7bdb12fb01fa9f62`；结果 `FAIL_EXACT`；差异像素 `7`；包围区 `[9, 76, 771, 1091]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/contract-evidence-tests/images/before/pet_settings_light_masterImage.png`。
  - 区域：message `-`；bottom `-`；英文名 `0`；英文名区域外 `7`；消息与底部区域外 `-`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/pet_settings_light/h_vs_reference.png`。
- **上轮错误来源**：`/root/za-pr5-triage91/align123/before/pets/pet_settings_light_testImage.png`；文件 `READABLE`；尺寸 `[780, 1688]`；SHA-256 `a1303cc15a77dceca9016625b24defeb4f893ee69fe61a6111721e0c9751b72d`；结果 `FAIL_EXACT`；差异像素 `5191`；包围区 `[9, 76, 771, 1091]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/align123/before/pets/pet_settings_light_masterImage.png`。
  - 区域：message `-`；bottom `-`；英文名 `0`；英文名区域外 `5191`；消息与底部区域外 `-`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/pet_settings_light/previous_vs_reference.png`。
- **候选来源**：`/root/za-pr5-triage91/align123/after/pets/pet_settings_light_testImage.png`；文件 `READABLE`；尺寸 `[780, 1688]`；SHA-256 `cc5cd617c606c81d4c555f43b954e3cfed28e741c536033d7bdb12fb01fa9f62`；结果 `FAIL_EXACT`；差异像素 `7`；包围区 `[9, 76, 771, 1091]`。
  - masterImage 精确校核：`MASTER_EXACT`；路径 `/root/za-pr5-triage91/align123/after/pets/pet_settings_light_masterImage.png`。
  - 区域：message `-`；bottom `-`；英文名 `0`；英文名区域外 `7`；消息与底部区域外 `-`。
  - 可读差异图（红色仅为可视化）：`/root/za-pr5-triage91/align123/pixels/final-main/diffs/pet_settings_light/candidate_vs_reference.png`。

## 证据校核明细

### 原 H 对 metadata-report

状态：`MATCHED`。
- `auto_approve_dark`：`MATCH`；字段 `{'size': True, 'pixels': True, 'box_exclusive': True, 'sha256': True}`。
- `auto_approve_light`：`MATCH`；字段 `{'size': True, 'pixels': True, 'box_exclusive': True, 'sha256': True}`。
- `en_pet_settings_light`：`MATCH`；字段 `{'size': True, 'pixels': True, 'box_exclusive': True, 'sha256': True}`。
- `pet_settings_dark`：`MATCH`；字段 `{'size': True, 'pixels': True, 'box_exclusive': True, 'sha256': True}`。
- `pet_settings_light`：`MATCH`；字段 `{'size': True, 'pixels': True, 'box_exclusive': True, 'sha256': True}`。

### 参考 SHA-256

- `auto_approve_dark`：`MATCH`。
- `auto_approve_light`：`MATCH`。
- `en_pet_settings_light`：`MATCH`。
- `pet_settings_dark`：`MATCH`。
- `pet_settings_light`：`MATCH`。

## 证据局限

- `previous` 与 `candidate` 只按文件路径和像素读取，脚本不替它们证明产生于某次 Flutter 运行。
- 缺少的 PNG 不会被补齐、猜测或当作通过；报告保留 `MISSING_SOURCE`。
- 18px、底部带和英文名带是固定坐标的观察窗口；它们不是产品契约，也不放宽全图精确比较。
- 原 H 版本身份来自现有隔离 `metadata-report.json` 和随附报告文字；本脚本不执行 Git、网络、Flutter 或测试命令。
