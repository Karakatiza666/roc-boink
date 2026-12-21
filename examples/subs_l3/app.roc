app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, class, each, el, every, on_click, on_click_remove, show, switch, text, text_of]
import core.View
import core.Lens
import core.Ctx

# A test app for subscription lifetimes (tests/e2e/subs_test.roc):
# an `every` in each item of an `each`, in a `show` branch and in a `switch`
# branch. A subscription runs while its block is mounted.
Item : { id : Str, ticks : U64 }

Model : { items : List(Item), on : Bool, mode : Str, shown : U64, branch : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { items: [{ id: "a", ticks: 0 }, { id: "b", ticks: 0 }], on: True, mode: "a", shown: 0, branch: 0 }

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

item_view : View(Item)
item_view =
	el(
		"li",
		[attr("id", "item")],
		[
			text_of(|i| "${i.id}:${i.ticks.to_str()}"),
			el("button", [class("del"), on_click_remove({})], [text("x")]),
			every(50, |_, i| { ..i, ticks: i.ticks + 1 }),
		],
	)

branch : Str -> View(Model)
branch = |key|
	if key == "a" {
		el("i", [], [text("mode a"), every(50, |_, m| { ..m, branch: m.branch + 1 })])
	} else {
		el("i", [], [text("mode b")])
	}

button : Str, (Model -> Model) -> View(Model)
button = |id, f| el("button", [attr("id", id), on_click(f)], [text(id)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			button("toggle", |m| { ..m, on: !m.on }),
			button("mode", |m| { ..m, mode: if (m.mode == "a") "b" else "a" }),
			button("reverse", |m| { ..m, items: m.items.rev() }),
			el("ul", [], [each(items_lens, |i| i.id, item_view)]),
			show(|m| m.on, el("p", [attr("id", "shown")], [text("shown"), every(50, |_, m| { ..m, shown: m.shown + 1 })])),
			switch(|m| m.mode, branch),
			el("p", [attr("id", "shown-ticks")], [text_of(|m| m.shown.to_str())]),
			el("p", [attr("id", "branch-ticks")], [text_of(|m| m.branch.to_str())]),
		],
	)
