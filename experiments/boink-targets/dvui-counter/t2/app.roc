app [Model, init!, view] {
	pf: platform "../../../../platforms/dvui/main.roc",
	core: "../../../../packages/core/main.roc",
}

import core.View
import core.Ctx
import Form

# T2: Form.roc is boink's module of src/Form.boink, edited by hand (tag.diff, kind.diff, wrap.diff).
Model : Form.Model

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", pick: "apple" }

view : View(Model)
view = Form.view
