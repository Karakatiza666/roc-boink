app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
}

import core.App
import core.View
import core.Ctx
import Counter

# T1: the DVUI platform with a boink view (Counter.boink).
Model : Counter.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Counter.init!(args, ctx)

view : View(Model)
view = Counter.view
