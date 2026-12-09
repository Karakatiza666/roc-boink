app [Model, main] {
	core: "../../../../packages/core/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import Page

Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {}

view : View(Model)
view = Page.view
