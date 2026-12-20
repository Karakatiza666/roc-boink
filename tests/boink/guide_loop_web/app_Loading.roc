app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import html.Anim
import Loading

# The module of Loading.boink for the web target (run.sh).
Model : Loading.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { busy: Bool.True }

view : View(Model)
view = Loading.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Loading.ops
