app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text, text_of]
import core.Ctx
import core.View

# RX1 (tests/spec/specs/raw_text.scm, raw_text_web.scm): a raw text element (`style`, `script`)
# whose children are a text hole and other text is one text node, its children's texts in
# order. Before, the anchor of the hole was part of the parser's one text node, so the mount
# threw. `#css-a`: static text and a hole; `#css-b`: two holes; `#js`: a script with static
# text and a hole that changes after the mount (a comment, so running it does nothing). Each
# stylesheet hides its paragraph (`#t-a`, `#t-b`) until `#next` writes `block`: the web runner
# reads no text of a `style`, so it reads what the stylesheet does. `#title`, `#area`: RCDATA
# elements with static text and a hole, which were not broken. `#bad` writes a value that would
# end the `style`: the whole text of `#css-a` is empty, so `#t-a` shows.
Model : { a : Str, b : Str, n : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { a: "none", b: "none", n: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "next"), on_click(|m| { ..m, a: "block", b: "block", n: m.n + 1 })], [text("next")]),
			el("button", [attr("id", "bad"), on_click(|m| { ..m, a: "</style><b id=\"bad-b\">x</b>" })], [text("bad")]),
			el("style", [attr("id", "css-a")], [text("#t-a { display: "), text_of(|m| m.a), text(" }")]),
			el("style", [attr("id", "css-b")], [text_of(|_| "#t-b { display: "), text_of(|m| "${m.b} }")]),
			el("script", [attr("id", "js")], [text("/* n="), text_of(|m| m.n.to_str()), text(" */")]),
			el("title", [attr("id", "title")], [text("T "), text_of(|m| m.b)]),
			el("textarea", [attr("id", "area")], [text("v="), text_of(|m| m.b)]),
			el("p", [attr("id", "t-a")], [text("a")]),
			el("p", [attr("id", "t-b")], [text("b")]),
		],
	)
