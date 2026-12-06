# 双角色表情预览（PET-PREVIEW-1）

聊天页桌宠的第一批「独立表情」体验版。它是**预览**，不是完整桌宠：两人各自
显示、各自换表情、各自回应用户，双人动作继续用仓库原有的同框图集一次性
播放；没有真实行走 / 跑步 / 转身（那需要下一批单人全身动作帧）。

## 开关

```bash
# 内部体验包（Release 优化，默认关闭）
bash build-apk.sh -- --dart-define=petDuoPreview=true
```

- `--dart-define=petDuoPreview=true` 只在显式构建时打开；普通 Release 不带。
- 即使打开，**清单加载失败也会自动回退旧 `PetLayer`**：素材缺失、JSON 错误、
  引用了不存在的图片，都不会让桌宠消失或显示半份素材。
- Android CI 的 `workflow_dispatch` 有 `pet_duo_preview` 输入，勾选即按上面的
  参数构建。

## 素材

运行时只读 `app/assets/pets/zichuan-duo/expressions/`：

```
manifest.json
a/{neutral_01,happy_01,…}.png
b/{neutral_01,happy_01,…}.png
```

清单由 `tooling/pets/expression_pipeline.py` 从两张原始联系表生成；本批已
产出 **26 张（每位 13 个候选）**，逐格标签已按实际图核对。处理规则与验收
记录见 `artwork/pets/zichuan-duo/README.md` 与 `processing-report.json`。
清单缺失或损坏时预览自动回退，不影响旧桌宠。

## 行为

| 优先级 | 来源 | 说明 |
| --- | --- | --- |
| 1 | 用户点击 | 只改被点的一位；1.8s（A）/ 2.2s（B）后按**当前**状态恢复 |
| 2 | 真实 `PetState` | thinking / working / error … 各状态在清单里映射到两人不同的表情 |
| 3 | 自主闲置 | 每人一个随机单次计时器（A 均值 110s、B 70s，±50%），不是固定循环，也不是 `Timer.periodic` |

- 状态一变，闲置计时与临时表情全部作废；旧计时器的回调带 token 校验，不能
  覆盖新表情（`test/pets/expression_engine_test.dart`）。
- `sleeping` 直接展示双人睡姿（`pack.json` 的 `sleep`），点击不叠加表情；
  `waking` 回到两张独立表情。
- 双人场景（`pair-chat` / `pair-hug` / `pair-kiss` / `stretch`）一次性播放，
  期间隐藏两张独立图，结束恢复；同一场景不连续播放，亲密场景受「允许亲密
  动作」开关约束。
- 长按沿用 `showPetMenu`（换宠物 / 藏起来 / 宠物设置），没有复制菜单逻辑。

## 性能

- 表情是静态图，没有常驻 Ticker；只有状态变化、点击、稀疏自主行为才换图。
- 每人一个 `RepaintBoundary`，A 换表情不会重绘 B；`ValueNotifier` 按角色拆分。
- 图片经 `ResizeImage` 按实际显示高度解码，共享 Flutter `ImageCache`。
- 页面退出 / 进后台 / TickerMode 关闭：取消全部计时器，`dispose` 释放引擎。
- 舞台共享状态（`PerchRegistry.leading/occupied`、`petLayerShown`、
  `petHeadroom`）由预览接管并在退出时复位，避免鲸鱼尾 / 空状态鲸鱼重复出现。

## 测试

```bash
cd app
flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets
flutter test test/pets/expression_manifest_test.dart \
             test/pets/expression_engine_test.dart \
             test/pets/pet_expression_stage_test.dart
```

组件测试用 1×1 合成 PNG 与临时 `AssetBundle`，只验证布局、点击隔离、状态
映射、双人场景与回退；不是角色素材，也不会进入 APK。
