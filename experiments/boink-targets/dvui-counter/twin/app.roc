app [Model, main] {
	pf: platform "../../../../platforms/dvui/main.roc",
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, checkbox, column, label, on_click, on_toggle, checked_of, text, text_of, window]
import core.View
import core.Ctx

# T1 twin: the same view as ../Counter.boink, written with Dvui.roc (the size reference).
Model : { count : I64, fast : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0, fast: Bool.False }

view : View(Model)
view =
	window(
		[Dvui.title("Counter"), Dvui.size(320, 200)],
		[
			column(
				[Dvui.pad(16), Dvui.gap(8), Dvui.align(Center)],
				[
					button([Dvui.id("dec"), on_click(|m| { ..m, count: m.count - 1 })], [text("-")]),
					label([Dvui.font_size(24), Dvui.weight(Bold)], [text_of(|m| m.count.to_str())]),
					button([Dvui.id("inc"), on_click(|m| { ..m, count: m.count + 1 })], [text("+")]),
					checkbox([Dvui.id("fast"), checked_of(|m| m.fast), on_toggle(|b, m| { ..m, fast: b })], [text("fast")]),
				],
			),
		],
	)
