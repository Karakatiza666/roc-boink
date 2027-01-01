app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import SavesPage

# The specs of core Saves on the web and Blitz, and tests/e2e/saves_web.mjs (SavesPage.roc).
Model : SavesPage.Model

main = App.{ init!, view: SavesPage.view_in({ root: "div", input: "input", line: "p", label: "aria-label" }) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| SavesPage.init!(args, ctx)
