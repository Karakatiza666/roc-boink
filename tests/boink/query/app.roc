app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Loaded
import core.TestHost
import Users

# Compile check of the golden Users.roc: the load `user` of the old `<boink:query>` and its mount
# `{@load user}`. At mount it has the task node of the load, whose writer is the cache.
Model : Users.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Users.init!(flags, ctx)

view : View(Model)
view = Users.view

start : Model
start = { id: "1", users: Loaded.empty({ keep: 10, max_age: 60_000 }), other: "" }

expect TestHost.start(view, start).tasks() == [">/users load"]
expect TestHost.start(view, start).html() == "<main><p></p></main>"
