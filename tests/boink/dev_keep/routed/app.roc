app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	shared: "shared/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Routes

# A routed app with each form of route (static, typed, optional, rest) and a type of its own in
# the model (`Theme`, in a package): the kept model of `boink dev` (tests/boink/dev_keep/run.sh,
# tests/e2e/dev_keep_web.mjs).
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
