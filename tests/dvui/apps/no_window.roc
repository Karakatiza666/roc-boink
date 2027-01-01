app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [el]

# A view with no `window`: the app ends after its first frame (tests/dvui/window/no-window.sh).
Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = el("column", [], [])
