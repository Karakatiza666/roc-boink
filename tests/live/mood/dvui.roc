app [Model, main] {
	core: "../../../packages/core/main.roc",
	devmode: "../../../packages/devmode/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, on_click, text, text_of]
import Sky

Model : Sky

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| Sky.start!(ctx)

view : View(Model)
view = el("window", [attr("title", "Mood"), attr("size", "400 200")], [el("label", [attr("id", "sky")], [text_of(Sky.line)]), el("button", [attr("id", "tap"), on_click(Sky.tap)], [text("tap")])])
