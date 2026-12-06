# 知川双子 · 第一批表情素材（PET-ASSET-1）

本目录只放**溯源素材**与处理产物，不进 APK；运行时素材只写进
`app/assets/pets/zichuan-duo/expressions/`。

## 当前状态

> **原始联系表尚未进入仓库。**
> 任务书指定的两张输入图
> `a_clean_transparent_background_character_sheet_ima.png`（1024×1536）与
> `a_clean_transparent_background_illustration_sheet.png`（1536×1024）
> 在仓库、历史与上传目录中都不存在。没有原图就裁不出真实角色素材；本仓库
> 不生成、不重绘角色，因此这里先落**可复现的管线与裁切坐标**，等原图到位
> 后一条命令产出全部素材。

## 目录

```
artwork/pets/zichuan-duo/
  source/                   原始 PNG（只读；当前为空）
  crop-map.json             26 个格子的裁切坐标；emotion 待人工核对
  previews/                 处理后的联系表与白/黑/棋盘背景检查（生成）
  processing-report.json    原图与输出的 SHA-256、每格坐标、alpha 统计（生成）
```

## 原图到位后

1. 把两张图按上面的文件名放进 `source/`（保持原尺寸，不要覆盖、不要压缩）。
2. 核对 `crop-map.json` 的 `emotion`：每格按**实际图像**填 `neutral` /
   `happy` / `curious` / `thinking` / `excited` / `worried` / …；拿不准就留
   `null`，管线会把它记为「不可用/未核对」，不会混进运行时。
3. 先检查：

   ```bash
   python3 tooling/pets/expression_pipeline.py --check
   ```

4. 处理：

   ```bash
   python3 tooling/pets/expression_pipeline.py
   ```

   产出：

   - `app/assets/pets/zichuan-duo/expressions/{a,b}/*.png`
   - `app/assets/pets/zichuan-duo/expressions/manifest.json`
   - `previews/expression_contact_sheet.png`
   - `previews/background-checks/*.png`
   - `processing-report.json`

5. 打开 `previews/background-checks/` 逐张看白/黑/棋盘底：有白边、黑边、
   彩色光晕或背景残块的那一格，回到 `crop-map.json` 标 `enabled: false`，重跑。

## 处理规则（与任务书一致）

- 从格子四边洪泛出与背景连通的区域，再做 1px 软边与半透明边缘去背景色；
  不做「某颜色全局替换为透明」。
- 人物按 alpha 包围盒统一到 560px 高，画布 640×720，水平居中、底边对齐；
  发丝、花饰、星星、手指都保留在包围盒内。
- 每格独立判定：不能干净分离的标 `fail` 并写明原因，保留原格子记录。
- 原始 PNG 与输出都记 SHA-256；输出再记宽高与 alpha 统计。

## 自检

不依赖原图，用合成图形跑完整流程：

```bash
python3 tooling/pets/expression_pipeline.py --self-test
```
