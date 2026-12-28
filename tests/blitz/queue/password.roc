app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.View
import core.Ctx

# A password field paints one bullet for each character (Blitz patch 0073). password.scm, with
# pixel goldens. `narrow` and `wide` hold as many characters of different widths in a text
# field, so a click or a caret at the same place in both fields shows that only bullets are
# laid out.
Model : { narrow : Str, wide : Str, shown : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { narrow: "iiiiiiiiiiiiiiiiiiii", wide: "WWWWWWWWWWWWWWWWWWWW", shown: Bool.False }

css : Str
css = "body { margin: 0; background: white; color: black; } p { margin: 2px 8px; }"

view : View(Model)
view =
	el("main", [], [
		el("style", [], [text(css)]),
		el("p", [], [el("input", [attr("id", "narrow"), attr("type", "password"), Html.prop_of("value", |m| m.narrow), Html.on_input(|v, m| { ..m, narrow: v })], [])]),
		el("p", [], [el("input", [attr("id", "wide"), attr("type", "PassWord"), Html.prop_of("value", |m| m.wide), Html.on_input(|v, m| { ..m, wide: v })], [])]),
		el("p", [], [el("input", [attr("id", "plain"), attr("value", "text")], [])]),
		el("p", [], [el("input", [attr("id", "toggled"), Html.attr_of("type", |m| if m.shown "text" else "password"), attr("value", "hunter2")], [])]),
		# Its `type` changes on Enter in it, so while it has the focus
		el("p", [], [el("input", [attr("id", "reveal"), Html.attr_of("type", |m| if m.shown "text" else "password"), attr("value", "secret"), Html.on_key(|e, m| if e.key == "Enter" { { ..m, shown: !m.shown } } else { m })], [])]),
		el("p", [], [el("button", [attr("id", "show"), Html.on_click(|m| { ..m, shown: !m.shown })], [text("show")])]),
	])
