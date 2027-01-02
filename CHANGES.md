# 候选补丁 · 28 份文件
[返回复核首页](README.md) · [原始补丁](review/changes.patch) · [逐文件摘要](review/files.json)
以下为相对 `797964772d3dd0628dd99c409a7743ccefe50eb3` 的本地候选差异，按路径重排展示。**没有应用到 PR 分支。** 可下载原始补丁核对。
|序号|文件|原因|
|---|---|---|
|01|[ASSETS.md](#change-01)|区分运行时唯一内置包、历史上游素材与源素材；清单缺署名并不表示已获许可。|
|02|[app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt](#change-02)|读屏使用应用语言和准确 ID，保留真实导入名，空白/内部 ID 使用译文；仅语言变化时刷新名称。|
|03|[app/android/app/src/main/res/values-zh/i18n_strings.xml](#change-03)|中文资源增加内置名称、匿名导入名，与 Flutter 本地化值一致。|
|04|[app/android/app/src/main/res/values/i18n_strings.xml](#change-04)|默认英文资源增加内置名称、匿名导入名，与 Flutter 本地化值一致。|
|05|[app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt](#change-05)|补齐双语、精确 ID、同名导入、异常标识、Unicode 首尾空白和内嵌字符负例。|
|06|[app/assets/skills/dsh-go-guide/en-06-pets.md](#change-06)|同步随包普通英文帮助副本，与对应指南逐字节一致。|
|07|[app/assets/skills/dsh-go-guide/harmony-en-06-pets.md](#change-07)|同步随包鸿蒙英文帮助副本，与对应指南逐字节一致。|
|08|[app/assets/skills/dsh-go-guide/harmony-zh-06-pets.md](#change-08)|同步随包鸿蒙中文帮助副本，与对应指南逐字节一致。|
|09|[app/assets/skills/dsh-go-guide/zh-06-pets.md](#change-09)|同步随包普通中文帮助副本，与对应指南逐字节一致。|
|10|[app/lib/ui/pets/pet_menu.dart](#change-10)|长按预览复用选择器的 petDisplayName，不再直接展示清单中文名。|
|11|[app/lib/ui/pets/pet_settings_page.dart](#change-11)|来源栏排除 none 读取，区分内置、现代导入、旧包真实作者及无作者，不套用固定来源。|
|12|[app/test/chat/auto_approve_viewport_test.dart](#change-12)|新测真实自动允许状态、两种主题、净距、安全区、宠物与回底保护、拖动首行和回底。|
|13|[app/test/chat/scroll_settle_test.dart](#change-13)|补整列上沿与末行 32 dp 的直接断言，修正把留白当作遮罩的注释，原逐帧断言保留。|
|14|[app/test/pets/builtin_pet_test.dart](#change-14)|等待真实内置包并测英文名、导入名与 None；不新增定时盲等。|
|15|[app/test/pets/pet_parts_test.dart](#change-15)|保留原署名与原始截图测试；增加中英文菜单/读屏、来源和选择行为测试。|
|16|[app/test/pets/support.dart](#change-16)|只纠正夹具说明；历史合成图不等于当前内置包，不碰构造逻辑。|
|17|[docs/design/CONTRACT-CONFLICT-MATRIX.md](#change-17)|新增十问冲突矩阵，列出规则、证据、验证路径和未决范围。|
|18|[docs/design/page-design.md](#change-18)|界定分离视口端点、32 dp 和动态最大值；首页说明指向适用规则。|
|19|[docs/design/pets.md](#change-19)|说明唯一例外、展示入口、署名、导入与净距，区分历史角色和当下规则。|
|20|[docs/design/settings-ia.md](#change-20)|明确设置首页名称、隐藏状态、异步回退和 B4 的作用范围。|
|21|[docs/guide/en/06-pets.md](#change-21)|普通英文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。|
|22|[docs/guide/harmony/en/06-pets.md](#change-22)|鸿蒙英文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。|
|23|[docs/guide/harmony/zh/06-pets.md](#change-23)|鸿蒙中文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。|
|24|[docs/guide/zh/06-pets.md](#change-24)|普通中文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。|
|25|[docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md](#change-25)|只补资源审计的历史适用时点，保留原计划。|
|26|[docs/pets/DESKTOP_PET_INTEGRATION_PREP.md](#change-26)|只标注集成准备时的空列表不再适用，不关闭原有阻塞。|
|27|[docs/pets/DESKTOP_PET_RISK_REGISTER.md](#change-27)|只标明 R08 证据的历史范围，不改变风险状态。|
|28|[docs/pets/cleanup-followup-2026-12-12.md](#change-28)|只补旧清理结论的适用范围，保留原记录与禁用素材要求。|

## change-01

**M** · `ASSETS.md`  
区分运行时唯一内置包、历史上游素材与源素材；清单缺署名并不表示已获许可。

```diff
diff --git a/ASSETS.md b/ASSETS.md
index fee55916ceca5a2dc6cb1c47c04f709cdab85e6a..75a34604f51b4007e34e37cfab74b76fe7fd0944 100644
--- a/ASSETS.md
+++ b/ASSETS.md
@@ -8,6 +8,12 @@
 - **位置**：`app/assets/whale/` 目录包含生成的 river-mark 精灵图（one still frame + three loops）
 - **来源**：非上游 DSH Go 的鲸鱼/桌宠素材，为独立创作
 
+## 知川桌宠（随 APK 内置）
+
+- **唯一内置宠物**：中文「知川桌宠」；英文「Zichuan Mascot」。[打包声明](app/pubspec.yaml)只列出 `assets/pets/zichuan-mascot/` 这一宠物包。
+- **署名**：[运行时清单](app/assets/pets/zichuan-mascot/pack.json)的 `author`、`license`、`source` 均为 `null`。不得补写「来自 DSH-TUI」，也不能从内置状态推断再发行许可。
+- **用户导入**：包名与内置名称分别处理；署名和许可只用包内实际提供的元数据。显示规则见[宠物规格 §2.1、§9](docs/design/pets.md)。
+
 ## 知川角色美术（源素材，不随 APK 发行）
 
 - **来源**：用户提供的 `Zichuan_Dual_Companion_Visual_Assets_v1.1.zip`，用户自有素材。
@@ -29,9 +35,8 @@
 - `assets/star/star_whale.webp` - 上游星星鲸鱼素材
 - `app/tool/pet_src/`、`app/tool/make_pet_pack.py` - 上述素材的源文件与构建管线
 
-桌宠改为只支持用户导入的宠物包；品牌改用自有 river mark。
-上游 pack 清单（纯 JSON，无美术）仅作为测试 fixture 保留在 `app/test/fixtures/pets/`，
-Android overlay 测试由运行时合成的纯色图集驱动。
+- **历史规则（2026-12-12）**：当时[清理记录](docs/pets/cleanup-followup-2026-12-12.md)中的“仅导入”限制现有一个例外：内置知川桌宠。不恢复 Deepy、鲸娘或其他上游受限美术，也不改变品牌标识。
+- 上游 pack 清单（纯 JSON，无美术）仅作为测试 fixture 保留在 `app/test/fixtures/pets/`，Android overlay 测试由运行时合成的纯色图集驱动。
 
 ## 第三方许可
 
@@ -53,4 +58,4 @@ Android overlay 测试由运行时合成的纯色图集驱动。
 
 ---
 
-> 最后更新：2026-12-12
+> 最后更新：2027-01-02
```

[回到复核首页](README.md)

## change-02

**M** · `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt`  
读屏使用应用语言和准确 ID，保留真实导入名，空白/内部 ID 使用译文；仅语言变化时刷新名称。

```diff
diff --git a/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt b/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt
index 504ced9387b37011142072aba18f701ae6314795..d8d01819cd324fe2acc5a3b6e94ec3595aadfd86 100644
--- a/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt
+++ b/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt
@@ -62,6 +62,15 @@ import kotlin.math.max
 import kotlin.math.roundToInt
 import kotlin.random.Random
 
+/** Mirror Flutter's petDisplayName: a pack's storage key is never its accessibility label. */
+internal fun overlayPetName(id: String, name: String, mascot: String, imported: String): String {
+    val mascotId = "zichuan-mascot"
+    if (id == mascotId) return mascot
+    // Dart trim uses Unicode separators, TAB..CR, NEL and BOM, not JVM isWhitespace.
+    val label = name.trim { Character.isSpaceChar(it) || it in '\t'..'\r' || it == '\u0085' || it == '\uFEFF' }
+    return label.takeUnless { it.isEmpty() || it == id || it == mascotId } ?: imported
+}
+
 /**
  * The out-of-app pet (docs/design/pets.md): a window the size of the pack's wide hit
  * box (grown around the lifted pose while held, and around an animation that reaches past it while
@@ -1128,6 +1137,16 @@ internal object PetOverlay {
 
     private fun edge(ctx: Context) = ctx.dp(EDGE_DP)
 
+    private fun petContentDescription(): String {
+        val strings = AppStrings.context(app)
+        val pack = loaded?.pack ?: return strings.getString(R.string.pet_label)
+        return overlayPetName(
+            pack.id, pack.name,
+            strings.getString(R.string.pet_mascot),
+            strings.getString(R.string.pet_imported),
+        )
+    }
+
     /** The pet window, on the right host; false when it couldn't be added. */
     private fun attachPet(): Boolean {
         val want = overlayHost()
@@ -1150,7 +1169,7 @@ internal object PetOverlay {
                 removeWindows()
                 return false
             }
-            view.contentDescription = loaded?.pack?.name ?: AppStrings.get(app, R.string.pet_label)
+            view.contentDescription = petContentDescription()
             dimmed = false
             systemShown = true
             val pos = EdgeSnap.position(dock, view.reach, safeArea(), edge(ctx))
@@ -2395,7 +2414,11 @@ internal object PetOverlay {
             val diff = lastConfig?.diff(newConfig) ?: 0
             lastConfig = Configuration(newConfig)
             val relevant = ActivityInfo.CONFIG_ORIENTATION or ActivityInfo.CONFIG_SCREEN_SIZE or ActivityInfo.CONFIG_UI_MODE or ActivityInfo.CONFIG_DENSITY or ActivityInfo.CONFIG_FONT_SCALE
-            if (diff and relevant == 0) return
+            if (diff and relevant == 0) {
+                // A locale-only change keeps the current window and its accessibility node.
+                if (diff and ActivityInfo.CONFIG_LOCALE != 0) petView?.contentDescription = petContentDescription()
+                return
+            }
             capture.invalidate()
             removeWindows()
             if (diff and ActivityInfo.CONFIG_DENSITY != 0) {
```

[回到复核首页](README.md)

## change-03

**M** · `app/android/app/src/main/res/values-zh/i18n_strings.xml`  
中文资源增加内置名称、匿名导入名，与 Flutter 本地化值一致。

```diff
diff --git a/app/android/app/src/main/res/values-zh/i18n_strings.xml b/app/android/app/src/main/res/values-zh/i18n_strings.xml
index c32ebf2df87fd7cf781503575fe78f125392b966..e8d8192ab11e51a5199740d1b9e7799ce22099f4 100644
--- a/app/android/app/src/main/res/values-zh/i18n_strings.xml
+++ b/app/android/app/src/main/res/values-zh/i18n_strings.xml
@@ -119,6 +119,8 @@
     <string name="pet_notif_stop">关闭桌宠</string>
     <string name="pet_window_title">DSH 宠物</string>
     <string name="pet_label">宠物</string>
+    <string name="pet_mascot">知川桌宠</string>
+    <string name="pet_imported">导入的宠物</string>
     <string name="pet_open_channel">从宠物打开</string>
     <string name="pet_tap_open">点这里打开</string>
     <string name="pet_probe_title">修复登录</string>
```

[回到复核首页](README.md)

## change-04

**M** · `app/android/app/src/main/res/values/i18n_strings.xml`  
默认英文资源增加内置名称、匿名导入名，与 Flutter 本地化值一致。

```diff
diff --git a/app/android/app/src/main/res/values/i18n_strings.xml b/app/android/app/src/main/res/values/i18n_strings.xml
index ad1ce2dd3df23a69ed49d1c3560a36fa7496fb71..f0957386658a20471da7ebf3a0c6724851ade24b 100644
--- a/app/android/app/src/main/res/values/i18n_strings.xml
+++ b/app/android/app/src/main/res/values/i18n_strings.xml
@@ -124,6 +124,8 @@
     <string name="pet_notif_stop">Turn off pet</string>
     <string name="pet_window_title">DSH pet</string>
     <string name="pet_label">Pet</string>
+    <string name="pet_mascot">Zichuan Mascot</string>
+    <string name="pet_imported">Imported pet</string>
     <string name="pet_open_channel">Open from pet</string>
     <string name="pet_tap_open">Tap to open</string>
     <string name="pet_probe_title">Fix sign-in</string>
```

[回到复核首页](README.md)

## change-05

**M** · `app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt`  
补齐双语、精确 ID、同名导入、异常标识、Unicode 首尾空白和内嵌字符负例。

```diff
diff --git a/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt b/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt
index 9efd3ef91cf56a02ca6934868294fa17c47e52ad..cadc63b63f400b9e088717f08130f32cf15eb3cc 100644
--- a/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt
+++ b/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt
@@ -121,6 +121,34 @@ class BuiltInMascotTest {
         "trans_working_to_success", "trans_working_to_idle", "acknowledge_gentle",
     )
 
+    private val overlayLabels = listOf("知川桌宠" to "导入的宠物", "Zichuan Mascot" to "Imported pet")
+
+    @Test fun overlayLocalizesOnlyTheShippedId() {
+        for ((mascot, fallback) in overlayLabels) {
+            for (name in listOf(pack.name, "", "Other name")) {
+                assertEquals(mascot, overlayPetName(pack.id, name, mascot, fallback))
+            }
+            val userId = "user-${pack.id}"
+            for (name in listOf("小栗", "知川桌宠", "Zichuan Mascot", "${pack.id} Jr.")) {
+                assertEquals(name, overlayPetName(userId, name, mascot, fallback))
+            }
+            for (name in listOf("", "  ", userId, pack.id, " $userId\t")) {
+                assertEquals(fallback, overlayPetName(userId, name, mascot, fallback))
+            }
+        }
+    }
+
+    @Test fun overlayTrimsImportedLabelsLikeDart() {
+        val id = "user-orchid"
+        for ((mascot, fallback) in overlayLabels) {
+            for (name in listOf("\uFEFF", "\u0085$id", "\uFEFF${pack.id}\u0085")) {
+                assertEquals(fallback, overlayPetName(id, name, mascot, fallback))
+            }
+            assertEquals("星 光", overlayPetName(id, "\uFEFF 星 光\u3000\u0085", mascot, fallback))
+            assertEquals("星\uFEFF光", overlayPetName(id, " 星\uFEFF光 ", mascot, fallback))
+        }
+    }
+
     @Test fun parsesTheShippedManifest() {
         assertEquals(dir.name, pack.id)
         assertEquals("zichuan-mascot", pack.id)
```

[回到复核首页](README.md)

## change-06

**M** · `app/assets/skills/dsh-go-guide/en-06-pets.md`  
同步随包普通英文帮助副本，与对应指南逐字节一致。

```diff
diff --git a/app/assets/skills/dsh-go-guide/en-06-pets.md b/app/assets/skills/dsh-go-guide/en-06-pets.md
index 703eabded682a70b1a3bfd06945b52689042b372..a2272838d694ab2ef11957375dee1cd41162f72c 100644
--- a/app/assets/skills/dsh-go-guide/en-06-pets.md
+++ b/app/assets/skills/dsh-go-guide/en-06-pets.md
@@ -1,15 +1,15 @@
 # Pets
 
-Import a compatible pet pack to have a pet keep you company in chats. When a turn finishes, fails, or waits for your approval or answer, it pops up a bubble. On Android, an imported pet can also float outside the app.
+Use the built-in **Zichuan Mascot** or import your own pet pack. When a turn finishes, fails, or waits for your approval or answer, your pet pops up a bubble. On Android, your pet can also float outside the app.
 
 ## Choose a pet
 
 <!-- nav: commonSettings,botsPets -->
 `Settings › Pets` · [Open](dshgo://open/pets)
 
-Tap **Pets** in the Appearance group of Settings, or touch and hold a displayed pet in a chat and choose **Pet settings**. This version ships with no built-in pets. Import a compatible pet-pack ZIP first; imported pets then appear in the list.
+Tap **Pets** under **Appearance & interaction** in Settings, or touch and hold a displayed pet in a chat and choose **Pet settings**. Choose Zichuan Mascot, an imported pet or **None**.
 
-- **Import**: choose a compatible pet-pack ZIP from your device. After import, select it from the list, or choose **None**. Deepy and Whale girl are no longer bundled.
+- **Import**: choose a compatible pet-pack ZIP from your device. Imported pets appear under their pack names. Deepy and Whale girl are no longer bundled.
 - **Size**: **Small**, **Standard** or **Large**. Standard by default. If a pet looks too small or too big, choose **Custom** and drag the slider to 50–300% of Standard; the preview above follows, and it saves when you let go.
 - **Quiet mode**: animations only, no bubbles.
 
```

[回到复核首页](README.md)

## change-07

**M** · `app/assets/skills/dsh-go-guide/harmony-en-06-pets.md`  
同步随包鸿蒙英文帮助副本，与对应指南逐字节一致。

```diff
diff --git a/app/assets/skills/dsh-go-guide/harmony-en-06-pets.md b/app/assets/skills/dsh-go-guide/harmony-en-06-pets.md
index d13ea2274a3b72802206c0bcd00a96da4f6e8991..bbfff5fdfdfab3612cc554c84bdcf5b2664a7bf8 100644
--- a/app/assets/skills/dsh-go-guide/harmony-en-06-pets.md
+++ b/app/assets/skills/dsh-go-guide/harmony-en-06-pets.md
@@ -1,15 +1,15 @@
 # Pets
 
-Import a compatible pet pack to have a pet keep you company in chats. When a turn finishes, fails, or waits for your approval or answer, it pops up a bubble.
+Use the built-in **Zichuan Mascot** or import your own pet pack. When a turn finishes, fails, or waits for your approval or answer, your pet pops up a bubble.
 
 ## Choose a pet
 
 <!-- nav: commonSettings,botsPets -->
 `Settings › Pets` · [Open](dshgo://open/pets)
 
-Tap **Pets** in the Appearance group of Settings, or touch and hold a displayed pet in a chat and choose **Pet settings**. This version ships with no built-in pets. Import a compatible pet-pack ZIP first; imported pets then appear in the list.
+Tap **Pets** under **Appearance & interaction** in Settings, or touch and hold a displayed pet in a chat and choose **Pet settings**. Choose Zichuan Mascot, an imported pet or **None**.
 
-- **Import**: choose a compatible pet-pack ZIP from your device. After import, select it from the list, or choose **None**. Deepy and Whale girl are no longer bundled.
+- **Import**: choose a compatible pet-pack ZIP from your device. Imported pets appear under their pack names. Deepy and Whale girl are no longer bundled.
 - **Size**: **Small**, **Standard** or **Large**. Standard by default. If a pet looks too small or too big, choose **Custom** and drag the slider to 50–300% of Standard; the preview above follows, and it saves when you let go.
 - **Quiet mode**: animations only, no bubbles.
 
```

[回到复核首页](README.md)

## change-08

**M** · `app/assets/skills/dsh-go-guide/harmony-zh-06-pets.md`  
同步随包鸿蒙中文帮助副本，与对应指南逐字节一致。

```diff
diff --git a/app/assets/skills/dsh-go-guide/harmony-zh-06-pets.md b/app/assets/skills/dsh-go-guide/harmony-zh-06-pets.md
index 9776d13c52013ac74404800227b734c5acd35d40..6ef2bec4e6099c41e5d27d6c119dd7c3189c203c 100644
--- a/app/assets/skills/dsh-go-guide/harmony-zh-06-pets.md
+++ b/app/assets/skills/dsh-go-guide/harmony-zh-06-pets.md
@@ -1,15 +1,15 @@
 # 宠物
 
-导入自己的宠物包后，可以让宠物陪你对话：一轮完成、出错，或等你确认、回答时，它会冒个气泡提醒你。
+可以直接选用内置的**知川桌宠**，也可以导入自己的宠物包。一轮完成、出错，或等你确认、回答时，宠物会冒个气泡提醒你。
 
 ## 选择宠物
 
 <!-- nav: commonSettings,botsPets -->
 `设置 › 宠物` · [打开](dshgo://open/pets)
 
-在设置首页「外观」分组里点**宠物**，或在对话里长按已显示的宠物选**宠物设置**。当前版本不附带内置宠物；先导入兼容的宠物包，导入的宠物才会出现在列表中。
+在设置首页「外观与交互」分组里点**宠物**，或在对话里长按已显示的宠物选**宠物设置**。从列表里选择知川桌宠、导入的宠物或**不显示**。
 
-- **导入**：选择设备上的宠物包 ZIP 文件。导入成功后即可选择；也可以选择**不显示**。当前版本不再附带 Deepy 小鲸鱼或鲸娘。
+- **导入**：选择设备上的宠物包 ZIP 文件。导入的宠物按包名显示。当前版本不再附带 Deepy 小鲸鱼或鲸娘。
 - **大小**：**小**、**标准**、**大**，默认标准。宠物看着偏小或偏大时选**自定义**，拖滑条调到标准的 50%–300%，上面的预览跟着变，松手后保存。
 - **安静模式**：只做动作，不冒气泡。
 
```

[回到复核首页](README.md)

## change-09

**M** · `app/assets/skills/dsh-go-guide/zh-06-pets.md`  
同步随包普通中文帮助副本，与对应指南逐字节一致。

```diff
diff --git a/app/assets/skills/dsh-go-guide/zh-06-pets.md b/app/assets/skills/dsh-go-guide/zh-06-pets.md
index 0e32cd44f789ef8d0a5e89fc51f19afef912168b..e1aa076314b39bba87de9e6f12ce315b500aef5e 100644
--- a/app/assets/skills/dsh-go-guide/zh-06-pets.md
+++ b/app/assets/skills/dsh-go-guide/zh-06-pets.md
@@ -1,15 +1,15 @@
 # 宠物
 
-导入自己的宠物包后，可以让宠物陪你对话：一轮完成、出错，或等你确认、回答时，它会冒个气泡提醒你。Android 还支持让导入的宠物悬浮在 App 外。
+可以直接选用内置的**知川桌宠**，也可以导入自己的宠物包。一轮完成、出错，或等你确认、回答时，宠物会冒个气泡提醒你。Android 还支持让宠物悬浮在 App 外。
 
 ## 选择宠物
 
 <!-- nav: commonSettings,botsPets -->
 `设置 › 宠物` · [打开](dshgo://open/pets)
 
-在设置首页「外观」分组里点**宠物**，或在对话里长按已显示的宠物选**宠物设置**。当前版本不附带内置宠物；先导入兼容的宠物包，导入的宠物才会出现在列表中。
+在设置首页「外观与交互」分组里点**宠物**，或在对话里长按已显示的宠物选**宠物设置**。从列表里选择知川桌宠、导入的宠物或**不显示**。
 
-- **导入**：选择设备上的宠物包 ZIP 文件。导入成功后即可选择；也可以选择**不显示**。当前版本不再附带 Deepy 小鲸鱼或鲸娘。
+- **导入**：选择设备上的宠物包 ZIP 文件。导入的宠物按包名显示。当前版本不再附带 Deepy 小鲸鱼或鲸娘。
 - **大小**：**小**、**标准**、**大**，默认标准。宠物看着偏小或偏大时选**自定义**，拖滑条调到标准的 50%–300%，上面的预览跟着变，松手后保存。
 - **安静模式**：只做动作，不冒气泡。
 
```

[回到复核首页](README.md)

## change-10

**M** · `app/lib/ui/pets/pet_menu.dart`  
长按预览复用选择器的 petDisplayName，不再直接展示清单中文名。

```diff
diff --git a/app/lib/ui/pets/pet_menu.dart b/app/lib/ui/pets/pet_menu.dart
index 55d20eafa160d1850f8880b91cc59528fae0f946..8b23e1b4752ba8fc029a4e69f06d146c4b4622e9 100644
--- a/app/lib/ui/pets/pet_menu.dart
+++ b/app/lib/ui/pets/pet_menu.dart
@@ -110,7 +110,7 @@ class _MenuPreview extends StatelessWidget {
         const SizedBox(width: 12),
         Expanded(
           child: Text(
-            pack.name,
+            petDisplayName(context.l10n, pack.id, pack.name),
             style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurface),
             maxLines: 1,
             overflow: TextOverflow.ellipsis,
```

[回到复核首页](README.md)

## change-11

**M** · `app/lib/ui/pets/pet_settings_page.dart`  
来源栏排除 none 读取，区分内置、现代导入、旧包真实作者及无作者，不套用固定来源。

```diff
diff --git a/app/lib/ui/pets/pet_settings_page.dart b/app/lib/ui/pets/pet_settings_page.dart
index 375394979d71a1af00089117ffd734ae94efb043..e2f0494849ae43a9502ea37a4231dc96ea157d50 100644
--- a/app/lib/ui/pets/pet_settings_page.dart
+++ b/app/lib/ui/pets/pet_settings_page.dart
@@ -81,7 +81,7 @@ class PetSettingsPage extends ConsumerWidget {
       title: l10n.botsPets,
       children: [
         SettingsSection(
-          footer: Text(_source(l10n, prefs.packId, ref.watch(petPackProvider(prefs.packId)).value)),
+          footer: Text(_source(l10n, prefs.packId, ref.watch(currentPetPackProvider))),
           children: const [PetPicker(importable: true)],
         ),
         // 自己带来的素材：交给新对话里的 AI，用 pet-theme 技能转成宠物包.
@@ -167,9 +167,14 @@ class PetSettingsPage extends ConsumerWidget {
   /// Who made the chosen pet, as its pack says (docs/design/pets.md §9), and
   /// how to bring your own.
   static String _source(L10n l10n, String id, PetPack? pack) {
-    final made = !isUserPet(id)
-        ? l10n.botsPetSource
-        : [?pack?.author, ?pack?.license].where((s) => s.trim().isNotEmpty).join(' · ');
+    final author = pack?.author?.trim() ?? '';
+    final made = switch (id) {
+      noPetId => '',
+      defaultPetId => l10n.botsPetMascot,
+      _ when isUserPet(id) => [?pack?.author, ?pack?.license].where((s) => s.trim().isNotEmpty).join(' · '),
+      // Legacy packs have no user- prefix. Only credit a declared author.
+      _ => author.isEmpty ? '' : l10n.plugViewFrom(author),
+    };
     return [if (made.isNotEmpty) made, l10n.botsPetImportHint].join('\n');
   }
 
```

[回到复核首页](README.md)

## change-12

**A** · `app/test/chat/auto_approve_viewport_test.dart`  
新测真实自动允许状态、两种主题、净距、安全区、宠物与回底保护、拖动首行和回底。

```diff
diff --git a/app/test/chat/auto_approve_viewport_test.dart b/app/test/chat/auto_approve_viewport_test.dart
new file mode 100644
index 0000000000000000000000000000000000000000..45e70384ff7840f97872b408b7487186acbc89e2
--- /dev/null
+++ b/app/test/chat/auto_approve_viewport_test.dart
@@ -0,0 +1,186 @@
+// Measure the auto-approve Golden's split viewport, not the input glass,
+// the last glyph, or the fade shader. All coordinates are logical pixels.
+import 'package:dsh_app/pets/pet_signals.dart';
+import 'package:dsh_app/ui/chat/chat_header.dart';
+import 'package:dsh_app/ui/chat/chat_list.dart';
+import 'package:dsh_app/ui/chat/chat_screen.dart';
+import 'package:dsh_app/ui/chat/composer.dart';
+import 'package:dsh_app/ui/chat/dock/goal_bar.dart';
+import 'package:dsh_app/ui/chat/dock/todo_bar.dart';
+import 'package:dsh_app/ui/chat/empty_state.dart';
+import 'package:dsh_app/ui/chat/run_info.dart';
+import 'package:dsh_app/ui/chat/shared/conversation_scroll_engine.dart';
+import 'package:dsh_app/ui/chat/widgets/activity_strip.dart';
+import 'package:dsh_app/ui/chat/widgets/approval_card.dart';
+import 'package:dsh_app/ui/chat/widgets/live_clock.dart';
+import 'package:dsh_app/ui/chat/widgets/permission_pill.dart';
+import 'package:dsh_app/ui/chat/widgets/tool_row.dart';
+import 'package:dsh_app/ui/chat/widgets/whale_tail.dart';
+import 'package:flutter/material.dart';
+import 'package:flutter_riverpod/flutter_riverpod.dart';
+import 'package:flutter_test/flutter_test.dart';
+
+import 'support/harness.dart';
+import 'support/sample_chat.dart';
+
+// Only used for the dynamic cases. Without a decoded sprite PetLayer would
+// otherwise overwrite the test's headroom with zero after every frame.
+class _Headroom extends PetHeadroomController {
+  @override
+  void set(double value) {}
+
+  void report(double value) => super.set(value);
+}
+
+const _evidence = bool.fromEnvironment('VIEWPORT_EVIDENCE');
+
+Future<({Finder first, Finder last})> _open(WidgetTester tester, Brightness brightness, {_Headroom? pet}) async {
+  final state = autoApproveState();
+  final harness = ChatHarness(
+    session: 's1',
+    states: {'s1': state},
+    extra: [if (pet != null) petHeadroomProvider.overrideWith(() => pet)],
+  );
+  await tester.pumpWidget(testApp(const ChatScreen(), brightness: brightness, overrides: harness.overrides));
+  await pumpFrames(tester, 10);
+
+  final list = find.byType(ChatList);
+  expect(Theme.of(tester.element(list)).brightness, brightness);
+  expect(tester.widget<ChatList>(list).bottomExtent, isNull);
+  Finder row(String key) => find.descendant(of: list, matching: find.byKey(ValueKey(key)));
+  final last = row(state.items.last.key);
+  // A real, still-outstanding host request, already answered on the client.
+  final tool = tester.widget<ToolRow>(find.descendant(of: last, matching: find.byType(ToolRow)));
+  expect(tool.item.pendingApproval?.eventId, approval.eventId);
+  expect(tool.autoAnswered, contains(approval.eventId));
+  expect(find.byType(ApprovalCard), findsNothing);
+  expect(tester.widget<ActivityStrip>(find.byType(ActivityStrip)).activity.kind, ActivityKind.tool);
+  expect(find.text('自动允许中'), findsOneWidget);
+  expect(find.byType(TodoBar), findsNothing);
+  expect(find.byType(GoalBar), findsNothing);
+  return (first: row(state.items.first.key), last: last);
+}
+
+({double columnTop, double rowBottom}) _checkPinned(WidgetTester tester, Finder last, double expectedGap) {
+  final list = find.byType(ChatList);
+  final column = find.ancestor(of: find.byType(Composer), matching: find.byType(SafeArea));
+  final top = tester.getTopLeft(column).dy;
+  final bottom = tester.getBottomLeft(last).dy;
+  final engine = tester.widget<ConversationViewport>(find.byType(ConversationViewport)).engine;
+  final position = engine.scroll.position;
+  expect(position.maxScrollExtent, greaterThan(position.minScrollExtent));
+  expect(position.pixels, closeTo(position.maxScrollExtent, 0.5));
+  expect(engine.pinned, isTrue);
+  expect(engine.jumpVisible.value, isFalse);
+  expect(find.byType(ConversationJumpButton).hitTestable(), findsNothing);
+  expect(tester.getBottomLeft(list).dy, closeTo(top, 0.5));
+  final context = tester.element(list);
+  final theme = Theme.of(context).brightness.name;
+  final pet = ProviderScope.containerOf(context).read(petHeadroomProvider);
+  final sample = '$theme: column=$top last=$bottom gap=${top - bottom} pet=$pet jump=${engine.jumpVisible.value}';
+  if (_evidence) debugPrint(sample);
+  expect(top - bottom, closeTo(expectedGap, 0.5), reason: sample);
+  return (columnTop: top, rowBottom: bottom);
+}
+
+void main() {
+  setUpAll(() async {
+    await loadTestFonts();
+    await WhaleSprites.load();
+  });
+
+  setUp(() {
+    final savedChatClock = chatClock;
+    final savedRunClock = runClock;
+    addTearDown(() {
+      chatClock = savedChatClock;
+      runClock = savedRunClock;
+    });
+    chatClock = runClock = () => DateTime(2026, 10, 23, 15, 20);
+  });
+
+  testWidgets('auto-approve: both themes keep 32dp above the column and count the safe inset once', (tester) async {
+    ({double columnTop, double rowBottom})? reference;
+    for (final brightness in Brightness.values) {
+      usePhoneView(tester);
+      final rows = await _open(tester, brightness);
+      final container = ProviderScope.containerOf(tester.element(find.byType(ChatList)));
+      expect(container.read(petHeadroomProvider), 0);
+      final original = _checkPinned(tester, rows.last, 32);
+      final strip = tester.getRect(find.byType(ActivityStrip));
+      final chip = tester.getRect(find.byType(StripRiskChip));
+      expect(strip.top, closeTo(original.columnTop, 0.5));
+      expect(chip.top, closeTo(strip.top, 0.5));
+      expect(chip.height, closeTo(strip.height, 0.5));
+      expect(chip.left, greaterThan(strip.right));
+      if (reference != null) {
+        expect(original.columnTop, closeTo(reference.columnTop, 0.5));
+        expect(original.rowBottom, closeTo(reference.rowBottom, 0.5));
+      }
+      reference = original;
+
+      // At DPR 2 this increases the bottom inset from 16 to 40dp.
+      tester.view.padding = tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 80);
+      await pumpFrames(tester);
+      final inset = _checkPinned(tester, rows.last, 32);
+      expect(original.columnTop - inset.columnTop, closeTo(24, 0.5));
+      // Start the other theme with its own provider scope and scroll engine.
+      await tester.pumpWidget(const SizedBox.shrink());
+    }
+  });
+
+  for (final brightness in Brightness.values) {
+    testWidgets('auto-approve: pet and jump guards preserve the reading position (${brightness.name})', (tester) async {
+      usePhoneView(tester);
+      // Give this same transcript enough travel to reveal the jump button.
+      tester.view.physicalSize = const Size(780, 1200);
+      final pet = _Headroom();
+      final rows = await _open(tester, brightness, pet: pet);
+      final list = find.byType(ChatList);
+      final container = ProviderScope.containerOf(tester.element(list));
+      Future<void> report(double height) async {
+        pet.report(height);
+        await pumpFrames(tester);
+        expect(container.read(petHeadroomProvider), height);
+      }
+
+      for (final (height, gap) in const [(20.0, 32.0), (66.8, 66.8), (0.0, 32.0)]) {
+        await report(height);
+        _checkPinned(tester, rows.last, gap);
+      }
+
+      final scroll = find.descendant(of: list, matching: find.byType(CustomScrollView));
+      final engine = tester.widget<ConversationViewport>(find.byType(ConversationViewport)).engine;
+      final position = engine.scroll.position;
+      await tester.drag(scroll, Offset(0, position.extentBefore + position.viewportDimension));
+      await pumpFrames(tester, 10);
+      expect(position.pixels, closeTo(position.minScrollExtent, 0.5));
+      final first = tester.getRect(rows.first);
+      final listBottom = tester.getBottomLeft(list).dy;
+      expect(first.height, greaterThan(0));
+      expect(first.top, greaterThanOrEqualTo(tester.getBottomLeft(find.byType(ChatHeader)).dy));
+      expect(first.bottom, lessThan(listBottom));
+
+      // The last row is now off screen. Check the button's real placement
+      // (18dp below + 44dp high) as well as the scroll anchor's 8dp margin.
+      final jump = find.byType(ConversationJumpButton);
+      expect(tester.widget<ConversationJumpButton>(jump).waiting, 0);
+      expect(listBottom - tester.getTopLeft(jump).dy, closeTo(62, 0.5));
+      for (final (height, pad) in const [(66.8, 70.0), (100.0, 100.0), (0.0, 70.0)]) {
+        await report(height);
+        expect(engine.pinned, isFalse);
+        expect(engine.jumpVisible.value, isTrue);
+        expect(jump.hitTestable(), findsOneWidget);
+        final top = tester.getTopLeft(rows.first).dy;
+        final reserved = position.viewportDimension * (1 - tester.widget<CustomScrollView>(scroll).anchor);
+        final sample = '${brightness.name}: first=$top reserved=$reserved pet=$height jump=${engine.jumpVisible.value}';
+        if (_evidence) debugPrint(sample);
+        expect(top, closeTo(first.top, 0.5), reason: sample);
+        expect(reserved, closeTo(pad, 0.5), reason: sample);
+      }
+      await tester.tap(jump);
+      await pumpFrames(tester, 10);
+      _checkPinned(tester, rows.last, 32);
+    });
+  }
+}
```

[回到复核首页](README.md)

## change-13

**M** · `app/test/chat/scroll_settle_test.dart`  
补整列上沿与末行 32 dp 的直接断言，修正把留白当作遮罩的注释，原逐帧断言保留。

```diff
diff --git a/app/test/chat/scroll_settle_test.dart b/app/test/chat/scroll_settle_test.dart
index 1a91152a39f9b0b87e7790c4435e8f8bb037b864..689e7c55eaabf4a09e16f06a2741f89270288869 100644
--- a/app/test/chat/scroll_settle_test.dart
+++ b/app/test/chat/scroll_settle_test.dart
@@ -8,6 +8,7 @@ import 'package:dsh_app/state/composer_quote.dart';
 import 'package:dsh_app/ui/chat/chat_list.dart';
 import 'package:dsh_app/ui/chat/chat_screen.dart';
 import 'package:dsh_app/ui/chat/composer.dart';
+import 'package:dsh_app/ui/chat/shared/conversation_scroll_engine.dart';
 import 'package:dsh_app/ui/chat/widgets/assistant_message.dart';
 import 'package:dsh_app/ui/chat/widgets/user_bubble.dart';
 import 'package:dsh_client/dsh_client.dart';
@@ -38,7 +39,7 @@ double _columnTop(WidgetTester tester) =>
     tester.getRect(find.ancestor(of: find.byType(Composer), matching: find.byType(SafeArea)).first).top;
 
 /// The split viewport must end at the composer column, and the last row
-/// must remain clear of its 32dp fade, including during deck animations.
+/// must keep its 32dp clearance, including during deck animations.
 double _seam(WidgetTester tester) {
   final list = find.byType(ChatList);
   expect(tester.widget<ChatList>(list).bottomExtent, isNull);
@@ -80,6 +81,16 @@ Future<void> _settle(WidgetTester tester, Type watch, {int frames = 30}) async {
 }
 
 void main() {
+  testWidgets('split viewport keeps 32dp clearance above the composer column', (tester) async {
+    await _open(tester, runInfoState(finished: true));
+
+    final list = find.byType(ChatList);
+    final columnTop = _columnTop(tester);
+    expect(tester.widget<ChatList>(list).bottomExtent, isNull);
+    expect(tester.getBottomLeft(list).dy, closeTo(columnTop, 0.5));
+    expect(columnTop - _lastRowBottom(tester), closeTo(ConversationScrollEngine.fadeTail, 0.5));
+  });
+
   testWidgets('a turn ends: actions and cards ease in as the strip sinks', (tester) async {
     final chat = await _open(tester, const ChatState(loading: false));
     for (final seq in [6, 12, 20, 30, 38]) {
```

[回到复核首页](README.md)

## change-14

**M** · `app/test/pets/builtin_pet_test.dart`  
等待真实内置包并测英文名、导入名与 None；不新增定时盲等。

```diff
diff --git a/app/test/pets/builtin_pet_test.dart b/app/test/pets/builtin_pet_test.dart
index 29e5ab40b30684a99c94421d1febe2a82932ad79..0e308ca3b9ae318086c472397e6021a81fede381 100644
--- a/app/test/pets/builtin_pet_test.dart
+++ b/app/test/pets/builtin_pet_test.dart
@@ -22,6 +22,7 @@ import 'package:flutter_test/flutter_test.dart';
 import 'package:shared_preferences/shared_preferences.dart';
 
 import '../performance/support.dart';
+import '../support/english_preview.dart';
 import 'support.dart';
 
 /// The built-in pack, read the way the app reads it (rootBundle).
@@ -508,6 +509,29 @@ void main() {
       expect(find.byKey(const ValueKey('pet-option-zichuan-mascot')), findsOneWidget);
     });
 
+    testWidgets('English picker names the mascot and keeps imported/none labels distinct', (tester) async {
+      useEnglish();
+      usePhoneView(tester);
+      final mascot = (await tester.runAsync(builtIn))!;
+      await tester.pumpWidget(
+        testApp(
+          inEnglish(const PetPicker()),
+          overrides: [
+            broughtPetsOverride,
+            petPackProvider.overrideWith((ref, id) async => id == defaultPetId ? mascot : diskPack(id)),
+            petPrefsProvider.overrideWith(() => FixedPetPrefs(const PetPrefs(loaded: true))),
+          ],
+        ),
+      );
+      await tester.pumpAndSettle();
+
+      expect(find.text('Zichuan Mascot'), findsOneWidget);
+      expect(find.text('Imported pet'), findsNothing, reason: 'named imported packs keep their pack name');
+      expect(find.text(deepy.name), findsOneWidget);
+      expect(find.text(girl.name), findsOneWidget);
+      expect(find.text('None'), findsOneWidget);
+    });
+
     testWidgets('picking the built-in pet selects and saves it', (tester) async {
       usePhoneView(tester);
       SharedPreferences.setMockInitialValues({});
```

[回到复核首页](README.md)

## change-15

**M** · `app/test/pets/pet_parts_test.dart`  
保留原署名与原始截图测试；增加中英文菜单/读屏、来源和选择行为测试。

```diff
diff --git a/app/test/pets/pet_parts_test.dart b/app/test/pets/pet_parts_test.dart
index 5f6b852177774210833453f9e45c7433d01e9f08..7dfebe16f85a44469909f796e4b9540795cb6c7f 100644
--- a/app/test/pets/pet_parts_test.dart
+++ b/app/test/pets/pet_parts_test.dart
@@ -3,6 +3,7 @@
 // (the pet's bubble replaces the glass banner while it is on screen), the
 // empty state's whale, and 宠物设置.
 
+import 'package:dsh_app/l10n/l10n.dart';
 import 'package:dsh_app/pets/pet_pack.dart';
 import 'package:dsh_app/pets/pet_prefs.dart';
 import 'package:dsh_app/pets/pet_signals.dart';
@@ -13,6 +14,7 @@ import 'package:dsh_app/ui/chat/widgets/activity_strip.dart';
 import 'package:dsh_app/ui/chat/widgets/live_clock.dart';
 import 'package:dsh_app/ui/chat/widgets/whale_tail.dart';
 import 'package:dsh_app/ui/pets/pet_bubble.dart';
+import 'package:dsh_app/ui/pets/pet_menu.dart';
 import 'package:dsh_app/ui/pets/pet_picker.dart';
 import 'package:dsh_app/ui/pets/pet_settings_page.dart';
 import 'package:flutter/material.dart';
@@ -22,6 +24,7 @@ import 'package:flutter_test/flutter_test.dart';
 import 'package:shared_preferences/shared_preferences.dart';
 
 import '../support/english_preview.dart';
+import 'pet_library_test.dart' show packJson;
 import 'support.dart';
 
 ChatAlert alert(AlertKind kind, String id) =>
@@ -218,17 +221,21 @@ void main() {
       mascot = await PetPack.load(defaultPetId);
     });
 
-    Future<ProviderContainer> page(WidgetTester tester) async {
+    Future<ProviderContainer> page(WidgetTester tester, {List<PetPack>? packs, bool english = false}) async {
+      if (english) useEnglish();
       usePhoneView(tester);
-      final clock = TestClock();
+      final brought = packs ?? [deepy, girl];
+      final byId = {mascot.id: mascot, for (final pack in brought) pack.id: pack};
+      final prefs = PetPrefs(loaded: true, packId: brought.first.id);
+      const settings = PetSettingsPage();
       await tester.pumpWidget(
         testApp(
-          const PetSettingsPage(),
+          english ? inEnglish(settings) : settings,
           overrides: [
-            broughtPetsOverride,
-            petClockProvider.overrideWithValue(clock.call),
-            petPackProvider.overrideWith((ref, id) async => id == defaultPetId ? mascot : diskPack(id)),
-            petPrefsProvider.overrideWith(() => FixedPetPrefs(PetPrefs(loaded: true, packId: deepy.id))),
+            userPetsProvider.overrideWith(() => FixturePets(brought)),
+            petClockProvider.overrideWithValue(TestClock().call),
+            petPackProvider.overrideWith((ref, id) async => byId[id]!),
+            petPrefsProvider.overrideWith(() => FixedPetPrefs(prefs)),
           ],
         ),
       );
@@ -300,6 +307,8 @@ void main() {
       expect(find.text('鲸娘'), findsOneWidget);
       expect(find.text('不显示'), findsOneWidget);
       expect(find.textContaining('来自 DSH-TUI'), findsOneWidget);
+      expect(find.text('导入'), findsOneWidget);
+      expect(find.textContaining(appL10n.botsPetImportHint), findsOneWidget);
       expect(find.text('大小'), findsOneWidget);
       for (final s in ['小', '标准', '大', '自定义']) {
         expect(find.text(s), findsOneWidget);
@@ -308,6 +317,65 @@ void main() {
       expect(find.text('只做动作，不冒气泡'), findsOneWidget);
     });
 
+    for (final (english, name, none, imported, credit) in const [
+      (false, '知川桌宠', '不显示', '导入的宠物', '来自 Mira'),
+      (true, 'Zichuan Mascot', 'None', 'Imported pet', 'From Mira'),
+    ]) {
+      testWidgets('picker labels and credits follow the selected pack ($name)', (tester) async {
+        final legacy = PetPack.parse(packJson(id: 'old-cat', name: ' 小栗 Sky ')..['author'] = '  Mira  ');
+        // Both packs have just a license. Only a modern import displays it.
+        final unsigned = PetPack.parse(packJson(id: 'old-bird', name: '小鸟')..remove('author'));
+        final unnamed = PetPack.parse(
+          packJson(id: 'user-fox')
+            ..remove('name')
+            ..remove('author'),
+        );
+        final c = await page(tester, packs: [legacy, unsigned, unnamed], english: english);
+        final hint = appL10n.botsPetImportHint;
+        final picker = find.byType(PetPicker);
+        for (final label in [name, '小栗 Sky', unsigned.name, imported, none]) {
+          expect(find.descendant(of: picker, matching: find.text(label)), findsOneWidget);
+          expect(find.bySemanticsLabel(label), findsOneWidget);
+        }
+        for (final id in [defaultPetId, legacy.id, unsigned.id, unnamed.id]) {
+          expect(find.textContaining(id), findsNothing);
+          expect(find.bySemanticsLabel(RegExp(RegExp.escape(id))), findsNothing);
+        }
+        expect(c.read(petPrefsProvider).packId, legacy.id);
+        expect(find.text('$credit\n$hint'), findsOneWidget);
+
+        for (final (id, footer) in [
+          (unsigned.id, hint),
+          (unnamed.id, 'CC0\n$hint'),
+          (defaultPetId, '$name\n$hint'),
+          (noPetId, hint),
+        ]) {
+          await tester.tap(find.byKey(ValueKey('pet-option-$id')));
+          await tester.pumpAndSettle();
+          expect(c.read(petPrefsProvider).packId, id);
+          expect(find.text(footer), findsOneWidget, reason: id);
+        }
+        expect(c.exists(petPackProvider(noPetId)), isFalse);
+      });
+
+      testWidgets('menu preview announces the same mascot name ($name)', (tester) async {
+        if (english) useEnglish();
+        usePhoneView(tester);
+        final opener = Builder(
+          builder: (context) => GestureDetector(
+            onTap: () => showPetMenu(context, pack: mascot),
+            child: const Text('open'),
+          ),
+        );
+        await tester.pumpWidget(testApp(english ? inEnglish(opener) : opener));
+        await tester.tap(find.text('open'));
+        await tester.pumpAndSettle();
+        expect(find.text(name), findsOneWidget);
+        expect(find.bySemanticsLabel(name), findsOneWidget);
+        expect(find.textContaining(defaultPetId), findsNothing);
+      });
+    }
+
     testWidgets('choosing: the pet, its size, quiet; 不显示 folds the rest away', (tester) async {
       final c = await page(tester);
       await tester.tap(find.text('鲸娘'));
@@ -329,6 +397,7 @@ void main() {
       await tester.pump();
       await tester.pump(const Duration(milliseconds: 500));
       expect(c.read(petPrefsProvider).packId, noPetId);
+      expect(find.textContaining('来自 DSH-TUI'), findsNothing);
       expect(find.text('安静模式'), findsNothing);
       // 不显示 + 内置的知川桌宠 + 两个导入夹具。
       expect(find.byType(PetPreview), findsNWidgets(4));
```

[回到复核首页](README.md)

## change-16

**M** · `app/test/pets/support.dart`  
只纠正夹具说明；历史合成图不等于当前内置包，不碰构造逻辑。

```diff
diff --git a/app/test/pets/support.dart b/app/test/pets/support.dart
index e9b6225ae7739783423dac65844ea4116e312e46..a1e409bc0acb569045e970fdaf4265790908e45f 100644
--- a/app/test/pets/support.dart
+++ b/app/test/pets/support.dart
@@ -27,19 +27,18 @@ import 'fixture_packs.dart';
 
 export '../chat/support/harness.dart' show testApp, usePhoneView, testTheme;
 
-/// A fixture pack read from disk. 知川助手 ships no built-in mascots (the
-/// upstream whale art is excluded), so `assets/pets/` is not declared in
-/// pubspec and cannot load through the asset bundle.  Give the parsed pack a
-/// `dir` so sheets are read as files — exactly how an imported (brought) pet
-/// is loaded in the app (PetLibrary.load → PetSheets.load).
+/// A fixture pack read from disk. The built-in mascot is loaded from the
+/// asset bundle in its own tests; these saved manifests and synthetic sheets
+/// stand in for user-imported packs so picker and prefs tests stay offline.
+/// Give each parsed pack a [dir] so sheets are read as files — exactly how an
+/// imported (brought) pet is loaded in the app (PetLibrary.load → PetSheets.load).
 ///
-/// The legacy whale art itself is gone; [deepy] and [girl] below are built
-/// from their saved manifests plus synthetic sheets (fixture_packs.dart).
+/// The legacy whale art itself is gone; [deepy] and [girl] below are test
+/// fixtures built from saved manifests plus synthetic sheets.
 PetPack diskPack(String id) => syntheticPack(id);
 
-/// The fixture packs above stand in for pets the person imported. The product
-/// has no built-in pets (`builtInPets` is empty), so the picker lists only
-/// brought pets — feed these in as brought so the fixtures stay testable.
+/// The fixture packs above stand in for pets the person imported. The shipped
+/// mascot is tested separately and remains available alongside these packs.
 class FixturePets extends UserPetsController {
   FixturePets(this.packs);
 
```

[回到复核首页](README.md)

## change-17

**A** · `docs/design/CONTRACT-CONFLICT-MATRIX.md`  
新增十问冲突矩阵，列出规则、证据、验证路径和未决范围。

```diff
diff --git a/docs/design/CONTRACT-CONFLICT-MATRIX.md b/docs/design/CONTRACT-CONFLICT-MATRIX.md
new file mode 100644
index 0000000000000000000000000000000000000000..56323abdb35c5f2e9c27c5a4a2ee83a2be66d8f9
--- /dev/null
+++ b/docs/design/CONTRACT-CONFLICT-MATRIX.md
@@ -0,0 +1,35 @@
+# 契约冲突矩阵：普通聊天净距与内置宠物名称
+
+现行规则见[页面设计](page-design.md)、[宠物规格 §2.1、§9](pets.md)、[设置首页 §4.2](settings-ia.md)和[素材说明](../../ASSETS.md)。下表把冲突、适用条件和可复核的断言放在一起。测试列说明**测什么**，不表示已运行、通过或批准更新基准图。
+
+B、H 是[固定的两个应用版本](../../tooling/ci/pr5_flutter_base_head_triage.py#L31-L34)，分别为 `f567728ac489115953ed7f110d2c3c39caaea68f` 和 `e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654`，不是当前工作树。下文的版本差异只解释历史，链接指向仓库中的维护位置。
+
+## C1 / C2 · 普通聊天自动允许，深色 / 浅色
+
+只量**普通聊天分离视口、消息溢出且贴底**时的净距：整个输入列顶边的纵坐标减去末行布局框底边的纵坐标，不量文字墨迹或输入框玻璃边。令 `M = max(回底键保护区, 宠物抬头空间)`，单位为 dp。回底键可见时保护区为 `18 + 44 + 8 = 70`，隐藏时为 0；宠物未显示时抬头空间为 0。
+
+| 冲突 / 问题 | 现行规则 | 依据与差异 | 测试覆盖 |
+|---|---|---|---|
+| C1/C2-1 · 32 是渐隐还是净距？ | 净距下限 **32 dp**，不以渐隐长度计算。 | [旧覆盖布局](../v4.5-leftovers.md)把列高算进留白；[分离布局](../../app/lib/ui/chat/chat_screen.dart)已扣除输入列。H 虽复用 `fadeTail` 数值，[绘制遮罩](../../app/lib/ui/theme/edge_fade.dart)的默认底尾是 20 dp。 | [自动允许视口](../../app/test/chat/auto_approve_viewport_test.dart)核对溢出、贴底、列表底边、列顶和末行底边。 |
+| C1/C2-2 · 14 是否应保留？ | 保留 `6 + 8` 呼吸位，取 `max(32, 6 + 8, M)`，不叠加。 | [旧工程记录](../v5.0.1-chat-frame-unification.md)曾写 `14 + headroom`；[共享计算](../../app/lib/ui/chat/shared/conversation_scroll_engine.dart)的 `bottomPadFor` 对基础、键和宠物取最大值。 | [共享几何](../../app/test/collab/shared_viewport_test.dart)分别检查键的显隐和宠物高低；[普通聊天](../../app/test/chat/auto_approve_viewport_test.dart)再检查 32 的下限及上翻时的保护区。 |
+| C1/C2-3 · 两种主题是否不同？ | 同条件下共用几何规则。生成中活动条可见时，自动允许标记与它同排、同高，不多占一行。 | [权限胶囊](settings-ia.md)约束同排，不决定净距；[明暗基准图用例](../../app/test/chat/chat_golden_test.dart)使用同一个 `autoApproveState()`。 | [跨主题测量](../../app/test/chat/auto_approve_viewport_test.dart)直接比较列顶和末行底边；[状态条用例](../../app/test/chat/chat_screen_test.dart)检查标记位置、读屏及操作。 |
+| C1/C2-4 · H 是恢复 B 吗？ | 不是。按当前帧实测输入列，包含可见控件和外壳未扣的底部安全区，只扣一次。H 的分离布局下限符合现行规则。 | `8b8701e4` 为[普通列表](../../app/lib/ui/chat/chat_list.dart)引入 `minBottomClearance`。B 为 `max(14, M)`，H 为 `max(32, M)`；没有再加列高。 | [Dock 动画](../../app/test/chat/dock/dock_chat_screen_test.dart)、[输入列变化](../../app/test/chat/scroll_settle_test.dart)量逐帧接缝；[安全区变化](../../app/test/chat/auto_approve_viewport_test.dart)核对列位移和净距。 |
+| C1/C2-5 · 旧断言是否同场景？ | 32 不是审批开关或卡片数量的特例。短内容顶部对齐，上翻保留阅读位置。 | [独立列表](../../app/test/chat/jump_hysteresis_test.dart)未传页面下限，隐藏键时测 14；不能套在整个普通聊天页上。 | [短内容与键盘](../../app/test/chat/chat_top_boundary_test.dart)覆盖独立列表；[上翻与回底](../../app/test/chat/auto_approve_viewport_test.dart)检查首行可见、保护区变化不挪动阅读位置、主动回底恢复净距。 |
+
+因此 B → H 的留白增量在 `M ≤ 14` 时为 18 dp，在 `14 < M < 32` 时为 `32 − M`，在 `M ≥ 32` 时为 0。不能从一张图推断全屏恒移 18 像素。上翻后末行可能已在屏幕外，此时检查列表的预留量，不要求末行仍然贴底。
+
+## P1 · 宠物设置英文选择器
+
+| 冲突 / 问题 | 现行规则 | 依据与差异 | 测试覆盖 |
+|---|---|---|---|
+| P1-1 · 英文名按包名还是应用名？ | 唯一内置项 `zichuan-mascot` 显示 **知川桌宠 / Zichuan Mascot**。ID 仅作识别。 | [运行时清单](../../app/assets/pets/zichuan-mascot/pack.json)的 `name` 是中文；以[中文](../../app/lib/l10n/parts/bots_zh.arb)、[英文](../../app/lib/l10n/parts/bots_en.arb)的 `botsPetMascot` 为准，不从[应用品牌](../../PRODUCT.md)推译。 | [选择器](../../app/test/pets/builtin_pet_test.dart)同时查内置项、导入名和不显示；[设置页](../../app/test/pets/pet_parts_test.dart)核对文本和读屏标签。 |
+| P1-2 · “仅导入”是否仍排除它？ | 仅此一个内置例外，与导入包并列。不恢复 Deepy、鲸娘等上游受限美术。 | [清理记录](../pets/cleanup-followup-2026-12-12.md)是当时快照；现行[打包声明](../../app/pubspec.yaml)与[注册列表](../../app/lib/pets/pet_prefs.dart)均指向单宠。 | [内置包用例](../../app/test/pets/builtin_pet_test.dart)检查包加载和单元素列表；[Android 清单解析](../../app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt)检查打包 ID。 |
+| P1-3 · B4 是否覆盖全部入口？ | B4 只规定首页摘要；未启用或临时隐藏显示「不显示 / None」，不改用户选择或隐藏期限。其他入口按宠物规格。 | [首页与宠物页](../../app/lib/ui/pets/pet_settings_page.dart)分别由 `PetEntryTile` 与 `PetSettingsPage` 渲染。 | [首页摘要](../../app/test/settings/settings_hub_geometry_test.dart)覆盖中英名称、隐藏到期、异步导入名和偏好不变；不替代选择器用例。 |
+| P1-4 · 中英文及各入口如何一致？ | [首页、选择器及读屏](../../app/lib/ui/pets/pet_picker.dart)、[长按预览与换宠物](../../app/lib/ui/pets/pet_menu.dart)、[Android 悬浮读屏](../../app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt)按 ID 区分。有效导入名即使同名也保留；加载中、缺名、空白或仅为自身或内置 ID 时用「导入的宠物 / Imported pet」。 | [应用语言](../../app/lib/l10n/l10n.dart)为中、英；Flutter 使用 `petDisplayName`，Android 使用 `overlayPetName`。 | [选择器、菜单与署名](../../app/test/pets/pet_parts_test.dart)核对两种语言；[悬浮名称](../../app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet/BuiltInMascotTest.kt)检查同名导入及无效名称回退，不等于真机读屏验收。 |
+| P1-5 · B → H 是改选还是改显示？ | 是显示逻辑变化，不是新增内置包或自动改选。内置项页脚不冒用上游署名；导入包只用实际元数据。 | B 的选择器沿用清单名；`bdd8a0e7` 让 H 的内置选项使用本地化名称。H 的菜单预览仍直读包名，现[菜单预览](../../app/lib/ui/pets/pet_menu.dart)与[选择器](../../app/lib/ui/pets/pet_picker.dart)一致。 | [英文宠物页基准图用例](../../app/test/pets/pet_parts_test.dart)中选中的是导入夹具，内置项同屏可见；另有页脚断言。[偏好用例](../../app/test/pets/builtin_pet_test.dart)单独检查显式选择。 |
+
+## 未决范围与维护
+
+- 未在这里规定覆盖式视口、议会、团队或其他独立列表的新净距，也不据此修改权限行为。图像差异及基准图是否更新须另行评审。
+- 名称规则不决定首启、设备性能策略、迁移、新语言或其他素材的发行许可。[旧计划](../pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md)、[接入准备](../pets/DESKTOP_PET_INTEGRATION_PREP.md)和[风险登记](../pets/DESKTOP_PET_RISK_REGISTER.md)的空列表记录不覆盖现行单宠规则，也不因此关闭其他历史风险。
+- 修改显示规则时同步核对普通版[中文](../guide/zh/06-pets.md)、[英文](../guide/en/06-pets.md)与鸿蒙版[中文](../guide/harmony/zh/06-pets.md)、[英文](../guide/harmony/en/06-pets.md)，并与[随包指南](../../app/assets/skills/dsh-go-guide/)的对应副本保持一致。
```

[回到复核首页](README.md)

## change-18

**M** · `docs/design/page-design.md`  
界定分离视口端点、32 dp 和动态最大值；首页说明指向适用规则。

```diff
diff --git a/docs/design/page-design.md b/docs/design/page-design.md
index 3e27fa57a3175e45162c6b36eec403250e23d9a7..7f94a902aae26f21f4d9c25d8a4376c81962d9ec 100644
--- a/docs/design/page-design.md
+++ b/docs/design/page-design.md
@@ -47,7 +47,7 @@
 
 **聊天空状态**：居中偏上，鲸尾品牌形（静态、很淡的蓝）+ 按时段的问候（「下午好」）+ 一句很短的副标题；下面 2×2 等宽的安静建议胶囊（窄屏大字号时一行一个；一行字 + 小图标，按下有缩放反馈）；连不上引擎时只留一个主按钮「重新连接」。底部的输入框是唯一的主角，不要别的横幅抢位置。
 
-**设置首页**（枢纽页）：
+**设置首页**（枢纽页；以下为原布局，宠物入口及摘要以[设置首页 §4.2](settings-ia.md)为准）：
 - 顶部一枚搜索胶囊（「搜索设置」），和下面的卡片同宽。
 - 概览卡：左侧圆形头像位（DeepSeek 账号头像或首字母；未登录时是钥匙图形），右侧「账号名 / 余额」两行；下面一条细分隔，「本机引擎 · 运行中 · DSH 0.2.1」带状态点。点卡片进账号页。
 - 分组（每组一个色相，组内图标同色），按意图：AI（模型、权限、个性化）· 能力（手机操控、联网搜索、插件）· 外观（主题、字号、收起过程、宠物）· 通用（界面、语言、通知、语音输入、性能、后台运行、隐私与分享）· 主机（本机引擎、远程主机、引擎参数）· 帮助与关于（使用帮助、社区、诊断、关于 dsh-go）。进入子页的行右侧显示当前值；放宽保护、删除、重置都不在首页。详见 `settings-ia.md`。
@@ -140,6 +140,12 @@
 - 背景铺到屏幕边；内容、顶栏键、输入条让开安全区，顶栏键在「安全区 + 12」。自绘顶栏的页面用 `SideSafeArea` 包正文：它在两边让出安全区，并把子树的 MediaQuery 宽度和左右安全区一起收掉，里面照手机写就行。
 - 大屏里导轨或侧栏吃掉左侧安全区、右栏或聊天列吃掉右侧；聊天列本身不再收到左右安全区。
 
+**普通聊天的分离视口**
+
+- 先按当前帧布局整个输入列，计入输入条、可见的活动条等控件和外壳尚未让出的底部安全区。列表底边止于输入列顶边。输入条增高、控件展开或键盘改变可用高度时重新布局，不再把列高或安全区加进列表留白。
+- 内容溢出且贴底时，从**末行布局框底边到整个输入列顶边**量净距。下限为 **32 dp**；实际留白取 `max(32, 6 + 8, 回底键保护区, 宠物抬头空间)`，单位为 dp。回底键可见时预留底距 18 + 直径 44 + 间隔 8；隐藏时为 0。宠物未显示时抬头空间为 0。活动条可见时，自动允许标记与它同排，不另占一行。明暗主题同规则。
+- 32 dp 不是渐隐长度，也不是所有列表的通用间距。独立列表的 14 dp 呼吸位和旧版 `14 + headroom` 不替代本规则。短内容顶部对齐；上翻时保留阅读位置，不因净距不足强制回底。参见[契约冲突矩阵](CONTRACT-CONFLICT-MATRIX.md)。
+
 **矮窗的竖向空间**
 
 - 键盘弹起（高 < 480）：聊天顶栏淡出上移，待办 / 目标条和运行条收起，状态栏下留一层羽化；收起键盘后复原。最近的消息始终在输入条上方。
```

[回到复核首页](README.md)

## change-19

**M** · `docs/design/pets.md`  
说明唯一例外、展示入口、署名、导入与净距，区分历史角色和当下规则。

```diff
diff --git a/docs/design/pets.md b/docs/design/pets.md
index 4340e68dcd8b1876f53a8029365d43deec3c66ae..4c92bfedf0d5f7802bfce0ba134c9469a233752f 100644
--- a/docs/design/pets.md
+++ b/docs/design/pets.md
@@ -1,7 +1,7 @@
 # dsh-go 宠物系统设计
 
 > 2026-10-25。本文是宠物系统实现规格的正式版，相对规格改过的地方集中列在 §12。
-> 素材：知川助手**不再内置桌宠**。上游的 Deepy 小鲸鱼 / 鲸娘素材及其源文件、构建管线已从仓库删除（见 `ASSETS.md`）；下文以它们举例，只是解释通用的 pack 格式，它们不是内置角色。运行时只显示用户导入的宠物包。
+> 当前规则（2027-01-02）：唯一内置宠物是 **知川桌宠**（英文 **Zichuan Mascot**），与用户导入包并列。这是旧版“仅导入”规则的唯一例外，不恢复 Deepy 小鲸鱼、鲸娘等上游受限美术（见[素材说明](../../ASSETS.md)）。下文涉及旧角色的地方仅作历史格式和兼容说明。
 
 ## 0. 结论
 
@@ -46,13 +46,16 @@
 
 ### 2.1 入口与默认值
 
-- 设置 › 主题里加一组「宠物」，点进去是宠物页。宠物页包含：
-  - 选宠物：用户导入的宠物包 + 不显示，带实时预览；没有内置宠物；
+- 在设置首页「外观与交互」分组点「宠物」，或长按对话中的宠物选「宠物设置」。宠物页包含：
+  - 选宠物：内置 **知川桌宠**（英文 **Zichuan Mascot**）、用户导入的宠物包和「不显示」（None），带实时预览；
   - 大小：小、标准、大、自定义（选自定义时下面展开预览和滑条）；
   - 安静模式；
   - App 外显示；
-  - 作者与来源，作为页底一行小字。
-- 默认值：无内置宠物（不显示）、标准大小、站在输入框上。安静模式关，App 外显示关。
+  - 署名：内置项显示本地化名称；导入包只显示实际提供的作者与许可（§9）。
+- **名称与读屏**：[设置首页摘要](settings-ia.md)、宠物页和「换宠物」选择器（含读屏标签）、长按菜单预览、Android 悬浮宠物的无障碍名称，按包 ID 而不是按名字判断是否内置。只有 `zichuan-mascot` 使用上述本地化名称。
+  - 导入包保留有效包名，即使与内置显示名相同也不翻译。已知是导入项但名称仍在加载、缺失、空白、等于自身 ID 或内置 ID 时，用「导入的宠物」（Imported pet），不展示内部 ID。
+  - 临时隐藏时首页显示「不显示」，不改已选项或隐藏期限。名称规则不改变原有首启、性能档位或迁移逻辑，见[宠物偏好](../../app/lib/pets/pet_prefs.dart)。
+- 默认值：标准大小、站在输入框上，安静模式关，App 外显示关。
 - 导入 Clawd on Desk 主题 zip 和 Codex Pet zip 的映射见 §3.5。
 
 ### 2.2 站位（perch）
@@ -60,11 +63,11 @@
 - **站位**是聊天页里一组水平的胶囊上沿：输入框，以及它上方的活动条、待办条、目标条。各个胶囊用 key 向 `PetPerch` 注册表上报自己。宠物永远站在**当前最上面那条可见胶囊**的上沿，脚踩着边。
 - **脚线**：`anchor.baseline` 乘以缩放倍数后，必须落在胶囊上沿上，误差不超过 0.5 逻辑像素。跟随时用 `CompositedTransformFollower` 挂在胶囊的 `LayerLink` 上，不要逐帧读 `GlobalKey` 的矩形。逐帧读会晚一帧，键盘升起的动画里看得出脚离开了边。
 - **换站位**：条出现或消失时，宠物播 hop 跳到新的上沿，水平位置按比例保持。hop 的时长和曲线走 `AppMotion`。
-- **默认水平位置在左边 1/4 处。** 右侧是「回到底部」按钮和待确认胶囊的位置（`chat_list.dart`，右下、输入框上方 12dp）。
+- **默认水平位置在左边 1/4 处。** 右侧是「回到底部」按钮和待确认胶囊的位置。普通聊天分离视口的按钮底距和正文留白见[页面设计](page-design.md)。
 - **禁区**：「回到底部」按钮或胶囊可见时，它的矩形左右各外扩 8dp，作为禁区。宠物不站进禁区，拖进去松手会吸附到禁区外最近的位置。按钮出现时如果宠物正好在禁区里，它会走开。
 - **拖动**：拖动时播 drag 动画，松手后吸附到当前站位，位置按比例存起来。
 - **让位**：以下几种时候宠物淡出，不占命中区：斜杠面板、@ 提及、附件面板或语音面板打开时，多选或编辑模式，只读对话。这些弹出层关闭后再淡入。
-- **不挡正文**：宠物开启时，聊天列表的底部内边距加上宠物在站位之上的高度，即 `contentBox` 顶到 `baseline` 的距离乘以缩放倍数。这样滚到底时，最后一行字不会被宠物盖住。
+- **不挡正文**：宠物可见时，抬头空间为 `(baseline − contentBox.top) × 缩放倍数`，未显示时为 0。聊天列表取基础留白、可见回底键保护区和宠物抬头空间的**最大值**，不把三者相加。
 - **命中区**：只算当前动画的命中框（§3.2 的 `hitBoxes`），框外的触摸全部穿透给下面的列表和按钮。
 
 ### 2.3 一屏一个吉祥物
@@ -317,7 +320,7 @@ app/assets/pets/<id>/<anim>.png     # 序列帧图，默认单行横条；帧多
   - 没写 `bonus` 时该状态没有彩蛋（`states.<状态>` 有第二段动画时按 1/3 概率抽其中一段）；没写 `idlePool` 时待机小动作取 `states.idle` 第二段起的动画；
   - 没写某个 `reactions` 键时对应的点按静默跳过，不报错也不崩；没写 `hitBoxes` 时用 `contentBox` 当命中区，没写 `timings` 时用默认时长。
 - 状态名一律用 Clawd 的。动画名用包自己的：鲸娘的反应叫 `poke-left`、`poke-right`、`tickle`、`drag`，游走叫 `swim`。
-- `author`、`license`、`source` 必须如实填写，宠物页底部原样显示，见 §9。两只都是 DSH-TUI 的吉祥物，作者与授权见仓库根目录的 `ASSETS.md`。
+- `author`、`license`、`source` 按包的实际元数据填写；示例里的 DSH-TUI 署名只属于历史包，不是其他包的默认值。当前展示规则见 §9。
 
 ### 3.3 运行时加载
 
@@ -381,7 +384,7 @@ Clawd 主题 zip 的导入走宠物包转换工具（`app/tool/pet_theme_convert
 - **中断恢复**：每次列出或读取前先收拾：有 `.old-*` 而正式目录不在，说明换到一半被杀，把旧的改回来；正式目录在，说明已经换好，删掉 `.old-*`。`.staging-*` 和 `.trash-*` 直接删。改回来时通知悬浮窗重读，免得它在宠物不在的那一刻读过、记成坏包。
 - **加载**：`PetPack.dir` 指向这个目录，`PetSheets` 从文件解码。重新导入或删除时调用 `PetSheets.forget`，清掉旧的解码缓存，正在解码的旧图作废，不会再写回缓存；同时经 `reloadPack` 通知悬浮窗，它只按 id 和大小缓存，不通知就会一直显示旧图。
 - **删除**：在选择器里长按导入的宠物。删掉的如果正是当前选中的那只，就切换为「不显示」。删除先把这只的 `.old-*` 备份、再把目录本身改名成 `.trash-*` 移走（备份留着的话，下次收拾会把它当成换到一半的宠物恢复回来），失败时宠物完整留着、选中状态恢复，并提示「没能删除」。删除时临时换成默认宠物和失败后换回来都不算用户自己选，「藏起来 1 小时」保持不变；删除期间又选回这只的，删完换成默认宠物。悬浮窗收到 `reloadPack` 时，没在显示的这只也丢掉缓存，实时活动的宠物头像缓存一起作废。
-- **作者与授权**：宠物页底部原样显示包里的 `author · license`（§9）。
+- **作者与授权**：导入包页脚按 §9 展示实际提供的字段，不补写缺失的署名。
 - **共用入口**：Codex Pet 导入（§3.5）与市场下载都调用 `PetLibrary.install`。转换提示已保存在清单，主线负责结果页展示；缓存失效及 `reloadPack` 保持现有流程。市场规范化产物也必须通过当前 App 导入门，不能仅满足旧底层解析器的取整规则。
 
 ### 3.7 玩家自制包的兼容性约定
@@ -544,7 +547,9 @@ pet_svg_frames.py；整张精灵表要先拆帧或导出 Aseprite JSON。
 
 ## 9. 素材与许可
 
-- 两只宠物的作者与授权见仓库根目录的 `ASSETS.md`。`pack.json` 的 `author`、`license`、`source` 如实填写，宠物页底部原样显示，并注明「非官方」。
+- 内置知川桌宠的页脚显示本地化名称，不套用上游作者、来源或许可。内置清单和已移除的素材见[素材说明](../../ASSETS.md)。
+- 现代导入包（`user-` 前缀）页脚按实际填写的 `author · license` 展示，省略空项。旧兼容清单只显示真实作者，没有作者则不署名；选「不显示」时也不署名。导入提示独立保留。
+- `source` 是来源元数据，不补作作者；缺少元数据不表示允许再发行。
 - dsh-pet 的素材禁止商用，不打进 App。
 
 ## 10. 涉及的文件
```

[回到复核首页](README.md)

## change-20

**M** · `docs/design/settings-ia.md`  
明确设置首页名称、隐藏状态、异步回退和 B4 的作用范围。

````diff
diff --git a/docs/design/settings-ia.md b/docs/design/settings-ia.md
index 428fd338354d47e2bc355d5883f50d61f6456b83..4577708214a8e157be4c665ef45ddc21b5c6c1bc 100644
--- a/docs/design/settings-ia.md
+++ b/docs/design/settings-ia.md
@@ -366,8 +366,9 @@ App 里**没有**单独设「新对话默认模型」的地方：引擎把最后
 > 状态点，主机行与模型行各自可点；行高 56，图标统一为川青单色小方块。
 > 首页是底栏主标签，不放返回键；二级页保留返回。模型只在当前配置卡出现一次，
 > 搜索索引与该行使用同一标题和目标，不在下方分组重复。外观与交互中的宠物行
-> 显示「知川桌宠」或导入包名，加载中或缺名的导入包显示「导入的宠物」；
-> 未启用或临时隐藏时显示「不显示」。展示不改选择、性能默认值或隐藏期限。
+> 显示「知川桌宠」（Zichuan Mascot）或导入包名。导入包加载中、缺名或仅有内部标识时显示「导入的宠物」（Imported pet）；
+> 未启用或临时隐藏时显示「不显示」（None）。展示不改选择、性能默认值或隐藏期限。
+> 本节只规定首页。唯一内置项及其在选择器、菜单等入口的名称见[宠物规格 §2.1](pets.md)，不再沿用历史“无内置宠物”规则。
 > 这一节其余段落是 2026 年初的初版设计，首页以以上 B4 规则为准。
 
 ```text
````

[回到复核首页](README.md)

## change-21

**M** · `docs/guide/en/06-pets.md`  
普通英文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。

```diff
diff --git a/docs/guide/en/06-pets.md b/docs/guide/en/06-pets.md
index 703eabded682a70b1a3bfd06945b52689042b372..a2272838d694ab2ef11957375dee1cd41162f72c 100644
--- a/docs/guide/en/06-pets.md
+++ b/docs/guide/en/06-pets.md
@@ -1,15 +1,15 @@
 # Pets
 
-Import a compatible pet pack to have a pet keep you company in chats. When a turn finishes, fails, or waits for your approval or answer, it pops up a bubble. On Android, an imported pet can also float outside the app.
+Use the built-in **Zichuan Mascot** or import your own pet pack. When a turn finishes, fails, or waits for your approval or answer, your pet pops up a bubble. On Android, your pet can also float outside the app.
 
 ## Choose a pet
 
 <!-- nav: commonSettings,botsPets -->
 `Settings › Pets` · [Open](dshgo://open/pets)
 
-Tap **Pets** in the Appearance group of Settings, or touch and hold a displayed pet in a chat and choose **Pet settings**. This version ships with no built-in pets. Import a compatible pet-pack ZIP first; imported pets then appear in the list.
+Tap **Pets** under **Appearance & interaction** in Settings, or touch and hold a displayed pet in a chat and choose **Pet settings**. Choose Zichuan Mascot, an imported pet or **None**.
 
-- **Import**: choose a compatible pet-pack ZIP from your device. After import, select it from the list, or choose **None**. Deepy and Whale girl are no longer bundled.
+- **Import**: choose a compatible pet-pack ZIP from your device. Imported pets appear under their pack names. Deepy and Whale girl are no longer bundled.
 - **Size**: **Small**, **Standard** or **Large**. Standard by default. If a pet looks too small or too big, choose **Custom** and drag the slider to 50–300% of Standard; the preview above follows, and it saves when you let go.
 - **Quiet mode**: animations only, no bubbles.
 
```

[回到复核首页](README.md)

## change-22

**M** · `docs/guide/harmony/en/06-pets.md`  
鸿蒙英文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。

```diff
diff --git a/docs/guide/harmony/en/06-pets.md b/docs/guide/harmony/en/06-pets.md
index d13ea2274a3b72802206c0bcd00a96da4f6e8991..bbfff5fdfdfab3612cc554c84bdcf5b2664a7bf8 100644
--- a/docs/guide/harmony/en/06-pets.md
+++ b/docs/guide/harmony/en/06-pets.md
@@ -1,15 +1,15 @@
 # Pets
 
-Import a compatible pet pack to have a pet keep you company in chats. When a turn finishes, fails, or waits for your approval or answer, it pops up a bubble.
+Use the built-in **Zichuan Mascot** or import your own pet pack. When a turn finishes, fails, or waits for your approval or answer, your pet pops up a bubble.
 
 ## Choose a pet
 
 <!-- nav: commonSettings,botsPets -->
 `Settings › Pets` · [Open](dshgo://open/pets)
 
-Tap **Pets** in the Appearance group of Settings, or touch and hold a displayed pet in a chat and choose **Pet settings**. This version ships with no built-in pets. Import a compatible pet-pack ZIP first; imported pets then appear in the list.
+Tap **Pets** under **Appearance & interaction** in Settings, or touch and hold a displayed pet in a chat and choose **Pet settings**. Choose Zichuan Mascot, an imported pet or **None**.
 
-- **Import**: choose a compatible pet-pack ZIP from your device. After import, select it from the list, or choose **None**. Deepy and Whale girl are no longer bundled.
+- **Import**: choose a compatible pet-pack ZIP from your device. Imported pets appear under their pack names. Deepy and Whale girl are no longer bundled.
 - **Size**: **Small**, **Standard** or **Large**. Standard by default. If a pet looks too small or too big, choose **Custom** and drag the slider to 50–300% of Standard; the preview above follows, and it saves when you let go.
 - **Quiet mode**: animations only, no bubbles.
 
```

[回到复核首页](README.md)

## change-23

**M** · `docs/guide/harmony/zh/06-pets.md`  
鸿蒙中文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。

```diff
diff --git a/docs/guide/harmony/zh/06-pets.md b/docs/guide/harmony/zh/06-pets.md
index 9776d13c52013ac74404800227b734c5acd35d40..6ef2bec4e6099c41e5d27d6c119dd7c3189c203c 100644
--- a/docs/guide/harmony/zh/06-pets.md
+++ b/docs/guide/harmony/zh/06-pets.md
@@ -1,15 +1,15 @@
 # 宠物
 
-导入自己的宠物包后，可以让宠物陪你对话：一轮完成、出错，或等你确认、回答时，它会冒个气泡提醒你。
+可以直接选用内置的**知川桌宠**，也可以导入自己的宠物包。一轮完成、出错，或等你确认、回答时，宠物会冒个气泡提醒你。
 
 ## 选择宠物
 
 <!-- nav: commonSettings,botsPets -->
 `设置 › 宠物` · [打开](dshgo://open/pets)
 
-在设置首页「外观」分组里点**宠物**，或在对话里长按已显示的宠物选**宠物设置**。当前版本不附带内置宠物；先导入兼容的宠物包，导入的宠物才会出现在列表中。
+在设置首页「外观与交互」分组里点**宠物**，或在对话里长按已显示的宠物选**宠物设置**。从列表里选择知川桌宠、导入的宠物或**不显示**。
 
-- **导入**：选择设备上的宠物包 ZIP 文件。导入成功后即可选择；也可以选择**不显示**。当前版本不再附带 Deepy 小鲸鱼或鲸娘。
+- **导入**：选择设备上的宠物包 ZIP 文件。导入的宠物按包名显示。当前版本不再附带 Deepy 小鲸鱼或鲸娘。
 - **大小**：**小**、**标准**、**大**，默认标准。宠物看着偏小或偏大时选**自定义**，拖滑条调到标准的 50%–300%，上面的预览跟着变，松手后保存。
 - **安静模式**：只做动作，不冒气泡。
 
```

[回到复核首页](README.md)

## change-24

**M** · `docs/guide/zh/06-pets.md`  
普通中文指南说明可直接选择内置项、导入或不显示，纠正必须先导入的表述。

```diff
diff --git a/docs/guide/zh/06-pets.md b/docs/guide/zh/06-pets.md
index 0e32cd44f789ef8d0a5e89fc51f19afef912168b..e1aa076314b39bba87de9e6f12ce315b500aef5e 100644
--- a/docs/guide/zh/06-pets.md
+++ b/docs/guide/zh/06-pets.md
@@ -1,15 +1,15 @@
 # 宠物
 
-导入自己的宠物包后，可以让宠物陪你对话：一轮完成、出错，或等你确认、回答时，它会冒个气泡提醒你。Android 还支持让导入的宠物悬浮在 App 外。
+可以直接选用内置的**知川桌宠**，也可以导入自己的宠物包。一轮完成、出错，或等你确认、回答时，宠物会冒个气泡提醒你。Android 还支持让宠物悬浮在 App 外。
 
 ## 选择宠物
 
 <!-- nav: commonSettings,botsPets -->
 `设置 › 宠物` · [打开](dshgo://open/pets)
 
-在设置首页「外观」分组里点**宠物**，或在对话里长按已显示的宠物选**宠物设置**。当前版本不附带内置宠物；先导入兼容的宠物包，导入的宠物才会出现在列表中。
+在设置首页「外观与交互」分组里点**宠物**，或在对话里长按已显示的宠物选**宠物设置**。从列表里选择知川桌宠、导入的宠物或**不显示**。
 
-- **导入**：选择设备上的宠物包 ZIP 文件。导入成功后即可选择；也可以选择**不显示**。当前版本不再附带 Deepy 小鲸鱼或鲸娘。
+- **导入**：选择设备上的宠物包 ZIP 文件。导入的宠物按包名显示。当前版本不再附带 Deepy 小鲸鱼或鲸娘。
 - **大小**：**小**、**标准**、**大**，默认标准。宠物看着偏小或偏大时选**自定义**，拖滑条调到标准的 50%–300%，上面的预览跟着变，松手后保存。
 - **安静模式**：只做动作，不冒气泡。
 
```

[回到复核首页](README.md)

## change-25

**M** · `docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md`  
只补资源审计的历史适用时点，保留原计划。

```diff
diff --git a/docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md b/docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md
index 62048c63a290f11a820c8d437e8350630231bf62..9df64b9072205b2742618a4ebab86753c914dea6 100644
--- a/docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md
+++ b/docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md
@@ -275,6 +275,8 @@ Dart 的 producerId 不得被当作 Android producerToken。
 
 ## 3.1 资源现状
 
+**历史基线（2027-01-02 补注）**：以下“`builtInPets` 为空 / 默认没有内置宠物”是本计划形成时的资源审计快照，不是当前入口规则。现行唯一内置项为知川桌宠（Zichuan Mascot），不恢复 Deepy、鲸娘等上游受限美术。见[宠物规格](../design/pets.md)和[设置首页](../design/settings-ia.md)。
+
 目前：
 - `builtInPets` 为空。
 - 默认没有内置宠物。
```

[回到复核首页](README.md)

## change-26

**M** · `docs/pets/DESKTOP_PET_INTEGRATION_PREP.md`  
只标注集成准备时的空列表不再适用，不关闭原有阻塞。

```diff
diff --git a/docs/pets/DESKTOP_PET_INTEGRATION_PREP.md b/docs/pets/DESKTOP_PET_INTEGRATION_PREP.md
index 196fef4c4aa049f17c87c49fe1295cab2cfabce2..5d4488f1f13c1ea554a3dca649f060ccbeb8e1f3 100644
--- a/docs/pets/DESKTOP_PET_INTEGRATION_PREP.md
+++ b/docs/pets/DESKTOP_PET_INTEGRATION_PREP.md
@@ -456,6 +456,8 @@ Engine detach
 
 ### 11.2 Phase 0：**未通过（阻塞）**
 
+> **历史基线（2027-01-02 补注）**：下表记录当时的待决项。`builtInPets` 为空不再代表现状；唯一内置项为知川桌宠（Zichuan Mascot），导入包保留包名，不恢复上游受限美术。入口规则见[宠物规格](../design/pets.md)和[设置首页](../design/settings-ia.md)，不据此推定素材授权或阶段验收。
+
 | 阻塞项 | 需要谁决定 |
 |---|---|
 | 正式素材从哪来（`android_desktop_pet_assets.zip` 未提供） | 用户 |
```

[回到复核首页](README.md)

## change-27

**M** · `docs/pets/DESKTOP_PET_RISK_REGISTER.md`  
只标明 R08 证据的历史范围，不改变风险状态。

```diff
diff --git a/docs/pets/DESKTOP_PET_RISK_REGISTER.md b/docs/pets/DESKTOP_PET_RISK_REGISTER.md
index 3cce0d57f9d3bd87075398f869f2a99ba4834b97..4a9dc25bdb3bba797e73791ddd56b882dc048bdc 100644
--- a/docs/pets/DESKTOP_PET_RISK_REGISTER.md
+++ b/docs/pets/DESKTOP_PET_RISK_REGISTER.md
@@ -144,6 +144,7 @@
 
 - **严重程度：** 高
 - **阶段：** Phase 0 / 1
+- **历史快照（2027-01-02 补注）**：R08 的空列表和缺包证据来自当时的资源审计。现行唯一内置项为知川桌宠（Zichuan Mascot），不恢复 Deepy、鲸娘等上游受限美术；这不代表 R08 的其他风险已解除。见[宠物规格](../design/pets.md)和[设置首页](../design/settings-ia.md)。
 - **风险内容：** 无 Standing / Clipboard / Typing 正式资源，新协议解析出来却无人绘制，最终"做了协议没做桌宠"。
 - **当前状态：** **阻塞（待人工决策）**
 - **证据：**
```

[回到复核首页](README.md)

## change-28

**M** · `docs/pets/cleanup-followup-2026-12-12.md`  
只补旧清理结论的适用范围，保留原记录与禁用素材要求。

```diff
diff --git a/docs/pets/cleanup-followup-2026-12-12.md b/docs/pets/cleanup-followup-2026-12-12.md
index 95b36fc967e6d7bdc513fa6dff15c15d012d0422..c5f39be2b3483a9fa647076850f6b27525869201 100644
--- a/docs/pets/cleanup-followup-2026-12-12.md
+++ b/docs/pets/cleanup-followup-2026-12-12.md
@@ -1,5 +1,7 @@
 # 宠物回退后的清理收尾记录（2026-12-12）
 
+> **历史记录（2027-01-02 补注）**：“当前无内置宠物”仅描述 2026-12-12 的基线。现行唯一内置项为知川桌宠（Zichuan Mascot），不恢复 Deepy、鲸娘等上游受限美术。入口规则见[宠物规格](../design/pets.md)和[设置首页](../design/settings-ia.md)。
+
 ## 基线与范围
 
 - 基线：`a1f031c081e81400abf951a79b3e168bef078905`
```

[回到复核首页](README.md)
