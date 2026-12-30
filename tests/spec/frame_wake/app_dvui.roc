app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import Wakes

# tests/spec/specs/frame_wake.scm on DVUI (Wakes.roc).
Model : Wakes.Model

main = App.{ init!, view: Wakes.view, game: Wakes.game }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Wakes.init({})
