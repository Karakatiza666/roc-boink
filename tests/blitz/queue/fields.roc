app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.View
import core.Ctx

# Every `input` type that is a line of text is a text field (Blitz patch 0070): with no CSS
# size it has the box of `<input>`, shows its value and takes typing. An unknown type is the
# Text state (HTML); the date, time and color states have no picker, so their value is typed.
# fields.scm, with a pixel golden. `password` shows its characters (Blitz masks nothing).
Model : { number : Str, date : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { number: "12", date: "" }

css : Str
css = "body { margin: 0; background: white; color: black; } p { margin: 2px 8px; }"

fixed : Str, Str -> View(Model)
fixed = |type, value| el("p", [], [el("input", [attr("id", type), attr("type", type), attr("value", value)], [])])

view : View(Model)
view =
	el("main", [], [
		el("style", [], [text(css)]),
		el("p", [], [el("input", [attr("id", "number"), attr("type", "number"), Html.prop_of("value", |m| m.number), Html.on_input(|v, m| { ..m, number: v })], [])]),
		el("p", [], [el("input", [attr("id", "date"), attr("type", "date"), Html.prop_of("value", |m| m.date), Html.on_input(|v, m| { ..m, date: v })], [])]),
		fixed("text", "text"),
		fixed("email", "a@b.c"),
		fixed("url", "https://a.b"),
		fixed("tel", "+1 234"),
		fixed("search", "find"),
		fixed("time", "10:30"),
		fixed("datetime-local", "2026-01-02T10:30"),
		fixed("month", "2026-01"),
		fixed("week", "2026-W01"),
		fixed("color", "#ff0000"),
		fixed("unknown", "plain"),
		el("p", [attr("id", "echo")], [Html.text_of(|m| "${m.number}|${m.date}")]),
	])
