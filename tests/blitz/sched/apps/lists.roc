app [Model, main] {
	pf: platform "../../../../platforms/blitz/main.roc",
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, class, el, text, text_of]
import core.View
import core.Ctx
import core.Lens

# tests/dvui/apps/lists.roc with an html view (tests/dvui/sched/lists.scm). The model,
# the handlers and the task nodes are the DVUI app's, unchanged. View: window and the
# column#main -> main#main (the root block's first element carries the id that names its
# task nodes), row -> div, button -> button, text_input -> input, checkbox -> input
# type=checkbox, label -> label.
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

view : View(Model)
view =
	el(
		"main",
		[attr("id", "main")],
		[
			el(
				"div",
				[],
				[
					el("button", [attr("id", "reverse"), Html.on_click(|m| { ..m, items: m.items.sort_by_reversed(|i| i.rank) })], [text("Z-A")]),
					el("button", [attr("id", "sort"), Html.on_click(|m| { ..m, items: m.items.sort_by(|i| i.rank) })], [text("A-Z")]),
					el("button", [attr("id", "rotate"), Html.on_click(rotate)], [text("Rotate")]),
					el("button", [attr("id", "front"), Html.on_click(front)], [text("Last first")]),
					el("button", [attr("id", "all"), Html.on_click(|m| { ..m, filter: "all" })], [text("All")]),
					el("button", [attr("id", "active"), Html.on_click(|m| { ..m, filter: "active" })], [text("Active")]),
					el("button", [attr("id", "done"), Html.on_click(|m| { ..m, filter: "done" })], [text("Done")]),
					el("button", [attr("id", "sync"), Html.on_click(|m| { ..m, sync: !m.sync })], [text("Sync")]),
				],
			),
			el("input", [attr("id", "query"), Html.prop_of("value", |m| m.query), Html.on_input(|v, m| { ..m, query: v })], []),
			el("div", [attr("id", "list")], [Html.each(visible_lens, |i| i.id, item)]),
			# The stored list in model order (tests/blitz/sched/lists_hidden.scm).
			el("label", [attr("id", "model")], [text_of(|m| Str.join_with(m.items.map(|i| i.id), " "))]),
			Html.switch(|m| m.filter, |f| el("label", [attr("id", "mode")], [text("showing ${f}")])),
			el("label", [attr("id", "ticks")], [text_of(|m| m.ticks.to_str())]),
			Html.every(1000, |_, m| { ..m, ticks: m.ticks + 1 }),
			Html.effect(|m| m.query, |_, _| Ok({})),
			Html.show(|m| m.sync, Html.task("sync", |_| Ok({}))),
		],
	)

item : View(Item)
item =
	el(
		"div",
		[class("item")],
		[
			el("input", [attr("type", "checkbox"), Html.bool_of("checked", |i| i.done), Html.on("change", |v, i| { ..i, done: v == "true" })], []),
			el("label", [], [text_of(|i| i.title)]),
			el("button", [class("remove"), Html.on_click_remove({})], [text("x")]),
			Html.task("row", |_| Ok({})),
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
