app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import dvui.Dvui

# The focus of a field that is out of the view of its scroll (script off_view.txt, `zig build
# dvui-test-walk -Ddvui`): the scroll shows it, and no more frames are drawn.
Model : { text : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "" }

field : Str -> View(Model)
field = |name| Dvui.text_input([Dvui.id(name), Dvui.a11y(name), Dvui.width(Px(200)), Dvui.value_of(|m| m.text), Dvui.on_input(|text, m| { ..m, text })])

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("off view")],
		[
			Dvui.scroll(
				Both,
				[Dvui.max_width(300), Dvui.max_height(100)],
				[
					Dvui.column(
						[Dvui.width(Px(1200))],
						[
							Dvui.row([], [field("near"), field("b"), field("c"), field("d"), field("right")]),
							Dvui.label([], [Dvui.text("1")]),
							Dvui.label([], [Dvui.text("2")]),
							Dvui.label([], [Dvui.text("3")]),
							Dvui.label([], [Dvui.text("4")]),
							Dvui.label([], [Dvui.text("5")]),
							Dvui.label([], [Dvui.text("6")]),
							field("below"),
						],
					),
				],
			),
		],
	)
