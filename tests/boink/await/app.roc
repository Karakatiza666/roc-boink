app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Users

# Compile check of the golden Users.roc (step AW3, docs/BOINK_TASK_WRITES.md 4.1): the
# `{#await}` blocks type-check (the parts' tables take their values, a nested await's
# task reads the outer value), and the test host mounts each pending part with its key.
# The tasks and settles run in the browser test of examples/search_tpl.
Model : Users.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Users.init!(flags, ctx)

view : View(Model)
view = Users.view

start : Model
start = { id: 1, retry: 0, count: 0, picked: 0, tags: ["a"], lang: "en", team: [{ id: 5, name: "e" }] }

# Four awaits, pending, with their keys: the names the task reads, `key=`, none, and the
# item path the task in the `{#each}` item reads (`u.id`, AW6.2).
expect {
	h = TestHost.start(view, start)
	h.awaits() == ["1", "1/0", "", "5"] and h.lawful()
}
