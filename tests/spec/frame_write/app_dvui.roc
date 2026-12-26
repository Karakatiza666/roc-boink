app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import Frames

# tests/spec/specs/frame_write.scm on DVUI (Frames.roc).
Model : Frames.Model

main = App.{ init!, view: Frames.view, game: Frames.game }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Frames.init({})
