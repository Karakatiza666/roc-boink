app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# The child form of a derived value (`Html.computed`, docs/BOINK_CONSOLIDATE.md 11.8,
# step K2). `half` is `n // 2`: its child reads only the value, so a write of `n` that keeps
# it calls no hole of the child, and a change calls them in the same nodes (the shape stays).
# The parity child prints the value as static text, so each new value is a new shape: the
# host mounts that child again. The derives are in the scope `n`, so a write of `title`
# runs neither. tests/e2e/computed_l3_test.roc checks the calls, the nodes and the render law.
Model : { n : U64, title : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0, title: "t" }

view : View(Model)
view = el(
	"div",
	[],
	[
		el("button", [attr("id", "inc"), Html.on_click(|m| { ..m, n: m.n + 1 }).writes("n")], [text("+")]),
		el("button", [attr("id", "title"), Html.on_click(|m| { ..m, title: "${m.title}!" }).writes("title")], [text("t")]),
		Html.scope("n", el("p", [attr("id", "n")], [text_of(|m| m.n.to_str())])),
		Html.scope(
			"n",
			Html.computed(
				|m| m.n // 2,
				|h|
					el(
						"div",
						[],
						[
							el("p", [attr("id", "half")], [text_of(|_| "half ${h.to_str()}")]),
							Html.show(|_| h > 1, el("b", [attr("id", "big")], [text("big")])),
						],
					),
			),
		),
		Html.scope("n", Html.computed(|m| m.n % 2 == 0, |even| el("p", [attr("id", "parity")], [text(if (even) "even" else "odd")]))),
		Html.scope("title", el("span", [attr("id", "t")], [text_of(|m| m.title)])),
	],
)
