app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Form

# T6: Form.roc is boink's module of Form.boink for the DVUI target (run.sh).
Model : Form.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", pick: "apple" }

view : View(Model)
view = Form.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Form.ops
