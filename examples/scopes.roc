app [Model, init!, ops, view] {
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
	pf: platform "../platforms/shpadoinkle/main.roc",
}

import html.Html exposing [attr, class, each, el, on_click, on_click_with, scope, switch, text, text_of]
import core.View
import core.Ctx
import core.Lens
import core.Template

# Label scopes and a reply (tests/e2e/scopes_test.roc, docs/SHPADOINKLE_WRITES.md 3.1
# and section 7, W2). `go` is in the scope `x`: it shows the "on" branch and starts a
# timer whose reply writes `x.y`. The branch compiles after the handler ran and is the
# first to read the path `x.y` (`/x.y`), so on a host with sets the reply must make its
# mask from its write set when it is applied, not when the handler ran: else its
# refresh skips the new hole and `#y` stays "0".
#
# Item labels (docs/SHPADOINKLE_WRITES.md 3.7, W6): "+1 to every row" (`#all`) writes
# `rows[].n` from the root, and each row's "+10" writes `[].n` (`rows[].n` in the scope
# `rows`). The label says the list stays: no keys call. From the root every row is visited
# and skips its holes by their read sets; from a row only that row refreshes.
Model : { x : { y : I64, on : Bool }, n : I64, rows : List(Row) }

Row : { id : U64, n : I64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { x: { y: 0, on: False }, n: 0, rows: [1, 2, 3].map(|id| { id, n: 0 }) }

rows : Lens.Lens(Model, List(Row))
rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

row : View(Row)
row = el("li", [], [text_of(|r| r.n.to_str()), el("button", [class("ten"), on_click(|r| { ..r, n: r.n + 10 }).writes("[].n")], [text("+10")])])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			scope(
				"x",
				el(
					"div",
					[],
					[
						el("button", [attr("id", "go"), on_click_with(go!)], [text("go")]),
						switch(|m| if m.x.on "on" else "off", branch),
					],
				),
			),
			scope("n", el("p", [attr("id", "n")], [text_of(|m| m.n.to_str())])),
			el("button", [attr("id", "inc"), on_click(|m| { ..m, n: m.n + 1 }).writes("n")], [text("inc")]),
			scope("rows", el("ul", [], [each(rows, |r| r.id.to_str(), row)])),
			el("button", [attr("id", "all"), on_click(|m| { ..m, rows: m.rows.map(|r| { ..r, n: r.n + 1 }) }).writes("rows[].n")], [text("+1")]),
			scope("rows", el("p", [attr("id", "sum")], [text_of(|m| m.rows.fold(0, |s, r| s + r.n).to_str())])),
		],
	)

go! : Model, Ctx(Model) => Model
go! = |m, ctx| {
	ctx.after!(40, |v| { ..v, x: { ..v.x, y: v.x.y + 1 } })
	{ ..m, x: { ..m.x, on: True } }
}

branch : Str -> View(Model)
branch = |key|
	if key == "on" {
		el("p", [attr("id", "y")], [scope("/x.y", text_of(|m| m.x.y.to_str()))])
	} else {
		el("i", [], [text("off")])
	}

# The view lowered as it is, for the platform flavors that take an op list (scripts/l3-sets.sh).
ops : (U32 -> Ctx(Model)) -> Template(Model)
ops = |cx| Template.lower(view, cx)
