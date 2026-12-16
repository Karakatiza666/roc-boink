app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Pic

# Desktop work queue Q0 in a template app (Pic.boink, built by boink; `main` names `ops`):
# tests/blitz/queue/svg_tpl.scm.
Model : Pic.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { paths: [{ k: 0, d: "M0 0h20v20h-20Z" }, { k: 1, d: "M40 0h20v20h-20Z" }], next: 2, round: False, fo: False }

view : View(Model)
view = Pic.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Pic.ops
