app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import ReadbackPage

# tests/spec/specs/gpu_readback.scm on web and Blitz (ReadbackPage.roc).
Model : ReadbackPage.Model

main = App.{ init!, view: ReadbackPage.view, game: ReadbackPage.game }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| ReadbackPage.init!(args, ctx)
