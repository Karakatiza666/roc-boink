app [Model, main] {
	core: "../../packages/core/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import Hidden

# Task nodes in the rows of lists with hidden items (tests/spec/specs/hidden_tasks.scm).
Model : Hidden.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Hidden.init({})

view : View(Model)
view = Hidden.tasks
