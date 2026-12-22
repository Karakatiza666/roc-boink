app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Known

# roc check and roc test of the golden Known.roc (docs/SCRIPT_MODULE_DESIGN.md 4.1): `init!` of
# the normal script is public, as `Known.init!`.
Model : Known.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Known.init!(flags, ctx)

view : View(Model)
view = Known.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Known.ops
