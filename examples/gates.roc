app [Model, init!, view] {
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
	# The platform flavor with the gate engine in the host (made by build.zig from
	# main.roc). With main.roc the app works the same, ungated: that host compiles a
	# gate as its child (docs/gpu/DESIGN.md, "Batch 1: size and copy follow-up").
	pf: platform "../platforms/shpadoinkle/gates.roc",
}

import html.Html exposing [attr, class, each_eq, el, focus_eq, on_click, text, text_of]
import core.View
import core.Ctx
import core.Lens

# Equality gates on the web (tests/e2e/gates_test.roc; the desktop twin is
# tests/desktop/apps/gates.roc): the gated part (`focus_eq`) refreshes only when it
# changed; the gated list (`each_eq`) skips an unchanged list (no keys call) and
# refreshes only the kept items that changed; a gated list inside an item that moved
# in the same write is not gated (its env changed).
Row : { id : Str, cells : List(Str) }

Panel : { n : I64, label : Str }

Model : { rows : List(Row), panel : Panel, other : I64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	rows: [{ id: "r0", cells: ["a"] }, { id: "r1", cells: ["b"] }, { id: "r2", cells: ["c"] }],
	panel: { n: 0, label: "p" },
	other: 0,
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "other"), on_click(|m| { ..m, other: m.other + 1 })], [text("other")]),
			el("button", [attr("id", "bump"), on_click(|m| { ..m, panel: { ..m.panel, n: m.panel.n + 1 } })], [text("bump")]),
			el("button", [attr("id", "edit"), on_click(edit)], [text("edit")]),
			el("button", [attr("id", "flip"), on_click(flip)], [text("flip")]),
			el("p", [attr("id", "count")], [text_of(|m| "other ${m.other.to_str()}")]),
			focus_eq(panel_lens, panel),
			el("ul", [], [each_eq(rows_lens, |r| r.id, row)]),
		],
	)

panel : View(Panel)
panel = el("p", [attr("id", "panel")], [text_of(|p| "${p.label} ${p.n.to_str()}")])

row : View(Row)
row =
	el(
		"li",
		[],
		[
			el("b", [], [text_of(|r| r.id)]),
			each_eq(cells_lens, |c| c, el("i", [class("cell")], [text_of(|c| c)])),
		],
	)

panel_lens : Lens(Model, Panel)
panel_lens = Lens.new(|m| m.panel, |m, f| { ..m, panel: f(m.panel) })

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

cells_lens : Lens(Row, List(Str))
cells_lens = Lens.new(|r| r.cells, |r, f| { ..r, cells: f(r.cells) })

# Add a cell to row r1 (it stays in its place).
edit : Model -> Model
edit = |m| { ..m, rows: m.rows.map(|r| if (r.id == "r1") { ..r, cells: r.cells.append("z") } else r) }

# Reverse the rows and add a cell to r0, which moves from the first place to the last.
flip : Model -> Model
flip = |m| { ..m, rows: m.rows.rev().map(|r| if (r.id == "r0") { ..r, cells: r.cells.append("y") } else r) }
