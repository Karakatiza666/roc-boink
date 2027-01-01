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

# tests/spec/not_here.roc in the DVUI vocabulary, the same ids and texts.
Model : { answers : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { answers: "" }

# A desktop (189), a media (179) and a last (245) kind that no host has, a file kind (39) inside the
# range of the file kinds, and the tape (241), which only a page with the recorder has.
call! : Io(Model) => Try({}, [Canceled])
call! = |io| {
	var $answers = []
	for kind in [189, 179, 245, 39, 241] {
		$answers = $answers.append("${kind.to_str()}:${io.op!(kind, 0, "", []).status.to_str()}")
	}
	answers = $answers
	io.write!(|_| { answers: Str.join_with(answers, " ") })
	Ok({})
}

view : View(Model)
view =
	window(
		[Dvui.title("Not here")],
		[
			column(
				[],
				[
					label([Dvui.id("answers")], [text_of(|m| m.answers)]),
					button(
						[
							on_click_with(
								|m, ctx| {
									ctx.run!(call!)
									m
								},
							),
						],
						[text("Call")],
					),
				],
			),
		],
	)
