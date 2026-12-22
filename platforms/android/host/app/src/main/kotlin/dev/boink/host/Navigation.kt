// The container of the native stack on Android (docs/MOBILE_NAVIGATION_DESIGN.md 3.3, 6.4): Navigation 3 `NavDisplay`
// shows the live screens of the mirror (O1) and owns no stack. The host rules are in Nav.kt (`Screens`); this file only
// drives the container, the bar, the Back, the focus and the pane title.
package dev.boink.host

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import android.view.WindowManager
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LargeTopAppBar
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavEntryDecorator
import androidx.navigation3.runtime.rememberSaveableStateHolderNavEntryDecorator
import androidx.navigation3.ui.NavDisplay
import androidx.navigationevent.NavigationEventTransitionState
import androidx.navigationevent.compose.LocalNavigationEventDispatcherOwner
import java.util.WeakHashMap

/**
 * O5 for each Back (a gesture, the Back key, the Activity callback): the screen on top when the Back started. The completed
 * Back goes to the router only while that screen is still on top.
 */
class StackBack(private val host: Host) {
    private var owner: NodeKey? = null
    private var going = false

    /** A Back gesture started (the first call of a gesture counts). */
    fun started() {
        if (going) return
        going = true
        owner = host.gestureStart()
    }

    /** The gesture was cancelled: no Roc call (O3). */
    fun cancelled() {
        going = false
        owner = null
    }

    /** The Back completed. True: the host took it (it sent it, or O5 dropped it). False: the system takes it, and the app leaves. */
    fun completed(): Boolean {
        // GP4 (A2): a dialog that shows takes the Back first (its own window takes it too).
        if (host.dialogBack()) {
            cancelled()
            return true
        }
        val began = going
        val k = if (began) owner else host.gestureStart()
        cancelled()
        // No stack (a router without the stack form): one entry back, as NV3 does it.
        if (host.screens.live().isEmpty()) return host.systemBack()
        if (k != null) {
            host.gestureEnd(k)
            return true
        }
        // Nothing was under the top screen when the gesture started. A screen that came during it is not popped (O5).
        // NV11: at the root of a tab that is not the first, the Back of the router selects the first tab.
        return if (began && host.screens.live().size > 1) host.back != 0 else host.systemBack()
    }
}

private val backs = WeakHashMap<Host, StackBack>()

/** The one Back owner of the session: the Activity and the container share it. */
val Host.stackBack: StackBack get() = backs.getOrPut(this) { StackBack(this) }

/** The content key of a screen: a String, so the saved state of the entry lives through a rotation. */
private fun contentKey(n: Node) = "${n.id}:${n.generation}"

private fun nodeKey(contentKey: Any): NodeKey? {
    val s = contentKey as? String ?: return null
    val c = s.indexOf(':')
    if (c < 0) return null
    return NodeKey(s.substring(0, c).toIntOrNull() ?: return null, s.substring(c + 1).toLongOrNull() ?: return null)
}

/** What the container remembers between two compositions: the last list of screens, and the screens that came by a replace. */
private class Shown {
    var keys: List<NodeKey> = emptyList()
    val quiet = HashSet<String>()
    var pushes = 0
}

/** A replace has no transition (6.4). */
private val NO_TRANSITION = NavDisplay.transitionSpec { EnterTransition.None togetherWith ExitTransition.None }

/** `<stack>`: Navigation 3 shows its live screens; Back, the gesture and the end of each pop come back to the host. */
@Composable
internal fun StackView(host: Host, n: Node, mod: Modifier) {
    val back = host.stackBack
    val activity = LocalActivity.current
    // M1: the stack, then one sheet or cover for each next group.
    val groups = host.screens.groups().filter { g -> g.first().up === n }.map { g -> g.map { it as Node } }
    // From now an exit `screen` waits for the container (O6). Its transitions take longer with a larger duration scale.
    DisposableEffect(host) {
        val scale = (host.player as? ComposePlayer)?.scale ?: 1f
        val container = host.screens.attach((Screens.TRANSITION_MS * maxOf(scale, 1f)).toLong())
        // A finished Activity can go after the next one showed the stack: its detach must not end the new container.
        onDispose { host.screens.detach(container) }
    }
    GestureStart(back)
    val leave = { if (!back.completed()) activity?.moveTaskToBack(true) }
    groups.firstOrNull()?.let { GroupView(host, it, mod, leave) }
    ModalsView(host, n, groups.drop(1), leave)
    // Innermost: while a leave guard holds the Back, the container shows no preview and the app asks its question.
    BackHandler(enabled = host.back == 2) { leave() }
}

