app [Model, main] {
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import TopAt

# The DVUI app of tests/spec/specs/top_at.scm (LD5, `ctx.top().at(..)`).
Model : TopAt.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| TopAt.init!(args, ctx)

view : View(Model)
view = TopAt.view
