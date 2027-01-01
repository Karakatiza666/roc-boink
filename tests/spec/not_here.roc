app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, text, text_of]
import core.View
import core.Ctx
import core.Io

# The app of tests/spec/specs/not_here.scm: a task calls kinds that the host has no service for.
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
	el(
		"div",
		[],
		[
			el("p", [attr("id", "answers")], [text_of(|m| m.answers)]),
			el(
				"button",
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
	)