/**
 * NV11: `<tabs>`: the stack of the selected tab over a Material navigation bar, one item for each `tab` (the icon of its `image`
 * child and its title). A tap selects the tab through the router (T3): the tree tells which tab shows. The saved state of each
 * tab (scroll, the state of its entries) lives while another tab shows.
 */
@Composable
internal fun TabsView(host: Host, n: Node, mod: Modifier) {
    val tabs = n.kids.filter { it.tag == Screens.TAB }
    val selected = tabs.indexOfFirst { it.attr(Screens.SELECTED) != null }
    val holder = rememberSaveableStateHolder()
    Column(mod) {
        Box(Modifier.weight(1f).fillMaxWidth()) {
            tabs.getOrNull(selected)?.let { t ->
                key(t.key) {
                    holder.SaveableStateProvider("tab:${t.id}:${t.generation}") {
                        t.kids.firstOrNull { it.tag == Screens.STACK }?.let { s -> StackView(host, s, Modifier.fillMaxSize()) }
                    }
                }
            }
        }
        NavigationBar(windowInsets = WindowInsets(0, 0, 0, 0)) {
            for ((k, t) in tabs.withIndex()) {
                NavigationBarItem(
                    selected = k == selected,
                    onClick = { host.selectTab(k) },
                    icon = { t.kids.firstOrNull { it.tag == "image" }?.let { AssetImage(it, Modifier, tint = true) } },
                    label = { Text(t.attr("title") ?: "", maxLines = 1, overflow = TextOverflow.Ellipsis) },
                )
            }
        }
    }
}

/**
 * `<image asset="name">`: the drawable `name` of the app, else the Material symbol of that name (or of that SF Symbol name) that
 * the host has (SYMBOLS), else nothing. With [tint] (a tab icon) the image takes the color of its place, as an icon.
 */
@Composable
internal fun AssetImage(n: Node, mod: Modifier, tint: Boolean = false) {
    val name = n.attr("asset") ?: return
    NamedImage(name, n.attr("aria-label"), mod, tint)
}

/** The image of an asset name; also the placeholder of a remote image (Images.kt). */
@Composable
internal fun NamedImage(name: String, label: String?, mod: Modifier, tint: Boolean = false) {
    val ctx = LocalContext.current
    @Suppress("DiscouragedApi")
    val id = remember(name) { ctx.resources.getIdentifier(name, "drawable", ctx.packageName) }
    when {
        id != 0 && tint -> Icon(painterResource(id), label, mod)
        id != 0 -> androidx.compose.foundation.Image(painterResource(id), label, mod)
        else -> SYMBOLS[name]?.let { Icon(it, label, mod) }
    }
}

private fun symbol(name: String, d: String): Pair<String, ImageVector> =
    name to ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f).addPath(addPathNodes(d), fill = SolidColor(Color.Black)).build()

/** The mark of a remote image that did not load (Material "broken_image", Apache-2.0). */
internal val BROKEN_IMAGE: ImageVector by lazy {
    symbol("broken_image", "M21,5v6.59l-3,-3.01 -4,4.01 -4,-4 -4,4 -3,-3.01L3,5c0,-1.1 0.9,-2 2,-2h14c1.1,0 2,0.9 2,2zM18,11.42l3,3.01L21,19c0,1.1 -0.9,2 -2,2L5,21c-1.1,0 -2,-0.9 -2,-2v-6.58l3,2.99 4,-4 4,4 4,-3.99z").second
}

