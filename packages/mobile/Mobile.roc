# Shapes adapted from packages/macos/Mac.roc (from roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0, see platforms/macos/LICENSE-UPL)
import core.View
import core.Ctx
import core.Clipboard
import core.Attr
import core.Lift
import core.Lens
import core.Lazy
import core.TestHost
import MobileAnim

## The mobile frontend: the shared vocabulary of the Android and iOS hosts. A namespace, as `Mac` is.
Mobile :: [].{

	# --- Typed props ---

	## A prop of an element of kind `w`: zero or more core attributes. `w` is a phantom type.
	Prop(s, w) := { items : List(Attr(s)), of : [Any, One(w)] }.{
		# `of` holds no value. It is here because a type parameter that its type does not use can
		# crash `--opt=speed` (roc-lang/roc#14731).

		wrap : List(Attr(s)) -> Mobile.Prop(s, w)
		wrap = |items| Mobile.Prop.({ items, of: Any })

		## The core attributes (what the builder puts in its node).
		attrs : Mobile.Prop(s, w) -> List(Attr(s))
		attrs = |Mobile.Prop.(p)| p.items

		one : Attr(s) -> Mobile.Prop(s, w)
		one = |a| Mobile.Prop.wrap([a])

		static : Str, Str -> Mobile.Prop(s, w)
		static = |n, v| Mobile.Prop.wrap([Static(n, v)])

		## Several props as one (a reusable group).
		all : List(Mobile.Prop(s, w)) -> Mobile.Prop(s, w)
		all = |ps| Mobile.Prop.wrap(ps.join_map(|p| p.attrs()))
	}

	# --- Element kinds (phantom markers; their methods are never called) ---

	## The marker of `column`.
	Column := [].{
		accepts_palette : Column -> {}
		accepts_palette = |_| {}
		accepts_spacing : Column -> {}
		accepts_spacing = |_| {}
		accepts_padding : Column -> {}
		accepts_padding = |_| {}
		accepts_align_x : Column -> {}
		accepts_align_x = |_| {}
		accepts_fill : Column -> {}
		accepts_fill = |_| {}
	}

	## The marker of `row`.
	Row := [].{
		accepts_palette : Row -> {}
		accepts_palette = |_| {}
		accepts_spacing : Row -> {}
		accepts_spacing = |_| {}
		accepts_padding : Row -> {}
		accepts_padding = |_| {}
		accepts_align_y : Row -> {}
		accepts_align_y = |_| {}
		accepts_fill : Row -> {}
		accepts_fill = |_| {}
	}

	## The marker of `list`.
	ListBox := [].{
		accepts_palette : ListBox -> {}
		accepts_palette = |_| {}
		accepts_spacing : ListBox -> {}
		accepts_spacing = |_| {}
		accepts_padding : ListBox -> {}
		accepts_padding = |_| {}
	}

	## The marker of `form`.
	Form := [].{
		accepts_palette : Form -> {}
		accepts_palette = |_| {}
		accepts_spacing : Form -> {}
		accepts_spacing = |_| {}
		accepts_padding : Form -> {}
		accepts_padding = |_| {}
		accepts_align_x : Form -> {}
		accepts_align_x = |_| {}
		accepts_submit : Form -> {}
		accepts_submit = |_| {}
		accepts_fill : Form -> {}
		accepts_fill = |_| {}
	}

	## The marker of `scroll`.
	Scroll := [].{
		accepts_palette : Scroll -> {}
		accepts_palette = |_| {}
		accepts_spacing : Scroll -> {}
		accepts_spacing = |_| {}
		accepts_padding : Scroll -> {}
		accepts_padding = |_| {}
		accepts_align_x : Scroll -> {}
		accepts_align_x = |_| {}
		accepts_fill : Scroll -> {}
		accepts_fill = |_| {}
	}

	## The marker of `overlay`.
	Overlay := [].{
		accepts_palette : Overlay -> {}
		accepts_palette = |_| {}
		accepts_padding : Overlay -> {}
		accepts_padding = |_| {}
	}

	## The marker of `text`.
	Text := [].{
		accepts_text : Text -> {}
		accepts_text = |_| {}
		accepts_ink : Text -> {}
		accepts_ink = |_| {}
	}

	## The marker of `button and submit_button`.
	Button := [].{
		accepts_press : Button -> {}
		accepts_press = |_| {}
		accepts_control : Button -> {}
		accepts_control = |_| {}
	}

	## The marker of `text-field`.
	TextField := [].{
		accepts_control : TextField -> {}
		accepts_control = |_| {}
		accepts_field : TextField -> {}
		accepts_field = |_| {}
		accepts_entry : TextField -> {}
		accepts_entry = |_| {}
		accepts_edit : TextField -> {}
		accepts_edit = |_| {}
	}

	## The marker of `checkbox`.
	Checkbox := [].{
		accepts_control : Checkbox -> {}
		accepts_control = |_| {}
		accepts_check : Checkbox -> {}
		accepts_check = |_| {}
	}

	## The marker of `switch`.
	Switch := [].{
		accepts_control : Switch -> {}
		accepts_control = |_| {}
		accepts_check : Switch -> {}
		accepts_check = |_| {}
	}

	## The marker of `slider`.
	Slider := [].{
		accepts_control : Slider -> {}
		accepts_control = |_| {}
		accepts_range : Slider -> {}
		accepts_range = |_| {}
	}

	## The marker of `picker`.
	Choice := [].{
		accepts_control : Choice -> {}
		accepts_control = |_| {}
		accepts_choose : Choice -> {}
		accepts_choose = |_| {}
	}

	## The marker of `progress` and `busy`.
	Progress := [].{
		accepts_meter : Progress -> {}
		accepts_meter = |_| {}
	}

	# --- Look types ---

	## A side of an element's frame, in dp or pt: `Wrap` is its natural size, `Fill` takes the room offered.
	Length : [Wrap, Fill, Fixed(U32), AtLeast(U32), AtMost(U32)]

	## Each edge of an inset, in dp or pt; name only those that are not zero.
	Edges := { start : U32 ?? 0, top : U32 ?? 0, end : U32 ?? 0, bottom : U32 ?? 0 }

	## Space inside a container's edges: `All(12)`, `Axes({ horizontal: 12, vertical: 4 })` or `Each({ top: 8 })`.
	Insets : [Zero, All(U32), Axes({ horizontal : U32, vertical : U32 }), Each(Edges)]

	HorizontalAlign : [Start, Center, End]

	VerticalAlign : [Top, Center, Bottom]

	## A semantic name that the host resolves through the active palette, or a fixed color as `Hex(0xrrggbb)`.
	## `Hex` keeps the low 24 bits of its number.
	Color : [Primary, OnPrimary, Surface, OnSurface, Secondary, Error, Outline, Transparent, Hex(U32)]

	## The background of a container: a `Color`, or `Rgba(r, g, b, a)` with 0 to 255 for each. With an `a` under 255
	## the picture under an `overlay` shows through.
	Fill : [Primary, OnPrimary, Surface, OnSurface, Secondary, Error, Outline, Transparent, Hex(U32), Rgba(U8, U8, U8, U8)]

	## Where a child of an `overlay` lies.
	Anchor : [TopStart, Top, TopEnd, Start, Center, End, BottomStart, Bottom, BottomEnd]

	## One custom color: the same in light and dark mode, or one for each.
	Swatch : [Same(U32), LightDark({ light : U32, dark : U32 })]

	## Overrides of the semantic colors for a subtree; a field not given keeps the value of the nearest ancestor.
	Palette := {
		primary : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
		on_primary : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
		surface : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
		on_surface : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
		secondary : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
		error : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
		outline : [Inherit, Set(Mobile.Swatch)] ?? Inherit,
	}

	TextStyle : [DisplayLarge, HeadlineMedium, TitleLarge, BodyLarge, BodyMedium, LabelLarge, LabelSmall]

	ButtonVariant : [Filled, Tonal, Outlined, Text, Elevated]

	## The feel of `Mobile.haptic!`: a light tap, or the answer to an action.
	Haptic : [Tap, Success, Warning, Error]

	## The keyboard of a text field: `Text` is the default.
	Keyboard : [Text, Number, Decimal, Email, Phone, Url]

	## What the system can fill into a text field (a saved password, a one-time code).
	Autofill : [Username, Password, NewPassword, OneTimeCode, Email, Name, Phone]

	## The size of a `<bar>`: `Small` is the default.
	BarSize : [Small, Large]

	## How a page opens on the native stack (docs/MOBILE_NAVIGATION_DESIGN.md 4.6): `Push` is the default; `Sheet` opens at the full height, `HalfSheet` at half the height, `Cover` covers the window.
	Present : [Push, Sheet, HalfSheet, Cover]

	## The role of a `<button>` in a `<dialog>`: `Default` is the default; `Cancel` keeps things as they were (Android: the dismiss button; iOS: the cancel action); `Destructive` has the error color.
	ButtonRole : [Default, Cancel, Destructive]

	## The `screen` value of a page: how the page opens.
	Screen : { present : Mobile.Present }

	## One tab of the `tabs` value of the root layout (docs/MOBILE_NAVIGATION_DESIGN.md 4.3): the route of its first page, its title and its icon. Each tab has its own stack. The icon is the `asset` of an `image`: an image of the app with that name, else a system symbol (iOS: the SF Symbol; Android: a Material symbol of the host, by its Material name or by the SF Symbol name).
	Tab(r) : { route : r, title : Str, icon : Str }

	# --- Phone effects (from a handler with `ctx`) ---

	## Open the share sheet of the system with `text`.
	share! : Ctx(s), Str => {}
	share! = |ctx, str| Mobile.phone!(ctx, "share:${str}")

	## Put `text` on the clipboard: core `Clipboard.copy!` (a failure goes to the log).
	copy! : Ctx(s), Str => {}
	copy! = |ctx, str| Clipboard.copy!(ctx, str)

	## Give a short haptic feedback.
	haptic! : Ctx(s), Mobile.Haptic => {}
	haptic! = |ctx, kind| Mobile.phone!(ctx, "haptic:${Mobile.haptic_word(kind)}")

	haptic_word : Mobile.Haptic -> Str
	haptic_word = |h|
		match h {
			Tap => "tap"
			Success => "success"
			Warning => "warning"
			Error => "error"
		}

	# The host reads a `boink:` URL that the app asks the system to open as a command of its own.
	phone! : Ctx(s), Str => {}
	phone! = |ctx, command| Ctx.port_send!(ctx, "boink.nav", "load\nboink:${command}")

	# --- Encoders ---

	bool_word : Bool -> Str
	bool_word = |on| if (on) "true" else "false"

	length_word : Mobile.Length -> Str
	length_word = |length|
		match length {
			Wrap => "wrap"
			Fill => "fill"
			Fixed(n) => "fixed:${n.to_str()}"
			AtLeast(n) => "min:${n.to_str()}"
			AtMost(n) => "max:${n.to_str()}"
		}

	## Start, top, end and bottom, in dp or pt.
	insets_word : Mobile.Insets -> Str
	insets_word = |insets| {
		edges : { start : U32, top : U32, end : U32, bottom : U32 }
		edges = match insets {
			Zero => { start: 0, top: 0, end: 0, bottom: 0 }
			All(n) => { start: n, top: n, end: n, bottom: n }
			Axes({ horizontal, vertical }) => { start: horizontal, top: vertical, end: horizontal, bottom: vertical }
			Each(each) => { start: each.start, top: each.top, end: each.end, bottom: each.bottom }
		}
		Str.join_with([edges.start, edges.top, edges.end, edges.bottom].map(|n| n.to_str()), " ")
	}

	horizontal_align_word : Mobile.HorizontalAlign -> Str
	horizontal_align_word = |align|
		match align {
			Start => "start"
			Center => "center"
			End => "end"
		}

	vertical_align_word : Mobile.VerticalAlign -> Str
	vertical_align_word = |align|
		match align {
			Top => "top"
			Center => "center"
			Bottom => "bottom"
		}

	color_word : Mobile.Color -> Str
	color_word = |c|
		match c {
			Primary => "primary"
			OnPrimary => "on-primary"
			Surface => "surface"
			OnSurface => "on-surface"
			Secondary => "secondary"
			Error => "error"
			Outline => "outline"
			Transparent => "transparent"
			Hex(n) => "#${Mobile.hex6(n)}"
		}

	fill_word : Mobile.Fill -> Str
	fill_word = |f|
		match f {
			Primary => Mobile.color_word(Primary)
			OnPrimary => Mobile.color_word(OnPrimary)
			Surface => Mobile.color_word(Surface)
			OnSurface => Mobile.color_word(OnSurface)
			Secondary => Mobile.color_word(Secondary)
			Error => Mobile.color_word(Error)
			Outline => Mobile.color_word(Outline)
			Transparent => Mobile.color_word(Transparent)
			Hex(n) => Mobile.color_word(Hex(n))
			Rgba(r, g, b, a) => "#${Mobile.hex6(r.to_u32() * 65536 + g.to_u32() * 256 + b.to_u32())}${Mobile.hex6(a.to_u32()).drop_prefix("0000")}"
		}

	anchor_word : Mobile.Anchor -> Str
	anchor_word = |a|
		match a {
			TopStart => "top-start"
			Top => "top"
			TopEnd => "top-end"
			Start => "start"
			Center => "center"
			End => "end"
			BottomStart => "bottom-start"
			Bottom => "bottom"
			BottomEnd => "bottom-end"
		}

	## Six lowercase hexadecimal digits; a value above 0xffffff keeps its low 24 bits.
	hex6 : U32 -> Str
	hex6 = |value| {
		digits = "0123456789abcdef".to_utf8()
		nibbles = [0x100000.U32, 0x10000, 0x1000, 0x100, 0x10, 1].map(|place| ((value // place) % 16).to_u64())
		Str.from_utf8(nibbles.map(|n| digits.get(n) ?? '0')) ?? crash "Mobile.hex6: hex digits are UTF-8"
	}

	text_style_word : Mobile.TextStyle -> Str
	text_style_word = |style|
		match style {
			DisplayLarge => "display-large"
			HeadlineMedium => "headline-medium"
			TitleLarge => "title-large"
			BodyLarge => "body-large"
			BodyMedium => "body-medium"
			LabelLarge => "label-large"
			LabelSmall => "label-small"
		}

	button_variant_word : Mobile.ButtonVariant -> Str
	button_variant_word = |v|
		match v {
			Filled => "filled"
			Tonal => "tonal"
			Outlined => "outlined"
			Text => "text"
			Elevated => "elevated"
		}

	## The wire word of a keyboard.
	keyboard_word : Mobile.Keyboard -> Str
	keyboard_word = |v|
		match v {
			Text => "text"
			Number => "number"
			Decimal => "decimal"
			Email => "email"
			Phone => "phone"
			Url => "url"
		}

	## The wire word of an autofill hint.
	autofill_word : Mobile.Autofill -> Str
	autofill_word = |v|
		match v {
			Username => "username"
			Password => "password"
			NewPassword => "new-password"
			OneTimeCode => "one-time-code"
			Email => "email"
			Name => "name"
			Phone => "phone"
		}

	## The wire word of a presentation.
	present_word : Mobile.Present -> Str
	present_word = |v|
		match v {
			Push => "push"
			Sheet => "sheet"
			HalfSheet => "half-sheet"
			Cover => "cover"
		}

	## The wire word of a button role.
	button_role_word : Mobile.ButtonRole -> Str
	button_role_word = |v|
		match v {
			Default => "default"
			Cancel => "cancel"
			Destructive => "destructive"
		}

	## The wire word of a bar size.
	bar_size_word : Mobile.BarSize -> Str
	bar_size_word = |v|
		match v {
			Small => "small"
			Large => "large"
		}

	## The `value` or the `max` of a progress: the text of any number as an F64. A host draws an empty
	## bar for a text that is no finite number (`nan`, `inf`).
	amount_word : n -> Str where [n.to_f64 : n -> F64]
	amount_word = |n| n.to_f64().to_str()

	## The choices of a picker, one title a line; a line break inside a title becomes a space.
	choices_word : List(Str) -> Str
	choices_word = |choices| Str.join_with(choices.map(|t| t.replace_each("\r", " ").replace_each("\n", " ")), "\n")

	## The `Set` fields as `token=value` joined by `;`, in field order; light comes before dark.
	palette_word : Mobile.Palette -> Str
	palette_word = |p| {
		swatch_word = |sw|
			match sw {
				Same(n) => "#${Mobile.hex6(n)}"
				LightDark({ light, dark }) => "#${Mobile.hex6(light)}/#${Mobile.hex6(dark)}"
			}
		entry = |token, field|
			match field {
				Set(sw) => [Str.concat(token, Str.concat("=", swatch_word(sw)))]
				Inherit => []
			}
		Str.join_with(
			[]
				.concat(entry("primary", p.primary))
				.concat(entry("on-primary", p.on_primary))
				.concat(entry("surface", p.surface))
				.concat(entry("on-surface", p.on_surface))
				.concat(entry("secondary", p.secondary))
				.concat(entry("error", p.error))
				.concat(entry("outline", p.outline)),
			";",
		)
	}

	# --- Builders: containers ---

	## A column: `Mobile.column([Mobile.spacing(12), Mobile.align_x(Center)], kids)`.
	column : List(Mobile.Prop(s, Mobile.Column)), List(View(s)) -> View(s)
	column = |props, children| View.node("column", flat(props), children)

	## A row: children side by side.
	row : List(Mobile.Prop(s, Mobile.Row)), List(View(s)) -> View(s)
	row = |props, children| View.node("row", flat(props), children)

	## A column that scrolls when its children are higher than its room. `ctx.scroll_to!` brings a
	## child with an `id` into view.
	scroll : List(Mobile.Prop(s, Mobile.Scroll)), List(View(s)) -> View(s)
	scroll = |props, children| View.node("scroll", flat(props), children)

	## The first child fills it, and the others lie on it, each at its `anchor` inside `padding`: the controls
	## over the picture of a game. A finger beside them is on the first child.
	overlay : List(Mobile.Prop(s, Mobile.Overlay)), List(View(s)) -> View(s)
	overlay = |props, children| View.node("overlay", flat(props), children)

	## A scrolling list; each child is one row.
	list : List(Mobile.Prop(s, Mobile.ListBox)), List(View(s)) -> View(s)
	list = |props, rows| View.node("list", flat(props), rows)

	## A `list` of a long keyed list that mounts only the rows in view (the lazy `{#each}`,
	## Android). The list has one item for each place of the list: a place that is not mounted
	## is an empty item as high as the rows drawn, and the host asks the engine for the rows in
	## view, plus `overscan` rows past each edge, and for the row that holds the focus (it stays
	## mounted while it is scrolled out). The model keeps no window: `on_range` of the options
	## gets the rows in view (`Lazy.Shown`). A host with no layout (the recording sink,
	## `TestHost`) mounts places `[0, initial)`. Item writes, `drop` and edit reports are as for
	## `Lift.each`.
	each_lazy : List(Mobile.Prop(s, Mobile.ListBox)), Lens(s, List(a)), (a -> Str), Lazy(s), View(a) -> View(s)
	each_lazy = |props, lens, key, opts, item| View.node("list", flat(props), [Lift.each_lazy(lens, key, opts, item)])

	## `each_lazy` over the items of the list that `keep` keeps (`{#each xs.keep_if(f) ... lazy}`).
	each_lazy_kept : List(Mobile.Prop(s, Mobile.ListBox)), Lens(s, List(a)), (a -> Bool), (a -> Str), Lazy(s), View(a) -> View(s)
	each_lazy_kept = |props, lens, keep, key, opts, item| View.node("list", flat(props), [Lift.each_lazy_kept(lens, keep, key, opts, item)])

	## A column whose `submit_button` sends `submit`.
	form : List(Mobile.Prop(s, Mobile.Form)), List(View(s)) -> View(s)
	form = |props, children| View.node("form", flat(props), children)

	# --- Builders: content and controls ---

	## A label: `Mobile.text([Mobile.text_style(TitleLarge)], [View.text("Todo")])`.
	text : List(Mobile.Prop(s, Mobile.Text)), List(View(s)) -> View(s)
	text = |props, children| View.node("text", flat(props), children)

	## A button titled by its children.
	button : List(Mobile.Prop(s, Mobile.Button)), List(View(s)) -> View(s)
	button = |props, children| View.node("button", flat(props), children)

	## A button that submits its `form`.
	submit_button : List(Mobile.Prop(s, Mobile.Button)), List(View(s)) -> View(s)
	submit_button = |props, children| View.node("button", [Static("submit", "")].concat(flat(props)), children)

	## An editable text field.
	text_field : List(Mobile.Prop(s, Mobile.TextField)) -> View(s)
	text_field = |props| View.node("text-field", flat(props), [])

	## A checkbox; set its title with `title` or `title_of`.
	checkbox : List(Mobile.Prop(s, Mobile.Checkbox)) -> View(s)
	checkbox = |props| View.node("checkbox", flat(props), [])

	## An on/off switch; set its title with `title` or `title_of`, its state with `checked_of`.
	switch : List(Mobile.Prop(s, Mobile.Switch)) -> View(s)
	switch = |props| View.node("switch", flat(props), [])

	## A slider from `min` to `max`; `number_of` gives the value: `Mobile.slider(0, 10, [Mobile.number_of(|m| m.volume)])`.
	slider : n, n, List(Mobile.Prop(s, Mobile.Slider)) -> View(s) where [n.to_f64 : n -> F64]
	slider = |min, max, props| View.node("slider", [Static("min", Mobile.amount_word(min)), Static("max", Mobile.amount_word(max))].concat(flat(props)), [])

	## A picker of `choices`; `selected_of` gives the selected title.
	picker : List(Str), List(Mobile.Prop(s, Mobile.Choice)) -> View(s)
	picker = |choices, props| View.node("picker", [Static("choices", Mobile.choices_word(choices))].concat(flat(props)), [])

	## A bar up to `max`; `progress_of` gives the value: `Mobile.progress(10, [Mobile.progress_of(|m| m.done)])`.
	progress : n, List(Mobile.Prop(s, Mobile.Progress)) -> View(s) where [n.to_f64 : n -> F64]
	progress = |max, props| View.node("progress", [Static("max", Mobile.amount_word(max))].concat(flat(props)), [])

	## A busy spinner. Give it an `aria_label`, and take it away when the work is done.
	busy : List(Mobile.Prop(s, Mobile.Progress)) -> View(s)
	busy = |props| View.node("progress", [Static("indeterminate", "")].concat(flat(props)), [])

	# --- Props: every element ---

	width : Mobile.Length -> Mobile.Prop(s, w)
	width = |l| Mobile.Prop.static("width", Mobile.length_word(l))

	height : Mobile.Length -> Mobile.Prop(s, w)
	height = |l| Mobile.Prop.static("height", Mobile.length_word(l))

	id : Str -> Mobile.Prop(s, w)
	id = |t| Mobile.Prop.static("id", t)

	## The accessible name of an element.
	aria_label : Str -> Mobile.Prop(s, w)
	aria_label = |t| Mobile.Prop.static("aria-label", t)

	## An accessible name that follows the model.
	aria_label_of : (s -> Str) -> Mobile.Prop(s, w)
	aria_label_of = |f| Mobile.Prop.one(Hole(11, "aria-label", View.str_fn(f)))

	## The drawn state of an element, with the timing of its changes (`MobileAnim.Pose`). The host
	## plays each change of a number from the drawn value to the new value; the first value applies at once.
	pose : MobileAnim.Pose -> Mobile.Prop(s, w)
	pose = |p| Mobile.Prop.static("pose", MobileAnim.pose_word(p))

	## A pose that follows the model.
	pose_of : (s -> MobileAnim.Pose) -> Mobile.Prop(s, w)
	pose_of = |f| Mobile.Prop.one(Hole(11, "pose", View.str_fn(|s| MobileAnim.pose_word(f(s)))))

	## The place of a child of an `overlay` (default `TopStart`).
	anchor : Mobile.Anchor -> Mobile.Prop(s, w)
	anchor = |a| Mobile.Prop.static("anchor", Mobile.anchor_word(a))

	# --- Props: containers ---

	## The background. A finger on it does not reach what is under the element in an `overlay`.
	fill : Mobile.Fill -> Mobile.Prop(s, w) where [w.accepts_fill : w -> {}]
	fill = |f| Mobile.Prop.static("fill", Mobile.fill_word(f))

	## The round corners of `fill`, in dp or pt.
	radius : U32 -> Mobile.Prop(s, w) where [w.accepts_fill : w -> {}]
	radius = |n| Mobile.Prop.static("radius", n.to_str())

	spacing : U32 -> Mobile.Prop(s, w) where [w.accepts_spacing : w -> {}]
	spacing = |n| Mobile.Prop.static("spacing", n.to_str())

	padding : Mobile.Insets -> Mobile.Prop(s, w) where [w.accepts_padding : w -> {}]
	padding = |i| Mobile.Prop.static("padding", Mobile.insets_word(i))

	## Where a column or form places its children across its width.
	align_x : Mobile.HorizontalAlign -> Mobile.Prop(s, w) where [w.accepts_align_x : w -> {}]
	align_x = |a| Mobile.Prop.static("align", Mobile.horizontal_align_word(a))

	## Where a row places its children across its height.
	align_y : Mobile.VerticalAlign -> Mobile.Prop(s, w) where [w.accepts_align_y : w -> {}]
	align_y = |a| Mobile.Prop.static("align", Mobile.vertical_align_word(a))

	## Colors for the subtree of a container.
	palette : Mobile.Palette -> Mobile.Prop(s, w) where [w.accepts_palette : w -> {}]
	palette = |p| Mobile.Prop.static("palette", Mobile.palette_word(p))

	## A palette that follows the model.
	palette_of : (s -> Mobile.Palette) -> Mobile.Prop(s, w) where [w.accepts_palette : w -> {}]
	palette_of = |f| Mobile.Prop.one(Hole(11, "palette", View.str_fn(|s| Mobile.palette_word(f(s)))))

	# --- Props: text and buttons ---

	text_style : Mobile.TextStyle -> Mobile.Prop(s, w) where [w.accepts_text : w -> {}]
	text_style = |t| Mobile.Prop.static("text-style", Mobile.text_style_word(t))

	color : Mobile.Color -> Mobile.Prop(s, w) where [w.accepts_ink : w -> {}]
	color = |c| Mobile.Prop.static("color", Mobile.color_word(c))

	color_of : (s -> Mobile.Color) -> Mobile.Prop(s, w) where [w.accepts_ink : w -> {}]
	color_of = |f| Mobile.Prop.one(Hole(11, "color", View.str_fn(|s| Mobile.color_word(f(s)))))

	variant : Mobile.ButtonVariant -> Mobile.Prop(s, w) where [w.accepts_press : w -> {}]
	variant = |v| Mobile.Prop.static("variant", Mobile.button_variant_word(v))

	# --- Props: controls ---

	enabled_of : (s -> Bool) -> Mobile.Prop(s, w) where [w.accepts_control : w -> {}]
	enabled_of = |f| Mobile.Prop.one(Hole(11, "enabled", View.str_fn(|s| Mobile.bool_word(f(s)))))

	placeholder : Str -> Mobile.Prop(s, w) where [w.accepts_field : w -> {}]
	placeholder = |t| Mobile.Prop.static("placeholder", t)

	## The text of a text field (kind 12, live).
	value_of : (s -> Str) -> Mobile.Prop(s, w) where [w.accepts_edit : w -> {}]
	value_of = |f| Mobile.Prop.one(Hole(12, "value", View.str_fn(f)))

	title : Str -> Mobile.Prop(s, w) where [w.accepts_check : w -> {}]
	title = |t| Mobile.Prop.static("title", t)

	title_of : (s -> Str) -> Mobile.Prop(s, w) where [w.accepts_check : w -> {}]
	title_of = |f| Mobile.Prop.one(Hole(11, "title", View.str_fn(f)))

	checked_of : (s -> Bool) -> Mobile.Prop(s, w) where [w.accepts_check : w -> {}]
	checked_of = |f| Mobile.Prop.one(Hole(11, "checked", View.str_fn(|s| Mobile.bool_word(f(s)))))

	## The selected title of a picker (kind 12, live).
	selected_of : (s -> Str) -> Mobile.Prop(s, w) where [w.accepts_choose : w -> {}]
	selected_of = |f| Mobile.Prop.one(Hole(12, "value", View.str_fn(f)))

	## The done part of a `progress`, any number type. Under 0 is an empty bar, over the `max` a full one.
	progress_of : (s -> n) -> Mobile.Prop(s, w) where [w.accepts_meter : w -> {}, n.to_f64 : n -> F64]
	progress_of = |f| Mobile.Prop.one(Hole(11, "value", View.str_fn(|s| Mobile.amount_word(f(s)))))

	# --- Props: text field and slider ---

	## With `Bool.True` the text is hidden (a password).
	secure : Bool -> Mobile.Prop(s, w) where [w.accepts_entry : w -> {}]
	secure = |on| if (on) Mobile.Prop.static("secure", "") else Mobile.Prop.wrap([])

	keyboard : Mobile.Keyboard -> Mobile.Prop(s, w) where [w.accepts_entry : w -> {}]
	keyboard = |k| Mobile.Prop.static("keyboard", Mobile.keyboard_word(k))

	## The rows of the field; more than 1 takes line breaks.
	lines : U32 -> Mobile.Prop(s, w) where [w.accepts_entry : w -> {}]
	lines = |n| Mobile.Prop.static("lines", n.to_str())

	autofill : Mobile.Autofill -> Mobile.Prop(s, w) where [w.accepts_entry : w -> {}]
	autofill = |a| Mobile.Prop.static("autofill", Mobile.autofill_word(a))

	## The step of a slider (default 1).
	step : n -> Mobile.Prop(s, w) where [w.accepts_range : w -> {}, n.to_f64 : n -> F64]
	step = |n| Mobile.Prop.static("step", Mobile.amount_word(n))

	## The value of a slider (kind 12, live).
	number_of : (s -> n) -> Mobile.Prop(s, w) where [w.accepts_range : w -> {}, n.to_f64 : n -> F64]
	number_of = |f| Mobile.Prop.one(Hole(12, "value", View.str_fn(|s| Mobile.amount_word(f(s)))))

	## The value of a slider after each move.
	on_number : (F64, s -> s) -> Mobile.Prop(s, w) where [w.accepts_range : w -> {}]
	on_number = |k| Mobile.Prop.one(
		On(
			"input",
			0,
			Pure(
				|s, _, _, ev|
					match F64.from_str(ev) {
						Ok(n) => k(n, s)
						Err(_) => s
					},
			),
		),
	)

	# --- Props: events ---

	on_click : (s -> s) -> Mobile.Prop(s, w) where [w.accepts_press : w -> {}]
	on_click = |k| Mobile.Prop.one(On("click", 0, Pure(|s, _, _, _| k(s))))

	## The text of a text field after each edit.
	on_input : (Str, s -> s) -> Mobile.Prop(s, w) where [w.accepts_edit : w -> {}]
	on_input = |k| Mobile.Prop.one(On("input", 0, Pure(|s, _, _, ev| k(ev, s))))

	on_toggle : (Bool, s -> s) -> Mobile.Prop(s, w) where [w.accepts_check : w -> {}]
	on_toggle = |k| Mobile.Prop.one(On("change", 0, Pure(|s, _, _, ev| k(ev == "true", s))))

	## The chosen title of a picker.
	on_change : (Str, s -> s) -> Mobile.Prop(s, w) where [w.accepts_choose : w -> {}]
	on_change = |k| Mobile.Prop.one(On("change", 0, Pure(|s, _, _, ev| k(ev, s))))

	on_submit : (s -> s) -> Mobile.Prop(s, w) where [w.accepts_submit : w -> {}]
	on_submit = |k| Mobile.Prop.one(On("submit", 0, Pure(|s, _, _, _| k(s))))
}

# The core attributes of an element's props (the types are erased here, once).
flat : List(Mobile.Prop(s, w)) -> List(Attr(s))
flat = |props| props.join_map(|p| p.attrs())

## A group of props gives the attributes of its parts in order.
expect {
	a : Mobile.Prop({}, {})
	a = Mobile.Prop.static("id", "x")
	b : Mobile.Prop({}, {})
	b = Mobile.Prop.static("width", "fill")
	match flat([Mobile.Prop.all([a, b])]) {
		[Static("id", "x"), Static("width", "fill")] => True
		_ => False
	}
}

## `pose` is the attribute `pose` with the pose text, static or as a hole of kind 11.
expect {
	a : Mobile.Prop({}, {})
	a = Mobile.pose({ dy: 320 })
	b : Mobile.Prop({}, {})
	b = Mobile.pose_of(|_| { opacity: 0 })
	match flat([a, b]) {
		[Static("pose", "pose duration=300 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=100%25{transform:translate(0,320)}"), Hole(11, "pose", _)] => True
		_ => False
	}
}

## Lengths use the mobile words.
expect {
	cases : List(Mobile.Length)
	cases = [Wrap, Fill, Fixed(48), AtLeast(8), AtMost(400)]
	Str.join_with(cases.map(Mobile.length_word), " ") == "wrap fill fixed:48 min:8 max:400"
}

## Insets expand to four numbers: start, top, end, bottom.
expect {
	cases : List(Mobile.Insets)
	cases = [Zero, All(12), Axes({ horizontal: 8, vertical: 4 }), Each({ top: 4 }), Each({ start: 1, end: 3 })]
	Str.join_with(cases.map(Mobile.insets_word), "\n") == "0 0 0 0\n12 12 12 12\n8 4 8 4\n0 4 0 0\n1 0 3 0"
}

## Each enum encoder gives its words in the order of the type.
expect {
	aligns : List(Mobile.HorizontalAlign)
	aligns = [Start, Center, End]
	valigns : List(Mobile.VerticalAlign)
	valigns = [Top, Center, Bottom]
	colors : List(Mobile.Color)
	colors = [Primary, OnPrimary, Surface, OnSurface, Secondary, Error, Outline, Transparent]
	styles : List(Mobile.TextStyle)
	styles = [DisplayLarge, HeadlineMedium, TitleLarge, BodyLarge, BodyMedium, LabelLarge, LabelSmall]
	variants : List(Mobile.ButtonVariant)
	variants = [Filled, Tonal, Outlined, Text, Elevated]
	Str.join_with(aligns.map(Mobile.horizontal_align_word), " ") == "start center end"
		and Str.join_with(valigns.map(Mobile.vertical_align_word), " ") == "top center bottom"
		and Str.join_with(colors.map(Mobile.color_word), " ") == "primary on-primary surface on-surface secondary error outline transparent"
		and Str.join_with(styles.map(Mobile.text_style_word), " ") == "display-large headline-medium title-large body-large body-medium label-large label-small"
		and Str.join_with(variants.map(Mobile.button_variant_word), " ") == "filled tonal outlined text elevated"
		and Mobile.bool_word(True) == "true"
		and Mobile.bool_word(False) == "false"
}

## Each presentation has its wire word.
expect {
	Mobile.present_word(Push) == "push"
}

expect {
	Mobile.present_word(Sheet) == "sheet"
}

expect {
	Mobile.present_word(HalfSheet) == "half-sheet"
}

expect {
	Mobile.present_word(Cover) == "cover"
}

## Each button role has its wire word.
expect {
	Mobile.button_role_word(Default) == "default"
}

expect {
	Mobile.button_role_word(Cancel) == "cancel"
}

expect {
	Mobile.button_role_word(Destructive) == "destructive"
}

## Each bar size has its wire word.
expect {
	Mobile.bar_size_word(Small) == "small"
}

expect {
	Mobile.bar_size_word(Large) == "large"
}

## A hex color is `#` and six lowercase digits; a number above 0xffffff keeps its low 24 bits.
expect {
	cases : List(Mobile.Color)
	cases = [Hex(0xff0000), Hex(0), Hex(0x0a0b0c), Hex(0xABCDEF), Hex(0x1abcdef)]
	Str.join_with(cases.map(Mobile.color_word), " ") == "#ff0000 #000000 #0a0b0c #abcdef #abcdef"
}

## A fill has the words of a color, and `Rgba` is eight digits.
expect {
	cases : List(Mobile.Fill)
	cases = [Primary, OnPrimary, Surface, OnSurface, Secondary, Error, Outline, Transparent, Hex(0x0a0b0c), Rgba(28, 26, 23, 184), Rgba(0, 0, 0, 5), Rgba(255, 255, 255, 255)]
	Str.join_with(cases.map(Mobile.fill_word), " ") == "primary on-primary surface on-surface secondary error outline transparent #0a0b0c #1c1a17b8 #00000005 #ffffffff"
}

expect {
	cases : List(Mobile.Anchor)
	cases = [TopStart, Top, TopEnd, Start, Center, End, BottomStart, Bottom, BottomEnd]
	Str.join_with(cases.map(Mobile.anchor_word), " ") == "top-start top top-end start center end bottom-start bottom bottom-end"
}

## A panel over a picture.
expect {
	view : View({})
	view = Mobile.overlay(
		[Mobile.padding(All(8))],
		[
			Mobile.column([], []),
			Mobile.row([Mobile.anchor(BottomEnd), Mobile.fill(Rgba(0, 0, 0, 128)), Mobile.radius(12)], []),
		],
	)
	View.render(view, {}) == "<overlay padding=\"8 8 8 8\"><column></column><row anchor=\"bottom-end\" fill=\"#00000080\" radius=\"12\"></row></overlay>"
}

## Choices are one title a line; a line break inside a title is a space.
expect {
	Mobile.choices_word(["Low", "High"]) == "Low\nHigh"
		and Mobile.choices_word([]) == ""
		and Mobile.choices_word(["a\nb", "c\rd"]) == "a b\nc d"
}

## Any number type is the text of an F64; a NaN and an infinity stay a text that a host can read.
expect {
	sent : U64
	sent = 5000000000
	zero : F64
	zero = 0
	[Mobile.amount_word(sent), Mobile.amount_word(-3.I64), Mobile.amount_word(0.25), Mobile.amount_word(7), Mobile.amount_word(1e300.F64), Mobile.amount_word(zero / zero), Mobile.amount_word(1 / zero)]
		== ["5000000000", "-3", "0.25", "7", "1e300", "nan", "inf"]
}

## A bar has its `max` and a `value` of kind 11; a spinner has `indeterminate` and no value.
expect {
	bar : View({ done : U64 })
	bar = Mobile.progress(10, [Mobile.progress_of(|m| m.done), Mobile.aria_label("Upload")])
	spinner : View({ done : U64 })
	spinner = Mobile.busy([Mobile.aria_label("Loading")])
	prop : Mobile.Prop({}, Mobile.Progress)
	prop = Mobile.progress_of(|_| 0.5)
	View.render(bar, { done: 3 }) == "<progress max=\"10\" value=\"3\" aria-label=\"Upload\"></progress>"
		and View.render(spinner, { done: 3 }) == "<progress indeterminate=\"\" aria-label=\"Loading\"></progress>"
		and first_hole(Mobile.Prop.attrs(prop)) == Ok((11, "value"))
}

## The counter twin: tags and attributes in builder order.
expect {
	view : View({ count : I64 })
	view = Mobile.column(
		[Mobile.spacing(12), Mobile.padding(All(20)), Mobile.align_x(Center)],
		[
			Mobile.text([Mobile.text_style(DisplayLarge)], [View.text_of(|m| m.count.to_str())]),
			Mobile.row(
				[Mobile.spacing(8)],
				[
					Mobile.button([Mobile.on_click(|m| { count: m.count - 1 })], [View.text("-")]),
					Mobile.button([Mobile.on_click(|_| { count: 0 })], [View.text("Reset")]),
					Mobile.button([Mobile.variant(Filled), Mobile.on_click(|m| { count: m.count + 1 })], [View.text("+")]),
				],
			),
		],
	)
	View.render(view, { count: 7 }) == "<column spacing=\"12\" padding=\"20 20 20 20\" align=\"center\"><text text-style=\"display-large\">7</text><row spacing=\"8\"><button>-</button><button>Reset</button><button variant=\"filled\">+</button></row></column>"
}

## The rows twin: submit, choices, a live value and `checked` as a word.
expect {
	view : View({ draft : Str, filter : Str })
	view = Mobile.form(
		[Mobile.on_submit(|m| m)],
		[
			Mobile.text_field([Mobile.value_of(|m| m.draft), Mobile.placeholder("Add")]),
			Mobile.submit_button([Mobile.variant(Filled)], [View.text("Add")]),
			Mobile.picker(["All", "Active", "Done"], [Mobile.selected_of(|m| m.filter)]),
			Mobile.list([], [Mobile.row([], [Mobile.checkbox([Mobile.title_of(|m| m.draft), Mobile.checked_of(|_| Bool.False)])])]),
		],
	)
	View.render(view, { draft: "Ada", filter: "All" })
		== "<form><text-field value=\"Ada\" placeholder=\"Add\"></text-field><button submit=\"\" variant=\"filled\">Add</button><picker choices=\"All\nActive\nDone\" value=\"All\"></picker><list><row><checkbox title=\"Ada\" checked=\"false\"></checkbox></row></list></form>"
}

hole_of : Attr(s) -> Try((U8, Str), [NotHole])
hole_of = |a|
	match a {
		Hole(k, n, _) => Ok((k, n))
		_ => Err(NotHole)
	}

first_hole : List(Attr(s)) -> Try((U8, Str), [NotHole])
first_hole = |attrs|
	match attrs {
		[a, ..] => hole_of(a)
		[] => Err(NotHole)
	}

## Live values are kind 12, words are kind 11.
expect {
	got : List(Try((U8, Str), [NotHole]))
	got = [
		Mobile.Prop.attrs(Mobile.value_of(|_| "")),
		Mobile.Prop.attrs(Mobile.selected_of(|_| "")),
		Mobile.Prop.attrs(Mobile.checked_of(|_| Bool.True)),
		Mobile.Prop.attrs(Mobile.title_of(|_| "")),
		Mobile.Prop.attrs(Mobile.enabled_of(|_| Bool.True)),
		Mobile.Prop.attrs(Mobile.color_of(|_| Primary)),
		Mobile.Prop.attrs(Mobile.aria_label_of(|_| "")),
	].map(first_hole)
	got == [Ok((12, "value")), Ok((12, "value")), Ok((11, "checked")), Ok((11, "title")), Ok((11, "enabled")), Ok((11, "color")), Ok((11, "aria-label"))]
}

## Each axis prop writes `align`; a hex color is a word.
expect {
	column : View({})
	column = Mobile.column([Mobile.align_x(End)], [])
	row : View({})
	row = Mobile.row([Mobile.align_y(Bottom)], [Mobile.text([Mobile.color(Hex(0x112233))], [])])
	View.render(column, {}) == "<column align=\"end\"></column>" and View.render(row, {}) == "<row align=\"bottom\"><text color=\"#112233\"></text></row>"
}

## The palette wire: empty, one entry, two entries in field order with light before dark.
expect {
	empty : Mobile.Palette
	empty = {}
	one : Mobile.Palette
	one = { primary: Set(Same(0x006a6a)) }
	two : Mobile.Palette
	two = { outline: Set(Same(1)), primary: Set(LightDark({ light: 0x6750a4, dark: 0xd0bcff })) }
	words : Mobile.Palette
	words = { on_primary: Set(Same(3)), on_surface: Set(Same(4)) }
	skip : Mobile.Palette
	skip = { primary: Inherit, error: Inherit }
	all : Mobile.Palette
	all = { outline: Set(Same(7)), error: Set(Same(6)), secondary: Set(Same(5)), on_surface: Set(Same(4)), surface: Set(Same(3)), on_primary: Set(Same(2)), primary: Set(Same(1)) }
	Mobile.palette_word(empty) == ""
		and Mobile.palette_word(one) == "primary=#006a6a"
		and Mobile.palette_word(two) == "primary=#6750a4/#d0bcff;outline=#000001"
		and Mobile.palette_word(words) == "on-primary=#000003;on-surface=#000004"
		and Mobile.palette_word(skip) == ""
		and Mobile.palette_word(all) == "primary=#000001;on-primary=#000002;surface=#000003;on-surface=#000004;secondary=#000005;error=#000006;outline=#000007"
}

## Each palette token is the `color_word` of the same semantic color.
expect {
	Mobile.palette_word({ primary: Set(Same(1)) }) == "${Mobile.color_word(Primary)}=#000001"
		and Mobile.palette_word({ on_primary: Set(Same(1)) }) == "${Mobile.color_word(OnPrimary)}=#000001"
		and Mobile.palette_word({ surface: Set(Same(1)) }) == "${Mobile.color_word(Surface)}=#000001"
		and Mobile.palette_word({ on_surface: Set(Same(1)) }) == "${Mobile.color_word(OnSurface)}=#000001"
		and Mobile.palette_word({ secondary: Set(Same(1)) }) == "${Mobile.color_word(Secondary)}=#000001"
		and Mobile.palette_word({ error: Set(Same(1)) }) == "${Mobile.color_word(Error)}=#000001"
		and Mobile.palette_word({ outline: Set(Same(1)) }) == "${Mobile.color_word(Outline)}=#000001"
}

## The palette attribute is a word on four containers; `palette_of` is a kind 11 hole.
expect {
	view : View({})
	view = Mobile.column([Mobile.palette({ error: Set(Same(0xb3261e)) })], [])
	others : List(View({}))
	others = [
		Mobile.row([Mobile.palette({ surface: Set(Same(2)) })], []),
		Mobile.list([Mobile.palette({ surface: Set(Same(2)) })], []),
		Mobile.form([Mobile.palette({ surface: Set(Same(2)) })], []),
	]
	hole : Mobile.Prop({}, Mobile.Column)
	hole = Mobile.palette_of(|_| {})
	View.render(view, {}) == "<column palette=\"error=#b3261e\"></column>"
		and others.map(|v| View.render(v, {})) == ["<row palette=\"surface=#000002\"></row>", "<list palette=\"surface=#000002\"></list>", "<form palette=\"surface=#000002\"></form>"]
		and first_hole(Mobile.Prop.attrs(hole)) == Ok((11, "palette"))
}

CounterModel : { count : I64 }

counter_view : View(CounterModel)
counter_view = Mobile.column(
	[],
	[
		Mobile.button([Mobile.on_click(|m| { count: m.count - 1 })], [View.text("-")]),
		Mobile.button([Mobile.on_click(|_| { count: 0 })], [View.text("Reset")]),
		Mobile.button([Mobile.on_click(|m| { count: m.count + 1 })], [View.text("+")]),
	],
)

## A click event runs the handler of the button.
expect {
	h0 = TestHost.start(counter_view, { count: 0 })
	h1 = h0.fire_on("button", 2, "click", "")
	h2 = h1.fire_on("button", 2, "click", "")
	h3 = h2.fire_on("button", 2, "click", "")
	h4 = h3.fire_on("button", 0, "click", "")
	h5 = h4.fire_on("button", 1, "click", "")
	h4.model().count == 2 and h5.model().count == 0 and [h1, h2, h3, h4, h5].all(|h| h.lawful())
}

Todo : { title : Str, done : Bool }

RowsModel : { draft : Str, todos : List(Todo), filter : Str }

shows : Str, Todo -> Bool
shows = |filter, t| filter == "All" or (filter == "Done") == t.done

rows_view : View(RowsModel)
rows_view = {
	visible = Lens.filtered(Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) }), |m, t| shows(m.filter, t), |t| t.title)
	Mobile.column(
		[],
		[
			Mobile.form(
				[Mobile.on_submit(|m| { ..m, todos: m.todos.append({ title: m.draft, done: Bool.False }), draft: "" })],
				[
					Mobile.text_field([Mobile.value_of(|m| m.draft), Mobile.on_input(|t, m| { ..m, draft: t })]),
					Mobile.picker(["All", "Done"], [Mobile.selected_of(|m| m.filter), Mobile.on_change(|t, m| { ..m, filter: t })]),
				],
			),
			Mobile.list(
				[],
				[
					Lift.each(
						visible,
						|t| t.title,
						Mobile.row([], [Mobile.checkbox([Mobile.title_of(|t| t.title), Mobile.checked_of(|t| t.done), Mobile.on_toggle(|on, t| { ..t, done: on })])]),
					),
				],
			),
		],
	)
}

