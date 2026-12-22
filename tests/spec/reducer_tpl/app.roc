app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Reducer

# The template app of tests/spec/specs/reducer.scm (WI1, docs/WRITE_INFERENCE_DESIGN.md 7):
# one reducer on a record of 12 fields, 30 holes, 8 actions.
Model : Reducer.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Reducer.init!(flags, ctx)

view : View(Model)
view = Reducer.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Reducer.ops
