package com.codescv.delta.ui.game

import com.codescv.delta.TestAssets
import com.codescv.delta.model.GameSystem
import com.codescv.delta.skins.Box
import com.codescv.delta.skins.DeltaSkin
import com.codescv.delta.skins.DeltaSkinLayout
import com.codescv.delta.skins.ProceduralSkins
import com.codescv.delta.skins.SizeF
import com.codescv.delta.skins.procedural.ProceduralSkinLayout
import com.codescv.delta.ui.game.ControllerMenuLayout.Placement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class ControllerMenuLayoutTest {
    private data class Device(val name: String, val width: Float, val height: Float, val density: Float)

    private data class Console(val name: String, val system: GameSystem, val sourceW: Float, val sourceH: Float, val family: String)

    // Landscape sizes in pixels.
    private val devices = listOf(
        Device("20:9 phone", 2400f, 1080f, 2.75f),
        Device("19.5:9 phone", 2340f, 1080f, 3f),
        Device("16:9 phone", 1920f, 1080f, 3f),
        Device("16:9 small phone", 1280f, 720f, 2f),
        Device("16:10 tablet", 2560f, 1600f, 2f),
        Device("4:3 tablet", 2048f, 1536f, 2f),
        Device("foldable ~1:1", 2208f, 1840f, 2.6f),
    )

    private val consoles = listOf(
        Console("GBA", GameSystem.GBA, 240f, 160f, "gba"),
        Console("SNES", GameSystem.SNES, 256f, 224f, "snes"),
        Console("NES", GameSystem.NES, 256f, 240f, "nes"),
        Console("Genesis", GameSystem.GENESIS, 320f, 224f, "genesis"),
        Console("N64", GameSystem.N64, 320f, 240f, "n64"),
        Console("GBC", GameSystem.GBC, 160f, 144f, "gbc"),
        Console("NDS", GameSystem.NDS, 256f, 384f, "nds"),
    )

    private fun cutouts(d: Device): List<Pair<String, SafeInsets>> {
        val c = 32f * d.density
        return listOf(
            "none" to SafeInsets.ZERO,
            "left cutout" to SafeInsets(left = c),
            "right cutout" to SafeInsets(right = c),
            "both + bars" to SafeInsets(left = c, top = 24f * d.density, right = c, bottom = 16f * d.density),
            "large left cutout" to SafeInsets(left = 3 * c),
        )
    }

    private fun compute(d: Device, screens: List<Box>, insets: SafeInsets, controllerVisible: Boolean = false) =
        ControllerMenuLayout.compute(
            d.width, d.height, controllerVisible, screens, insets,
            menuWidth = ControllerMenuLayout.MENU_WIDTH_DP * d.density,
            menuHeight = ControllerMenuLayout.MENU_HEIGHT_DP * d.density,
            gap = ControllerMenuLayout.GAP_DP * d.density,
        )

    /** Official-skin layout with the touch controller hidden (what GameScreen renders). */
    private fun officialScreens(c: Console, d: Device): List<Box> {
        val skin = DeltaSkin.parse(c.family, TestAssets.text("ControllerSkins/${c.family}_info.json"))
        val layout = DeltaSkinLayout.compute(skin, c.system, d.width, d.height, c.sourceW, c.sourceH, controllerVisible = false)!!
        return layout.screens.map { it.frame }
    }

    private fun proceduralScreens(c: Console, d: Device, insets: SafeInsets): List<Box> {
        val id = ProceduralSkins.options(c.family).first().id
        val layout = ProceduralSkins.layout(
            id, c.system, d.width, d.height, c.sourceW, c.sourceH, density = d.density,
            topInset = insets.top, bottomInset = insets.bottom, leftInset = insets.left, rightInset = insets.right,
        )!!
        return layout.screens
    }

    private fun assertMenuClear(label: String, d: Device, insets: SafeInsets, input: List<Box>, r: ControllerMenuLayout.Result) {
        val gap = ControllerMenuLayout.GAP_DP * d.density
        assertNotNull("$label menu", r.menuBounds)
        val menu = r.menuBounds!!
        assertTrue("$label placement ${r.placement}", r.placement != Placement.DEFAULT)
        // Left half of the screen, inside the safe area.
        assertTrue("$label left half ${menu.maxX}", menu.maxX <= d.width / 2f)
        assertTrue("$label left safe ${menu.minX} vs ${insets.left}", menu.minX >= insets.left + gap - 0.5f)
        assertTrue("$label top safe", menu.minY >= insets.top - 0.01f)
        assertTrue("$label bottom safe", menu.maxY <= d.height - insets.bottom + 0.01f)
        assertEquals("$label vertically centered", (insets.top + d.height - insets.bottom) / 2f, menu.midY, 1f)
        assertTrue("$label full control fits", !r.compact)
        assertEquals("$label height", ControllerMenuLayout.MENU_HEIGHT_DP * d.density, menu.height, 0.01f)
        assertEquals("$label screen count", input.size, r.screens.size)
        for (s in r.screens) {
            assertEquals("$label zero overlap", 0f, menu.intersection(s).area, 0f)
            assertTrue("$label menu strictly left of $s: $menu", menu.maxX <= s.minX)
            assertTrue("$label gap ${s.minX - menu.maxX}", s.minX - menu.maxX >= gap - 0.5f)
            // On screen and clear of the right cutout.
            assertTrue("$label right safe edge $s", s.maxX <= d.width - insets.right + 0.01f)
            assertTrue("$label inside vertically $s", s.minY >= -0.01f && s.maxY <= d.height + 0.01f)
        }
        if (r.placement == Placement.LEFT_GUTTER) {
            assertTrue("$label gutter keeps viewport", r.transform.isIdentity)
            assertEquals("$label gutter screens unchanged", input, r.screens)
        } else {
            assertTrue("$label rail never enlarges", r.transform.scale <= 1f)
            val union = ControllerMenuLayout.union(r.screens)!!
            assertTrue("$label rail clears right inset", union.maxX <= d.width - insets.right + 0.01f)
        }
        // Aspect ratio + relative placement of every screen preserved (uniform transform).
        for ((a, b) in input.zip(r.screens)) {
            assertEquals("$label aspect", a.width / a.height, b.width / b.height, 0.001f)
            assertEquals("$label mapped", r.transform.apply(a), b)
        }
    }

    @Test
    fun landscapeControllerOfficialSkinsNeverOverlapAcrossDevicesConsolesAndCutouts() {
        var cases = 0
        for (d in devices) for (c in consoles) for ((cutName, insets) in cutouts(d)) {
            val input = officialScreens(c, d)
            val r = compute(d, input, insets)
            assertMenuClear("official ${c.name} on ${d.name} ($cutName)", d, insets, input, r)
            cases++
        }
        assertEquals(devices.size * consoles.size * 5, cases)
    }

    @Test
    fun landscapeControllerProceduralSkinsNeverOverlap() {
        for (d in devices) for (c in consoles) for ((cutName, insets) in cutouts(d)) {
            val input = proceduralScreens(c, d, insets)
            val r = compute(d, input, insets)
            assertMenuClear("procedural ${c.name} on ${d.name} ($cutName)", d, insets, input, r)
        }
    }

    @Test
    fun noSkinAspectFitNeverOverlaps() {
        for (d in devices) for (c in consoles) {
            val input = listOf(DeltaSkinLayout.aspectFit(SizeF(c.sourceW, c.sourceH), Box(0f, 0f, d.width, d.height)))
            assertMenuClear("none ${c.name} on ${d.name}", d, SafeInsets.ZERO, input, compute(d, input, SafeInsets.ZERO))
        }
    }

    @Test
    fun wideGutterKeepsViewportCenteredAndMenuCenteredInGutter() {
        val d = Device("20:9", 2400f, 1080f, 2.75f)
        val game = DeltaSkinLayout.aspectFit(SizeF(160f, 144f), Box(0f, 0f, d.width, d.height)) // GBC 10:9
        val r = compute(d, listOf(game), SafeInsets.ZERO)
        assertEquals(Placement.LEFT_GUTTER, r.placement)
        assertSame(ViewportTransform.IDENTITY, r.transform)
        val menu = r.menuBounds!!
        assertEquals(game.minX / 2f, menu.midX, 0.01f)
        assertEquals(d.height / 2f, menu.midY, 0.01f)
    }

    @Test
    fun gbaOn16by9ReservesRailWithoutShrinking() {
        // GBA 3:2 on 1920x1080 leaves a 150 px gutter; the rail needs (12+52+12) dp × 3 = 228 px.
        val d = Device("16:9", 1920f, 1080f, 3f)
        val game = DeltaSkinLayout.aspectFit(SizeF(240f, 160f), Box(0f, 0f, d.width, d.height))
        assertEquals(150f, game.minX, 0.01f)
        val r = compute(d, listOf(game), SafeInsets.ZERO)
        assertEquals(Placement.LEFT_RAIL, r.placement)
        assertEquals(1f, r.transform.scale, 0f)
        val s = r.screens.single()
        assertEquals(game.width, s.width, 0.01f)
        assertEquals(game.height, s.height, 0.01f)
        assertTrue(s.minX >= 228f)
        assertTrue(s.maxX <= d.width)
        // Centered in the remaining area [228, 1920].
        assertEquals((228f + 1920f) / 2f, s.midX, 1f)
    }

    @Test
    fun fourByThreeGameOnFourByThreeTabletShrinksIntoRemainingArea() {
        val d = Device("4:3 tablet", 2048f, 1536f, 2f)
        val game = DeltaSkinLayout.aspectFit(SizeF(320f, 240f), Box(0f, 0f, d.width, d.height))
        assertEquals(0f, game.minX, 0.01f)
        val r = compute(d, listOf(game), SafeInsets(left = 60f, right = 40f))
        assertEquals(Placement.LEFT_RAIL, r.placement)
        val railEnd = 60f + (12f + 52f + 12f) * 2f
        val s = r.screens.single()
        assertTrue(r.transform.scale < 1f)
        assertTrue(s.minX >= railEnd)
        assertTrue(s.maxX <= d.width - 40f)
        assertEquals(d.height / 2f, s.midY, 0.5f)
        assertEquals(4f / 3f, s.width / s.height, 0.001f)
    }

    @Test
    fun sideBySideDualScreensBothStayClearOfMenu() {
        val d = Device("16:9", 1920f, 1080f, 3f)
        // Two 4:3 screens side by side filling the width (8:3 union).
        val h = d.width / 2f * 3f / 4f
        val y = (d.height - h) / 2f
        val left = Box(0f, y, d.width / 2f, h)
        val right = Box(d.width / 2f, y, d.width / 2f, h)
        val insets = SafeInsets(left = 90f)
        val r = compute(d, listOf(left, right), insets)
        assertEquals(Placement.LEFT_RAIL, r.placement)
        assertMenuClear("side-by-side", d, insets, listOf(left, right), r)
        // Screens stay adjacent: right screen starts where the left one ends.
        assertEquals(r.screens[0].maxX, r.screens[1].minX, 0.01f)
    }

    @Test
    fun ndsStackedScreensKeepOrderAndRelativeLayout() {
        val d = Device("16:9", 1920f, 1080f, 3f)
        val c = consoles.first { it.system == GameSystem.NDS }
        val input = proceduralScreens(c, d, SafeInsets.ZERO)
        assertEquals(2, input.size)
        val r = compute(d, input, SafeInsets.ZERO)
        assertMenuClear("nds", d, SafeInsets.ZERO, input, r)
        assertEquals(r.screens[0].maxY, r.screens[1].minY, 0.01f)
        assertEquals(r.screens[0].minX, r.screens[1].minX, 0.01f)
    }

    @Test
    fun portraitIsUntouchedWithAndWithoutController() {
        val d = Device("portrait", 1080f, 2400f, 2.75f)
        for (c in consoles) for (controllerVisible in listOf(false, true)) {
            val input = officialScreens(c, d)
            val r = compute(d, input, SafeInsets(top = 120f, bottom = 60f), controllerVisible)
            assertEquals(Placement.DEFAULT, r.placement)
            assertSame(input, r.screens)
            assertTrue(r.transform.isIdentity)
            assertNull(r.menuBounds)
        }
    }

    @Test
    fun landscapeTouchSkinModeIsUntouched() {
        for (d in devices) for (c in consoles) {
            val skin = DeltaSkin.parse(c.family, TestAssets.text("ControllerSkins/${c.family}_info.json"))
            val input = DeltaSkinLayout.compute(skin, c.system, d.width, d.height, c.sourceW, c.sourceH)!!.screens.map { it.frame }
            val r = compute(d, input, SafeInsets(left = 90f), controllerVisible = true)
            assertEquals(Placement.DEFAULT, r.placement)
            assertSame(input, r.screens)
            assertNull(r.menuBounds)
        }
    }

    @Test
    fun squareContainerCountsAsPortrait() {
        val d = Device("square", 1000f, 1000f, 2f)
        val r = compute(d, listOf(Box(0f, 125f, 1000f, 750f)), SafeInsets.ZERO)
        assertEquals(Placement.DEFAULT, r.placement)
    }

    @Test
    fun emptyScreensStillPlaceMenuInSafeArea() {
        val d = Device("16:9", 1920f, 1080f, 3f)
        val r = compute(d, emptyList(), SafeInsets(left = 100f))
        val menu = r.menuBounds!!
        assertTrue(menu.minX >= 100f)
        assertTrue(r.screens.isEmpty())
    }

    @Test
    fun ndsTouchPointerStaysExactAfterViewportShift() {
        val density = 3f
        val base = ProceduralSkins.layout(
            "nds-pink", GameSystem.NDS, 1920f, 1080f, 256f, 384f, density = density,
        ) as ProceduralSkinLayout
        val reversed = ProceduralSkins.layout(
            "nds-pink", GameSystem.NDS, 1920f, 1080f, 256f, 384f, density = density, reverseScreens = true,
        ) as ProceduralSkinLayout
        val transform = ViewportTransform(scale = 0.8f, dx = 240f, dy = 54f)
        for (layout in listOf(base, reversed)) {
            val mapper = TransformedTouchMapper(layout, transform)
            for (screen in layout.screens) {
                for ((fx, fy) in listOf(0.5f to 0.5f, 0.1f to 0.2f, 0.9f to 0.85f)) {
                    val ox = screen.x + fx * screen.width
                    val oy = screen.y + fy * screen.height
                    val moved = transform.apply(screen)
                    val tx = moved.x + fx * moved.width
                    val ty = moved.y + fy * moved.height
                    assertEquals(layout.lockTarget(ox, oy), mapper.lockTarget(tx, ty))
                    assertEquals(layout.claims(ox, oy), mapper.claims(tx, ty))
                    val expected = layout.sample(ox, oy, ProceduralSkinLayout.LOCK_SCREEN)
                    val actual = mapper.sample(tx, ty, ProceduralSkinLayout.LOCK_SCREEN)
                    assertEquals(expected.pointerX!!, actual.pointerX!!, 1e-4f)
                    assertEquals(expected.pointerY!!, actual.pointerY!!, 1e-4f)
                }
            }
        }
    }

    @Test
    fun railTransformRoundTripsTouchesForOfficialNdsSkin() {
        val d = Device("4:3 tablet", 2048f, 1536f, 2f)
        val skin = DeltaSkin.parse("nds", TestAssets.text("ControllerSkins/nds_info.json"))
        val layout = DeltaSkinLayout.compute(skin, GameSystem.NDS, d.width, d.height, 256f, 384f)!!
        // Force a rail with a very wide menu so the screens actually move.
        val r = ControllerMenuLayout.compute(
            d.width, d.height, false, layout.screens.map { it.frame }, SafeInsets(left = 80f),
            menuWidth = 700f, menuHeight = 168f, gap = 24f,
        )
        assertEquals(Placement.LEFT_RAIL, r.placement)
        val mapper = TransformedTouchMapper(layout, r.transform)
        for ((orig, moved) in layout.screens.map { it.frame }.zip(r.screens)) {
            val e = layout.sample(orig.midX, orig.midY, null)
            val a = mapper.sample(moved.midX, moved.midY, null)
            assertEquals(e.copy(pointerX = null, pointerY = null), a.copy(pointerX = null, pointerY = null))
            assertEquals(e.pointerX == null, a.pointerX == null)
            e.pointerX?.let { assertEquals(it, a.pointerX!!, 1e-4f) }
            e.pointerY?.let { assertEquals(it, a.pointerY!!, 1e-4f) }
        }
    }

    @Test
    fun gutterThatReachesIntoRightInsetUsesRail() {
        val d = Device("16:9 small", 1280f, 720f, 2f)
        val game = Box(160f, 0f, 960f, 720f) // centered 4:3, minX 160 ≥ railEnd 152
        val insets = SafeInsets(right = 200f)
        val r = compute(d, listOf(game), insets)
        assertEquals(Placement.LEFT_RAIL, r.placement)
        assertMenuClear("right inset", d, insets, listOf(game), r)
        assertTrue(r.screens.single().maxX <= 1080f)
    }

    @Test
    fun degenerateNarrowWindowsFallBackInsteadOfCrushingGame() {
        for ((d, insets) in listOf(
            Device("tiny", 300f, 200f, 3f) to SafeInsets(left = 40f, right = 40f), // railEnd 268 > 260
            Device("tiny2", 200f, 150f, 3f) to SafeInsets.ZERO, // railEnd 228 > 200
            Device("narrow area", 400f, 300f, 3f) to SafeInsets.ZERO, // area 172 px ≥ 156 px button: usable
        )) {
            val game = DeltaSkinLayout.aspectFit(SizeF(240f, 160f), Box(0f, 0f, d.width, d.height))
            val r = compute(d, listOf(game), insets)
            val area = kotlin.math.floor(d.width - insets.right) - kotlin.math.ceil(insets.left + 76f * d.density)
            if (area < 52f * d.density) {
                assertEquals(d.name, Placement.DEFAULT, r.placement)
                assertSame(d.name, r.screens.first(), game)
                assertNull(d.name, r.menuBounds)
            } else {
                // Still usable: game keeps a real size and stays on screen, right of the menu.
                val s = r.screens.single()
                assertTrue(d.name, s.width >= 52f * d.density - 1f)
                assertTrue(d.name, s.maxX <= d.width - insets.right + 0.01f)
                assertTrue(d.name, r.menuBounds!!.maxX <= s.minX)
            }
        }
    }

    @Test
    fun noWindowEverProducesASliverOrOffscreenViewport() {
        for (w in 160..2400 step 37) for (hFrac in listOf(0.3f, 0.45f, 0.6f, 0.8f, 0.95f)) {
            val h = w * hFrac
            for (density in listOf(1f, 2f, 3f)) for (insets in listOf(SafeInsets.ZERO, SafeInsets(left = 30f * density, right = 20f * density))) {
                val d = Device("w$w h$h d$density", w.toFloat(), h, density)
                val game = DeltaSkinLayout.aspectFit(SizeF(256f, 224f), Box(0f, 0f, d.width, d.height))
                val r = compute(d, listOf(game), insets)
                if (r.placement == Placement.DEFAULT) {
                    assertSame(game, r.screens.single())
                    continue
                }
                val s = r.screens.single()
                val menu = r.menuBounds!!
                assertTrue(d.name, s.width >= 52f * density - 1f)
                assertTrue(d.name, s.minX >= menu.maxX)
                assertTrue(d.name, s.maxX <= d.width - insets.right + 0.01f)
                assertTrue(d.name, menu.minX >= insets.left)
                assertTrue(d.name, menu.minY >= insets.top - 0.01f && menu.maxY <= d.height - insets.bottom + 0.01f)
                assertEquals(d.name, 0f, menu.intersection(s).area, 0f)
            }
        }
    }

    @Test
    fun shortWindowUsesCompactButtonInsideSafeArea() {
        // Split-screen landscape: 73 dp tall (< 84 dp full control, ≥ 52 dp button).
        val d = Device("split", 1200f, 220f, 3f)
        val game = DeltaSkinLayout.aspectFit(SizeF(240f, 160f), Box(0f, 0f, d.width, d.height))
        val r = compute(d, listOf(game), SafeInsets.ZERO)
        assertTrue(r.compact)
        val menu = r.menuBounds!!
        assertEquals(52f * 3f, menu.height, 0.01f)
        assertEquals(menu.width, menu.height, 0.01f)
        assertTrue(menu.minY >= 0f && menu.maxY <= d.height)
        assertEquals(d.height / 2f, menu.midY, 0.01f)

        // Bars eat into the height: 360 px − 72 − 72 = 216 px = 72 dp.
        val bars = SafeInsets(top = 72f, bottom = 72f)
        val r2 = compute(Device("bars", 1280f, 360f, 3f), listOf(Box(400f, 0f, 480f, 360f)), bars)
        assertTrue(r2.compact)
        assertTrue(r2.menuBounds!!.minY >= 72f && r2.menuBounds!!.maxY <= 288f)

        // Shorter than the button itself: default layout.
        val r3 = compute(Device("pip", 600f, 140f, 3f), listOf(Box(195f, 0f, 210f, 140f)), SafeInsets.ZERO)
        assertEquals(Placement.DEFAULT, r3.placement)
        assertNull(r3.menuBounds)
    }

    @Test
    fun transformIdentityAndInverse() {
        assertTrue(ViewportTransform.IDENTITY.isIdentity)
        val t = ViewportTransform(0.5f, 100f, 20f)
        val b = Box(200f, 40f, 400f, 300f)
        val m = t.apply(b)
        assertEquals(Box(200f, 40f, 200f, 150f), m)
        assertEquals(b.x, t.invertX(m.x), 1e-4f)
        assertEquals(b.y, t.invertY(m.y), 1e-4f)
        assertEquals(b.maxX, t.invertX(m.maxX), 1e-4f)
    }
}
