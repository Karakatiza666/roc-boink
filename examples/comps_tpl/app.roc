app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Comps

# `{#await}` in a component (docs/BOINK_TASK_WRITES.md "AW6.3 result"): Comps.boink uses the
# component Look.boink twice, at the root field `a` and in each item of `rows`. Each use starts
# its own task, bound to its own state and props, and its part reads all at its place. Run
# with tests/e2e/comps_tpl_test.roc.
Model : Comps.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Comps.init!(flags, ctx)

view : View(Model)
view = Comps.view

# The op list for the ops platform flavors (scripts/roc-build-app.sh).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Comps.ops
