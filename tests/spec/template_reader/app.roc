app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text, text_of]
import core.View
import core.Ctx

# The template reader of runtime.js (tests/spec/specs/template_reader.scm, row TR1).
#
# `#t`: a `template` with a text hole and an element hole in it. runtime.js reads its children
# into `.content` (as the HTML parser does), so the ref walk of a clone steps into `.content`.
# `#after`: a hole after the `template`. The render law compares the page with the static
# render: its canon reads a `template`'s `.content`.
Model : { n : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "inc"), on_click(|m| { n: m.n + 1 })], [text("inc")]),
			el(
				"template",
				[attr("id", "t")],
				[el("p", [attr("title", "x")], [text("in "), text_of(|m| m.n.to_str())]), el("b", [], [text_of(|m| "b${m.n.to_str()}")])],
			),
			el("p", [attr("id", "after")], [text_of(|m| m.n.to_str())]),
		],
	)
