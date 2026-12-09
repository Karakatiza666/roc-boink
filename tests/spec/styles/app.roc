app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import "../../../hostlib/test/styles.txt" as table : Str
import html.Html exposing [attr, class, el, on_click, style_of, text]
import core.View
import core.Ctx

# The style properties of a page (docs/RECIPES.md, "XSS"; tests/spec/specs/styles.scm): a style
# hole sets one property.
#
# `#table`: each row of hostlib/test/styles.txt between two others. The render law of the check
# host holds the engine to `View.keeps_style` on every one of them; the class of a row (keep,
# refuse) holds both to the table. "bad" off: each hole has a good value.
#
# `#places`: values that try to set the width of their element, which is 100 px.
Model : { bad : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { bad: Bool.False }

rows : List({ want : Str, name : Str, value : Str })
rows =
	table.split_on("\n").keep_oks(
		|line|
			match line.split_on(" ") {
				["refuse" as want, name] | ["keep" as want, name] => Ok({ want, name: decoded(name), value: "" })
				["refuse" as want, name, value] | ["keep" as want, name, value] => Ok({ want, name: decoded(name), value: decoded(value) })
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

row : { want : Str, name : Str, value : Str } -> View(Model)
row = |r| el("p", [class(r.want), style_of("top", |_| "1px"), style_of(r.name, |m| if (m.bad) r.value else "red"), style_of("--after", |_| "1")], [])

# An element whose `color` is `value`, or a good one, then a declaration of its own.
place : Str, Str -> View(Model)
place = |id, value| el("p", [attr("id", id), style_of("color", |m| if (m.bad) value else "rgb(1, 2, 3)"), style_of("height", |_| "9px")], [])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text("#places p { width: 100px; height: 1px; color: rgb(9, 9, 9) }")]),
			el("button", [attr("id", "bad"), on_click(|m| { ..m, bad: !m.bad })], [text("bad")]),
			el(
				"div",
				[attr("id", "places")],
				[
					place("semicolon", "red; width: 7px"),
					place("escape", "red;w\\69 dth: 7px"),
					place("string", "\"a\"; width: 7px"),
					place("important", "red !important"),
					place("block", "{a} width: 7px"),
					place("open", "\"x"),
					place("comment", "red /*"),
					place("url", "url(x"),
					place("bracket", "(x"),
					# The property's own value: a function, a string, a token that has a `;`.
					el("p", [attr("id", "image"), style_of("background-image", |m| if (m.bad) "url(data:image/gif;base64,AA==)" else "none"), style_of("height", |_| "9px")], []),
					# Two values that meet: the first opens a string, the second closes it.
					el("p", [attr("id", "joined"), style_of("color", |m| if (m.bad) "\"x" else "red"), style_of("--x", |m| if (m.bad) "\"; width: 7px; --y: \"" else "1"), style_of("height", |_| "9px")], []),
					# The name of a declaration.
					el("p", [attr("id", "name"), style_of("width:7px;x", |_| "1"), style_of("height", |_| "9px")], []),
				],
			),
			el("div", [attr("id", "table")], rows.map(row)),
		],
	)
