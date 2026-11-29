app [Model, init!, ops, view] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/desktop/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Pic

# Desktop work queue Q0 in a template app (Pic.boink, built by boink on the `ops` flavor):
# tests/desktop/queue/svg_tpl.scm.
Model : Pic.Model

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { paths: [{ k: 0, d: "M0 0h20v20h-20Z" }, { k: 1, d: "M40 0h20v20h-20Z" }], next: 2, round: False, fo: False }

view : View(Model)
view = Pic.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Pic.ops
