app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Leaves

# Compile check of the golden Leaves.roc (RT11): a leave guard of the default level in the root,
# and two of the levels Fragment and Query in a block. The test host keeps one leave
# subscription for each guard that is mounted and whose `when` is true.
Model : Leaves.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Leaves.init!(flags, ctx)

view : View(Model)
view = Leaves.view

start : Model
start = { draft: "", editing: Bool.False, anchors: Bool.False }

# No guard is true at the start.
expect TestHost.start(view, start).count("leave") == 0

# A draft mounts the root guard; the block mounts its Query guard, and its Fragment guard when
# `anchors` is true.
expect TestHost.start(view, start).write(|m| { ..m, draft: "x" }).count("leave") == 1
expect TestHost.start(view, start).write(|m| { ..m, editing: Bool.True }).count("leave") == 1
expect TestHost.start(view, start).write(|m| { ..m, editing: Bool.True, anchors: Bool.True, draft: "x" }).count("leave") == 3
