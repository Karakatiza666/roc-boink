app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, class, el, text, text_of]
import core.View
import core.Lens
import core.Ctx

# Milestone M0: the engine paths beyond the counter, headless (lists.txt): a keyed
# `each` with adds, removes and a reorder (MOVE), `show`, `switch`, attribute,
# property, boolean and style holes, an item handler and a `change` event.
Item : { id : Str, name : Str, done : Bool }

Model : { items : List(Item), draft : Str, mode : Str, next : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { items: [item(0, "milk"), item(1, "eggs")], draft: "", mode: "list", next: 2 }

item : U64, Str -> Item
item = |n, name| { id: "i${n.to_str()}", name, done: False }

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

add : Model -> Model
add = |m| if (m.draft.is_empty()) m else { ..m, items: m.items.append(item(m.next, m.draft)), draft: "", next: m.next + 1 }

view : View(Model)
view =
	el(
		"main",
		[Html.style_of("color", |m| if (m.items.len() > 2) "red" else "black")],
		[
			el("input", [attr("id", "draft"), Html.prop_of("value", |m| m.draft), Html.on_input(|v, m| { ..m, draft: v })], []),
			el("button", [attr("id", "add"), Html.on_click(add)], [text("Add")]),
			el("button", [attr("id", "reverse"), Html.on_click(|m| { ..m, items: m.items.rev() })], [text("Reverse")]),
			el("button", [attr("id", "mode"), Html.on_click(|m| { ..m, mode: if (m.mode == "list") "summary" else "list" })], [text("Mode")]),
			Html.switch(|m| m.mode, body),
			Html.show(|m| m.items.is_empty(), el("p", [attr("id", "empty")], [text("Nothing to do")])),
		],
	)

body : Str -> View(Model)
body = |mode|
	if mode == "list" {
		el("ul", [], [Html.each(items_lens, |t| t.id, row)])
	} else {
		el("p", [attr("id", "summary")], [text_of(|m| "${m.items.len().to_str()} items")])
	}

row : View(Item)
row =
	el(
		"li",
		[Html.class_of(|t| if (t.done) "done" else "todo"), Html.attr_of("data-id", |t| t.id)],
		[
			el("input", [attr("type", "checkbox"), Html.bool_of("checked", |t| t.done), Html.on("change", |v, t| { ..t, done: v == "true" })], []),
			el("span", [class("name")], [text_of(|t| t.name)]),
			el("button", [class("remove"), Html.on_click_remove({})], [text("x")]),
		],
	)