## Each control decodes its event; the mounted rows follow the filter.
expect {
	h0 = TestHost.start(rows_view, { draft: "", todos: [], filter: "All" })
	h1 = h0.fire_on("text-field", 0, "input", "Ada")
	h2 = h1.fire_on("form", 0, "submit", "")
	h3 = h2.fire_on("checkbox", 0, "change", "true")
	h4 = h3.fire_on("checkbox", 0, "change", "false")
	h5 = h4.fire_on("picker", 0, "change", "Done")
	h6 = h3.fire_on("picker", 0, "change", "Done")
	h1.model().draft == "Ada"
		and h2.model().todos == [{ title: "Ada", done: Bool.False }]
		and h3.model().todos == [{ title: "Ada", done: Bool.True }]
		and h4.model().todos == [{ title: "Ada", done: Bool.False }]
		and h5.model().filter == "Done"
		and h5.count("checkbox") == 0
		and h6.count("checkbox") == 1
		and [h1, h2, h3, h4, h5, h6].all(|h| h.lawful())
}

# --- each_lazy: the list of the lazy each (WN8) ---

LazyModel : { rows : List(Str), shown : Lazy.Shown }

lazy_view : View(LazyModel)
lazy_view =
	Mobile.each_lazy(
		[],
		Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }),
		|r| r,
		Lazy.{ initial: 4, on_range: |r, m| { ..m, shown: r } },
		Mobile.row([], [Mobile.text([], [View.text_of(|r| r)])]),
	)

