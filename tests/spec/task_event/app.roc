app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, on_with, text, text_of]
import core.View
import core.Ctx

# The app of tests/spec/specs/task_event.scm: a handler of an event with the name "task", which is
# also the kind of a task node. The check of a capture must not read the name. A template cannot
# name this event, so the app is written by hand. The handler captures a part of the model on
# purpose: do not copy this pattern.
Model : { url : Str, n : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { url: "/feed/a", n: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			# The url is made at run time: constant data has no refcount, and the check skips it.
			el("button", [attr("id", "long"), on_click(|m| { ..m, url: "${m.url}-long-address" })], [text("long")]),
			# Wrong: the reply holds the url of the model.
			el(
				"button",
				[
					attr("id", "go"),
					on_with(
						"task",
						|_, m, ctx| {
							url = m.url
							ctx.after!(600_000, |s| { ..s, url })
							m
						},
					),
				],
				[text("go")],
			),
			el("button", [attr("id", "bump"), on_click(|m| { ..m, n: m.n + 1 })], [text("bump")]),
			el("p", [attr("id", "n")], [text_of(|m| m.n.to_str())]),
		],
	)
