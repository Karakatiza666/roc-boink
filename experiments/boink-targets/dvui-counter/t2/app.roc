app [Model, main] {
	pf: platform "../../../../platforms/dvui/main.roc",
	core: "../../../../packages/core/main.roc",
}

import core.App
import core.View
import core.Ctx
import Form

# T2: Form.roc is boink's module of src/Form.boink, edited by hand (tag.diff, kind.diff, wrap.diff).
Model : Form.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", pick: "apple" }

view : View(Model)
view = Form.view
