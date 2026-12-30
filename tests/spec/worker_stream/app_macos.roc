app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Streams

# app.roc on the macOS platform: tests/spec/specs/worker_stream.scm (Streams.roc).
Model : Streams.Model

main = App.{ init!, view, ops, services: Streams.entries }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Streams.init({})

view : View(Model)
view = Streams.view_of(
	"vstack",
	"text",
	View.el("file-button", [Static("id", "file"), On("files", 0, With(|s, _, _, ev, ctx| Streams.fold_picked!(s, ctx, ev)))], [View.text("Choose")]),
)

# An L3 app lowers its view at run time.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
