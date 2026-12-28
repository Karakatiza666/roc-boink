app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import SavesPage

# The specs of core Saves on DVUI (SavesPage.roc).
Model : SavesPage.Model

main = App.{ init!, view: SavesPage.view_in({ root: "column", input: "text_input", line: "label", label: "placeholder" }) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| SavesPage.init!(args, ctx)
