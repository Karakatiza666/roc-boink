app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import ControlsPage

# tests/spec/specs/controls.scm on web and Blitz (ControlsPage.roc).
Model : ControlsPage.Model

main = App.{ init!, view: ControlsPage.view, game: ControlsPage.game }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| ControlsPage.init!(args, ctx)
