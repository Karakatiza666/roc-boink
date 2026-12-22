app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Loads

# Loads.roc on the macOS platform (tests/spec/specs/loads.scm).
Model : Loads.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Loads.init({})

view : View(Model)
view = Loads.view({ root: |kids| View.node("vstack", [], kids), stack: "vstack", line: "text" })

# An L3 app lowers its view at run time.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
