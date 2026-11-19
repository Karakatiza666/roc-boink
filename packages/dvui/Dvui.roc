import core.View
import core.Attr
import core.Lift
import core.Lens
import core.Ctx
import core.Io
import core.Remote

## The desktop frontend (layer 3): the vocabulary of what DVUI renders
## (docs/gpu/DESIGN.md 4.9). A namespace of functions, as `Html` is. A widget is an `El` whose tag the host maps to a node kind one
## time, when it compiles the template. A property is an attribute whose value
## the host parses one time for a static one, and only after a change for a hole.
##
## Hole kinds, as in `Attr.Hole`: 11 property, 12 live widget state (the value
## of a text input, a slider, a select: written into the widget only when the
## cell changed and differs from what the user edits), 13 flag ("" is false).
##
## Wire encoding (the host's parser contract): sizes `"120" | "fill" | "fit"`;
## colors `"#rrggbbaa" | "@token"`; `pad` one number or `"l t r b"`; `anchor`
## `"gx gy"`; `weight` `"400" | "700"`; booleans present as `""`; state props
## prefix the name (`hover:bg`).
##
## Layout is DVUI's box model, not CSS: a `row`/`column` packs children; `Fill`
## takes a share of the free space on top of the child's content size (flex-grow
## 1 from the content size); `equal` makes the children share the main axis
## equally; `align` is the cross axis; `justify` puts free space around them.
Dvui :: [].{

	## A length on one axis, border box (padding and border inside).
	## No percent and no weights: DVUI's box has neither (round2-ui.md 2.1).
	Size : [Px(U32), Fill, Fit]

	## A color, or a token of the theme ("surface", "text", "primary", ...).
	Color : [Rgb(U8, U8, U8), Rgba(U8, U8, U8, U8), Token(Str)]

	## Cross-axis alignment of the children of a row or column.
	Align : [Start, Center, End, Stretch]

	## Where the free main-axis space goes. Has no effect when a child is `Fill`.
	Justify : [Start, Center, End, Between, Evenly]

	## Where a child of a `stack` sits.
	Anchor : [TopLeft, Top, TopRight, Left, Center, Right, BottomLeft, Bottom, BottomRight]

	## DVUI fonts have two weights.
	Weight : [Regular, Bold]

	## `Clip` and `Ellipsis` are one line; `Words` breaks lines at spaces.
	Wrap : [Clip, Ellipsis, Words]

	Axis : [Vertical, Horizontal, Both]

	## Token name and color. Well-known tokens also restyle the built-in widgets
	## (surface, text, border, primary, control, control_text, danger, focus).
	Theme : List((Str, Dvui.Color))

	KeyEvent : { key : Str, code : Str, ctrl : Bool, shift : Bool, alt : Bool, meta : Bool, repeat : Bool }

	# ---- windows ----

	## An OS window. The first mounted window is the main one (closing it ends the
	## app unless it has `on_close`); every other mounted window is a child OS
	## window, open while its node is mounted (`Dvui.show(|m| m.prefs, Dvui.window(...))`).
	window : List(Attr(s)), List(View(s)) -> View(s)
	window = |props, children| El("window", props, children)

	title : Str -> Attr(s)
	title = |t| Static("title", t)

	title_of : (s -> Str) -> Attr(s)
	title_of = |f| Hole(11, "title", View.str_fn(f))

	## The initial size in logical pixels; the user may resize.
	size : U32, U32 -> Attr(s)
	size = |w, h| Static("size", "${w.to_str()} ${h.to_str()}")

	min_size : U32, U32 -> Attr(s)
	min_size = |w, h| Static("min_size", "${w.to_str()} ${h.to_str()}")

	## Load a font file (path relative to the executable) under a family name.
	font_face : Str, Str -> Attr(s)
	font_face = |family, path| Static("font_face", "${family}\t${path}")

	## The token colors of this window. A switch is one hole.
	theme : Dvui.Theme -> Attr(s)
	theme = |t| Static("theme", theme_str(t))

	theme_of : (s -> Dvui.Theme) -> Attr(s)
	theme_of = |f| Hole(11, "theme", View.str_fn(|s| theme_str(f(s))))

	## The OS close button of a `window`.
	on_close : (s -> s) -> Attr(s)
	on_close = |k| On("close", 0, Pure(|s, _, _, _| k(s)))

	# ---- containers ----

	## Children top to bottom.
	column : List(Attr(s)), List(View(s)) -> View(s)
	column = |props, children| El("column", props, children)

	## Children left to right.
	row : List(Attr(s)), List(View(s)) -> View(s)
	row = |props, children| El("row", props, children)

	## Children left to right, wrapping to new lines (DVUI flexbox).
	## Takes `gap`; `justify` Start or Center only.
	flow : List(Attr(s)), List(View(s)) -> View(s)
	flow = |props, children| El("flow", props, children)

	## Children on top of each other, in child order; each child placed by `anchor`.
	stack : List(Attr(s)), List(View(s)) -> View(s)
	stack = |props, children| El("stack", props, children)

	## `cols` equal columns; children fill the cells row by row.
	grid : U32, List(Attr(s)), List(View(s)) -> View(s)
	grid = |cols, props, children| El("grid", props.prepend(Static("cols", cols.to_str())), children)

	## A scroll view. The offset is host state. An `each` directly inside it
	## (or inside its one column/row) is virtualized: only visible items are drawn.
	scroll : Dvui.Axis, List(Attr(s)), List(View(s)) -> View(s)
	scroll = |axis, props, children| El("scroll", props.prepend(Static("axis", axis_str(axis))), children)

	## Empty space that takes a share of the free space (as a `Fill` child).
	spacer : {} -> View(s)
	spacer = |{}| El("spacer", [], [])

	## A thin line across the parent's cross axis.
	separator : {} -> View(s)
	separator = |{}| El("separator", [], [])

	# ---- layout props ----

	width : Dvui.Size -> Attr(s)
	width = |sz| Static("width", size_str(sz))

	height : Dvui.Size -> Attr(s)
	height = |sz| Static("height", size_str(sz))

	width_of : (s -> Dvui.Size) -> Attr(s)
	width_of = |f| Hole(11, "width", View.str_fn(|s| size_str(f(s))))

	height_of : (s -> Dvui.Size) -> Attr(s)
	height_of = |f| Hole(11, "height", View.str_fn(|s| size_str(f(s))))

	min_width : U32 -> Attr(s)
	min_width = |px| Static("min_width", px.to_str())

	max_width : U32 -> Attr(s)
	max_width = |px| Static("max_width", px.to_str())

	min_height : U32 -> Attr(s)
	min_height = |px| Static("min_height", px.to_str())

	max_height : U32 -> Attr(s)
	max_height = |px| Static("max_height", px.to_str())

	pad : U32 -> Attr(s)
	pad = |px| Static("pad", px.to_str())

	pad_xy : U32, U32 -> Attr(s)
	pad_xy = |x, y| Static("pad", "${x.to_str()} ${y.to_str()} ${x.to_str()} ${y.to_str()}")

	## Left, top, right, bottom.
	pad_each : U32, U32, U32, U32 -> Attr(s)
	pad_each = |l, t, r, b| Static("pad", "${l.to_str()} ${t.to_str()} ${r.to_str()} ${b.to_str()}")

	## Space between the children of a row, column, grid or flow.
	gap : U32 -> Attr(s)
	gap = |px| Static("gap", px.to_str())

	align : Dvui.Align -> Attr(s)
	align = |a| Static("align", align_str(a))

	## This child's cross-axis alignment, over the parent's `align`.
	align_self : Dvui.Align -> Attr(s)
	align_self = |a| Static("align_self", align_str(a))

	justify : Dvui.Justify -> Attr(s)
	justify = |j| Static("justify", justify_str(j))

	## The children of this row or column share the main axis equally.
	equal : {} -> Attr(s)
	equal = |{}| Static("equal", "")

	anchor : Dvui.Anchor -> Attr(s)
	anchor = |a| Static("anchor", anchor_str(a))

	# ---- text ----

	## Static text. It takes the font and color of the nearest ancestor that sets them.
	text : Str -> View(s)
	text = |t| View.text(t)

	## Text that reads the model.
	text_of : (s -> Str) -> View(s)
	text_of = |f| View.text_of(f)

	## A run of text with its own font props.
	label : List(Attr(s)), List(View(s)) -> View(s)
	label = |props, children| El("label", props, children)

	font : Str -> Attr(s)
	font = |family| Static("font", family)

	font_size : U32 -> Attr(s)
	font_size = |px| Static("font_size", px.to_str())

	weight : Dvui.Weight -> Attr(s)
	weight = |w| Static("weight", weight_str(w))

	italic : {} -> Attr(s)
	italic = |{}| Static("italic", "")

	wrap : Dvui.Wrap -> Attr(s)
	wrap = |w| Static("wrap", wrap_str(w))

	## The user can select and copy the text of this label.
	selectable : {} -> Attr(s)
	selectable = |{}| Static("selectable", "")

	# ---- inputs ----

	## Any children: text, icons, images.
	button : List(Attr(s)), List(View(s)) -> View(s)
	button = |props, children| El("button", props, children)

	## A one-line text field. Its value is live state (hole kind 12).
	text_input : List(Attr(s)) -> View(s)
	text_input = |props| El("text_input", props, [])

	## A multi-line text field. Enter adds a line; no `submit`.
	text_area : List(Attr(s)) -> View(s)
	text_area = |props| El("text_area", props, [])

	## Show each character of a `text_input` as a dot.
	password : {} -> Attr(s)
	password = |{}| Static("password", "")

	placeholder : Str -> Attr(s)
	placeholder = |t| Static("placeholder", t)

	## The children are its label (text only).
	checkbox : List(Attr(s)), List(View(s)) -> View(s)
	checkbox = |props, children| El("checkbox", props, children)

	slider : F64, F64, List(Attr(s)) -> View(s)
	slider = |lo, hi, props| El("slider", props.prepend(Static("max", hi.to_str())).prepend(Static("min", lo.to_str())), [])

	## Round the slider's value to a multiple of `step` (from `lo`).
	step : F64 -> Attr(s)
	step = |n| Static("step", n.to_str())

	## A drop-down list of `option`s (DVUI dropdown).
	select : List(Attr(s)), List(View(s)) -> View(s)
	select = |props, options| El("select", props, options)

	option : Str, Str -> View(s)
	option = |key, caption| El("option", [Static("key", key)], [View.text(caption)])

	## A raster image file (png, jpg, ...), path relative to the executable.
	image : Str, List(Attr(s)) -> View(s)
	image = |src, props| El("image", props.prepend(Static("src", src)), [])

	## A built-in vector icon by name (DVUI's entypo set: "check", "cross", "plus", ...).
	## Its size is `font_size` (default: the line height), its color `fg`.
	icon : Str, List(Attr(s)) -> View(s)
	icon = |name, props| El("icon", props.prepend(Static("name", name)), [])

	value_of : (s -> Str) -> Attr(s)
	value_of = |f| Hole(12, "value", View.str_fn(f))

	number_of : (s -> F64) -> Attr(s)
	number_of = |f| Hole(12, "value", View.str_fn(|s| f(s).to_str()))

	checked_of : (s -> Bool) -> Attr(s)
	checked_of = |f| Hole(13, "checked", View.flag_fn(f))

	selected_of : (s -> Str) -> Attr(s)
	selected_of = |f| Hole(12, "selected", View.str_fn(f))

	## The widget draws grayed, takes no focus, and sends no events.
	disabled_of : (s -> Bool) -> Attr(s)
	disabled_of = |f| Hole(13, "disabled", View.flag_fn(f))

	# ---- style ----

	## A name for tests (`TestHost` selectors `#id`), for focus by name, and the
	## DVUI tag of the widget (headless tests drive it by this name).
	id : Str -> Attr(s)
	id = |name| Static("id", name)

	## Selectors for tests (`.name`). The host ignores it.
	class : Str -> Attr(s)
	class = |names| Static("class", names)

	class_of : (s -> Str) -> Attr(s)
	class_of = |f| Hole(11, "class", View.str_fn(f))

	bg : Dvui.Color -> Attr(s)
	bg = |c| Static("bg", color_str(c))

	bg_of : (s -> Dvui.Color) -> Attr(s)
	bg_of = |f| Hole(11, "bg", View.str_fn(|s| color_str(f(s))))

	fg : Dvui.Color -> Attr(s)
	fg = |c| Static("fg", color_str(c))

	fg_of : (s -> Dvui.Color) -> Attr(s)
	fg_of = |f| Hole(11, "fg", View.str_fn(|s| color_str(f(s))))

	border : U32, Dvui.Color -> Attr(s)
	border = |px, c| Static("border", "${px.to_str()} ${color_str(c)}")

	radius : U32 -> Attr(s)
	radius = |px| Static("radius", px.to_str())

	## Offset x, offset y, blur, color.
	shadow : I32, I32, U32, Dvui.Color -> Attr(s)
	shadow = |x, y, blur, c| Static("shadow", "${x.to_str()} ${y.to_str()} ${blur.to_str()} ${color_str(c)}")

	## 0 (invisible) to 100 (opaque), for the node and its children.
	opacity : U8 -> Attr(s)
	opacity = |pct| Static("opacity", pct.to_str())

	## Text shown after the pointer rests on the node.
	tooltip : Str -> Attr(s)
	tooltip = |t| Static("tooltip", t)

	tooltip_of : (s -> Str) -> Attr(s)
	tooltip_of = |f| Hole(11, "tooltip", View.str_fn(f))

	## A `bg`, `fg` or `border` that applies while the pointer is over the node.
	## Host state, as CSS `:hover`: no handler runs, the model does not change.
	hover : Attr(s) -> Attr(s)
	hover = |p| state_prop("hover", p)

	## While the pointer is down on the node.
	pressed : Attr(s) -> Attr(s)
	pressed = |p| state_prop("pressed", p)

	## While the node has keyboard focus.
	focused : Attr(s) -> Attr(s)
	focused = |p| state_prop("focused", p)

	## Keyboard focus order: lower first; nodes without it follow in tree order.
	tab_index : U16 -> Attr(s)
	tab_index = |n| Static("tab_index", n.to_str())

	## Tab skips this node (it still takes focus on click).
	no_tab : {} -> Attr(s)
	no_tab = |{}| Static("tab_index", "0")

	## Focus this node when it mounts.
	autofocus : {} -> Attr(s)
	autofocus = |{}| Static("autofocus", "")

	# ---- events ----

	## Any node: a button, or a row or column (a click on a child button does
	## not reach it: the innermost widget takes the press).
	on_click : (s -> s) -> Attr(s)
	on_click = |k| On("click", 0, Pure(|s, _, _, _| k(s)))

	on_click_with : (s, Ctx(s) => s) -> Attr(s)
	on_click_with = |h!| On("click", 0, With(|s, _, _, _, ctx| h!(s, ctx)))

	on_click_shape : (s -> s) -> Attr(s)
	on_click_shape = |k| On("click", 4, Pure(|s, _, _, _| k(s)))

	on_click_remove : {} -> Attr(s)
	on_click_remove = |{}| RemoveIf("click", |_, _, _, _| Bool.True)

	## The whole new text of a text input; at most one per frame per input.
	on_input : (Str, s -> s) -> Attr(s)
	on_input = |k| On("input", 0, Pure(|s, _, _, ev| k(ev, s)))

	## `on_input` that writes only the part behind `lens` (a quiet write, 4.6).
	on_input_at : Lens(s, a), (Str, a -> a) -> Attr(s)
	on_input_at = |lens, k| On("input", 2, Pure(|s, _, _, ev| lens.modify(s, |a| k(ev, a))))

	## Enter in a `text_input`. It gets the text.
	on_submit : (Str, s -> s) -> Attr(s)
	on_submit = |k| On("submit", 0, Pure(|s, _, _, ev| k(ev, s)))

	## `on_submit` that changes no item that stays in a list (a shape write).
	on_submit_shape : (Str, s -> s) -> Attr(s)
	on_submit_shape = |k| On("submit", 4, Pure(|s, _, _, ev| k(ev, s)))

	on_toggle : (Bool, s -> s) -> Attr(s)
	on_toggle = |k| On("change", 0, Pure(|s, _, _, ev| k(ev == "true", s)))

	on_slide : (F64, s -> s) -> Attr(s)
	on_slide = |k| On("change", 0, Pure(|s, _, _, ev| k(F64.from_str(ev) ?? 0, s)))

	## The key of the option the user picked in a `select`.
	on_pick : (Str, s -> s) -> Attr(s)
	on_pick = |k| On("change", 0, Pure(|s, _, _, ev| k(ev, s)))

	## Keyboard focus came (True) or went (False).
	on_focus : (Bool, s -> s) -> Attr(s)
	on_focus = |k| On("focus", 0, Pure(|s, _, _, ev| k(ev == "true", s)))

	## Any event, with its data, and a `Ctx` to start tasks.
	on_with : Str, (Str, s, Ctx(s) => s) -> Attr(s)
	on_with = |event, h!| On(event, 0, With(|s, _, _, ev, ctx| h!(ev, s, ctx)))

	on_input_with : (Str, s, Ctx(s) => s) -> Attr(s)
	on_input_with = |h!| On("input", 0, With(|s, _, _, ev, ctx| h!(ev, s, ctx)))

	on_submit_with : (Str, s, Ctx(s) => s) -> Attr(s)
	on_submit_with = |h!| On("submit", 0, With(|s, _, _, ev, ctx| h!(ev, s, ctx)))

	on_focus_with : (Bool, s, Ctx(s) => s) -> Attr(s)
	on_focus_with = |h!| On("focus", 0, With(|s, _, _, ev, ctx| h!(ev == "true", s, ctx)))

	## The pointer came over the node (True) or left it (False). Prefer `hover(...)`
	## for looks: it needs no handler.
	on_hover : (Bool, s -> s) -> Attr(s)
	on_hover = |k| On("hover", 0, Pure(|s, _, _, ev| k(ev == "true", s)))

	# ---- structure: the core combinators, as in `Html` ----

	## A keyed list, gated by `==` (`Lift.each_eq`): after a plain write, an
	## unchanged list costs one compare and no keys call, and a changed list
	## refreshes only the items that are new or not `==` to their old value.
	## So plain handlers are cheap; `.quiet()` and `.keeps_items()` are hints for
	## very large lists. Signed zero: an item that changes only from `0.0` to
	## `-0.0` keeps its old text; use `each_any` where that matters.
	each : Lens(s, List(a)), (a -> Str), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	each = |lens, key, item| Lift.each_eq(lens, key, item)

	## `each` without the gate, for items without `==` (a function inside):
	## every item refreshes after a write from outside the list.
	each_any : Lens(s, List(a)), (a -> Str), View(a) -> View(s)
	each_any = |lens, key, item| Lift.each(lens, key, item)

	## A view of the part behind `lens`, gated by `==` (`Lift.focus_eq`): after a
	## plain write it refreshes only when the part changed.
	focus : Lens(s, a), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	focus = |lens, child| Lift.focus_eq(lens, child)

	## `focus` without the gate, for a part without `==`.
	focus_any : Lens(s, a), View(a) -> View(s)
	focus_any = |lens, child| Lift.focus(lens, child)

	## Show `child` on the `Ok` part, and nothing on `Err` (`Lift.focus_try`):
	## for state that is a `Try` or, with a lens to one case, a tag union.
	focus_try : Lens(s, Try(a, e)), View(a) -> View(s)
	focus_try = |lens, child| Lift.focus_try(lens, child)

	show : (s -> Bool), View(s) -> View(s)
	show = |f, child| View.show(f, child)

	switch : (s -> Str), (Str -> View(s)) -> View(s)
	switch = |f, branch| View.switch(f, branch)

	focus_keyed : Str, Lens(s, a), View(a) -> View(s)
	focus_keyed = |key, lens, child| Lift.focus_keyed(key, lens, child)

	each_sel : Lens(s, List(a)), (a -> Str), Lens(s, Str), View(Lift.Sel(a)) -> View(s)
	each_sel = |lens, key, sel, item| Lift.each_sel(lens, key, sel, item)

	focus_with : Lens(s, a), Lens(s, b), View(Lens.Shared(a, b)) -> View(s)
	focus_with = |local, sh, child| Lift.focus_with(local, sh, child)

	focus_shared : Lens({ shared : b, ..r }, a), View(Lens.Shared(a, b)) -> View({ shared : b, ..r })
	focus_shared = |local, child| Lift.focus_shared(local, child)

	each_with : Lens(s, List(a)), (a -> Str), Lens(s, b), View(Lens.Shared(a, b)) -> View(s)
	each_with = |lens, key, sh, item| Lift.each_with(lens, key, sh, item)

	each_shared : Lens({ shared : b, ..r }, List(a)), (a -> Str), View(Lens.Shared(a, b)) -> View({ shared : b, ..r })
	each_shared = |lens, key, item| Lift.each_shared(lens, key, item)

	# ---- tasks: the core task nodes ----

	## A task that runs while this node is mounted (`View.task`).
	task : Str, (Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	task = |name, task!| View.task(name, task!)

	## A task restarted when `key(model)` changes (`View.task_of`).
	task_of : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	task_of = |key, task!| View.task_of(key, task!)

	## Keep a `Remote` loaded from `key(model)` (`View.load`).
	load : (s -> Str), Lens(s, Remote(a, [Canceled, ..e])), (Str, Io(s) => Try(a, [Canceled, ..e])) -> View(s)
	load = |key, lens, load!| View.load(key, lens, load!)

	# ---- subscriptions (in the window of their node) ----

	every : U64, (I64, s -> s) -> View(s)
	every = |ms, k| Sub("every", ms.to_str(), On("every", 0, Pure(|s, _, _, ev| k(I64.from_str(ev) ?? 0, s))))

	## Every key press that no widget took (a focused text input takes typing,
	## arrows and the clipboard keys).
	on_key_down : (Dvui.KeyEvent, s -> s) -> View(s)
	on_key_down = |k| Sub("key", "keydown\n0", On("keydown", 0, Pure(|s, _, _, ev| k(key_event(ev), s))))

	## A keyboard shortcut, as "ctrl+s", "ctrl+shift+z", "f5", "escape". It fires
	## even while a text input has focus, unless the input takes that key.
	shortcut : Str, (s -> s) -> View(s)
	shortcut = |keys, k| Sub("key", "shortcut\n${keys}", On("keydown", 0, Pure(|s, _, _, _| k(s))))

	## The size of the window around this node, in logical pixels.
	on_resize : (U32, U32, s -> s) -> View(s)
	on_resize = |k|
		Sub(
			"window",
			"resize",
			On(
				"resize",
				0,
				Pure(
					|s, _, _, ev|
						match ev.split_on("\t") {
							[w, h] => k(U32.from_str(w) ?? 0, U32.from_str(h) ?? 0, s)
							_ => s
						},
				),
			),
		)
}

# A state prop: the name gets a prefix ("hover:bg"). The host keeps the state.
state_prop : Str, Attr(s) -> Attr(s)
state_prop = |state, p|
	match p {
		Static(n, v) => Static("${state}:${n}", v)
		Hole(k, n, f) => Hole(k, "${state}:${n}", f)
		other => other
	}

size_str : Dvui.Size -> Str
size_str = |sz|
	match sz {
		Px(n) => n.to_str()
		Fill => "fill"
		Fit => "fit"
	}

hex2 : U8 -> Str
hex2 = |b| {
	digits = "0123456789abcdef".to_utf8()
	Str.from_utf8_lossy([digits.get((b // 16).to_u64()) ?? '0', digits.get((b % 16).to_u64()) ?? '0'])
}

color_str : Dvui.Color -> Str
color_str = |c|
	match c {
		Rgb(r, g, b) => "#${hex2(r)}${hex2(g)}${hex2(b)}ff"
		Rgba(r, g, b, a) => "#${hex2(r)}${hex2(g)}${hex2(b)}${hex2(a)}"
		Token(name) => "@${name}"
	}

theme_str : Dvui.Theme -> Str
theme_str = |t| Str.join_with(t.map(|(name, c)| "${name}=${color_str(c)}"), ";")

align_str : Dvui.Align -> Str
align_str = |a|
	match a {
		Start => "start"
		Center => "center"
		End => "end"
		Stretch => "stretch"
	}

justify_str : Dvui.Justify -> Str
justify_str = |j|
	match j {
		Start => "start"
		Center => "center"
		End => "end"
		Between => "between"
		Evenly => "evenly"
	}

anchor_str : Dvui.Anchor -> Str
anchor_str = |a|
	match a {
		TopLeft => "0 0"
		Top => "0.5 0"
		TopRight => "1 0"
		Left => "0 0.5"
		Center => "0.5 0.5"
		Right => "1 0.5"
		BottomLeft => "0 1"
		Bottom => "0.5 1"
		BottomRight => "1 1"
	}

weight_str : Dvui.Weight -> Str
weight_str = |w|
	match w {
		Regular => "400"
		Bold => "700"
	}

wrap_str : Dvui.Wrap -> Str
wrap_str = |w|
	match w {
		Clip => "clip"
		Ellipsis => "ellipsis"
		Words => "words"
	}

axis_str : Dvui.Axis -> Str
axis_str = |a|
	match a {
		Vertical => "y"
		Horizontal => "x"
		Both => "xy"
	}

# Event data of a key: key, code and flags, split by tabs (as `Html`).
key_event : Str -> Dvui.KeyEvent
key_event = |ev| {
	parts = ev.split_on("\t")
	f = U64.from_str(parts.get(2) ?? "") ?? 0
	bit = |n| (f // n) % 2 == 1
	{ key: parts.get(0) ?? "", code: parts.get(1) ?? "", ctrl: bit(1), shift: bit(2), alt: bit(4), meta: bit(8), repeat: bit(16) }
}

expect color_str(Rgb(255, 0, 16)) == "#ff0010ff"

expect View.render(Dvui.column([Dvui.pad(8), Dvui.hover(Dvui.bg(Token("primary")))], [Dvui.text("hi")]), {}) == "<column pad=\"8\" hover:bg=\"@primary\">hi</column>"

expect View.render(Dvui.row([Dvui.equal({}), Dvui.justify(Evenly), Dvui.pad_xy(8, 4)], [Dvui.icon("check", [])]), {}) == "<row equal=\"\" justify=\"evenly\" pad=\"8 4 8 4\"><icon name=\"check\"></icon></row>"

expect View.render(Dvui.stack([], [Dvui.label([Dvui.anchor(BottomRight), Dvui.tooltip("t")], [Dvui.text("x")])]), {}) == "<stack><label anchor=\"1 1\" tooltip=\"t\">x</label></stack>"

expect color_str(Rgba(1, 2, 3, 4)) == "#01020304" and color_str(Token("muted")) == "@muted"

expect View.render(Dvui.column([Dvui.width(Px(120)), Dvui.height(Fill), Dvui.width_of(|m| m)], []), Fit) == "<column width=\"120\" height=\"fill\" width=\"fit\"></column>"

expect View.render(Dvui.window([Dvui.title_of(|m| m), Dvui.size(320, 200), Dvui.theme([("text", Rgb(0, 0, 0)), ("surface", Token("x"))])], []), "T") == "<window title=\"T\" size=\"320 200\" theme=\"text=#000000ff;surface=@x\"></window>"

expect View.render(Dvui.grid(3, [Dvui.gap(4)], [Dvui.spacer({}), Dvui.separator({})]), {}) == "<grid cols=\"3\" gap=\"4\"><spacer></spacer><separator></separator></grid>"

expect View.render(Dvui.scroll(Both, [Dvui.pad_each(1, 2, 3, 4)], []), {}) == "<scroll axis=\"xy\" pad=\"1 2 3 4\"></scroll>"

expect View.render(Dvui.slider(18, 99, [Dvui.step(1), Dvui.number_of(|m| m)]), 42) == "<slider min=\"18\" max=\"99\" step=\"1\" value=\"42\"></slider>"

expect View.render(Dvui.select([Dvui.selected_of(|m| m)], [Dvui.option("pt", "Portugal")]), "pt") == "<select selected=\"pt\"><option key=\"pt\">Portugal</option></select>"

# Flags (kind 13) print as bare attributes when true and are left out when false.
expect View.render(Dvui.checkbox([Dvui.checked_of(|m| m), Dvui.disabled_of(|m| !m)], [Dvui.text("ok")]), Bool.True) == "<checkbox checked>ok</checkbox>"

expect View.render(Dvui.label([Dvui.font_size(12), Dvui.weight(Regular), Dvui.italic({}), Dvui.wrap(Ellipsis), Dvui.selectable({})], [Dvui.text("a<b")]), {}) == "<label font_size=\"12\" weight=\"400\" italic=\"\" wrap=\"ellipsis\" selectable=\"\">a&lt;b</label>"

expect View.render(Dvui.button([Dvui.pressed(Dvui.bg_of(|_| Rgb(1, 1, 1))), Dvui.focused(Dvui.border(2, Token("focus"))), Dvui.shadow(-1, 2, 3, Token("s"))], []), {}) == "<button pressed:bg=\"#010101ff\" focused:border=\"2 @focus\" shadow=\"-1 2 3 @s\"></button>"

expect View.render(Dvui.text_input([Dvui.password({}), Dvui.placeholder("p"), Dvui.value_of(|m| m), Dvui.no_tab({}), Dvui.autofocus({})]), "v") == "<text_input password=\"\" placeholder=\"p\" value=\"v\" tab_index=\"0\" autofocus=\"\"></text_input>"

expect View.render(Dvui.image("a.png", [Dvui.opacity(50)]), {}) == "<image src=\"a.png\" opacity=\"50\"></image>"

# Subscriptions and task nodes print nothing.
expect View.render(Dvui.column([], [Dvui.every(1000, |_, m| m), Dvui.shortcut("ctrl+s", |m| m), Dvui.task("t", |_| Ok({}))]), {}) == "<column></column>"

expect key_event("a\tKeyA\t5") == { key: "a", code: "KeyA", ctrl: Bool.True, shift: Bool.False, alt: Bool.True, meta: Bool.False, repeat: Bool.False }
