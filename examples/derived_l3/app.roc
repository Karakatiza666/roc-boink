app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx
import core.Template

# A derived value (op 16 with `n` 1, docs/BOINK_CONSOLIDATE.md 11.2, step K1), with an
# op list written by hand in the shape boink will emit (step K3): `half` is `n // 2`.
# The derive reads `n`; its readers (the "half" text and the flag of the `show`) read its
# place `half` and take their functions from its table. tests/e2e/derived_l3_test.roc checks
# that a write of `n` that keeps `half` calls no reader, that a change wakes only them,
# and that a write of `title` does not run the derive. `view` is the same page, for the
# render law. scripts/roc-build-app.sh builds an app that exposes `ops` the ops way.
Model : { n : U64, title : Str }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0, title: "t" }

view : View(Model)
view = el(
	"div",
	[],
	[
		el("button", [attr("id", "inc"), Html.on_click(|m| { ..m, n: m.n + 1 })], [text("+")]),
		el("button", [attr("id", "title"), Html.on_click(|m| { ..m, title: "${m.title}!" })], [text("t")]),
		el("p", [attr("id", "n")], [text_of(|m| m.n.to_str())]),
		el("p", [attr("id", "half")], [text_of(|m| "half ${(m.n // 2).to_str()}")]),
		Html.show(|m| m.n // 2 > 1, el("b", [attr("id", "big")], [text("big")])),
		el("span", [attr("id", "t")], [text_of(|m| m.title)]),
	],
)

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |_cx, _settle!| Template.{
	ops: [
		op(1, 7, "div", ""),
		# The derive: a node (an anchor, no child op). `a` its place, `b` what it reads.
		{ ..op(16, 1, "half", "n"), branch: derive(Err(None)) },
		op(1, 1, "button", ""),
		op(10, 0, "id", "inc"),
		{ ..op(20, 0, "click n", ""), act: Box.box(|c| inc(Box.unbox(c.model))) },
		op(2, 0, "+", ""),
		op(1, 1, "button", ""),
		op(10, 0, "id", "title"),
		{ ..op(20, 0, "click title", ""), act: Box.box(|c| retitle(Box.unbox(c.model))) },
		op(2, 0, "t", ""),
		op(1, 1, "p", ""),
		op(10, 0, "id", "n"),
		{ ..op(3, 0, "", "n"), text: Box.box(|c| Box.unbox(c.model).n.to_str()) },
		op(1, 1, "p", ""),
		op(10, 0, "id", "half"),
		# Reader 1 of derive 0: the mark in the high half of `n`, ((0 + 1) x 256 + 1) x 65536.
		op(3, 16842752, "", "half"),
		# Reader 2 of derive 0: the flag of the show, ((0 + 1) x 256 + 2) x 65536.
		op(5, 16908288, "", "half"),
		op(1, 1, "b", ""),
		op(10, 0, "id", "big"),
		op(2, 0, "big", ""),
		op(1, 1, "span", ""),
		op(10, 0, "id", "t"),
		{ ..op(3, 0, "", "title"), text: Box.box(|c| Box.unbox(c.model).title) },
	],
	gates: [],
}

inc : Model -> Box(Model)
inc = |m| Box.box({ ..m, n: m.n + 1 })

retitle : Model -> Box(Model)
retitle = |m| Box.box({ ..m, title: "${m.title}!" })

# The table of the derive that holds `old`: [] for the same value, else the next derive
# (it holds the new value) and its two readers, closures over the value.
derive : Try(U64, [None]) -> Box((Template.Call(Model) -> Template(Model)))
derive = |old|
	Box.box(
		|c| {
			v = Box.unbox(c.model).n // 2
			if old == Ok(v) {
				Template.{ ops: [], gates: [] }
			} else {
				Template.{
					ops: [
						{ ..op(16, 1, "", ""), branch: derive(Ok(v)) },
						{ ..op(3, 0, "", ""), text: Box.box(|_| "half ${v.to_str()}") },
						{ ..op(3, 0, "", ""), text: Box.box(|_| if (v > 1) "y" else "") },
					],
					gates: [],
				}
			}
		},
	)

op : U8, U32, Str, Str -> Template.Op(Model)
op = |code, n, a, b| {
	code,
	n,
	a,
	b,
	text: Box.box(|_| ""),
	keys: Box.box(|_| []),
	act: Box.box(|c| c.model),
	branch: Box.box(|_| Template.{ ops: [], gates: [] }),
}
