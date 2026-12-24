app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import Frames

# app.roc on the DVUI platform (Frames.roc).
Model : Frames.Model

main = App.{ init!, view: Frames.view, game: Frames.game, services: Frames.entries }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Frames.init({})
