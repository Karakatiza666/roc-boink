app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
	ui: "../../packages/ui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Table

# A Ui.table mounted with `{@render}` in a template (WT1). The web-apps build at --opt=speed
# is its regression check: boink lowers a rendered view through an annotated value.
Model : Table.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Table.init!(flags, ctx)

view : View(Model)
view = Table.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Table.ops
