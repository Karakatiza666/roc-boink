app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Outer

# A template list whose items read an outer field that is a large list
# (docs/BOINK_SIGNALS.md 8.1, E7; docs/TEMPLATES_DESIGN.md Q2): the
# `{#each}` is an `EachBy` (kind 1) over 10,000 strings. Since C2
# (docs/BOINK_CONSOLIDATE.md) it has no fingerprint: a write of `marks` refreshes
# all rows. Run with tests/e2e/outer_test.roc (scripts/boink-e2e.sh).
Model : Outer.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Outer.init!(flags, ctx)

view : View(Model)
view = Outer.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Outer.ops
