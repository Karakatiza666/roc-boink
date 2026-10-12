app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	shp: "../../package/core.roc",
}

import shp.Html exposing [el, text, text_of, attr, on_click, on_click_at, each, focus_keyed]
import shp.Lens
import shp.Ctx

# A test app for the debug check (shpadoinkle/tests/e2e/promises_test.roc).
# Each button breaks one promise the types do not enforce (docs 6.7) on purpose:
# duplicate `each` keys, overlapping `focus_keyed` lenses, and a quiet handler
# that changes a list. Do not copy these patterns.
Model : { items : List(Str), a : I64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { items: ["k0", "k1"], a: 0 }

items_lens : Lens(Model, List(Str))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

# Both keyed scopes use this lens, so they are not disjoint.
a_lens : Lens(Model, I64)
a_lens = Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) })

view : Html(Model)
view =
	el(
		"div",
		[],
		[
			# Wrong: the new key is the key of item 0.
			el("button", [attr("id", "dup"), on_click(|m| { ..m, items: m.items.append("k0") })], [text("dup")]),
			# Wrong: a quiet handler that writes the list the each shows.
			el("button", [attr("id", "quiet"), on_click_at(items_lens, |xs| xs.append("q${xs.len().to_str()}"))], [text("quiet")]),
			# Fix the list again with a root handler.
			el("button", [attr("id", "reset"), on_click(|m| { ..m, items: ["k0", "k1"] })], [text("reset")]),
			el("ul", [], [each(items_lens, |k| k, el("li", [], [text_of(|k| k)]))]),
			# Wrong: "x" and "y" claim disjoint lenses, but both read `a`.
			focus_keyed("x", a_lens, el("button", [attr("id", "x"), on_click(|n| n + 1)], [text_of(|n| "x=${n.to_str()}")])),
			focus_keyed("y", a_lens, el("span", [attr("id", "y")], [text_of(|n| "y=${n.to_str()}")])),
		],
	)
