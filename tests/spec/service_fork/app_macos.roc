app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Fan

# app.roc on the macOS platform: tests/spec/specs/service_fork.scm and service_fork_one.scm.
Model : Fan.Model

main = App.{ init!, view, ops, services: [Fan.service], jobs: Fan.entries }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Fan.init({})

view : View(Model)
view = Fan.view_of("vstack", "text")

# An L3 app lowers its view at run time.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
