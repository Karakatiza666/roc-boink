app [Model, init!, view] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import Bad

# boink check maps roc's report on a `{#match}` back to the template (JF5): a tag with the wrong number of payloads is reported once.
Model : Bad.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Bad.init!(flags, ctx)

view : View(Model)
view = Bad.view
