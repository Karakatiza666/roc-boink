app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, label, on_click, row, text, text_of, window]
import core.View
import core.Ctx

# The smallest desktop app: one hole, two handlers (`zig build dvui-smoke`).
Model : { count : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view =
	window(
		[Dvui.title("Counter"), Dvui.size(320, 200)],
		[
			row(
				[Dvui.pad(16), Dvui.gap(8), Dvui.align(Center)],
				[
					button([Dvui.id("dec"), on_click(|m| { count: m.count - 1 })], [text("-")]),
					label([Dvui.font_size(24), Dvui.weight(Bold)], [text_of(|m| m.count.to_str())]),
					button([Dvui.id("inc"), on_click(|m| { count: m.count + 1 })], [text("+")]),
				],
			),
		],
	)
