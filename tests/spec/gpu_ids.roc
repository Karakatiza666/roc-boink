app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]
import IdsPage

# tests/spec/specs/gpu_ids.scm on web and Blitz (IdsPage.roc).
Model : IdsPage.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| IdsPage.init!(args, ctx)

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el(
				"button",
				[
					attr("id", "make"),
					on_click_with(
						|m, ctx| {
							ctx.run!(IdsPage.make!)
							m
						},
					),
				],
				[text("make")],
			),
			el("canvas", [attr("data-gpu", "board")], []),
			el("p", [attr("id", "log")], [text_of(IdsPage.log)]),
		],
	)
