package app.mooziac.core.touch

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.PixelFormat
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.ComposeView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.lifecycle.ViewModelStoreOwner
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.lifecycle.setViewTreeViewModelStoreOwner
import androidx.savedstate.SavedStateRegistry
import androidx.savedstate.SavedStateRegistryController
import androidx.savedstate.SavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner

/** Everything a MooziTouch shortcut tile can do. The user picks which ones appear in the panel. */
internal enum class MooziTouchAction(val title: String) {
    PREVIOUS("Previous"),
    PLAY_PAUSE("Play / Pause"),
    NEXT("Next"),
    SHUFFLE("Shuffle"),
    REPEAT("Repeat"),
    LIKE("Like"),
    EQUALIZER("Equalizer"),
    SLEEP("Sleep timer"),
    SPEED("Speed"),
    RADIO("Radio"),
    VOL_DOWN("Vol -"),
    VOL_UP("Vol +"),
    MUTE("Mute"),
    OPEN_APP("Open Mooziac");

    companion object {
        val DEFAULTS = listOf(PREVIOUS, PLAY_PAUSE, NEXT, SHUFFLE, REPEAT, LIKE, EQUALIZER, SLEEP)
    }
}

/**
 * MooziTouch: a floating, draggable quick-controls button that sits over every app
 * (needs the "Display over other apps" permission). Tap it for volume, the equalizer
 * and the user's own shortcut tiles.
 */
object MooziTouch {
    /** True while a finger is on a control that scrubs/scrolls (progress, volume, lyrics), so the card must not start moving. */
    @Volatile
    internal var dragBlocked = false

    private const val PREFS = "mooziac_touch"
    private var host: MooziTouchHost? = null

    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun isEnabled(c: Context) = prefs(c).getBoolean("on", false)
    fun canDraw(c: Context) = Settings.canDrawOverlays(c)

    var edgeAlpha by androidx.compose.runtime.mutableFloatStateOf(0.50f)
        private set

    fun edgeOpacity(c: Context): Float {
        val v = prefs(c).getFloat("edge_alpha", 0.50f).coerceIn(0.10f, 1f)
        edgeAlpha = v
        return v
    }

    fun setEdgeOpacity(c: Context, value: Float) {
        val v = value.coerceIn(0.10f, 1f)
        edgeAlpha = v
        prefs(c).edit().putFloat("edge_alpha", v).apply()
    }

    var edgeMode by androidx.compose.runtime.mutableStateOf(false)
        private set

    fun isEdgeMode(c: Context): Boolean {
        val v = prefs(c).getBoolean("edge_mode", false)
        edgeMode = v
        return v
    }

    fun setEdgeMode(c: Context, enabled: Boolean) {
        edgeMode = enabled
        prefs(c).edit().putBoolean("edge_mode", enabled).apply()
        host?.snapToEdge()
    }

    var keepMiniPlayer by androidx.compose.runtime.mutableStateOf(false)
        private set

    fun isKeepMiniPlayer(c: Context): Boolean {
        val v = prefs(c).getBoolean("keep_mini_player", false)
        keepMiniPlayer = v
        return v
    }

    fun setKeepMiniPlayer(c: Context, enabled: Boolean) {
        keepMiniPlayer = enabled
        prefs(c).edit().putBoolean("keep_mini_player", enabled).apply()
        host?.applyMode()
    }

    internal fun savePinnedPosition(c: Context, x: Int, y: Int) {
        prefs(c).edit().putInt("pin_x", x).putInt("pin_y", y).apply()
    }

    internal fun pinnedPosition(c: Context): Pair<Int?, Int?> {
        val p = prefs(c)
        return (if (p.contains("pin_x")) p.getInt("pin_x", 0) else null) to (if (p.contains("pin_y")) p.getInt("pin_y", 0) else null)
    }

    /** When true the button disappears while a Mooziac screen is open (default). */
    fun hideInApp(c: Context) = prefs(c).getBoolean("hide_in_app", true)

    fun setHideInApp(c: Context, hide: Boolean) {
        prefs(c).edit().putBoolean("hide_in_app", hide).apply()
        host?.setHideInApp(hide)
    }

    /** Returns false when the overlay permission is still missing. */
    fun enable(c: Context): Boolean {
        if (!canDraw(c)) return false
        prefs(c).edit().putBoolean("on", true).apply()
        show(c)
        return true
    }

    fun disable(c: Context) {
        prefs(c).edit().putBoolean("on", false).apply()
        hide()
    }

    /** Called on app start: bring the button back if the user had it on. */
    fun restore(c: Context) {
        if (isEnabled(c) && canDraw(c)) Handler(Looper.getMainLooper()).post { show(c) }
    }

