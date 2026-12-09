app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import "../../../hostlib/test/names.txt" as table : Str
import html.Html exposing [attr, attr_of, bool_of, class, el, on_click, prop_of, switch, text, text_of]
import core.View
import core.Ctx

# The names of a page (docs/RECIPES.md, "XSS"; tests/spec/specs/names.scm): a name that would
# end its tag or start another attribute is no name.
#
# `#table`: each row of hostlib/test/names.txt. The render law of the check host holds the
# engine to `View.keeps_tag` and `View.keeps_name` on every one of them; the class of a row
# (keep, refuse) holds both to the table. The markup of `#places` writes the title of the page.
Model : { n : U64, name : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0, name: "good" }

rows : List({ want : Str, kind : Str, name : Str })
rows =
	table.split_on("\n").keep_oks(
		|line|
			match line.split_on(" ") {
				["refuse" as want, kind] | ["keep" as want, kind] => Ok({ want, kind, name: "" })
				["refuse" as want, kind, name] | ["keep" as want, kind, name] => Ok({ want, kind, name: decoded(name) })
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

# The sentinel `c` is the last attribute: it is there when the names before it are only names.
row : { want : Str, kind : Str, name : Str } -> View(Model)
row = |r|
	if r.kind == "tag" {
		el("div", [class("tag ${r.want}")], [el(r.name, [attr("a", "1"), attr_of("b", |m| m.n.to_str()), attr("c", "1")], [text("t"), text_of(|m| m.n.to_str())]), el("i", [], [])])
	} else {
		el(
			"div",
			[class("attr ${r.want}")],
			[
				el("b", [attr(r.name, "1"), attr("c", "1")], []),
				el("b", [attr_of(r.name, |m| m.n.to_str()), attr("c", "1")], []),
				el("b", [prop_of(r.name, |m| m.n.to_str()), attr("c", "1")], []),
				el("b", [bool_of(r.name, |_| Bool.True), attr("c", "1")], []),
				el("svg", [], [el("g", [attr(r.name, "1"), attr("c", "1")], [])]),
			],
		)
	}

image : Str
image = "img src=\"data:,\" onerror=\"document.title='ran'\""

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "bad"), on_click(|m| { ..m, name: "bad" })], [text("bad")]),
			el("p", [attr("id", "n")], [text_of(|m| m.n.to_str())]),
			el(
				"div",
				[attr("id", "places")],
				[
					# A refused tag keeps its attributes, holes, handlers and children.
					el("p><img", [attr("id", "kept"), attr_of("title", |m| m.n.to_str()), on_click(|m| { ..m, n: m.n + 1 })], [text("kept "), text_of(|m| m.n.to_str()), el("b", [], [text("child")])]),
					# The names come from the model.
					switch(
						|m| m.name,
						|name|
							if name == "good" {
								el("p", [attr("id", "good")], [])
							} else {
								el(
									"div",
									[attr("id", "named")],
									[
										el(image, [], []),
										el("p><${image}><p", [], []),
										el("svg/onload=document.title='ran'", [], []),
										el("p", [attr("x><${image}", "1")], []),
										el("p", [attr_of("x><${image}", |_| "1")], []),
										el("p", [attr("x style=\"color:red\" y", "1")], []),
										el("iframe", [attr("x\tsrcdoc", "<script>top.document.title='ran'</script>")], []),
										# A no-break space is in a name: no attribute starts after it.
										el("iframe", [attr("x\u(a0)srcdoc", "<script>top.document.title='ran'</script>")], []),
									],
								)
							},
					),
				],
			),
			el("div", [attr("id", "table")], rows.map(row)),
		],
	)
