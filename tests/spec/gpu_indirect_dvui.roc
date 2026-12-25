app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, text_of]
import IndirectPage
import RenderPage

# tests/spec/specs/gpu_indirect.scm on DVUI (IndirectPage.roc).
Model : IndirectPage.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| IndirectPage.init!(args, ctx)

# DVUI's tags; the ids and handlers of the web view.
view : View(Model)
view =
	el(
		"column",
		[],
		[
			RenderPage.button(
				"indirect",
				|m, ctx| {
					ctx.run!(|io| RenderPage.group!(io, IndirectPage.indirect!))
					m
				},
			),
			RenderPage.button(
				"errors",
				|m, ctx| {
					ctx.run!(|io| RenderPage.group!(io, IndirectPage.errors!))
					m
				},
			),
			el("label", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, " | "))]),
		],
	)
