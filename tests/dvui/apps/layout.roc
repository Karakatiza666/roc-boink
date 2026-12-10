app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Prop
import dvui.Theme
import dvui.Asset
import pf.Desktop
# DVUI's Hack fonts (MIT), compiled into the app. They are in the DVUI package that
# `zig build -Ddvui` fetches into zig-pkg/ (the only builds of this test app).
import "../../../zig-pkg/dvui-0.6.0-dev-AQFJmZgmBAGqbzc6FF8Y97w_IncZTfl3Z1mp13NdLWnb/src/fonts/hack/Hack-Regular.ttf" as hack_regular : List(U8)
import core.View
import core.Ctx

# Props, layout and styling on DVUI (phase 9, docs/gpu/DESIGN.md 4.9): one page per
# container kind and one each for text, styles and bad props, chosen by the nav buttons.
# tests/dvui/scripts/layout.scm compares the border rects of every walked node and
# the style facts with golden files in tests/dvui/goldens/ at a fixed 640x480.
# `font_face` takes an embedded font asset (Hack, compiled into the app).
Model : { page : Str, dark : Bool, clicks : I64, name : Str, secret : Str, level : F64, agree : Bool, bad : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	Desktop.add_assets!([hack])
	{ page: "column", dark: Bool.False, clicks: 0, name: "", secret: "", level: 2, agree: Bool.True, bad: Bool.False }
}

hack : Asset
hack = Asset.from_bytes("hack", hack_regular)

# Seed themes: the roles are derived; `accent` and `card` are app tokens
# (`Token(Custom(..))`), and the dark theme pins two derived roles.
light : Theme
light = { background: 0xfafafa, text: 0x141414, primary: 0x2864dc, extra: [("accent", Token(Primary)), ("card", 0xe8e8f0)] }

dark : Theme
dark = {
	background: 0x1e1e24,
	text: 0xe6e6e6,
	primary: 0xfaa028,
	extra: [("accent", Token(Primary)), ("card", 0x3c3c48)],
	overrides: [(Control, 0x464650), (ControlText, 0xf0f0f0)],
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Layout"), Dvui.size(640, 480), Dvui.min_size(320, 240), Dvui.theme_of(|m| if (m.dark) dark else light), Dvui.font_face("Hack", hack)],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.width(Fill), Dvui.height(Fill), Dvui.pad(4), Dvui.gap(4)],
				[
					Dvui.row(
						[Dvui.id("nav"), Dvui.gap(2)],
						[
							nav("column"),
							nav("row"),
							nav("flow"),
							nav("stack"),
							nav("grid"),
							nav("text"),
							nav("style"),
							nav("bad"),
						],
					),
					Dvui.separator({}),
					Dvui.switch(
						|m| m.page,
						|p|
							match p {
								"column" => column_page
								"row" => row_page
								"flow" => flow_page
								"stack" => stack_page
								"grid" => grid_page
								"text" => text_page
								"style" => style_page
								_ => bad_page
							},
					),
				],
			),
		],
	)

nav : Str -> View(Model)
nav = |name| Dvui.button([Dvui.id("go_${name}"), Dvui.pad_xy(4, 2), Dvui.on_click(|m| { ..m, page: name })], [Dvui.text(name)])

## A fixed-size colored box with a label.
cell : Str, U32, U32 -> View(Model)
cell = |name, w, h| Dvui.label([Dvui.id(name), Dvui.width(Px(w)), Dvui.height(Px(h)), Dvui.bg(Token(Custom("card")))], [Dvui.text(name)])

