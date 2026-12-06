app [Model, init!, view] {
	core: "../../../../packages/core/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import core.View
import core.Ctx
import Page

Model : {}

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {}

view : View(Model)
view = Page.view