lazy_start : {} -> TestHost(LazyModel)
lazy_start = |{}| TestHost.start(lazy_view, { rows: (0.U64..<100).iter().map(|i| "r${i.to_str()}").collect(), shown: { start: 0, end: 0, len: 0, pinned: Err(None) } })

lazy_rows : TestHost(LazyModel) -> Str
lazy_rows = |h| {
	parts = TestHost.html(h).split_on("<row><text>")
	Str.join_with(parts.drop_first(1).map(|p| p.split_on("<").first() ?? ""), " ")
}

## The lazy list: the list holds only the mounted rows, no gap and no filler; the host has no
## layout, so the places are `[0, initial)`, and a `scroll` moves them.
expect {
	h0 = lazy_start({})
	h1 = TestHost.scroll(h0, "list", 20, 3)
	lazy_rows(h0) == "r0 r1 r2 r3"
		and h0.range("list") == Ok({ start: 0, end: 4, len: 100, pinned: Err(None) })
		and h0.lawful()
		and lazy_rows(h1) == "r20 r21 r22"
		and h1.range("list") == Ok({ start: 20, end: 23, len: 100, pinned: Err(None) })
		and h1.lawful()
		and h1.model().shown == { start: 20, end: 23, len: 100, pinned: Err(None) }
}

## `each_lazy_kept` counts the places of the kept list only.
expect {
	h = TestHost.start(
		Mobile.each_lazy_kept(
			[],
			Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }),
			|r| r != "b",
			|r| r,
			Lazy.{ initial: 2 },
			Mobile.row([], [Mobile.text([], [View.text_of(|r| r)])]),
		),
		{ rows: ["a", "b", "c", "d"] },
	)
	lazy_rows_of(h) == "a c" and h.range("list") == Ok({ start: 0, end: 2, len: 3, pinned: Err(None) }) and h.lawful()
}

lazy_rows_of : TestHost({ rows : List(Str) }) -> Str
lazy_rows_of = |h| {
	parts = TestHost.html(h).split_on("<row><text>")
	Str.join_with(parts.drop_first(1).map(|p| p.split_on("<").first() ?? ""), " ")
}