/**
 * The Material symbols of the host for an `image` with no drawable of its name (Material Icons, Apache-2.0), by the Material
 * name and by the name of the same SF Symbol (`ALIASES`), so one name serves iOS and Android.
 */
private val SYMBOLS: Map<String, ImageVector> by lazy { MATERIAL + ALIASES.mapNotNull { (sf, m) -> MATERIAL[m]?.let { sf to it } } }

private val ALIASES = mapOf(
    "house" to "home", "person" to "person", "magnifyingglass" to "search", "heart" to "favorite", "star" to "star",
    "list.bullet" to "list", "plus" to "add", "info.circle" to "info", "bell" to "notifications", "gearshape" to "settings",
)

private val MATERIAL: Map<String, ImageVector> = mapOf(
    symbol("home", "M10,20v-6h4v6h5v-8h3L12,3 2,12h3v8z"),
    symbol("person", "M12,12c2.21,0 4,-1.79 4,-4s-1.79,-4 -4,-4 -4,1.79 -4,4 1.79,4 4,4zM12,14c-2.67,0 -8,1.34 -8,4v2h16v-2c0,-2.66 -5.33,-4 -8,-4z"),
    symbol("search", "M15.5,14h-0.79l-0.28,-0.27C15.41,12.59 16,11.11 16,9.5 16,5.91 13.09,3 9.5,3S3,5.91 3,9.5 5.91,16 9.5,16c1.61,0 3.09,-0.59 4.23,-1.57l0.27,0.28v0.79l5,4.99L20.49,19l-4.99,-5zM9.5,14C7.01,14 5,11.99 5,9.5S7.01,5 9.5,5 14,7.01 14,9.5 11.99,14 9.5,14z"),
    symbol("favorite", "M12,21.35l-1.45,-1.32C5.4,15.36 2,12.28 2,8.5 2,5.42 4.42,3 7.5,3c1.74,0 3.41,0.81 4.5,2.09C13.09,3.81 14.76,3 16.5,3 19.58,3 22,5.42 22,8.5c0,3.78 -3.4,6.86 -8.55,11.54L12,21.35z"),
    symbol("star", "M12,17.27L18.18,21l-1.64,-7.03L22,9.24l-7.19,-0.61L12,2 9.19,8.63 2,9.24l5.46,4.73L5.82,21z"),
    symbol("list", "M3,13h2v-2L3,11v2zM3,17h2v-2L3,15v2zM3,9h2L5,7L3,7v2zM7,13h14v-2L7,11v2zM7,17h14v-2L7,15v2zM7,7v2h14L21,7L7,7z"),
    symbol("add", "M19,13h-6v6h-2v-6L5,13v-2h6L11,5h2v6h6v2z"),
    symbol("info", "M12,2C6.48,2 2,6.48 2,12s4.48,10 10,10 10,-4.48 10,-10S17.52,2 12,2zM13,17h-2v-6h2v6zM13,9h-2L11,7h2v2z"),
    symbol("notifications", "M12,22c1.1,0 2,-0.9 2,-2h-4c0,1.1 0.89,2 2,2zM18,16v-5c0,-3.07 -1.64,-5.64 -4.5,-6.32L13.5,4c0,-0.83 -0.67,-1.5 -1.5,-1.5s-1.5,0.67 -1.5,1.5v0.68C7.63,5.36 6,7.92 6,11v5l-2,2v1h16v-1l-2,-2z"),
    symbol("settings", "M19.14,12.94c0.04,-0.3 0.06,-0.61 0.06,-0.94 0,-0.32 -0.02,-0.64 -0.07,-0.94l2.03,-1.58c0.18,-0.14 0.23,-0.41 0.12,-0.61l-1.92,-3.32c-0.12,-0.22 -0.37,-0.29 -0.59,-0.22l-2.39,0.96c-0.5,-0.38 -1.03,-0.7 -1.62,-0.94L14.4,2.81c-0.04,-0.24 -0.24,-0.41 -0.48,-0.41h-3.84c-0.24,0 -0.43,0.17 -0.47,0.41L9.25,5.35C8.66,5.59 8.12,5.92 7.63,6.29L5.24,5.33c-0.22,-0.08 -0.47,0 -0.59,0.22L2.74,8.87C2.62,9.08 2.66,9.34 2.86,9.48l2.03,1.58C4.84,11.36 4.8,11.69 4.8,12s0.02,0.64 0.07,0.94l-2.03,1.58c-0.18,0.14 -0.23,0.41 -0.12,0.61l1.92,3.32c0.12,0.22 0.37,0.29 0.59,0.22l2.39,-0.96c0.5,0.38 1.03,0.7 1.62,0.94l0.36,2.54c0.05,0.24 0.24,0.41 0.48,0.41h3.84c0.24,0 0.44,-0.17 0.47,-0.41l0.36,-2.54c0.59,-0.24 1.13,-0.56 1.62,-0.94l2.39,0.96c0.22,0.08 0.47,0 0.59,-0.22l1.92,-3.32c0.12,-0.22 0.07,-0.47 -0.12,-0.61L19.14,12.94zM12,15.6c-1.98,0 -3.6,-1.62 -3.6,-3.6s1.62,-3.6 3.6,-3.6 3.6,1.62 3.6,3.6S13.98,15.6 12,15.6z"),
)

