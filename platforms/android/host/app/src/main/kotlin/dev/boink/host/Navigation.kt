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
import androidx.compose.foundation.layout.Column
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
        return if (began) host.back != 0 else host.systemBack()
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
