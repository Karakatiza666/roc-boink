// The Compose factory of the V1 vocabulary (A1-SPEC.md 2.2): one composable per mirror node, keyed by identity.
package dev.boink.host

import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ElevatedButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onInterceptKeyBeforeSoftKeyboard
import androidx.compose.ui.input.key.type
import android.view.KeyCharacterMap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** The screen: the default palette for the system mode, then the root's children. */
@Composable
fun BoinkRoot(host: Host) {
    val dark = isSystemInDarkTheme()
    CompositionLocalProvider(LocalBoinkDark provides dark) {
        MaterialTheme(colorScheme = boinkScheme(dark, Wire.PALETTE_DEFAULT)) {
            // The space around the page has the `palette` of the page.
            val page = host.mirror.root.kids.singleOrNull { it.seen }
            val screen = @Composable {
                Surface(Modifier.fillMaxSize()) {
                    // Edge to edge (targetSdk 35+): keep content out of the system bars, cutouts and the keyboard.
                    Column(Modifier.windowInsetsPadding(safeInsets())) { ColumnKids(host, host.mirror.root) }
                }
            }
            if (page == null) screen() else PaletteScope(page, screen)
        }
    }
}

/** [place] is what the row or column around the node gives it (`Modifier.weight`). */
@Composable
fun NodeView(host: Host, n: Node, place: Modifier = Modifier) {
    when (n.kind) {
        Wire.ELEMENT -> Element(host, n, place)
        Wire.TEXT_NODE, Wire.HOLE_TEXT -> Text(n.name, place)
        else -> {} // anchors and subscriptions have no view
    }
}

/** The node has a view; an anchor has none. */
private val Node.seen get() = kind == Wire.ELEMENT || kind == Wire.TEXT_NODE || kind == Wire.HOLE_TEXT

private fun fills(n: Node, axis: String) = n.kind == Wire.ELEMENT && Props.length(n.prop(axis)) == Props.Fill

/** False in an item of a list or in a `scroll`: the height there has no limit, and `fill` is `wrap`. */
private fun heightHasLimit(n: Node): Boolean {
    var p: Node? = n
    while (p != null && p.tag != "list" && p.tag != "scroll") {
        val h = Props.length(p.prop("height"))
        if (h is Props.Fixed || h is Props.AtMost) return true
        p = p.parent
    }
    return p == null
}

private fun spotOf(host: Host, n: Node): Spot? = (host.player as? ComposePlayer)?.spot(n.key)

/** A child of a column or a row: its place goes to the player, for a FLIP and for an exit out of the flow. */
private fun Modifier.spot(host: Host, n: Node): Modifier = spotOf(host, n)?.let { s -> onPlaced(s::placed) } ?: this

/** A child that left the flow: no room in the parent, and the place and the size that it had. Its content is the same node of the same parent, so it keeps its state. */
private fun Modifier.pinned(pin: IntRect): Modifier = layout { m, _ ->
    val p = m.measure(Constraints.fixed(pin.width, pin.height))
    layout(0, 0) { coordinates?.let { p.place(pin.topLeft - placeOf(it)) } }
}

/**
 * The children of a column or a row. [fill] gives the modifier of a child that shares the room, [gap] the space between two
 * children while one of them is out of the flow: the arrangement of Compose would give the space to that one too.
 */
@Composable
private fun Kids(host: Host, n: Node, gap: Dp, spacer: (Dp) -> Modifier, fill: (Node) -> Modifier) {
    val room = if (gap > 0.dp) n.kids.filter { it.seen && spotOf(host, it)?.pin == null }.toSet() else emptySet()
    val first = room.firstOrNull()
    ForEachChild(n) { k ->
        if (!k.seen) return@ForEachChild
        val pin = spotOf(host, k)?.pin
        if (k in room && k !== first) Spacer(spacer(gap))
        NodeView(host, k, (if (pin != null) Modifier.pinned(pin) else fill(k)).spot(host, k))
    }
}

/** A child of [n] left the flow. */
private fun loose(host: Host, n: Node) = n.kids.any { it.seen && spotOf(host, it)?.pin != null }

/** The children of a column: those with `height={Fill}` share the room that the others leave. */
@Composable
internal fun ColumnScope.ColumnKids(host: Host, n: Node, gap: Dp = 0.dp) =
    Kids(host, n, gap, { Modifier.height(it) }) {
        when {
            !heightHasLimit(n) -> Modifier
            fills(it, "height") || it.tag == Screens.STACK -> Modifier.weight(1f)
            // A `scroll` takes what the others leave, so the children after it stay on the screen.
            it.tag == "scroll" && it.prop("height") == null -> Modifier.weight(1f, fill = false)
            else -> Modifier
        }
    }

