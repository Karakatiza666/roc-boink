app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_input, prop_of, text, text_of]
import core.View
import core.Ctx

# Hydration of an await region (docs/BOINK_CONSOLIDATE.md JF3, RD1b M9; docs/RECIPES.md recipe 3):
# scripts/prerender.mjs writes the page render (Html.render) with the await's pending part between
# its region markers, as a server does. The task does not wait, so it settles right after the
# first update and the page is quiet for the render law. A page of its own: a settle replaces the
# pending part, which the server-node check of examples/hydrate_repair_l3 would count as a change.
Model : { after : Str, log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { after: "", log: "" }

view : View(Model)
view =
	el(
		"div",
		[attr("id", "top")],
		[
			Html.await(
				|_| "k",
				|_, _| Ok("done"),
				el("i", [attr("id", "pending")], [text("wait")]),
				|t| el("b", [attr("id", "settled")], [text(t)]),
				|_| el("b", [], [text("error")]),
			),
			el("input", [attr("id", "after"), prop_of("value", |m| m.after), on_input(|v, m| { ..m, after: v, log: "${m.log}i:after " })], []),
			el("p", [attr("id", "log")], [text_of(|m| m.log)]),
		],
	)