    internal fun actions(c: Context): List<MooziTouchAction> {
        val raw = prefs(c).getString("actions", null) ?: return MooziTouchAction.DEFAULTS
        return raw.split(',').mapNotNull { name -> MooziTouchAction.values().firstOrNull { it.name == name } }
    }

    internal fun saveActions(c: Context, list: List<MooziTouchAction>) {
        prefs(c).edit().putString("actions", list.joinToString(",") { it.name }).apply()
    }

    internal fun savePosition(c: Context, x: Int, y: Int) {
        prefs(c).edit().putInt("x", x).putInt("y", y).apply()
    }

    internal fun savedPosition(c: Context): Pair<Int?, Int?> {
        val p = prefs(c)
        return (if (p.contains("x")) p.getInt("x", 0) else null) to (if (p.contains("y")) p.getInt("y", 0) else null)
    }

    private fun show(c: Context) {
        if (host != null) return
        val created = MooziTouchHost(c.applicationContext)
        if (created.attach()) host = created
    }

    private fun hide() {
        host?.detach()
        host = null
    }
}

/** Gives the overlay's ComposeView the lifecycle pieces an Activity would normally provide. */
private class OverlayOwner : LifecycleOwner, SavedStateRegistryOwner, ViewModelStoreOwner {
    private val registry = LifecycleRegistry(this)
    private val savedState = SavedStateRegistryController.create(this)
    override val lifecycle: Lifecycle get() = registry
    override val savedStateRegistry: SavedStateRegistry get() = savedState.savedStateRegistry
    override val viewModelStore = ViewModelStore()

    init {
        savedState.performAttach()
        savedState.performRestore(null)
        registry.handleLifecycleEvent(Lifecycle.Event.ON_CREATE)
        registry.handleLifecycleEvent(Lifecycle.Event.ON_START)
        registry.handleLifecycleEvent(Lifecycle.Event.ON_RESUME)
    }

    fun destroy() {
        registry.handleLifecycleEvent(Lifecycle.Event.ON_PAUSE)
        registry.handleLifecycleEvent(Lifecycle.Event.ON_STOP)
        registry.handleLifecycleEvent(Lifecycle.Event.ON_DESTROY)
        viewModelStore.clear()
    }
}

/**
 * Wraps the overlay's ComposeView so the pinned card can be dragged from anywhere on it.
 * It watches raw screen coordinates (which don't change while the window moves, unlike in-view
 * coordinates) and takes over once the finger travels past the touch slop. Taps and
 * sliders keep working because the card only steals the gesture when the finger isn't on a slider.
 */
private class PinnedDragFrame(ctx: Context, private val host: MooziTouchHost) : android.widget.FrameLayout(ctx) {
    private val slop = android.view.ViewConfiguration.get(ctx).scaledTouchSlop
    private var downX = 0f
    private var downY = 0f
    private var dragging = false

    override fun onInterceptTouchEvent(ev: android.view.MotionEvent): Boolean {
        if (!host.pinned) return false
        when (ev.actionMasked) {
            android.view.MotionEvent.ACTION_DOWN -> {
                downX = ev.rawX
                downY = ev.rawY
                dragging = false
            }
            android.view.MotionEvent.ACTION_MOVE -> {
                if (!dragging && !MooziTouch.dragBlocked && ev.pointerCount == 1 &&
                    kotlin.math.hypot(ev.rawX - downX, ev.rawY - downY) > slop
                ) {
                    dragging = true
                    host.pinnedDragStart()
                    return true
                }
            }
        }
        return dragging
    }

    override fun onTouchEvent(ev: android.view.MotionEvent): Boolean {
        if (!dragging) return false
        when (ev.actionMasked) {
            android.view.MotionEvent.ACTION_MOVE -> host.pinnedDragMove(ev.rawX - downX, ev.rawY - downY)
            android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> {
                dragging = false
                host.pinnedDragEnd()
            }
        }
        return true
    }
}

/** Owns the overlay window: a small bubble that can be dragged, or a full-screen dimmed panel. */
internal class MooziTouchHost(private val ctx: Context) {
    private val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val metrics = ctx.resources.displayMetrics
    private val bubblePx: Int get() = ((if (MooziTouch.edgeMode) 18 else 54) * metrics.density).toInt()
    private val bubbleHeightPx: Int get() = ((if (MooziTouch.edgeMode) 84 else 54) * metrics.density).toInt()
    var isOnLeftEdge by mutableStateOf(false)
        private set
    var isOverTrash by mutableStateOf(false)
        private set
    private var trashView: ComposeView? = null
    private val owner = OverlayOwner()
    private var view: View? = null

    private val params = WindowManager.LayoutParams(
        WindowManager.LayoutParams.WRAP_CONTENT,
        WindowManager.LayoutParams.WRAP_CONTENT,
        WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
            WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
        PixelFormat.TRANSLUCENT,
    ).apply {
        gravity = Gravity.TOP or Gravity.START
        windowAnimations = 0
    }

