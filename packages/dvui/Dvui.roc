import core.View
import core.Attr
import core.Lift
import core.Lens
import core.Ctx
import core.Io
import core.Input
import core.Lazy
import core.Editor
import Prop
import Color
import Style
import Theme
import Icon
import Asset
import Tween
import EditorWire

## The desktop frontend (layer 3): the vocabulary of what DVUI renders
## (docs/gpu/DESIGN.md 4.9). A namespace of functions, as `Html` is. A widget is
## a node whose tag the host maps to a node kind one time, when it compiles the
## template. A prop is one or more attributes whose value the host parses one
## time for a static one, and only after a change for a hole.
##
## **Typed props.** A widget takes `List(Prop(s, M))` where `M` is its marker
## type (`Dvui.Button`, `Dvui.Container`, ...). A prop that only some widgets
## take requires a capability of the marker (`where [w.accepts_slide : w -> {}]`),
## so `Dvui.button([Dvui.on_slide(..)], ..)` is a compile error naming
## `accepts_slide` and `Dvui.Button`. Capabilities: `box` (sizes, pad, radius,
## shadow, opacity), `paint` (bg, fg, border), `children` (gap, align, justify,
## equal), `click`, `hover`, `font` (font, font_size, weight, italic), `wrap`, `text_flow`
## (selectable, text_align), `edit` (value, placeholder, input events), `submit`,
## `code` (the props of `code_editor`), `check`, `slide`, `pick`, `focus` (disabled, tab order, autofocus, focus
## events), `window`. Props any node takes (`id`, `class`, `tooltip`,
## `align_self`, `anchor`, `on_with`) have no capability. The types are erased
## when the view is built: the wire output is the same as untyped attributes.
##
## Hole kinds, as in `Attr.Hole`: 11 property, 12 live widget state (the value
## of a text input, a slider, a select: written into the widget only when the
## cell changed and differs from what the user edits), 13 flag ("" is false).
##
## Wire encoding (the host's parser contract): sizes `"120" | "fill" | "fit"`;
## colors `"#rrggbbaa" | "@token" | ""` (`""`: none); `pad` one number or
## `"l t r b"`; `anchor` `"gx gy"`; `weight` `"400" | "700"`; booleans present
## as `""`; state props prefix the name (`hover:bg`, `disabled:fg`).
##
## Layout is CSS (flexbox, grid, block, absolute positioning; the host's port of
## Taffy). A `row`/`column` is a flex box, `grid`/`grid_cols` a CSS grid, `stack` a
## one-cell grid, `flow` a wrapping flex row. The typed props are CSS with fixed
## defaults: items sit at the start of the cross axis (`align-items: flex-start`; a
## button centres), `Fill` is `flex: 1 1 auto` on the main axis and `align-self:
## stretch` on the cross axis, `equal` is `flex: 1 1 0` on every child (equal slots
## the children fill), `align`/`align_self`/`justify`/`gap` are `align-items`/
## `align-self`/`justify-content`/`gap`, `width`/`height` the border box. A box laid
## out by the author's CSS (`display` from a stylesheet or `style`) uses CSS's own
## initial values instead: its items stretch (`align-items: normal`), as in a
## browser. `Dvui.layout(Dvui)` (deprecated) keeps DVUI's old box model for a window.
Dvui :: [].{

	# ---- widget kinds (phantom markers; their methods are never called) ----

	## The marker of `window`.
	Window := [].{
		accepts_paint : Window -> {}
		accepts_paint = |_| {}
		accepts_font : Window -> {}
		accepts_font = |_| {}
		accepts_children : Window -> {}
		accepts_children = |_| {}
		accepts_window : Window -> {}
		accepts_window = |_| {}
	}

	## The marker of `column`, `row`, `flow`, `stack`, `grid`, `scroll`.
	Container := [].{
		accepts_box : Container -> {}
		accepts_box = |_| {}
		accepts_paint : Container -> {}
		accepts_paint = |_| {}
		accepts_children : Container -> {}
		accepts_children = |_| {}
		accepts_click : Container -> {}
		accepts_click = |_| {}
		accepts_hover : Container -> {}
		accepts_hover = |_| {}
		accepts_pointer : Container -> {}
		accepts_pointer = |_| {}
		accepts_font : Container -> {}
		accepts_font = |_| {}
	}

	## The marker of `form`: a container that takes `submit`.
	Form := [].{
		accepts_box : Form -> {}
		accepts_box = |_| {}
		accepts_paint : Form -> {}
		accepts_paint = |_| {}
		accepts_children : Form -> {}
		accepts_children = |_| {}
		accepts_font : Form -> {}
		accepts_font = |_| {}
		accepts_submit : Form -> {}
		accepts_submit = |_| {}
	}

	## The marker of `label`.
	Label := [].{
		accepts_box : Label -> {}
		accepts_box = |_| {}
		accepts_paint : Label -> {}
		accepts_paint = |_| {}
		accepts_font : Label -> {}
		accepts_font = |_| {}
		accepts_text_flow : Label -> {}
		accepts_text_flow = |_| {}
		accepts_wrap : Label -> {}
		accepts_wrap = |_| {}
		accepts_pointer : Label -> {}
		accepts_pointer = |_| {}
	}

	## The marker of `button`.
	Button := [].{
		accepts_box : Button -> {}
		accepts_box = |_| {}
		accepts_paint : Button -> {}
		accepts_paint = |_| {}
		accepts_click : Button -> {}
		accepts_click = |_| {}
		accepts_font : Button -> {}
		accepts_font = |_| {}
		accepts_focus : Button -> {}
		accepts_focus = |_| {}
		accepts_hover : Button -> {}
		accepts_hover = |_| {}
		accepts_pointer : Button -> {}
		accepts_pointer = |_| {}
	}

	## The marker of `text_input`.
	TextInput := [].{
		accepts_box : TextInput -> {}
		accepts_box = |_| {}
		accepts_paint : TextInput -> {}
		accepts_paint = |_| {}
		accepts_font : TextInput -> {}
		accepts_font = |_| {}
		accepts_edit : TextInput -> {}
		accepts_edit = |_| {}
		accepts_submit : TextInput -> {}
		accepts_submit = |_| {}
		accepts_suggest : TextInput -> {}
		accepts_suggest = |_| {}
		accepts_focus : TextInput -> {}
		accepts_focus = |_| {}
	}

	## The marker of `text_area`.
	TextArea := [].{
		accepts_box : TextArea -> {}
		accepts_box = |_| {}
		accepts_paint : TextArea -> {}
		accepts_paint = |_| {}
		accepts_font : TextArea -> {}
		accepts_font = |_| {}
		accepts_edit : TextArea -> {}
		accepts_edit = |_| {}
		accepts_wrap : TextArea -> {}
		accepts_wrap = |_| {}
		accepts_focus : TextArea -> {}
		accepts_focus = |_| {}
	}

	## The marker of `code_editor`.
	CodeEditor := [].{
		accepts_box : CodeEditor -> {}
		accepts_box = |_| {}
		accepts_paint : CodeEditor -> {}
		accepts_paint = |_| {}
		accepts_font : CodeEditor -> {}
		accepts_font = |_| {}
		accepts_code : CodeEditor -> {}
		accepts_code = |_| {}
		accepts_focus : CodeEditor -> {}
		accepts_focus = |_| {}
	}

	## The marker of `checkbox`.
	Checkbox := [].{
		accepts_box : Checkbox -> {}
		accepts_box = |_| {}
		accepts_paint : Checkbox -> {}
		accepts_paint = |_| {}
		accepts_font : Checkbox -> {}
		accepts_font = |_| {}
		accepts_check : Checkbox -> {}
		accepts_check = |_| {}
		accepts_focus : Checkbox -> {}
		accepts_focus = |_| {}
	}

	## The marker of `slider`.
	Slider := [].{
		accepts_box : Slider -> {}
		accepts_box = |_| {}
		accepts_paint : Slider -> {}
		accepts_paint = |_| {}
		accepts_slide : Slider -> {}
		accepts_slide = |_| {}
		accepts_focus : Slider -> {}
		accepts_focus = |_| {}
	}

	## The marker of `select`.
	Select := [].{
		accepts_box : Select -> {}
		accepts_box = |_| {}
		accepts_paint : Select -> {}
		accepts_paint = |_| {}
		accepts_font : Select -> {}
		accepts_font = |_| {}
		accepts_pick : Select -> {}
		accepts_pick = |_| {}
		accepts_focus : Select -> {}
		accepts_focus = |_| {}
	}

	## The marker of `image`, `icon`.
	Image := [].{
		accepts_box : Image -> {}
		accepts_box = |_| {}
		accepts_paint : Image -> {}
		accepts_paint = |_| {}
		accepts_fit : Image -> {}
		accepts_fit = |_| {}
	}

	## Batch 2A. The marker of `dialog`, `popover`, `expander`: a box of children
	## that opens and closes (`open_of`, `on_open`, `on_dismiss`, `placement`).
	Overlay := [].{
		accepts_box : Overlay -> {}
		accepts_box = |_| {}
		accepts_paint : Overlay -> {}
		accepts_paint = |_| {}
		accepts_children : Overlay -> {}
		accepts_children = |_| {}
		accepts_font : Overlay -> {}
		accepts_font = |_| {}
		accepts_overlay : Overlay -> {}
		accepts_overlay = |_| {}
	}

	## Batch 2A. The marker of `menu_item`.
	MenuItem := [].{
		accepts_box : MenuItem -> {}
		accepts_box = |_| {}
		accepts_paint : MenuItem -> {}
		accepts_paint = |_| {}
		accepts_click : MenuItem -> {}
		accepts_click = |_| {}
		accepts_font : MenuItem -> {}
		accepts_font = |_| {}
		accepts_focus : MenuItem -> {}
		accepts_focus = |_| {}
		accepts_menu : MenuItem -> {}
		accepts_menu = |_| {}
	}

	## Batch 2A. The marker of `tabs` (the strip and the box around the content).
	Tabs := [].{
		accepts_box : Tabs -> {}
		accepts_box = |_| {}
		accepts_paint : Tabs -> {}
		accepts_paint = |_| {}
		accepts_font : Tabs -> {}
		accepts_font = |_| {}
	}

	## Batch 2A. The marker of `split`.
	Split := [].{
		accepts_box : Split -> {}
		accepts_box = |_| {}
		accepts_split : Split -> {}
		accepts_split = |_| {}
	}

	## Batch 2A. The marker of `span` (a run of a `label`): color and font only.
	Span := [].{
		accepts_paint : Span -> {}
		accepts_paint = |_| {}
		accepts_font : Span -> {}
		accepts_font = |_| {}
	}

	## Batch 2A. The marker of `progress`, `progress_of`.
	Progress := [].{
		accepts_box : Progress -> {}
		accepts_box = |_| {}
		accepts_paint : Progress -> {}
		accepts_paint = |_| {}
	}

	## Batch 3B. The marker of `table`: a box with a header row and rows of cells.
	Table := [].{
		accepts_box : Table -> {}
		accepts_box = |_| {}
		accepts_paint : Table -> {}
		accepts_paint = |_| {}
		accepts_font : Table -> {}
		accepts_font = |_| {}
		accepts_children : Table -> {}
		accepts_children = |_| {}
		accepts_sort : Table -> {}
		accepts_sort = |_| {}
		accepts_columns : Table -> {}
		accepts_columns = |_| {}
	}

	## Batch 3B. The marker of `canvas` and `plot`: a box that draws and takes pointer events.
	Canvas := [].{
		accepts_box : Canvas -> {}
		accepts_box = |_| {}
		accepts_paint : Canvas -> {}
		accepts_paint = |_| {}
		accepts_pointer : Canvas -> {}
		accepts_pointer = |_| {}
		accepts_gpu : Canvas -> {}
		accepts_gpu = |_| {}
	}

	## Widgets 3. The marker of `tree_view`: rows that open and close, one selected
	## (`selected_of`, `on_pick`; `expanded_of`, `on_expand`, `indent`).
	TreeView := [].{
		accepts_box : TreeView -> {}
		accepts_box = |_| {}
		accepts_paint : TreeView -> {}
		accepts_paint = |_| {}
		accepts_font : TreeView -> {}
		accepts_font = |_| {}
		accepts_pick : TreeView -> {}
		accepts_pick = |_| {}
		accepts_focus : TreeView -> {}
		accepts_focus = |_| {}
		accepts_tree : TreeView -> {}
		accepts_tree = |_| {}
	}

	## Widgets 3. The marker of `color_picker` (`color_of`, `on_color`, `with_alpha`).
	ColorPicker := [].{
		accepts_box : ColorPicker -> {}
		accepts_box = |_| {}
		accepts_paint : ColorPicker -> {}
		accepts_paint = |_| {}
		accepts_focus : ColorPicker -> {}
		accepts_focus = |_| {}
		accepts_color : ColorPicker -> {}
		accepts_color = |_| {}
	}

	## Widgets 3. The marker of `range_slider`, a slider with two knobs (`range_of`, `on_range`, `range_step`).
	RangeSlider := [].{
		accepts_box : RangeSlider -> {}
		accepts_box = |_| {}
		accepts_paint : RangeSlider -> {}
		accepts_paint = |_| {}
		accepts_focus : RangeSlider -> {}
		accepts_focus = |_| {}
		accepts_range : RangeSlider -> {}
		accepts_range = |_| {}
	}

	## The marker of the prop of `hover`, `pressed`, `focused`: a color only (`bg`, `fg`, `border`).
	State := [].{
		accepts_paint : State -> {}
		accepts_paint = |_| {}
	}

	## A helper prop that any clickable widget takes:
	## `log_click : Str -> Prop(Model, w) where [w.Dvui.Clickable]`.
	w.Clickable : where [w.accepts_click : w -> {}]

	## Any widget whose look a `Style` sets (`box` and `paint`).
	w.Styleable : where [w.accepts_box : w -> {}, w.accepts_paint : w -> {}]

	# ---- types ----

	Size : Style.Size
	Align : Style.Align
	Justify : Style.Justify
	Weight : Style.Weight

	## Where a child of a `stack` sits.
	Anchor : [TopLeft, Top, TopRight, Left, Center, Right, BottomLeft, Bottom, BottomRight]

	Wrap : Style.Wrap
	Axis : Style.Axis
	TextAlign : Style.TextAlign

	## `Sans` and `Mono` are the theme's body and monospace fonts, `Serif` DVUI's
	## Vera Serif; `Family` any family the window knows (`font_face`).
	FontFamily : [Sans, Serif, Mono, Family(Str)]

	## A face of a `font_face` font.
	FontVariant : [Regular, Bold, Italic, BoldItalic]

	Cursor : Style.Cursor

	KeyEvent : { key : Str, code : Str, ctrl : Bool, shift : Bool, alt : Bool, meta : Bool, repeat : Bool }

	Fit : Style.Fit

	## Batch 3B. The direction of a `table` sort (`on_sort`).
	SortDir : [Asc, Desc]

	## What `onsort` of a `<table>` gives its handler: the column of the clicked header,
	## from 0, and the direction (the host flips it on a second click).
	SortEvent : Input.SortEvent

	## Batch 3B. A column of a `table`: its header, its width (`Px`, `Fill`, `Fit`,
	## `Pct`) and the view of its cell (of a row's item).
	Column(a) : { title : Str, width : Style.Size, cell : View(a) }

	## Batch 3B. A shape of a `canvas`, in logical pixels from the canvas's top left
	## (retained: drawn from the last value of the canvas's hole, no Roc call per frame).
	Shape : [
		Rect({ x : F64, y : F64, w : F64, h : F64, fill : Color }),
		Frame({ x : F64, y : F64, w : F64, h : F64, width : F64, color : Color }),
		Line({ x1 : F64, y1 : F64, x2 : F64, y2 : F64, width : F64, color : Color }),
		Circle({ x : F64, y : F64, r : F64, fill : Color }),
		Polyline({ points : List((F64, F64)), width : F64, color : Color }),

		## Filled; the points go round a convex shape.
		Polygon({ points : List((F64, F64)), fill : Color }),
		Label({ x : F64, y : F64, text : Str, color : Color }),
	]

	## Batch 3B. A line of a `plot`.
	Series : { label : Str, points : List((F64, F64)), color : Color }

	Placement : Style.Placement
	LayoutEngine : Style.LayoutEngine
	Latency : Style.Latency

	## Batch 2A. A modifier of a `shortcut`.
	Mod : [Ctrl, Shift, Alt, Cmd]

	## Batch 2A. A key of a `shortcut` (a misspelled key is a compile error).
	Key : [
		A,
		B,
		C,
		D,
		E,
		F,
		G,
		H,
		I,
		J,
		K,
		L,
		M,
		N,
		O,
		P,
		Q,
		R,
		S,
		T,
		U,
		V,
		W,
		X,
		Y,
		Z,
		Digit0,
		Digit1,
		Digit2,
		Digit3,
		Digit4,
		Digit5,
		Digit6,
		Digit7,
		Digit8,
		Digit9,
		F1,
		F2,
		F3,
		F4,
		F5,
		F6,
		F7,
		F8,
		F9,
		F10,
		F11,
		F12,
		Enter,
		Escape,
		Space,
		Backspace,
		Delete,
		Insert,
		Home,
		End,
		PageUp,
		PageDown,
		Up,
		Down,
		Left,
		Right,
		Minus,
		Equal,
		Comma,
		Period,
		Slash,
	]

	# ---- windows ----

	## An OS window. The first mounted window is the main one (closing it ends the
	## app unless it has `on_close`); every other mounted window is a child OS
	## window, open while its node is mounted (`Dvui.show(|m| m.prefs, Dvui.window(...))`).
	window : List(Prop(s, Dvui.Window)), List(View(s)) -> View(s)
	window = |props, children| View.node("window", flat(props), children)

	title : Str -> Prop(s, w) where [w.accepts_window : w -> {}]
	title = |t| Prop.static("title", t)

	title_of : (s -> Str) -> Prop(s, w) where [w.accepts_window : w -> {}]
	title_of = |f| Prop.one(Hole(11, "title", View.str_fn(f)))

	## The window's layout engine. The default is `Css` (or `Dvui` for every window
	## under `BOINK_LAYOUT=dvui`). **Deprecated**: `Dvui.layout(Dvui)` is an opt-out kept
	## for one release while apps move to the CSS layout; it and DVUI's layout path
	## (with the host's emulations of `gap`, `justify`, `grid_cols` and flow justify)
	## will be removed. `Dvui.layout(Css)` stays valid (it is the default).
	layout : Dvui.LayoutEngine -> Prop(s, w) where [w.accepts_window : w -> {}]
	layout = |e| Prop.static("layout", Style.layout_engine_wire(e))

	## The initial size in logical pixels; the user may resize.
	size : U32, U32 -> Prop(s, w) where [w.accepts_window : w -> {}]
	size = |x, y| Prop.static("size", "${x.to_str()} ${y.to_str()}")

	min_size : U32, U32 -> Prop(s, w) where [w.accepts_window : w -> {}]
	min_size = |x, y| Prop.static("min_size", "${x.to_str()} ${y.to_str()}")

	## How many frames can wait for the display. `Low` (the default) queues 1 frame.
	## `Smooth` queues 1 frame more: fewer dropped frames under a high GPU load, and
	## about one refresh more input lag.
	##
	## Put it on the main (first mounted) window. It applies to every window of the
	## app. The host reads it one time, at start. It has an effect only in a window
	## app that draws with the GPU; other builds ignore it.
	latency : Dvui.Latency -> Prop(s, w) where [w.accepts_window : w -> {}]
	latency = |l| Prop.static("latency", Style.latency_wire(l))

	## A font compiled into the app (an `Asset` the app added with
	## `Desktop.add_assets!`) under a family name: `font_face("Hack", hack)`.
	font_face : Str, Asset -> Prop(s, w) where [w.accepts_window : w -> {}]
	font_face = |family, face| Prop.static("font_face", "${family}\t${face.name()}")

	## One face of a family: `font_face_variant("Hack", Bold, hack_bold)`.
	## With a bold or italic file of its own a family has real faces; without, DVUI
	## thickens the regular face for bold and draws it upright for italic.
	font_face_variant : Str, Dvui.FontVariant, Asset -> Prop(s, w) where [w.accepts_window : w -> {}]
	font_face_variant = |family, variant, face| {
		v =
			match variant {
				Regular => "regular"
				Bold => "bold"
				Italic => "italic"
				BoldItalic => "bold_italic"
			}
		Prop.static("font_face", "${family}\t${face.name()}\t${v}")
	}

	## Follow the system's light or dark preference: `light` while it prefers light
	## (or says nothing), `dark` while it prefers dark. A change of the system setting
	## restyles the window live, with no Roc call (the host picks the theme).
	theme_auto : Theme, Theme -> Prop(s, w) where [w.accepts_window : w -> {}]
	theme_auto = |light, dark| Prop.many([Static("theme", light.to_wire()), Static("theme_dark", dark.to_wire())])

	## The window's theme: every role of `Color.Role` derived from six seeds
	## (`Theme.light`, `Theme.dark`, or a record of seeds). Tokens in the window
	## (`Token(Primary)`) resolve against it in the host.
	theme : Theme -> Prop(s, w) where [w.accepts_window : w -> {}]
	theme = |t| Prop.static("theme", t.to_wire())

	## A theme that reads the model: a switch is one hole, and every token in the
	## window follows it with no hole of its own.
	theme_of : (s -> Theme) -> Prop(s, w) where [w.accepts_window : w -> {}]
	theme_of = |f| Prop.one(Hole(11, "theme", View.str_fn(|m| f(m).to_wire())))

	## A stylesheet for the window (CSS M1, docs/gpu/styling-css.md): rules with
	## selectors over the window's widgets (`row.todo:hover { background:
	## var(--boink-primary-weak) }`), `@media` (width, `prefers-color-scheme`),
	## `@layer`, nesting, custom properties. Type selectors are our tags (`row`,
	## `label`, `text_input`) or HTML names (`div`, `p`, `input`, `button`). Several
	## sheets apply in order. Embed the file: `import "app.css" as app_css : Str`.
	stylesheet : Str -> Prop(s, w) where [w.accepts_window : w -> {}]
	stylesheet = |css| Prop.static("stylesheet", css)

	## A stylesheet from the model (a dev loop that reloads it with `File.watch!`):
	## a change re-parses it and restyles the window, keeping the model.
	stylesheet_of : (s -> Str) -> Prop(s, w) where [w.accepts_window : w -> {}]
	stylesheet_of = |f| Prop.one(Hole(11, "stylesheet", View.str_fn(f)))

	## The OS close button of a `window`.
	on_close : (s -> s) -> Prop(s, w) where [w.accepts_window : w -> {}]
	on_close = |k| Prop.one(On("close", 0, Pure(|s, _, _, _| k(s))))

	# ---- containers ----

	## Children top to bottom.
	column : List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)
	column = |props, children| View.node("column", flat(props), children)

	## Children top to bottom, the fields of a form: Enter in a text input in it (with no
	## `on_submit` of its own), or a click of a `submit` button in it, sends it `submit`.
	form : List(Prop(s, Dvui.Form)), List(View(s)) -> View(s)
	form = |props, children| View.node("form", flat(props), children)

	## Children left to right.
	row : List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)
	row = |props, children| View.node("row", flat(props), children)

	## Children left to right, wrapping to new lines (DVUI flexbox).
	## Takes `gap`; `justify` Start or Center only.
	flow : List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)
	flow = |props, children| View.node("flow", flat(props), children)

	## Children on top of each other, in child order; each child placed by `anchor`.
	stack : List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)
	stack = |props, children| View.node("stack", flat(props), children)

	## `cols` equal columns; children fill the cells row by row.
	grid : U32, List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)
	grid = |cols, props, children| View.node("grid", flat(props).prepend(Static("cols", cols.to_str())), children)

	## A scroll view. The offset is host state. An `each` directly inside it
	## (or inside its one column/row) is virtualized: only visible items are drawn.
	scroll : Dvui.Axis, List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)
	scroll = |axis, props, children| View.node("scroll", flat(props).prepend(Static("axis", Style.axis_wire(axis))), children)

	## Empty space that takes a share of the free space (as a `Fill` child).
	spacer : {} -> View(s)
	spacer = |{}| View.node("spacer", [], [])

	## A thin line across the parent's cross axis.
	separator : {} -> View(s)
	separator = |{}| View.node("separator", [], [])

	# ---- layout props (each also a chainable method of `Prop`) ----

	width : Dvui.Size -> Prop(s, w) where [w.accepts_box : w -> {}]
	width = |sz| Prop.none({}).width(sz)

	height : Dvui.Size -> Prop(s, w) where [w.accepts_box : w -> {}]
	height = |sz| Prop.none({}).height(sz)

	width_of : (s -> Dvui.Size) -> Prop(s, w) where [w.accepts_box : w -> {}]
	width_of = |f| Prop.one(Hole(11, "width", View.str_fn(|s| Style.size_wire(f(s)))))

	height_of : (s -> Dvui.Size) -> Prop(s, w) where [w.accepts_box : w -> {}]
	height_of = |f| Prop.one(Hole(11, "height", View.str_fn(|s| Style.size_wire(f(s)))))

	min_width : U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	min_width = |px| Prop.none({}).min_width(px)

	max_width : U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	max_width = |px| Prop.none({}).max_width(px)

	min_height : U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	min_height = |px| Prop.none({}).min_height(px)

	max_height : U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	max_height = |px| Prop.none({}).max_height(px)

	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	pad : U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	pad = |px| Prop.none({}).pad(px)

	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	pad_xy : U32, U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	pad_xy = |x, y| Prop.none({}).pad_xy(x, y)

	## Left, top, right, bottom.
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	pad_each : U32, U32, U32, U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	pad_each = |l, t, r, b| Prop.none({}).pad_each(l, t, r, b)

	## Space between the children of a row, column, grid or flow.
	gap : U32 -> Prop(s, w) where [w.accepts_children : w -> {}]
	gap = |px| Prop.none({}).gap(px)

	align : Dvui.Align -> Prop(s, w) where [w.accepts_children : w -> {}]
	align = |a| Prop.none({}).align(a)

	## This child's cross-axis alignment, over the parent's `align`.
	align_self : Dvui.Align -> Prop(s, w)
	align_self = |a| if (a == Auto) Prop.none({}) else Prop.static("align_self", Style.align_wire(a))

	justify : Dvui.Justify -> Prop(s, w) where [w.accepts_children : w -> {}]
	justify = |j| Prop.none({}).justify(j)

	## The children of this row or column share the main axis equally.
	equal : {} -> Prop(s, w) where [w.accepts_children : w -> {}]
	equal = |{}| Prop.static("equal", "")

	## Where this child of a `stack` sits.
	anchor : Dvui.Anchor -> Prop(s, w)
	anchor = |a| Prop.static("anchor", anchor_str(a))

	# ---- text ----

	## Static text. It takes the font and color of the nearest ancestor that sets them.
	text : Str -> View(s)
	text = |t| View.text(t)

	## Text that reads the model.
	text_of : (s -> Str) -> View(s)
	text_of = |f| View.text_of(f)

	## A run of text with its own font props.
	label : List(Prop(s, Dvui.Label)), List(View(s)) -> View(s)
	label = |props, children| View.node("label", flat(props), children)

	## Lines of text in one wrapping label: one hole, so a changed list rewrites
	## one text cell. For per-line identity use `each`.
	lines : (s -> List(Str)) -> View(s)
	lines = |f| View.node("label", [Static("wrap", "words")], [View.text_of(|m| Str.join_with(f(m), "\n"))])

	font : Str -> Prop(s, w) where [w.accepts_font : w -> {}]
	font = |family| Prop.static("font", family)

	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	font_size : U32 -> Prop(s, w) where [w.accepts_font : w -> {}]
	font_size = |px| Prop.none({}).font_size(px)

	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	weight : Dvui.Weight -> Prop(s, w) where [w.accepts_font : w -> {}]
	weight = |wt| Prop.none({}).weight(wt)

	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	italic : {} -> Prop(s, w) where [w.accepts_font : w -> {}]
	italic = |{}| Prop.static("italic", "")

	## What happens to a line that is wider than its label. In a `text_area`, `Clip` keeps
	## each line whole and the area scrolls sideways; the default breaks lines at words.
	wrap : Dvui.Wrap -> Prop(s, w) where [w.accepts_wrap : w -> {}]
	wrap = |wr| Prop.static("wrap", Style.wrap_wire(wr))

	## The text's place in a label wider than it (a `Fill` or `Px` width).
	text_align : Dvui.TextAlign -> Prop(s, w) where [w.accepts_text_flow : w -> {}]
	text_align = |a| Prop.static("text_align", Style.text_align_wire(a))

	## A font family by role: `font_family(Mono)` for logs and numbers.
	font_family : Dvui.FontFamily -> Prop(s, w) where [w.accepts_font : w -> {}]
	font_family = |f|
		Prop.static(
			"font",
			match f {
				Sans => "@sans"
				Serif => "@serif"
				Mono => "@mono"
				Family(name) => name
			},
		)

	## The pointer while it is over this node (the innermost node that sets one wins).
	cursor : Dvui.Cursor -> Prop(s, w)
	cursor = |c| Prop.static("cursor", Style.cursor_wire(c))

	## The user can select and copy the text of this label.
	selectable : {} -> Prop(s, w) where [w.accepts_text_flow : w -> {}]
	selectable = |{}| Prop.static("selectable", "")

	# ---- inputs ----

	## Any children: text, icons, images.
	button : List(Prop(s, Dvui.Button)), List(View(s)) -> View(s)
	button = |props, children| View.node("button", flat(props), children)

	## A one-line text field. Its value is live state (hole kind 12).
	text_input : List(Prop(s, Dvui.TextInput)) -> View(s)
	text_input = |props| View.node("text_input", flat(props), [])

	## A multi-line text field. Enter adds a line; no `submit`.
	text_area : List(Prop(s, Dvui.TextArea)) -> View(s)
	text_area = |props| View.node("text_area", flat(props), [])

	## A code editor with line numbers. The app holds the text, and with it the selection, the
	## colours and the steps of undo (core `Editor`):
	##
	## ```roc
	## Dvui.code_editor([
	##     Dvui.code_of(|m| m.text),
	##     Dvui.on_edit(|edit, m| { ..m, text: Editor.apply(m.text, edit), history: m.history.push(edit) }),
	##     Dvui.spans_of(|m| m.spans),
	## ])
	## ```
	##
	## The editor shows the app's text: an edit that `on_edit` does not apply is undone. Tab
	## indents, and Escape then Tab leaves the editor. The font is the mono font of the theme
	## unless `font_family` names another one of fixed width.
	##
	## `main` needs the field `editor: {}` (core `App`). boink adds it to an app that it builds.
	code_editor : List(Prop(s, Dvui.CodeEditor)) -> View(s)
	code_editor = |props| View.node("code_editor", flat(props), [])

	code_of : (s -> Str) -> Prop(s, w) where [w.accepts_code : w -> {}]
	code_of = |f| Prop.one(Hole(12, "value", View.str_fn(f)))

	## Each edit of the user. Several keys that came in one frame are one edit.
	on_edit : (Editor.Edit, s -> s) -> Prop(s, w) where [w.accepts_code : w -> {}]
	on_edit = |k| Prop.one(On("edit", 0, Pure(|s, _, _, ev| k(EditorWire.edit(ev), s))))

	## The selection. The editor scrolls to the caret when the app moves it.
	selection_of : (s -> Editor.Selection) -> Prop(s, w) where [w.accepts_code : w -> {}]
	selection_of = |f| Prop.one(Hole(11, "selection", View.str_fn(|s| EditorWire.selection(f(s)))))

	on_select : (Editor.Selection, s -> s) -> Prop(s, w) where [w.accepts_code : w -> {}]
	on_select = |k| Prop.one(On("select", 0, Pure(|s, _, _, ev| k(EditorWire.selection_data(ev), s))))

	## The colours, for the text of the same model, in the order of the text. The editor moves
	## the spans that it has with each edit until the app gives new ones.
	spans_of : (s -> List(Editor.Span)) -> Prop(s, w) where [w.accepts_code : w -> {}]
	spans_of = |f| Prop.one(Hole(11, "spans", View.str_fn(|s| EditorWire.spans(f(s)))))

	## Messages at places of the text, moved with an edit as `spans_of`.
	marks_of : (s -> List(Editor.Mark)) -> Prop(s, w) where [w.accepts_code : w -> {}]
	marks_of = |f| Prop.one(Hole(11, "marks", View.str_fn(|s| EditorWire.marks(f(s)))))

	## What Tab inserts: a tab, or spaces up to the next multiple of their number (at most 16).
	tab_key : Editor.Indent -> Prop(s, w) where [w.accepts_code : w -> {}]
	tab_key = |i| Prop.static("indent", EditorWire.indent(i))

	# What boink writes for the attributes and events of a `<code_editor>` (packages/dvui/boink.zon).
	edited : Str, Str -> Str
	edited = |old, ev| Editor.apply(old, EditorWire.edit(ev))

	edit_data : Str -> Editor.Edit
	edit_data = |ev| EditorWire.edit(ev)

	selection_wire : Editor.Selection -> Str
	selection_wire = |s| EditorWire.selection(s)

	selection_data : Str -> Editor.Selection
	selection_data = |ev| EditorWire.selection_data(ev)

	spans_wire : List(Editor.Span) -> Str
	spans_wire = |list| EditorWire.spans(list)

	marks_wire : List(Editor.Mark) -> Str
	marks_wire = |list| EditorWire.marks(list)

	indent_wire : Editor.Indent -> Str
	indent_wire = |i| EditorWire.indent(i)

	## Show each character of a `text_input` as a dot.
	password : {} -> Prop(s, w) where [w.accepts_submit : w -> {}]
	password = |{}| Prop.static("password", "")

	placeholder : Str -> Prop(s, w) where [w.accepts_edit : w -> {}]
	placeholder = |t| Prop.static("placeholder", t)

	## The most characters the user can type (0: no limit). The model can still set a longer text.
	maxlength : U32 -> Prop(s, w) where [w.accepts_edit : w -> {}]
	maxlength = |n| Prop.static("maxlength", if (n == 0) "" else n.to_str())

	## The field is invalid: the error border, and the invalid flag for screen readers.
	invalid_of : (s -> Bool) -> Prop(s, w) where [w.accepts_focus : w -> {}]
	invalid_of = |f| Prop.one(Hole(11, "invalid", View.str_fn(|m| if (f(m)) "true" else "false")))

	## The button submits the `form` around it (after its own `on_click`).
	submit : {} -> Prop(s, Dvui.Button)
	submit = |{}| Prop.static("submit", "")

	## The children are its label (text only).
	checkbox : List(Prop(s, Dvui.Checkbox)), List(View(s)) -> View(s)
	checkbox = |props, children| View.node("checkbox", flat(props), children)

	slider : F64, F64, List(Prop(s, Dvui.Slider)) -> View(s)
	slider = |lo, hi, props| View.node("slider", flat(props).prepend(Static("max", hi.to_str())).prepend(Static("min", lo.to_str())), [])

	## Round the slider's value to a multiple of `step` (from `lo`).
	step : F64 -> Prop(s, w) where [w.accepts_slide : w -> {}]
	step = |n| Prop.static("step", n.to_str())

	## A drop-down list of `option`s (DVUI dropdown).
	select : List(Prop(s, Dvui.Select)), List(View(s)) -> View(s)
	select = |props, options| View.node("select", flat(props), options)

	option : Str, Str -> View(s)
	option = |key, caption| View.node("option", [Static("key", key)], [View.text(caption)])

	## A raster image compiled into the app (an `Asset` the app added with
	## `Desktop.add_assets!`): `Dvui.image(logo, [Dvui.width(Px(64))])`.
	## Only the asset's name is in the view; the host draws the bytes it was given.
	image : Asset, List(Prop(s, Dvui.Image)) -> View(s)
	image = |asset, props| View.node("image", flat(props).prepend(Static("src", asset.name())), [])

	## Widgets 3. An image the model picks among the app's assets:
	## `Dvui.image_of(|m| if m.on lamp_on else lamp_off, [])`. A changed asset is a
	## changed `src` (the host looks it up again; no new node).
	image_of : (s -> Asset), List(Prop(s, Dvui.Image)) -> View(s)
	image_of = |f, props| View.node("image", flat(props).prepend(Hole(11, "src", View.str_fn(|m| f(m).name()))), [])

	## A built-in vector icon (DVUI's entypo set: `Check`, `Cross`, `Plus`, ...; batch 3B:
	## a typed name, so a misspelled icon is a compile error).
	## Its size is the node's height (default: the line height), its color `fg`.
	icon : Icon, List(Prop(s, Dvui.Image)) -> View(s)
	icon = |i, props| View.node("icon", flat(props).prepend(Static("name", i.name())), [])

	## An icon by a name known only at run time ("check", "add-user"); an unknown
	## name draws nothing and is a check line.
	icon_named : Str, List(Prop(s, Dvui.Image)) -> View(s)
	icon_named = |name, props| View.node("icon", flat(props).prepend(Static("name", name)), [])

	value_of : (s -> Str) -> Prop(s, w) where [w.accepts_edit : w -> {}]
	value_of = |f| Prop.one(Hole(12, "value", View.str_fn(f)))

	number_of : (s -> F64) -> Prop(s, w) where [w.accepts_slide : w -> {}]
	number_of = |f| Prop.one(Hole(12, "value", View.str_fn(|s| f(s).to_str())))

	checked_of : (s -> Bool) -> Prop(s, w) where [w.accepts_check : w -> {}]
	checked_of = |f| Prop.one(Hole(13, "checked", View.flag_fn(f)))

	selected_of : (s -> Str) -> Prop(s, w) where [w.accepts_pick : w -> {}]
	selected_of = |f| Prop.one(Hole(12, "selected", View.str_fn(f)))

	## The widget draws grayed (or with its `disabled:` style), takes no focus,
	## and sends no events.
	disabled_of : (s -> Bool) -> Prop(s, w) where [w.accepts_focus : w -> {}]
	disabled_of = |f| Prop.one(Hole(13, "disabled", View.flag_fn(f)))

	# ---- look ----

	## A name for tests (`TestHost` selectors `#id`), for focus by name, and the
	## DVUI tag of the widget (headless tests drive it by this name).
	id : Str -> Prop(s, w)
	id = |name| Prop.static("id", name)

	## Class names, space separated: the hooks of the window's stylesheets
	## (`Dvui.stylesheet`, CSS M1: `.card { padding: 8px }`) and of test selectors
	## (`.name`). A class that looks like a Tailwind utility (`p-4`,
	## `hover:bg-slate-50`) and that no stylesheet of the window mentions is a check
	## line; plain classes used only as hooks (`todo`) are not.
	class : Str -> Prop(s, w)
	class = |names| Prop.static("class", names)

	## Classes from the model (`|t| if t.done "done" else ""`): a change restyles the
	## node (and its subtree when a sheet uses the class in an ancestor position).
	class_of : (s -> Str) -> Prop(s, w)
	class_of = |f| Prop.one(Hole(11, "class", View.str_fn(f)))

	## A color: `Token(Surface)`, `0x2864dc`, `Rgba(0, 0, 0, 80)`, `Default` (none).
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	bg : Color -> Prop(s, w) where [w.accepts_paint : w -> {}]
	bg = |c| Prop.none({}).bg(c)

	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	bg_of : (s -> Color) -> Prop(s, w) where [w.accepts_paint : w -> {}]
	bg_of = |f| Prop.one(Hole(11, "bg", View.str_fn(|s| f(s).to_wire())))

	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	fg : Color -> Prop(s, w) where [w.accepts_paint : w -> {}]
	fg = |c| Prop.none({}).fg(c)

	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	fg_of : (s -> Color) -> Prop(s, w) where [w.accepts_paint : w -> {}]
	fg_of = |f| Prop.one(Hole(11, "fg", View.str_fn(|s| f(s).to_wire())))

	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	border : U32, Color -> Prop(s, w) where [w.accepts_paint : w -> {}]
	border = |px, c| Prop.none({}).border(px, c)

	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	radius : U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	radius = |px| Prop.none({}).radius(px)

	## Offset x, offset y, blur, color.
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	shadow : I32, I32, U32, Color -> Prop(s, w) where [w.accepts_box : w -> {}]
	shadow = |x, y, blur, c| Prop.none({}).shadow(x, y, blur, c)

	## 0 (invisible) to 100 (opaque), for the node and its children.
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	opacity : U8 -> Prop(s, w) where [w.accepts_box : w -> {}]
	opacity = |pct| Prop.none({}).opacity(pct)

	## Text shown after the pointer rests on the node.
	tooltip : Str -> Prop(s, w)
	tooltip = |t| Prop.static("tooltip", t)

	tooltip_of : (s -> Str) -> Prop(s, w)
	tooltip_of = |f| Prop.one(Hole(11, "tooltip", View.str_fn(f)))

	## A `bg`, `fg` or `border` that applies while the pointer is over the node.
	## Host state, as CSS `:hover`: no handler runs, the model does not change.
	## Any other prop here (`Dvui.hover(Dvui.radius(2))`) is a compile error.
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	hover : Prop(s, Dvui.State) -> Prop(s, w) where [w.accepts_paint : w -> {}]
	hover = |p| state_props("hover", p)

	## While the pointer is down on the node.
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	pressed : Prop(s, Dvui.State) -> Prop(s, w) where [w.accepts_paint : w -> {}]
	pressed = |p| state_props("pressed", p)

	## While the node has keyboard focus (a container: while focus is inside it).
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	focused : Prop(s, Dvui.State) -> Prop(s, w) where [w.accepts_paint : w -> {}]
	focused = |p| state_props("focused", p)

	## While the node is disabled (`disabled_of`). A node with a `disabled:`
	## style is not grayed by the host: the style is its disabled look.
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	disabled : Prop(s, Dvui.State) -> Prop(s, w) where [w.accepts_paint : w -> {}]
	disabled = |p| state_props("disabled", p)

	## Inline CSS (CSS M1): `Dvui.style("display: flex; gap: 8px; padding: 4px 8px")`.
	## A string literal is a `Style` (`Style.from_quote`), so this is CSS
	## declarations at inline specificity: they beat the window's stylesheets, and
	## a sheet's `!important` beats them. Colors of the theme are custom properties:
	## `background: var(--boink-surface)`, `color: var(--boink-text-muted)`. A `Style`
	## value works too (`Dvui.style(card)`: its typed fields are deprecated, see
	## `Style`). Shareable between widget kinds, unlike a `Prop`.
	style : Style -> Prop(s, w) where [w.accepts_box : w -> {}, w.accepts_paint : w -> {}]
	style = |st| Prop.of_style(st)

	## A look per widget status (Terrocotta's `style: |status| ...`), sampled
	## once when the view is built: the base props plus `hover:`, `focused:`,
	## `pressed:` and `disabled:` props that differ (`Style.sampled`). The look
	## stays host state: no Roc call per frame or per hover. Five points are
	## sampled (none, hovered, focused, hovered+pressed, disabled), so a function
	## that treats two states at once specially is approximated; a state takes
	## `bg`, `fg` and `border`.
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	styled : (Style.Status -> Style) -> Prop(s, w) where [w.accepts_box : w -> {}, w.accepts_paint : w -> {}]
	styled = |f| Prop.of_styled(f)

	## Keyboard focus order: lower first; nodes without it follow in tree order.
	tab_index : U16 -> Prop(s, w) where [w.accepts_focus : w -> {}]
	tab_index = |n| Prop.static("tab_index", n.to_str())

	## Tab skips this node (it still takes focus on click).
	no_tab : {} -> Prop(s, w) where [w.accepts_focus : w -> {}]
	no_tab = |{}| Prop.static("tab_index", "0")

	## Focus this node when it mounts.
	autofocus : {} -> Prop(s, w) where [w.accepts_focus : w -> {}]
	autofocus = |{}| Prop.static("autofocus", "")

	# ---- events ----
	#
	# The order to reach for: a pure handler (`on_click`); a task node (`task`,
	# `effect`, `View.load`) for work that follows the model; `on_*_run` and
	# `on_*_latest` for work the user starts; `on_*_with` + `Ctx` as the general
	# escape hatch. Write hints are methods: `.writes(labels)`, `.keeps_items()`.

	## A button, or a row or column (a click on a child button does not reach
	## it: the innermost widget takes the press).
	on_click : (s -> s) -> Prop(s, w) where [w.accepts_click : w -> {}]
	on_click = |k| Prop.one(On("click", 0, Pure(|s, _, _, _| k(s))))

	on_click_with : (s, Ctx(s) => s) -> Prop(s, w) where [w.accepts_click : w -> {}]
	on_click_with = |h!| Prop.one(On("click", 0, With(|s, _, _, _, ctx| h!(s, ctx))))

	## A click writes `pending` at once, then starts `task!`, owned by this
	## node's block (it is canceled when the node goes) and seeing the pending
	## write: `Dvui.on_click_run(|m| { ..m, status: "sending" }, submit!)`.
	on_click_run : (s -> s), (Io(s) => Try({}, [Canceled, ..e])) -> Prop(s, w) where [w.accepts_click : w -> {}]
	on_click_run = |pending, task!| Prop.one(
		On(
			"click",
			0,
			With(
				|s, _, _, _, ctx| {
					ctx.run!(task!)
					pending(s)
				},
			),
		),
	)

	## `on_click_run` under a key: a second click cancels the running task first.
	on_click_latest : Str, (s -> s), (Io(s) => Try({}, [Canceled, ..e])) -> Prop(s, w) where [w.accepts_click : w -> {}]
	on_click_latest = |key, pending, task!| Prop.one(
		On(
			"click",
			0,
			With(
				|s, _, _, _, ctx| {
					ctx.latest!(key, task!)
					pending(s)
				},
			),
		),
	)

	## In an item of an `each`: remove the item.
	on_click_remove : {} -> Prop(s, w) where [w.accepts_click : w -> {}]
	on_click_remove = |{}| Prop.one(RemoveIf("click", |_, _, _, _| Bool.True))

	## The whole new text of a text input; at most one per frame per input.
	on_input : (Str, s -> s) -> Prop(s, w) where [w.accepts_edit : w -> {}]
	on_input = |k| Prop.one(On("input", 0, Pure(|s, _, _, ev| k(ev, s))))

	on_input_with : (Str, s, Ctx(s) => s) -> Prop(s, w) where [w.accepts_edit : w -> {}]
	on_input_with = |h!| Prop.one(On("input", 0, With(|s, _, _, ev, ctx| h!(ev, s, ctx))))

	## Every input writes `pending` and restarts the task under `key` (search as
	## you type, autosave): the previous one is canceled in its wait.
	on_input_latest : Str, (Str, s -> s), (Str, Io(s) => Try({}, [Canceled, ..e])) -> Prop(s, w) where [w.accepts_edit : w -> {}]
	on_input_latest = |key, pending, task!| Prop.one(
		On(
			"input",
			0,
			With(
				|s, _, _, ev, ctx| {
					ctx.latest!(key, |io| task!(ev, io))
					pending(ev, s)
				},
			),
		),
	)

	## Enter in a `text_input`. It gets the text.
	on_submit : (Str, s -> s) -> Prop(s, w) where [w.accepts_submit : w -> {}]
	on_submit = |k| Prop.one(On("submit", 0, Pure(|s, _, _, ev| k(ev, s))))

	on_submit_with : (Str, s, Ctx(s) => s) -> Prop(s, w) where [w.accepts_submit : w -> {}]
	on_submit_with = |h!| Prop.one(On("submit", 0, With(|s, _, _, ev, ctx| h!(ev, s, ctx))))

	## Enter writes `pending` with the text, then starts `task!` with it.
	on_submit_run : (Str, s -> s), (Str, Io(s) => Try({}, [Canceled, ..e])) -> Prop(s, w) where [w.accepts_submit : w -> {}]
	on_submit_run = |pending, task!| Prop.one(
		On(
			"submit",
			0,
			With(
				|s, _, _, ev, ctx| {
					ctx.run!(|io| task!(ev, io))
					pending(ev, s)
				},
			),
		),
	)

	on_toggle : (Bool, s -> s) -> Prop(s, w) where [w.accepts_check : w -> {}]
	on_toggle = |k| Prop.one(On("change", 0, Pure(|s, _, _, ev| k(ev == "true", s))))

	on_slide : (F64, s -> s) -> Prop(s, w) where [w.accepts_slide : w -> {}]
	on_slide = |k| Prop.one(On("change", 0, Pure(|s, _, _, ev| k(F64.from_str(ev) ?? 0, s))))

	## The key of the option the user picked in a `select`.
	on_pick : (Str, s -> s) -> Prop(s, w) where [w.accepts_pick : w -> {}]
	on_pick = |k| Prop.one(On("change", 0, Pure(|s, _, _, ev| k(ev, s))))

	## Keyboard focus came (True) or went (False).
	on_focus : (Bool, s -> s) -> Prop(s, w) where [w.accepts_focus : w -> {}]
	on_focus = |k| Prop.one(On("focus", 0, Pure(|s, _, _, ev| k(ev == "true", s))))

	on_focus_with : (Bool, s, Ctx(s) => s) -> Prop(s, w) where [w.accepts_focus : w -> {}]
	on_focus_with = |h!| Prop.one(On("focus", 0, With(|s, _, _, ev, ctx| h!(ev == "true", s, ctx))))

	## A text input or a text area lost the keyboard focus.
	on_blur : (s -> s) -> Prop(s, w) where [w.accepts_edit : w -> {}]
	on_blur = |k| Prop.one(On("blur", 0, Pure(|s, _, _, _| k(s))))

	## The pointer came over a container (True) or left it (False). Prefer
	## `hover(...)` or `styled` for looks: they need no handler.
	on_hover : (Bool, s -> s) -> Prop(s, w) where [w.accepts_hover : w -> {}]
	on_hover = |k| Prop.one(On("hover", 0, Pure(|s, _, _, ev| k(ev == "true", s))))

	## Any event by name, with its data, and a `Ctx` to start tasks.
	on_with : Str, (Str, s, Ctx(s) => s) -> Prop(s, w)
	on_with = |event, h!| Prop.one(On(event, 0, With(|s, _, _, ev, ctx| h!(ev, s, ctx))))

	# ---- overlays, menus, tabs, panes, rich text (batch 2A) ----

	## A modal dialog over the window: the window under it is grayed and takes no
	## input. Mount it with `show` (the model owns whether it is open); Escape or a
	## click on the gray area sends `on_dismiss`.
	## `Dvui.show(|m| m.confirm, Dvui.dialog([Dvui.on_dismiss(|m| { ..m, confirm: Bool.False })], [..]))`
	dialog : List(Prop(s, Dvui.Overlay)), List(View(s)) -> View(s)
	dialog = |props, children| View.node("dialog", flat(props), children)

	## Escape, or a click outside the dialog or the open popover.
	on_dismiss : (s -> s) -> Prop(s, w) where [w.accepts_overlay : w -> {}]
	on_dismiss = |k| Prop.one(On("dismiss", 0, Pure(|s, _, _, _| k(s))))

	## A floating box next to `anchor`. With `open_of` the model owns whether it is
	## open (`on_dismiss` for Escape and clicks outside); without, it opens while
	## the pointer rests on the anchor (and on the box), as a rich tooltip.
	popover : List(Prop(s, Dvui.Overlay)), View(s), List(View(s)) -> View(s)
	popover = |props, target, content| View.node("popover", flat(props), [target, View.node("overlay_body", [], content)])

	## Whether a `popover` or `expander` is open: the model owns it.
	open_of : (s -> Bool) -> Prop(s, w) where [w.accepts_overlay : w -> {}]
	open_of = |f| Prop.one(Hole(11, "open", View.str_fn(|m| if (f(m)) "true" else "false")))

	## The user opened (True) or closed (False) an `expander`, or a hover `popover`
	## opened or closed.
	on_open : (Bool, s -> s) -> Prop(s, w) where [w.accepts_overlay : w -> {}]
	on_open = |k| Prop.one(On("open", 0, Pure(|s, _, _, ev| k(ev == "true", s))))

	## Where a `popover` opens (default `Below`).
	placement : Dvui.Placement -> Prop(s, w) where [w.accepts_overlay : w -> {}]
	placement = |p| Prop.static("placement", Style.placement_wire(p))

	## A header that opens and closes its children. Without `open_of` it starts
	## closed and the host keeps its state.
	expander : Str, List(Prop(s, Dvui.Overlay)), List(View(s)) -> View(s)
	expander = |title_text, props, children| View.node("expander", flat(props).prepend(Static("title", title_text)), children)

	## A menu bar: `menu`s and `menu_item`s side by side.
	menu_bar : List(View(s)) -> View(s)
	menu_bar = |items| View.node("menu_bar", [], items)

	## A menu entry that opens its items (`menu_item`, `menu`, `separator`) in a
	## floating menu; inside a menu it is a submenu. Keyboard navigation is DVUI's.
	menu : Str, List(View(s)) -> View(s)
	menu = |title_text, items| View.node("menu", [Static("title", title_text)], items)

	## An item of a menu: `on_click` runs and the whole menu chain closes.
	menu_item : List(Prop(s, Dvui.MenuItem)), List(View(s)) -> View(s)
	menu_item = |props, children| View.node("menu_item", flat(props), children)

	## The key hint drawn at the end of a `menu_item` ("Ctrl+S"). It is only text and binds no
	## key: add a `shortcut` with the same keys, outside the menu.
	accel : Str -> Prop(s, w) where [w.accepts_menu : w -> {}]
	accel = |t| Prop.static("accel", t)

	## `target` with a menu of `items` that opens on a right click (or a long press).
	context_menu : List(View(s)), View(s) -> View(s)
	context_menu = |items, target| View.node("context_menu", [], [target, View.node("overlay_body", [], items)])

	## A tab strip over the content of the selected tab. The model owns the
	## selection (`selected`, `pick`); the content is a `switch`, so a hidden tab
	## is unmounted (its tasks are canceled).
	tabs : List(Prop(s, Dvui.Tabs)), (s -> Str), (Str, s -> s), List({ key : Str, title : Str, content : View(s) }) -> View(s)
	tabs = |props, selected, pick, list| {
		var $strip = []
		for t in list {
			$strip = $strip.append(View.node("tab", [Static("key", t.key)], [View.text(t.title)]))
		}
		attrs = flat(props).concat([Hole(12, "selected", View.str_fn(selected)), On("change", 0, Pure(|s, _, _, ev| pick(ev, s)))])
		View.node("tabs", attrs, $strip.append(View.switch(selected, |k| tab_content(list, k))))
	}

	## Two panes with a handle between them: `Horizontal` side by side, `Vertical`
	## one above the other. Without `ratio_of` the host keeps the ratio.
	split : Dvui.Axis, List(Prop(s, Dvui.Split)), View(s), View(s) -> View(s)
	split = |axis, props, first, second| View.node("split", flat(props).prepend(Static("axis", Style.axis_wire(axis))), [first, second])

	## The first pane's share, 0 to 1 (live state, as a slider's value).
	ratio_of : (s -> F64) -> Prop(s, w) where [w.accepts_split : w -> {}]
	ratio_of = |f| Prop.one(Hole(12, "value", View.str_fn(|s| f(s).to_str())))

	## The user dragged the handle: the new ratio (at most once per frame).
	on_split : (F64, s -> s) -> Prop(s, w) where [w.accepts_split : w -> {}]
	on_split = |k| Prop.one(On("change", 0, Pure(|s, _, _, ev| k(F64.from_str(ev) ?? 0.5, s))))

	## A run of text with its own color and font, inside a `label`.
	span : List(Prop(s, Dvui.Span)), List(View(s)) -> View(s)
	span = |props, children| View.node("span", flat(props), children)

	## Clickable text inside a `label` (underlined, in the theme's focus color).
	link : Str, (s -> s) -> View(s)
	link = |caption, k| View.node("text_link", [On("click", 0, Pure(|s, _, _, _| k(s)))], [View.text(caption)])

	## Radio buttons, one per `option`; the same props as `select`
	## (`selected_of`, `on_pick`).
	radio_group : List(Prop(s, Dvui.Select)), List(View(s)) -> View(s)
	radio_group = |props, options| View.node("radio_group", flat(props), options)

	## A progress bar, 0 to 1.
	progress : F64, List(Prop(s, Dvui.Progress)) -> View(s)
	progress = |fraction, props| View.node("progress", flat(props).prepend(Static("fraction", fraction.to_str())), [])

	## A progress bar that reads the model.
	progress_of : (s -> F64), List(Prop(s, Dvui.Progress)) -> View(s)
	progress_of = |f, props| View.node("progress", flat(props).prepend(Hole(11, "fraction", View.str_fn(|s| f(s).to_str()))), [])

	# ---- batch 3B: model-dependent styles, grids and tables, canvas, drops, a11y ----

	## A style computed from the model: inline CSS from a literal per branch
	## (`Dvui.style_of(|t| if t.done "text-decoration: line-through" else "")`), or
	## a `Style` (deprecated typed fields). One packed hole (`Style.pack`), so a node
	## costs one cell however many props the style sets. On a change the host goes
	## back to the node's static props and its other holes, then applies the style.
	## For a look that follows the theme, use tokens (no hole) instead.
	style_of : (s -> Style) -> Prop(s, w) where [w.accepts_box : w -> {}, w.accepts_paint : w -> {}]
	style_of = |f| Prop.one(Hole(11, "style", View.str_fn(|m| Style.pack(f(m).to_wire()))))

	## `styled` that also reads the model: `f` runs five times per refresh of the hole
	## (the five status points of `Style.sampled`).
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	styled_of : (s, Style.Status -> Style) -> Prop(s, w) where [w.accepts_box : w -> {}, w.accepts_paint : w -> {}]
	styled_of = |f| Prop.one(Hole(11, "style", View.str_fn(|m| Style.pack(Style.sampled(|st| f(m, st))))))

	## One of two styles by a condition (a selected row): both are encoded once, when
	## the view is built; the hole only picks one of the two strings.
	## **Deprecated** (CSS M1): a typed look prop. It keeps working as an inline
	## declaration, but will be removed: use `class` with a stylesheet
	## (`Dvui.stylesheet`) or inline CSS (`Dvui.style("...")`).
	style_if : (s -> Bool), Style, Style -> Prop(s, w) where [w.accepts_box : w -> {}, w.accepts_paint : w -> {}]
	style_if = |cond, yes, no| {
		a = Style.pack(yes.to_wire())
		b = Style.pack(no.to_wire())
		Prop.one(Hole(11, "style", View.str_fn(|m| if (cond(m)) a else b)))
	}

	## A grid with one size per column (`Px`, `Fill`, `Fit`, `Pct`): `Fit` columns are
	## as wide as their widest cell (measured in the last frame), `Fill` columns share
	## what is left. Children fill the cells row by row; `align` places a cell's
	## content on the y axis and `justify` (Start, Center, End) on the x axis.
	grid_cols : List(Dvui.Size), List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)
	grid_cols = |sizes, props, children|
		View.node(
			"grid",
			flat(props).prepend(Static("col_sizes", Str.join_with(sizes.map(Style.size_wire), " "))).prepend(Static("cols", sizes.len().to_str())),
			children,
		)

	## A table: a header row of the columns' titles, then one row per item of the list
	## behind `lens`, keyed (a keyed `each`, gated by `==`). The rows are in a scroll
	## that culls them when there are 64 or more (only the visible rows are walked).
	## A click on a header is `on_sort` with the column and a direction (the host
	## flips it on a second click); the model sorts its list.
	table : List(Prop(s, Dvui.Table)), Lens(s, List(a)), (a -> Str), List(Dvui.Column(a)) -> View(s) where [a.is_eq : a, a -> Bool]
	table = |props, lens, key, cols| {
		head = View.node("table_head", [], cols.map(|c| View.node("th", [], [View.text(c.title)])))
		tr_view = View.node("tr", [], cols.map(|c| c.cell))
		body = View.node("scroll", [Static("axis", "y"), Static("width", "fill"), Static("height", "fill")], [View.node("column", [], [Lift.each_eq(lens, key, tr_view)])])
		View.node("table", flat(props).prepend(Static("col_sizes", Str.join_with(cols.map(|c| Style.size_wire(c.width)), " "))), [head, body])
	}

	## A click on the header of column `i` (from 0): sort by it in that direction.
	on_sort : (U64, Dvui.SortDir, s -> s) -> Prop(s, w) where [w.accepts_sort : w -> {}]
	on_sort = |k|
		Prop.one(
			On(
				"sort",
				0,
				Pure(
					|s, _, _, ev| {
						e = sort_event(ev)
						k(e.column, e.direction, s)
					},
				),
			),
		)

	## The sort of the event text of the host: what `onsort` of a `<table>` gives its handler.
	sort_data : Str -> Dvui.SortEvent
	sort_data = |ev| sort_event(ev)

	## Retained drawing: the shapes of the model, drawn every frame from the hole's
	## last value (the hole runs only when the model changes).
	canvas : List(Prop(s, Dvui.Canvas)), (s -> List(Dvui.Shape)) -> View(s)
	canvas = |props, shapes| View.node("canvas", flat(props).append(Hole(11, "shapes", View.str_fn(|m| Dvui.shapes_wire(shapes(m))))), [])

	## The shapes for the markup of a template: `<canvas shapes={Dvui.shapes_wire(shapes)} />`.
	shapes_wire : List(Dvui.Shape) -> Str
	shapes_wire = |shapes| Str.join_with(shapes.map(shape_wire), "\n")

	## The GPU surface of a canvas: `GpuDevice.surface!(name)` of the app gets a surface of the
	## canvas's size in device pixels, and the canvas draws its picture at each `frame!`, under
	## its shapes.
	gpu : Str -> Prop(s, w) where [w.accepts_gpu : w -> {}]
	gpu = |name| Prop.static("gpu", name)

	## A handler of a pointer event on a container, a canvas, a plot, a button or a label:
	## `Down` (`pointerdown`), `Up`, `Move`, `Cancel`, `Click`, `AuxClick` (the middle, back,
	## forward or secondary button) or `ContextMenu` (the secondary button, a long press of a
	## finger). It gets the `Input.PointerEvent` (`local`: the point in the node's box). The
	## innermost node with a handler of the event gets it. For `|capture`, `|lock` or the
	## samples of a move use `on_pointer_down` and `on_pointer_samples`.
	on_pointer : [Down, Up, Move, Cancel, Click, AuxClick, ContextMenu], (Input.PointerEvent, s -> s) -> Prop(s, w) where [w.accepts_pointer : w -> {}]
	on_pointer = |which, k| Prop.one(On(pointer_name(which), 0, Pure(|s, _, _, ev| k(Input.pointer(ev), s))))

	## `on_pointer` that can start effects through the Ctx (`ctx.release_pointer!(e.id)`).
	on_pointer_with : [Down, Up, Move, Cancel, Click, AuxClick, ContextMenu], (Input.PointerEvent, s, Ctx(s) => s) -> Prop(s, w) where [w.accepts_pointer : w -> {}]
	on_pointer_with = |which, h!| Prop.one(On(pointer_name(which), 0, With(|s, _, _, ev, ctx| h!(Input.pointer(ev), s, ctx))))

	## A `pointerdown` handler with the template's modifiers: `capture` (the node gets this
	## pointer's moves, release and cancel wherever it goes, until the release or a cancel),
	## `lock` (pointer lock: the cursor hidden, `e.movement` past the screen edge; Escape or
	## `ctx.unlock_pointer!()` ends it) and `samples`.
	on_pointer_down : { capture : Bool, lock : Bool, samples : Bool }, (Input.PointerEvent, s -> s) -> Prop(s, w) where [w.accepts_pointer : w -> {}]
	on_pointer_down = |o, k| {
		mode = (if (o.capture) 128.U16 else 0).bitwise_or(if (o.samples) 256 else 0).bitwise_or(if (o.lock) 512 else 0)
		Prop.one(On("pointerdown", mode, Pure(|s, _, _, ev| k(if (o.samples) Input.pointer_samples(ev) else Input.pointer(ev), s))))
	}

	## A `pointermove` handler that gets every move of the frame (`e.samples`, oldest first,
	## the last is this event): ink. `e.predicted` is empty on the desktop.
	on_pointer_samples : (Input.PointerEvent, s -> s) -> Prop(s, w) where [w.accepts_pointer : w -> {}]
	on_pointer_samples = |k| Prop.one(On("pointermove", 256, Pure(|s, _, _, ev| k(Input.pointer_samples(ev), s))))

	## A wheel or trackpad scroll over the node (`Input.WheelEvent`, CSS px, down and right
	## positive; `zoom` with Control or a pinch). A scroll around the node does not scroll.
	on_wheel : (Input.WheelEvent, s -> s) -> Prop(s, w) where [w.accepts_pointer : w -> {}]
	on_wheel = |k| Prop.one(On("wheel", 0, Pure(|s, _, _, ev| k(Input.wheel(ev), s))))

	## The pointer lock that `on_pointer_down({ lock: Bool.True, .. })` asked for started
	## (True) or ended (False: Escape, `ctx.unlock_pointer!()`, the window lost the focus).
	on_lock : (Bool, s -> s) -> Prop(s, w) where [w.accepts_pointer : w -> {}]
	on_lock = |k| Prop.one(On("lock", 0, Pure(|s, _, _, ev| k(ev == "true", s))))

	## Lines of points with axes (DVUI's plot): `Dvui.plot([], |m| [{ label: "cpu", points: m.cpu, color: Token(Primary) }])`.
	plot : List(Prop(s, Dvui.Canvas)), (s -> List(Dvui.Series)) -> View(s)
	plot = |props, series| View.node("plot", flat(props).append(Hole(11, "series", View.str_fn(|m| Str.join_with(series(m).map(series_wire), "\n")))), [])

	## Files dropped on this node (from a file manager): their paths. The innermost
	## node with `on_files` under the drop point gets them.
	on_files : (List(Str), s -> s) -> Prop(s, w) where [w.accepts_box : w -> {}]
	on_files = |k| Prop.one(On("files", 0, Pure(|s, _, _, ev| k(ev.split_on("\n").keep_if(|p| p != ""), s))))

	## Picked files as handles (core `Ctx.picked`: the files a `file_button`'s chooser
	## picked, or the files dropped on this node), for `Ctx.read_file!`, `digest_file!`,
	## `save_copy!` and the rest. `on_files` gives OS paths instead (for `File.read!`).
	## The innermost node with `on_files` or `on_picked` under the drop point gets them.
	on_picked : ({ files : List(Ctx.FileInfo), refused : U64 }, s -> s) -> Prop(s, w) where [w.accepts_box : w -> {}]
	on_picked = |k| Prop.one(On("picked", 0, Pure(|s, _, _, ev| k(Ctx.picked(ev), s))))

	## A button that opens the system's file chooser (several files); the files the user
	## picks come to its `on_picked` as handles, as a web `<input type=file>`'s do.
	## `Dvui.file_button("Choose files…", [Dvui.on_picked(|got, m| ...)])`.
	file_button : Str, List(Prop(s, Dvui.Button)) -> View(s)
	file_button = |caption, props| View.node("button", flat(props).append(Static("picks", "many")), [View.text(caption)])

	## Files dropped anywhere on the window of this node that no `on_files` node took.
	on_files_dropped : (List(Str), s -> s) -> View(s)
	on_files_dropped = |k| Sub("window", "files", On("files", 0, Pure(|s, _, _, ev| k(ev.split_on("\n").keep_if(|p| p != ""), s))))

	## The system's color scheme: once when this node mounts, then on every change
	## (`Light` when the system says nothing). For looks prefer `theme_auto`.
	on_scheme : ([Light, Dark], s -> s) -> View(s)
	on_scheme = |k| media("prefers-color-scheme\ndark\nlight", |v, s| k(if (v == "dark") Dark else Light, s))

	## The system asks for less motion (`True`): once when this node mounts, then on
	## every change. GNOME's "enable animations" setting is the source;
	## `BOINK_REDUCED_MOTION` overrides it.
	on_reduced_motion : (Bool, s -> s) -> View(s)
	on_reduced_motion = |k| media("prefers-reduced-motion\nreduce\nno-preference", |v, s| k(v == "reduce", s))

	## Run `k` once on each frame of the window while this node is mounted. `k` gets the frame
	## time in ms of the host clock (the virtual clock in a test). Mount it only while something
	## moves, so the window sleeps when it settled:
	## `Dvui.show(|m| m.bar.moving(), Dvui.on_frame(|t, m| { ..m, bar: m.bar.step(t) }))`
	## (`core.Motion`, `core.Timeline`).
	on_frame : (F64, s -> s) -> View(s)
	on_frame = |k| Sub("frame", "", On("frame", 0, Pure(|s, _, _, ev| k(F64.from_str(ev) ?? 0.0, s))))

	## The accessible name of the node (screen readers through DVUI's AccessKit) and a
	## test locator (`click name "Save"` in scripts).
	a11y : Str -> Prop(s, w)
	a11y = |name| Prop.static("a11y", name)

	## A form field: `caption` (muted text) above `input`. The caption is also the accessible name
	## of the first focusable widget inside `input` (unless it has its own `a11y`).
	field : Str, View(s) -> View(s)
	field = |caption, input| View.node("field", [Static("caption", caption), Static("gap", "2")], [View.node("label", [Static("fg", "@text_muted")], [View.text(caption)]), input])

	## How the image fills its box (default `Contain`).
	fit : Dvui.Fit -> Prop(s, w) where [w.accepts_fit : w -> {}]
	fit = |f| Prop.static("fit", Style.fit_wire(f))

	## The line height as a factor of the font's (1.0 is the font's own).
	line_height : F64 -> Prop(s, w) where [w.accepts_font : w -> {}]
	line_height = |f| Prop.static("line_height", f.to_str())

	## Suggestions under a `text_input` while it has the focus (a combo box): picking
	## one sets the input's text (an `input` event) and runs `on_suggest`.
	suggest_of : (s -> List(Str)) -> Prop(s, w) where [w.accepts_suggest : w -> {}]
	suggest_of = |f| Prop.one(Hole(11, "suggest", View.str_fn(|m| Str.join_with(f(m).map(|x| x.replace_each("\n", " ")), "\n"))))

	on_suggest : (Str, s -> s) -> Prop(s, w) where [w.accepts_suggest : w -> {}]
	on_suggest = |k| Prop.one(On("suggest", 0, Pure(|s, _, _, ev| k(ev, s))))

	## A keyed list whose items the user drags to new places (by the handle at each
	## item's start): the host sends the move and the list behind `lens` is written.
	reorder : List(Prop(s, Dvui.Container)), Lens(s, List(a)), (a -> Str), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	reorder = |props, lens, key, item| {
		moved = |s, _, _, ev| lens.modify(s, |l| Input.apply_reorder(l, reorder_event(ev)))
		View.node("reorder", flat(props).append(On("reorder", 0, Pure(moved))), [Lift.each_eq(lens, key, item)])
	}

	## The move of the event text of the host: what `onreorder` of a `<reorder>` gets.
	reorder_data : Str -> Input.Reorder
	reorder_data = |ev| reorder_event(ev)

	## Notifications in a corner of the window, over everything: one per item of the
	## list behind `lens` (the model owns them; a `task` can remove one after a delay).
	toasts : Lens(s, List(a)), (a -> Str), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	toasts = |lens, key, item| View.node("toasts", [], [Lift.each_eq(lens, key, item)])

	# ---- structure: the core combinators, as in `Html` ----

	## A label scope (`Html.scope`, `Lift.scope`): `labels` (paths of the model split
	## by a space, relative to the scope around it; `/path` from the root) name what
	## `child` reads and writes. The host skips its holes after a write elsewhere, and
	## its handlers, replies and tasks write only there unless they say more with
	## `.writes(labels)` (docs/BOINK_WRITES.md 3.1). A promise: the check host reports a
	## hole that a write changed but its labels missed.
	## `Dvui.scope("draft", Dvui.text_input([Dvui.value_of(|m| m.draft), ..]))`.
	scope : Str, View(s) -> View(s)
	scope = |labels, child| Lift.scope(labels, child)

	## A keyed list, gated by `==` (`Lift.each_eq_computed`): after a plain
	## write, an unchanged list costs one compare and no keys call, and a
	## changed list refreshes only the items that are new or not `==` to their
	## old value. So plain handlers are cheap; `.writes(labels)` and `.keeps_items()`
	## are hints for very large lists. Signed zero: an item that changes only
	## from `0.0` to `-0.0` keeps its old text; use `each_any` where that matters.
	##
	## The list may be stored (a field) or computed by the lens (a filter,
	## `Lens.filtered`): every item write, also from a `Ctx` handler or a task
	## node in the row, keeps the list's length and order, so any lawful lens
	## round-trips.
	each : Lens(s, List(a)), (a -> Str), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	each = |lens, key, item| Lift.each_eq_computed(lens, key, item)

	## A lazy keyed list (`{#each xs as x (x.id) lazy}`; docs/dvui/TEMPLATES.md): the engine
	## mounts only the rows in view of the scroll that holds it (`Dvui.scroll`, or the
	## `column` or `row` that is the scroll's only child) and the rows `overscan` places past
	## its edges. The host sizes the rest from the mean row height, and keeps the first row in
	## view in its place when rows come or go above it. `Lazy.{}` has the defaults. Item
	## writes and `Ctx.edit!` reports are as for `Lift.each` (a stored list: the model's
	## list is the list this shows); `on_range` of the options gets the rows in view.
	each_lazy : Lens(s, List(a)), (a -> Str), Lazy(s), View(a) -> View(s)
	each_lazy = |lens, key, opts, item| Lift.each_lazy(lens, key, opts, item)

	## `each_lazy` over the items that `keep` keeps (`{#each xs.keep_if(f) as x (x.id) lazy}`).
	each_lazy_kept : Lens(s, List(a)), (a -> Bool), (a -> Str), Lazy(s), View(a) -> View(s)
	each_lazy_kept = |lens, keep, key, opts, item| Lift.each_lazy_kept(lens, keep, key, opts, item)

	## The same as `each` (`Lift.each_eq_computed`): the name `Html` and `Lift`
	## use for a list that the lens computes, such as `Lens.filtered`.
	each_computed : Lens(s, List(a)), (a -> Str), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	each_computed = |lens, key, item| Lift.each_eq_computed(lens, key, item)

	## `each` with a parent policy (child proposes, parent decides,
	## `Lift.each_policy`): `policy(key, model)` runs after every write from
	## inside the item with that key (a handler, a reply, a task write, its
	## removal). It may change other items: the host compares every kept item
	## after an item write.
	each_policy : Lens(s, List(a)), (a -> Str), (Str, s -> s), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	each_policy = |lens, key, policy, item| Lift.each_policy(lens, key, policy, item)

	## `each` without the gate, for items without `==` (a function inside):
	## every item refreshes after a write from outside the list (`Lift.each`).
	each_any : Lens(s, List(a)), (a -> Str), View(a) -> View(s)
	each_any = |lens, key, item| Lift.each(lens, key, item)

	## A view of the part behind `lens`, gated by `==` (`Lift.focus_eq`): after a
	## plain write it refreshes only when the part changed.
	focus : Lens(s, a), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	focus = |lens, child| Lift.focus_eq(lens, child)

	## `focus` without the gate, for a part without `==`.
	focus_any : Lens(s, a), View(a) -> View(s)
	focus_any = |lens, child| Lift.focus(lens, child)

	## `focus` with a parent policy (child proposes, parent decides,
	## `Lift.focus_policy`): after every write from inside the child (a
	## handler, a reply, a task write) the parent runs `policy` on the whole
	## model. It can derive a summary, clamp, veto (reset a draft to its
	## committed value) or route a request field the child set. The child
	## stays typed on its own part.
	focus_policy : Lens(s, a), (s -> s), View(a) -> View(s)
	focus_policy = |lens, policy, child| Lift.focus_policy(lens, policy, child)

	## A read-only view of a value derived from the model (`Lift.memo`): a
	## chart or a summary that refreshes only when `project(model)` is not
	## `==` to its old value. A handler or a subscription inside crashes when
	## the view is built: a write through a projection would be lost.
	memo : (s -> k), View(k) -> View(s) where [k.is_eq : k, k -> Bool]
	memo = |project, child| Lift.memo(project, child)

	## Show `child` on the `Ok` part, and nothing on `Err` (`Lift.focus_try`):
	## for state that is a `Try` or, with a lens to one case, a tag union.
	focus_try : Lens(s, Try(a, e)), View(a) -> View(s)
	focus_try = |lens, child| Lift.focus_try(lens, child)

	show : (s -> Bool), View(s) -> View(s)
	show = |f, child| View.show(f, child)

	switch : (s -> Str), (Str -> View(s)) -> View(s)
	switch = |f, branch| View.switch(f, branch)

	## Pick a branch by a value of a tag union (`View.switch_on`):
	## `Dvui.switch_on(|m| page_id(m.page), [HomeId, CountersId], page_view)`.
	## A typo in a case is a type error, unlike a `switch` key string. A value
	## missing from `cases` shows nothing.
	switch_on : (s -> k), List(k), (k -> View(s)) -> View(s) where [k.is_eq : k, k -> Bool]
	switch_on = |f, cases, branch| View.switch_on(f, cases, branch)

	each_sel : Lens(s, List(a)), (a -> Str), Lens(s, Str), View(Lift.Sel(a)) -> View(s)
	each_sel = |lens, key, sel, item| Lift.each_sel(lens, key, sel, item)

	focus_with : Lens(s, a), Lens(s, b), View(Lens.Shared(a, b)) -> View(s)
	focus_with = |local, sh, child| Lift.focus_with(local, sh, child)

	focus_shared : Lens({ shared : b, ..r }, a), View(Lens.Shared(a, b)) -> View({ shared : b, ..r })
	focus_shared = |local, child| Lift.focus_shared(local, child)

	## A keyed list whose items also read and write the shared state behind
	## `sh` (`Lift.each_with_eq`): gated by `==` on the list and on the shared
	## state. When the shared state changed, after any plain write (also from
	## an item), every item refreshes; else only the items that changed. A
	## `.keeps_items()` hint promises the write changes no shared state either.
	each_with : Lens(s, List(a)), (a -> Str), Lens(s, b), View(Lens.Shared(a, b)) -> View(s) where [a.is_eq : a, a -> Bool, b.is_eq : b, b -> Bool]
	each_with = |lens, key, sh, item| Lift.each_with_eq(lens, key, sh, item)

	## `each_with` with the `shared` field of the model.
	each_shared : Lens({ shared : b, ..r }, List(a)), (a -> Str), View(Lens.Shared(a, b)) -> View({ shared : b, ..r }) where [a.is_eq : a, a -> Bool, b.is_eq : b, b -> Bool]
	each_shared = |lens, key, item| Lift.each_shared_eq(lens, key, item)

	# ---- tasks: the core task nodes ----

	## A task that runs while this node is mounted (`View.task`).
	task : Str, (Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	task = |name, task!| View.task(name, task!)

	## `task`, but an error other than `Canceled` goes into the model through
	## `on_err` (and is not printed): an app started from a launcher has no
	## visible standard error. The handler's type includes `Canceled` (a row
	## cannot exclude it); it is never called with it.
	task_or : Str, (Io(s) => Try({}, [Canceled, ..e])), ([Canceled, ..e], s -> s) -> View(s)
	task_or = |name, task!, on_err|
		View.task(
			name,
			|io| {
				match task!(io) {
					Ok({}) => Ok({})
					Err(Canceled) => Err(Canceled)
					Err(e) => {
						io.write!(|s| on_err(e, s))
						Ok({})
					}
				}
			},
		)

	## A keyed task node (`View.effect`): a task restarted when `key(model)` changes;
	## one template serves every key, and the task writes in the label scope around it.
	effect : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	effect = |key, task!| View.effect(key, task!)

	# ---- subscriptions (in the window of their node) ----

	every : U64, (I64, s -> s) -> View(s)
	every = |ms, k| Sub("every", ms.to_str(), On("every", 0, Pure(|s, _, _, ev| k(I64.from_str(ev) ?? 0, s))))

	## Every key press that no widget took (a focused text input takes typing,
	## arrows and the clipboard keys).
	on_key_down : (Dvui.KeyEvent, s -> s) -> View(s)
	on_key_down = |k| Sub("key", "keydown\n0", On("keydown", 0, Pure(|s, _, _, ev| k(key_event(ev), s))))

	## The key of the event text of the host: what `<boink:key event="keydown">` gives its handler.
	key_data : Str -> Dvui.KeyEvent
	key_data = |ev| key_event(ev)

	## A keyboard shortcut: `Dvui.shortcut([Ctrl], S, save)`, `Dvui.shortcut([], Escape, close)`.
	## The modifiers must match exactly. It fires even while a text input has
	## focus, unless the input takes that key (typing, arrows, the clipboard keys).
	shortcut : List(Dvui.Mod), Dvui.Key, (s -> s) -> View(s)
	shortcut = |mods, key, k| Sub("key", "shortcut\n${shortcut_wire(mods, key)}", On("keydown", 0, Pure(|s, _, _, _| k(s))))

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

	# ---- widgets 3: window subscriptions, transitions, tree view, pickers, tables ----

	## The look the system asks for: the color scheme, reduced motion (animations
	## off) and the window's scale (pixels per logical pixel). `on_scheme` is the
	## scheme alone.
	Appearance : { scheme : [Light, Dark], reduced_motion : Bool, scale : F64 }

	## Why the app ends: `System` (an OS quit: SIGTERM, SIGINT, logout) or
	## `LastWindow` (the main window was closed and has no `on_close`).
	QuitReason : [System, LastWindow]

	Motion : Style.Motion

	## The x alignment of a table column (`col_align`).
	ColumnAlign : [Start, Center, End]

	## How a `tree_view` reads its flat list of items: the key, the depth (0 for a
	## root) and whether an item has children (the items after it with a greater depth).
	TreeOf(a) : { key : a -> Str, depth : a -> U32, branch : a -> Bool }

	## The window around this node got (True) or lost (False) the keyboard focus of
	## the OS: once when this node mounts, then on every change.
	on_window_focus : (Bool, s -> s) -> View(s)
	on_window_focus = |k| Sub("window", "focus", On("focus", 0, Pure(|s, _, _, ev| k(ev == "true", s))))

	## The appearance of the window around this node: once when this node mounts,
	## then on every change (the scheme, reduced motion, a move to a display with
	## another scale).
	on_appearance : (Dvui.Appearance, s -> s) -> View(s)
	on_appearance = |k| Sub("window", "appearance", On("appearance", 0, Pure(|s, _, _, ev| k(appearance_event(ev), s))))

	## The app is about to end: the write is applied, then the app exits as before
	## (every task is canceled, its `defer!` writes run). It cannot keep the app open:
	## for the main window's close button use `on_close`.
	on_quit : (Dvui.QuitReason, s -> s) -> View(s)
	on_quit = |k| Sub("window", "quit", On("quit", 0, Pure(|s, _, _, ev| k(if (ev == "window") LastWindow else System, s))))

	## Changes of the node's colors (`bg`, `fg`, `border`: a hover, a press, a focus,
	## a model value) and of its opacity move over `ms` milliseconds instead of at
	## once. On `dialog` and `expander`: the dialog fades in, the body grows in.
	## Frames are drawn only while something moves; reduced motion makes it instant.
	transition : U32 -> Prop(s, w) where [w.accepts_paint : w -> {}]
	transition = |ms| Prop.static("transition", ms.to_str())

	## The node plays `t` (a `dvui.Tween`) when a refresh mounts it: `show`, `switch`, a
	## keyed `each` (not the first mount, not a part that mounts with its parent, unless
	## `t` is `.global()`). Reduced motion shows it at once, unless `t` is `.always()`.
	## `Dvui.label([Dvui.intro(Tween.fade({}))], ..)`.
	intro : Tween -> Prop(s, w)
	intro = |t| Prop.one(t.intro())

	## The node plays `t` when it goes (the same cases as `intro`): it stays, drawn but not
	## hit, until the play ends, then it is removed. Mounted again during the play, it comes
	## back from where it is.
	outro : Tween -> Prop(s, w)
	outro = |t| Prop.one(t.outro())

	## The node plays `t` both when it comes and when it goes (`Tween.transition`; the
	## name `transition` is the color transition above).
	in_out : Tween -> Prop(s, w)
	in_out = |t| Prop.one(t.transition())

	## The node plays `t` from the moment it is made until it goes (`Tween.repeat`, `forever`,
	## `alternate`): a layer of its own, beside `intro` and `outro`.
	play : Tween -> Prop(s, w)
	play = |t| Prop.one(t.play())

	## On the root node of a keyed `each` item: when a refresh of the list inserts,
	## removes or moves items, the item plays `t` (`Tween.flip({})`) from the place it
	## was drawn at to its new one (FLIP; moved again during the play, it starts from
	## where it is). Reduced motion moves it at once, unless `t` is `.always()`. A
	## leaving item (`outro`) stays in the flow until its outro ends, so the items after
	## it move up only then. Not `animate`: that is the enter widget below.
	animate_items : Tween -> Prop(s, w)
	animate_items = |t| Prop.one(t.animate())

	## The children come in (`Fade`, or grow `Vertical`ly or `Horizontal`ly) over
	## `ms` milliseconds when this node mounts. Mount it again (`show`, `switch`, a
	## keyed `each`) to play it again; reduced motion shows the children at once.
	animate : Dvui.Motion, U32, List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)
	animate = |m, ms, props, children| View.node("animate", flat(props).prepend(Static("transition", ms.to_str())).prepend(Static("motion", Style.motion_wire(m))), children)

	## A tree of rows over a flat list (an outline: each item has a depth). Rows under
	## a closed branch are not drawn, and a long tree is culled as a list in a scroll.
	## Without `expanded_of` the host keeps which branches are open (all start closed).
	## `Dvui.tree_view([Dvui.selected_of(|m| m.sel), Dvui.on_pick(|k, m| { ..m, sel: k })], files_lens, { key: |f| f.path, depth: |f| f.depth, branch: |f| f.dir }, row_view)`
	tree_view : List(Prop(s, Dvui.TreeView)), Lens(s, List(a)), Dvui.TreeOf(a), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	tree_view = |props, lens, t, item| {
		tree_row = View.node(
			"tree_row",
			[
				Hole(11, "key", View.str_fn(t.key)),
				Hole(11, "depth", View.str_fn(|a| (t.depth)(a).to_str())),
				Hole(11, "branch", View.str_fn(|a| if ((t.branch)(a)) "true" else "false")),
			],
			[item],
		)
		View.node("tree_view", flat(props), [Lift.each_eq(lens, t.key, tree_row)])
	}

	## The open branches of a `tree_view` (their keys): the model owns them.
	expanded_of : (s -> List(Str)) -> Prop(s, w) where [w.accepts_tree : w -> {}]
	expanded_of = |f| Prop.one(Hole(11, "expanded", View.str_fn(|m| Str.join_with(f(m), "\n"))))

	## The user opened (True) or closed (False) the branch with this key.
	on_expand : (Str, Bool, s -> s) -> Prop(s, w) where [w.accepts_tree : w -> {}]
	on_expand = |k|
		Prop.one(
			On(
				"expand",
				0,
				Pure(
					|s, _, _, ev|
						match ev.split_on("\t") {
							[key, o] => k(key, o == "true", s)
							_ => s
						},
				),
			),
		)

	## Logical pixels per depth level of a `tree_view` (default 16).
	indent : U32 -> Prop(s, w) where [w.accepts_tree : w -> {}]
	indent = |px| Prop.static("indent", px.to_str())

	## A color picker: a saturation and value square, a hue slider, red, green and
	## blue sliders and a hex entry (DVUI's picker).
	color_picker : List(Prop(s, Dvui.ColorPicker)) -> View(s)
	color_picker = |props| View.node("color_picker", flat(props), [])

	## The picked color (a token resolves against the window's theme).
	color_of : (s -> Color) -> Prop(s, w) where [w.accepts_color : w -> {}]
	color_of = |f| Prop.one(Hole(12, "value", View.str_fn(|m| f(m).to_wire())))

	## The user picked a color (always `Rgba`).
	on_color : (Color, s -> s) -> Prop(s, w) where [w.accepts_color : w -> {}]
	on_color = |k| Prop.one(On("change", 0, Pure(|s, _, _, ev| k(color_event(ev), s))))

	## An alpha slider, and alpha in the hex entry.
	with_alpha : {} -> Prop(s, w) where [w.accepts_color : w -> {}]
	with_alpha = |{}| Prop.static("alpha", "")

	## A slider with two knobs for a range of values between `lo` and `hi`.
	range_slider : F64, F64, List(Prop(s, Dvui.RangeSlider)) -> View(s)
	range_slider = |lo, hi, props| View.node("range", flat(props).prepend(Static("max", hi.to_str())).prepend(Static("min", lo.to_str())), [])

	## The range's two values (live state, as a slider's value).
	range_of : (s -> (F64, F64)) -> Prop(s, w) where [w.accepts_range : w -> {}]
	range_of = |f|
		Prop.one(
			Hole(
				12,
				"value",
				View.str_fn(
					|m| {
						(a, b) = f(m)
						"${a.to_str()} ${b.to_str()}"
					},
				),
			),
		)

	## The user moved a knob: the new low and high values (at most once per frame).
	on_range : (F64, F64, s -> s) -> Prop(s, w) where [w.accepts_range : w -> {}]
	on_range = |k|
		Prop.one(
			On(
				"change",
				0,
				Pure(
					|s, _, _, ev|
						match ev.split_on("\t") {
							[a, b] => k(F64.from_str(a) ?? 0, F64.from_str(b) ?? 0, s)
							_ => s
						},
				),
			),
		)

	## Round the range's values to a multiple of `step` (from `lo`).
	range_step : F64 -> Prop(s, w) where [w.accepts_range : w -> {}]
	range_step = |n| Prop.static("step", n.to_str())

	## An on/off switch; the same props as `checkbox` (`checked_of`, `on_toggle`).
	## The children are its label (text only). Its knob slides (`transition` sets how fast).
	toggle_switch : List(Prop(s, Dvui.Checkbox)), List(View(s)) -> View(s)
	toggle_switch = |props, children| View.node("toggle", flat(props), children)

	## The x alignment of each column of a `table` (the header and the cells).
	col_align : List(Dvui.ColumnAlign) -> Prop(s, w) where [w.accepts_columns : w -> {}]
	col_align = |l|
		Prop.static(
			"col_align",
			Str.join_with(
				l.map(
					|a|
						match a {
							Start => "start"
							Center => "center"
							End => "end"
						},
				),
				" ",
			),
		)

	## The user can drag the borders between the header cells: the host keeps the widths.
	resizable : {} -> Prop(s, w) where [w.accepts_columns : w -> {}]
	resizable = |{}| Prop.static("resizable", "")

	## The column widths in the model (logical px; 0 or a missing entry: as the
	## column's size says): a drag of a header border writes the dragged column's width.
	column_widths : Lens(s, List(U32)) -> Prop(s, w) where [w.accepts_columns : w -> {}]
	column_widths = |lens|
		Prop.many([
			Hole(11, "col_widths", View.str_fn(|m| Str.join_with(lens.read(m).map(|x| x.to_str()), " "))),
			On(
				"colresize",
				0,
				Pure(
					|s, _, _, ev|
						match ev.split_on("\t") {
							[i, px] => lens.modify(s, |l| set_width(l, U64.from_str(i) ?? 0, U32.from_str(px) ?? 0))
							_ => s
						},
				),
			),
		])
}

