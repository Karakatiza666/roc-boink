app [Model, main] {
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import SubReply

# The DVUI app of tests/spec/specs/sub_reply.scm (EF0): a subscription with a `ctx`.
Model : SubReply.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| SubReply.init!(args, ctx)

view : View(Model)
view = SubReply.view
