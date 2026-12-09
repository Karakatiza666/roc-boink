app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Rows

# Compile check of the golden Rows.roc (BG1: no unused `m` in `boink_texts`), and expects on
# the test host (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Rows.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view

start : Model
start = { rows: [{ id: 1, name: "a" }, { id: 2, name: "b" }], mark: "!" }

# An item's handler reads the outer field: the second row's name becomes `mark`.
expect {
	h = TestHost.start(view, start).fire_on("button.set", 1, "click", "")
	h.model().rows.map(|r| r.name) == ["a", "!"] and h.lawful()
}

# A write of the outer field, then the handler reads the new value.
expect {
	h = TestHost.start(view, start).fire_on("button.mark", 0, "click", "").fire_on("button.set", 0, "click", "")
	h.model().mark == "?" and h.model().rows.map(|r| r.name) == ["?", "b"] and h.lawful()
}
