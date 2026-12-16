app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Parts

# Components and a plain view at their place (tests/e2e/parts_test.roc,
# docs/BOINK_WRITES.md W3): Parts.boink places the component Counter.boink at the
# root field `total` and in each item, with a prop that reads a field outside its
# place, and the plain view Plain.roc at `plain`. boink puts a label scope around each
# (its place and what its props read), so on a host with sets a write elsewhere skips
# their holes, and a write of a prop's field does not.
Model : Parts.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Parts.init!(flags, ctx)

view : View(Model)
view = Parts.view

# The op list for the ops platform flavors (scripts/roc-build-app.sh).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Parts.ops
