app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Stress

# The block host review app (examples/stress_l3/app.roc) from a template: Stress.boink,
# compiled by boink (zig/boink/) to Stress.roc (docs/TEMPLATES_DESIGN.md). Run with
# tests/e2e/stress_l3_test.roc by `zig build e2e-templates`.
Model : Stress.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Stress.init!(flags, ctx)

view : View(Model)
view = Stress.view

# The op list (`main` gives it; the platform runs it in place of lowering `view`).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Stress.ops
