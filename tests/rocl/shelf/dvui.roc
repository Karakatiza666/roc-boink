app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
	scene: "scene/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, text]
import Shown

Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, _| {}

view : View(Model)
view = el("window", [attr("title", "Shelf"), attr("size", "700 200")], [el("label", [attr("id", "shelf")], [text(Shown.text)])])
