app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import State

# tests/spec/specs/frame_state.scm on the web and Blitz (State.roc).
Model : State.Model

main = App.{ init!, view: State.view, game: State.game }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| State.init({})