# Widgets 3: `light|dark\t0|1\tscale` (the host's `appearance` event).
# A `media` subscription (docs/COLOR_SCHEME_DESIGN.md 4): the wire of `<boink:media>`.
media : Str, (Str, s -> s) -> View(s)
media = |arg, k| Sub("media", arg, On("media", 0, Pure(|s, _, _, ev| k(ev, s))))

appearance_event : Str -> Dvui.Appearance
appearance_event = |ev|
	match ev.split_on("\t") {
		[sch, rm, sc] => { scheme: if (sch == "dark") Dark else Light, reduced_motion: rm == "1", scale: F64.from_str(sc) ?? 1 }
		_ => { scheme: Light, reduced_motion: Bool.False, scale: 1 }
	}

# Widgets 3: a hex digit's value.
nibble : U8 -> U8
nibble = |c|
	if c >= '0' and c <= '9' {
		c - '0'
	} else if c >= 'a' and c <= 'f' {
		c - 'a' + 10
	} else if c >= 'A' and c <= 'F' {
		c - 'A' + 10
	} else {
		0
	}

# Widgets 3: `#rrggbbaa` (the host's `change` of a color picker).
color_event : Str -> Color
color_event = |ev|
	match ev.to_utf8() {
		['#', r1, r2, g1, g2, b1, b2, a1, a2] => Rgba(nibble(r1) * 16 + nibble(r2), nibble(g1) * 16 + nibble(g2), nibble(b1) * 16 + nibble(b2), nibble(a1) * 16 + nibble(a2))
		_ => Default
	}

