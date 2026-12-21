app [Model, main] {
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, label, on_click, row, text, text_of, window]
import core.View
import core.Ctx

# The counter of examples/counter_l3/app.roc in the DVUI vocabulary, for its spec
# (specs/counter.scm on the dvui runner, docs/BOINK_SPECS.md 6.2): the same
# order (+, the count, -), so the row's text is the div's text on the web.
Model : { count : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view =
	window(
		[Dvui.title("Counter")],
		[
			row(
				[],
				[
					button([Dvui.id("increment"), on_click(|m| { count: m.count + 1 })], [text("+")]),
					label([], [text_of(|m| m.count.to_str())]),
					button([Dvui.id("decrement"), on_click(|m| { count: m.count - 1 })], [text("-")]),
				],
			),
		],
	)
