import Color

## A style: plain data with no model and no widget type, so it can be a
## top-level constant, compared, stored in a model and shared between widget
## kinds (a `Prop` cannot be: its widget type is fixed by the first widget).
##
## **Inline CSS (recommended).** A string literal is a style:
## `Dvui.style("display: flex; gap: 8px; padding: 4px 8px")`, also with
## interpolation (`"width: ${w}px"`) and from the model
## (`Dvui.style_of(|t| if t.done "text-decoration: line-through" else "")`).
## The declarations are CSS at inline specificity: they beat the window's
## stylesheets (`Dvui.stylesheet`), and `!important` in a sheet beats them.
## `Style.css(text)` makes one from a `Str` that is not a literal.
##
## **Typed fields (deprecated).** Every field has a default that writes no prop.
## Build it as a record (`{ pad: Same(16), bg: Token(Surface) }`) or fluently
## (`Style.new.pad(16).gap(8).bg(Token(Surface))`). The typed fields keep
## working as inline declarations, in field order, before the `css` text; they
## will be removed in a later release: prefer `class` with a stylesheet, or a CSS
## string. A style is not checked per widget kind: a `gap` on a button is
## ignored by the host.
Style := {
	width : Style.Size ?? Fit,
	height : Style.Size ?? Fit,
	min_width : U32 ?? 0,
	max_width : U32 ?? 0,
	min_height : U32 ?? 0,
	max_height : U32 ?? 0,
	pad : Style.Edges ?? Same(0),
	gap : U32 ?? 0,
	align : Style.Align ?? Auto,
	justify : Style.Justify ?? Start,
	bg : Color ?? Default,
	fg : Color ?? Default,
	border : U32 ?? 0,
	border_color : Color ?? Default,
	radius : U32 ?? 0,
	shadow : Style.Shadow ?? NoShadow,
	opacity : U8 ?? 100,
	font_size : U32 ?? 0,
	weight : Style.Weight ?? Inherit,
	italic : Bool ?? False,
	equal : Bool ?? False,

	## Inline CSS declarations (`"gap: 8px; color: var(--boink-text-muted)"`).
	css : Str ?? "",
}.{

	## A string literal is inline CSS: `Dvui.style("padding: 8px")`. Line breaks
	## and tabs become spaces (the host's wire is one line per prop).
	from_quote : Str -> Try(Style, [BadQuotedBytes(Str)])
	from_quote = |raw|
		if raw.contains("{") or raw.contains("}") {
			Err(BadQuotedBytes("inline CSS is declarations only (`gap: 8px; color: red`), not rules with { }: put rules in a stylesheet (Dvui.stylesheet)"))
		} else {
			Ok(Style.css(raw))
		}

	## An interpolated literal is inline CSS too: `Dvui.style("width: ${w}px")`.
	from_interpolation : List(Str) -> Try((Iter(Str) -> Style), [InvalidInterpolation(Str)])
	from_interpolation = |segments|
		if segments.any(|seg| seg.contains("{") or seg.contains("}")) {
			Err(InvalidInterpolation("inline CSS is declarations only, not rules with { }"))
		} else {
			Str.from_interpolation(segments).map_ok(|join| |vals| Style.css(join(vals)))
		}

	## Inline CSS from any `Str` (a literal can be passed as a `Style` directly).
	css : Str -> Style
	css = |text| { ..Style.new, css: text.replace_each("\n", " ").replace_each("\t", " ").trim() }

	## A length on one axis, border box (padding and border inside). `Pct(n)` is
	## n percent of the parent's content size in the last frame (DVUI lays out
	## from last frame's sizes: a resize settles one frame later). No weights:
	## DVUI's box has none (round2-ui.md 2.1).
	Size : [Px(U32), Fill, Fit, Pct(U8)]

	## Padding: all sides, x and y, or left, top, right, bottom.
	Edges : [Same(U32), Xy(U32, U32), Each(U32, U32, U32, U32)]

	## Cross-axis alignment (`Auto`: the parent's, writes no prop).
	Align : [Auto, Start, Center, End, Stretch]

	## Where the free main-axis space goes. Has no effect when a child is `Fill`.
	Justify : [Start, Center, End, Between, Evenly]

	## Offset x, offset y, blur, color.
	Shadow : [NoShadow, Drop(I32, I32, U32, Color)]

	## DVUI fonts have two weights (`Inherit`: the parent's, writes no prop).
	Weight : [Inherit, Regular, Bold]

	## `Clip` and `Ellipsis` are one line; `Words` breaks lines at spaces (`Dvui.wrap`).
	Wrap : [Clip, Ellipsis, Words]

	## The scroll axis of `Dvui.scroll` and the split axis of `Dvui.split`.
	Axis : [Vertical, Horizontal, Both]

	## Where a label's text sits in a label wider than it (`Dvui.text_align`).
	TextAlign : [Left, Center, Right]

	## The pointer over a node (`Dvui.cursor`). A button shows `Pointer` by itself.
	Cursor : [Default, Pointer, Text, Move, NotAllowed, Wait, Crosshair]

	## Batch 3B. How an image fills a box of another shape (`Dvui.fit`): `Contain`
	## (whole image, aspect kept), `Cover` (box filled, aspect kept, cropped), `Fill`
	## (stretched), `None` (natural size, cropped).
	Fit : [Contain, Cover, Fill, None]

	## Batch 2A. Where a `popover` opens, next to its anchor (`Dvui.placement`).
	Placement : [Above, Below, Start, End]

	## Which engine lays out a window (`Dvui.layout`): `Css` (the default: the Zig port
	## of Taffy, flexbox, grid, block, absolute positioning; docs/gpu/styling-css.md M3)
	## or `Dvui` (**deprecated**: DVUI's own boxes, kept for one release and then
	## removed). Without the prop, `BOINK_LAYOUT=dvui` in the environment picks Dvui.
	LayoutEngine : [Css, Dvui]

	## How many frames a window can queue for the display (`Dvui.latency`): `Low` (the
	## default, 1 frame) or `Smooth` (2 frames).
	Latency : [Low, Smooth]

	## How the children of `Dvui.animate` come in.
	Motion : [Fade, Vertical, Horizontal]

	## What the host knows about a widget (host state: no Roc call). `Dvui.styled`
	## samples a status function at five points when the view is built.
	Status : { hovered : Bool, pressed : Bool, focused : Bool, disabled : Bool }

	## The empty style: every field at its default.
	new : Style
	new = {}

	is_eq : _

	width : Style, Style.Size -> Style
	width = |s, v| { ..s, width: v }

	height : Style, Style.Size -> Style
	height = |s, v| { ..s, height: v }

	min_width : Style, U32 -> Style
	min_width = |s, v| { ..s, min_width: v }

	max_width : Style, U32 -> Style
	max_width = |s, v| { ..s, max_width: v }

	min_height : Style, U32 -> Style
	min_height = |s, v| { ..s, min_height: v }

	max_height : Style, U32 -> Style
	max_height = |s, v| { ..s, max_height: v }

	pad : Style, U32 -> Style
	pad = |s, v| { ..s, pad: Same(v) }

	pad_xy : Style, U32, U32 -> Style
	pad_xy = |s, x, y| { ..s, pad: Xy(x, y) }

	## Left, top, right, bottom.
	pad_each : Style, U32, U32, U32, U32 -> Style
	pad_each = |s, l, t, r, b| { ..s, pad: Each(l, t, r, b) }

	gap : Style, U32 -> Style
	gap = |s, v| { ..s, gap: v }

	align : Style, Style.Align -> Style
	align = |s, v| { ..s, align: v }

	justify : Style, Style.Justify -> Style
	justify = |s, v| { ..s, justify: v }

	bg : Style, Color -> Style
	bg = |s, v| { ..s, bg: v }

	fg : Style, Color -> Style
	fg = |s, v| { ..s, fg: v }

	border : Style, U32, Color -> Style
	border = |s, px, c| { ..s, border: px, border_color: c }

	radius : Style, U32 -> Style
	radius = |s, v| { ..s, radius: v }

	shadow : Style, I32, I32, U32, Color -> Style
	shadow = |s, x, y, blur, c| { ..s, shadow: Drop(x, y, blur, c) }

	## 0 (invisible) to 100 (opaque), for the node and its children.
	opacity : Style, U8 -> Style
	opacity = |s, v| { ..s, opacity: v }

	font_size : Style, U32 -> Style
	font_size = |s, v| { ..s, font_size: v }

	weight : Style, Style.Weight -> Style
	weight = |s, v| { ..s, weight: v }

	## Batch 3B: the flags of `Dvui.italic({})` and `Dvui.equal({})` as methods.
	italic : Style -> Style
	italic = |s| { ..s, italic: True }

	equal : Style -> Style
	equal = |s| { ..s, equal: True }

	# ---- presets (batch 3B; improve-B 7: Terrocotta's semantic variants) ----

	## A filled button in the theme's primary color, with hover, press, focus
	## and disabled shades: `Dvui.button([Dvui.styled(Style.primary)], ..)`.
	primary : Style.Status -> Style
	primary = |st|
		Style.new.radius(6).pad_xy(14, 6).fg(if (st.disabled) Token(TextMuted) else Token(PrimaryText))
			.border(1, if (st.focused) Token(Focus) else Token(Primary))
			.bg(if (st.disabled) Token(Control) else if (st.pressed) Token(PrimaryPress) else if (st.hovered) Token(PrimaryHover) else Token(Primary))

	## A control-colored button (the default look, with the theme's shades).
	secondary : Style.Status -> Style
	secondary = |st|
		Style.new.radius(6).pad_xy(14, 6).fg(if (st.disabled) Token(TextMuted) else Token(ControlText))
			.border(1, if (st.focused) Token(Focus) else Token(Border))
			.bg(if (st.pressed) Token(ControlPress) else if (st.hovered) Token(ControlHover) else Token(Control))

	## A destructive action in the theme's danger color.
	danger : Style.Status -> Style
	danger = |st|
		Style.new.radius(6).pad_xy(14, 6).fg(if (st.disabled) Token(TextMuted) else Token(DangerText))
			.border(1, if (st.focused) Token(Focus) else Token(Danger))
			.bg(if (st.disabled) Token(Control) else if (st.pressed) Token(DangerPress) else if (st.hovered) Token(DangerHover) else Token(Danger))

	## A button that shows only its text until the pointer is over it.
	quiet : Style.Status -> Style
	quiet = |st|
		Style.new.radius(6).pad_xy(14, 6).fg(if (st.disabled) Token(TextMuted) else Token(Text))
			.border(1, if (st.focused) Token(Focus) else Token(Surface))
			.bg(if (st.pressed) Token(SurfacePress) else if (st.hovered) Token(SurfaceHover) else Token(Surface))

	## A panel: subtle surface, border, radius, padding (Terrocotta's `Panel`).
	card : Style
	card = Style.new.pad(12).gap(8).radius(8).bg(Token(SurfaceSubtle)).border(1, Token(Border))

	## A small rounded tag of text (Terrocotta's `Badge`).
	badge : Style
	badge = Style.new.pad_xy(6, 1).radius(8).font_size(11).bg(Token(PrimaryWeak)).fg(Token(Text))

	## A section heading: larger and bold.
	heading : Style
	heading = Style.new.font_size(18).weight(Bold)

	## The props this style writes, (name, wire value), in field order;
	## fields at their default are left out.
	to_wire : Style -> List((Str, Str))
	to_wire = |s| {
		var $out = []
		$out = if (s.width != Fit) $out.append(("width", Style.size_wire(s.width))) else $out
		$out = if (s.height != Fit) $out.append(("height", Style.size_wire(s.height))) else $out
		$out = if (s.min_width != 0) $out.append(("min_width", s.min_width.to_str())) else $out
		$out = if (s.max_width != 0) $out.append(("max_width", s.max_width.to_str())) else $out
		$out = if (s.min_height != 0) $out.append(("min_height", s.min_height.to_str())) else $out
		$out = if (s.max_height != 0) $out.append(("max_height", s.max_height.to_str())) else $out
		$out = if (s.pad != Same(0)) $out.append(("pad", Style.edges_wire(s.pad))) else $out
		$out = if (s.gap != 0) $out.append(("gap", s.gap.to_str())) else $out
		$out = if (s.align != Auto) $out.append(("align", Style.align_wire(s.align))) else $out
		$out = if (s.justify != Start) $out.append(("justify", Style.justify_wire(s.justify))) else $out
		$out = if (s.bg != Default) $out.append(("bg", s.bg.to_wire())) else $out
		$out = if (s.fg != Default) $out.append(("fg", s.fg.to_wire())) else $out
		$out = if (s.border != 0) $out.append(("border", "${s.border.to_str()} ${s.border_color.to_wire()}")) else $out
		$out = if (s.radius != 0) $out.append(("radius", s.radius.to_str())) else $out
		$out = match s.shadow {
			NoShadow => $out
			Drop(x, y, b, c) => $out.append(("shadow", Style.shadow_wire(x, y, b, c)))
		}
		$out = if (s.opacity != 100) $out.append(("opacity", s.opacity.to_str())) else $out
		$out = if (s.font_size != 0) $out.append(("font_size", s.font_size.to_str())) else $out
		$out = if (s.weight != Inherit) $out.append(("weight", Style.weight_wire(s.weight))) else $out
		$out = if (s.italic) $out.append(("italic", "")) else $out
		$out = if (s.equal) $out.append(("equal", "")) else $out
		$out = if (s.css != "") $out.append(("css", s.css)) else $out
		$out
	}

	## Batch 3B. Props as the value of one packed `style` hole (`Dvui.style_of`):
	## `name\tvalue` lines. The host resets the node to its static props and
	## its other holes, then applies these lines.
	pack : List((Str, Str)) -> Str
	pack = |pairs| Str.join_with(pairs.map(|(n, v)| "${n}\t${v}"), "\n")

	## A status function's props: the base (no status), then, under the state
	## prefixes the host keeps (`hover:`, `focused:`, `pressed:`, `disabled:`),
	## each state's props that differ from what the host shows below it. The host
	## composes hover < focused < pressed < disabled, so pressed is sampled with
	## hovered and diffed against the hover sample; focused and disabled against
	## the base. A state that only removes a field (back to its default) writes
	## nothing: the base value stays, so give the state its own value instead.
	## The host takes `bg`, `fg`, `border`, `radius`, `shadow` and `opacity` in a
	## state (batch 3B: the last three paint only, no relayout); another field
	## that differs is written and reported by the check host as an unknown prop.
	sampled : (Style.Status -> Style) -> List((Str, Str))
	sampled = |f| {
		none = { hovered: False, pressed: False, focused: False, disabled: False }
		base = f(none).to_wire()
		hover = f({ ..none, hovered: True }).to_wire()
		delta = |prefix, under, w| w.keep_if(|p| !under.contains(p)).map(|(n, v)| ("${prefix}:${n}", v))
		base
			.concat(delta("hover", base, hover))
			.concat(delta("focused", base, f({ ..none, focused: True }).to_wire()))
			.concat(delta("pressed", hover, f({ ..none, hovered: True, pressed: True }).to_wire()))
			.concat(delta("disabled", base, f({ ..none, disabled: True }).to_wire()))
	}

	# ---- wire values (the host's parser contract, platforms/dvui/host/props.zig) ----

	size_wire : Style.Size -> Str
	size_wire = |sz|
		match sz {
			Px(n) => n.to_str()
			Fill => "fill"
			Fit => "fit"
			Pct(n) => "${n.to_str()}%"
		}

	edges_wire : Style.Edges -> Str
	edges_wire = |e|
		match e {
			Same(n) => n.to_str()
			Xy(x, y) => "${x.to_str()} ${y.to_str()} ${x.to_str()} ${y.to_str()}"
			Each(l, t, r, b) => "${l.to_str()} ${t.to_str()} ${r.to_str()} ${b.to_str()}"
		}

	## `Auto` is "" (the props that take it write nothing for it).
	align_wire : Style.Align -> Str
	align_wire = |a|
		match a {
			Auto => ""
			Start => "start"
			Center => "center"
			End => "end"
			Stretch => "stretch"
		}

	justify_wire : Style.Justify -> Str
	justify_wire = |j|
		match j {
			Start => "start"
			Center => "center"
			End => "end"
			Between => "between"
			Evenly => "evenly"
		}

	shadow_wire : I32, I32, U32, Color -> Str
	shadow_wire = |x, y, blur, c| "${x.to_str()} ${y.to_str()} ${blur.to_str()} ${c.to_wire()}"

	## `Inherit` is "" (the props that take it write nothing for it).
	weight_wire : Style.Weight -> Str
	weight_wire = |w|
		match w {
			Inherit => ""
			Regular => "400"
			Bold => "700"
		}

	wrap_wire : Style.Wrap -> Str
	wrap_wire = |w|
		match w {
			Clip => "clip"
			Ellipsis => "ellipsis"
			Words => "words"
		}

	axis_wire : Style.Axis -> Str
	axis_wire = |a|
		match a {
			Vertical => "y"
			Horizontal => "x"
			Both => "xy"
		}

	text_align_wire : Style.TextAlign -> Str
	text_align_wire = |a|
		match a {
			Left => "left"
			Center => "center"
			Right => "right"
		}

	cursor_wire : Style.Cursor -> Str
	cursor_wire = |c|
		match c {
			Default => "default"
			Pointer => "pointer"
			Text => "text"
			Move => "move"
			NotAllowed => "not_allowed"
			Wait => "wait"
			Crosshair => "crosshair"
		}

	fit_wire : Style.Fit -> Str
	fit_wire = |f|
		match f {
			Contain => "contain"
			Cover => "cover"
			Fill => "fill"
			None => "none"
		}

	placement_wire : Style.Placement -> Str
	placement_wire = |p|
		match p {
			Above => "above"
			Below => "below"
			Start => "start"
			End => "end"
		}

	layout_engine_wire : Style.LayoutEngine -> Str
	layout_engine_wire = |e|
		match e {
			Css => "css"
			Dvui => "dvui"
		}

	latency_wire : Style.Latency -> Str
	latency_wire = |l|
		match l {
			Low => "low"
			Smooth => "smooth"
		}

	motion_wire : Style.Motion -> Str
	motion_wire = |m|
		match m {
			Fade => "fade"
			Vertical => "vertical"
			Horizontal => "horizontal"
		}
}