/** O5: the start of a gesture names the screen that it belongs to; the start also takes the focus. A sheet or a cover is a window with its own dispatcher. */
@Composable
private fun GestureStart(back: StackBack) {
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val dispatcher = LocalNavigationEventDispatcherOwner.current?.navigationEventDispatcher
    LaunchedEffect(dispatcher) {
        dispatcher?.transitionState?.collect { s ->
            if (s is NavigationEventTransitionState.InProgress) {
                back.started()
                focus.clearFocus(force = true)
                keyboard?.hide()
            }
        }
    }
}

/** One stack of screens in a `NavDisplay`: the stack itself, or the stack in a sheet or a cover (M1). */
@Composable
private fun GroupView(host: Host, screens: List<Node>, mod: Modifier, leave: () -> Unit) {
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val shown = remember { Shown() }
    val keys = screens.map { it.key }
    if (keys != shown.keys) {
        val old = shown.keys
        val top = keys.lastOrNull()
        if (top != null && old.isNotEmpty() && top !in old) {
            // A replace: the same number of screens, and the top one is new.
            if (keys.size == old.size && old.last() !in keys) shown.quiet.add(contentKey(screens.last()))
            shown.pushes += 1
        }
        shown.keys = keys
    }
    // 6.4: a push takes the focus and closes the keyboard; the Back does not open it again. The text and the caret stay in the host.
    LaunchedEffect(shown.pushes) {
        if (shown.pushes > 0) {
            focus.clearFocus(force = true)
            keyboard?.hide()
        }
    }
    if (screens.isEmpty()) return
    val ended = remember(host) { NavEntryDecorator<Node>(onPop = { k -> nodeKey(k)?.let(host.screens::ended) }) { it.Content() } }
    NavDisplay(
        backStack = screens,
        modifier = mod,
        onBack = leave,
        entryDecorators = listOf(rememberSaveableStateHolderNavEntryDecorator(), ended),
        entryProvider = { s ->
            val ck = contentKey(s)
            NavEntry(s, contentKey = ck, metadata = if (ck in shown.quiet) NO_TRANSITION else emptyMap()) { ScreenView(host, it) }
        },
    )
}

/** A sheet or a cover that shows, or that runs its hide transition (M4). [screens]: its group, as last seen live. */
private class Modal(val key: NodeKey, val present: String) {
    var screens: List<Node> = emptyList()
    // Set in the composition of the stack; the sheet's state reads it in a later call.
    var closing = false
    var done = false
}

