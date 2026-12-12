# 知川助手（Zhichuan Assistant）- 素材与许可说明

## 品牌美术

本应用使用操作者自有的「知川 river mark」作为品牌标识：

- **生成方式**：`app/tool/make_river_sprites.py` 程序化生成精灵图
- **位置**：`app/assets/whale/` 目录包含生成的 river-mark 精灵图（one still frame + three loops）
- **来源**：非上游 DSH Go 的鲸鱼/桌宠素材，为独立创作

## 知川角色美术（源素材，不随 APK 发行）

- **来源**：用户提供的 `Zichuan_Dual_Companion_Visual_Assets_v1.1.zip`，用户自有素材。
- **源素材**：`app/assets/mascot/`（参考图 / 概念图 / 源 GIF / 预览）与 `artwork/pets/`
  （裁切记录、处理报告、前后对照）。均不随 APK 发行，仅作为历史制作资料与未来重新设计的参考。
- **工具链状态**：`app/tool/make_zichuan_duo_pack.py` 是历史双角色包生成器，不属于当前构建流程；其输出目录已删除，当前运行时不调用它。`tooling/pets/` 中剩余的 `expression_pipeline.py` 与 `clean_sleep_frame.py` 是针对旧素材和旧输出路径的一次性历史脚本，不是通用处理管线，也不属于 APK 构建或测试流程；如需复用，必须先按当前归档素材重新核对输入、输出和测试。旧 Q 版专用构建器与失效回归测试已从活动工具目录移除。

- **历史展示素材**：`docs/assets/pet-deepy-*.gif`、`docs/assets/pet-girl-*.gif` 与 `app/tool/whale_src/` 不属于 APK 运行资源。因本轮尚未取得覆盖整个文档站与工具链的完整引用扫描证据，暂作为历史资料保留，不宣称已清理；后续确认无引用且无许可/溯源保留要求后再删除。

- **已下线运行时包**：`app/assets/pets/zichuan-duo|zichuan-q|zichuan-q-a|zichuan-q-b`
  已随 Q 版双子桌宠回退一并删除（约 210 个文件 / 63 MB），不再打包。

## 已删除的上游受限美术

以下上游 DSH Go 的美术资源不随本 fork 发行，且已从仓库删除：

- `assets/pets/deepy-whale/` - 上游鲸鱼桌宠
- `assets/pets/whale-girl/` - 上游女孩桌宠
- `assets/star/star_whale.webp` - 上游星星鲸鱼素材
- `app/tool/pet_src/`、`app/tool/make_pet_pack.py` - 上述素材的源文件与构建管线

桌宠改为只支持用户导入的宠物包；品牌改用自有 river mark。
上游 pack 清单（纯 JSON，无美术）仅作为测试 fixture 保留在 `app/test/fixtures/pets/`，
Android overlay 测试由运行时合成的纯色图集驱动。

## 第三方许可

运行时组件、字体、图标等第三方素材的许可信息见：

- [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)

## 模型厂商图标

`app/assets/brands/` 下的厂商标识 SVG 取自 MIT 许可的 Lobe Icons（`@lobehub/icons-static-svg`），用于聊天 / 议会 / 团队 / 模型选择器里标明模型的来源。各标是其权利人的商标，仅作来源标识；详见 `THIRD_PARTY_NOTICES.md`「模型厂商品牌图标」。

## 协议声明

本应用基于 [DSH Go](https://github.com/deepseek-ai/dsh-go) 衍生，整体采用 **AGPL-3.0** 协议。

---

> 最后更新：2026-12-12
