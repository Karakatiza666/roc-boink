app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx
import core.Lens

# Desktop work queue Q5c (docs/gpu/blitz-design.md 12, "Q5c"): a text field named by a
# `<label for>` below a list of rows (the flags give the count, 10,000 by default), so a
# search of the document from the top meets every row first. A key typed in the field sends
# the field to AccessKit; finding its name must not search the document.
# Run by tests/blitz/perf/q5c.sh with BOINK_UI_TIMES=1.
Model : { rows : List(Row), q : Str }

Row : { id : U64, label : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	n = U64.from_str(flags) ?? 10000
	{ rows: (0..<n).iter().fold([], |acc, i| acc.append({ id: i, label: "Row ${i.to_str()}" })), q: "" }
}

rows : Lens.Lens(Model, List(Row))
rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

row_view : View(Row)
row_view = el("div", [attr("class", "row")], [text_of(|r| r.label)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			Html.scope("rows", el("div", [attr("id", "list")], [Html.each(rows, |r| r.id.to_str(), row_view)])),
			el("label", [attr("for", "q")], [text("Search")]),
			el("input", [attr("id", "q"), Html.prop_of("value", |m| m.q), Html.on_input(|v, m| { ..m, q: v }).writes("q")], []),
			el("p", [attr("id", "echo")], [text_of(|m| m.q)]),
		],
	)