column_page : View(Model)
column_page =
	Dvui.column(
		[Dvui.id("col"), Dvui.pad(8), Dvui.gap(6), Dvui.border(2, Rgb(0, 0, 0)), Dvui.width(Fill)],
		[
			# Border-box: 200 x 30 including pad 4 and border 1.
			Dvui.label([Dvui.id("bb"), Dvui.width(Px(200)), Dvui.height(Px(30)), Dvui.pad(4), Dvui.border(1, Rgb(0, 0, 255))], [Dvui.text("border box")]),
			Dvui.row([Dvui.id("fillrow"), Dvui.width(Fill), Dvui.height(Px(20)), Dvui.bg(Rgb(220, 240, 220))], []),
			Dvui.label([Dvui.id("end"), Dvui.align_self(End)], [Dvui.text("align_self End")]),
			Dvui.label([Dvui.id("stretch"), Dvui.align_self(Stretch), Dvui.bg(Rgb(240, 220, 220))], [Dvui.text("stretch")]),
			Dvui.column(
				[Dvui.id("centered"), Dvui.align(Center), Dvui.width(Px(300)), Dvui.bg(Rgb(230, 230, 230))],
				[cell("c1", 60, 16), cell("c2", 100, 16)],
			),
			Dvui.label([Dvui.id("minw"), Dvui.min_width(150), Dvui.min_height(24)], [Dvui.text("min")]),
			Dvui.label([Dvui.id("maxw"), Dvui.max_width(60), Dvui.max_height(14)], [Dvui.text("a long text over its max width")]),
			Dvui.label([Dvui.id("padeach"), Dvui.pad_each(1, 2, 3, 4)], [Dvui.text("pad_each")]),
			Dvui.row([Dvui.id("spaced"), Dvui.width(Px(200))], [cell("s1", 30, 12), Dvui.spacer({}), cell("s2", 30, 12)]),
		],
	)

row_page : View(Model)
row_page =
	Dvui.column(
		[Dvui.id("rows"), Dvui.gap(4), Dvui.width(Fill)],
		[
			justified("j_start", Start),
			justified("j_center", Center),
			justified("j_end", End),
			justified("j_between", Between),
			justified("j_evenly", Evenly),
			# Equal shares with a gap: every child gets the same content width.
			Dvui.row([Dvui.id("eq"), Dvui.equal({}), Dvui.gap(10), Dvui.width(Px(400))], [cell("e1", 20, 16), cell("e2", 40, 16), cell("e3", 20, 16)]),
			# A Fill child takes the free space (justify has no effect then).
			Dvui.row(
				[Dvui.id("fillchild"), Dvui.gap(4), Dvui.width(Px(400)), Dvui.justify(Center), Dvui.align(Stretch), Dvui.height(Px(40))],
				[cell("f1", 50, 16), Dvui.label([Dvui.id("f2"), Dvui.width(Fill), Dvui.bg(Rgb(200, 220, 255))], [Dvui.text("fill")]), cell("f3", 50, 16)],
			),
			Dvui.row([Dvui.id("aligned"), Dvui.gap(4), Dvui.align(End), Dvui.height(Px(40))], [cell("a1", 30, 10), cell("a2", 30, 30), Dvui.label([Dvui.id("a3"), Dvui.align_self(Center)], [Dvui.text("mid")])]),
		],
	)

justified : Str, Dvui.Justify -> View(Model)
justified = |name, j| Dvui.row([Dvui.id(name), Dvui.justify(j), Dvui.gap(4), Dvui.width(Px(400)), Dvui.bg(Rgb(240, 240, 240))], [cell("${name}_1", 40, 14), cell("${name}_2", 60, 14), cell("${name}_3", 40, 14)])

flow_page : View(Model)
flow_page =
	Dvui.column(
		[Dvui.id("flows"), Dvui.gap(8)],
		[
			Dvui.flow(
				[Dvui.id("flow1"), Dvui.gap(4), Dvui.width(Px(300)), Dvui.bg(Rgb(240, 240, 240))],
				[cell("w1", 60, 20), cell("w2", 80, 20), cell("w3", 60, 20), cell("w4", 90, 24), cell("w5", 60, 20), cell("w6", 120, 20)],
			),
			Dvui.flow(
				[Dvui.id("flow2"), Dvui.justify(Center), Dvui.width(Px(300)), Dvui.bg(Rgb(240, 240, 240))],
				[cell("x1", 100, 20), cell("x2", 100, 20), cell("x3", 100, 20)],
			),
		],
	)