expect Style.new.pad(16).gap(8).bg(Token(Surface)).to_wire() == [("pad", "16"), ("gap", "8"), ("bg", "@surface")]
expect Style.to_wire({ pad: Xy(8, 4), radius: 6 }) == [("pad", "8 4 8 4"), ("radius", "6")]
expect Style.new.border(1, 0x102030).shadow(-1, 2, 3, Token(Text)).weight(Bold).align(Center).to_wire() == [("align", "center"), ("border", "1 #102030ff"), ("shadow", "-1 2 3 @text"), ("weight", "700")]
expect {
	btn = |st| Style.new.radius(6).bg(if (st.pressed) Token(PrimaryStrong) else if (st.hovered) Token(PrimaryWeak) else Token(Primary))
	Style.sampled(btn) == [("bg", "@primary"), ("radius", "6"), ("hover:bg", "@primary_weak"), ("pressed:bg", "@primary_strong")]
}
expect {
	f = |st| Style.new.bg(if (st.disabled) Token(Control) else if (st.focused) Token(Focus) else Token(Primary))
	Style.sampled(f) == [("bg", "@primary"), ("focused:bg", "@focus"), ("disabled:bg", "@control")]
}
# A state that only resets a field writes nothing.
expect Style.sampled(|st| if (st.hovered) Style.new else Style.new.bg(Token(Surface))) == [("bg", "@surface")]
expect Style.new.pad(1) != Style.new and Style.new.pad(1) == Style.new.pad(1)
expect Style.pack([("bg", "@primary"), ("hover:bg", "@primary_hover")]) == "bg\t@primary\nhover:bg\t@primary_hover"
expect Style.new.width(Pct(50)).italic().equal().to_wire() == [("width", "50%"), ("italic", ""), ("equal", "")]
expect Style.sampled(Style.primary).contains(("pressed:bg", "@primary_press"))
# CSS M1: a string literal is inline CSS (`from_quote`), interpolation too.
expect {
	st : Style
	st = "gap: 8px;\n\tpadding: 4px"
	st.to_wire() == [("css", "gap: 8px;  padding: 4px")]
}
expect {
	w = "12"
	st : Style
	st = "width: ${w}px"
	st.to_wire() == [("css", "width: 12px")]
}
expect Style.new.pad(4).to_wire().concat(Style.css("color: red").to_wire()) == [("pad", "4"), ("css", "color: red")]
expect { ..Style.new.pad(4), css: "color: red" }.to_wire() == [("pad", "4"), ("css", "color: red")]
