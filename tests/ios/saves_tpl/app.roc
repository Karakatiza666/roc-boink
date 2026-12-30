app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/ios/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Page

# An app that only saves: the job `game` checks that nothing of sounds is in it.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Page.init!(args, ctx)

view : View(Model)
view = Page.view

# The view as template ops: the iOS platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
