app [Model, main] {
	core: "../../packages/core/main.roc",
	pf: platform "../../platforms/macos/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Hidden

# hidden_tasks.roc on the macOS platform (tests/spec/specs/hidden_tasks.scm).
Model : Hidden.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Hidden.init({})

view : View(Model)
view = Hidden.tasks

# An L3 app lowers its view at run time.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
