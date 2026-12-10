app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [column, label, text_of, window]
import core.Ctx
import core.View

# tests/spec/focus/app.roc in the DVUI vocabulary (FS1, tests/spec/specs/focus.scm): two
# fields with `on_focus` and a log of the counts.
Model : { first_in : U64, first_out : U64, second_in : U64, second_out : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { first_in: 0, first_out: 0, second_in: 0, second_out: 0 }

log : Model -> Str
log = |m| "first in ${m.first_in.to_str()}, first out ${m.first_out.to_str()}, second in ${m.second_in.to_str()}, second out ${m.second_out.to_str()}"

view : View(Model)
view =
	window(
		[Dvui.title("Focus")],
		[
			column(
				[],
				[
					Dvui.text_input([Dvui.id("first"), Dvui.a11y("First"), Dvui.on_focus(|b, m| if (b) { ..m, first_in: m.first_in + 1 } else { ..m, first_out: m.first_out + 1 })]),
					Dvui.text_input([Dvui.id("second"), Dvui.a11y("Second"), Dvui.on_focus(|b, m| if (b) { ..m, second_in: m.second_in + 1 } else { ..m, second_out: m.second_out + 1 })]),
					label([Dvui.id("log")], [text_of(log)]),
				],
			),
		],
	)
