app [Model, main] {
	core: "../../packages/core/main.roc",
	mobile: "../../packages/mobile/main.roc",
	pf: platform "../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Dial
import Face

Model : Face.Model

main = App.{ init!, view, ops, game: Dial.loop }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Face.init!(args, ctx)

view : View(Model)
view = Face.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Face.ops
