app [Model, main] {
	core: "../../packages/core/main.roc",
	pf: platform "../../platforms/macos/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View

# The spec steps of the recording test host (tests/spec/specs/host_steps.scm): each button
# asks a system `Io` kind that has no service yet, and the text shows the answer.
Model : { said : Str, scheme : Str }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { said: "-", scheme: "-" }

view : View(Model)
view =
	View.el(
		"vstack",
		[],
		[
			Sub("media", "prefers-color-scheme\ndark\nlight", On("media", 0, Pure(|m, _, _, data| { ..m, scheme: data }))),
			View.el("text", [], [View.text_of(|m| m.said)]),
			View.el("text", [], [View.text_of(|m| m.scheme)]),
			ask_button("Ask", 181, "hello"),
			ask_button("Hold", 180, "wait"),
		],
	)

## A button that asks kind `kind` under one key, so a second click cancels the first.
ask_button : Str, U32, Str -> View(Model)
ask_button = |name, kind, text|
	View.el(
		"button",
		[
			On(
				"click",
				0,
				With(
					|m, _, _, _, ctx| {
						ctx.latest!(
							"ask",
							|io| {
								answer = io.op!(kind, 0, text, [])
								io.write!(|now| { ..now, said: "${answer.status.to_str()} ${answer.text}" })
								Ok({})
							},
						)
						m
					},
				),
			),
		],
		[View.text(name)],
	)

# An L3 app lowers its view at run time.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
