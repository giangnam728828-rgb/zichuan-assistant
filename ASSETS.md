# 知川助手（Zhichuan Assistant）- 素材与许可说明

## 品牌美术

本应用使用操作者自有的「知川 river mark」作为品牌标识：

- **生成方式**：`app/tool/make_river_sprites.py` 程序化生成精灵图
- **位置**：`app/assets/whale/` 目录包含生成的 river-mark 精灵图（one still frame + three loops）
- **来源**：非上游 DSH Go 的鲸鱼/桌宠素材，为独立创作

## 知川桌宠（随 APK 内置）

- **唯一内置宠物**：中文「知川桌宠」；英文「Zichuan Mascot」。[打包声明](app/pubspec.yaml)只列出 `assets/pets/zichuan-mascot/` 这一宠物包。
- **署名**：[运行时清单](app/assets/pets/zichuan-mascot/pack.json)的 `author`、`license`、`source` 均为 `null`。不得补写「来自 DSH-TUI」，也不能从内置状态推断再发行许可。
- **用户导入**：包名与内置名称分别处理；署名和许可只用包内实际提供的元数据。显示规则见[宠物规格 §2.1、§9](docs/design/pets.md)。

## 知川角色美术（源素材，不随 APK 发行）

- **来源**：用户提供的 `Zichuan_Dual_Companion_Visual_Assets_v1.1.zip`，用户自有素材。
- **源素材**：`app/assets/mascot/`（参考图 / 概念图 / 源 GIF / 预览）与 `artwork/pets/`
  （裁切记录、处理报告、前后对照）。均不随 APK 发行，仅作为历史制作资料与未来重新设计的参考。
- **工具链状态**：`app/tool/make_zichuan_duo_pack.py` 是历史双角色包生成器，不属于当前构建流程；其输出目录已删除，当前运行时不调用它。`tooling/pets/expression_pipeline.py` 保留为基于用户归档源图的离线重建工具，输出目标 `app/assets/pets/zichuan-duo/expressions/` 已下线，不能作为 APK 构建步骤；如需复用，必须先重新评估包格式、目标目录和许可。已删除硬编码到不存在图集 `app/assets/pets/zichuan-duo/src-04.png` 的一次性修图脚本 `clean_sleep_frame.py`。旧 Q 版专用构建器与失效回归测试已从活动工具目录移除。

- **已移除的旧展示素材**：旧版文档演示 GIF（`docs/assets/pet-deepy-*.gif`、`docs/assets/pet-girl-*.gif`，共 32 个）和无调用方的旧鲸鱼源图（`app/tool/whale_src/`，4 个）已在 2026-12-12 清理。对当前 337 份文档 Markdown、用户指南、设计/维护/插件/测试文档及 `app/tool/` 生成脚本完成了对应文件名的引用扫描，没有发现实际引用；这些文件不是当前 APK 资源，也不是知川 river mark 的生成输入。知川自有双子源图仍保留在 `app/assets/mascot/` 和 `artwork/pets/`。

- **已下线运行时包**：`app/assets/pets/zichuan-duo|zichuan-q|zichuan-q-a|zichuan-q-b`
  已随 Q 版双子桌宠回退一并删除（约 210 个文件 / 63 MB），不再打包。

## 已删除的上游受限美术

以下上游 DSH Go 的美术资源不随本 fork 发行，且已从仓库删除：

- `assets/pets/deepy-whale/` - 上游鲸鱼桌宠
- `assets/pets/whale-girl/` - 上游女孩桌宠
- `assets/star/star_whale.webp` - 上游星星鲸鱼素材
- `app/tool/pet_src/`、`app/tool/make_pet_pack.py` - 上述素材的源文件与构建管线

- **历史规则（2026-12-12）**：当时[清理记录](docs/pets/cleanup-followup-2026-12-12.md)中的“仅导入”限制现有一个例外：内置知川桌宠。不恢复 Deepy、鲸娘或其他上游受限美术，也不改变品牌标识。
- 上游 pack 清单（纯 JSON，无美术）仅作为测试 fixture 保留在 `app/test/fixtures/pets/`，Android overlay 测试由运行时合成的纯色图集驱动。

## 第三方许可

运行时组件、字体、图标等第三方素材的许可信息见：

- [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)

## 伙伴小屋 Live2D 模型包（可选素材）

`app/assets/companion/` 当前保存伙伴小屋舞台 HTML / JavaScript / CSS 资源；角色模型包是单独的、受授权约束的可选素材，不属于源码仓库中的默认资源。旧版 `whale-girl` 专用适配配置已移除；通用构建器仍支持用户提供有权使用的模型与配置。根目录 `build-apk.sh` 与 GitHub Actions 均通过 `--no-companion` 构建，因此常规本地包装和 CI Release 不会把外部角色模型包带进 APK。伙伴小屋仍保留用户导入和校验角色包的能力。低层 `tooling/build-apk.sh` 支持明确提供许可素材的特殊构建，但不能把它与常规仓库 Release 混为一谈。

## 模型厂商图标

`app/assets/brands/` 下的厂商标识 SVG 取自 MIT 许可的 Lobe Icons（`@lobehub/icons-static-svg`），用于聊天 / 议会 / 团队 / 模型选择器里标明模型的来源。各标是其权利人的商标，仅作来源标识；详见 `THIRD_PARTY_NOTICES.md`「模型厂商品牌图标」。

## 协议声明

本应用基于 [DSH Go](https://github.com/deepseek-ai/dsh-go) 衍生，整体采用 **AGPL-3.0** 协议。

---

> 最后更新：2027-01-02