/** The sheets and covers of [stack] (M1), and those that still run their hide transition (M4), in order: each is a window over the one before. */
@Composable
private fun ModalsView(host: Host, stack: Node, groups: List<List<Node>>, leave: () -> Unit) {
    val known = remember(stack) { LinkedHashMap<NodeKey, Modal>() }
    // A finished hide composes the stack again, so the window goes.
    var gone by remember(stack) { mutableIntStateOf(0) }
    if (gone < 0) return
    val live = groups.associateBy { it.first().key }
    for (g in groups) known.getOrPut(g.first().key) { Modal(g.first().key, host.screens.present(g.first())) }.screens = g
    for (m in known.values.toList()) {
        if (m.done) known.remove(m.key) else if (m.key !in live) m.closing = true
    }
    // M4: the end of the hide: `ended` for each screen of the group, then the window goes.
    val finish = { m: Modal ->
        if (!m.done) {
            m.done = true
            for (k in m.screens) host.screens.ended(k.key)
            gone += 1
        }
    }
    for (m in known.values.filter { !it.done }) {
        key(m.key) {
            // The screens are a parameter: the window's content is composed again when they change.
            if (m.present == COVER) CoverView(host, m, m.screens, m.closing, leave, finish) else SheetView(host, m, m.screens, m.closing, leave, finish)
        }
    }
}

/** A sheet (`sheet`, `half-sheet`): Material's modal bottom sheet. A drag down or a tap on the scrim is a close (M2); a guard keeps it open. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SheetView(host: Host, m: Modal, screens: List<Node>, closing: Boolean, leave: () -> Unit, finish: (Modal) -> Unit) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = m.present != HALF_SHEET) { v ->
        // M2: the router decides. The close runs in this call; a held Back keeps the sheet.
        v != SheetValue.Hidden || m.closing || host.closeModal(m.key)
    }
    LaunchedEffect(closing) {
        if (closing) {
            state.hide()
            finish(m)
        }
    }
    ModalBottomSheet(
        onDismissRequest = { finish(m) },
        sheetState = state,
        properties = ModalBottomSheetProperties(shouldDismissOnBackPress = false),
    ) {
        GestureStart(host.stackBack)
        // The Back of the sheet's window: the screen on top pops, as in the stack (O5).
        BackHandler(enabled = !closing) { leave() }
        GroupView(host, screens, Modifier.fillMaxWidth(), leave)
        BackHandler(enabled = host.back == 2 && !closing) { leave() }
    }
}

/** A cover: a window over all, its stack slides in from the bottom and out again. No drag closes it. */
@Composable
private fun CoverView(host: Host, m: Modal, screens: List<Node>, closing: Boolean, leave: () -> Unit, finish: (Modal) -> Unit) {
    Dialog(onDismissRequest = {}, properties = DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false, usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val window = (LocalView.current.parent as? DialogWindowProvider)?.window
        SideEffect {
            window?.setWindowAnimations(0)
            window?.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
        }
        val reduced = host.reducedMotion
        val y = remember { Animatable(1f) }
        LaunchedEffect(closing) {
            if (closing) {
                if (reduced) y.snapTo(1f) else y.animateTo(1f, tween(COVER_MS))
                finish(m)
            } else if (reduced) y.snapTo(0f) else y.animateTo(0f, tween(COVER_MS))
        }
        GestureStart(host.stackBack)
        BackHandler(enabled = !closing) { leave() }
        Surface(Modifier.fillMaxSize().graphicsLayer { translationY = y.value * size.height }) {
            Column(Modifier.safeDrawingPadding()) { GroupView(host, screens, Modifier.fillMaxSize(), leave) }
        }
        BackHandler(enabled = host.back == 2 && !closing) { leave() }
    }
}

private const val COVER = "cover"
private const val HALF_SHEET = "half-sheet"

/** The slide of a cover, as the Material full-screen dialog. */
private const val COVER_MS = 300

/** The nodes of a screen's own page: not in a nested stack, not in a list. */
private fun walk(n: Node, each: (Node) -> Unit) {
    for (k in n.kids) {
        each(k)
        if (k.tag != Screens.STACK && k.tag != "list") walk(k, each)
    }
}

/** The text of the last mounted `<boink:title>` of the screen [n], or "". */
private fun titleOf(host: Host, n: Node): String {
    var t = ""
    walk(n) { k ->
        if (k.kind == Wire.SUB_NODE && k.name == "title" && !k.inert) {
            host.mirror.subs.entries.firstOrNull { it.key.first == k.block && it.value.first == "title" }?.let { t = it.value.second }
        }
    }
    return t
}

