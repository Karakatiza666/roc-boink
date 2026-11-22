app [Model, init!, ops, view] {
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
	pf: platform "../platforms/shpadoinkle/main.roc",
}

import html.Html exposing [attr, class, each, el, on_click, remove_if, text, text_of]
import core.View
import core.Ctx
import core.Lens
import core.Template

# Drop self (tests/e2e/drops_test.roc, docs/SHPADOINKLE_WRITES.md 3.3 and W4). A
# `remove_if` in an `each` removes its own item or nothing: after it the host reads
# the key at the writer's index (one key, `app.stats.keys`), frees the item when the
# key is another, and calls no keys hole for the whole list. A locked row's remove
# test is false: nothing is freed. The tags of a row are an inner list, so the range
# sits after an env entry; a tag "keep" is never removed.
Model : { rows : List(Row) }

Row : { id : U64, locked : Bool, tags : List(Str) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	rows: [1, 2, 3, 4].map(|id| { id, locked: id == 2, tags: ["a${id.to_str()}", "keep", "b${id.to_str()}"] }),
}

rows : Lens.Lens(Model, List(Row))
rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

tags : Lens.Lens(Row, List(Str))
tags = Lens.new(|r| r.tags, |r, f| { ..r, tags: f(r.tags) })

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("p", [attr("id", "count")], [text_of(|m| m.rows.len().to_str())]),
			el("ul", [], [each(rows, |r| r.id.to_str(), row)]),
		],
	)

row : View(Row)
row =
	el(
		"li",
		[],
		[
			el("i", [], [text_of(|r| r.id.to_str())]),
			el("button", [class("lock"), on_click(|r| { ..r, locked: !r.locked })], [text_of(|r| if r.locked "locked" else "open")]),
			el("button", [class("del"), remove_if("click", |_, r| !r.locked)], [text("x")]),
			el("span", [], [each(tags, |t| t, el("b", [class("tag"), remove_if("click", |_, t| t != "keep")], [text_of(|t| t)]))]),
		],
	)

# The view lowered as it is, for the platform flavors that take an op list (scripts/l3-sets.sh).
ops : (U32 -> Ctx(Model)) -> Template(Model)
ops = |cx| Template.lower(view, cx)
