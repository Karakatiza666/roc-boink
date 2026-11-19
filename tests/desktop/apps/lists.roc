app [Model, init!, view] {
	pf: platform "../../../platforms/desktop/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import dvui.Dvui
import core.View
import core.Ctx
import core.Lens

# The desktop engine's list test (phase 7, tests/desktop/scripts/lists.txt): keyed
# moves (reverse, sort, rotate, last to front), a filter (an `each` over a filtered
# lens: items leave and come back), a `switch`, item removal, task nodes (one per
# item, one keyed by the query, one shown by a flag) and a timer subscription.
# `rank` is the alphabetical position of the title (`Str` has no order).
Item : { id : Str, title : Str, rank : U64, done : Bool }

Model : { items : List(Item), filter : Str, query : Str, sync : Bool, ticks : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	items: [("c", 3), ("a", 1), ("e", 5), ("b", 2), ("d", 4)].map(|(k, rank)| { id: k, title: k, rank, done: Bool.False }),
	filter: "all",
	query: "",
	sync: Bool.False,
	ticks: 0,
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title_of(|m| "${visible(m).len().to_str()} of ${m.items.len().to_str()}")],
		[
			Dvui.column(
				[Dvui.id("main"), Dvui.gap(4)],
				[
					Dvui.row(
						[Dvui.gap(4)],
						[
							Dvui.button([Dvui.id("reverse"), Dvui.on_click(|m| { ..m, items: m.items.sort_by_reversed(|i| i.rank) })], [Dvui.text("Z-A")]),
							Dvui.button([Dvui.id("sort"), Dvui.on_click(|m| { ..m, items: m.items.sort_by(|i| i.rank) })], [Dvui.text("A-Z")]),
							Dvui.button([Dvui.id("rotate"), Dvui.on_click(rotate)], [Dvui.text("Rotate")]),
							Dvui.button([Dvui.id("front"), Dvui.on_click(front)], [Dvui.text("Last first")]),
							Dvui.button([Dvui.id("all"), Dvui.on_click(|m| { ..m, filter: "all" })], [Dvui.text("All")]),
							Dvui.button([Dvui.id("active"), Dvui.on_click(|m| { ..m, filter: "active" })], [Dvui.text("Active")]),
							Dvui.button([Dvui.id("done"), Dvui.on_click(|m| { ..m, filter: "done" })], [Dvui.text("Done")]),
							Dvui.button([Dvui.id("sync"), Dvui.on_click(|m| { ..m, sync: !m.sync })], [Dvui.text("Sync")]),
						],
					),
					Dvui.text_input([Dvui.id("query"), Dvui.value_of(|m| m.query), Dvui.on_input(|v, m| { ..m, query: v })]),
					Dvui.column([Dvui.id("list")], [Dvui.each(visible_lens, |i| i.id, item)]),
					Dvui.switch(|m| m.filter, |f| Dvui.label([Dvui.id("mode")], [Dvui.text("showing ${f}")])),
					Dvui.label([Dvui.id("ticks")], [Dvui.text_of(|m| m.ticks.to_str())]),
					Dvui.every(1000, |_, m| { ..m, ticks: m.ticks + 1 }),
					Dvui.task_of(|m| m.query, |_, _| Ok({})),
					Dvui.show(|m| m.sync, Dvui.task("sync", |_| Ok({}))),
				],
			),
		],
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

# The visible items. A write fills the visible places in order with the new visible
# list (hidden items keep their places); extra items go to the end, missing ones drop
# the last visible places. So a remove, a toggle and the core's take/put of an item for
# an effectful handler (swap to the end, drop, append, swap back) all round-trip.
visible_lens : Lens(Model, List(Item))
visible_lens = Lens.new(visible, |m, f| {
	after = f(visible(m))
	st = m.items.fold(
		{ out: [], rest: after },
		|acc, i|
			if shown(m.filter, i) {
				match acc.rest {
					[next, .. as more] => { out: acc.out.append(next), rest: more }
					_ => acc
				}
			} else {
				{ out: acc.out.append(i), rest: acc.rest }
			},
	)
	{ ..m, items: st.out.concat(st.rest) }
})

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
