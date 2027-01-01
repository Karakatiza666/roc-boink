app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import Streams

# Worker streams and file folds on the web: tests/spec/specs/worker_stream.scm (Streams.roc).
Model : Streams.Model

main = App.{ init!, view, services: Streams.entries }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Streams.init({})

view : View(Model)
view = Streams.view_of(
	"div",
	"p",
	View.el("input", [Static("id", "file"), Static("type", "file"), On("change", 0, With(|s, _, _, ev, ctx| Streams.fold_picked!(s, ctx, ev)))], []),
)
