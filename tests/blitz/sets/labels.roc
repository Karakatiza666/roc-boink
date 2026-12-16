app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx
import core.Template

# Op 7 with `n` 1, the label scope of docs/BOINK_WRITES.md 3.1 (step W1), on the
# Blitz engine (tests/blitz/sets/labels.scm, zig build spec-blitz). Until W1 a
# host must treat it as a plain scope. The op list is written by hand: a button in scope
# `settings` and a hole in scope `settings.theme` that both use `count`. A plain scope
# refreshes the hole after the click. Op 7 `n` 0 is also a plain scope: the keyed scope
# (`Html.focus_keyed`, removed in W6) and its engine path (removed in C1,
# docs/BOINK_CONSOLIDATE.md) are gone.
Model : { count : U64 }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { count: 0 }

# The same DOM, for the render law.
view : View(Model)
view = el("div", [], [el("button", [attr("id", "inc"), Html.on_click(|m| { count: m.count + 1 })], [text("+")]), el("p", [attr("id", "count")], [text_of(|m| m.count.to_str())])])

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |_cx, _settle!| Template.{
	ops: [
		op(1, 2, "div", ""),
		op(7, 1, "settings", ""),
		op(1, 1, "button", ""),
		op(10, 0, "id", "inc"),
		{ ..op(20, 0, "click", ""), act: Box.box(|c| Box.box({ count: Box.unbox(c.model).count + 1 })) },
		op(2, 0, "+", ""),
		op(7, 1, "settings.theme", ""),
		op(1, 1, "p", ""),
		op(10, 0, "id", "count"),
		{ ..op(3, 0, "", ""), text: Box.box(|c| Box.unbox(c.model).count.to_str()) },
	],
	gates: [],
}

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
