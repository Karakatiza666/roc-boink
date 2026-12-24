app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, text_of]
import RenderPage

# tests/spec/specs/gpu_render.scm on DVUI (RenderPage.roc).
Model : RenderPage.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| RenderPage.init!(args, ctx)

# DVUI's tags; the ids, handlers and holes of the web view.
view : View(Model)
view =
	el(
		"column",
		[],
		[
			RenderPage.button(
				"draw",
				|m, ctx| {
					ctx.run!(|io| RenderPage.group!(io, RenderPage.draw!))
					m
				},
			),
			RenderPage.button(
				"errors",
				|m, ctx| {
					ctx.run!(|io| RenderPage.group!(io, RenderPage.errors!))
					m
				},
			),
			RenderPage.button(
				"surface",
				|m, ctx| {
					ctx.run!(|io| RenderPage.group!(io, RenderPage.surface!))
					m
				},
			),
			RenderPage.button(
				"paint",
				|m, ctx| {
					ctx.run!(|io| RenderPage.group!(io, RenderPage.paint!))
					m
				},
			),
			RenderPage.button("wider", |m, _| { ..m, wide: Bool.True }),
			el("canvas", [attr("data-gpu", "board")], []),
			el("canvas", [attr("data-gpu", "pic")], []),
			el("label", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, " | "))]),
		],
	)
