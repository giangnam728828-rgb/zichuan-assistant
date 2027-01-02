# 逐文件变更说明

相对 `797964772d3dd0628dd99c409a7743ccefe50eb3`。M：修改已有文件，A：新增。实际文件 SHA-256 见 `files.json`。

|状态|仓库路径|变更原因|
|---|---|---|
|M|`ASSETS.md`|区分运行时唯一内置包、历史上游素材与源素材；清单缺署名并不表示已获许可。|
|M|`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt`|读屏使用应用语言和准确 ID，保留真实导入名，空白/内部 ID 使用译文；仅语言变化时刷新名称。|
|M|`app/android/app/src/main/res/values-zh/i18n_strings.xml`|中文资源增加内置名称、匿名导入名，与 Flutter 本地化值一致。|
|M|`app/android/app/src/main/res/values/i18n_strings.xml`|默认英文资源增加内置名称、匿名导入名，与 Flutter 本地化值一致。|
|M|`app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt`|补齐双语、精确 ID、同名导入、异常标识、Unicode 首尾空白和内嵌字符负例。|
|M|`app/assets/skills/dsh-go-guide/en-06-pets.md`|同步随包普通英文帮助副本，与对应指南逐字节一致。|
|M|`app/assets/skills/dsh-go-guide/harmony-en-06-pets.md`|同步随包鸿蒙英文帮助副本，与对应指南逐字节一致。|
|M|`app/assets/skills/dsh-go-guide/harmony-zh-06-pets.md`|同步随包鸿蒙中文帮助副本，与对应指南逐字节一致。|
|M|`app/assets/skills/dsh-go-guide/zh-06-pets.md`|同步随包普通中文帮助副本，与对应指南逐字节一致。|
|M|`app/lib/ui/pets/pet_menu.dart`|长按预览复用选择器的 petDisplayName，不再直接展示清单中文名。|
|M|`app/lib/ui/pets/pet_settings_page.dart`|来源栏排除 none 读取，区分内置、现代导入、旧包真实作者及无作者，不套用固定来源。|
|A|`app/test/chat/auto_approve_viewport_test.dart`|新测真实自动允许状态、两种主题、净距、安全区、宠物与回底保护、拖动首行和回底。|
|M|`app/test/chat/scroll_settle_test.dart`|补整列上沿与末行 32 dp 的直接断言，修正把留白当作遮罩的注释，原逐帧断言保留。|
|M|`app/test/pets/builtin_pet_test.dart`|等待真实内置包并测英文名、导入名与 None；不新增定时盲等。|
|M|`app/test/pets/pet_parts_test.dart`|保留原署名与原始截图测试；增加中英文菜单/读屏、来源和选择行为测试。|
|M|`app/test/pets/support.dart`|只纠正夹具说明；历史合成图不等于当前内置包，不碰构造逻辑。|
|A|`docs/design/CONTRACT-CONFLICT-MATRIX.md`|新增十问冲突矩阵，列出规则、证据、验证路径和未决范围。|
|M|`docs/design/page-design.md`|界定分离视口端点、32 dp 和动态最大值；首页说明指向适用规则。|
|M|`docs/design/pets.md`|说明唯一例外、展示入口、署名、导入与净距，区分历史角色和当下规则。|
|M|`docs/design/settings-ia.md`|明确设置首页名称、隐藏状态、异步回退和 B4 的作用范围。|
|M|`docs/guide/en/06-pets.md`|普通英文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。|
|M|`docs/guide/harmony/en/06-pets.md`|鸿蒙英文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。|
|M|`docs/guide/harmony/zh/06-pets.md`|鸿蒙中文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。|
|M|`docs/guide/zh/06-pets.md`|普通中文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。|
|M|`docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md`|只补资源审计的历史适用时点，保留原计划。|
|M|`docs/pets/DESKTOP_PET_INTEGRATION_PREP.md`|只标注集成准备时的空列表不再适用，不关闭原有阻塞。|
|M|`docs/pets/DESKTOP_PET_RISK_REGISTER.md`|只标明 R08 证据的历史范围，不改变风险状态。|
|M|`docs/pets/cleanup-followup-2026-12-12.md`|只补旧清理结论的适用范围，保留原记录与禁用素材要求。|
