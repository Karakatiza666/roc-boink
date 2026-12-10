app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, column, label, on_click_with, text, text_of, window]
import core.View
import core.Ctx
import core.Io

# tests/spec/timers.roc in the DVUI vocabulary (docs/BOINK_SPECS.md 6.3, SP3b): "Later"
# counts up 500 ms after the click, and a task node "wait" sleeps for a second while it
# is mounted.
Model : { count : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view =
	window(
		[Dvui.title("Timers")],
		[
			column(
				[],
				[
					button(
						[
							Dvui.id("later"),
							on_click_with(
								|m, ctx| {
									ctx.after!(500, |n| { ..n, count: n.count + 1 })
									m
								},
							),
						],
						[text("Later")],
					),
					label([Dvui.id("count")], [text_of(|m| "count ${m.count.to_str()}")]),
					Dvui.task("wait", |io| io.sleep!(1000)),
				],
			),
		],
	)
