app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx
import core.Lens

# Equality gates in the engine (improve-A batch 1, tests/dvui/scripts/gates.scm): the
# gated `Dvui.focus` refreshes its part only when the part changed; the gated `Dvui.each`
# skips an unchanged list (no keys call) and refreshes only the kept items that changed;
# a gated each inside an item that moved in the same write is not gated (its env changed).
Row : { id : Str, cells : List(Str) }

Panel : { n : I64, label : Str }

Model : { rows : List(Row), panel : Panel, other : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	rows: [{ id: "r0", cells: ["a"] }, { id: "r1", cells: ["b"] }, { id: "r2", cells: ["c"] }],
	panel: { n: 0, label: "p" },
	other: 0,
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title_of(|m| "other ${m.other.to_str()}")],
		[
			Dvui.column(
				[Dvui.id("main")],
				[
					Dvui.row(
						[],
						[
							Dvui.button([Dvui.id("other"), Dvui.on_click(|m| { ..m, other: m.other + 1 })], [Dvui.text("other")]),
							Dvui.button([Dvui.id("bump"), Dvui.on_click(|m| { ..m, panel: { ..m.panel, n: m.panel.n + 1 } })], [Dvui.text("bump")]),
							Dvui.button([Dvui.id("edit"), Dvui.on_click(edit)], [Dvui.text("edit")]),
							Dvui.button([Dvui.id("flip"), Dvui.on_click(flip)], [Dvui.text("flip")]),
						],
					),
					Dvui.focus(panel_lens, panel),
					Dvui.column([Dvui.id("rows")], [Dvui.each(rows_lens, |r| r.id, row)]),
				],
			),
		],
	)

panel : View(Panel)
panel = Dvui.label([Dvui.id("panel")], [Dvui.text_of(|p| "${p.label} ${p.n.to_str()}")])

row : View(Row)
row =
	Dvui.row(
		[Dvui.class("row")],
		[
			Dvui.label([Dvui.class("id")], [Dvui.text_of(|r| r.id)]),
			Dvui.each(cells_lens, |c| c, Dvui.label([Dvui.class("cell")], [Dvui.text_of(|c| c)])),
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
edit = |m| { ..m, rows: m.rows.map(|r| if r.id == "r1" { ..r, cells: r.cells.append("z") } else r) }

# Reverse the rows and add a cell to r0, which moves from the first place to the last.
flip : Model -> Model
flip = |m| { ..m, rows: m.rows.rev().map(|r| if r.id == "r0" { ..r, cells: r.cells.append("y") } else r) }
