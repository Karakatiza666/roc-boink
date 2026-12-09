app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of, on_click]
import core.View
import core.Attr
import core.Lens
import core.Ctx
import core.Io

# XS1d (docs/BOINK_CONSOLIDATE.md): author markup that an HTML parser's tree construction
# moves (foster parenting, implied end tags, the adoption agency), in a plain Roc view, on the
# web and Blitz hosts (tests/parity/specs/misplaced.scm; the template route is
# tests/parity/misplaced_tpl). Every host builds a template's HTML with no parser rules, so
# the nesting stays as the view has it. `#next` steps through the cases (`keys`); each case
# is mounted in five places at once: plain (in the case's own template), in an `each` item,
# in a `show`, in the two parts of an `await` (pending and settled), and through a helper
# function (plain Roc has no snippet: the helper's markup is part of the caller's template).
# Each place has a text hole in or next to the moved node (`#t-PLACE`) and a sibling after it
# with a hole (`#after-PLACE`). `#go` (and a click on `#t-plain`) appends "?" to every `s` and
# "!" to `c`.
Row : { k : Str, s : Str }

Model : { key : Str, on : Bool, s : Str, c : Str, rows : List(Row) }

keys : List(Str)
keys = ["a", "b1", "b2", "d", "e", "g", "h", "j", "k"]

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { key: "a", on: Bool.True, s: "S", c: "C", rows: [{ k: "r", s: "S" }] }

bump : Model -> Model
bump = |m| { ..m, s: m.s.concat("?"), c: m.c.concat("!"), rows: m.rows.map(|r| { ..r, s: r.s.concat("?") }) }

# The key after `k` in `keys` (the last stays).
next_key : Str -> Str
next_key = |k| {
	rest = keys.drop_first(1)
	pairs = keys.map_with_index(|x, i| (x, rest.get(i) ?? x))
	match pairs.find_first(|(x, _)| x == k) {
		Ok((_, n)) => n
		Err(_) => k
	}
}

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

# The moved markup of case `k` at place `p`, with the hole `hole` and the handler `act` on
# `#t-PLACE`. a: span in table; b1: text and a hole in table; b2: text and a hole in tr;
# d: tr outside a table; e: td outside a table; g: p in p; h: a in a; j: div in p (implied
# end tag); k: text in a table before two siblings, the second with the hole (a mis-bind, not
# an abort: html5ever's foster parenting shifts the siblings by one).
moved : Str, Str, View(a), List(Attr(a)) -> View(a)
moved = |k, p, hole, act| {
	t = [attr("id", "t-${p}")].concat(act)
	match k {
		"a" => el("table", [], [el("span", t, [hole])])
		"b1" => el("table", [], [text("X"), hole, el("tr", [], [el("td", t, [text("c")])])])
		"b2" => el("table", [], [el("tr", [], [text("X"), hole, el("td", t, [text("c")])])])
		"d" => el("div", [], [el("tr", t, [el("td", [], [hole])])])
		"e" => el("div", [], [el("td", t, [hole])])
		"g" => el("p", [], [el("p", t, [hole])])
		"h" => el("a", [], [el("a", t, [hole])])
		"j" => el("p", [], [el("div", t, [hole])])
		_ => el("div", [], [el("table", [], [text("X")]), el("i", [], [text("i")]), el("b", t, [hole])])
	}
}

after : Str -> View(Model)
after = |p| el("b", [attr("id", "after-${p}")], [text_of(|m| m.c)])

# One place of the case: a wrapper `#r-PLACE` with the moved markup and the sibling.
place : Str, Str -> View(Model)
place = |k, p| el("div", [attr("id", "r-${p}")], [moved(k, p, text_of(|m| m.s), []), after(p)])

# The helper route: a plain Roc function, inlined into the caller's template.
helper : Str -> View(Model)
helper = |k| place(k, "fn")

wait! : Str, Io({}) => Try(Str, [Canceled])
wait! = |k, io| {
	io.sleep!(1)?
	Ok(k)
}

item : Str -> View(Row)
item = |k| el("div", [attr("id", "r-each")], [moved(k, "each", text_of(|r| r.s), []), el("b", [attr("id", "after-each")], [text_of(|r| r.s)])])

part : Str -> View(Model)
part = |k|
	el(
		"div",
		[attr("id", "case")],
		[
			el("div", [attr("id", "r-plain")], [moved(k, "plain", text_of(|m| m.s), [on_click(bump)]), after("plain")]),
			Html.each(rows_lens, |r| r.k, item(k)),
			Html.show(|m| m.on, place(k, "if")),
			Html.await(|m| m.key, wait!, place(k, "pend"), |_v| place(k, "await"), |_| text("failed")),
			helper(k),
		],
	)

view : View(Model)
view =
	el(
		"div",
		[attr("id", "root")],
		[
			el("button", [attr("id", "go"), on_click(bump)], [text("go")]),
			el("button", [attr("id", "next"), on_click(|m| { ..m, key: next_key(m.key) })], [text("next")]),
			el("p", [attr("id", "key")], [text_of(|m| m.key)]),
			Html.switch(|m| m.key, part),
		],
	)