/** No touch and no accessibility for the whole subtree of a leaving node (6.4). Its look does not change. */
internal fun Modifier.leaving(): Modifier = clearAndSetSemantics {}.pointerInput(Unit) {
    awaitPointerEventScope { while (true) awaitPointerEvent(PointerEventPass.Initial).changes.forEach { it.consume() } }
}

/** A control in a leaving subtree or in a covered screen (O7) takes no focus, and one that has the focus loses it. */
internal fun Modifier.focus(host: Host, n: Node): Modifier = if (n.inert || host.screens.blocked(n)) focusProperties { canFocus = false } else this

/** The layers of the player, read when the node is drawn: no composition and no layout for a frame. */
private fun Modifier.played(host: Host, n: Node): Modifier {
    val player = host.player as? ComposePlayer ?: return this
    if (!n.animated) return this
    val layers = player.layers(n.key)
    val v = FloatArray(6)
    return graphicsLayer {
        player.draw(layers, v)
        Probe.drawn(n, v)
        alpha = v[0].coerceIn(0f, 1f)
        translationX = v[1] * density
        translationY = v[2] * density
        scaleX = v[3]
        scaleY = v[4]
        rotationZ = v[5]
    }
}

/**
 * An item with `animate:` (FLIP): its place in the parent goes to the player, which gives the offset that is left of its
 * moves. The outermost modifier: here the place is the one that the parent gave, with no layer of the item in it.
 */
private fun Modifier.moved(host: Host, n: Node): Modifier {
    val player = host.player as? ComposePlayer ?: return this
    if (!n.moves) return this
    val layers = player.layers(n.key)
    return layout { m, limits ->
        val p = m.measure(limits)
        layout(p.width, p.height) {
            // Only for a FLIP: after a read of the coordinates, Compose lays the item out again for each change of its layer.
            player.placed(n.key, layers)
            // A new lambda for each placement, so it runs now: no frame has the new place with the old offset.
            p.placeWithLayer(0, 0) {
                translationX = player.offset(layers, 0)
                translationY = player.offset(layers, 1)
                Probe.moved(n, translationX, translationY)
            }
        }
    }
}

/** The move of an item, the input of a leaving node, size, accessibility name, then the layers of the player. */
private fun Modifier.common(host: Host, n: Node): Modifier {
    var m = moved(host, n)
    if (n.leaving) m = m.leaving()
    m = when (val w = Props.length(n.prop("width"))) {
        Props.Fill -> m.fillMaxWidth()
        is Props.Fixed -> m.width(w.dp.toInt().dp)
        is Props.AtLeast -> m.widthIn(min = w.dp.toInt().dp)
        is Props.AtMost -> m.widthIn(max = w.dp.toInt().dp)
        Props.Wrap -> m
    }
    m = when (val h = Props.length(n.prop("height"))) {
        Props.Fill -> m.fillMaxHeight()
        is Props.Fixed -> m.height(h.dp.toInt().dp)
        is Props.AtLeast -> m.heightIn(min = h.dp.toInt().dp)
        is Props.AtMost -> m.heightIn(max = h.dp.toInt().dp)
        Props.Wrap -> m
    }
    n.attr("aria-label")?.takeIf { it.isNotEmpty() }?.let { label -> m = m.semantics { contentDescription = label } }
    (n.prop("data-control") as Long?)?.let { button -> Session.devices?.let { m = m.then(it.control(button.toInt())) } }
    return m.played(host, n)
}

private fun Modifier.insets(n: Node): Modifier = Props.insets(n.prop("padding")).let { padding(it.start.toInt().dp, it.top.toInt().dp, it.end.toInt().dp, it.bottom.toInt().dp) }

/** `fill` and `radius`. A finger on a filled element does not reach what is under it in an `overlay`. */
@Composable
private fun Modifier.filled(n: Node): Modifier {
    val color = ink(Props.ink(n.prop("fill"))) ?: return this
    val radius = ((n.prop("radius") as Long?) ?: 0L).toInt().dp
    // Compose gives a finger only to the topmost sibling that has a pointer input, also when that one does nothing with it.
    return pointerInput(Unit) {}.background(color, RoundedCornerShape(radius))
}

private fun spacing(n: Node) = ((n.prop("spacing") as Long?) ?: 0L).toInt().dp

