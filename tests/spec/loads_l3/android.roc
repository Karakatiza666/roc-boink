app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Loads

# Loads.roc on the Android platform (tests/android/loads.steps; built for iOS by the section ios-live of the Mac job, macos.yml).
Model : Loads.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Loads.init({})

view : View(Model)
view = Loads.view({ root: |kids| View.node("column", [], kids), stack: "column", line: "text" })

# An L3 app lowers its view at run time.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
