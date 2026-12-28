app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.View
import core.Ctx

# A script's click on an inline element hits the element, also when it wraps: the box around
# its two parts has its centre on other content. inline_click.scm clicks inline elements
# after replaced and atomic boxes, wrapped, right to left and scrolled.
Model : { log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: "" }

css : Str
css = "body { margin: 0; font-size: 16px; } p { margin: 0; width: 460px; } .narrow { width: 340px; } .block { display: inline-block; width: 40px; height: 40px; background: teal; } .scroll { height: 30px; overflow: auto; }"

said : Str, Str -> View(Model)
said = |name, words| el("b", [attr("id", name), Html.on_click(|m| { ..m, log: "${m.log}${name} " })], [text(words)])

hit : Str -> View(Model)
hit = |name| said(name, "${name}-target")

after : View(Model), Str -> View(Model)
after = |neighbour, name| el("p", [], [neighbour, hit(name)])

view : View(Model)
view =
	el("main", [], [
		el("style", [], [text(css)]),
		after(el("input", [], []), "input"),
		after(el("img", [attr("width", "40"), attr("height", "40")], []), "img"),
		after(el("select", [], [el("option", [], [text("one")])]), "select"),
		after(el("button", [], [text("button")]), "button"),
		after(el("progress", [], []), "progress"),
		after(el("span", [attr("class", "block")], []), "block"),
		el("p", [], [el("input", [], []), el("a", [attr("id", "link"), attr("href", "#x"), Html.on_click(|m| { ..m, log: "${m.log}link " })], [text("a link")]), text(" "), el("span", [attr("id", "span"), Html.on_click(|m| { ..m, log: "${m.log}span " })], [text("a span")])]),
		# Each starts on one line, after the input or the words, and goes on at the next
		el("p", [attr("class", "narrow")], [el("input", [], []), said("wrapped-after-input", "on two lines after the input")]),
		el("p", [attr("class", "narrow")], [text("some words before the element that "), said("wrapped-in-text", "starts here and ends on the next")]),
		el("p", [attr("dir", "rtl")], [el("input", [], []), hit("rtl")]),
		el("p", [attr("dir", "rtl"), attr("class", "narrow")], [el("input", [], []), said("rtl-wrapped", "on two lines after the input")]),
		el("div", [attr("id", "scroller"), attr("class", "scroll")], [el("p", [], [text("first line")]), after(el("input", [], []), "scrolled")]),
		el("p", [attr("id", "log")], [Html.text_of(|m| m.log)]),
	])
