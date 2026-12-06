package io.github.ccch1mneyyy.dsh_app.launch

import io.github.ccch1mneyyy.dsh_app.icons.LauncherIcons
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/**
 * The system's launch window never shows an icon other than the chosen 桌面图标: each icon's
 * splash theme names the very icon its launcher entry uses, the blank one none, and the theme
 * chosen for the next launches follows the icon and the custom launch screen.
 */
class LaunchThemesTest {
    private val main = File("src/main")
    private val ns = "io.github.ccch1mneyyy.dsh_app"

    private fun xml(file: File): Element = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file).documentElement

    private fun Element.children(tag: String): List<Element> {
        val nodes = getElementsByTagName(tag)
        return (0 until nodes.length).map { nodes.item(it) as Element }
    }

    private fun styles(): Map<String, Map<String, String>> =
        xml(File(main, "res/values-v31/styles.xml")).children("style").associate { style ->
            style.getAttribute("name") to style.children("item").associate { it.getAttribute("name") to it.textContent.trim() }
        }

    /** Each launcher alias's android:icon, by class name. */
    private fun aliasIcons(): Map<String, String> =
        xml(File(main, "AndroidManifest.xml")).children("activity-alias").associate {
            val name = it.getAttribute("android:name")
            (if (name.startsWith(".")) ns + name else name) to it.getAttribute("android:icon")
        }

    /**
     * The splash of every launch shows the page colour alone: no theme names an icon, so a switch
     * of 桌面图标 can never leave another icon's art behind in the launch window.
     */
    @Test fun noSplashThemeDrawsAnIcon() {
        val styles = styles()
        val icons = aliasIcons().values.toSet()
        assertEquals("@drawable/launch_icon_none", styles.getValue(LaunchThemes.BLANK)["android:windowSplashScreenAnimatedIcon"])
        for (variant in LauncherIcons.variants) {
            val theme = styles[LaunchThemes.forIcon(variant)] ?: error("no theme for $variant")
            val icon = theme["android:windowSplashScreenAnimatedIcon"]
            assertEquals(variant, "@drawable/launch_icon_none", icon)
            // Never one of the launcher entries' own icons.
            assertFalse(variant, icon != null && icon in icons)
        }
    }

    /**
     * 开屏方块: the splash has no icon, but Android still paints the icon backdrop. It must be the
     * page colour exactly, or it shows as a pale rounded square in the middle of the launch window
     * (the bug SPLASH-1 fixes). Light, dark, white and black alike.
     */
    @Test fun noSplashThemePaintsAVisibleIconBackdrop() {
        fun colours(dir: String) = xml(File(main, "res/$dir/colors.xml")).children("color")
            .associate { it.getAttribute("name") to it.textContent.trim().uppercase() }
        for ((styleDir, colourDir) in listOf("values-v31" to "values", "values-night-v31" to "values-night")) {
            val colour = colours(colourDir)
            fun resolve(ref: String?) = colour[ref!!.removePrefix("@color/")] ?: error("$colourDir: no colour $ref")
            val launch = xml(File(main, "res/$styleDir/styles.xml")).children("style")
                .single { it.getAttribute("name") == LaunchThemes.BLANK }
                .children("item").associate { it.getAttribute("name") to it.textContent.trim() }
            val ground = resolve(launch["android:windowSplashScreenIconBackgroundColor"])
            val page = resolve(launch["android:windowSplashScreenBackground"])
            // Identical: the backdrop cannot be seen.
            assertEquals(styleDir, page, ground)
            assertTrue(styleDir, ground.startsWith("#FF"))
            // And that page colour is exactly the one the first Flutter frame is given.
            val expected = "#%08X".format(if (colourDir == "values") LaunchThemes.PAGE_LIGHT else LaunchThemes.PAGE_DARK)
            assertEquals(styleDir, expected, page)
        }
        // The icon themes inherit both from LaunchTheme (light or dark) and set only their icon.
        val styles = styles()
        for (variant in LauncherIcons.variants) {
            val theme = styles.getValue(LaunchThemes.forIcon(variant))
            assertEquals(variant, setOf("android:windowSplashScreenAnimatedIcon"), theme.keys)
        }
        // A custom launch screen on white or black: both the page and the icon backdrop are that
        // colour, so no square appears on those either.
        for ((name, colour) in listOf(LaunchThemes.WHITE to "@android:color/white", LaunchThemes.BLACK to "@android:color/black")) {
            val theme = styles.getValue(name)
            assertEquals(name, colour, theme["android:windowSplashScreenBackground"])
            assertEquals(name, colour, theme["android:windowSplashScreenIconBackgroundColor"])
        }
    }

    @Test fun everyThemeTheSyncCanApplyExists() {
        val styles = styles()
        for (name in LaunchThemes.all) assertTrue(name, name in styles)
        // The plain ones for a custom launch screen: no icon of their own, their colour.
        for ((name, colour) in listOf(LaunchThemes.WHITE to "@android:color/white", LaunchThemes.BLACK to "@android:color/black")) {
            val theme = styles.getValue(name)
            assertFalse(name, "android:windowSplashScreenAnimatedIcon" in theme)
            assertEquals(name, colour, theme["android:windowSplashScreenBackground"])
            assertEquals(name, colour, theme["android:windowBackground"])
        }
    }

    @Test fun theNextLaunchesShowTheChosenIcon() {
        for (variant in LauncherIcons.variants) {
            assertEquals(LaunchThemes.forIcon(variant), LaunchThemes.next(variant, custom = null, dark = false))
        }
        assertEquals("LaunchTheme.Night", LaunchThemes.forIcon(LauncherIcons.NIGHT))
    }

    @Test fun aCustomLaunchScreenGetsAPlainSplashOnTheNearestColour() {
        fun next(backdrop: String, edge: Int? = null, dark: Boolean = false) =
            LaunchThemes.next(LauncherIcons.NIGHT, LaunchThemes.Custom(backdrop, edge), dark)
        assertEquals(LaunchThemes.BLANK, next("auto"))
        assertEquals(LaunchThemes.WHITE, next("white"))
        assertEquals(LaunchThemes.BLACK, next("black"))
        // 取自图片: whichever of page, white and black is nearest the picture's edge.
        assertEquals(LaunchThemes.BLACK, next("edge", 0xFF050608.toInt()))
        assertEquals(LaunchThemes.WHITE, next("edge", 0xFFFCFCFC.toInt()))
        assertEquals(LaunchThemes.BLANK, next("edge", 0xFFE8EEFB.toInt()))
        assertEquals(LaunchThemes.BLANK, next("edge", 0xFF1E232D.toInt(), dark = true))
        // A sky blue is nearer the light page than white or black.
        assertEquals(LaunchThemes.BLANK, next("edge", 0xFF8DB3E2.toInt()))
        // No colour to take: the page.
        assertEquals(LaunchThemes.BLANK, next("edge", null))
    }

    @Test fun onlyTheChosenIconsOwnThemeShowsIt() {
        assertTrue(LaunchThemes.showsIcon("LaunchTheme.Night", LauncherIcons.NIGHT))
        // Another icon's theme (a switch the system didn't take): not this icon.
        assertFalse(LaunchThemes.showsIcon("LaunchTheme.Mist", LauncherIcons.NIGHT))
        assertFalse(LaunchThemes.showsIcon(LaunchThemes.BLANK, LauncherIcons.NIGHT))
        assertFalse(LaunchThemes.showsIcon(LaunchThemes.WHITE, LauncherIcons.MIST))
        // Nothing applied yet (Android 12, a first launch): blank.
        assertFalse(LaunchThemes.showsIcon(null, LauncherIcons.MIST))
    }

    @Test fun thePlainThemesBackground() {
        assertEquals(0xFFFFFFFF.toInt(), LaunchThemes.background(LaunchThemes.WHITE, dark = true))
        assertEquals(0xFF000000.toInt(), LaunchThemes.background(LaunchThemes.BLACK, dark = false))
        assertEquals(LaunchThemes.PAGE_DARK, LaunchThemes.background(LaunchThemes.BLANK, dark = true))
        assertEquals(LaunchThemes.PAGE_LIGHT, LaunchThemes.background("LaunchTheme.Night", dark = false))
    }

    @Test fun pageColoursMatchColorsXml() {
        fun colour(dir: String) = xml(File(main, "res/$dir/colors.xml")).children("color")
            .single { it.getAttribute("name") == "launch_background_top" }.textContent.trim()
        assertEquals("#%08X".format(LaunchThemes.PAGE_LIGHT), colour("values").uppercase())
        assertEquals("#%08X".format(LaunchThemes.PAGE_DARK), colour("values-night").uppercase())
    }
}
