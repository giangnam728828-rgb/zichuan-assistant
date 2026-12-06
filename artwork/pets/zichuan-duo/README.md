# 知川双子 · 第一批表情素材（PET-ASSET-1）

本目录只放**溯源素材**与处理产物，不进 APK；运行时素材在
`app/assets/pets/zichuan-duo/expressions/`。

## 当前状态

已从资料库的 `zichuan_pet_first_batch_handoff.zip` 导入两张原始联系表，
逐格核对标签后处理：**26 / 26 可用**，每位角色 13 个候选（9 种情绪）。

| 输入 | 尺寸 | SHA-256（前 12 位） |
| --- | --- | --- |
| `source/A_B_expression_sheet_01_1024x1536.png` | 1024×1536 | `6ef04eab7b81` |
| `source/A_B_expression_sheet_02_1536x1024.png` | 1536×1024 | `253588b1565c` |

原始文件按原样保存，未覆盖、未重新压缩；`handoff/` 保留了交接包里的
`expression-crop-map.json`、说明与双人图集索引。

## 目录

```
artwork/pets/zichuan-duo/
  source/                   原始 PNG（只读）
  handoff/                  资料库交接包原件
  crop-map.json             26 个格子的坐标 + 已核对情绪标签
  previews/
    expression_contact_sheet.png
    background-checks/{a,b}/<id>-{white,black,checker}.png
  processing-report.json    输入/输出 SHA-256、每格坐标、alpha 统计、方法
```

## 处理规则

- **sheet-01**（3×4，角色在格内分开）：按格子矩形裁切。
- **sheet-02**（7×2，角色肩膀互相贴近）：逐行找两人之间 alpha 最小的缝，
  沿缝切断，去掉邻座伸进来的头发/袖子；整列硬切会切到肩膀。
- 两张图都已有 alpha 通道（背景透明，边缘半透明），所以不走颜色洪泛：
  保留原 alpha，把不透明像素的颜色向外扩散 3px 覆盖边缘 RGB，避免缩放时
  深色背景被拉成黑边；只在检测到近不透明背景时才做洪泛 + 去色溢。
- 每格按 alpha 包围盒统一到 560px 高、640×720 画布、水平居中、底边留 8px；
  两人的头部比例因此一致。
- 逐格 QC：前景占比、是否贴边、边缘残留；失败保留原因，不静默丢弃。
- 情绪标签已按实际图逐格核对；`thinking` 为托腮思考，`serious` 为抱臂/
  握拳的认真，`curious` 带「?」，`shy` 带爱心，`worried` 带汗滴/眼泪。

## 重跑

```bash
python3 tooling/pets/expression_pipeline.py --check   # 尺寸对不对
python3 tooling/pets/expression_pipeline.py           # 重出 26 张 + manifest + 预览 + 报告
python3 tooling/pets/expression_pipeline.py --self-test
```

## 首版运行时映射（清单里自动生成）

每位 13 个候选，`primary` 优先用 sheet-01（画面更大），`curious/serious/shy`
只有 sheet-02。工作状态只取首选，闲置池只放不同情绪，避免两张几乎一样的
`neutral` 来回闪。完整映射见 `app/assets/pets/zichuan-duo/expressions/manifest.json`。
