app [Model, init!, view, ops] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Rows

# A windowed template list (docs/TEMPLATES_DESIGN.md 5.13, step LW3): `{#each rows as
# row, i (row.id) window={win}}` over 100,000 rows. Run with tests/e2e/window_tpl_test.roc
# (scripts/l3-sets.sh, and the e2e-web suite).
Model : Rows.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Rows.ops
