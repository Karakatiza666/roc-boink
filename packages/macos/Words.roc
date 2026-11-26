# From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)

## The look types of the `ui-*` elements and their `*_word` encoders, from
## upstream `platform/Ui.roc`. Each encoder writes one attribute value in the
## grammar that the Swift views (`platforms/macos/host/Views.swift`) read.
## `platforms/macos/UPSTREAM.md` lists what was taken and what was left out.
Words := [].{

	## A side of an element's frame. `Auto` is its natural size; `Fill` takes
	## the room its stack offers on that side (`FillAtLeast(n)` too, but never
	## less than `n` points); the others bound it, in points.
	Length : [Auto, Fill, FillAtLeast(U32), Fixed(U32), AtLeast(U32), AtMost(U32), Between({ min : U32, max : U32 })]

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
	Design : [Proportional, MonospacedDigits, Monospaced]

	## What text does when it does not fit its width.
	TextOverflow : [Clip, TruncateHead, TruncateMiddle, TruncateTail, Wrap, WrapUpTo(U32)]

	## How lines of text sit in their frame. `Natural` follows the language.
	TextAlign : [Natural, Leading, Center, Trailing, Justified]

	## A colour. The named ones are AppKit's semantic colours, which follow
	## light and dark mode, increased contrast and the user's accent colour.
	## `Adaptive` is the escape hatch: a `0xRRGGBB` for light windows and one
	## for dark ones, so a chosen colour is never wrong in either.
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

	## The line around a box: none, solid or dashed, in points.
	Border : [NoBorder, Line({ color : Color, width : U32 }), Dashed({ color : Color, width : U32 })]

	## An SF Symbol's scale relative to its text style.
	SymbolScale : [Small, Medium, Large]

	## How an image fits a frame of another shape: `Fit` shows all of it,
	## `Fill` covers the frame and crops what overflows, `Stretch` distorts
	## it to the frame, and `Original` draws it at its own size, centred and
	## clipped.
	ImageScaling : [Fit, Fill, Stretch, Original]

	# --- Encoders ---

	bool_word : Bool -> Str
	bool_word = |on| if (on) "true" else "false"

	length_word : Words.Length -> Str
	length_word = |length|
		match length {
			Auto => "auto"
			Fill => "fill"
			FillAtLeast(points) => "fill-at-least:${points.to_str()}"
			Fixed(points) => "fixed:${points.to_str()}"
			AtLeast(points) => "at-least:${points.to_str()}"
			AtMost(points) => "at-most:${points.to_str()}"
			Between({ min, max }) => "between:${min.to_str()}:${max.to_str()}"
		}

	squeeze_word : Words.Squeeze -> Str
	squeeze_word = |squeeze|
		match squeeze {
			Standard => "standard"
			Yield => "yield"
			Resist => "resist"
		}

	## Top, leading, bottom and trailing, in points.
	insets_word : Words.Insets -> Str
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

	horizontal_align_word : Words.HorizontalAlign -> Str
	horizontal_align_word = |align|
		match align {
			Leading => "leading"
			Center => "center"
			Trailing => "trailing"
			Fill => "fill"
		}

	vertical_align_word : Words.VerticalAlign -> Str
	vertical_align_word = |align|
		match align {
			Top => "top"
			Center => "center"
			Bottom => "bottom"
			FirstBaseline => "first-baseline"
			Fill => "fill"
		}

	distribution_word : Words.Distribution -> Str
	distribution_word = |distribution|
		match distribution {
			Gravity => "gravity"
			Fill => "fill"
			FillEqually => "fill-equally"
			FillProportionally => "fill-proportionally"
			EqualSpacing => "equal-spacing"
			EqualCentering => "equal-centering"
		}

	text_style_word : Words.TextStyle -> Str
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

	font_size_word : Words.FontSize -> Str
	font_size_word = |size|
		match size {
			Standard => "standard"
			Fixed(points) => points.to_str()
		}

	weight_word : Words.Weight -> Str
	weight_word = |weight|
		match weight {
			Standard => "standard"
			Light => "light"
			Regular => "regular"
			Medium => "medium"
			Semibold => "semibold"
			Bold => "bold"
			Heavy => "heavy"
		}

	design_word : Words.Design -> Str
	design_word = |design|
		match design {
			Proportional => "proportional"
			MonospacedDigits => "monospaced-digits"
			Monospaced => "monospaced"
		}

	overflow_word : Words.TextOverflow -> Str
	overflow_word = |overflow|
		match overflow {
			Clip => "clip"
			TruncateHead => "truncate-head"
			TruncateMiddle => "truncate-middle"
			TruncateTail => "truncate-tail"
			Wrap => "wrap"
			WrapUpTo(lines) => "wrap:${lines.to_str()}"
		}

	text_align_word : Words.TextAlign -> Str
	text_align_word = |align|
		match align {
			Natural => "natural"
			Leading => "leading"
			Center => "center"
			Trailing => "trailing"
			Justified => "justified"
		}

	color_word : Words.Color -> Str
	color_word = |color|
		match color {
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
			Adaptive({ light, dark }) => "adaptive:${Words.hex6(light)}:${Words.hex6(dark)}"
		}

	## Six lowercase hexadecimal digits; a value above 0xffffff keeps its low 24 bits.
	hex6 : U32 -> Str
	hex6 = |value| {
		digits = "0123456789abcdef".to_utf8()
		nibbles = [0x100000.U32, 0x10000, 0x1000, 0x100, 0x10, 1].map(|place| ((value // place) % 16).to_u64())
		Str.from_utf8(nibbles.map(|n| digits.get(n) ?? '0')) ?? crash "Words.hex6: hex digits are UTF-8"
	}

	control_size_word : Words.ControlSize -> Str
	control_size_word = |size|
		match size {
			Mini => "mini"
			Small => "small"
			Regular => "regular"
			Large => "large"
		}

	bezel_word : Words.Bezel -> Str
	bezel_word = |bezel|
		match bezel {
			Push => "push"
			FlexiblePush => "flexible-push"
			Toolbar => "toolbar"
			AccessoryBar => "accessory-bar"
			Badge => "badge"
			Circular => "circular"
			SmallSquare => "small-square"
			Borderless => "borderless"
		}

	role_word : Words.ButtonRole -> Str
	role_word = |role|
		match role {
			Normal => "normal"
			Default => "default"
			Cancel => "cancel"
			Destructive => "destructive"
		}

	icon_word : Words.Icon -> Str
	icon_word = |icon|
		match icon {
			NoIcon => "none"
			Symbol(name) => "symbol:${name}"
		}

	title_display_word : Words.TitleDisplay -> Str
	title_display_word = |display|
		match display {
			Visible => "visible"
			Hidden => "hidden"
		}

	border_word : Words.Border -> Str
	border_word = |border|
		match border {
			NoBorder => "none"
			Line({ color, width }) => "line:${width.to_str()}:${Words.color_word(color)}"
			Dashed({ color, width }) => "dashed:${width.to_str()}:${Words.color_word(color)}"
		}

	symbol_scale_word : Words.SymbolScale -> Str
	symbol_scale_word = |scale|
		match scale {
			Small => "small"
			Medium => "medium"
			Large => "large"
		}

	image_scaling_word : Words.ImageScaling -> Str
	image_scaling_word = |scaling|
		match scaling {
			Fit => "fit"
			Fill => "fill"
			Stretch => "stretch"
			Original => "original"
		}
}

## Image scalings in their grammar.
expect {
	cases : List(Words.ImageScaling)
	cases = [Fit, Fill, Stretch, Original]
	Str.join_with(cases.map(Words.image_scaling_word), " ") == "fit fill stretch original"
}

## Every `Length` reaches the host in its grammar.
expect {
	cases : List(Words.Length)
	cases = [Auto, Fill, FillAtLeast(240), Fixed(36), AtLeast(220), AtMost(400), Between({ min: 80, max: 200 })]
	actual = Str.join_with(cases.map(Words.length_word), "\n")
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
	cases : List(Words.Insets)
	cases = [Zero, All(12), Axes({ horizontal: 8, vertical: 2 }), Each({ top: 4 }), Each({ leading: 1, trailing: 3 })]
	actual = Str.join_with(cases.map(Words.insets_word), "\n")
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
	cases : List(Words.Color)
	cases = [Label, SecondaryLabel, SelectedContentBackground, Red, Clear, Adaptive({ light: 0x24404b, dark: 0xF0F0F0 }), Adaptive({ light: 0, dark: 0x0a0b0c })]
	actual = Str.join_with(cases.map(Words.color_word), "\n")
	expected =
		\\label
		\\secondary-label
		\\selected-content-background
		\\red
		\\clear
		\\adaptive:24404b:f0f0f0
		\\adaptive:000000:0a0b0c
	actual == expected
}

## Text styles, sizes, borders and icons in their grammar.
expect {
	actual =
		\\${Words.text_style_word(LargeTitle)} ${Words.text_style_word(Caption2)} ${Words.text_style_word(Title1)}
		\\${Words.font_size_word(Standard)} ${Words.font_size_word(Fixed(36))}
		\\${Words.overflow_word(WrapUpTo(2))} ${Words.overflow_word(TruncateMiddle)}
		\\${Words.border_word(NoBorder)} ${Words.border_word(Line({ color: Separator, width: 1 }))} ${Words.border_word(Dashed({ color: Accent, width: 2 }))}
		\\${Words.icon_word(NoIcon)} ${Words.icon_word(Symbol("trash"))}
		\\${Words.distribution_word(FillEqually)} ${Words.vertical_align_word(FirstBaseline)} ${Words.bezel_word(AccessoryBar)}
	expected =
		\\large-title caption2 title1
		\\standard 36
		\\wrap:2 truncate-middle
		\\none line:1:separator dashed:2:accent
		\\none symbol:trash
		\\fill-equally first-baseline accessory-bar
	actual == expected
}
