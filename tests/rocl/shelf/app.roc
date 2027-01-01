app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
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
view = el("main", [], [el("p", [attr("id", "shelf")], [text(Shown.text)])])
