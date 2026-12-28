app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import PassPage
import RenderPage

# tests/spec/specs/gpu_pass.scm on web and Blitz (PassPage.roc).
Model : PassPage.Model

main = App.{ init!, view: PassPage.view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| RenderPage.init!(args, ctx)
