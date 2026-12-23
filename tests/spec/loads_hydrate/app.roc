app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Hydrate

# The served app of tests/spec/specs/loads_hydrate.scm: a load whose entry `init!` sets
# (docs/LOAD_DESIGN.md 7, server values) beside one that loads after the mount.
Model : Hydrate.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Hydrate.init!(flags, ctx)

view : View(Model)
view = Hydrate.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Hydrate.ops