stack_page : View(Model)
stack_page =
	Dvui.stack(
		[Dvui.id("stack"), Dvui.width(Px(300)), Dvui.height(Px(200)), Dvui.bg(Rgb(240, 240, 240)), Dvui.pad(10)],
		[
			Dvui.label([Dvui.id("under"), Dvui.width(Fill), Dvui.height(Fill), Dvui.bg(Rgb(220, 220, 250))], []),
			anchored("tl", TopLeft),
			anchored("t", Top),
			anchored("tr", TopRight),
			anchored("l", Left),
			anchored("c", Center),
			anchored("r", Right),
			anchored("bl", BottomLeft),
			anchored("b", Bottom),
			anchored("br", BottomRight),
		],
	)

anchored : Str, Dvui.Anchor -> View(Model)
anchored = |name, a| Dvui.label([Dvui.id(name), Dvui.anchor(a), Dvui.width(Px(40)), Dvui.height(Px(20)), Dvui.bg(Token(Custom("card")))], [Dvui.text(name)])

grid_page : View(Model)
grid_page =
	Dvui.column(
		[Dvui.id("grids"), Dvui.gap(8)],
		[
			Dvui.grid(
				3,
				[Dvui.id("grid"), Dvui.gap(4), Dvui.width(Px(400)), Dvui.bg(Rgb(240, 240, 240))],
				[cell("g1", 40, 20), cell("g2", 60, 20), cell("g3", 40, 30), cell("g4", 40, 20), cell("g5", 40, 20), cell("g6", 40, 20), cell("g7", 40, 20)],
			),
			Dvui.grid(2, [Dvui.id("grid2"), Dvui.align(Center)], [cell("h1", 80, 20), cell("h2", 40, 10)]),
		],
	)

text_page : View(Model)
text_page =
	Dvui.column(
		[Dvui.id("texts"), Dvui.gap(2), Dvui.fg(Rgb(10, 60, 10)), Dvui.font_size(12)],
		[
			Dvui.label([Dvui.id("inherit")], [Dvui.text("inherits fg and size 12")]),
			Dvui.label([Dvui.id("big"), Dvui.font_size(20), Dvui.weight(Bold)], [Dvui.text("big bold")]),
			Dvui.column(
				[Dvui.id("boldbox"), Dvui.weight(Bold)],
				[
					Dvui.label([Dvui.id("bold_in")], [Dvui.text("bold inherited")]),
					Dvui.label([Dvui.id("regular"), Dvui.weight(Regular)], [Dvui.text("regular again")]),
				],
			),
			Dvui.label([Dvui.id("italic"), Dvui.italic({})], [Dvui.text("italic")]),
			Dvui.label([Dvui.id("mono"), Dvui.font("Vera Sans Mono")], [Dvui.text("monospace iiii")]),
			Dvui.label([Dvui.id("hack"), Dvui.font("Hack")], [Dvui.text("font_face Hack iiii")]),
			Dvui.label([Dvui.id("clip"), Dvui.wrap(Clip), Dvui.width(Px(80))], [Dvui.text("clipped text that is long")]),
			Dvui.label([Dvui.id("ellipsis"), Dvui.wrap(Ellipsis), Dvui.width(Px(80))], [Dvui.text("ellipsized text that is long")]),
			Dvui.label([Dvui.id("words"), Dvui.wrap(Words), Dvui.width(Px(120))], [Dvui.text("words wrap at spaces into several lines here")]),
			Dvui.label([Dvui.id("select"), Dvui.selectable({}), Dvui.fg(Token(Primary))], [Dvui.text("selectable "), Dvui.text_of(|m| m.page)]),
		],
	)

