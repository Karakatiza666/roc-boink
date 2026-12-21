app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Asset
import pf.Desktop
import core.View
import core.Ctx
import "../../../examples/dvui/widgets_l3/assets/dot.png" as dot_png : List(U8)

# Accessibility through AccessKit (docs/gpu/DESIGN.md, "Desktop: embedded assets,
# accessibility"): one widget of each kind with its accessible name, read back over
# AT-SPI by tests/dvui/a11y/atspi.py (zig build dvui-test-window -Ddvui). The
# image is an embedded asset with an accessible name.

Model : { clicks : U64, email : Str, remember : Bool, volume : F64, color : Str, tab : Str, size : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	Desktop.add_assets!([dot])
	{ clicks: 0, email: "a@b.c", remember: Bool.True, volume: 40, color: "g", tab: "one", size: "m" }
}

dot : Asset
dot = Asset.from_bytes("dot", dot_png)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("A11y"), Dvui.size(520, 560)],
		[
			Dvui.column(
				[Dvui.pad(12), Dvui.gap(6)],
				[
					Dvui.button([Dvui.id("save"), Dvui.on_click(|m| { ..m, clicks: m.clicks + 1 })], [Dvui.text("Save")]),
					Dvui.label([Dvui.id("clicks")], [Dvui.text_of(|m| "clicked ${m.clicks.to_str()}")]),
					Dvui.button([Dvui.id("close"), Dvui.a11y("Close")], [Dvui.icon(Cross, [])]),
					Dvui.text_input([Dvui.id("email"), Dvui.a11y("Email"), Dvui.autofocus({}), Dvui.value_of(|m| m.email), Dvui.on_input(|v, m| { ..m, email: v })]),
					Dvui.checkbox([Dvui.id("remember"), Dvui.checked_of(|m| m.remember), Dvui.on_toggle(|b, m| { ..m, remember: b })], [Dvui.text("Remember me")]),
					Dvui.slider(0, 100, [Dvui.id("volume"), Dvui.a11y("Volume"), Dvui.number_of(|m| m.volume), Dvui.on_slide(|v, m| { ..m, volume: v })]),
					Dvui.radio_group(
						[Dvui.id("color"), Dvui.a11y("Color"), Dvui.selected_of(|m| m.color), Dvui.on_pick(|k, m| { ..m, color: k })],
						[Dvui.option("r", "Red"), Dvui.option("g", "Green")],
					),
					Dvui.select(
						[Dvui.id("size"), Dvui.a11y("Size"), Dvui.selected_of(|m| m.size), Dvui.on_pick(|k, m| { ..m, size: k })],
						[Dvui.option("s", "Small"), Dvui.option("m", "Medium")],
					),
					Dvui.image(dot, [Dvui.id("logo"), Dvui.a11y("Logo")]),
					Dvui.tabs(
						[Dvui.id("tabs")],
						|m| m.tab,
						|k, m| { ..m, tab: k },
						[
							{ key: "one", title: "First", content: Dvui.label([], [Dvui.text("first page")]) },
							{ key: "two", title: "Second", content: Dvui.label([], [Dvui.text("second page")]) },
						],
					),
				],
			),
			# Opened by the first click of Save (an AT-SPI action in the test); OK closes it.
			Dvui.show(
				|m| m.clicks == 1,
				Dvui.dialog(
					[Dvui.id("dlg"), Dvui.a11y("Notice")],
					[
						Dvui.label([], [Dvui.text("Saved")]),
						Dvui.button([Dvui.id("ok"), Dvui.on_click(|m| { ..m, clicks: m.clicks + 1 })], [Dvui.text("OK")]),
					],
				),
			),
		],
	)
