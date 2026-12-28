app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.View
import core.Ctx

# An inline `<svg>` that draws with `currentColor` follows a change of the color (Blitz patch
# 0075). svg_color.scm, with pixel goldens: a class of its parent, then an inherited style.
Model : { on : Bool, blue : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { on: Bool.False, blue: Bool.False }

css : Str
css = "body { margin: 8px; background: white; color: black; } .on { color: green; } svg { display: block; }"

icon : View(Model)
icon = el("svg", [attr("width", "24"), attr("height", "24"), attr("viewBox", "0 0 24 24"), attr("fill", "currentColor")], [el("path", [attr("d", "M0 0h24v24H0z")], [])])

view : View(Model)
view =
	el("main", [], [
		el("style", [], [text(css)]),
		el("div", [Html.attr_of("class", |m| if m.on "on" else "off")], [icon]),
		el("div", [Html.attr_of("style", |m| if m.blue "color: blue" else "color: red")], [el("p", [], [icon])]),
		el("button", [attr("id", "class"), Html.on_click(|m| { ..m, on: !m.on })], [text("class")]),
		el("button", [attr("id", "style"), Html.on_click(|m| { ..m, blue: !m.blue })], [text("style")]),
	])
