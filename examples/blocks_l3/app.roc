app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, bool_of, class, class_of, each, el, focus, on_click, on_click_remove, on_click_shape, on_click_with, on_input, prop_of, scope, show, style_of, switch, text, text_of]
import core.View
import core.Lens
import core.Ctx

# A test app for the block host (tests/e2e/blocks_l3_test.roc): keyed
# reorder, nested `each`, `show`, `switch`, label scopes, styles, boolean
# attributes, a `Ctx` reply that goes to a moved or removed item, and a labelled
# root write (`.writes("/note")`) that does not visit the items: the list is in the
# scope `items`, so its keys read only `items`.
Item : { id : Str, n : I64, tags : List(Str) }

Model : { items : List(Item), next : U64, on : Bool, mode : Str, a : I64, b : I64, color : Str, note : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	items: [0, 1, 2, 3].map(|i| new_item(i)),
	next: 4,
	on: True,
	mode: "a",
	a: 0,
	b: 0,
	color: "red",
	note: "",
}

new_item : U64 -> Item
new_item = |i| { id: "i${i.to_str()}", n: 0, tags: ["t${i.to_str()}", "u${i.to_str()}"] }

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

tags_lens : Lens(Item, List(Str))
tags_lens = Lens.new(|i| i.tags, |i, f| { ..i, tags: f(i.tags) })

item_view : View(Item)
item_view =
	el(
		"li",
		[class_of(|i| if (i.n > 0) "pos" else "zero")],
		[
			text_of(|i| "${i.id}:${i.n.to_str()}"),
			el("button", [class("inc"), on_click(|i| { ..i, n: i.n + 1 })], [text("+")]),
			el("button", [class("del"), on_click_remove({})], [text("x")]),
			# An item label (docs/BOINK_WRITES.md 3.7): `[].n` is `items[].n`, which keeps
			# the list. The item around it still refreshes.
			el("button", [class("ten"), on_click(|i| { ..i, n: i.n + 10 }).writes("[].n")], [text("+10")]),
			el(
				"button",
				[
					class("slow"),
					on_click_with(
						|i, ctx| {
							ctx.after!(300, |j| { ..j, n: j.n + 100 })
							i
						},
					),
				],
				[text("slow")],
			),
			# A shape write in an item: the item refreshes, its kept tags do not.
			el("button", [class("tag"), on_click_shape(|i| { ..i, n: i.n + 1, tags: i.tags.append("v${i.n.to_str()}") })], [text("tag")]),
			el("span", [], [scope("[].tags", each(tags_lens, |t| t, el("b", [], [text_of(|t| t)])))]),
		],
	)

counter : Str -> View(I64)
counter = |name| el("button", [attr("id", name), on_click(|n| n + 1)], [text_of(|n| "${name}=${n.to_str()}")])

branch : Str -> View(Model)
branch = |key|
	if key == "a" {
		el("i", [], [text("mode a")])
	} else if key == "b" {
		el("em", [], [text_of(|m| "mode b, ${m.items.len().to_str()} items")])
	} else {
		text("mode c")
	}

button : Str, (Model -> Model) -> View(Model)
button = |id, f| el("button", [attr("id", id), on_click(f)], [text(id)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			button("reverse", |m| { ..m, items: m.items.rev() }),
			button("rotate", |m| { ..m, items: m.items.take_last(1).concat(m.items.drop_last(1)) }),
			button("add", |m| { ..m, items: m.items.append(new_item(m.next)), next: m.next + 1 }),
			button("drop", |m| { ..m, items: m.items.drop_first(1) }),
			button("toggle", |m| { ..m, on: !m.on }),
			button("mode", |m| { ..m, mode: if (m.mode == "a") "b" else if (m.mode == "b") "c" else "a" }),
			button("paint", |m| { ..m, color: if (m.color == "red") "blue" else "red" }),
			el("ul", [], [scope("items", each(items_lens, |i| i.id, item_view))]),
			show(|m| m.on, el("p", [attr("id", "shown")], [text_of(|m| "count ${m.items.len().to_str()}")])),
			switch(|m| m.mode, branch),
			scope("a", focus(Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) }), counter("a"))),
			scope("b", focus(Lens.new(|m| m.b, |m, f| { ..m, b: f(m.b) }), counter("b"))),
			el("div", [attr("id", "styled"), style_of("color", |m| m.color), style_of("width", |_| "10px"), bool_of("hidden", |m| !m.on)], []),
			el("input", [attr("id", "note"), prop_of("value", |m| m.note), on_input(|v, m| { ..m, note: v }).writes("/note")], []),
		],
	)
