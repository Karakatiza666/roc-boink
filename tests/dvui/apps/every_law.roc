app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import dvui.Dvui

# `every` ticks in a run with no check (tests/dvui/window/every-law.sh). Each tick calls the
# handler once and then the label once; a render of the whole view (the render law) calls the
# label again.
Model : { ticks : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { ticks: 0 }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("every")],
		[
			Dvui.column(
				[],
				[
					Dvui.every(50, |_, m| {
						dbg "tick"
						{ ..m, ticks: m.ticks + 1 }
					}),
					Dvui.label([], [Dvui.text_of(|m| {
						dbg "label"
						m.ticks.to_str()
					})]),
				],
			),
		],
	)
