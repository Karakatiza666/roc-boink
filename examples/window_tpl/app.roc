app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Rows

# A windowed template list (docs/TEMPLATES_DESIGN.md 5.13, step LW3): `{#each rows as
# row, i (row.id) window={win}}` over 100,000 rows. Run with tests/e2e/window_tpl_test.roc
# (scripts/l3-sets.sh, and the e2e-web suite).
Model : Rows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rows.ops