style_page : View(Model)
style_page =
	Dvui.column(
		[Dvui.id("styles"), Dvui.gap(6), Dvui.pad(6)],
		[
			Dvui.row(
				[Dvui.id("bar"), Dvui.gap(6), Dvui.align(Center)],
				[
					Dvui.button([Dvui.id("theme"), Dvui.on_click(|m| { ..m, dark: !m.dark }), Dvui.hover(Dvui.bg(Token(Custom("accent")))), Dvui.pressed(Dvui.fg(Rgb(255, 255, 255))), Dvui.focused(Dvui.border(2, Token(Primary))), Dvui.tooltip("switch the theme")], [Dvui.text("theme")]),
					Dvui.label([Dvui.id("mode"), Dvui.tooltip_of(|m| if (m.dark) "dark" else "light")], [Dvui.text_of(|m| if (m.dark) "dark" else "light")]),
				],
			),
			Dvui.row(
				[Dvui.id("card"), Dvui.pad(8), Dvui.gap(8), Dvui.bg(Token(Custom("card"))), Dvui.fg(Token(Text)), Dvui.border(1, Token(Primary)), Dvui.radius(6), Dvui.shadow(2, 3, 4, Rgba(0, 0, 0, 80))],
				[
					Dvui.label([Dvui.id("on_card")], [Dvui.text("token card")]),
					Dvui.label([Dvui.id("rgb"), Dvui.bg(Rgb(255, 230, 200)), Dvui.fg(Rgba(120, 40, 0, 255)), Dvui.class("tag")], [Dvui.text("rgb")]),
				],
			),
			Dvui.row(
				[
					Dvui.id("clickable"),
					Dvui.pad(6),
					Dvui.bg(Rgb(230, 230, 230)),
					Dvui.hover(Dvui.bg(Rgb(200, 220, 255))),
					Dvui.hover(Dvui.border(1, Rgb(0, 0, 200))),
					Dvui.pressed(Dvui.bg(Rgb(150, 180, 255))),
					Dvui.focused(Dvui.bg(Rgb(255, 255, 200))),
					Dvui.on_click(|m| { ..m, clicks: m.clicks + 1 }),
				],
				[Dvui.label([Dvui.id("clicks")], [Dvui.text_of(|m| "clicks ${m.clicks.to_str()}")])],
			),
			Dvui.column(
				[Dvui.id("half"), Dvui.opacity(50), Dvui.bg(Rgb(0, 0, 0))],
				[Dvui.label([Dvui.id("half_text"), Dvui.fg(Rgb(255, 255, 255))], [Dvui.text("opacity 50")])],
			),
			Dvui.column(
				[Dvui.id("form"), Dvui.gap(4), Dvui.focused(Dvui.bg(Rgb(255, 250, 220)))],
				[
					Dvui.text_input([Dvui.id("name"), Dvui.placeholder("name"), Dvui.autofocus({}), Dvui.tab_index(1), Dvui.width(Px(200)), Dvui.focused(Dvui.border(2, Rgb(0, 120, 0))), Dvui.value_of(|m| m.name), Dvui.on_input(|v, m| { ..m, name: v })]),
					Dvui.text_input([Dvui.id("secret"), Dvui.password({}), Dvui.no_tab({}), Dvui.width(Px(200)), Dvui.value_of(|m| m.secret), Dvui.on_input(|v, m| { ..m, secret: v })]),
					Dvui.slider(0, 10, [Dvui.id("level"), Dvui.step(1), Dvui.width(Px(200)), Dvui.hover(Dvui.bg(Rgb(255, 0, 0))), Dvui.number_of(|m| m.level), Dvui.on_slide(|v, m| { ..m, level: v })]),
					Dvui.checkbox([Dvui.id("agree"), Dvui.disabled_of(|_| Bool.True), Dvui.checked_of(|m| m.agree), Dvui.on_toggle(|b, m| { ..m, agree: b })], [Dvui.text("disabled, grayed")]),
				],
			),
		],
	)

# Props the host cannot use: each is one check line when the page mounts. The typed
# `Dvui` functions reject the first and third at compile time (`hover` takes only a
# color), so they are written as raw props here.
bad_page : View(Model)
bad_page =
	Dvui.column(
		[Dvui.id("bads")],
		[
			Dvui.label([Dvui.id("b1"), Prop.static("hover:pad", "2")], [Dvui.text("hover:pad")]),
			Dvui.label([Dvui.id("b2"), Dvui.opacity(150)], [Dvui.text("opacity 150")]),
			Dvui.label([Dvui.id("b3"), Prop.static("pressed:width", "3")], [Dvui.text("pressed:width")]),
			Dvui.label([Dvui.id("b4"), Dvui.font("")], [Dvui.text("empty font")]),
		],
	)
