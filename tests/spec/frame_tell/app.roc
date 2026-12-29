app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import Told

# tests/spec/specs/frame_tell.scm on the web and Blitz (Told.roc).
Model : Told.Model

main = App.{ init!, view: Told.view, game: Told.game }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Told.init({})
