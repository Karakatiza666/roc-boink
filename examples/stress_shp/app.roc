app [Model, init!, view] {
	pf: platform "../../platforms/shpadoinkle/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.View
import core.Ctx
import Stress

# The block host review app (examples/stress.roc) from a template: Stress.shp,
# compiled by shpc (zig/shpc/) to Stress.roc (docs/SHPC_DESIGN.md). Run with
# tests/e2e/stress_test.roc by `zig build e2e-shpc`.
Model : Stress.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Stress.init!(flags, ctx)

view : View(Model)
view = Stress.view
