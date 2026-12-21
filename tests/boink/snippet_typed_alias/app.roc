app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import SnippetTypedAlias

# boink check maps roc's type mismatch of a component bind back to the use's tag in the template (CB1).
Model : SnippetTypedAlias.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| SnippetTypedAlias.init!(flags, ctx)

view : View(Model)
view = SnippetTypedAlias.view
