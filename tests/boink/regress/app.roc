app [Model, init!, view] {
	pf: platform "../../../platforms/shpadoinkle/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import Regress

# Compile check of the golden Regress.roc (scripts/shpc-test.sh runs `roc check`):
# shpc bugs found by an app port, each a Roc error or warning in the generated code.
Model : Regress.Model

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { a: Bool.False, b: Bool.True, c: Bool.False, e: Bool.True, items: [{ id: 1, n: 0 }] }

view : View(Model)
view = Regress.view