    var expanded by mutableStateOf(false)
        private set

    /** Pinned mode: the mini player card stays on screen over other apps, no bubble / edge bar. */
    var pinned by mutableStateOf(false)
        private set

    private var bubbleX = 0f
    private var bubbleY = 0f
    private var snapAnimator: ValueAnimator? = null
    private var hideInApp = true
    private var appOpen = false
    private val processObserver = LifecycleEventObserver { _, event ->
        if (event == Lifecycle.Event.ON_START || event == Lifecycle.Event.ON_STOP) {
            appOpen = event == Lifecycle.Event.ON_START
            refreshVisibility()
        }
    }

    private val screenW get() = metrics.widthPixels
    private val screenH get() = metrics.heightPixels

    fun attach(): Boolean {
        MooziTouch.isEdgeMode(ctx)
        MooziTouch.edgeOpacity(ctx)
        MooziTouch.isKeepMiniPlayer(ctx)
        val (savedX, savedY) = MooziTouch.savedPosition(ctx)
        bubbleX = (savedX ?: (screenW - bubblePx)).coerceIn(0, (screenW - bubblePx).coerceAtLeast(0)).toFloat()
        bubbleY = (savedY ?: (screenH * 0.4f).toInt()).coerceIn(0, (screenH - bubbleHeightPx).coerceAtLeast(0)).toFloat()
        isOnLeftEdge = bubbleX + bubblePx / 2f < screenW / 2f
        params.x = bubbleX.toInt()
        params.y = bubbleY.toInt()
        val composeView = ComposeView(ctx).apply {
            setViewTreeLifecycleOwner(owner)
            setViewTreeSavedStateRegistryOwner(owner)
            setViewTreeViewModelStoreOwner(owner)
            setContent { MooziTouchRoot(this@MooziTouchHost) }
        }
        hideInApp = MooziTouch.hideInApp(ctx)
        val container = PinnedDragFrame(ctx, this).apply {
            setViewTreeLifecycleOwner(owner)
            setViewTreeSavedStateRegistryOwner(owner)
            setViewTreeViewModelStoreOwner(owner)
            addView(composeView)
        }
        val added = runCatching { wm.addView(container, params) }.isSuccess
        if (added) {
            view = container
            // Replays the current state, so the button starts hidden if Mooziac is already on screen.
            ProcessLifecycleOwner.get().lifecycle.addObserver(processObserver)
            if (MooziTouch.keepMiniPlayer) enterPinned()
            refreshVisibility()
        } else {
            owner.destroy()
        }
        return added
    }

    fun setHideInApp(hide: Boolean) {
        hideInApp = hide
        refreshVisibility()
    }

    private fun refreshVisibility() {
        val hidden = hideInApp && appOpen
        if (hidden && expanded && !pinned) collapse()
        view?.visibility = if (hidden) View.GONE else View.VISIBLE
    }

    /** Called when the "keep mini player open" setting changes while the overlay is running. */
    fun applyMode() {
        if (MooziTouch.keepMiniPlayer && !pinned) enterPinned()
        else if (!MooziTouch.keepMiniPlayer && pinned) exitPinned()
    }

    private fun enterPinned() {
        snapAnimator?.cancel()
        pinned = true
        expanded = true
        val d = metrics.density
        val (sx, sy) = MooziTouch.pinnedPosition(ctx)
        val w = minOf((340 * d).toInt(), screenW)
        params.flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
            WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
        params.softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
        params.width = WindowManager.LayoutParams.WRAP_CONTENT
        params.height = WindowManager.LayoutParams.WRAP_CONTENT
        params.x = (sx ?: ((screenW - w) / 2)).coerceIn(0, (screenW - w).coerceAtLeast(0))
        params.y = (sy ?: (48 * d).toInt()).coerceIn(0, (screenH - (80 * d).toInt()).coerceAtLeast(0))
        update()
    }

    private fun exitPinned() {
        pinned = false
        collapse()
    }

    /** Lets the keyboard open (search box) only while needed; touches outside still reach other apps. */
    fun setFocusable(focusable: Boolean) {
        if (!pinned) return
        params.flags = if (focusable) {
            params.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()
        } else {
            params.flags or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        }
        update()
    }

    private var dragBaseX = 0
    private var dragBaseY = 0

    fun pinnedDragStart() {
        dragBaseX = params.x
        dragBaseY = params.y
        startDrag()
    }