private fun columnAlign(n: Node): Alignment.Horizontal = when (n.prop("align")) {
    "center" -> Alignment.CenterHorizontally
    "end" -> Alignment.End
    else -> Alignment.Start
}

private fun anchor(n: Node): Alignment = when (n.prop("anchor")) {
    "top" -> Alignment.TopCenter
    "top-end" -> Alignment.TopEnd
    "start" -> Alignment.CenterStart
    "center" -> Alignment.Center
    "end" -> Alignment.CenterEnd
    "bottom-start" -> Alignment.BottomStart
    "bottom" -> Alignment.BottomCenter
    "bottom-end" -> Alignment.BottomEnd
    else -> Alignment.TopStart
}

/** `overlay`: the first child gives the size, or fills the size that the element has. The box of the others has no pointer input, so a finger beside them is on the first child. */
@Composable
private fun OverlayView(host: Host, n: Node, mod: Modifier) = Box(mod, propagateMinConstraints = true) {
    val under = n.kids.firstOrNull { it.seen } ?: return@Box
    key(under.key) { NodeView(host, under) }
    Box(Modifier.matchParentSize().insets(n)) {
        ForEachChild(n) { if (it.seen && it !== under) NodeView(host, it, Modifier.align(anchor(it))) }
    }
}

/** The keyboard of a `text-field`: `keyboard` and `secure`. */
private fun keyboard(n: Node, secure: Boolean): KeyboardOptions {
    val type = when (n.prop("keyboard")) {
        "number" -> if (secure) KeyboardType.NumberPassword else KeyboardType.Number
        "decimal" -> KeyboardType.Decimal
        "email" -> KeyboardType.Email
        "phone" -> KeyboardType.Phone
        "url" -> KeyboardType.Uri
        else -> if (secure) KeyboardType.Password else return KeyboardOptions.Default
    }
    return KeyboardOptions(keyboardType = type, autoCorrectEnabled = false)
}

/** What autofill may put in a `text-field` with the `autofill` word [word]. */
private fun contentTypeOf(word: Any?): ContentType? = when (word) {
    "username" -> ContentType.Username
    "password" -> ContentType.Password
    "new-password" -> ContentType.NewPassword
    "one-time-code" -> ContentType.SmsOtpCode
    "email" -> ContentType.EmailAddress
    "name" -> ContentType.PersonFullName
    "phone" -> ContentType.PhoneNumber
    else -> null
}

/** The joined text of a node's text children. */
internal fun textOf(n: Node): String = n.kids.filter { it.kind == Wire.TEXT_NODE || it.kind == Wire.HOLE_TEXT }.joinToString("") { it.name }

private fun enabled(n: Node) = n.prop("enabled") != false

/** A `scroll` around the views that are composed: its state and the layout of its box. */
private class ScrollBox(val key: NodeKey, val state: ScrollState, val up: ScrollBox?) {
    var box: LayoutCoordinates? = null
}

private val LocalScrollBox = compositionLocalOf<ScrollBox?> { null }

/** `ctx.scroll_to!` for this node: after its layout, its `scroll` moves so that it shows as `align` says. */
@Composable
private fun Modifier.revealed(n: Node): Modifier {
    val ask = n.reveal ?: return this
    var box = LocalScrollBox.current
    while (box != null && box.key != ask.scroll) box = box.up
    val scroll = box ?: return this
    val scope = rememberCoroutineScope()
    return onGloballyPositioned { at ->
        val view = scroll.box
        if (n.reveal !== ask || view == null || !view.isAttached) return@onGloballyPositioned
        n.reveal = null
        val top = view.localPositionOf(at, Offset.Zero).y
        val free = (view.size.height - at.size.height).toFloat()
        val by = when (ask.align) {
            "start" -> top
            "center" -> top - free / 2
            "end" -> top - free
            // "nearest": as little as shows the whole node, or its top when it is higher than the box.
            else -> if (top < 0) top else if (top > free) minOf(top, top - free) else 0f
        }
        scope.launch { scroll.state.scrollTo(scroll.state.value + by.toInt()) }
    }
}

