app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import "../../../hostlib/test/urls.txt" as table : Str
import html.Html exposing [attr, attr_of, bool_of, class, computed, el, on_click, on_click_with, prop_of, show, text]
import core.View
import core.Ctx

# The `javascript:` URLs and the handler texts of a page (docs/RECIPES.md, "XSS"; tests/spec/specs/urls.scm).
#
# `#table`: each row of hostlib/test/urls.txt as a hole, a property and a static attribute. The
# render law of the check host holds runtime.js to `View.refuses` on every one of them; the
# class of a row (refuse, keep) holds both to the table. "bad" off: each hole has a good URL.
#
# `#links`: one place of each way that a URL runs or is followed. The URL names the place in
# the title of the page.
Model : { bad : Bool, frame : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { bad: Bool.False, frame: Bool.False }

rows : List({ want : Str, name : Str, url : Str })
rows =
	table.split_on("\n").keep_oks(
		|line|
			match line.split_on(" ") {
				["refuse" as want, name] | ["keep" as want, name] => Ok({ want, name, url: "" })
				["refuse" as want, name, url] | ["keep" as want, name, url] => Ok({ want, name, url: decoded(url) })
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

row : { want : Str, name : Str, url : Str } -> View(Model)
row = |r| {
	url_of = |m| if (m.bad) r.url else "/good"
	el("p", [class(r.want)], [el("b", [attr_of(r.name, url_of)], []), el("i", [prop_of(r.name, url_of)], []), el("u", [attr(r.name, r.url)], [])])
}

# The URL that writes `place` in the title, in the spelling of a careful attacker.
js : Str -> Str
js = |place| "\u(01) JavaScr\tipt:void(top.document.title = '${place}')"

# The text of a handler that writes `place` in the title.
handler : Str -> (Model -> Str)
handler = |place| |m| if (m.bad) "document.title = '${place}'" else ""

url : Str -> (Model -> Str)
url = |place| |m| if (m.bad) js(place) else "#good"

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "bad"), on_click(|m| { ..m, bad: !m.bad })], [text("bad")]),
			el("button", [attr("id", "frames"), on_click(|m| { ..m, frame: !m.frame })], [text("frames")]),
			el(
				"div",
				[attr("id", "links")],
				[
					el("a", [attr("id", "hole"), attr_of("href", url("hole"))], [text("hole")]),
					el("a", [attr("id", "prop"), prop_of("href", url("prop"))], [text("prop")]),
					el("a", [attr("id", "static"), attr("href", js("static"))], [text("static")]),
					# A static attribute of a view made from the model.
					computed(|m| m.bad, |bad| el("a", [attr("id", "derive"), attr("href", if (bad) js("derive") else "#good")], [text("derive")])),
					el(
						"svg",
						[attr("width", "200"), attr("height", "60")],
						[
							el("a", [attr("id", "svg"), attr_of("href", url("svg"))], [el("text", [attr("y", "20")], [text("svg")])]),
							el("a", [attr("id", "xlink"), attr("xlink:href", js("xlink"))], [el("text", [attr("y", "50")], [text("xlink")])]),
						],
					),
					# The target keeps the page: a form with no action loads the page in the frame.
					el("iframe", [attr("name", "sink"), attr("id", "sink")], []),
					el("form", [attr("target", "sink"), attr_of("action", url("form"))], [el("button", [attr("id", "form")], [text("form")])]),
					el("form", [attr("target", "sink")], [el("button", [attr("id", "formaction"), attr_of("formaction", url("formaction"))], [text("formaction")])]),
					# These run with no click.
					show(|m| m.frame, el("p", [attr("id", "framed")], [el("iframe", [attr_of("src", url("iframe"))], []), el("embed", [attr_of("src", url("embed"))], []), el("object", [attr_of("data", url("object"))], [])])),
				],
			),
			el(
				"button",
				[
					attr("id", "navigate"),
					on_click_with(
						|m, ctx| {
							ctx.navigate!(js("navigate"))
							m
						},
					),
				],
				[text("navigate")],
			),
			# The text of an event handler: a hole, a property, a static attribute, a flag, one of
			# SVG, and one that runs with no click.
			el(
				"div",
				[attr("id", "handlers")],
				[
					el("button", [attr("id", "on-hole"), attr_of("onclick", handler("hole"))], [text("on")]),
					el("button", [attr("id", "on-prop"), prop_of("ONCLICK", handler("prop"))], [text("on")]),
					el("button", [attr("id", "on-static"), attr("oNcLiCk", "document.title = 'static'"), bool_of("onfocus", |m| m.bad)], [text("on")]),
					el("svg", [], [el("text", [attr("id", "on-svg"), attr("y", "20"), attr_of("onClick", handler("svg"))], [text("on")])]),
					computed(|m| m.bad, |bad| el("img", [attr("alt", ""), attr("src", "data:,"), attr("onerror", if (bad) "document.title = 'error'" else "")], [])),
				],
			),
			el("div", [attr("id", "table")], rows.map(row)),
		],
	)
