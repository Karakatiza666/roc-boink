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

# The desktop engine's list test (phase 7, tests/dvui/scripts/lists.scm): keyed
# moves (reverse, sort, rotate, last to front), a filter (an `each` over a filtered
# lens: items leave and come back), a `switch`, item removal, task nodes (one per
# item, one keyed by the query, one shown by a flag) and a timer subscription.
# `rank` is the alphabetical position of the title (`Str` has no order).
Item : { id : Str, title : Str, rank : U64, done : Bool }

Model : { items : List(Item), filter : Str, query : Str, sync : Bool, ticks : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	items: [("c", 3), ("a", 1), ("e", 5), ("b", 2), ("d", 4)].map(|(k, rank)| { id: k, title: k, rank, done: Bool.False }),
	filter: "all",
	query: "",
	sync: Bool.False,
	ticks: 0,
}

# Labels (C4b): the window and the list read `items` and `filter`; the other parts say
# what they read with paths from the root.
view : View(Model)
view =
	Dvui.scope(
		"items filter",
		Dvui.window(
			[Dvui.title_of(|m| "${visible(m).len().to_str()} of ${m.items.len().to_str()}")],
			[
				Dvui.column(
					[Dvui.id("main"), Dvui.gap(4)],
					[
						Dvui.row(
							[Dvui.gap(4)],
							[
								Dvui.button([Dvui.id("reverse"), Dvui.on_click(|m| { ..m, items: m.items.sort_by_reversed(|i| i.rank) }).writes("items").keeps_items()], [Dvui.text("Z-A")]),
								Dvui.button([Dvui.id("sort"), Dvui.on_click(|m| { ..m, items: m.items.sort_by(|i| i.rank) }).writes("items").keeps_items()], [Dvui.text("A-Z")]),
								Dvui.button([Dvui.id("rotate"), Dvui.on_click(rotate).writes("items").keeps_items()], [Dvui.text("Rotate")]),
								Dvui.button([Dvui.id("front"), Dvui.on_click(front).writes("items").keeps_items()], [Dvui.text("Last first")]),
								Dvui.button([Dvui.id("all"), Dvui.on_click(|m| { ..m, filter: "all" }).writes("filter").keeps_items()], [Dvui.text("All")]),
								Dvui.button([Dvui.id("active"), Dvui.on_click(|m| { ..m, filter: "active" }).writes("filter").keeps_items()], [Dvui.text("Active")]),
								Dvui.button([Dvui.id("done"), Dvui.on_click(|m| { ..m, filter: "done" }).writes("filter").keeps_items()], [Dvui.text("Done")]),
								Dvui.button([Dvui.id("sync"), Dvui.on_click(|m| { ..m, sync: !m.sync }).writes("/sync")], [Dvui.text("Sync")]),
							],
						),
						Dvui.scope("/query", Dvui.text_input([Dvui.id("query"), Dvui.value_of(|m| m.query), Dvui.on_input(|v, m| { ..m, query: v })])),
						# `Dvui.each` over a list the lens computes (`Lens.filtered`): every item
						# write, also a task starter's, stays in place (batch 3A, follow-up 6).
						Dvui.column([Dvui.id("list")], [Dvui.each(visible_lens, |i| i.id, item)]),
						Dvui.scope("filter", Dvui.switch(|m| m.filter, |f| Dvui.label([Dvui.id("mode")], [Dvui.text("showing ${f}")]))),
						Dvui.scope("/ticks", Dvui.label([Dvui.id("ticks")], [Dvui.text_of(|m| m.ticks.to_str())])),
						Dvui.scope("/ticks", Dvui.every(1000, |_, m| { ..m, ticks: m.ticks + 1 })),
						Dvui.scope("/query", Dvui.effect(|m| m.query, |_, _| Ok({}))),
						Dvui.scope("/sync", Dvui.show(|m| m.sync, Dvui.task("sync", |_| Ok({})))),
					],
				),
			],
		),
	)

item : View(Item)
item =
	Dvui.row(
		[Dvui.class("item"), Dvui.gap(8)],
		[
			Dvui.checkbox([Dvui.checked_of(|i| i.done), Dvui.on_toggle(|b, i| { ..i, done: b })], []),
			Dvui.label([], [Dvui.text_of(|i| i.title)]),
			Dvui.button([Dvui.class("remove"), Dvui.on_click_remove({})], [Dvui.text("x")]),
			Dvui.task("row", |_| Ok({})),
		],
	)

shown : Str, Item -> Bool
shown = |filter, i|
	match filter {
		"active" => !i.done
		"done" => i.done
		_ => Bool.True
	}

visible : Model -> List(Item)
visible = |m| m.items.keep_if(|i| shown(m.filter, i))

# The visible items (`Lens.filtered`): a write merges the visible list back by key, so
# hidden items keep their places. `Dvui.each` writes an item back in place after an
# effectful handler (a task starter), so the merge round-trips (F1, docs/gpu/improve-A-model.md 4.1; the
# regression test is the end of tests/dvui/scripts/lists.scm).
visible_lens : Lens(Model, List(Item))
visible_lens = Lens.filtered(Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) }), |m, i| shown(m.filter, i), |i| i.id)

rotate : Model -> Model
rotate = |m|
	match m.items {
		[first, .. as rest] => { ..m, items: rest.append(first) }
		_ => m
	}

front : Model -> Model
front = |m|
	match m.items.last() {
		Ok(last) => { ..m, items: m.items.drop_last(1).prepend(last) }
		Err(_) => m
	}
