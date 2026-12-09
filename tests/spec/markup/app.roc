app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import "../../../hostlib/test/markup.txt" as table : Str
import html.Html exposing [attr, class, el, on_click, show, text, text_of]
import core.View
import core.Ctx

# Void and raw text elements (docs/RECIPES.md, "XSS"; tests/spec/specs/markup.scm): void and raw
# text go by the ASCII-lowercased tag, in HTML only, in the engine, the hosts and the static render.
#
# `#rows`: each row of hostlib/test/markup.txt in its place (an SVG tag in lower case only), its
# element once with the row's text as static text (`.s`) and once from the model (`.h`; after
# `#flip` the model gives `y`). The render law holds the hosts to the static render on every row;
# no text of a row makes an element (`b`, `i`). `#fx`: a `STYLE` in a place, whose stylesheet hides the `i` after the place
# only when its text is read as the static render writes it (`&amp;`, `<` and `>` in the text): raw
# where it is HTML, escaped in `svg` (whose `style` a browser applies too). Its `<` starts a tag that
# runtime.js `build` can make: a render with the text raw in `svg` is then a law failure, not a throw
# in the law check, which no step after the mount tells.
#
# `#one`: one void element, one raw text that would end its element, one end tag in upper case;
# static, in HTML, with no hole, so a wrong reading is a tree that the law compares and not a throw.
#
# The page mounts with none of the three: each is made by its button (`#show-one`, `#show-fx`,
# `#show-rows`), so a host that reads them otherwise mounts all the same, and the spec fails at a step.
Model : { n : U64, one : Bool, fx : Bool, rows : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0, one: Bool.False, fx: Bool.False, rows: Bool.False }

rows : List({ place : Str, tag : Str, text : Str })
rows =
	table.split_on("\n").keep_oks(
		|line|
			match line.split_on(" ") {
				# Not a foreign tag with upper case: the HTML parser folds it, the hosts keep it, so
				# the check host's nesting line would fail the law (a limit of foreign names).
				[place, tag, txt, _] if !place.starts_with("#") and (place != "svg" or tag == tag.with_ascii_lowercased()) => Ok({ place, tag: decoded(tag), text: decoded(txt) })
				_ => Err(NoRow)
			},
	)

# `%XX` as the byte.
decoded : Str -> Str
decoded = |s| {
	var $out = []
	var $hex = []
	var $left = 0.U64
	for b in s.to_utf8() {
		if $left > 0 {
			$hex = $hex.append(if (b >= 'A') b - 'A' + 10 else b - '0')
			$left = $left - 1
			if $left == 0 {
				$out = $out.append($hex.fold(0.U8, |acc, d| acc * 16 + d))
				$hex = []
			}
		} else if b == '%' {
			$left = 2
		} else {
			$out = $out.append(b)
		}
	}
	Str.from_utf8_lossy($out)
}

# The elements `kids` in place `place`.
placed : Str, List(View(Model)) -> View(Model)
placed = |place, kids|
	match place {
		"svg" => el("svg", [], kids)
		"math" => el("math", [], kids)
		"fo" => el("svg", [], [el("foreignObject", [], kids)])
		"mtext" => el("math", [], [el("mtext", [], kids)])
		_ => el("div", [], kids)
	}

# An HTML void element of a row has the class `void`.
is_void : Str, Str -> Bool
is_void = |place, tag|
	(place == "html" or place == "fo" or place == "mtext")
	and ["area", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"].contains(tag.with_ascii_lowercased())

row : { place : Str, tag : Str, text : Str } -> View(Model)
row = |r| {
	kind = if (is_void(r.place, r.tag)) "void" else "other"
	el(
		"div",
		[class("row")],
		[
			placed(
				r.place,
				[
					el(r.tag, [class("s ${kind}")], [text(r.text)]),
					el(r.tag, [class("h ${kind}")], [text_of(|m| if (m.n % 2 == 0) r.text else "y")]),
				],
			),
		],
	)
}

# A `STYLE` in a place, and the `i` its stylesheet hides, after the place.
effect : Str -> View(Model)
effect = |place|
	el(
		"div",
		[],
		[
			placed(place, [el(if (place == "svg") "style" else "STYLE", [], [text("/* &amp; <u> */ #fx-${place} > i { display: none }")])]),
			el("p", [attr("id", "fx-${place}")], [el("i", [], [text("shown")])]),
		],
	)

# The end tag in upper case is the last, as a reader that misses it takes the rest as its text.
one : View(Model)
one = el("div", [attr("id", "one")], [el("BR", [], [text("x")]), el("style", [], [text("</style><b>x</b>")]), el("STYLE", [], [text("a<b")])])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "flip"), on_click(|m| { ..m, n: m.n + 1 })], [text("flip")]),
			el("button", [attr("id", "show-one"), on_click(|m| { ..m, one: Bool.True })], [text("one")]),
			el("button", [attr("id", "show-fx"), on_click(|m| { ..m, fx: Bool.True })], [text("fx")]),
			el("button", [attr("id", "show-rows"), on_click(|m| { ..m, rows: Bool.True })], [text("rows")]),
			show(|m| m.rows, el("div", [attr("id", "rows")], rows.map(row))),
			show(|m| m.fx, el("div", [attr("id", "fx")], ["html", "fo", "mtext", "svg"].map(effect))),
			show(|m| m.one, one),
		],
	)