@Composable
private fun Element(host: Host, n: Node, place: Modifier) {
    var mod = place.common(host, n).revealed(n)
    // A list or a `scroll` in a `scroll` or a list item has no limit of its own: it takes the window at most.
    if ((n.tag == "list" || n.tag == "scroll") && n.parent?.let(::heightHasLimit) == false) mod = mod.heightIn(max = LocalConfiguration.current.screenHeightDp.dp)
    when (n.tag) {
        "column", "form" -> PaletteScope(n) {
            val loose = loose(host, n)
            Column(
                mod.filled(n).insets(n),
                verticalArrangement = if (loose) Arrangement.Top else Arrangement.spacedBy(spacing(n)),
                horizontalAlignment = columnAlign(n),
            ) { ColumnKids(host, n, if (loose) spacing(n) else 0.dp) }
        }
        "row" -> PaletteScope(n) {
            val loose = loose(host, n)
            Row(
                mod.filled(n).insets(n),
                horizontalArrangement = if (loose) Arrangement.Start else Arrangement.spacedBy(spacing(n)),
                verticalAlignment = when (n.prop("align")) {
                    "center" -> Alignment.CenterVertically
                    "bottom" -> Alignment.Bottom
                    else -> Alignment.Top
                },
                // Those with `width={Fill}` share the room that the others leave.
            ) { Kids(host, n, if (loose) spacing(n) else 0.dp, { Modifier.width(it) }) { if (fills(it, "width")) Modifier.weight(1f) else Modifier } }
        }
        "scroll" -> PaletteScope(n) {
            val loose = loose(host, n)
            val state = rememberScrollState()
            val up = LocalScrollBox.current
            val box = remember(n.key, up) { ScrollBox(n.key, state, up) }
            CompositionLocalProvider(LocalScrollBox provides box) {
                Column(
                    mod.filled(n).onGloballyPositioned { box.box = it }.verticalScroll(state).insets(n),
                    verticalArrangement = if (loose) Arrangement.Top else Arrangement.spacedBy(spacing(n)),
                    horizontalAlignment = columnAlign(n),
                ) { ColumnKids(host, n, if (loose) spacing(n) else 0.dp) }
            }
        }
        // Rows are lazy items keyed by identity; offscreen writes stay in the mirror.
        "list" -> PaletteScope(n) {
            if (n.lazy != null) LazyRows(host, n, mod) else LazyColumn(mod.insets(n), verticalArrangement = Arrangement.spacedBy(spacing(n))) {
                items(n.kids.filter { it.seen }, key = { "${it.id}:${it.generation}" }) { NodeView(host, it) }
            }
        }
        "text" -> Text(textOf(n), mod, color = ink(Props.ink(n.prop("color"))) ?: androidx.compose.ui.graphics.Color.Unspecified, style = textStyle(n.prop("text-style")))
        "button" -> {
            val click = { press(host, n) }
            val mod = mod.focus(host, n)
            val label: @Composable () -> Unit = { Text(textOf(n)) }
            when (n.prop("variant")) {
                "tonal" -> FilledTonalButton(click, mod, enabled(n)) { label() }
                "outlined" -> OutlinedButton(click, mod, enabled(n)) { label() }
                "text" -> TextButton(click, mod, enabled(n)) { label() }
                "elevated" -> ElevatedButton(click, mod, enabled(n)) { label() }
                else -> Button(click, mod, enabled(n)) { label() }
            }
        }
        "text-field" -> {
            val edit = rememberEdit(host, n)
            val secure = n.prop("secure") != null
            val lines = if (secure) 1 else ((n.prop("lines") as Long?) ?: 1L).coerceIn(1L, 1000L).toInt()
            var field = mod.focus(host, n)
            contentTypeOf(n.prop("autofill"))?.let { type -> field = field.semantics { contentType = type } }
            TextField(
                value = TextFieldValue(edit.text, TextRange(edit.selStart, edit.selEnd)),
                onValueChange = { v ->
                    if (v.text != edit.text) host.userEdit(n, v.text, v.selection.start, v.selection.end) else host.selection(n, v.selection.start, v.selection.end)
                },
                modifier = field.onFocusChanged {
                    host.focused(n, it.isFocused)
                    if (!it.isFocused) deadKeys.focusLeft(n.key)
                    // Before the IME: Gboard drops a key it takes while its input restarts after our edit.
                }.onInterceptKeyBeforeSoftKeyboard { editKey(host, n, it, lines > 1) },
                enabled = enabled(n),
                singleLine = lines == 1,
                minLines = lines,
                maxLines = lines,
                keyboardOptions = keyboard(n, secure),
                visualTransformation = if (secure) PasswordVisualTransformation() else VisualTransformation.None,
                placeholder = n.attr("placeholder")?.let { p -> { Text(p) } },
            )
        }
        "checkbox" -> {
            val checked = n.prop("checked") == true
            Row(
                mod.focus(host, n).toggleable(checked, enabled(n), Role.Checkbox) { host.event(n, "change", it.toString().toByteArray()) },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Checkbox(checked, null, enabled = enabled(n))
                Text(n.attr("title") ?: "")
            }
        }
        "switch" -> {
            val checked = n.prop("checked") == true
            val wide = fills(n, "width")
            Row(
                mod.focus(host, n).toggleable(checked, enabled(n), Role.Switch) { host.event(n, "change", it.toString().toByteArray()) },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val title = n.attr("title") ?: ""
                if (title.isNotEmpty()) {
                    Text(title, if (wide) Modifier.weight(1f) else Modifier)
                    Spacer(Modifier.width(12.dp))
                }
                Switch(checked, null, enabled = enabled(n))
            }
        }
        "slider" -> {
            val range = remember(n.attr("min"), n.attr("max"), n.attr("step")) { Props.Range(n.attr("min"), n.attr("max"), n.attr("step")) }
            // The value of a slider with no `value`: what the user set.
            var own by remember { mutableStateOf<String?>(null) }
            Slider(
                value = range.of(n.attr("value") ?: own).toFloat(),
                onValueChange = { x ->
                    val next = range.text(range.snap(x.toDouble()))
                    if (next != range.text(range.of(n.attr("value") ?: own))) {
                        own = next
                        host.event(n, "input", next.toByteArray())
                    }
                },
                modifier = mod.focus(host, n),
                enabled = enabled(n),
                valueRange = range.min.toFloat()..range.max.toFloat(),
            )
        }
        // The selected title (not an index); the open menu is transient state under the node's key.
        "picker" -> {
            @Suppress("UNCHECKED_CAST")
            val choices = (n.prop("choices") as List<String>?) ?: emptyList()
            var open by remember { mutableStateOf(false) }
            Box(mod) {
                OutlinedButton({ open = true }, Modifier.focus(host, n).semantics { role = Role.DropdownList }, enabled(n)) { Text(n.attr("value") ?: "") }
                DropdownMenu(open && !n.inert, { open = false }) {
                    for (c in choices) DropdownMenuItem({ Text(c) }, {
                        open = false
                        host.event(n, "change", c.toByteArray())
                    })
                }
            }
        }
        // The views of Material give the role, the range and the value. The spinner asks for frames only while it is composed and the
        // Activity is started; the bar asks for none. The default color of the track is not in a palette.
        "progress" ->
            if (n.prop("indeterminate") != null) {
                // A room that is larger than the spinner does not stretch it: it is in the center, as in SwiftUI.
                CircularProgressIndicator(mod.wrapContentSize())
            } else {
                val part = Props.fraction(n.attr("value"), n.attr("max")).toFloat()
                LinearProgressIndicator({ part }, mod, trackColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.24f))
            }
        // The native stack (Navigation.kt). A `bar` is drawn by its screen, not in its place.
        Screens.STACK -> StackView(host, n, mod.fillMaxSize())
        Screens.SCREEN -> ScreenView(host, n)
        // NV11: tabs, each with its own stack (Navigation.kt); a `tab` draws in its `tabs`.
        Screens.TABS -> TabsView(host, n, mod.fillMaxSize())
        // `src`: a remote image (Images.kt). Else a drawable of the app, else a Material symbol of the host.
        "image" -> {
            val src = n.attr("src")
            if (src != null) RemoteImage(n, src, mod) else AssetImage(n, mod)
        }
        // GP4: a window over all (Dialog.kt); nothing in its place.
        Screens.DIALOG -> DialogView(host, n)
        "overlay" -> PaletteScope(n) { OverlayView(host, n, mod) }
        // GPU14: the surface of core GpuDevice (GpuSurface.kt).
        "gpu-surface" -> GpuSurface(host, n, mod)
        else -> {}
    }
}

