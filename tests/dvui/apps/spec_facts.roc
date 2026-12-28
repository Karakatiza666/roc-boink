app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.Ctx
import core.Facts
import core.View
import dvui.Dvui exposing [button, column, label, on_click_with, text, text_of, window]

# The facts of the host (tests/dvui/specs/facts.scm), and the answer to a wire kind that it does
# not have yet.
Model : { log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: "" }

yes_no : Bool -> Str
yes_no = |b| if (b) "yes" else "no"

view : View(Model)
view =
	window(
		[Dvui.title("Facts")],
		[
			column(
				[],
				[
					button(
						[
							Dvui.id("read"),
							on_click_with(
								|m, ctx| {
									ctx.run!(
										|io| {
											f = Facts.read!(io)
											later = io.op!(143, 0, "", [])
											io.write!(|n| { ..n, log: "cores ${yes_no(f.can(Cores))} lock ${yes_no(f.can(PointerLock))} audio ${yes_no(f.can(Audio))}; 143 is ${later.status.to_str()}" })
											Ok({})
										},
									)
									m
								},
							),
						],
						[text("Read")],
					),
					label([Dvui.id("log")], [text_of(|m| m.log)]),
				],
			),
		],
	)