# Widgets 3: list `l` with item `i` set to `px` (zeros added up to it).
set_width : List(U32), U64, U32 -> List(U32)
set_width = |l, i, px| {
	var $out = l
	while $out.len() <= i {
		$out = $out.append(0)
	}
	$out.set(i, px) ?? $out
}

# A color on the shapes wire: `-` for Default (spaces split the fields).
cw : Color -> Str
cw = |c| {
	w = c.to_wire()
	if (w == "") "-" else w
}

points_wire : List((F64, F64)) -> Str
points_wire = |ps| Str.join_with(ps.map(|(x, y)| "${x.to_str()} ${y.to_str()}"), " ")

# One shape per line: a letter, numbers and colors split by spaces (text last).
shape_wire : Dvui.Shape -> Str
shape_wire = |sh|
	match sh {
		Rect(r) => "R ${r.x.to_str()} ${r.y.to_str()} ${r.w.to_str()} ${r.h.to_str()} ${cw(r.fill)}"
		Frame(r) => "F ${r.x.to_str()} ${r.y.to_str()} ${r.w.to_str()} ${r.h.to_str()} ${r.width.to_str()} ${cw(r.color)}"
		Line(l) => "L ${l.x1.to_str()} ${l.y1.to_str()} ${l.x2.to_str()} ${l.y2.to_str()} ${l.width.to_str()} ${cw(l.color)}"
		Circle(c) => "C ${c.x.to_str()} ${c.y.to_str()} ${c.r.to_str()} ${cw(c.fill)}"
		Polyline(p) => "P ${p.width.to_str()} ${cw(p.color)} ${points_wire(p.points)}"
		Polygon(p) => "G ${cw(p.fill)} ${points_wire(p.points)}"
		Label(t) => "T ${t.x.to_str()} ${t.y.to_str()} ${cw(t.color)} ${t.text.replace_each("\n", " ")}"
	}

