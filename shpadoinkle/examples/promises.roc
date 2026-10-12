app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	shp: "../../package/core.roc",
}

import shp.Html exposing [attr, each, el, focus_keyed, on_click, on_click_at, on_click_with, text, text_of]
import shp.Lens
import shp.Ctx

# A test app for the debug check (shpadoinkle/tests/e2e/promises_test.roc).
# Each button breaks one promise the types do not enforce (docs 6.7) on purpose:
# duplicate `each` keys, overlapping `focus_keyed` lenses, a quiet handler
# that changes a list, and a reply that captures the model. Do not copy these patterns.
# `log` is built at run time: a constant list has no refcount (docs 10).
Model : { items : List(Str), a : I64, log : List(Str), first : Str }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| { items: ["k0", "k1"], a: 0, log: [flags, Str.concat(flags, "a log line long enough for the heap")], first: "" }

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
			# Wrong: the reply keeps the model of the click, so the next write to `log` copies it.
			el(
				"button",
				[
					attr("id", "capture"),
					on_click_with(
						|m, ctx| {
							ctx.after!(600_000, |_| m)
							m
						},
					),
				],
				[text_of(|m| "capture ${m.log.len().to_str()}")],
			),
			el("button", [attr("id", "log"), on_click(|m| { ..m, log: m.log.append("x") })], [text("log")]),
			# Right: two parts of the model share a string. That is not a capture.
			el("button", [attr("id", "share"), on_click(|m| { ..m, first: m.log.get(1) ?? "" })], [text_of(|m| "share ${m.first}")]),
		],
	)
