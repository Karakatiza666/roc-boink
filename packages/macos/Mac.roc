# From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
import core.View
import core.Attr
import core.Lift
import core.Lens
import core.Lazy
import core.TestHost
import core.Input

## The macOS frontend: the vocabulary of the `ui-*` AppKit views of
## `platforms/macos/host/Views.swift`, from upstream `platform/Ui.roc`. A
## namespace, as `Html` and `Dvui` are: the look types, their `*_word`
## encoders, the shortcut keys, and `View.node` builders with typed props.
## `platforms/macos/UPSTREAM.md` lists what was taken and what was left out.
##
## **Names.** An element is the upstream element without its `ui-` prefix
## (`text-field` for `ui-text-field`); an attribute has the upstream name
## (`text-style`, `title-display`). So the Swift views read the same names.
##
## **Encoders.** Every look attribute is one string in a closed grammar
## (docs/architecture.adoc of upstream, "Looks"). Each look type has one
## encoder, `length_word : Length -> Str` and the others. The boink schema
## (`packages/macos/boink.zon`) names them, so a typed attribute of a
## template (`width={AtLeast(320)}`) is `Mac.length_word(AtLeast(320))` and
## `roc check` types the value at its `.boink` line.
##
## **Typed props.** A builder takes `List(Prop(s, M))`, where `M` is its
## marker type (`Mac.Button`, `Mac.VStack`, ...). A prop that only some
## elements take requires a capability of the marker
## (`where [w.accepts_field : w -> {}]`), so `Mac.button([Mac.placeholder("x")], [])`
## is a compile error that names `accepts_field` and `Mac.Button`. The frame
## props (`width`, `height`, `squeeze`) go on every element. The types are
## erased when the view is built: the wire output is plain attributes.
##
## **State.** A value that the user edits (`value` of a text field, text
## area, slider, dropdown and segmented control) is hole kind 12: the host
## writes it only when it differs from the control's own. Other holes are
## kind 11. `checked` and `enabled` are the words `true` and `false`.
##
## **Keys (C4 of docs/TEMPLATE_TARGETS.md).** A `shortcut` element lists its
## shortcuts in one attribute, `keys` (`Mac.keys_word`), and sends `key` with
## the word of the shortcut it heard. The host matches each key event against
## the listed shortcuts before AppKit sees it, and takes a match (AppKit does
## not get it). A shortcut with no Command or Control key does not match while
## a text field or text area edits text, so the field keeps its keys.
Mac :: [].{

	## A side of an element's frame. `Auto` is its natural size; `Fill` takes
	## the room its stack offers on that side (`FillAtLeast(n)` too, but never
	## less than `n` points; `FillAtMost(n)` never more, and the stack's
	## alignment places what is left over); the others bound it, in points.
	Length : [Auto, Fill, FillAtLeast(U32), FillAtMost(U32), Fixed(U32), AtLeast(U32), AtMost(U32), Between({ min : U32, max : U32 })]

	## Which element gives way first when its row is too narrow: `Yield`
	## truncates or shrinks before its neighbours, `Resist` after them.
	Squeeze : [Standard, Yield, Resist]

	## Each edge of an inset, in points; name only those that are not zero.
	Edges := { top : U32 ?? 0, leading : U32 ?? 0, bottom : U32 ?? 0, trailing : U32 ?? 0 }

	## Space inside a container's edges: `All(12)`, `Axes({ horizontal: 12,
	## vertical: 4 })` or `Each({ top: 8 })`.
	Insets : [Zero, All(U32), Axes({ horizontal : U32, vertical : U32 }), Each(Edges)]

	## Where a vertical stack places its children across its width; `Fill`
	## stretches each to it.
	HorizontalAlign : [Leading, Center, Trailing, Fill]

	## Where a horizontal stack places its children across its height;
	## `Fill` stretches each to it.
	VerticalAlign : [Top, Center, Bottom, FirstBaseline, Fill]

	## How a stack shares out its length (NSStackView.Distribution).
	## `Gravity`, AppKit's default, packs children at the start.
	Distribution : [Gravity, Fill, FillEqually, FillProportionally, EqualSpacing, EqualCentering]

	## AppKit's text styles (NSFont.TextStyle), which follow the system font.
	TextStyle : [LargeTitle, Title1, Title2, Title3, Headline, Subheadline, Body, Callout, Footnote, Caption1, Caption2]

	## A text's point size: the text style's own, or a fixed size for a
	## display such as a large readout.
	FontSize : [Standard, Fixed(U32)]

	## A weight over the text style's; `Standard` keeps the style's own.
	Weight : [Standard, Light, Regular, Medium, Semibold, Bold, Heavy]

	## Figures: `MonospacedDigits` keeps a changing number from jiggling;
	## `Monospaced` sets every character in the fixed-pitch system face.
	Design : [Proportional, MonospacedDigits, Monospaced, Rounded, Serif]

	## The font of an element's text: the system's, or the face of a font file in the app's
	## `assets/fonts/` (TTF or OTF), by its PostScript name. A name that no font has shows the
	## system font.
	Face : [System, Packaged(Str)]

	## The axes a `scroll` area scrolls along: `Vertical` (a vertical stack), `Horizontal`
	## (a horizontal stack), or `Both` (the stack keeps its natural width and height).
	ScrollAxis : [Vertical, Horizontal, Both]

	## The columns of a `grid`: `Fixed(n)` columns, or as many columns of at least
	## `AtLeast(points)` as the width holds. All columns have the same width.
	Columns : [Fixed(U32), AtLeast(U32)]

	## What text does when it does not fit its width.
	TextOverflow : [Clip, TruncateHead, TruncateMiddle, TruncateTail, Wrap, WrapUpTo(U32)]

	## How lines of text sit in their frame. `Natural` follows the language.
	TextAlign : [Natural, Leading, Center, Trailing, Justified]

	## How VoiceOver says a change of a live text.
	Live : [Off, Polite, Assertive]

	## A colour. The named ones are AppKit's semantic colours, which follow
	## light and dark mode, increased contrast and the user's accent colour.
	## `Adaptive` is the escape hatch: a `0xRRGGBB` for light windows and one
	## for dark ones, so a chosen colour is never wrong in either. `Rgba` is the
	## same in both, 0 to 255 for each part, for a panel that shows what is under it.
	Color : [
		Label,
		SecondaryLabel,
		TertiaryLabel,
		QuaternaryLabel,
		Accent,
		Link,
		PlaceholderText,
		Separator,
		WindowBackground,
		ControlBackground,
		UnderPageBackground,
		TextBackground,
		SelectedContentBackground,
		Red,
		Orange,
		Yellow,
		Green,
		Mint,
		Teal,
		Cyan,
		Blue,
		Indigo,
		Purple,
		Pink,
		Brown,
		Gray,
		Clear,
		Adaptive({ light : U32, dark : U32 }),
		Rgba(U8, U8, U8, U8),
	]

	## A control's size (NSControl.ControlSize).
	ControlSize : [Mini, Small, Regular, Large]

	## How a button is drawn (NSButton.BezelStyle); `Borderless` draws only
	## its title or symbol.
	Bezel : [Push, FlexiblePush, Toolbar, AccessoryBar, Badge, Circular, SmallSquare, Borderless]

	## What a button means to its window: `Default` answers Return and is
	## drawn in the accent colour, `Cancel` answers Escape, `Destructive` is
	## drawn as destructive.
	ButtonRole : [Normal, Default, Cancel, Destructive]

	## An SF Symbol beside a control's title, by name (`"trash"`).
	Icon : [NoIcon, Symbol(Str)]

	## Whether a control shows its title. A `Hidden` title still names the
	## control to VoiceOver, so an icon-only button keeps one.
	TitleDisplay : [Visible, Hidden]

	## The line around a box: none, solid or dashed, in points. `Sides` draws
	## a straight line along each side that is named.
	Border : [NoBorder, Line({ color : Color, width : U32 }), Dashed({ color : Color, width : U32 }), Sides(BorderSides)]

	## The lines of `Sides`: one colour and width, on the sides that are on.
	BorderSides := { color : Color, width : U32, top : Bool ?? Bool.False, leading : Bool ?? Bool.False, bottom : Bool ?? Bool.False, trailing : Bool ?? Bool.False }

	## A soft shadow around a box, or none. It takes no room. `x` and `y` are
	## the offset in points (`y` goes down), `opacity` is from 0 to 1.
	Shadow : [NoShadow, Soft, Raised, Custom({ color : Color, radius : U32, x : I32, y : I32, opacity : F64 })]

	## A system material behind a box's child (NSVisualEffectView.Material).
	Material : [NoMaterial, Sidebar, Menu, Popover, HudWindow, HeaderView, ContentBackground, UnderWindowBackground]

	## A gradient over a box's `fill`. `angle` is in degrees, as in CSS: 0
	## goes up, 90 goes toward the trailing side.
	Gradient : [NoGradient, Linear({ from : Color, to : Color, angle : U32 })]

	## An SF Symbol's scale relative to its text style.
	SymbolScale : [Small, Medium, Large]

	## How an image fits a frame of another shape: `Fit` shows all of it,
	## `Fill` covers the frame and crops what overflows, `Stretch` distorts
	## it to the frame, and `Original` draws it at its own size, centred and
	## clipped.
	ImageScaling : [Fit, Fill, Stretch, Original]

	## How a text field is drawn (NSTextField.BezelStyle).
	FieldBezel : [Square, Rounded]

	## What a text field holds, so the system can offer to fill it
	## (NSTextContentType).
	Autofill : [Username, Password, NewPassword, OneTimeCode, Email, Name, Phone]

	## How a meter draws its level (NSLevelIndicator.Style).
	MeterKind : [Continuous, Discrete, Rating, Relevancy]

	## How a date picker shows: a field with a stepper, or the calendar of a month.
	DateLook : [Field, Calendar]

	## A window's content size in points (`<window size min-size max-size>`).
	Size : { width : U32, height : U32 }

	## Where a window opens. `System`: the first window is centred, later
	## ones cascade. `At`: its top-left, in points from the top-left of the
	## main screen (y goes down).
	WindowPosition : [System, Centered, At({ x : I32, y : I32 })]

	## A window's title bar. `Transparent` draws it on the window's
	## background; `OverContent` also lets the content run under it.
	TitleBar : [Standard, Transparent, OverContent]

	## The look of a `<dialog>` alert (NSAlert.Style).
	AlertStyle : [Informational, Warning, Critical]

	## A window's state: the one it opens in (`state`), and each change by
	## the user (`onstate`).
	WindowState : [Normal, Minimized, Zoomed, FullScreen]

	## Why the user asks to close a window (`onclose`): the close button,
	## Mod+W or File > Close Window (`Close`), or a quit (`Quit`).
	CloseReason : [Close, Quit]

	## The side of its element that a `<popover edge>` prefers. `Leading`
	## and `Trailing` follow the direction of the text.
	Edge : [Top, Bottom, Leading, Trailing]

	## The standard menu that a `<menu slot>` adds its items to.
	MenuSlot : [App, File, Edit, View, Window, Help]

	## How a `<toolbar>` joins the title bar of its window.
	ToolbarStyle : [Automatic, Unified, UnifiedCompact, Expanded]

	## What the items of a `<toolbar>` show.
	ToolbarDisplay : [Standard, IconOnly, IconAndLabel, LabelOnly]

	## A `<toolbar-space>`: a gap, or the edge of a sidebar or inspector.
	ToolbarSpace : [Fixed, Flexible, SidebarEdge, InspectorEdge]

	## The progress bar of a `<dock-tile>`. A `total` of 0 counts as 1, and `completed` above
	## `total` as `total`.
	DockProgress : [Idle, Indeterminate, Determinate({ completed : U64, total : U64 })]

	## A side pane of a window, for a `<toolbar-toggle>`.
	Pane : [Sidebar, Inspector]

	## How a `<split>` puts its two panes: beside each other or one above the other.
	SplitAxis : [SideBySide, Stacked]

	## The divider of a `<split>`.
	Divider : [Thin, Thick, PaneSplitter]

	## Whether a `<sidebar>` or an `<inspector>` shows when its window opens.
	PaneOpening : [Shown, Collapsed]

	## The sort arrow of a `<list>` table: none, or on a column (from 0, in template
	## order) in a direction. `onsort` gives the `Input.SortEvent` of a header click.
	SortState : [NoSort, Sorted(Input.SortEvent)]

	## How many rows of a `<list>` the user may select: none, one (`Single`, a list's
	## default) or several (`Multiple`: Shift and Command clicks, Command-A). The rows that
	## show as selected are the rows whose `selected` is true; `onselectionchange` gives
	## the user's change as `Input.Places`.
	Selection : [NoSelection, Single, Multiple]

	## A standard command of a `<menu-item standard>`: in a context menu or
	## a menu button the item does it; in the menu bar with an `onclick`,
	## the app answers the command when no focused text field takes it.
	StandardItem : [About, Settings, Quit, Hide, HideOthers, ShowAll, Close, Minimize, Zoom, FullScreen, BringAllToFront, Undo, Redo, Cut, Copy, Paste, Delete, SelectAll]

	## A modifier key of a shortcut.
	Modifier : [Control, Option, Shift, Command]

	## A key of a shortcut (a misspelled key is a compile error).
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
		Return,
		Escape,
		Space,
		Tab,
		Delete,
		ForwardDelete,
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

	## A keyboard shortcut: `Cmd(N)` is Command-N, `CmdShift(Z)` is
	## Command-Shift-Z, `Plain(Escape)` is the key alone, and `With(mods, key)`
	## is any other set of modifiers.
	Shortcut : [Plain(Mac.Key), Cmd(Mac.Key), CmdShift(Mac.Key), With(List(Mac.Modifier), Mac.Key)]

	## Where an overlay places its foreground across its height.
	OverlayVertical : [Top, Center, Bottom, Fill]

	## The place of one child in an overlay, at its natural size.
	Anchor : [TopLeading, Top, TopTrailing, Leading, Center, Trailing, BottomLeading, Bottom, BottomTrailing]

	# --- Drawing (step M19: the `surface` and `overlay` elements, upstream `Ui.roc` "Drawing") ---

	## A point of a surface's scene, in its `space`'s units.
	Point : { x : F64, y : F64 }

	## A rectangle of a scene: its top-left corner and its size.
	Area : { x : F64, y : F64, width : F64, height : F64 }

	## A number in a scene: a constant, the latest scalar of the native
	## source named `source` (`Source`), or the value at `index` (from 0) of
	## its latest series (`Element`), as `offset + scale * value`. A source
	## that is not registered, or has nothing yet, and an index past the end
	## of the series, count as 0, so the number is `offset`.
	Number : [
		Value(F64),
		Source({ source : Str, scale : F64, offset : F64 }),
		Element({ source : Str, index : U64, scale : F64, offset : F64 }),
	]

	## One step of a `Path`, from where the last one ended.
	Segment : [MoveTo(Mac.Point), LineTo(Mac.Point), QuadTo(Mac.Point, Mac.Point), CurveTo(Mac.Point, Mac.Point, Mac.Point), Close]

	## A shape. `Wave`, `Ring` and `Bars` draw the latest series of the
	## native source named `source`: each value `v` counts as
	## `(v - low) / (high - low)`, 0 at `low` and 1 at `high`. `Wave` is a
	## polyline across `area`; `Ring` a closed polyline around (`x`, `y`), the
	## first value at the top and the rest clockwise, each `radius + depth * t`
	## from the centre; `Bars` one column per value, `gap` apart; `Lissajous`
	## the series `across` against the series `down`. A source that is not
	## registered, or has nothing yet, draws nothing.
	Shape : [
		Rect(Mac.Area),
		Oval(Mac.Area),
		Polyline(List(Mac.Point)),
		Polygon(List(Mac.Point)),
		Path(List(Mac.Segment)),
		Wave({ source : Str, area : Mac.Area, low : F64, high : F64 }),
		Ring({ source : Str, x : F64, y : F64, radius : F64, depth : F64, low : F64, high : F64 }),
		Bars({ source : Str, area : Mac.Area, low : F64, high : F64, gap : F64 }),
		Lissajous({ across : Str, down : Str, area : Mac.Area, low : F64, high : F64 }),
	]

	## How a shape's outline is drawn: its colour and its line width, in the
	## scene's units, with round joins and caps. A width below 0 draws as 0.
	Pen : { color : Mac.Color, width : Mac.Number }

	## One step of a surface's scene, drawn in order, as a canvas draws.
	## `Translate`, `Rotate` (radians, clockwise), `Scale` and `Matrix` move
	## what is drawn after them, `Opacity` multiplies its opacity; `Save` keeps
	## the transform and opacity, and the matching `Restore` returns to them.
	Mark : [
		Fill(Mac.Shape, Mac.Color),
		Stroke(Mac.Shape, Mac.Pen),
		Save,
		Restore,
		Translate(Mac.Number, Mac.Number),
		Rotate(Mac.Number),
		Scale(Mac.Number, Mac.Number),
		Matrix({ a : F64, b : F64, c : F64, d : F64, tx : F64, ty : F64 }),
		Opacity(Mac.Number),
	]

	## A scene's units. `Points`: one unit is one point, from the surface's
	## top-left corner, y down. `Fit({ width, height })`: a `width` by `height`
	## scene scaled, without distortion, to fit the surface, and centred in it.
	Space : [Points, Fit({ width : F64, height : F64 })]

	## When a surface draws a new frame. `OnDemand`: when its scene, look or
	## size changes, or a source it reads changed. `Display`: at every refresh
	## of its display while it is in a window, reading its sources each time
	## without a turn of the engine.
	Pacing : [OnDemand, Display]

	## Each new frame first draws the previous one beneath it (`Trail`), or
	## not: `half_life_ms` to fade to half, `zoom` growth a second (1 for
	## none), `turn` radians a second about the centre, `shift` points a second.
	Trail : [NoTrail, Trail({ half_life_ms : F64, zoom : F64, turn : F64, shift : Mac.Point })]

	## Which shader stage an error is in.
	ShaderStage : [Warp, Composite]

	## A compile error at the line and column of the stage's own source,
	## counting from 1; 0 for an error outside it.
	ShaderError : { stage : Mac.ShaderStage, line : U32, column : U32, message : Str }

	## What a surface's shaders are doing, the payload of its `shader` event
	## (`Mac.shader_status`): none asked for, both stages compiled and drawing,
	## drawing with Core Graphics (the marks and the trail alone), or a stage
	## that does not compile.
	ShaderStatus : [NoShader, Running, Fallback, Failed(List(Mac.ShaderError))]

	# --- Typed props ---

	## A prop of an element of kind `w`: zero or more core attributes. `w` is a
	## phantom type that the builder fixes; a prop that only some elements take
	## requires a capability method of it. Erased when the view is built.
	Prop(s, w) := { items : List(Attr(s)), of : [Any, One(w)] }.{
		# `of` holds no value. It is here because a type parameter that its type does not use can
		# crash `--opt=speed` (roc-lang/roc#14731).

		wrap : List(Attr(s)) -> Mac.Prop(s, w)
		wrap = |items| Mac.Prop.({ items, of: Any })

		## The core attributes (what the builder puts in its node).
		attrs : Mac.Prop(s, w) -> List(Attr(s))
		attrs = |Mac.Prop.(p)| p.items

		one : Attr(s) -> Mac.Prop(s, w)
		one = |a| Mac.Prop.wrap([a])

		static : Str, Str -> Mac.Prop(s, w)
		static = |n, v| Mac.Prop.wrap([Static(n, v)])

		## Several props as one (a reusable group).
		all : List(Mac.Prop(s, w)) -> Mac.Prop(s, w)
		all = |ps| Mac.Prop.wrap(ps.join_map(|p| p.attrs()))
	}

	# --- Element kinds (phantom markers; their methods are never called) ---

	## The marker of `vstack`: a vertical stack.
	VStack := [].{
		accepts_spacing : VStack -> {}
		accepts_spacing = |_| {}
		accepts_padding : VStack -> {}
		accepts_padding = |_| {}
		accepts_distribution : VStack -> {}
		accepts_distribution = |_| {}
		accepts_align_x : VStack -> {}
		accepts_align_x = |_| {}
	}

	## The marker of `hstack`: a horizontal stack.
	HStack := [].{
		accepts_spacing : HStack -> {}
		accepts_spacing = |_| {}
		accepts_padding : HStack -> {}
		accepts_padding = |_| {}
		accepts_distribution : HStack -> {}
		accepts_distribution = |_| {}
		accepts_align_y : HStack -> {}
		accepts_align_y = |_| {}
	}

	## The marker of `form`: a vertical stack that sends `submit`.
	Form := [].{
		accepts_spacing : Form -> {}
		accepts_spacing = |_| {}
		accepts_padding : Form -> {}
		accepts_padding = |_| {}
		accepts_align_x : Form -> {}
		accepts_align_x = |_| {}
		accepts_submit : Form -> {}
		accepts_submit = |_| {}
	}

	## The marker of `row`: one table row of a `list`, laid out as a horizontal stack.
	Row := [].{
		accepts_spacing : Row -> {}
		accepts_spacing = |_| {}
		accepts_padding : Row -> {}
		accepts_padding = |_| {}
		accepts_align_y : Row -> {}
		accepts_align_y = |_| {}
		accepts_select : Row -> {}
		accepts_select = |_| {}
	}

	## The marker of `box`: a rounded fill and border around one child.
	Surface := [].{
		accepts_padding : Surface -> {}
		accepts_padding = |_| {}
		accepts_surface : Surface -> {}
		accepts_surface = |_| {}
	}

	## The marker of `scroll`.
	Scroll := [].{
		accepts_padding : Scroll -> {}
		accepts_padding = |_| {}
		accepts_spacing : Scroll -> {}
		accepts_spacing = |_| {}
		accepts_opening : Scroll -> {}
		accepts_opening = |_| {}
		accepts_axis : Scroll -> {}
		accepts_axis = |_| {}
	}

	## The marker of `list`: a view-based NSTableView.
	ListBox := [].{
		accepts_opening : ListBox -> {}
		accepts_opening = |_| {}
		accepts_name : ListBox -> {}
		accepts_name = |_| {}
	}

	## The marker of `text`.
	Text := [].{
		accepts_font : Text -> {}
		accepts_font = |_| {}
		accepts_ink : Text -> {}
		accepts_ink = |_| {}
		accepts_text_flow : Text -> {}
		accepts_text_flow = |_| {}
		accepts_design : Text -> {}
		accepts_design = |_| {}
	}

	## The marker of `button` and `submit_button`.
	Button := [].{
		accepts_design : Button -> {}
		accepts_design = |_| {}
		accepts_tint : Button -> {}
		accepts_tint = |_| {}
		accepts_control : Button -> {}
		accepts_control = |_| {}
		accepts_size : Button -> {}
		accepts_size = |_| {}
		accepts_title_display : Button -> {}
		accepts_title_display = |_| {}
		accepts_titled : Button -> {}
		accepts_titled = |_| {}
		accepts_press : Button -> {}
		accepts_press = |_| {}
		accepts_name : Button -> {}
		accepts_name = |_| {}
	}

	## The marker of `text-field`.
	TextField := [].{
		accepts_design : TextField -> {}
		accepts_design = |_| {}
		accepts_control : TextField -> {}
		accepts_control = |_| {}
		accepts_size : TextField -> {}
		accepts_size = |_| {}
		accepts_edit : TextField -> {}
		accepts_edit = |_| {}
		accepts_field : TextField -> {}
		accepts_field = |_| {}
		accepts_name : TextField -> {}
		accepts_name = |_| {}
	}

	## The marker of `text-area`.
	TextArea := [].{
		accepts_edit : TextArea -> {}
		accepts_edit = |_| {}
		accepts_design : TextArea -> {}
		accepts_design = |_| {}
		accepts_name : TextArea -> {}
		accepts_name = |_| {}
	}

	## The marker of `checkbox`.
	Checkbox := [].{
		accepts_tint : Checkbox -> {}
		accepts_tint = |_| {}
		accepts_control : Checkbox -> {}
		accepts_control = |_| {}
		accepts_size : Checkbox -> {}
		accepts_size = |_| {}
		accepts_title_display : Checkbox -> {}
		accepts_title_display = |_| {}
		accepts_check : Checkbox -> {}
		accepts_check = |_| {}
		accepts_name : Checkbox -> {}
		accepts_name = |_| {}
	}

	## The marker of `slider`.
	Slider := [].{
		accepts_tint : Slider -> {}
		accepts_tint = |_| {}
		accepts_control : Slider -> {}
		accepts_control = |_| {}
		accepts_size : Slider -> {}
		accepts_size = |_| {}
		accepts_slide : Slider -> {}
		accepts_slide = |_| {}
		accepts_name : Slider -> {}
		accepts_name = |_| {}
	}

	## The marker of `dropdown` and `segmented`.
	Choice := [].{
		accepts_tint : Choice -> {}
		accepts_tint = |_| {}
		accepts_control : Choice -> {}
		accepts_control = |_| {}
		accepts_size : Choice -> {}
		accepts_size = |_| {}
		accepts_choose : Choice -> {}
		accepts_choose = |_| {}
		accepts_name : Choice -> {}
		accepts_name = |_| {}
	}

	## The marker of `image`: an SF Symbol.
	Image := [].{
		accepts_ink : Image -> {}
		accepts_ink = |_| {}
		accepts_symbol : Image -> {}
		accepts_symbol = |_| {}
		accepts_name : Image -> {}
		accepts_name = |_| {}
	}

	## The marker of `asset-image`.
	AssetImage := [].{
		accepts_picture : AssetImage -> {}
		accepts_picture = |_| {}
		accepts_name : AssetImage -> {}
		accepts_name = |_| {}
	}

	## The marker of `progress` and `busy`.
	Progress := [].{
		accepts_size : Progress -> {}
		accepts_size = |_| {}
		accepts_meter : Progress -> {}
		accepts_meter = |_| {}
		accepts_name : Progress -> {}
		accepts_name = |_| {}
	}

	# --- Builders: containers ---

	## A vertical stack (NSStackView): `Mac.vstack([Mac.spacing(12), Mac.align_x(Fill)], kids)`.
	vstack : List(Mac.Prop(s, Mac.VStack)), List(View(s)) -> View(s)
	vstack = |props, children| View.node("vstack", flat(props), children)

	## A horizontal stack (NSStackView).
	hstack : List(Mac.Prop(s, Mac.HStack)), List(View(s)) -> View(s)
	hstack = |props, children| View.node("hstack", flat(props), children)

	## A vertical stack whose Return key, or `submit_button`, sends `submit`.
	form : List(Mac.Prop(s, Mac.Form)), List(View(s)) -> View(s)
	form = |props, children| View.node("form", flat(props), children)

	## A surface: a rounded fill and border around one child.
	box : List(Mac.Prop(s, Mac.Surface)), View(s) -> View(s)
	box = |props, child| View.node("box", flat(props), [child])

	## An NSScrollView around a stack along its `axis` (vertical by default).
	scroll : List(Mac.Prop(s, Mac.Scroll)), List(View(s)) -> View(s)
	scroll = |props, children| View.node("scroll", flat(props), children)

	## A view-based NSTableView. Each child is one table row (a `row`); in a
	## template, each item of an `{#each}` in a `list` is one element.
	list : List(Mac.Prop(s, Mac.ListBox)), List(View(s)) -> View(s)
	list = |props, rows| View.node("list", flat(props), rows)

	## One table row of a `list`, its children leading to trailing.
	row : List(Mac.Prop(s, Mac.Row)), List(View(s)) -> View(s)
	row = |props, children| View.node("row", flat(props), children)

	## A `list` of a long keyed list that mounts only the rows in sight (WN, the lazy
	## `{#each}`). The table has one row for each place of the list, a row that is not
	## mounted is an empty row as high as the rows drawn, and the host asks the engine
	## for the rows in sight, plus `overscan` rows past each edge, and for the row that
	## holds the focus (it stays mounted while it is scrolled out). The model keeps no
	## window: `on_range` of the options gets the rows in sight (`Lazy.Shown`). A host with
	## no layout (the Linux test host, `TestHost`) mounts places `[0, initial)`. Item
	## writes, `drop` and edit reports are as for `each`. The item's root should be a `row`.
	each_lazy : List(Mac.Prop(s, Mac.ListBox)), Lens(s, List(a)), (a -> Str), Lazy(s), View(a) -> View(s)
	each_lazy = |props, lens, key, opts, item| View.node("list", flat(props), [Lift.each_lazy(lens, key, opts, item)])

	## `each_lazy` over the items of the list that `keep` keeps (`{#each xs.keep_if(f) ... lazy}`).
	each_lazy_kept : List(Mac.Prop(s, Mac.ListBox)), Lens(s, List(a)), (a -> Bool), (a -> Str), Lazy(s), View(a) -> View(s)
	each_lazy_kept = |props, lens, keep, key, opts, item| View.node("list", flat(props), [Lift.each_lazy_kept(lens, keep, key, opts, item)])

	## Its child's own view, which hears the pointer enter (`Bool.True`) and leave.
	hover : (Bool, s -> s), View(s) -> View(s)
	hover = |k, child| View.node("hover", [On("hover", 0, Pure(|s, _, _, ev| k(ev == "enter", s)))], [child])

	## An NSBox separator.
	divider : {} -> View(s)
	divider = |{}| View.node("divider", [], [])

	## Empty space that grows; spacers in one stack share it equally.
	spacer : {} -> View(s)
	spacer = |{}| View.node("spacer", [], [])

	# --- Builders: content and controls ---

	## A label: `Mac.text([Mac.text_style(Title1)], [View.text("To-do")])`.
	text : List(Mac.Prop(s, Mac.Text)), List(View(s)) -> View(s)
	text = |props, children| View.node("text", flat(props), children)

	## A button titled by its children: `Mac.button([Mac.on_click(add)], [View.text("Add")])`.
	button : List(Mac.Prop(s, Mac.Button)), List(View(s)) -> View(s)
	button = |props, children| View.node("button", flat(props), children)

	## The window's default button: it submits its `form`.
	submit_button : List(Mac.Prop(s, Mac.Button)), List(View(s)) -> View(s)
	submit_button = |props, children| View.node("button", [Static("role", "default"), Static("submit", "")].concat(flat(props)), children)

	## An editable NSTextField.
	text_field : List(Mac.Prop(s, Mac.TextField)) -> View(s)
	text_field = |props| View.node("text-field", flat(props), [])

	## An NSTextView in an NSScrollView.
	text_area : List(Mac.Prop(s, Mac.TextArea)) -> View(s)
	text_area = |props| View.node("text-area", flat(props), [])

	## A checkbox titled `title`.
	checkbox : Str, List(Mac.Prop(s, Mac.Checkbox)) -> View(s)
	checkbox = |title, props| View.node("checkbox", [Static("title", title)].concat(flat(props)), [])

	## An NSSlider from `min` to `max`.
	slider : I64, I64, List(Mac.Prop(s, Mac.Slider)) -> View(s)
	slider = |min, max, props| View.node("slider", [Static("min", min.to_str()), Static("max", max.to_str())].concat(flat(props)), [])

	## An NSPopUpButton of `choices`; `value_of` gives the selected title.
	dropdown : List(Str), List(Mac.Prop(s, Mac.Choice)) -> View(s)
	dropdown = |choices, props| View.node("dropdown", [Static("choices", Mac.choices_word(choices))].concat(flat(props)), [])

	## An NSSegmentedControl of `choices`; `value_of` gives the selected title.
	segmented : List(Str), List(Mac.Prop(s, Mac.Choice)) -> View(s)
	segmented = |choices, props| View.node("segmented", [Static("choices", Mac.choices_word(choices))].concat(flat(props)), [])

	## An NSImageView of the SF Symbol `name` (`"star.fill"`).
	image : Str, List(Mac.Prop(s, Mac.Image)) -> View(s)
	image = |name, props| View.node("image", [Static("symbol", name)].concat(flat(props)), [])

	## An image from the app's `assets/` (`"logo.png"`), drawn to its frame.
	asset_image : Str, List(Mac.Prop(s, Mac.AssetImage)) -> View(s)
	asset_image = |path, props| View.node("asset-image", [Static("asset", path)].concat(flat(props)), [])

	## A determinate bar up to `max`; `progress_of` gives the value.
	progress : I64, List(Mac.Prop(s, Mac.Progress)) -> View(s)
	progress = |max, props| View.node("progress", [Static("max", max.to_str())].concat(flat(props)), [])

	## An indeterminate bar that animates while `active` is true.
	busy : (s -> Bool), List(Mac.Prop(s, Mac.Progress)) -> View(s)
	busy = |active, props| View.node("progress", [Static("indeterminate", ""), Hole(11, "value", View.str_fn(|s| if (active(s)) "1" else "0"))].concat(flat(props)), [])

	## Window-level keyboard shortcuts (C4): `k` gets the word of the shortcut
	## that was heard (`Mac.shortcut_word(Cmd(N))`, `"cmd+n"`). No view.
	shortcut : List(Mac.Shortcut), (Str, s -> s) -> View(s)
	shortcut = |keys, k| View.node("shortcut", [Static("keys", Mac.keys_word(keys)), On("key", 0, Pure(|s, _, _, ev| k(ev, s)))], [])

	# --- Props: the frame (every element) ---

	width : Mac.Length -> Mac.Prop(s, w)
	width = |l| Mac.Prop.static("width", Mac.length_word(l))

	height : Mac.Length -> Mac.Prop(s, w)
	height = |l| Mac.Prop.static("height", Mac.length_word(l))

	## Which element gives way first when its row is too narrow.
	squeeze : Mac.Squeeze -> Mac.Prop(s, w)
	squeeze = |q| Mac.Prop.static("squeeze", Mac.squeeze_word(q))

	## The hover tip of the element (`toolTip`); `""` is none.
	tooltip : Str -> Mac.Prop(s, w)
	tooltip = |t| Mac.Prop.static("tooltip", t)

	# --- Props: stacks and surfaces ---

	spacing : U32 -> Mac.Prop(s, w) where [w.accepts_spacing : w -> {}]
	spacing = |n| Mac.Prop.static("spacing", n.to_str())

	padding : Mac.Insets -> Mac.Prop(s, w) where [w.accepts_padding : w -> {}]
	padding = |i| Mac.Prop.static("padding", Mac.insets_word(i))

	distribution : Mac.Distribution -> Mac.Prop(s, w) where [w.accepts_distribution : w -> {}]
	distribution = |d| Mac.Prop.static("distribution", Mac.distribution_word(d))

	## Where a vertical stack or form places its children across its width.
	align_x : Mac.HorizontalAlign -> Mac.Prop(s, w) where [w.accepts_align_x : w -> {}]
	align_x = |a| Mac.Prop.static("align", Mac.horizontal_align_word(a))

	## Where a horizontal stack or row places its children across its height.
	align_y : Mac.VerticalAlign -> Mac.Prop(s, w) where [w.accepts_align_y : w -> {}]
	align_y = |a| Mac.Prop.static("align", Mac.vertical_align_word(a))

	fill : Mac.Color -> Mac.Prop(s, w) where [w.accepts_surface : w -> {}]
	fill = |c| Mac.Prop.static("fill", Mac.color_word(c))

	border : Mac.Border -> Mac.Prop(s, w) where [w.accepts_surface : w -> {}]
	border = |b| Mac.Prop.static("border", Mac.border_word(b))

	radius : U32 -> Mac.Prop(s, w) where [w.accepts_surface : w -> {}]
	radius = |n| Mac.Prop.static("radius", n.to_str())

	shadow : Mac.Shadow -> Mac.Prop(s, w) where [w.accepts_surface : w -> {}]
	shadow = |look| Mac.Prop.static("shadow", Mac.shadow_word(look))

	material : Mac.Material -> Mac.Prop(s, w) where [w.accepts_surface : w -> {}]
	material = |look| Mac.Prop.static("material", Mac.material_word(look))

	gradient : Mac.Gradient -> Mac.Prop(s, w) where [w.accepts_surface : w -> {}]
	gradient = |look| Mac.Prop.static("gradient", Mac.gradient_word(look))

	## The height a scroll area or list asks for until the window has been sized.
	opening_height : U32 -> Mac.Prop(s, w) where [w.accepts_opening : w -> {}]
	opening_height = |n| Mac.Prop.static("opening-height", n.to_str())

	## The width a scroll area asks for until the window has been sized.
	opening_width : U32 -> Mac.Prop(s, w) where [w.accepts_opening : w -> {}]
	opening_width = |n| Mac.Prop.static("opening-width", n.to_str())

	## The axes a scroll area scrolls along (`Vertical` is the default).
	axis : Mac.ScrollAxis -> Mac.Prop(s, w) where [w.accepts_axis : w -> {}]
	axis = |a| Mac.Prop.static("axis", Mac.scroll_axis_word(a))

	# --- Props: text ---

	## The text style of a text, or the size of a symbol as that text.
	text_style : Mac.TextStyle -> Mac.Prop(s, w) where [w.accepts_ink : w -> {}]
	text_style = |t| Mac.Prop.static("text-style", Mac.text_style_word(t))

	font_size : Mac.FontSize -> Mac.Prop(s, w) where [w.accepts_font : w -> {}]
	font_size = |f| Mac.Prop.static("font-size", Mac.font_size_word(f))

	weight : Mac.Weight -> Mac.Prop(s, w) where [w.accepts_font : w -> {}]
	weight = |x| Mac.Prop.static("weight", Mac.weight_word(x))

	design : Mac.Design -> Mac.Prop(s, w) where [w.accepts_design : w -> {}]
	design = |d| Mac.Prop.static("design", Mac.design_word(d))

	face : Mac.Face -> Mac.Prop(s, w) where [w.accepts_design : w -> {}]
	face = |f| Mac.Prop.static("face", Mac.face_word(f))

	## The colour of a control's bezel, mark, track or link text (on a `dropdown`, AppKit
	## may not show it).
	tint : Mac.Color -> Mac.Prop(s, w) where [w.accepts_tint : w -> {}]
	tint = |c| Mac.Prop.static("tint", Mac.color_word(c))

	color : Mac.Color -> Mac.Prop(s, w) where [w.accepts_ink : w -> {}]
	color = |c| Mac.Prop.static("color", Mac.color_word(c))

	color_of : (s -> Mac.Color) -> Mac.Prop(s, w) where [w.accepts_ink : w -> {}]
	color_of = |f| Mac.Prop.one(Hole(11, "color", View.str_fn(|s| Mac.color_word(f(s)))))

	overflow : Mac.TextOverflow -> Mac.Prop(s, w) where [w.accepts_text_flow : w -> {}]
	overflow = |o| Mac.Prop.static("overflow", Mac.overflow_word(o))

	text_align : Mac.TextAlign -> Mac.Prop(s, w) where [w.accepts_text_flow : w -> {}]
	text_align = |a| Mac.Prop.static("text-align", Mac.text_align_word(a))

	## VoiceOver says the new text of this label when it changes: `Polite` after the speech
	## in progress, `Assertive` at once.
	aria_live : Mac.Live -> Mac.Prop(s, w) where [w.accepts_text_flow : w -> {}]
	aria_live = |live| Mac.Prop.static("aria-live", Mac.live_word(live))

	# --- Props: controls ---

	enabled_of : (s -> Bool) -> Mac.Prop(s, w) where [w.accepts_control : w -> {}]
	enabled_of = |f| Mac.Prop.one(Hole(11, "enabled", View.str_fn(|s| Mac.bool_word(f(s)))))

	size : Mac.ControlSize -> Mac.Prop(s, w) where [w.accepts_size : w -> {}]
	size = |c| Mac.Prop.static("size", Mac.control_size_word(c))

	bezel : Mac.Bezel -> Mac.Prop(s, w) where [w.accepts_titled : w -> {}]
	bezel = |b| Mac.Prop.static("bezel", Mac.bezel_word(b))

	role : Mac.ButtonRole -> Mac.Prop(s, w) where [w.accepts_press : w -> {}]
	role = |r| Mac.Prop.static("role", Mac.role_word(r))

	icon : Mac.Icon -> Mac.Prop(s, w) where [w.accepts_titled : w -> {}]
	icon = |i| Mac.Prop.static("icon", Mac.icon_word(i))

	title_display : Mac.TitleDisplay -> Mac.Prop(s, w) where [w.accepts_title_display : w -> {}]
	title_display = |t| Mac.Prop.static("title-display", Mac.title_display_word(t))

	field_bezel : Mac.FieldBezel -> Mac.Prop(s, w) where [w.accepts_field : w -> {}]
	field_bezel = |b| Mac.Prop.static("bezel", Mac.field_bezel_word(b))

	placeholder : Str -> Mac.Prop(s, w) where [w.accepts_field : w -> {}]
	placeholder = |t| Mac.Prop.static("placeholder", t)

	## The accessible name of a control, a list or an image, which VoiceOver
	## speaks. It wins over a button's text, a checkbox's title and an SF
	## Symbol's name. Empty: no name (an asset image is then decorative).
	aria_label : Str -> Mac.Prop(s, w) where [w.accepts_name : w -> {}]
	aria_label = |t| Mac.Prop.static("aria-label", t)

	## An accessible name that follows the model. Empty: no name.
	aria_label_of : (s -> Str) -> Mac.Prop(s, w) where [w.accepts_name : w -> {}]
	aria_label_of = |f| Mac.Prop.one(Hole(11, "aria-label", View.str_fn(f)))

	## The text of a text field or text area (kind 12, live).
	value_of : (s -> Str) -> Mac.Prop(s, w) where [w.accepts_edit : w -> {}]
	value_of = |f| Mac.Prop.one(Hole(12, "value", View.str_fn(f)))

	## The selected title of a dropdown or segmented control (kind 12, live).
	selected_of : (s -> Str) -> Mac.Prop(s, w) where [w.accepts_choose : w -> {}]
	selected_of = |f| Mac.Prop.one(Hole(12, "value", View.str_fn(f)))

	## The value of a slider (kind 12, live).
	number_of : (s -> I64) -> Mac.Prop(s, w) where [w.accepts_slide : w -> {}]
	number_of = |f| Mac.Prop.one(Hole(12, "value", View.str_fn(|s| f(s).to_str())))

	## The value of a determinate bar.
	progress_of : (s -> I64) -> Mac.Prop(s, w) where [w.accepts_meter : w -> {}]
	progress_of = |f| Mac.Prop.one(Hole(11, "value", View.str_fn(|s| f(s).to_str())))

	checked_of : (s -> Bool) -> Mac.Prop(s, w) where [w.accepts_check : w -> {}]
	checked_of = |f| Mac.Prop.one(Hole(11, "checked", View.str_fn(|s| Mac.bool_word(f(s)))))

	# --- Props: images ---

	scale : Mac.SymbolScale -> Mac.Prop(s, w) where [w.accepts_symbol : w -> {}]
	scale = |x| Mac.Prop.static("scale", Mac.symbol_scale_word(x))

	scaling : Mac.ImageScaling -> Mac.Prop(s, w) where [w.accepts_picture : w -> {}]
	scaling = |x| Mac.Prop.static("scaling", Mac.image_scaling_word(x))

	## The `file://` URL of a picked file (`Io.file_url!`), which an `asset_image` shows in
	## place of its asset. Empty: the asset.
	src : Str -> Mac.Prop(s, w) where [w.accepts_picture : w -> {}]
	src = |url| Mac.Prop.static("src", url)

	## A `src` that follows the model.
	src_of : (s -> Str) -> Mac.Prop(s, w) where [w.accepts_picture : w -> {}]
	src_of = |f| Mac.Prop.one(Hole(11, "src", View.str_fn(f)))

	# --- Props: events ---

	on_click : (s -> s) -> Mac.Prop(s, w) where [w.accepts_press : w -> {}]
	on_click = |k| Mac.Prop.one(On("click", 0, Pure(|s, _, _, _| k(s))))

	## The text of a text field or text area after each edit.
	on_input : (Str, s -> s) -> Mac.Prop(s, w) where [w.accepts_edit : w -> {}]
	on_input = |k| Mac.Prop.one(On("input", 0, Pure(|s, _, _, ev| k(ev, s))))

	## The chosen title of a dropdown or segmented control.
	on_change : (Str, s -> s) -> Mac.Prop(s, w) where [w.accepts_choose : w -> {}]
	on_change = |k| Mac.Prop.one(On("change", 0, Pure(|s, _, _, ev| k(ev, s))))

	on_toggle : (Bool, s -> s) -> Mac.Prop(s, w) where [w.accepts_check : w -> {}]
	on_toggle = |k| Mac.Prop.one(On("change", 0, Pure(|s, _, _, ev| k(ev == "true", s))))

	on_slide : (I64, s -> s) -> Mac.Prop(s, w) where [w.accepts_slide : w -> {}]
	on_slide = |k| Mac.Prop.one(On("input", 0, Pure(|s, _, _, ev| k(I64.from_str(ev) ?? 0, s))))

	on_submit : (s -> s) -> Mac.Prop(s, w) where [w.accepts_submit : w -> {}]
	on_submit = |k| Mac.Prop.one(On("submit", 0, Pure(|s, _, _, _| k(s))))

	## A click on a row of a `list`.
	on_select : (s -> s) -> Mac.Prop(s, w) where [w.accepts_select : w -> {}]
	on_select = |k| Mac.Prop.one(On("select", 0, Pure(|s, _, _, _| k(s))))

	# --- Encoders ---

	bool_word : Bool -> Str
	bool_word = |on| if (on) "true" else "false"

	length_word : Mac.Length -> Str
	length_word = |length|
		match length {
			Auto => "auto"
			Fill => "fill"
			FillAtLeast(points) => "fill-at-least:${points.to_str()}"
			FillAtMost(points) => "fill-at-most:${points.to_str()}"
			Fixed(points) => "fixed:${points.to_str()}"
			AtLeast(points) => "at-least:${points.to_str()}"
			AtMost(points) => "at-most:${points.to_str()}"
			Between({ min, max }) => "between:${min.to_str()}:${max.to_str()}"
		}

	squeeze_word : Mac.Squeeze -> Str
	squeeze_word = |look|
		match look {
			Standard => "standard"
			Yield => "yield"
			Resist => "resist"
		}

	## Top, leading, bottom and trailing, in points.
	insets_word : Mac.Insets -> Str
	insets_word = |insets| {
		edges : { top : U32, leading : U32, bottom : U32, trailing : U32 }
		edges = match insets {
			Zero => { top: 0, leading: 0, bottom: 0, trailing: 0 }
			All(points) => { top: points, leading: points, bottom: points, trailing: points }
			Axes({ horizontal, vertical }) => { top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal }
			Each(each) => { top: each.top, leading: each.leading, bottom: each.bottom, trailing: each.trailing }
		}
		Str.join_with([edges.top, edges.leading, edges.bottom, edges.trailing].map(|n| n.to_str()), " ")
	}

	horizontal_align_word : Mac.HorizontalAlign -> Str
	horizontal_align_word = |align|
		match align {
			Leading => "leading"
			Center => "center"
			Trailing => "trailing"
			Fill => "fill"
		}

	vertical_align_word : Mac.VerticalAlign -> Str
	vertical_align_word = |align|
		match align {
			Top => "top"
			Center => "center"
			Bottom => "bottom"
			FirstBaseline => "first-baseline"
			Fill => "fill"
		}

	distribution_word : Mac.Distribution -> Str
	distribution_word = |look|
		match look {
			Gravity => "gravity"
			Fill => "fill"
			FillEqually => "fill-equally"
			FillProportionally => "fill-proportionally"
			EqualSpacing => "equal-spacing"
			EqualCentering => "equal-centering"
		}

	text_style_word : Mac.TextStyle -> Str
	text_style_word = |style|
		match style {
			LargeTitle => "large-title"
			Title1 => "title1"
			Title2 => "title2"
			Title3 => "title3"
			Headline => "headline"
			Subheadline => "subheadline"
			Body => "body"
			Callout => "callout"
			Footnote => "footnote"
			Caption1 => "caption1"
			Caption2 => "caption2"
		}

	font_size_word : Mac.FontSize -> Str
	font_size_word = |look|
		match look {
			Standard => "standard"
			Fixed(points) => points.to_str()
		}

	scroll_axis_word : Mac.ScrollAxis -> Str
	scroll_axis_word = |a|
		match a {
			Vertical => "vertical"
			Horizontal => "horizontal"
			Both => "both"
		}

	columns_word : Mac.Columns -> Str
	columns_word = |columns|
		match columns {
			Fixed(n) => "fixed:${U32.to_str(n)}"
			AtLeast(n) => "at-least:${U32.to_str(n)}"
		}

	weight_word : Mac.Weight -> Str
	weight_word = |look|
		match look {
			Standard => "standard"
			Light => "light"
			Regular => "regular"
			Medium => "medium"
			Semibold => "semibold"
			Bold => "bold"
			Heavy => "heavy"
		}

	design_word : Mac.Design -> Str
	design_word = |look|
		match look {
			Proportional => "proportional"
			MonospacedDigits => "monospaced-digits"
			Monospaced => "monospaced"
			Rounded => "rounded"
			Serif => "serif"
		}

	face_word : Mac.Face -> Str
	face_word = |font|
		match font {
			System => "system"
			Packaged(name) => "packaged:${name}"
		}

	overflow_word : Mac.TextOverflow -> Str
	overflow_word = |look|
		match look {
			Clip => "clip"
			TruncateHead => "truncate-head"
			TruncateMiddle => "truncate-middle"
			TruncateTail => "truncate-tail"
			Wrap => "wrap"
			WrapUpTo(lines) => "wrap:${lines.to_str()}"
		}

	live_word : Mac.Live -> Str
	live_word = |live|
		match live {
			Off => "off"
			Polite => "polite"
			Assertive => "assertive"
		}

	text_align_word : Mac.TextAlign -> Str
	text_align_word = |align|
		match align {
			Natural => "natural"
			Leading => "leading"
			Center => "center"
			Trailing => "trailing"
			Justified => "justified"
		}

	color_word : Mac.Color -> Str
	color_word = |look|
		match look {
			Label => "label"
			SecondaryLabel => "secondary-label"
			TertiaryLabel => "tertiary-label"
			QuaternaryLabel => "quaternary-label"
			Accent => "accent"
			Link => "link"
			PlaceholderText => "placeholder-text"
			Separator => "separator"
			WindowBackground => "window-background"
			ControlBackground => "control-background"
			UnderPageBackground => "under-page-background"
			TextBackground => "text-background"
			SelectedContentBackground => "selected-content-background"
			Red => "red"
			Orange => "orange"
			Yellow => "yellow"
			Green => "green"
			Mint => "mint"
			Teal => "teal"
			Cyan => "cyan"
			Blue => "blue"
			Indigo => "indigo"
			Purple => "purple"
			Pink => "pink"
			Brown => "brown"
			Gray => "gray"
			Clear => "clear"
			Adaptive({ light, dark }) => "adaptive:${Mac.hex6(light)}:${Mac.hex6(dark)}"
			Rgba(r, g, b, a) => "rgba:${Mac.hex6(r.to_u32() * 65536 + g.to_u32() * 256 + b.to_u32())}:${a.to_str()}"
		}

	## Six lowercase hexadecimal digits; a value above 0xffffff keeps its low 24 bits.
	hex6 : U32 -> Str
	hex6 = |value| {
		digits = "0123456789abcdef".to_utf8()
		nibbles = [0x100000.U32, 0x10000, 0x1000, 0x100, 0x10, 1].map(|place| ((value // place) % 16).to_u64())
		Str.from_utf8(nibbles.map(|n| digits.get(n) ?? '0')) ?? crash "Mac.hex6: hex digits are UTF-8"
	}

	control_size_word : Mac.ControlSize -> Str
	control_size_word = |look|
		match look {
			Mini => "mini"
			Small => "small"
			Regular => "regular"
			Large => "large"
		}

	bezel_word : Mac.Bezel -> Str
	bezel_word = |look|
		match look {
			Push => "push"
			FlexiblePush => "flexible-push"
			Toolbar => "toolbar"
			AccessoryBar => "accessory-bar"
			Badge => "badge"
			Circular => "circular"
			SmallSquare => "small-square"
			Borderless => "borderless"
		}

	role_word : Mac.ButtonRole -> Str
	role_word = |look|
		match look {
			Normal => "normal"
			Default => "default"
			Cancel => "cancel"
			Destructive => "destructive"
		}

	icon_word : Mac.Icon -> Str
	icon_word = |look|
		match look {
			NoIcon => "none"
			Symbol(name) => "symbol:${name}"
		}

	title_display_word : Mac.TitleDisplay -> Str
	title_display_word = |display|
		match display {
			Visible => "visible"
			Hidden => "hidden"
		}

	border_word : Mac.Border -> Str
	border_word = |look|
		match look {
			NoBorder => "none"
			Line({ color: c, width: w }) => "line:${w.to_str()}:${Mac.color_word(c)}"
			Dashed({ color: c, width: w }) => "dashed:${w.to_str()}:${Mac.color_word(c)}"
			Sides({ color: c, width: w, top, leading, bottom, trailing }) => {
				on = |side| if (side) w else 0
				widths = Mac.insets_word(Each({ top: on(top), leading: on(leading), bottom: on(bottom), trailing: on(trailing) }))
				"sides:${widths}:${Mac.color_word(c)}"
			}
		}

	## `none`, or `drop:RADIUS X Y OPACITY:COLOUR`.
	shadow_word : Mac.Shadow -> Str
	shadow_word = |look| {
		black = Adaptive({ light: 0x000000, dark: 0x000000 })
		drop = |d|
			"drop:${d.radius.to_str()} ${d.x.to_str()} ${d.y.to_str()} ${d.opacity.to_str()}:${Mac.color_word(d.color)}"
		match look {
			NoShadow => "none"
			Soft => drop({ color: black, radius: 8.U32, x: 0.I32, y: 2.I32, opacity: 0.15.F64 })
			Raised => drop({ color: black, radius: 16.U32, x: 0.I32, y: 6.I32, opacity: 0.25.F64 })
			Custom(custom) => drop(custom)
		}
	}

	material_word : Mac.Material -> Str
	material_word = |look|
		match look {
			NoMaterial => "none"
			Sidebar => "sidebar"
			Menu => "menu"
			Popover => "popover"
			HudWindow => "hud-window"
			HeaderView => "header-view"
			ContentBackground => "content-background"
			UnderWindowBackground => "under-window-background"
		}

	## `none`, or `linear:ANGLE:FROM,TO`.
	gradient_word : Mac.Gradient -> Str
	gradient_word = |look|
		match look {
			NoGradient => "none"
			Linear({ from, to, angle }) => "linear:${angle.to_str()}:${Mac.color_word(from)},${Mac.color_word(to)}"
		}

	symbol_scale_word : Mac.SymbolScale -> Str
	symbol_scale_word = |look|
		match look {
			Small => "small"
			Medium => "medium"
			Large => "large"
		}

	image_scaling_word : Mac.ImageScaling -> Str
	image_scaling_word = |look|
		match look {
			Fit => "fit"
			Fill => "fill"
			Stretch => "stretch"
			Original => "original"
		}

	field_bezel_word : Mac.FieldBezel -> Str
	field_bezel_word = |look|
		match look {
			Square => "square"
			Rounded => "rounded"
		}

	## A window's size: `WIDTH HEIGHT`, in points.
	size_word : Mac.Size -> Str
	size_word = |look| "${look.width.to_str()} ${look.height.to_str()}"

	## Where a window opens: `system`, `centered` or `at X Y`.
	window_position_word : Mac.WindowPosition -> Str
	window_position_word = |look|
		match look {
			System => "system"
			Centered => "centered"
			At({ x, y }) => "at ${x.to_str()} ${y.to_str()}"
		}

	## The wire word of a title bar.
	title_bar_word : Mac.TitleBar -> Str
	title_bar_word = |look|
		match look {
			Standard => "standard"
			Transparent => "transparent"
			OverContent => "over-content"
		}

	## The wire word of an alert style.
	alert_style_word : Mac.AlertStyle -> Str
	alert_style_word = |look|
		match look {
			Informational => "informational"
			Warning => "warning"
			Critical => "critical"
		}

	## The wire word of a window state.
	window_state_word : Mac.WindowState -> Str
	window_state_word = |look|
		match look {
			Normal => "normal"
			Minimized => "minimized"
			Zoomed => "zoomed"
			FullScreen => "full-screen"
		}

	## The `state` event's payload, read back; an unknown word is `Normal`.
	window_state : Str -> Mac.WindowState
	window_state = |word|
		match word {
			"minimized" => Minimized
			"zoomed" => Zoomed
			"full-screen" => FullScreen
			_ => Normal
		}

	## The `close` event's payload, read back: `quit`, else `Close`.
	close_reason : Str -> Mac.CloseReason
	close_reason = |word| if (word == "quit") Quit else Close

	## The wire word of a popover's edge.
	edge_word : Mac.Edge -> Str
	edge_word = |edge|
		match edge {
			Top => "top"
			Bottom => "bottom"
			Leading => "leading"
			Trailing => "trailing"
		}

	## The wire word of a standard menu.
	menu_slot_word : Mac.MenuSlot -> Str
	menu_slot_word = |slot|
		match slot {
			App => "app"
			File => "file"
			Edit => "edit"
			View => "view"
			Window => "window"
			Help => "help"
		}

	## The wire word of a toolbar's style.
	toolbar_style_word : Mac.ToolbarStyle -> Str
	toolbar_style_word = |style|
		match style {
			Automatic => "automatic"
			Unified => "unified"
			UnifiedCompact => "unified-compact"
			Expanded => "expanded"
		}

	## The wire word of what a toolbar's items show.
	toolbar_display_word : Mac.ToolbarDisplay -> Str
	toolbar_display_word = |display|
		match display {
			Standard => "standard"
			IconOnly => "icon-only"
			IconAndLabel => "icon-and-label"
			LabelOnly => "label-only"
		}

	## The wire word of a toolbar space.
	toolbar_space_word : Mac.ToolbarSpace -> Str
	toolbar_space_word = |space|
		match space {
			Fixed => "fixed"
			Flexible => "flexible"
			SidebarEdge => "sidebar-edge"
			InspectorEdge => "inspector-edge"
		}

	## The wire word of the Dock tile's progress.
	dock_progress_word : Mac.DockProgress -> Str
	dock_progress_word = |dock|
		match dock {
			Idle => "idle"
			Indeterminate => "indeterminate"
			Determinate({ completed, total }) => {
				most = if (total == 0) 1 else total
				done = if (completed > most) most else completed
				"determinate ${done.to_str()} ${most.to_str()}"
			}
		}

	## The wire word of a side pane.
	pane_word : Mac.Pane -> Str
	pane_word = |pane|
		match pane {
			Sidebar => "sidebar"
			Inspector => "inspector"
		}

	## The wire word of a split's axis.
	split_axis_word : Mac.SplitAxis -> Str
	split_axis_word = |split_axis|
		match split_axis {
			SideBySide => "side-by-side"
			Stacked => "stacked"
		}

	## The wire word of a split's divider.
	divider_word : Mac.Divider -> Str
	divider_word = |divider_style|
		match divider_style {
			Thin => "thin"
			Thick => "thick"
			PaneSplitter => "pane-splitter"
		}

	## The wire word of a pane's opening state.
	pane_opening_word : Mac.PaneOpening -> Str
	pane_opening_word = |opening|
		match opening {
			Shown => "shown"
			Collapsed => "collapsed"
		}

	## The wire word of a standard menu command.
	standard_item_word : Mac.StandardItem -> Str
	standard_item_word = |item|
		match item {
			About => "about"
			Settings => "settings"
			Quit => "quit"
			Hide => "hide"
			HideOthers => "hide-others"
			ShowAll => "show-all"
			Close => "close"
			Minimize => "minimize"
			Zoom => "zoom"
			FullScreen => "full-screen"
			BringAllToFront => "bring-all-to-front"
			Undo => "undo"
			Redo => "redo"
			Cut => "cut"
			Copy => "copy"
			Paste => "paste"
			Delete => "delete"
			SelectAll => "select-all"
		}

	## The wire word of a table's sort arrow: `none`, `asc:COLUMN` or `desc:COLUMN`.
	sort_state_word : Mac.SortState -> Str
	sort_state_word = |state|
		match state {
			NoSort => "none"
			Sorted({ column, direction: Asc }) => "asc:${column.to_str()}"
			Sorted({ column, direction: Desc }) => "desc:${column.to_str()}"
		}

	## The `Input.SortEvent` of an `onsort` event, `asc:COLUMN` or `desc:COLUMN` (the
	## words of `sort_state_word`).
	sort_event : Str -> Input.SortEvent
	sort_event = |word|
		match word.split_on(":") {
			["desc", k] => { column: U64.from_str(k) ?? 0, direction: Desc }
			[_, k] => { column: U64.from_str(k) ?? 0, direction: Asc }
			_ => { column: 0, direction: Asc }
		}

	## The wire word of a list's `selection`: `none`, `single` or `multiple`.
	list_selection_word : Mac.Selection -> Str
	list_selection_word = |selection|
		match selection {
			NoSelection => "none"
			Single => "single"
			Multiple => "multiple"
		}

	## The `Input.Places` of a list's `onselectionchange` event: the places of the selected
	## rows from 0, in order, one space between two (`""`: none is selected).
	places : Str -> Input.Places
	places = |word| word.split_on(" ").keep_oks(|p| U64.from_str(p))

	## The `Input.Reorder` of a list's `onreorder` event: the places dragged with a space
	## between two, a tab, and the place before which they go. Anything else moves nothing.
	reorder_event : Str -> Input.Reorder
	reorder_event = |word|
		match word.split_on("\t") {
			[from, to] => { from: Mac.places(from), to: U64.from_str(to) ?? 0 }
			_ => { from: [], to: 0 }
		}

	## The wire word of a selection: `selection={{ start, end }}` of a text field or text
	## area, in Unicode scalars.
	selection_word : Input.TextSelection -> Str
	selection_word = |{ start, end }| "${start.to_str()},${end.to_str()}"

	## The `Input.TextSelection` of an `onselectionchange` event.
	text_selection : Str -> Input.TextSelection
	text_selection = |word|
		match word.split_on(",") {
			[a, b] => { start: U64.from_str(a) ?? 0, end: U64.from_str(b) ?? 0 }
			_ => { start: 0, end: 0 }
		}

	## The tokens of a `token-field`'s `value` or `change` event, one a line.
	tokens : Str -> List(Str)
	tokens = |value| if (value == "") [] else value.split_on("\n")

	## The wire word of an autofill hint.
	autofill_word : Mac.Autofill -> Str
	autofill_word = |hint|
		match hint {
			Username => "username"
			Password => "password"
			NewPassword => "new-password"
			OneTimeCode => "one-time-code"
			Email => "email"
			Name => "name"
			Phone => "phone"
		}

	## The wire word of a meter kind.
	meter_kind_word : Mac.MeterKind -> Str
	meter_kind_word = |kind|
		match kind {
			Continuous => "continuous"
			Discrete => "discrete"
			Rating => "rating"
			Relevancy => "relevancy"
		}

	## The wire word of a date picker's look.
	date_look_word : Mac.DateLook -> Str
	date_look_word = |look|
		match look {
			Field => "field"
			Calendar => "calendar"
		}

	# --- Drawing encoders (upstream `Ui.roc`; docs/architecture.adoc of upstream, "Drawing surfaces") ---

	## A surface's `space`: `points` or `fit WIDTH HEIGHT`.
	space_word : Mac.Space -> Str
	space_word = |space|
		match space {
			Points => "points"
			Fit(fit) => "fit ${Mac.num(fit.width)} ${Mac.num(fit.height)}"
		}

	## An overlay's `vertical`.
	overlay_vertical_word : Mac.OverlayVertical -> Str
	overlay_vertical_word = |place|
		match place {
			Top => "top"
			Center => "center"
			Bottom => "bottom"
			Fill => "fill"
		}

	## A child's `anchor`.
	anchor_word : Mac.Anchor -> Str
	anchor_word = |place|
		match place {
			TopLeading => "top-leading"
			Top => "top"
			TopTrailing => "top-trailing"
			Leading => "leading"
			Center => "center"
			Trailing => "trailing"
			BottomLeading => "bottom-leading"
			Bottom => "bottom"
			BottomTrailing => "bottom-trailing"
		}

	## A surface's `pacing`: `on-demand` or `display`.
	pacing_word : Mac.Pacing -> Str
	pacing_word = |pacing|
		match pacing {
			OnDemand => "on-demand"
			Display => "display"
		}

	## A surface's `trail`: `none` or `trail HALF-LIFE ZOOM TURN SHIFT-X SHIFT-Y`.
	trail_word : Mac.Trail -> Str
	trail_word = |trail|
		match trail {
			NoTrail => "none"
			Trail({ half_life_ms, zoom, turn, shift }) => "trail ${Mac.num(half_life_ms)} ${Mac.num(zoom)} ${Mac.num(turn)} ${Mac.num(shift.x)} ${Mac.num(shift.y)}"
		}

	## A surface's `shader-params`: one `NAME NUMBER` a line, NUMBER as a scene's.
	params_word : List((Str, Mac.Number)) -> Str
	params_word = |params| Str.join_with(params.map(|(name, number)| "${name} ${Mac.number_word(number)}"), "\n")

	## The `shader` event's payload: `none`, `running`, `fallback`, or `failed`
	## and then one `STAGE LINE COLUMN MESSAGE` a line.
	shader_status : Str -> Mac.ShaderStatus
	shader_status = |word|
		match word.split_on("\n") {
			["running"] => Running
			["fallback"] => Fallback
			["failed", .. as lines] => Failed(lines.map(Mac.shader_error))
			_ => NoShader
		}

	shader_error : Str -> Mac.ShaderError
	shader_error = |line|
		match line.split_on(" ") {
			[stage, at_line, at_column, .. as words] =>
				{
					stage: if (stage == "composite") Composite else Warp,
					line: U32.from_str(at_line) ?? 0,
					column: U32.from_str(at_column) ?? 0,
					message: Str.join_with(words, " "),
				}
			_ => { stage: Warp, line: 0, column: 0, message: line }
		}

	## A surface's `scene`: one mark a line.
	scene_word : List(Mac.Mark) -> Str
	scene_word = |marks| Str.join_with(marks.map(Mac.mark_line), "\n")

	mark_line : Mac.Mark -> Str
	mark_line = |mark|
		match mark {
			Fill(shape, paint) => "fill ${Mac.color_word(paint)} ${Mac.shape_words(shape)}"
			Stroke(shape, pen) => "stroke ${Mac.color_word(pen.color)} ${Mac.number_word(pen.width)} ${Mac.shape_words(shape)}"
			Save => "save"
			Restore => "restore"
			Translate(x, y) => "translate ${Mac.number_word(x)} ${Mac.number_word(y)}"
			Rotate(angle) => "rotate ${Mac.number_word(angle)}"
			Scale(x, y) => "scale ${Mac.number_word(x)} ${Mac.number_word(y)}"
			Matrix({ a, b, c, d, tx, ty }) => "matrix ${Mac.nums([a, b, c, d, tx, ty])}"
			Opacity(amount) => "opacity ${Mac.number_word(amount)}"
		}

	shape_words : Mac.Shape -> Str
	shape_words = |shape|
		match shape {
			Rect(area) => "rect ${Mac.area_words(area)}"
			Oval(area) => "oval ${Mac.area_words(area)}"
			Polyline(points) => "line ${points.len().to_str()} ${Mac.points_words(points)}".trim()
			Polygon(points) => "polygon ${points.len().to_str()} ${Mac.points_words(points)}".trim()
			Path(segments) => "path ${segments.len().to_str()} ${Str.join_with(segments.map(Mac.segment_words), " ")}".trim()
			Wave({ source, area, low, high }) => "wave ${source} ${Mac.area_words(area)} ${Mac.num(low)} ${Mac.num(high)}"
			Ring(r) => "ring ${r.source} ${Mac.nums([r.x, r.y, r.radius, r.depth, r.low, r.high])}"
			Bars({ source, area, low, high, gap }) => "bars ${source} ${Mac.area_words(area)} ${Mac.nums([low, high, gap])}"
			Lissajous({ across, down, area, low, high }) => "lissajous ${across} ${down} ${Mac.area_words(area)} ${Mac.num(low)} ${Mac.num(high)}"
		}

	segment_words : Mac.Segment -> Str
	segment_words = |segment|
		match segment {
			MoveTo(p) => "M ${Mac.point_words(p)}"
			LineTo(p) => "L ${Mac.point_words(p)}"
			QuadTo(c, p) => "Q ${Mac.point_words(c)} ${Mac.point_words(p)}"
			CurveTo(c1, c2, p) => "C ${Mac.point_words(c1)} ${Mac.point_words(c2)} ${Mac.point_words(p)}"
			Close => "Z"
		}

	area_words : Mac.Area -> Str
	area_words = |area| Mac.nums([area.x, area.y, area.width, area.height])

	point_words : Mac.Point -> Str
	point_words = |{ x, y }| "${Mac.num(x)} ${Mac.num(y)}"

	points_words : List(Mac.Point) -> Str
	points_words = |points| Str.join_with(points.map(Mac.point_words), " ")

	## A constant, `@source:scale:offset`, or `@source[index]:scale:offset`.
	number_word : Mac.Number -> Str
	number_word = |number|
		match number {
			Value(v) => Mac.num(v)
			Source(n) => "@${n.source}:${Mac.num(n.scale)}:${Mac.num(n.offset)}"
			Element(n) => "@${n.source}[${n.index.to_str()}]:${Mac.num(n.scale)}:${Mac.num(n.offset)}"
		}

	nums : List(F64) -> Str
	nums = |values| Str.join_with(values.map(Mac.num), " ")

	num : F64 -> Str
	num = |value| value.to_str()

	## The choices of a dropdown or segmented control, one title a line.
	choices_word : List(Str) -> Str
	choices_word = |choices| Str.join_with(choices, "\n")

	## The shortcuts of a `shortcut` element, split by a space: `cmd+n escape`.
	keys_word : List(Mac.Shortcut) -> Str
	keys_word = |shortcuts| Str.join_with(shortcuts.map(Mac.shortcut_word), " ")

	## One shortcut: its modifiers in the order `ctrl`, `option`, `shift`,
	## `cmd`, each with a `+`, then the key (`shift+cmd+z`). It is also the
	## text of the `key` event when the host hears it.
	shortcut_word : Mac.Shortcut -> Str
	shortcut_word = |one| {
		(mods, key) =
			match one {
				Plain(k) => ([], k)
				Cmd(k) => ([Command], k)
				CmdShift(k) => ([Shift, Command], k)
				With(ms, k) => (ms, k)
			}
		m = |modifier, name| if (mods.contains(modifier)) "${name}+" else ""
		"${m(Control, "ctrl")}${m(Option, "option")}${m(Shift, "shift")}${m(Command, "cmd")}${Mac.key_word(key)}"
	}

	key_word : Mac.Key -> Str
	key_word = |key|
		match key {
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
			Digit0 => "0"
			Digit1 => "1"
			Digit2 => "2"
			Digit3 => "3"
			Digit4 => "4"
			Digit5 => "5"
			Digit6 => "6"
			Digit7 => "7"
			Digit8 => "8"
			Digit9 => "9"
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
			Return => "return"
			Escape => "escape"
			Space => "space"
			Tab => "tab"
			Delete => "delete"
			ForwardDelete => "forward-delete"
			Home => "home"
			End => "end"
			PageUp => "page-up"
			PageDown => "page-down"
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
}

# The core attributes of an element's props (the types are erased here, once).
flat : List(Mac.Prop(s, w)) -> List(Attr(s))
flat = |props| props.join_map(|p| p.attrs())

## Image scalings in their grammar.
expect {
	cases : List(Mac.ImageScaling)
	cases = [Fit, Fill, Stretch, Original]
	Str.join_with(cases.map(Mac.image_scaling_word), " ") == "fit fill stretch original"
}

## Every `Length` reaches the host in its grammar.
expect {
	cases : List(Mac.Length)
	cases = [Auto, Fill, FillAtLeast(240), Fixed(36), AtLeast(220), AtMost(400), Between({ min: 80, max: 200 })]
	actual = Str.join_with(cases.map(Mac.length_word), "\n")
	expected =
		\\auto
		\\fill
		\\fill-at-least:240
		\\fixed:36
		\\at-least:220
		\\at-most:400
		\\between:80:200
	actual == expected
}

## Insets expand to four numbers: top, leading, bottom, trailing.
expect {
	cases : List(Mac.Insets)
	cases = [Zero, All(12), Axes({ horizontal: 8, vertical: 2 }), Each({ top: 4 }), Each({ leading: 1, trailing: 3 })]
	actual = Str.join_with(cases.map(Mac.insets_word), "\n")
	expected =
		\\0 0 0 0
		\\12 12 12 12
		\\2 8 2 8
		\\4 0 0 0
		\\0 1 0 3
	actual == expected
}

## Colours: semantic words, and adaptive pairs as six hex digits each.
expect {
	cases : List(Mac.Color)
	cases = [Label, SecondaryLabel, SelectedContentBackground, Red, Clear, Adaptive({ light: 0x24404b, dark: 0xF0F0F0 }), Adaptive({ light: 0, dark: 0x0a0b0c }), Rgba(1, 2, 255, 184)]
	actual = Str.join_with(cases.map(Mac.color_word), "\n")
	expected =
		\\label
		\\secondary-label
		\\selected-content-background
		\\red
		\\clear
		\\adaptive:24404b:f0f0f0
		\\adaptive:000000:0a0b0c
		\\rgba:0102ff:184
	actual == expected
}

## Text styles, sizes, borders and icons in their grammar.
expect {
	actual =
		\\${Mac.text_style_word(LargeTitle)} ${Mac.text_style_word(Caption2)} ${Mac.text_style_word(Title1)}
		\\${Mac.font_size_word(Standard)} ${Mac.font_size_word(Fixed(36))}
		\\${Mac.overflow_word(WrapUpTo(2))} ${Mac.overflow_word(TruncateMiddle)}
		\\${Mac.border_word(NoBorder)} ${Mac.border_word(Line({ color: Separator, width: 1 }))} ${Mac.border_word(Dashed({ color: Accent, width: 2 }))}
		\\${Mac.icon_word(NoIcon)} ${Mac.icon_word(Symbol("trash"))}
		\\${Mac.distribution_word(FillEqually)} ${Mac.vertical_align_word(FirstBaseline)} ${Mac.bezel_word(AccessoryBar)}
	expected =
		\\large-title caption2 title1
		\\standard 36
		\\wrap:2 truncate-middle
		\\none line:1:separator dashed:2:accent
		\\none symbol:trash
		\\fill-equally first-baseline accessory-bar
	actual == expected
}

## Shortcuts: modifiers in a fixed order, then the key; a list is split by spaces.
expect {
	cases : List(Mac.Shortcut)
	cases = [Cmd(N), CmdShift(Z), Plain(Escape), With([Command, Control, Option], PageDown), With([], Digit1)]
	Mac.keys_word(cases) == "cmd+n shift+cmd+z escape ctrl+option+cmd+page-down 1"
}

## The autofill words are those of the schema's `autofill` and of mobile's.
expect {
	[Mac.autofill_word(Username), Mac.autofill_word(Password), Mac.autofill_word(NewPassword), Mac.autofill_word(OneTimeCode), Mac.autofill_word(Email), Mac.autofill_word(Name), Mac.autofill_word(Phone)]
		== ["username", "password", "new-password", "one-time-code", "email", "name", "phone"]
}

## A selection goes over the wire as `START,END`, and a token list as one token a line.
expect {
	Mac.selection_word({ start: 1, end: 3 }) == "1,3"
		and Mac.text_selection("1,3") == { start: 1, end: 3 }
		and Mac.tokens(Mac.choices_word(["a b", "c"])) == ["a b", "c"]
		and Mac.tokens("") == []
}

## The meter kinds are those of the schema's `kind`.
expect {
	[Mac.meter_kind_word(Continuous), Mac.meter_kind_word(Discrete), Mac.meter_kind_word(Rating), Mac.meter_kind_word(Relevancy)]
		== ["continuous", "discrete", "rating", "relevancy"]
}

## The date picker looks are those of the schema's `look`.
expect Str.join_with([Mac.date_look_word(Field), Mac.date_look_word(Calendar)], " ") == "field calendar"

## A scene's marks in their grammar (upstream's expect of `scene_text`).
expect {
	scene : List(Mac.Mark)
	scene = [
		Fill(Rect({ x: 10, y: 20, width: 30.5, height: 40 }), Red),
		Save,
		Translate(Source({ source: "synthetic.level", scale: 200, offset: 10 }), Value(0)),
		Scale(Element({ source: "audio.bands", index: 3, scale: 0.5, offset: 1 }), Value(1)),
		Opacity(Value(0.5)),
		Stroke(Polyline([{ x: 0, y: 0 }, { x: 4, y: 2 }]), { color: Adaptive({ light: 0x112233, dark: 0xffffff }), width: Value(2) }),
		Restore,
		Fill(Path([MoveTo({ x: 0, y: 0 }), LineTo({ x: 1, y: 0 }), Close]), Green),
		Stroke(Wave({ source: "synthetic.wave", area: { x: 0, y: 0, width: 100, height: 50 }, low: -1, high: 1 }), { color: Green, width: Value(1.5) }),
		Fill(Bars({ source: "audio.bands", area: { x: 0, y: 0, width: 240, height: 60 }, low: 0, high: 1, gap: 2 }), Orange),
		Stroke(Ring({ source: "audio.waveform", x: 50, y: 50, radius: 20, depth: 8, low: -1, high: 1 }), { color: Yellow, width: Source({ source: "synthetic.level", scale: 4, offset: 1 }) }),
		Matrix({ a: 1, b: 0, c: 0, d: 1, tx: 3, ty: 4 }),
		Stroke(Polygon([]), { color: Blue, width: Value(1) }),
		Stroke(Lissajous({ across: "audio.left", down: "audio.right", area: { x: 0, y: 0, width: 200, height: 200 }, low: -1, high: 1 }), { color: Green, width: Value(1) }),
	]
	actual = Mac.scene_word(scene)
	expected =
		\\fill red rect 10 20 30.5 40
		\\save
		\\translate @synthetic.level:200:10 0
		\\scale @audio.bands[3]:0.5:1 1
		\\opacity 0.5
		\\stroke adaptive:112233:ffffff 2 line 2 0 0 4 2
		\\restore
		\\fill green path 3 M 0 0 L 1 0 Z
		\\stroke green 1.5 wave synthetic.wave 0 0 100 50 -1 1
		\\fill orange bars audio.bands 0 0 240 60 0 1 2
		\\stroke yellow @synthetic.level:4:1 ring audio.waveform 50 50 20 8 -1 1
		\\matrix 1 0 0 1 3 4
		\\stroke blue 1 polygon 0
		\\stroke green 1 lissajous audio.left audio.right 0 0 200 200 -1 1
	actual == expected
}

## A surface's space, pacing and trail in their grammar.
expect {
	actual = "${Mac.space_word(Points)}|${Mac.space_word(Fit({ width: 400, height: 300 }))}|${Mac.pacing_word(Display)}|${Mac.trail_word(NoTrail)}|${Mac.trail_word(Trail({ half_life_ms: 300, zoom: 1.25, turn: 0, shift: { x: 100, y: -2 } }))}"
	actual == "points|fit 400 300|display|none|trail 300 1.25 0 100 -2"
}

## A surface's shader params, and its status read back.
expect {
	params = Mac.params_word([("zoom", Value(1.5)), ("push", Source({ source: "audio.bass", scale: 0.2, offset: 1 }))])
	statuses = ["none", "running", "fallback", "failed\nwarp 3 12 use of undeclared identifier 'x'\ncomposite 0 0 too long"].map(Mac.shader_status)
	params == "zoom 1.5\npush @audio.bass:0.2:1"
		and Mac.params_word([]) == ""
		and statuses
			== [
				NoShader,
				Running,
				Fallback,
				Failed([{ stage: Warp, line: 3, column: 12, message: "use of undeclared identifier 'x'" }, { stage: Composite, line: 0, column: 0, message: "too long" }]),
			]
}

## A window's attributes in their grammar, and its events read back.
expect {
	positions = [Mac.window_position_word(System), Mac.window_position_word(Centered), Mac.window_position_word(At({ x: 40, y: -8 }))]
	bars = [Mac.title_bar_word(Standard), Mac.title_bar_word(Transparent), Mac.title_bar_word(OverContent)]
	states = [Normal, Minimized, Zoomed, FullScreen].map(Mac.window_state_word)
	Mac.size_word({ width: 520, height: 640 }) == "520 640"
		and positions == ["system", "centered", "at 40 -8"]
		and bars == ["standard", "transparent", "over-content"]
		and states == ["normal", "minimized", "zoomed", "full-screen"]
		and states.map(Mac.window_state) == [Normal, Minimized, Zoomed, FullScreen]
		and Mac.window_state("other") == Normal
		and [Mac.close_reason("close"), Mac.close_reason("quit")] == [Close, Quit]
		and [Informational, Warning, Critical].map(Mac.alert_style_word) == ["informational", "warning", "critical"]
}

## A popover's edge in its grammar.
expect [Automatic, Unified, UnifiedCompact, Expanded].map(Mac.toolbar_style_word) == ["automatic", "unified", "unified-compact", "expanded"]
expect [Standard, IconOnly, IconAndLabel, LabelOnly].map(Mac.toolbar_display_word) == ["standard", "icon-only", "icon-and-label", "label-only"]
expect [Idle, Indeterminate, Determinate({ completed: 3, total: 8 })].map(Mac.dock_progress_word) == ["idle", "indeterminate", "determinate 3 8"]

# A bar never has a total of 0 or more done than its total.
expect [Determinate({ completed: 50, total: 0 }), Determinate({ completed: 50, total: 40 })].map(Mac.dock_progress_word) == ["determinate 1 1", "determinate 40 40"]

expect [Fixed, Flexible, SidebarEdge, InspectorEdge].map(Mac.toolbar_space_word) == ["fixed", "flexible", "sidebar-edge", "inspector-edge"]
expect [Sidebar, Inspector].map(Mac.pane_word) == ["sidebar", "inspector"]
expect [SideBySide, Stacked].map(Mac.split_axis_word) == ["side-by-side", "stacked"]
expect [Thin, Thick, PaneSplitter].map(Mac.divider_word) == ["thin", "thick", "pane-splitter"]
expect [Shown, Collapsed].map(Mac.pane_opening_word) == ["shown", "collapsed"]

## A table's sort arrow in its grammar, and the sort event of each word.
expect [NoSort, Sorted({ column: 0, direction: Asc }), Sorted({ column: 12, direction: Desc })].map(Mac.sort_state_word) == ["none", "asc:0", "desc:12"]
expect Mac.sort_event("desc:2") == { column: 2, direction: Desc }
expect Mac.sort_event("asc:0") == { column: 0, direction: Asc }
expect [NoSelection, Single, Multiple].map(Mac.list_selection_word) == ["none", "single", "multiple"]
expect Mac.places("0 5 250") == [0, 5, 250]
expect Mac.places("") == []
expect Mac.reorder_event("1 3\t0") == { from: [1, 3], to: 0 }
expect Mac.reorder_event("") == { from: [], to: 0 }

expect [Top, Bottom, Leading, Trailing].map(Mac.edge_word) == ["top", "bottom", "leading", "trailing"]

## The standard menus and commands of the menu elements in their grammar.
expect {
	slots = [App, File, Edit, View, Window, Help].map(Mac.menu_slot_word)
	items = [About, Settings, Quit, Hide, HideOthers, ShowAll, Close, Minimize, Zoom, FullScreen, BringAllToFront, Undo, Redo, Cut, Copy, Paste, Delete, SelectAll].map(Mac.standard_item_word)
	slots == ["app", "file", "edit", "view", "window", "help"]
		and items == ["about", "settings", "quit", "hide", "hide-others", "show-all", "close", "minimize", "zoom", "full-screen", "bring-all-to-front", "undo", "redo", "cut", "copy", "paste", "delete", "select-all"]
}

## A text field's bezel and a dropdown's choices.
expect Mac.field_bezel_word(Rounded) == "rounded" and Mac.choices_word(["Low", "High"]) == "Low\nHigh"

## Containers: the element names without `ui-`, and the attributes in upstream's grammar.
expect {
	view : View({})
	view = Mac.vstack(
		[Mac.spacing(12), Mac.padding(All(8)), Mac.align_x(Fill), Mac.width(AtLeast(320))],
		[
			Mac.hstack([Mac.align_y(FirstBaseline), Mac.distribution(FillEqually)], [Mac.spacer({}), Mac.divider({})]),
			Mac.box([Mac.fill(ControlBackground), Mac.border(Line({ color: Separator, width: 1 })), Mac.radius(6)], Mac.text([Mac.text_style(Headline), Mac.color(Adaptive({ light: 0x112233, dark: 0xffffff }))], [View.text("Hi")])),
		],
	)
	View.render(view, {}) == "<vstack spacing=\"12\" padding=\"8 8 8 8\" align=\"fill\" width=\"at-least:320\"><hstack align=\"first-baseline\" distribution=\"fill-equally\"><spacer></spacer><divider></divider></hstack><box fill=\"control-background\" border=\"line:1:separator\" radius=\"6\"><text text-style=\"headline\" color=\"adaptive:112233:ffffff\">Hi</text></box></vstack>"
}

## Controls: live values (kind 12), `checked` and `enabled` as words.
expect {
	view : View({ name : Str, on : Bool, n : I64 })
	view = Mac.form(
		[Mac.on_submit(|m| m)],
		[
			Mac.text_field([Mac.value_of(|m| m.name), Mac.placeholder("Name"), Mac.field_bezel(Rounded), Mac.enabled_of(|m| m.on)]),
			Mac.checkbox("Done", [Mac.checked_of(|m| m.on), Mac.title_display(Hidden)]),
			Mac.slider(0, 10, [Mac.number_of(|m| m.n), Mac.size(Small)]),
			Mac.submit_button([Mac.icon(Symbol("plus"))], [View.text("Add")]),
		],
	)
	View.render(view, { name: "Ada", on: Bool.True, n: 3 }) == "<form><text-field value=\"Ada\" placeholder=\"Name\" bezel=\"rounded\" enabled=\"true\"></text-field><checkbox title=\"Done\" checked=\"true\" title-display=\"hidden\"></checkbox><slider min=\"0\" max=\"10\" value=\"3\" size=\"small\"></slider><button role=\"default\" submit=\"\" icon=\"symbol:plus\">Add</button></form>"
}

## Accessible names: static and from the model, on each control that takes one.
expect {
	view : View({ who : Str })
	view = Mac.vstack(
		[],
		[
			Mac.text_field([Mac.aria_label_of(|m| m.who), Mac.placeholder("Ada")]),
			Mac.text_area([Mac.aria_label("Note")]),
			Mac.slider(0, 10, [Mac.aria_label("Gain")]),
			Mac.dropdown(["A"], [Mac.aria_label("Letter")]),
			Mac.segmented(["A"], [Mac.aria_label_of(|_| "")]),
			Mac.image("star.fill", [Mac.aria_label("Favorite")]),
			Mac.progress(10, [Mac.aria_label_of(|m| m.who)]),
			Mac.list([Mac.aria_label("Items")], []),
			Mac.button([Mac.aria_label("Add item")], [View.text("+")]),
			Mac.checkbox("Done", [Mac.aria_label("Item done")]),
		],
	)
	View.render(view, { who: "Name" }) == "<vstack><text-field aria-label=\"Name\" placeholder=\"Ada\"></text-field><text-area aria-label=\"Note\"></text-area><slider min=\"0\" max=\"10\" aria-label=\"Gain\"></slider><dropdown choices=\"A\" aria-label=\"Letter\"></dropdown><segmented choices=\"A\" aria-label=\"\"></segmented><image symbol=\"star.fill\" aria-label=\"Favorite\"></image><progress max=\"10\" aria-label=\"Name\"></progress><list aria-label=\"Items\"></list><button aria-label=\"Add item\">+</button><checkbox title=\"Done\" aria-label=\"Item done\"></checkbox></vstack>"
}

## Lists, images, bars and shortcuts.
expect {
	view : View({})
	view = Mac.scroll(
		[Mac.opening_height(240)],
		[
			Mac.list([], [Mac.row([Mac.on_select(|m| m)], [Mac.image("star.fill", [Mac.scale(Large)])])]),
			Mac.asset_image("logo.png", [Mac.scaling(Fit), Mac.aria_label("Logo")]),
			Mac.asset_image("", [Mac.src_of(|_| "file:///tmp/a b.png")]),
			Mac.dropdown(["A", "B"], [Mac.selected_of(|_| "B")]),
			Mac.busy(|_| Bool.True, []),
			Mac.shortcut([Cmd(K)], |_, m| m),
		],
	)
	View.render(view, {}) == "<scroll opening-height=\"240\"><list><row><image symbol=\"star.fill\" scale=\"large\"></image></row></list><asset-image asset=\"logo.png\" scaling=\"fit\" aria-label=\"Logo\"></asset-image><asset-image asset=\"\" src=\"file:///tmp/a b.png\"></asset-image><dropdown choices=\"A\nB\" value=\"B\"></dropdown><progress indeterminate=\"\" value=\"1\"></progress><shortcut keys=\"cmd+k\"></shortcut></scroll>"
}

# The scroll axes: the words, and a scroll area with an axis and a width.
expect {
	actual = [Mac.scroll_axis_word(Vertical), Mac.scroll_axis_word(Horizontal), Mac.scroll_axis_word(Both)]
	actual == ["vertical", "horizontal", "both"]
}

expect {
	actual = [Mac.columns_word(Fixed(3)), Mac.columns_word(AtLeast(160))]
	actual == ["fixed:3", "at-least:160"]
}

expect {
	view : View({})
	view = Mac.scroll(
		[Mac.axis(Both), Mac.opening_width(480), Mac.opening_height(240)],
		[Mac.image("star.fill", [])],
	)
	View.render(view, {}) == "<scroll axis=\"both\" opening-width=\"480\" opening-height=\"240\"><image symbol=\"star.fill\"></image></scroll>"
}

# --- each_lazy: the table form (WN) ---

LazyModel : { rows : List(Str), shown : Lazy.Shown }

lazy_view : View(LazyModel)
lazy_view =
	Mac.each_lazy(
		[],
		Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }),
		|r| r,
		Lazy.{ initial: 4, on_range: |r, m| { ..m, shown: r } },
		Mac.row([], [View.text_of(|r| r)]),
	)

lazy_start : {} -> TestHost(LazyModel)
lazy_start = |{}| TestHost.start(lazy_view, { rows: (0.U64..<100).iter().map(|i| "r${i.to_str()}").collect(), shown: { start: 0, end: 0, len: 0, pinned: Err(None) } })

lazy_rows : TestHost(LazyModel) -> Str
lazy_rows = |h| {
	parts = TestHost.html(h).split_on("<row>")
	Str.join_with(parts.drop_first(1).map(|p| p.split_on("<").first() ?? ""), " ")
}

## The lazy table form: the list holds only the mounted rows, no gap and no filler; the
## host has no layout, so the places are `[0, initial)`, and a `scroll` moves them.
expect {
	h0 = lazy_start({})
	h1 = TestHost.scroll(h0, "list", 20, 3)
	lazy_rows(h0) == "r0 r1 r2 r3"
		and h0.range("list") == Ok({ start: 0, end: 4, len: 100, pinned: Err(None) })
		and h0.lawful()
		and lazy_rows(h1) == "r20 r21 r22"
		and h1.range("list") == Ok({ start: 20, end: 23, len: 100, pinned: Err(None) })
		and h1.lawful()
		and !(TestHost.html(h1).contains("list-gap"))
}

# The words of the box looks and of `FillAtMost`: the grammar that host/Looks.swift reads.
expect {
	Mac.length_word(FillAtMost(640)) == "fill-at-most:640"
}

expect {
	actual = [
		Mac.border_word(Sides({ color: Separator, width: 2, top: Bool.True, trailing: Bool.True })),
		Mac.shadow_word(NoShadow),
		Mac.shadow_word(Soft),
		Mac.shadow_word(Custom({ color: Blue, radius: 4, x: -1, y: 3, opacity: 0.5 })),
		Mac.material_word(HudWindow),
		Mac.gradient_word(Linear({ from: Blue, to: Adaptive({ light: 0x24404b, dark: 0xf0f0f0 }), angle: 90 })),
	]
	expected = [
		"sides:2 0 0 2:separator",
		"none",
		"drop:8 0 2 0.15:adaptive:000000:000000",
		"drop:4 -1 3 0.5:blue",
		"hud-window",
		"linear:90:blue,adaptive:24404b:f0f0f0",
	]
	actual == expected
}

# The words of `design`, `face` and `tint`: the grammar that host/Looks.swift reads.
expect {
	actual = [
		Mac.design_word(Rounded),
		Mac.design_word(Serif),
		Mac.face_word(System),
		Mac.face_word(Packaged("Inter-Regular")),
	]
	actual == ["rounded", "serif", "system", "packaged:Inter-Regular"]
}

expect {
	view : View({})
	view = Mac.vstack(
		[],
		[
			Mac.button([Mac.tint(Green), Mac.face(Packaged("Inter-Regular")), Mac.design(Rounded)], [View.text("Go")]),
			Mac.checkbox("On", [Mac.tint(Red)]),
		],
	)
	View.render(view, {}) == "<vstack><button tint=\"green\" face=\"packaged:Inter-Regular\" design=\"rounded\">Go</button><checkbox title=\"On\" tint=\"red\"></checkbox></vstack>"
}
