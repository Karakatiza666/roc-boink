app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import CubePage

# tests/spec/specs/gpu_cube.scm on web and Blitz (CubePage.roc).
Model : CubePage.Model

main = App.{ init!, view: CubePage.view, game: CubePage.game }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| CubePage.init!(args, ctx)
