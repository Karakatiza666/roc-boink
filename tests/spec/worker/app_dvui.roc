app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import Jobs

# app.roc on the DVUI platform: tests/spec/specs/worker.scm and worker_stop.scm (Jobs.roc).
Model : Jobs.Model

main = App.{ init!, view, jobs: Jobs.entries }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Jobs.init({})

view : View(Model)
view = Jobs.view_of("column", "label")
