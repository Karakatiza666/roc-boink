app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]
import ReadbackPage

# tests/spec/specs/gpu_readback.scm on DVUI (ReadbackPage.roc).
Model : ReadbackPage.Model

main = App.{ init!, view, game: ReadbackPage.game }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| ReadbackPage.init!(args, ctx)

# DVUI's tags; the ids, handlers and holes of the web view.
view : View(Model)
view =
	el(
		"column",
		[],
		[
			el(
				"button",
				[
					attr("id", "start"),
					on_click_with(
						|m, ctx| {
							ctx.run!(ReadbackPage.start!)
							m
						},
					),
				],
				[text("start")],
			),
			el("label", [attr("id", "log")], [text_of(|m| m.shown)]),
		],
	)
