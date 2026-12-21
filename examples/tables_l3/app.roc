app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, class, class_of, each, el, on_click, show, text, text_of]
import core.View
import core.Lens
import core.Ctx

# Markup the HTML parser changes (docs 11.9): rows directly in a `table` (the
# parser adds a `tbody`), a `thead` before rows, options of a `select`, and,
# behind the "nest" button, a `div` in a `p` (the parser closes the `p`). The
# templates and the static render must agree with the live DOM in all cases.
Row : { id : Str, n : I64 }

Model : { rows : List(Row), next : U64, nest : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| { rows: [0, 1, 2].map(|i| new_row(i, flags)), next: 3, nest: False }

new_row : U64, Str -> Row
new_row = |i, tag| { id: "r${i.to_str()}${tag}", n: 0 }

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

row_view : View(Row)
row_view =
	el(
		"tr",
		[class_of(|r| if (r.n > 0) "pos" else "zero")],
		[
			el("td", [], [text_of(|r| r.id)]),
			el("td", [], [text_of(|r| r.n.to_str()), el("button", [class("inc"), on_click(|r| { ..r, n: r.n + 1 })], [text("+")])]),
		],
	)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "add"), on_click(|m| { ..m, rows: m.rows.append(new_row(m.next, "")), next: m.next + 1 })], [text("add")]),
			el("button", [attr("id", "reverse"), on_click(|m| { ..m, rows: m.rows.rev() })], [text("reverse")]),
			el("button", [attr("id", "drop"), on_click(|m| { ..m, rows: m.rows.drop_first(1) })], [text("drop")]),
			el("button", [attr("id", "nest"), on_click(|m| { ..m, nest: !m.nest })], [text("nest")]),
			# A static row, then the rows of an each, directly in the table: one implied tbody.
			el(
				"table",
				[attr("id", "t")],
				[
					el("tr", [], [el("th", [], [text("id")]), el("th", [], [text_of(|m| "n of ${m.rows.len().to_str()}")])]),
					each(rows_lens, |r| r.id, row_view),
				],
			),
			# A thead, then rows: the rows go in a tbody after the thead.
			el("table", [attr("id", "t2")], [el("thead", [], [el("tr", [], [el("th", [], [text("head")])])]), each(rows_lens, |r| r.id, row_view)]),
			el("select", [attr("id", "sel")], [each(rows_lens, |r| r.id, el("option", [attr_of("value", |r| r.id)], [text_of(|r| r.id)]))]),
			el("ul", [], [each(rows_lens, |r| r.id, el("li", [], [text_of(|r| r.id)]))]),
			# Not valid HTML: a div in a p. The live DOM is the view, the check names the nesting.
			show(|m| m.nest, el("p", [attr("id", "nested")], [text("p: "), el("div", [], [text_of(|m| m.rows.len().to_str())]), text(" end")])),
		],
	)
