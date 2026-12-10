app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx
import core.Lens

# CSS M3 (docs/gpu/styling-css.md; tests/dvui/scripts/flexgrid.scm): the Taffy layout
# (`Dvui.layout(Css)` on the window, so it is laid out by Taffy in both test modes, also under
# BOINK_LAYOUT=dvui). Flex grow, shrink and
# basis; wrapping; grid templates, areas and spans; absolute positioning; percent sizes; a
# wrapping text measured in a flex item; a scroll culling 10,000 rows.
Item : { id : Str }

Model : { items : List(Item), wide : Bool }

count : U64
count = 10_000

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	var $items = List.with_capacity(count)
	var $i = 0
	while $i < count {
		$items = $items.append({ id: $i.to_str() })
		$i = $i + 1
	}
	{ items: $items, wide: Bool.False }
}

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

sheet : Str
sheet =
	\\.page { display: flex; flex-direction: column; gap: 6px; padding: 4px; align-items: flex-start }
	\\.grow { display: flex; width: 400px; height: 20px }
	\\.wide .grow { width: 500px }
	\\.g1 { flex: 1 1 0 }
	\\.g2 { flex: 2 1 0 }
	\\.fixed { flex: 0 0 100px }
	\\.shrink { display: flex; width: 200px; height: 20px }
	\\.s1 { flex: 0 1 150px }
	\\.s3 { flex: 0 3 150px }
	\\.wide .s1 { flex-basis: 50px }
	\\.wrap { display: flex; flex-wrap: wrap; width: 200px; gap: 4px }
	\\.w { width: 60px; height: 20px }
	\\.areas { display: grid; width: 400px; grid-template-columns: 100px 1fr 2fr; grid-template-rows: 20px 30px; grid-template-areas: "head head head" "side main main" }
	\\.head { grid-area: head }
	\\.side { grid-area: side }
	\\.main { grid-area: main }
	\\.spans { display: grid; width: 200px; grid-template-columns: repeat(4, 50px); grid-auto-rows: 20px }
	\\.span2 { grid-column: span 2 }
	\\.tall { grid-row: 1 / 3; grid-column: 4 }
	\\.rel { position: relative; width: 200px; height: 60px }
	\\.abs { position: absolute; right: 10px; bottom: 5px; width: 30px; height: 20px }
	\\.pct { display: flex; width: 300px; height: 20px }
	\\.half { width: 50% }
	\\.quarter { width: 25% }
	\\.texts { display: flex; width: 150px; gap: 10px }
	\\.words { flex: 1; white-space: normal }
	\\.list { height: 120px; width: 200px }
	\\.rows { display: flex; flex-direction: column }
	\\.row { height: 20px }

cell : Str -> View(Model)
cell = |name| Dvui.label([Dvui.id(name), Dvui.class(name)], [Dvui.text(name)])

box : Str, Str -> View(Model)
box = |name, cls| Dvui.label([Dvui.id(name), Dvui.class(cls)], [Dvui.text(name)])

item : View(Item)
item = Dvui.label([Dvui.class("row")], [Dvui.text_of(|i| "row ${i.id}")])

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Flex and grid"), Dvui.size(640, 640), Dvui.layout(Css), Dvui.stylesheet(sheet)],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.class_of(|m| if m.wide "page wide" else "page")],
				[
					Dvui.button([Dvui.id("widen"), Dvui.on_click(|m| { ..m, wide: !m.wide }).writes("wide")], [Dvui.text("Widen")]),
					Dvui.row([Dvui.id("grow"), Dvui.class("grow")], [box("a1", "g1"), box("a2", "g2"), box("a3", "fixed")]),
					Dvui.row([Dvui.id("shrink"), Dvui.class("shrink")], [box("b1", "s1"), box("b2", "s3")]),
					Dvui.row([Dvui.id("wrap"), Dvui.class("wrap")], [box("w1", "w"), box("w2", "w"), box("w3", "w"), box("w4", "w")]),
					Dvui.column([Dvui.id("areas"), Dvui.class("areas")], [cell("head"), cell("side"), cell("main")]),
					Dvui.column([Dvui.id("spans"), Dvui.class("spans")], [box("p1", "span2"), box("p2", ""), box("p3", "tall"), box("p4", ""), box("p5", "span2")]),
					Dvui.column([Dvui.id("rel"), Dvui.class("rel")], [box("x1", ""), box("abs", "abs")]),
					Dvui.row([Dvui.id("pct"), Dvui.class("pct")], [box("h1", "half"), box("q1", "quarter")]),
					Dvui.row(
						[Dvui.id("texts"), Dvui.class("texts")],
						[Dvui.label([Dvui.id("words"), Dvui.class("words"), Dvui.wrap(Words)], [Dvui.text("words wrap at spaces into several lines")]), cell("side2")],
					),
					Dvui.scroll(Vertical, [Dvui.id("list"), Dvui.class("list")], [Dvui.column([Dvui.id("rows"), Dvui.class("rows")], [Dvui.scope("items", Dvui.each(items_lens, |i| i.id, item))])]),
				],
			),
		],
	)
