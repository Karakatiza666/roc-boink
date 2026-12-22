app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Jobs

# app.roc on the Android platform: tests/android/worker.steps on the recording sink (Jobs.roc).
Model : Jobs.Model

main = App.{ init!, view, ops, jobs: Jobs.entries }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Jobs.init({})

view : View(Model)
view = Jobs.view

# An L3 app lowers its view at run time.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
