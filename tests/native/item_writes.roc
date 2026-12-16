# RL2: an item handler with a Ctx, on the test host, in lists whose lens hides items: the
# model it leaves is compared, not only the view (the render law holds in a model whose
# hidden items moved). Each kind of `each`, and a list in a list (the item's index is at its
# own depth). An `expect` cannot run a handler with a Ctx (an effect), so this is a program;
# the writes of the zooms themselves are an expect of packages/core/Lift.roc.
app [main!] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
}

import pf.Stdout
import html.Html exposing [class, el, on_click_with, text]
import core.Ctx
import core.Lens
import core.Lift
import core.TestHost
import core.View

Item : { id : Str, on : Bool, n : U64 }

Group : { id : Str, on : Bool, items : List(Item) }

Model : { groups : List(Group), xs : List(Item), sel : Str, note : U64 }

items : List(Item)
items = [{ id: "a", on: Bool.True, n: 0 }, { id: "b", on: Bool.False, n: 0 }, { id: "c", on: Bool.True, n: 0 }, { id: "d", on: Bool.False, n: 0 }]

start : Model
start = {
	groups: [{ id: "g", on: Bool.False, items }, { id: "h", on: Bool.True, items }, { id: "i", on: Bool.True, items }],
	xs: items,
	sel: "",
	note: 0,
}

visible : Lens(Model, List(Item))
visible = Lens.filtered(Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) }), |_, x| x.on, |x| x.id)

groups : Lens(Model, List(Group))
groups = Lens.filtered(Lens.new(|m| m.groups, |m, f| { ..m, groups: f(m.groups) }), |_, g| g.on, |g| g.id)

inner : Lens(Group, List(Item))
inner = Lens.filtered(Lens.new(|g| g.items, |g, f| { ..g, items: f(g.items) }), |_, x| x.on, |x| x.id)

add : Item -> Item
add = |x| { ..x, n: x.n + 1 }

row : View(Item)
row = el("li", [], [el("button", [class("go"), on_click_with(|x, _ctx| add(x))], [text("go")])])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("ul", [class("each")], [Html.each(visible, |x| x.id, row)]),
			el("ul", [class("eq")], [Lift.each_eq(visible, |x| x.id, row)]),
			el("ul", [class("computed")], [Html.each_computed(visible, |x| x.id, row)]),
			el(
				"ul",
				[class("sel")],
				[Html.each_sel(visible, |x| x.id, Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) }), el("li", [], [el("button", [class("go"), on_click_with(|w, _ctx| w.map(add))], [text("go")])]))],
			),
			el(
				"ul",
				[class("with")],
				[
					Html.each_with(
						visible,
						|x| x.id,
						Lens.new(|m| m.note, |m, f| { ..m, note: f(m.note) }),
						el("li", [], [el("button", [class("go"), on_click_with(|p, _ctx| { local: add(p.local), shared: p.shared + 1 })], [text("go")])]),
					),
				],
			),
			el("ul", [class("nested")], [Html.each(groups, |g| g.id, el("li", [], [el("ul", [], [Html.each(inner, |x| x.id, row)])]))]),
		],
	)

# `start` with `n` counted up in the item `id` of the plain list (and the note `note`).
counted : Str, U64 -> Model
counted = |id, note| { ..start, xs: start.xs.map(|x| if (x.id == id) add(x) else x), note }

main! = |_args| {
	h = TestHost.start(view, start)
	# Each row of each kind of each, alone: the two visible items of the list.
	for (selector, note) in [(".each .go", 0), (".eq .go", 0), (".computed .go", 0), (".sel .go", 0), (".with .go", 1)] {
		for (nth, id) in [(0, "a"), (1, "c")] {
			h2 = h.fire_on_with!(selector, nth, "click", "", Ctx.none({}))
			expect_model!(h2, counted(id, note), "${selector} ${id}")?
		}
	}
	# The second item of the first visible group (stored group 1), and the first of the second.
	nested = |gid, iid| { ..start, groups: start.groups.map(|g| if (g.id == gid) { ..g, items: g.items.map(|x| if (x.id == iid) add(x) else x) } else g) }
	expect_model!(h.fire_on_with!(".nested .go", 1, "click", "", Ctx.none({})), nested("h", "c"), "nested h c")?
	expect_model!(h.fire_on_with!(".nested .go", 2, "click", "", Ctx.none({})), nested("i", "a"), "nested i a")?
	Stdout.line!("item writes: 12 models")
}

expect_model! = |h, want, label| if (h.model() == want and h.lawful()) Ok({}) else Err(WrongModel(label, Str.inspect(h.model())))
