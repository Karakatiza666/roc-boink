app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import "../../../hostlib/test/urls.txt" as table : Str
import html.Html exposing [attr, attr_of, class, computed, el, on_click, prop_of, show, text]
import core.View
import core.Ctx

# The `javascript:` URLs that an SVG animation writes in a link (docs/RECIPES.md, "XSS";
# tests/spec/specs/anim_urls.scm).
#
# `#links`: a link for each way that an animation gives it a URL, which names the way in the
# title of the page. "bad" off: each hole has a good URL. "late": an animation that is added to
# the page, and the attributeName of one, after the URLs.
#
# `#table`: each row of hostlib/test/urls.txt with a tag, as a hole, a property and a static
# attribute; `#svg-table`: the rows of `set` and `animate` in SVG (the render law holds runtime.js to `View.refuses`).
Model : { bad : Bool, late : Bool, prefix : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { bad: Bool.False, late: Bool.False, prefix: Bool.False }

rows : List({ want : Str, tag : Str, name : Str, url : Str })
rows =
	table.split_on("\n").keep_oks(
		|line|
			match line.split_on(" ") {
				["refuse-in", tag, name, url] => Ok({ want: "refuse", tag, name, url: decoded(url) })
				["keep-in", tag, name, url] => Ok({ want: "keep", tag, name, url: decoded(url) })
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

row : Str -> ({ want : Str, tag : Str, name : Str, url : Str } -> View(Model))
row = |box| |r| {
	url_of = |m| if (m.bad) r.url else "/good"
	el(box, [class(r.want)], [el(r.tag, [attr_of(r.name, url_of)], []), el(r.tag, [prop_of(r.name, url_of)], []), el(r.tag, [attr(r.name, r.url)], [])])
}

# The URL that writes `place` in the title, in the spelling of a careful attacker.
js : Str -> Str
js = |place| "\u(01) JavaScr\tipt:void(top.document.title = '${place}')"

url : Str -> (Model -> Str)
url = |place| |m| if (m.bad) js(place) else "#good"

link : Str, U64, View(Model) -> View(Model)
link = |place, y, animation| el("a", [attr("id", place), attr("href", "#good")], [el("text", [attr("y", y.to_str())], [text(place)]), animation])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "bad"), on_click(|m| { ..m, bad: !m.bad })], [text("bad")]),
			el("button", [attr("id", "late"), on_click(|m| { ..m, late: Bool.True })], [text("late")]),
			el("button", [attr("id", "prefix-button"), on_click(|m| { ..m, prefix: Bool.True })], [text("prefix")]),
			el(
				"svg",
				[attr("id", "links"), attr("width", "200"), attr("height", "400")],
				[
					link("static", 20, el("set", [attr("attributeName", "href"), attr("to", js("static"))], [])),
					link("hole", 44, el("set", [attr("attributeName", "href"), attr_of("to", url("hole"))], [])),
					link("prop", 68, el("set", [attr("attributeName", "href"), prop_of("TO", url("prop")), attr_of("to", url("prop"))], [])),
					link("derive", 92, computed(|m| m.bad, |bad| el("set", [attr("attributeName", "href"), attr("to", if (bad) js("derive") else "#good")], []))),
					link("from", 116, el("animate", [attr("attributeName", "href"), attr("dur", "1000s"), attr("to", "#good"), attr_of("from", url("from"))], [])),
					link("to", 140, el("animate", [attr("attributeName", "href"), attr("dur", "0.05s"), attr("fill", "freeze"), attr_of("to", url("to"))], [])),
					link("by", 164, el("animate", [attr("attributeName", "href"), attr("dur", "1000s"), attr_of("by", url("by"))], [])),
					link("first", 188, el("animate", [attr("attributeName", "href"), attr("dur", "1000s"), attr_of("values", |m| "${url("first")(m)};#good")], [])),
					link("later", 212, el("animate", [attr("attributeName", "href"), attr("dur", "1000s"), attr("keyTimes", "0;0.00001"), attr("calcMode", "discrete"), attr_of("values", |m| "#good; ${url("later")(m)}")], [])),
					link("name", 236, el("set", [attr_of("to", url("name")), attr_of("attributeName", |m| if (m.bad) "href" else "class")], [])),
					link("after", 260, el("set", [attr("to", js("after")), attr_of("attributeName", |m| if (m.late) "href" else "class")], [])),
					link("xlink", 284, el("set", [attr("attributeName", "xlink:href"), attr_of("to", url("xlink"))], [])),
					link("prefix", 308, show(|m| m.prefix, el("x:set", [attr("attributeName", "href"), attr_of("to", url("prefix"))], []))),
					link("added", 332, show(|m| m.late, el("set", [attr("attributeName", "href"), attr_of("to", url("added"))], []))),
				],
			),
			# What an animation writes that is no URL, and the same attributes of no animation.
			el("svg", [attr("id", "kept")], [el("animate", [attr("attributeName", "opacity"), attr_of("values", |_| "0;1")], []), el("set", [attr("attributeName", "fill"), attr("to", "red")], []), el("g", [attr_of("to", |_| js("kept"))], [])]),
			el("div", [attr("id", "table")], rows.map(row("p"))),
			el("svg", [attr("id", "svg-table")], rows.keep_if(|r| r.tag == "set" or r.tag == "animate").map(row("g"))),
		],
	)
