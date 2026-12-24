app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import Services

# app.roc on the DVUI platform: tests/spec/specs/service.scm (Services.roc).
Model : Services.Model

main = App.{ init!, view, services: Services.entries }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Services.init({})

view : View(Model)
view = Services.view_of("column", "label")