/**
 * A lazy `list` (WN8): the LazyColumn has an item for each place of the list. The engine mounts the rows near the
 * view; a place that is not mounted is a placeholder as high as the last row that was laid out. The view tells the
 * host which places it shows (`lazyView`), and runs the scrolls that the app asked for (`ctx.scroll_to!`). LazyColumn
 * keeps the first item in view by its key (the identity of a row), so rows that come in above it do not move it.
 */
@Composable
private fun LazyRows(host: Host, n: Node, mod: Modifier) {
    val lz = n.lazy ?: return
    val plan = lazyPlan(n)
    val state = rememberLazyListState()
    val density = LocalDensity.current
    var rowHeight by remember { mutableStateOf(56.dp) }
    LaunchedEffect(state, n) {
        snapshotFlow {
            val v = state.layoutInfo.visibleItemsInfo
            if (v.isEmpty()) null else listOf(v.first().index, v.last().index + 1, lz.len, lz.pin, lz.start, lz.end)
        }.collect { r -> if (r != null) host.lazyView(n, r[0], r[1]) }
    }
    val request = lz.scroll
    LaunchedEffect(request) {
        if (request != null) {
            val viewport = state.layoutInfo.viewportSize.height
            fun shown() = state.layoutInfo.visibleItemsInfo.firstOrNull { x -> x.index == request.place }
            val now = shown()
            val align = when {
                request.align != "nearest" -> request.align
                now != null && now.offset >= 0 && now.offset + now.size <= viewport -> "stay"
                request.place <= state.firstVisibleItemIndex -> "start"
                else -> "end"
            }
            suspend fun put(size: Int) = state.scrollToItem(request.place, if (align == "center") -((viewport - size) / 2) else -(viewport - size))
            when (align) {
                "stay" -> {}
                "center", "end" -> {
                    put(now?.size ?: with(density) { rowHeight.roundToPx() })
                    // A placeholder has not the height of its row: when the rows are mounted, put the row again.
                    snapshotFlow { state.layoutInfo.visibleItemsInfo.filter { x -> x.index <= request.place } }
                        .first { v -> v.none { x -> x.key.toString().startsWith("place:") } }
                    shown()?.let { x -> put(x.size) }
                }
                else -> state.scrollToItem(request.place)
            }
            lz.scrolled(request)
        }
    }
    LazyColumn(mod.insets(n), state = state, verticalArrangement = Arrangement.spacedBy(spacing(n))) {
        items(
            count = plan.count,
            key = { i -> if (i >= plan.len) "boink-leaving" else plan.rowAt(i)?.let { r -> "${r.node.id}:${r.node.generation}" } ?: "place:$i" },
        ) { i ->
            val row = if (i < plan.len) plan.rowAt(i) else null
            if (i >= plan.len) {
                for (o in plan.orphans) NodeView(host, o)
            } else if (row == null) {
                Spacer(Modifier.height(rowHeight))
            } else {
                Column(Modifier.onSizeChanged { size -> rowHeight = with(density) { size.height.toDp() } }) {
                    for (b in row.before) NodeView(host, b)
                    NodeView(host, row.node)
                    for (a in row.after) NodeView(host, a)
                }
            }
        }
    }
}

