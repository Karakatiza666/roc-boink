app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
	source: "../source/main.roc",
}

import core.App
import core.View
import core.Ctx
import Page

# The `<textarea>` of tests/spec/specs/editor.scm, with the same document as ../dvui.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Page.init!(args, ctx)

view : View(Model)
view = Page.view
