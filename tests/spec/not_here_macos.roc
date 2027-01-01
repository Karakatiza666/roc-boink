app [Model, main] {
	core: "../../packages/core/main.roc",
	pf: platform "../../platforms/macos/main.roc",
}

import core.App
import core.Ctx
import core.Io
import core.Template
import core.View

# tests/spec/not_here.roc on the macOS platform, the same texts.
Model : { answers : Str }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { answers: "" }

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
	View.el(
		"vstack",
		[],
		[
			View.el("text", [Static("id", "answers")], [View.text_of(|m| m.answers)]),
			View.el(
				"button",
				[
					On(
						"click",
						0,
						With(
							|m, _, _, _, ctx| {
								ctx.run!(call!)
								m
							},
						),
					),
				],
				[View.text("Call")],
			),
		],
	)

# An L3 app lowers its view at run time.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
