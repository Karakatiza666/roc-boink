app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Mods

# JF4: the handler modifiers `|prevent` and `|stop` on a plain element, in a component and on a
# handler with a `Ctx` (`With`), on the web and Blitz runners (tests/parity/specs/mods_*.scm).
Model : Mods.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Mods.init!(flags, ctx)

view : View(Model)
view = Mods.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Mods.ops
