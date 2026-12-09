app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Bad

# boink check maps roc's report on a `{#match}` back to the template (JF5): a case that can never match is reported once, at its pattern.
Model : Bad.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Bad.init!(flags, ctx)

view : View(Model)
view = Bad.view
