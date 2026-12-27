app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import Fan

# app.roc on the DVUI platform: tests/spec/specs/service_fork.scm and service_fork_one.scm.
Model : Fan.Model

main = App.{ init!, view, services: [Fan.service], jobs: Fan.entries }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Fan.init({})

view : View(Model)
view = Fan.view_of("column", "label")
