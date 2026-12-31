app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.Lazy
import core.View
import dvui.Dvui

# A lazy list with a row above and below it and text inputs in its rows (script lazy_inputs.txt, `zig build
# dvui-test-walk -Ddvui`): once the rows are measured, no more frames are drawn.
Model : { rows : List(U64) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { rows: (0.U64..<200).iter().collect() }

field : Str -> View(U64)
field = |name| Dvui.text_input([Dvui.a11y(name), Dvui.value_of(|n| n.to_str()), Dvui.on_input(|_, n| n)])

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("lazy inputs")],
		[
			Dvui.column(
				[],
				[
					Dvui.label([Dvui.id("first")], [Dvui.text("rows")]),
					Dvui.scroll(
						Vertical,
						[Dvui.id("sheet"), Dvui.max_height(200)],
						[
							Dvui.column(
								[],
								[
									Dvui.label([], [Dvui.text("head")]),
									Dvui.each_lazy(
										{ get: |m| m.rows, over: |m, f| { ..m, rows: f(m.rows) } },
										|n| n.to_str(),
										Lazy.{},
										Dvui.row([], [Dvui.label([], [Dvui.text_of(|n| n.to_str())]), field("a"), field("b")]),
									),
									Dvui.label([], [Dvui.text("foot")]),
								],
							),
						],
					),
				],
			),
		],
	)
