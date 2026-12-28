app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.View
import core.Ctx

# Content written directly in a second `boink-window`, with no `Window.window` slot, moves to
# that window's document: static text, a hole, a handler, an `{#if}` and a window written
# inside another one. direct_window.scm.
Model : { count : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view =
	el("div", [], [
		el("boink-window", [attr("title", "One"), attr("size", "300x200")], [el("p", [attr("id", "first")], [text("Main content")])]),
		el("boink-window", [attr("title", "Two"), attr("size", "300x200")], [
			el("style", [], [text("p { color: rgb(200, 0, 0); }")]),
			el("p", [attr("id", "direct")], [text("Direct "), Html.text_of(|m| m.count.to_str())]),
			el("button", [attr("id", "add"), Html.on_click(|m| { ..m, count: m.count + 1 })], [text("Add")]),
			Html.show(|m| m.count > 0, el("p", [attr("id", "some")], [text("Counted")])),
			el("div", [], [el("boink-window", [attr("title", "Three"), attr("size", "200x100")], [el("p", [attr("id", "third")], [text("Inner")])])]),
		]),
	])
