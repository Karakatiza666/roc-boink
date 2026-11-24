app [Model, init!, view] {
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
	pf: platform "../platforms/shpadoinkle/main.roc",
}

import html.Html exposing [attr, each, el, on_click, on_edit, on_with, text, text_of]
import core.View
import core.Attr
import core.Ctx
import core.Lens

# Edit reports (tests/e2e/edits_test.roc, docs/SHPADOINKLE_WRITES.md 3.4 and W5). Each
# button changes the rows by one `Html.Edit` (`on_edit`), whose report a host with read
# sets applies: it mounts, frees, moves or refreshes only the rows named, with no keys
# call for the list. "noop" reports nothing (its `if` does not hold) and writes only the
# click count. "past" inserts past the end and "twostep" reports a removal past the end:
# a report that does not fit, so the list refreshes in full. Without sets every one of
# them refreshes the list in full. Each row has an inner list, its three tags: an edit
# of the rows is not one of the tags (their keys read the rows too).
Model : { rows : List(Row), next : U64, clicks : U64, eq : List(U64) }

Row : { id : U64, label : Str, tags : List(Str) }

new_row : U64 -> Row
new_row = |id| { id, label: "r${id.to_str()}", tags: ["a", "b", "c"].map(|t| "${t}${id.to_str()}") }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { rows: [1, 2, 3, 4, 5].map(new_row), next: 6, clicks: 0, eq: [1, 2, 3] }

rows : Lens.Lens(Model, List(Row))
rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

# A second list, shown by an `each_eq` (W6): on a host without the gate engine its gate is
# its child, a stored each, so the report of "eqappend" applies to it (one key read).
eq : Lens.Lens(Model, List(U64))
eq = Lens.new(|m| m.eq, |m, f| { ..m, eq: f(m.eq) })

# `n` new rows from `m.next` on, and the model with `next` past them.
fresh : Model, U64 -> (List(Row), Model)
fresh = |m, n| ((0..<n).iter().fold([], |acc, k| acc.append(new_row(m.next + k))), { ..m, next: m.next + n })

# An edit with new rows.
adding : U64, (Model, List(Row) -> Html.Edit(Model, Row)) -> (Str, Model -> Html.Edit(Model, Row))
adding = |n, edit| |_, m| {
	(xs, model) = fresh(m, n)
	edit(model, xs)
}

# An edit of the rows alone.
plain : (Model -> Html.Edit(Model, Row)) -> (Str, Model -> Html.Edit(Model, Row))
plain = |edit| |_, model| edit(model)

button : Str, Attr(Model) -> View(Model)
button = |id, handler| el("button", [attr("id", id), handler], [text(id)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("p", [attr("id", "clicks")], [text_of(|m| m.clicks.to_str())]),
			button("append", on_edit(rows, "click", adding(2, |m, xs| Append(m, xs))).writes("=rows next")),
			button("prepend", on_edit(rows, "click", adding(1, |m, xs| Prepend(m, xs))).writes("=rows next")),
			button("insert", on_edit(rows, "click", adding(2, |m, xs| Insert(m, 1, xs))).writes("=rows next")),
			button("remove", on_edit(rows, "click", plain(|m| Remove(m, [2, 0]))).writes("=rows")),
			button("swap", on_edit(rows, "click", |_, m| if m.rows.is_empty() Keep(m) else Swap(m, 0, m.rows.len() - 1)).writes("=rows")),
			button("move", on_edit(rows, "click", plain(|m| Move(m, 0, 2))).writes("=rows")),
			button("update", on_edit(rows, "click", plain(|m| Update(m, [1, 2], |r| { ..r, label: "${r.label}!" }))).writes("=rows")),
			button("clear", on_edit(rows, "click", plain(|m| Clear(m))).writes("=rows")),
			# A report under an `if` that does not run: the click count changes, the rows do not.
			button("noop", on_edit(rows, "click", |_, m| if m.clicks > 1000 Clear(m) else Keep({ ..m, clicks: m.clicks + 1 })).writes("=rows clicks")),
			# An index past the end: the rows refresh in full (one row appended).
			button("past", on_edit(rows, "click", adding(1, |m, xs| Insert(m, 99, xs))).writes("=rows next")),
			# Two reports, the second does not fit: the first is applied, then a full refresh.
			button(
				"twostep",
				on_with(
					"click",
					|_, m, ctx| {
						(xs, m1) = fresh(m, 1)
						ctx.edit!("append", "1")
						ctx.edit!("remove", "99")
						rows.modify(m1, |l| l.concat(xs))
					},
				).writes("=rows next"),
			),
			# A plain write of the rows: no report, so not `=`.
			button("reset", on_click(|m| { ..m, rows: [1, 2, 3].map(new_row) })),
			el("ul", [], [each(rows, |r| r.id.to_str(), row)]),
			button("eqappend", on_edit(eq, "click", |_, m| Append(m, [m.eq.len() + 1])).writes("=eq")),
			el("ol", [], [Html.scope("eq", Html.each_eq(eq, |x| x.to_str(), el("b", [], [text_of(|x| x.to_str())])))]),
		],
	)

tags : Lens.Lens(Row, List(Str))
tags = Lens.new(|r| r.tags, |r, f| { ..r, tags: f(r.tags) })

row : View(Row)
row = el("li", [], [el("i", [], [text_of(|r| r.label)]), el("span", [], [each(tags, |t| t, el("b", [], [text_of(|t| t)]))])])
