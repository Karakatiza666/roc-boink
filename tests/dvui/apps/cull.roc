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

# Culling (phase 15, batch 2A; tests/dvui/scripts/cull.scm): 100,000 keyed rows of two
# heights in a scroll. Only the visible rows are walked; inserts and removes above the
# viewport keep the first visible row in place; a keyed move keeps the offset; a click on a
# row changes its height; the frame stays cheap.
Item : { id : Str, tall : Bool }

Model : { items : List(Item), next : U64 }

count : U64
count = 100_000

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	var $items = List.with_capacity(count)
	var $i = 0
	while $i < count {
		$items = $items.append({ id: $i.to_str(), tall: $i % 7 == 0 })
		$i = $i + 1
	}
	{ items: $items, next: count }
}

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

item : View(Item)
item =
	Dvui.row(
		[Dvui.class("item"), Dvui.height_of(|i| if i.tall Px(40) else Px(20)), Dvui.on_click(|i| { ..i, tall: !i.tall })],
		[Dvui.label([], [Dvui.text_of(|i| "row ${i.id}")])],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Cull"), Dvui.size(480, 480)],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.gap(4), Dvui.width(Fill)],
				[
					Dvui.row(
						[Dvui.gap(4)],
						[
							Dvui.button([Dvui.id("ins"), Dvui.on_click(|m| { ..m, items: m.items.prepend({ id: "n${m.next.to_str()}", tall: Bool.True }), next: m.next + 1 }).keeps_items()], [Dvui.text("Insert")]),
							Dvui.button([Dvui.id("del"), Dvui.on_click(|m| { ..m, items: m.items.drop_first(1) }).keeps_items()], [Dvui.text("Remove")]),
							Dvui.button([Dvui.id("move"), Dvui.on_click(move_last).keeps_items()], [Dvui.text("Last first")]),
						],
					),
					Dvui.scroll(Vertical, [Dvui.id("list"), Dvui.height(Px(400)), Dvui.width(Fill)], [Dvui.column([Dvui.id("col"), Dvui.gap(2), Dvui.width(Fill)], [Dvui.each(items_lens, |i| i.id, item)])]),
				],
			),
		],
	)

move_last : Model -> Model
move_last = |m|
	match m.items.last() {
		Ok(x) => { ..m, items: m.items.drop_last(1).prepend(x) }
		Err(_) => m
	}
