app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import IndirectPage

# tests/spec/specs/gpu_indirect.scm on web and Blitz (IndirectPage.roc).
Model : IndirectPage.Model

main = App.{ init!, view: IndirectPage.view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| IndirectPage.init!(args, ctx)