series_wire : Dvui.Series -> Str
series_wire = |s| "${cw(s.color)}\t${s.label.replace_each("\t", " ").replace_each("\n", " ")}\t${points_wire(s.points)}"

# The event of a pointer handler (`Dvui.on_pointer`).
pointer_name : [Down, Up, Move, Cancel, Click, AuxClick, ContextMenu] -> Str
pointer_name = |which|
	match which {
		Down => "pointerdown"
		Up => "pointerup"
		Move => "pointermove"
		Cancel => "pointercancel"
		Click => "click"
		AuxClick => "auxclick"
		ContextMenu => "contextmenu"
	}

# The core attributes of a widget's props (the types are erased here, once).
flat : List(Prop(s, w)) -> List(Attr(s))
flat = |props| props.join_map(|p| p.attrs())

# State props: each name gets a prefix ("hover:bg"). The host keeps the state.
state_props : Str, Prop(s, v) -> Prop(s, w)
state_props = |state, p|
	Prop.many(
		p.attrs().map(
			|a|
				match a {
					Static(n, v) => Static("${state}:${n}", v)
					Hole(k, n, f) => Hole(k, "${state}:${n}", f)
					other => other
				},
		),
	)

# The content of the tab with key `k` (`tabs`), or nothing.
tab_content : List({ key : Str, title : Str, content : View(s) }), Str -> View(s)
tab_content = |list, k|
	match list.find_first(|t| t.key == k) {
		Ok(t) => t.content
		Err(_) => View.text("")
	}

