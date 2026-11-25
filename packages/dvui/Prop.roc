import core.Attr
import Color
import Style

## A prop of a widget of kind `w`: zero or more core attributes. `w` is a
## phantom type: the widget function fixes it (`button : List(Prop(s, Dvui.Button)), ..`),
## and a prop that only some widgets take requires a capability method of it
## (`on_slide : .. -> Prop(s, w) where [w.accepts_slide : w -> {}]`), so a prop
## on the wrong widget is a compile error that names the widget and the
## capability. The marker types and capabilities are in `Dvui`.
##
## Erased when the view is built (`attrs`): the wire output is the core
## attributes as before, and no event or frame pays for the type.
##
## Props chain: `Dvui.pad(16).gap(8).bg(Token(Surface))` is one prop, and so is
## `Prop.all([..])`. A prop value is not shared across widget kinds (a
## non-function value cannot be polymorphic): share a `Style` instead.
Prop(s, w) := List(Attr(s)).{

	## The core attributes (what the widget function puts in its node).
	attrs : Prop(s, w) -> List(Attr(s))
	attrs = |Prop.(l)| l

	## No attributes.
	none : {} -> Prop(s, w)
	none = |{}| Prop.([])

	one : Attr(s) -> Prop(s, w)
	one = |a| Prop.([a])

	many : List(Attr(s)) -> Prop(s, w)
	many = |l| Prop.(l)

	static : Str, Str -> Prop(s, w)
	static = |n, v| Prop.([Static(n, v)])

	## Several props as one (a reusable group): `Prop.all([Dvui.pad(8), Dvui.radius(4)])`.
	all : List(Prop(s, w)) -> Prop(s, w)
	all = |ps| Prop.(ps.join_map(|p| p.attrs()))

	## Both props, in order (also the `+` operator).
	plus : Prop(s, w), Prop(s, w) -> Prop(s, w)
	plus = |Prop.(a), Prop.(b)| Prop.(a.concat(b))

	## A style's props, static (`Dvui.style`).
	of_style : Style -> Prop(s, w)
	of_style = |st| Prop.(st.to_wire().map(|(n, v)| Static(n, v)))

	## A status function's props, sampled once when the view is built (`Dvui.styled`).
	of_styled : (Style.Status -> Style) -> Prop(s, w)
	of_styled = |f| Prop.(Style.sampled(f).map(|(n, v)| Static(n, v)))

	# ---- write hints (core `Attr.quiet` / `Attr.keeps_items` on each handler) ----

	## A handler whose write changes no list an `each` shows: the refresh does
	## not compare or key the lists (mode bit 2). With the gated `Dvui.each` a
	## plain handler is already cheap; this saves the O(n) compare of a very
	## large list. A wrong hint leaves the view stale; the check host reports it.
	## `Dvui.on_input(|v, m| { ..m, draft: v }).quiet()`.
	quiet : Prop(s, w) -> Prop(s, w)
	quiet = |Prop.(l)| Prop.(l.map(|a| a.quiet()))

	## A handler whose write changes no item that stays in a list (it adds,
	## removes or moves items): kept items are not compared or refreshed (mode
	## bit 4). `Dvui.on_submit(|_, m| add(m)).keeps_items()`.
	keeps_items : Prop(s, w) -> Prop(s, w)
	keeps_items = |Prop.(l)| Prop.(l.map(|a| a.keeps_items()))

	## The places a handler writes, as labels (core `Attr.writes`, docs/BOINK_WRITES.md
	## 3.1): paths of the model split by a space, relative to the `Dvui.scope` around
	## it (`/path`: from the root). `Dvui.on_submit(|_, m| add(m)).writes("draft todos")`.
	## The host then skips the holes whose labels these miss; without labels a handler
	## writes its scope, or all at the root. A promise: the check host reports a hole
	## that the write changed but the labels missed. No `=` labels: the DVUI host has
	## no edit reports.
	writes : Prop(s, w), Str -> Prop(s, w)
	writes = |Prop.(l), labels| Prop.(l.map(|a| a.writes(labels)))

	# ---- chainable props: each is also a `Dvui` function of the same name ----

	id : Prop(s, w), Str -> Prop(s, w)
	id = |p, n| p.plus(Prop.static("id", n))

	class : Prop(s, w), Str -> Prop(s, w)
	class = |p, n| p.plus(Prop.static("class", n))

	tooltip : Prop(s, w), Str -> Prop(s, w)
	tooltip = |p, t| p.plus(Prop.static("tooltip", t))

	width : Prop(s, w), Style.Size -> Prop(s, w) where [w.accepts_box : w -> {}]
	width = |p, sz| p.plus(Prop.static("width", Style.size_wire(sz)))

	height : Prop(s, w), Style.Size -> Prop(s, w) where [w.accepts_box : w -> {}]
	height = |p, sz| p.plus(Prop.static("height", Style.size_wire(sz)))

	min_width : Prop(s, w), U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	min_width = |p, n| p.plus(Prop.static("min_width", n.to_str()))

	max_width : Prop(s, w), U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	max_width = |p, n| p.plus(Prop.static("max_width", n.to_str()))

	min_height : Prop(s, w), U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	min_height = |p, n| p.plus(Prop.static("min_height", n.to_str()))

	max_height : Prop(s, w), U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	max_height = |p, n| p.plus(Prop.static("max_height", n.to_str()))

	pad : Prop(s, w), U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	pad = |p, n| p.plus(Prop.static("pad", Style.edges_wire(Same(n))))

	pad_xy : Prop(s, w), U32, U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	pad_xy = |p, x, y| p.plus(Prop.static("pad", Style.edges_wire(Xy(x, y))))

	pad_each : Prop(s, w), U32, U32, U32, U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	pad_each = |p, l, t, r, b| p.plus(Prop.static("pad", Style.edges_wire(Each(l, t, r, b))))

	radius : Prop(s, w), U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	radius = |p, n| p.plus(Prop.static("radius", n.to_str()))

	shadow : Prop(s, w), I32, I32, U32, Color -> Prop(s, w) where [w.accepts_box : w -> {}]
	shadow = |p, x, y, blur, c| p.plus(Prop.static("shadow", Style.shadow_wire(x, y, blur, c)))

	opacity : Prop(s, w), U8 -> Prop(s, w) where [w.accepts_box : w -> {}]
	opacity = |p, n| p.plus(Prop.static("opacity", n.to_str()))

	gap : Prop(s, w), U32 -> Prop(s, w) where [w.accepts_children : w -> {}]
	gap = |p, n| p.plus(Prop.static("gap", n.to_str()))

	align : Prop(s, w), Style.Align -> Prop(s, w) where [w.accepts_children : w -> {}]
	align = |p, a| if (a == Auto) p else p.plus(Prop.static("align", Style.align_wire(a)))

	justify : Prop(s, w), Style.Justify -> Prop(s, w) where [w.accepts_children : w -> {}]
	justify = |p, j| p.plus(Prop.static("justify", Style.justify_wire(j)))

	bg : Prop(s, w), Color -> Prop(s, w) where [w.accepts_paint : w -> {}]
	bg = |p, c| p.plus(Prop.static("bg", c.to_wire()))

	fg : Prop(s, w), Color -> Prop(s, w) where [w.accepts_paint : w -> {}]
	fg = |p, c| p.plus(Prop.static("fg", c.to_wire()))

	border : Prop(s, w), U32, Color -> Prop(s, w) where [w.accepts_paint : w -> {}]
	border = |p, px, c| p.plus(Prop.static("border", "${px.to_str()} ${c.to_wire()}"))

	font_size : Prop(s, w), U32 -> Prop(s, w) where [w.accepts_font : w -> {}]
	font_size = |p, n| p.plus(Prop.static("font_size", n.to_str()))

	weight : Prop(s, w), Style.Weight -> Prop(s, w) where [w.accepts_font : w -> {}]
	weight = |p, wt| if (wt == Inherit) p else p.plus(Prop.static("weight", Style.weight_wire(wt)))

	## Batch 3B: the `{}` flags as methods: `Dvui.font_size(14).italic()`.
	italic : Prop(s, w) -> Prop(s, w) where [w.accepts_font : w -> {}]
	italic = |p| p.plus(Prop.static("italic", ""))

	equal : Prop(s, w) -> Prop(s, w) where [w.accepts_children : w -> {}]
	equal = |p| p.plus(Prop.static("equal", ""))
}
