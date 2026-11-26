app [Model, init!, view] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.View
import core.Ctx
import Tweens

# E8d: Tweens.roc is boink's module of Tweens.boink for the DVUI target (run.sh).
Model : Tweens.Model

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Tweens.init!(args, ctx)

view : View(Model)
view = Tweens.view