    /** [dx]/[dy] = finger travel in raw screen pixels since the touch began (stable while the window moves). */
    fun pinnedDragMove(dx: Float, dy: Float) {
        val d = metrics.density
        val v = view ?: return
        val w = v.width.takeIf { it > 0 } ?: (340 * d).toInt()
        val h = v.height.takeIf { it > 0 } ?: (130 * d).toInt()
        val nx = (dragBaseX + dx).coerceIn(0f, (screenW - w).coerceAtLeast(0).toFloat())
        val ny = (dragBaseY + dy).coerceIn(0f, (screenH - h).coerceAtLeast(0).toFloat())
        params.x = nx.toInt()
        params.y = ny.toInt()
        val cx = nx + w / 2f
        isOverTrash = ny + h >= screenH - 48 * d && kotlin.math.abs(cx - screenW / 2f) <= 110 * d
        update()
    }

    fun pinnedDragEnd() {
        val drop = isOverTrash
        hideTrash()
        if (drop) MooziTouch.disable(ctx) else MooziTouch.savePinnedPosition(ctx, params.x, params.y)
    }

    fun detach() {
        ProcessLifecycleOwner.get().lifecycle.removeObserver(processObserver)
        hideTrash()
        snapAnimator?.cancel()
        view?.let { runCatching { wm.removeView(it) } }
        view = null
        owner.destroy()
    }

    private fun update() {
        view?.let { runCatching { wm.updateViewLayout(it, params) } }
    }

    /** Puts the collapsed bar/bubble flush against the nearest screen edge, instantly, with no animation. */
    private fun placeOnEdge() {
        val onLeft = bubbleX + bubblePx / 2f < screenW / 2f
        isOnLeftEdge = onLeft
        bubbleX = if (onLeft) 0f else (screenW - bubblePx).toFloat()
        bubbleY = bubbleY.coerceIn(0f, (screenH - bubbleHeightPx).coerceAtLeast(0).toFloat())
        MooziTouch.savePosition(ctx, bubbleX.toInt(), bubbleY.toInt())
    }

    fun expand() {
        snapAnimator?.cancel()
        // A swipe-out from the bar moves it before opening; settle it on the edge now so it
        // is already in place when the panel closes (no sliding back).
        if (!pinned) placeOnEdge()
        expanded = true
        params.flags = params.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()
        params.softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
        params.width = WindowManager.LayoutParams.MATCH_PARENT
        params.height = WindowManager.LayoutParams.MATCH_PARENT
        params.x = 0
        params.y = 0
        update()
    }

    fun collapse() {
        if (pinned) return
        placeOnEdge()
        expanded = false
        params.flags = params.flags or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        params.width = WindowManager.LayoutParams.WRAP_CONTENT
        params.height = WindowManager.LayoutParams.WRAP_CONTENT
        params.x = bubbleX.toInt()
        params.y = bubbleY.toInt()
        update()
    }

    fun startDrag() {
        if ((expanded && !pinned) || trashView != null) return
        isOverTrash = false
        val tv = ComposeView(ctx).apply {
            setViewTreeLifecycleOwner(owner)
            setViewTreeSavedStateRegistryOwner(owner)
            setViewTreeViewModelStoreOwner(owner)
            setContent { TouchTrashTarget(over = isOverTrash) }
        }
        val sizePx = (72 * metrics.density).toInt()
        val tp = WindowManager.LayoutParams(
            sizePx,
            sizePx,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            y = (36 * metrics.density).toInt()
            windowAnimations = 0
        }
        runCatching { wm.addView(tv, tp); trashView = tv }
    }

    private fun hideTrash() {
        isOverTrash = false
        trashView?.let { runCatching { wm.removeView(it) } }
        trashView = null
    }

    fun moveBy(dx: Float, dy: Float) {
        if (expanded) return
        snapAnimator?.cancel()
        bubbleX = (bubbleX + dx).coerceIn(0f, (screenW - bubblePx).coerceAtLeast(0).toFloat())
        bubbleY = (bubbleY + dy).coerceIn(0f, (screenH - bubbleHeightPx).coerceAtLeast(0).toFloat())
        val cx = bubbleX + bubblePx / 2f
        val cy = bubbleY + bubbleHeightPx / 2f
        isOverTrash = cy >= screenH - 130 * metrics.density && kotlin.math.abs(cx - screenW / 2f) <= 72 * metrics.density
        params.x = bubbleX.toInt()
        params.y = bubbleY.toInt()
        update()
    }

    /** Jump to the nearest screen edge (no animation), or close if dropped into the trash bin. */
    fun snapToEdge() {
        val drop = isOverTrash
        hideTrash()
        if (drop) {
            MooziTouch.disable(ctx)
            return
        }
        if (expanded) return
        snapAnimator?.cancel()
        snapAnimator = null
        val onLeft = bubbleX + bubblePx / 2f < screenW / 2f
        isOnLeftEdge = onLeft
        bubbleX = if (onLeft) 0f else (screenW - bubblePx).toFloat()
        params.x = bubbleX.toInt()
        update()
        MooziTouch.savePosition(ctx, bubbleX.toInt(), bubbleY.toInt())
    }
}
