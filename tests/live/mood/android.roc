app [Model, main] {
	core: "../../../packages/core/main.roc",
	devmode: "../../../packages/devmode/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Phone

Model : Phone.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Phone.init!(args, ctx)

view : View(Model)
view = Phone.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Phone.ops
