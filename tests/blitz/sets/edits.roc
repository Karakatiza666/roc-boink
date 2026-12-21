app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, each, el, on_click, on_edit, on_with, text, text_of]
import core.View
import core.Attr
import core.Ctx
import core.Lens

# Edit reports on the Blitz host (WRITES W5, docs/gpu/blitz-design.md 12, "Q9"; the web's
# examples/edits_l3/app.roc): tests/blitz/sets/edits.txt, run by scripts/blitz.sh edits. Each
# button changes the rows by one `Html.Edit` (`on_edit`), which reports it through
# `Ctx.edit!` (`say!` kind 10, `Host.edit!`, the engine's `addEdit`), so the refresh mounts,
# frees, moves or refreshes only the rows named, with no keys call for the list. "past"
# inserts past the end and "twostep" reports a removal past the end: a report that does
# not fit, so the list refreshes in full. "noop" reports nothing. Each row has an inner
# list (its tags): a report of the rows is not one of the tags, though their keys read the
# rows too (the outermost stored each). The flags give the row count ("" for 100).
Model : { rows : List(Row), next : U64, clicks : U64 }

Row : { id : U64, label : Str, tags : List(Str) }

new_row : U64 -> Row
new_row = |id| { id, label: "r${id.to_str()}", tags: ["a", "b"].map(|t| "${t}${id.to_str()}") }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	n = U64.from_str(flags) ?? 100
	{ rows: (1..=n).iter().fold([], |acc, k| acc.append(new_row(k))), next: n + 1, clicks: 0 }
}

rows : Lens.Lens(Model, List(Row))
rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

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
			el("p", [attr("id", "count")], [text_of(|m| m.rows.len().to_str())]),
			button("append", on_edit(rows, "click", adding(2, |m, xs| Append(m, xs))).writes("=rows next")),
			button("prepend", on_edit(rows, "click", adding(1, |m, xs| Prepend(m, xs))).writes("=rows next")),
			button("insert", on_edit(rows, "click", adding(2, |m, xs| Insert(m, 1, xs))).writes("=rows next")),
			button("remove", on_edit(rows, "click", plain(|m| Remove(m, [2, 0]))).writes("=rows")),
			button("swap", on_edit(rows, "click", |_, m| if (m.rows.is_empty()) Keep(m) else Swap(m, 0, m.rows.len() - 1)).writes("=rows")),
			button("move", on_edit(rows, "click", plain(|m| Move(m, 0, 2))).writes("=rows")),
			button("update", on_edit(rows, "click", plain(|m| Update(m, [1, 2], |r| { ..r, label: "${r.label}!" }))).writes("=rows")),
			button("clear", on_edit(rows, "click", plain(|m| Clear(m))).writes("=rows")),
			# A report under an `if` that does not run: the click count changes, the rows do not.
			button("noop", on_edit(rows, "click", |_, m| if (m.clicks > 1000) Clear(m) else Keep({ ..m, clicks: m.clicks + 1 })).writes("=rows clicks")),
			# An index past the end: the rows refresh in full (one row appended).
			button("past", on_edit(rows, "click", adding(1, |m, xs| Insert(m, 99999, xs))).writes("=rows next")),
			# Two reports, the second does not fit: the first is applied, then a full refresh.
			button(
				"twostep",
				on_with(
					"click",
					|_, m, ctx| {
						(xs, m1) = fresh(m, 1)
						ctx.edit!("append", "1")
						ctx.edit!("remove", "99999")
						rows.modify(m1, |l| l.concat(xs))
					},
				).writes("=rows next"),
			),
			# A plain write of the rows: no report, so not `=`.
			button("reset", on_click(|m| { ..m, rows: [1, 2, 3].map(new_row) })),
			el("ul", [attr("id", "rows")], [each(rows, |r| r.id.to_str(), row)]),
		],
	)

tags : Lens.Lens(Row, List(Str))
tags = Lens.new(|r| r.tags, |r, f| { ..r, tags: f(r.tags) })

row : View(Row)
row = el("li", [], [el("i", [], [text_of(|r| r.label)]), el("span", [], [each(tags, |t| t, el("b", [], [text_of(|t| t)]))])])
