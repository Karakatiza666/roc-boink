app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, bool_of, class, class_of, each, el, every, focus, on_click, on_click_with, on_input, prop_of, scope, show, style_of, switch, text, text_of]
import core.View
import core.Lens
import core.Ctx

# The hydration example (docs 11.7). The build renders this view to HTML with
# the wasm (scripts/prerender.mjs), serve.mjs puts it in the page, and the
# runtime adopts the server nodes (`hydrate: true`). The view has the text
# cases the HTML parser joins: static text next to a hole, two holes next to
# each other, an empty hole, and text before an `each`.
Item : { id : Str, n : I64, tags : List(Str) }

Model : { name : Str, empty : Str, items : List(Item), next : U64, on : Bool, mode : Str, a : I64, ticks : I64, link : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	name: "Ada",
	empty: "",
	items: [0, 1, 2].map(|i| new_item(i)),
	next: 3,
	on: True,
	mode: "a",
	a: 0,
	ticks: 0,
	# A URL the page must not have: the server render and the runtime refuse it.
	link: "javascript:void(document.title = 'ran')",
}

new_item : U64 -> Item
new_item = |i| { id: "i${i.to_str()}", n: 0, tags: ["t${i.to_str()}"] }

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

tags_lens : Lens(Item, List(Str))
tags_lens = Lens.new(|i| i.tags, |i, f| { ..i, tags: f(i.tags) })

item_view : View(Item)
item_view =
	el(
		"li",
		[class_of(|i| if i.n > 0 "pos" else "zero")],
		[
			text_of(|i| i.id),
			text(": "),
			text_of(|i| i.n.to_str()),
			el("button", [class("inc"), on_click(|i| { ..i, n: i.n + 1 })], [text("+")]),
			scope("[].tags", each(tags_lens, |t| t, el("b", [], [text_of(|t| t)]))),
		],
	)

branch : Str -> View(Model)
branch = |key|
	if key == "a" {
		el("i", [], [text("mode a")])
	} else {
		text_of(|m| "mode b, ${m.items.len().to_str()} items")
	}

view : View(Model)
view =
	el(
		"div",
		[attr("id", "top")],
		[
			el("p", [attr("id", "hello")], [text("Hello, "), text_of(|m| m.name), text("!")]),
			el("p", [attr("id", "pair")], [text_of(|m| m.name), text_of(|m| m.empty), text_of(|m| m.mode), text("<&>")]),
			el("input", [attr("id", "name"), prop_of("value", |m| m.name), on_input(|v, m| { ..m, name: v }).writes("name")], []),
			el("button", [attr("id", "add"), on_click(|m| { ..m, items: m.items.append(new_item(m.next)), next: m.next + 1 })], [text("add")]),
			el("button", [attr("id", "toggle"), on_click(|m| { ..m, on: !m.on })], [text("toggle")]),
			el("button", [attr("id", "mode"), on_click(|m| { ..m, mode: if m.mode == "a" "b" else "a" })], [text("mode")]),
			el("button", [attr("id", "reverse"), on_click(|m| { ..m, items: m.items.rev() })], [text("reverse")]),
			# The anchor of this `show` comes before the items. The static render has no anchor, so hydration adds it.
			el("ul", [], [text("items:"), show(|m| !m.on, el("li", [attr("id", "none")], [text("off")])), scope("items", each(items_lens, |i| i.id, item_view))]),
			# Rows directly in a table: the view and the server HTML both have the tbody the parser adds.
			el("table", [attr("id", "tab")], [scope("items", each(items_lens, |i| i.id, el("tr", [], [el("td", [], [text_of(|i| i.id)])])))]),
			show(|m| m.on, el("p", [attr("id", "shown"), style_of("color", |_| "green"), bool_of("hidden", |_| False)], [text_of(|m| "count ${m.items.len().to_str()}")])),
			show(|m| !m.on, el("p", [attr("id", "off")], [text("off")])),
			el("div", [attr("id", "branch")], [switch(|m| m.mode, branch)]),
			scope("a", focus(Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) }), el("button", [attr("id", "a"), on_click(|n| n + 1)], [text_of(|n| "a=${n.to_str()}")]))),
			el("span", [attr("id", "ticks")], [text_of(|m| m.ticks.to_str())]),
			# A style element's text is raw text: the static render and the templates write it
			# with no escapes, so `>` stays a child combinator in the server HTML too.
			el("style", [], [text("#top > #ticks { color: rgb(1, 2, 3) } /* a < b && c */")]),
			el("a", [attr("id", "link"), attr_of("href", |m| m.link)], [text("link")]),
			# An animation cannot give a link that URL either.
			el("svg", [attr("width", "90"), attr("height", "20")], [el("a", [attr("id", "svg-link"), attr("href", "#good")], [el("text", [attr("y", "15")], [text("link")]), el("set", [attr("attributeName", "href"), attr_of("to", |m| m.link)], [])])]),
			el(
				"button",
				[
					attr("id", "go"),
					on_click_with(
						|m, ctx| {
							ctx.navigate!(m.link)
							m
						},
					),
				],
				[text("go")],
			),
			every(100000, |_, m| { ..m, ticks: m.ticks + 1 }),
		],
	)