# "ctrl+shift+s": the modifiers in a fixed order, then the DVUI key name.
shortcut_wire : List(Dvui.Mod), Dvui.Key -> Str
shortcut_wire = |mods, key| {
	m = |md, name| if (mods.contains(md)) "${name}+" else ""
	"${m(Ctrl, "ctrl")}${m(Shift, "shift")}${m(Alt, "alt")}${m(Cmd, "cmd")}${key_name(key)}"
}

key_name : Dvui.Key -> Str
key_name = |k|
	match k {
		A => "a"
		B => "b"
		C => "c"
		D => "d"
		E => "e"
		F => "f"
		G => "g"
		H => "h"
		I => "i"
		J => "j"
		K => "k"
		L => "l"
		M => "m"
		N => "n"
		O => "o"
		P => "p"
		Q => "q"
		R => "r"
		S => "s"
		T => "t"
		U => "u"
		V => "v"
		W => "w"
		X => "x"
		Y => "y"
		Z => "z"
		Digit0 => "zero"
		Digit1 => "one"
		Digit2 => "two"
		Digit3 => "three"
		Digit4 => "four"
		Digit5 => "five"
		Digit6 => "six"
		Digit7 => "seven"
		Digit8 => "eight"
		Digit9 => "nine"
		F1 => "f1"
		F2 => "f2"
		F3 => "f3"
		F4 => "f4"
		F5 => "f5"
		F6 => "f6"
		F7 => "f7"
		F8 => "f8"
		F9 => "f9"
		F10 => "f10"
		F11 => "f11"
		F12 => "f12"
		Enter => "enter"
		Escape => "escape"
		Space => "space"
		Backspace => "backspace"
		Delete => "delete"
		Insert => "insert"
		Home => "home"
		End => "end"
		PageUp => "page_up"
		PageDown => "page_down"
		Up => "up"
		Down => "down"
		Left => "left"
		Right => "right"
		Minus => "minus"
		Equal => "equal"
		Comma => "comma"
		Period => "period"
		Slash => "slash"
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

# Event data of a reorder: "<from>\t<to>" (one row; `to` in the list before the move).
reorder_event : Str -> Input.Reorder
reorder_event = |ev|
	match ev.split_on("\t") {
		[f, t] =>
			match (U64.from_str(f), U64.from_str(t)) {
				(Ok(from), Ok(to)) => { from: [from], to }
				_ => { from: [], to: 0 }
			}
		_ => { from: [], to: 0 }
	}

# Event data of a sort: "<column>\t<asc or desc>".
sort_event : Str -> Dvui.SortEvent
sort_event = |ev|
	match ev.split_on("\t") {
		[i, d] => { column: U64.from_str(i) ?? 0, direction: if (d == "desc") Desc else Asc }
		_ => { column: 0, direction: Asc }
	}

# Event data of a key: key, code and flags, split by tabs (as `Html`).
key_event : Str -> Dvui.KeyEvent
key_event = |ev| {
	parts = ev.split_on("\t")
	f = U64.from_str(parts.get(2) ?? "") ?? 0
	bit = |n| (f // n) % 2 == 1
	{ key: parts.get(0) ?? "", code: parts.get(1) ?? "", ctrl: bit(1), shift: bit(2), alt: bit(4), meta: bit(8), repeat: bit(16) }
}

expect Color.to_wire(Rgb(255, 0, 16)) == "#ff0010ff"

expect View.render(Dvui.column([Dvui.pad(8), Dvui.hover(Dvui.bg(Token(Primary)))], [Dvui.text("hi")]), {}) == "<column pad=\"8\" hover:bg=\"@primary\">hi</column>"

expect View.render(Dvui.row([Dvui.equal({}), Dvui.justify(Evenly), Dvui.pad_xy(8, 4)], [Dvui.icon(Check, [])]), {}) == "<row equal=\"\" justify=\"evenly\" pad=\"8 4 8 4\"><icon name=\"check\"></icon></row>"

expect View.render(Dvui.stack([], [Dvui.label([Dvui.anchor(BottomRight), Dvui.tooltip("t")], [Dvui.text("x")])]), {}) == "<stack><label anchor=\"1 1\" tooltip=\"t\">x</label></stack>"

expect Color.to_wire(Rgba(1, 2, 3, 4)) == "#01020304" and Color.to_wire(Token(Custom("muted"))) == "@x_muted" and Color.to_wire(Default) == ""

expect View.render(Dvui.column([Dvui.width(Px(120)), Dvui.height(Fill), Dvui.width_of(|m| m)], []), Fit) == "<column width=\"120\" height=\"fill\" width=\"fit\"></column>"

expect View.render(Dvui.window([Dvui.title_of(|m| m), Dvui.size(320, 200)], []), "T") == "<window title=\"T\" size=\"320 200\"></window>"
expect View.render(Dvui.window([Dvui.layout(Css)], []), {}) == "<window layout=\"css\"></window>"

expect View.render(Dvui.window([Dvui.theme({ background: 0xffffff, text: 0x000000, primary: Token(Custom("x")) })], []), {}).contains("theme=\"surface=#ffffffff;surface_subtle=")

expect View.render(Dvui.grid(3, [Dvui.gap(4)], [Dvui.spacer({}), Dvui.separator({})]), {}) == "<grid cols=\"3\" gap=\"4\"><spacer></spacer><separator></separator></grid>"

expect View.render(Dvui.scroll(Both, [Dvui.pad_each(1, 2, 3, 4)], []), {}) == "<scroll axis=\"xy\" pad=\"1 2 3 4\"></scroll>"

expect View.render(Dvui.slider(18, 99, [Dvui.step(1), Dvui.number_of(|m| m)]), 42) == "<slider min=\"18\" max=\"99\" step=\"1\" value=\"42\"></slider>"

expect View.render(Dvui.select([Dvui.selected_of(|m| m)], [Dvui.option("pt", "Portugal")]), "pt") == "<select selected=\"pt\"><option key=\"pt\">Portugal</option></select>"

# Flags (kind 13) print as bare attributes when true and are left out when false.
expect View.render(Dvui.checkbox([Dvui.checked_of(|m| m), Dvui.disabled_of(|m| !m)], [Dvui.text("ok")]), Bool.True) == "<checkbox checked>ok</checkbox>"

expect View.render(Dvui.label([Dvui.font_size(12), Dvui.weight(Regular), Dvui.italic({}), Dvui.wrap(Ellipsis), Dvui.selectable({})], [Dvui.text("a<b")]), {}) == "<label font_size=\"12\" weight=\"400\" italic=\"\" wrap=\"ellipsis\" selectable=\"\">a&lt;b</label>"

expect View.render(Dvui.button([Dvui.pressed(Dvui.bg_of(|_| Rgb(1, 1, 1))), Dvui.focused(Dvui.border(2, Token(Focus))), Dvui.shadow(-1, 2, 3, Token(Custom("s")))], []), {}) == "<button pressed:bg=\"#010101ff\" focused:border=\"2 @focus\" shadow=\"-1 2 3 @x_s\"></button>"

expect View.render(Dvui.text_input([Dvui.password({}), Dvui.placeholder("p"), Dvui.value_of(|m| m), Dvui.no_tab({}), Dvui.autofocus({})]), "v") == "<text_input password=\"\" placeholder=\"p\" value=\"v\" tab_index=\"0\" autofocus=\"\"></text_input>"

expect View.render(Dvui.image(Asset.from_bytes("a", [1]), [Dvui.opacity(50)]), {}) == "<image src=\"a\" opacity=\"50\"></image>"

# Subscriptions and task nodes print nothing.
expect View.render(Dvui.column([], [Dvui.every(1000, |_, m| m), Dvui.shortcut([Ctrl], S, |m| m), Dvui.task("t", |_| Ok({}))]), {}) == "<column></column>"

expect key_event("a\tKeyA\t5") == { key: "a", code: "KeyA", ctrl: Bool.True, shift: Bool.False, alt: Bool.True, meta: Bool.False, repeat: Bool.False }

# Chains, groups, hex colors and style values give the same attributes as the list form.
expect View.render(Dvui.column([Dvui.pad(8).gap(4).bg(0x2864dc), Prop.all([Dvui.radius(2), Dvui.id("c")])], []), {}) == "<column pad=\"8\" gap=\"4\" bg=\"#2864dcff\" radius=\"2\" id=\"c\"></column>"

expect View.render(Dvui.column([Dvui.style(Style.new.pad(16).gap(8).bg(Token(Surface)))], []), {}) == View.render(Dvui.column([Dvui.pad(16), Dvui.gap(8), Dvui.bg(Token(Surface))], []), {})

expect View.render(Dvui.button([Dvui.styled(|st| Style.new.radius(6).bg(if (st.disabled) Token(Control) else if (st.hovered) Token(PrimaryWeak) else Token(Primary)))], []), {}) == "<button bg=\"@primary\" radius=\"6\" hover:bg=\"@primary_weak\" disabled:bg=\"@control\"></button>"

expect View.render(Dvui.button([Dvui.disabled(Dvui.fg(Token(TextMuted)))], [Dvui.lines(|m| m)]), ["a", "b"]) == "<button disabled:fg=\"@text_muted\"><label wrap=\"words\">a\nb</label></button>"

# Hints set the mode bits of the handlers only.
expect {
	modes = (Dvui.on_input(|_, m| m).plus(Dvui.id("x")).keeps_items()).attrs().map(
		|a|
			match a {
				On(_, mode, _) => mode
				_ => 99
			},
	)
	modes == [4, 99]
}
# C4b: `.writes` puts its labels after the event of each handler only; `scope` is a label scope.
expect {
	events = (Dvui.on_click(|m| m).plus(Dvui.id("x")).writes("draft /todos")).attrs().map(
		|a|
			match a {
				On(e, _, _) => e
				_ => "-"
			},
	)
	events == ["click draft /todos", "-"]
}
expect View.render(Dvui.scope("draft", Dvui.label([], [Dvui.text_of(|m| m)])), "a") == "<label>a</label>"
expect View.render(Dvui.window([Dvui.theme_auto(Theme.light, Theme.dark)], []), {}).contains("theme_dark=\"surface=#18181cff;")
expect View.render(Dvui.label([Dvui.text_align(Center), Dvui.font_family(Mono), Dvui.cursor(Pointer)], []), {}) == "<label text_align=\"center\" font=\"@mono\" cursor=\"pointer\"></label>"
expect View.render(Dvui.window([Dvui.font_face_variant("Hack", BoldItalic, Asset.from_bytes("h", []))], []), {}) == "<window font_face=\"Hack\th\tbold_italic\"></window>"

# Batch 2A: overlays, menus, tabs, panes, rich text, typed shortcuts.
expect shortcut_wire([Shift, Ctrl], Digit1) == "ctrl+shift+one" and shortcut_wire([], Escape) == "escape"

expect View.render(Dvui.show(|m| m, Dvui.dialog([Dvui.pad(12), Dvui.on_dismiss(|m| m)], [Dvui.text("sure?")])), Bool.True) == "<dialog pad=\"12\">sure?</dialog>"

expect View.render(Dvui.popover([Dvui.open_of(|m| m), Dvui.placement(Above)], Dvui.text("a"), [Dvui.text("b")]), Bool.False) == "<popover open=\"false\" placement=\"above\">a<overlay_body>b</overlay_body></popover>"

expect View.render(Dvui.menu_bar([Dvui.menu("File", [Dvui.menu_item([Dvui.accel("Ctrl+S")], [Dvui.text("Save")])])]), {}) == "<menu_bar><menu title=\"File\"><menu_item accel=\"Ctrl+S\">Save</menu_item></menu></menu_bar>"

expect View.render(Dvui.tabs([], |m| m, |k, _| k, [{ key: "a", title: "A", content: Dvui.text("one") }, { key: "b", title: "B", content: Dvui.text("two") }]), "b") == "<tabs selected=\"b\"><tab key=\"a\">A</tab><tab key=\"b\">B</tab>two</tabs>"

expect View.render(Dvui.split(Horizontal, [Dvui.ratio_of(|m| m)], Dvui.text("l"), Dvui.text("r")), 0.25) == "<split axis=\"x\" value=\"0.25\">lr</split>"

expect View.render(Dvui.label([], [Dvui.text("a "), Dvui.span([Dvui.weight(Bold)], [Dvui.text("b")])]), {}) == "<label>a <span weight=\"700\">b</span></label>"

expect View.render(Dvui.label([], [Dvui.link("c", |m| m)]), {}) == "<label><text_link>c</text_link></label>"

expect View.render(Dvui.column([], [Dvui.radio_group([Dvui.selected_of(|m| m)], [Dvui.option("x", "X")]), Dvui.progress_of(|_| 0.5, []), Dvui.expander("More", [], [])]), "x") == "<column><radio_group selected=\"x\"><option key=\"x\">X</option></radio_group><progress fraction=\"0.5\"></progress><expander title=\"More\"></expander></column>"

# Batch 3B: model-dependent styles, grid columns, tables, canvas, plots, drops, a11y.
expect View.render(Dvui.column([Dvui.style_of(|m| Style.new.pad(m))], []), 4) == "<column style=\"pad\t4\"></column>"
expect View.render(Dvui.button([Dvui.style_if(|m| m, Style.new.bg(Token(Primary)), Style.new)], []), Bool.True) == "<button style=\"bg\t@primary\"></button>"
expect View.render(Dvui.button([Dvui.styled_of(|m, st| Style.new.radius(m).bg(if (st.hovered) Token(PrimaryHover) else Token(Primary)))], []), 3) == "<button style=\"bg\t@primary\nradius\t3\nhover:bg\t@primary_hover\"></button>"
expect View.render(Dvui.grid_cols([Px(80), Fill, Fit, Pct(20)], [], []), {}) == "<grid cols=\"4\" col_sizes=\"80 fill fit 20%\"></grid>"
expect Dvui.reorder_data("0\t3") == { from: [0], to: 3 }

# Text that is not two places moves nothing.
expect ["", "3", "a\t1", "1\tb", "-1\t2", "1\t2\t3"].map(Dvui.reorder_data) == List.repeat({ from: [], to: 0 }, 6)
expect View.render(Dvui.canvas([], |m| [Rect({ x: 1, y: 2, w: 3, h: 4, fill: Token(Primary) }), Polyline({ points: m, width: 2, color: Default })]), [(0, 0), (5, 5)]) == "<canvas shapes=\"R 1 2 3 4 @primary\nP 2 - 0 0 5 5\"></canvas>"
expect View.render(Dvui.canvas([Dvui.gpu("fractal")], |_| []), {}) == "<canvas gpu=\"fractal\" shapes=\"\"></canvas>"
# EV8: the pointer handlers' events and mode bits (128 `|capture`, 256 samples, 512 `|lock`).
expect {
	evs = [Dvui.on_pointer(Down, |_, m| m), Dvui.on_pointer_down({ capture: Bool.True, lock: Bool.True, samples: Bool.False }, |_, m| m), Dvui.on_pointer_samples(|_, m| m), Dvui.on_pointer(AuxClick, |_, m| m), Dvui.on_wheel(|_, m| m)].join_map(|p| p.attrs()).map(
		|a| match a {
			On(e, mode, _) => "${e} ${mode.to_str()}"
			_ => "?"
		},
	)
	evs == ["pointerdown 0", "pointerdown 640", "pointermove 256", "auxclick 0", "wheel 0"]
}
expect View.render(Dvui.field("Email", Dvui.text_input([Dvui.a11y("mail")])), {}) == "<field caption=\"Email\" gap=\"2\"><label fg=\"@text_muted\">Email</label><text_input a11y=\"mail\"></text_input></field>"
expect View.render(Dvui.image(Asset.from_bytes("a", []), [Dvui.fit(Cover)]), {}) == "<image src=\"a\" fit=\"cover\"></image>"
expect View.render(Dvui.plot([], |_| [{ label: "a", points: [(0, 1)], color: 0x102030 }]), {}) == "<plot series=\"#102030ff\ta\t0 1\"></plot>"

# Widgets 3: window subscriptions, transitions, tree view, pickers, range, toggle, tables.
expect View.render(Dvui.column([], [Dvui.on_window_focus(|_, m| m), Dvui.on_appearance(|_, m| m), Dvui.on_quit(|_, m| m)]), {}) == "<column></column>"
expect appearance_event("dark\t1\t1.5") == { scheme: Dark, reduced_motion: Bool.True, scale: 1.5 } and appearance_event("") == { scheme: Light, reduced_motion: Bool.False, scale: 1 }
expect View.render(Dvui.button([Dvui.transition(150)], []), {}) == "<button transition=\"150\"></button>"
expect View.render(Dvui.animate(Vertical, 200, [Dvui.id("a")], [Dvui.text("x")]), {}) == "<animate motion=\"vertical\" transition=\"200\" id=\"a\">x</animate>"
expect View.render(Dvui.label([Dvui.animate_items(Tween.flip({ duration: 200, easing: Linear }))], []), {}) == "<label data-boink-animate=\"tween duration=200 delay=0 easing=linear frames=0%25{mx:1;my:1}\"></label>"
expect color_event("#ff800040") == Rgba(255, 128, 0, 64) and color_event("red") == Default
expect set_width([], 2, 50) == [0, 0, 50] and set_width([10, 20], 0, 30) == [30, 20]
expect View.render(Dvui.color_picker([Dvui.color_of(|m| m), Dvui.with_alpha({})]), Token(Primary)) == "<color_picker value=\"@primary\" alpha=\"\"></color_picker>"
expect View.render(Dvui.range_slider(0, 10, [Dvui.range_of(|m| m), Dvui.range_step(1)]), (2, 7)) == "<range min=\"0\" max=\"10\" value=\"2 7\" step=\"1\"></range>"
expect View.render(Dvui.toggle_switch([Dvui.checked_of(|m| m)], [Dvui.text("on")]), Bool.True) == "<toggle checked>on</toggle>"
expect View.render(Dvui.table([Dvui.col_align([Start, End]), Dvui.resizable({})], Lens.new(|m| m, |m, f| f(m)), |r| r, [{ title: "A", width: Fill, cell: Dvui.text_of(|r| r) }]), ["x"]).starts_with("<table col_sizes=\"fill\" col_align=\"start end\" resizable=\"\">")

expect Dvui.sort_data("2\tdesc") == { column: 2, direction: Desc }
expect Dvui.sort_data("0\tasc") == { column: 0, direction: Asc }
expect {
	m : { l : List(Str), open : List(Str) }
	m = { l: ["a", "a/b"], open: ["a"] }
	lens = Lens.new(|s| s.l, |s, f| { ..s, l: f(s.l) })
	out = View.render(Dvui.tree_view([Dvui.expanded_of(|s| s.open), Dvui.indent(12)], lens, { key: |k| k, depth: |k| if (k.contains("/")) 1 else 0, branch: |k| !k.contains("/") }, Dvui.text_of(|k| k)), m)
	out == "<tree_view expanded=\"a\" indent=\"12\"><tree_row key=\"a\" depth=\"0\" branch=\"true\">a</tree_row><tree_row key=\"a/b\" depth=\"1\" branch=\"false\">a/b</tree_row></tree_view>"
}
expect View.render(Dvui.image_of(|m| if (m) Asset.from_bytes("on", []) else Asset.from_bytes("off", []), []), Bool.False) == "<image src=\"off\"></image>"
# CSS M1: inline CSS from a literal, stylesheets.
expect View.render(Dvui.column([Dvui.style("gap: 8px; padding: 4px")], []), {}) == "<column css=\"gap: 8px; padding: 4px\"></column>"
expect View.render(Dvui.label([Dvui.style_of(|m| if (m) "text-decoration: line-through" else "")], []), Bool.True) == "<label style=\"css\ttext-decoration: line-through\"></label>"
expect View.render(Dvui.window([Dvui.stylesheet("row { gap: 2px }")], []), {}) == "<window stylesheet=\"row { gap: 2px }\"></window>"
expect View.render(Dvui.window([Dvui.stylesheet_of(|m| m)], []), ".a { color: red }") == "<window stylesheet=\".a { color: red }\"></window>"
