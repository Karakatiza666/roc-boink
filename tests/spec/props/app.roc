app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, bool_of, el, on_click, prop_of, text]
import core.View
import core.Ctx

# The properties of a page (docs/RECIPES.md, "XSS"; tests/spec/specs/props.scm): `prop_of` and
# `bool_of` write the state of a control, and no property that makes markup or script. The
# markup names the place in the title of the page.
Model : { bad : Bool, value : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { bad: Bool.False, value: "a" }

markup : Str -> (Model -> Str)
markup = |place| |m| if (m.bad) "<img src=\"data:,\" onerror=\"document.title = '${place}'\">" else ""

# One element for each property that makes children, markup or a script's text.
sinks : List(Str)
sinks = ["innerHTML", "outerHTML", "innerText", "outerText", "textContent", "nodeValue", "className", "id", "innerhtml", "text"]

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "bad"), on_click(|m| { ..m, bad: !m.bad })], [text("bad")]),
			el("div", [attr("id", "sinks")], sinks.map(|p| el("p", [prop_of(p, markup(p))], [el("b", [], [text("kept")])]))),
			el("div", [attr("id", "flags")], [el("p", [bool_of("innerHTML", |m| m.bad), bool_of("textContent", |m| m.bad)], [el("b", [], [text("kept")])])]),
			el("div", [attr("id", "script")], [el("script", [prop_of("text", |m| if (m.bad) "document.title = 'script'" else ""), prop_of("textContent", |m| if (m.bad) "document.title = 'script'" else "")], [])]),
			# The state of a control: the user changes it, the model sets it again.
			el("button", [attr("id", "set"), on_click(|m| { ..m, value: if (m.value == "a") "b" else "a" })], [text("set")]),
			el("input", [attr("id", "input"), prop_of("value", |m| m.value)], []),
			el("input", [attr("id", "check"), attr("type", "checkbox"), bool_of("checked", |m| m.value == "b")], []),
			el("select", [attr("id", "select"), prop_of("value", |m| m.value)], [el("option", [attr("value", "a")], [text("a")]), el("option", [attr("value", "b")], [text("b")])]),
			el("input", [attr("id", "mixed"), attr("type", "checkbox"), bool_of("indeterminate", |m| m.value == "b")], []),
			el("div", [attr("id", "box"), attr("style", "height: 20px; overflow: scroll"), prop_of("scrollTop", |m| if (m.value == "b") "30" else "0")], [el("div", [attr("style", "height: 200px")], [])]),
		],
	)
