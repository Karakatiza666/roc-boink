app [Model, main] {
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
	source: "../source/main.roc",
}

import core.App
import core.View
import core.Ctx
import Page

# The code editor of tests/spec/specs/editor.scm. boink adds `editor: {}` to `App`.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Page.init!(args, ctx)

view : View(Model)
view = Page.view
