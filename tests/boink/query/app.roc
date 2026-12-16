app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Query
import core.TestHost
import Users

# Compile check of the golden Users.roc (F11): `<boink:query>` lowers to `View.query` with the
# key hole, the lens of its `bind:value` path, `max_age` and `load`. At mount it has the task
# node "query"; a write of the key's field mounts it again (a new key), a write of another
# field does not.
Model : Users.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Users.init!(flags, ctx)

view : View(Model)
view = Users.view

start : Model
start = { id: "1", users: Query.empty(10), other: "" }

expect TestHost.start(view, start).tasks() == ["query"]
expect TestHost.start(view, start).html() == "<main><p></p></main>"
