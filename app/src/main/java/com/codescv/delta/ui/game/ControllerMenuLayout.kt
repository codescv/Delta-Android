package com.codescv.delta.ui.game

import com.codescv.delta.skins.Box
import com.codescv.delta.skins.GamepadTouchMapper
import com.codescv.delta.skins.GamepadTouchSample
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max

/** Safe drawing insets (display cutout ∪ visible system bars) in view pixels. */
data class SafeInsets(val left: Float = 0f, val top: Float = 0f, val right: Float = 0f, val bottom: Float = 0f) {
    companion object {
        val ZERO = SafeInsets()
    }
}

/**
 * Uniform scale + translation applied to the game screen rects (view pixels):
 * `x' = x * scale + dx`, `y' = y * scale + dy`.
 */
data class ViewportTransform(val scale: Float = 1f, val dx: Float = 0f, val dy: Float = 0f) {
    val isIdentity: Boolean get() = scale == 1f && dx == 0f && dy == 0f

    fun apply(b: Box): Box = if (isIdentity) b else Box(b.x * scale + dx, b.y * scale + dy, b.width * scale, b.height * scale)

    /** Maps a point in the transformed (on-screen) space back to the original layout space. */
    fun invertX(x: Float): Float = if (isIdentity) x else (x - dx) / scale

    fun invertY(y: Float): Float = if (isIdentity) y else (y - dy) / scale

    companion object {
        val IDENTITY = ViewportTransform()
    }
}

/**
 * Touch mapper for a layout whose screens were moved by [transform]: touches are mapped back
 * into the original layout space, so pointer mapping (NDS touch screen) stays exact.
 */
class TransformedTouchMapper(val base: GamepadTouchMapper, val transform: ViewportTransform) : GamepadTouchMapper {
    override fun lockTarget(x: Float, y: Float): Int? = base.lockTarget(transform.invertX(x), transform.invertY(y))

    override fun sample(x: Float, y: Float, locked: Int?): GamepadTouchSample =
        base.sample(transform.invertX(x), transform.invertY(y), locked)

    override fun claims(x: Float, y: Float): Boolean = base.claims(transform.invertX(x), transform.invertY(y))
}

/**
 * Where the floating Delta Menu button goes while a physical controller hides the touch skin.
 *
 * - Portrait, or touch skin visible: [Placement.DEFAULT]; the game layout is untouched and the
 *   existing centered controller badge (portrait) / skin menu button is used.
 * - Landscape + controller: the Menu button sits in a left rail between the left safe edge
 *   (display cutout) and the game viewport, vertically centered in the safe area, and never
 *   overlaps any game screen:
 *   - [Placement.LEFT_GUTTER]: the letterbox left of the centered viewport fits
 *     `gap + button + gap` past the left safe inset, so the viewport stays put and the button
 *     is centered in that gutter.
 *   - [Placement.LEFT_RAIL]: the gutter is too narrow (GBA on 16:9, 4:3 tablets, side-by-side
 *     screens, wide cutouts): a rail of `leftInset + gap + button + gap` is reserved and the
 *     viewport is re-centered in the remaining width, scaled down (never up) only if it no
 *     longer fits. Also used when a centered viewport would reach into the right safe inset.
 *     All screens share one [ViewportTransform], so their relative layout (NDS top/bottom,
 *     reversed screens) and touch mapping are preserved.
 * - Short windows (safe height < full control) get a compact control with only the button;
 *   degenerate windows with no room for the rail or the button fall back to DEFAULT.
 */
object ControllerMenuLayout {
    /** Landscape menu control size and spacing, in dp. */
    const val MENU_WIDTH_DP = 52f
    const val MENU_HEIGHT_DP = 84f
    const val GAP_DP = 12f

    enum class Placement { DEFAULT, LEFT_GUTTER, LEFT_RAIL }

    data class Result(
        val placement: Placement,
        /** On-screen game rects (same order as the input). */
        val screens: List<Box>,
        /** Transform from the skin layout's screen rects to [screens]. */
        val transform: ViewportTransform,
        /** Menu control bounds in view pixels; null for [Placement.DEFAULT]. */
        val menuBounds: Box?,
        /** The safe height is too short for the badge: [menuBounds] holds only the button. */
        val compact: Boolean = false,
    )

    /**
     * @param width container width in pixels.
     * @param screens game screen rects from the skin layout, in pixels.
     * @param menuWidth menu control width in pixels (= the round button's diameter).
     * @param menuHeight full control height (badge + spacer + button) in pixels.
     * @param gap minimum clearance on both sides of the menu control, in pixels.
     */
    fun compute(
        width: Float,
        height: Float,
        controllerVisible: Boolean,
        screens: List<Box>,
        insets: SafeInsets,
        menuWidth: Float,
        menuHeight: Float,
        gap: Float,
    ): Result {
        val portrait = width <= height
        val none = Result(Placement.DEFAULT, screens, ViewportTransform.IDENTITY, null)
        if (portrait || controllerVisible || width <= 0f || height <= 0f) return none
        val left = max(0f, insets.left)
        val right = max(0f, insets.right)
        val top = max(0f, insets.top)
        val bottom = max(0f, insets.bottom)
        val railEnd = left + gap + menuWidth + gap
        // Whole-pixel game area [areaLeft, areaRight] right of the rail, so rounding never eats
        // into the gap or the right safe inset.
        val areaLeft = ceil(railEnd)
        val areaRight = floor(width - right)
        val areaWidth = areaRight - areaLeft
        val safeTop = top
        val safeBottom = height - bottom
        val safeHeight = safeBottom - safeTop
        // Degenerate window (tiny split-screen / PiP): no room for a rail next to a usable game
        // area, or not even for the round button. Keep the default layout rather than crushing
        // the game.
        if (areaWidth < menuWidth || safeHeight < menuWidth) return none

        val union = union(screens) ?: Box(areaLeft, safeTop, areaWidth, safeHeight)

        val placement: Placement
        val transform: ViewportTransform
        if (union.minX >= railEnd && union.maxX <= width - right) {
            placement = Placement.LEFT_GUTTER
            transform = ViewportTransform.IDENTITY
        } else {
            placement = Placement.LEFT_RAIL
            val scale = if (union.width <= areaWidth) 1f else floor(areaWidth) / max(union.width, 1f)
            val newWidth = union.width * scale
            val newHeight = union.height * scale
            val x = areaLeft + floor(max(0f, areaWidth - newWidth) / 2f)
            val y = union.midY - newHeight / 2f
            transform = ViewportTransform(scale, x - union.x * scale, y - union.y * scale)
        }
        val placed = screens.map { transform.apply(it) }
        val viewportLeft = union(placed)?.minX ?: areaLeft
        // Centered in the gutter [left, viewportLeft]: ≥ gap from both edges.
        val menuX = (left + viewportLeft) / 2f - menuWidth / 2f
        // Short windows drop the badge and keep only the round button (menuWidth square).
        val compact = safeHeight < menuHeight
        val h = if (compact) menuWidth else menuHeight
        val menuY = ((safeTop + safeBottom) / 2f - h / 2f).coerceIn(safeTop, safeBottom - h)
        return Result(placement, placed, transform, Box(menuX, menuY, menuWidth, h), compact)
    }

    fun union(boxes: List<Box>): Box? {
        if (boxes.isEmpty()) return null
        val l = boxes.minOf { it.minX }
        val t = boxes.minOf { it.minY }
        val r = boxes.maxOf { it.maxX }
        val b = boxes.maxOf { it.maxY }
        return Box(l, t, r - l, b - t)
    }
}
