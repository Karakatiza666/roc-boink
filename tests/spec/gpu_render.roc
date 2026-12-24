app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import RenderPage

# tests/spec/specs/gpu_render.scm on web and Blitz (RenderPage.roc).
Model : RenderPage.Model

main = App.{ init!, view: RenderPage.view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| RenderPage.init!(args, ctx)
