app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, text_of]
import AtomicsGroup
import RenderPage

# tests/spec/specs/gpu_atomics.scm on DVUI (AtomicsGroup.roc).
Model : { log : List(Str), wide : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: [], wide: Bool.False }

view : View(Model)
view =
	el(
		"column",
		[],
		[
			RenderPage.button(
				"atomics",
				|m, ctx| {
					ctx.run!(|io| RenderPage.group!(io, AtomicsGroup.atomics!))
					m
				},
			),
			el("label", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, " | "))]),
		],
	)