/** The first `<bar>` of the screen [n] that does not leave. */
private fun barOf(n: Node): Node? {
    var b: Node? = null
    walk(n) { k -> if (b == null && k.tag == "bar" && !k.inert) b = k }
    return b
}

/** One screen: the bar (the title, the Back arrow, the bar buttons), then the page. Covered and leaving screens take no input (O7). */
@Composable
internal fun ScreenView(host: Host, n: Node) {
    val title = titleOf(host, n)
    val bar = barOf(n)
    val first = n.parent?.kids?.firstOrNull { it.tag == Screens.SCREEN } === n
    // NV8: the first screen of a sheet or a cover has a close in place of the Back arrow; a cover always has its bar.
    val modal = !first && host.screens.present(n) != Screens.PUSH
    DisposableEffect(n) {
        Probe.shown(n, true)
        onDispose { Probe.shown(n, false) }
    }
    var mod = Modifier.fillMaxSize()
    if (title.isNotEmpty()) mod = mod.semantics { paneTitle = title }
    if (n.leaving) mod = mod.leaving()
    Surface(mod) {
        Column(Modifier.fillMaxSize()) {
            val buttons = bar?.kids?.filter { it.kind == Wire.ELEMENT } ?: emptyList()
            val cover = modal && host.screens.present(n) == COVER
            if (bar?.prop("hidden") != true && (title.isNotEmpty() || (!first && !modal) || cover || buttons.isNotEmpty())) {
                Bar(host, n, title, if (first) null else n, buttons, bar?.prop("size") == "large", modal)
            }
            Column(Modifier.weight(1f).fillMaxWidth()) { ColumnKids(host, n) }
        }
    }
}

/** The bar of a screen: Material's top app bar. The safe area is taken at the root (Views.kt), so the bar has no insets. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Bar(host: Host, screen: Node, title: String, up: Node?, buttons: List<Node>, large: Boolean, close: Boolean) {
    val text: @Composable () -> Unit = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) }
    // The Back of the bar belongs to its own screen (O5): pressed while another screen is on top, it does nothing.
    val arrow: @Composable () -> Unit = {
        if (up != null) IconButton({ host.gestureEnd(screen.key) }) { if (close) Icon(CLOSE, "Close") else Icon(ARROW_BACK, "Navigate up") }
    }
    val actions: @Composable RowScope.() -> Unit = {
        for (b in buttons) {
            if (b.tag == "button" && b.attr("variant") == null) {
                TextButton({ press(host, b) }, Modifier.focus(host, b), b.prop("enabled") != false) { Text(textOf(b)) }
            } else NodeView(host, b)
        }
    }
    if (large) LargeTopAppBar(text, navigationIcon = arrow, actions = actions, windowInsets = WindowInsets(0, 0, 0, 0))
    else TopAppBar(text, navigationIcon = arrow, actions = actions, windowInsets = WindowInsets(0, 0, 0, 0))
}

/** The arrow of the Back of the bar: the shape of Material Symbols `arrow_back` (Apache-2.0); it turns in a right-to-left layout. */
private val ARROW_BACK: ImageVector = ImageVector.Builder("ArrowBack", 24.dp, 24.dp, 24f, 24f, autoMirror = true)
    .addPath(addPathNodes("M20,11H7.83l5.59,-5.59L12,4l-8,8 8,8 1.41,-1.41L7.83,13H20v-2z"), fill = SolidColor(Color.Black))
    .build()

/** The close of a sheet or a cover: the shape of Material Symbols `close` (Apache-2.0). */
private val CLOSE: ImageVector = ImageVector.Builder("Close", 24.dp, 24.dp, 24f, 24f)
    .addPath(addPathNodes("M19,6.41L17.59,5 12,10.59 6.41,5 5,6.41 10.59,12 5,17.59 6.41,19 12,13.41 17.59,19 19,17.59 13.41,12z"), fill = SolidColor(Color.Black))
    .build()
