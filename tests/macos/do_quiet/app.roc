app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import DoQuiet

# EF3b: the reply of a `do` (`c.after!`) is quiet. The engine drops it when it is due, with no
# call and no refresh: the `advance` of tests/macos/do_quiet.steps has no record and 0 calls.
Model : DoQuiet.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| DoQuiet.init!(args, ctx)

view : View(Model)
view = DoQuiet.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = DoQuiet.ops
