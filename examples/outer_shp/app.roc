app [Model, init!, view, ops] {
	pf: platform "../../platforms/shpadoinkle/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Outer

# A template list whose items read an outer field that is a large list
# (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md 8.1, E7; docs/SHPC_DESIGN.md Q2): the
# `{#each}` is an `EachBy` with the fingerprint `Str.inspect(m.marks)`, 10,000
# strings. Run with tests/e2e/outer_test.roc (scripts/shpc-e2e.sh).
Model : Outer.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Outer.init!(flags, ctx)

view : View(Model)
view = Outer.view

ops : (U32 -> Ctx(Model)) -> Template(Model)
ops = Outer.ops
