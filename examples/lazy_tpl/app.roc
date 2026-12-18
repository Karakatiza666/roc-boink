app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Rows

# A lazy template list (docs/TEMPLATES_DESIGN.md 5.13): `{#each rows as row, i (row.id)
# lazy onrange=...}` over 100,000 rows. Run with tests/e2e/lazy_tpl_test.roc
# (scripts/l3-sets.sh, and the e2e-web suite).
Model : Rows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rows.ops