// The pending dead key of the hardware keyboard (main thread only).
private val deadKeys = DeadKeys(KeyCharacterMap::getDeadChar)

// Hardware keys act on the host's edit state: Compose's key input reads its value from the last composition.
private fun editKey(host: Host, n: Node, ev: KeyEvent, multiline: Boolean): Boolean {
    if (ev.type != KeyEventType.KeyDown || ev.isCtrlPressed || ev.isAltPressed || ev.isMetaPressed) return false
    val k = when (ev.key) {
        Key.DirectionLeft -> Host.EditKey.Left
        Key.DirectionRight -> Host.EditKey.Right
        // In a field of several lines, Compose moves to the ends of the line.
        Key.MoveHome -> Host.EditKey.Home.takeUnless { multiline }
        Key.MoveEnd -> Host.EditKey.End.takeUnless { multiline }
        Key.Backspace -> Host.EditKey.Backspace
        Key.Delete -> Host.EditKey.Delete
        else -> null
    }
    // Shift keeps the range selection of Compose.
    if (k != null) {
        deadKeys.reset()
        return !ev.isShiftPressed && host.key(n, k).let { true }
    }
    val ne = ev.nativeKeyEvent
    val uc = ne.getUnicodeChar(ne.metaState)
    val plain = uc and DeadKeys.COMBINING_ACCENT_MASK
    if (plain < 0x20 || plain == 0x7f) return false
    deadKeys.field(n.key)
    val text = deadKeys.key(uc) ?: return true
    host.type(n, text)
    return true
}

/** A button press: its click, then the nearest form's submit for a submit button. */
internal fun press(host: Host, n: Node) {
    host.event(n, "click", ByteArray(0))
    if (n.attr("submit") == null) return
    var p = n.parent
    while (p != null && p.tag != "form") p = p.parent
    if (p != null && host.mirror.live(p.key) != null) host.event(p, "submit", ByteArray(0))
}
