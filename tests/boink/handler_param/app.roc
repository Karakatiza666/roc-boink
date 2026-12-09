app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Params

# Compile check of the golden Params.roc, and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`). HP: each handler's parameter
# gets the event data; `|_|` gets none.
Model : Params.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Params.init!(flags, ctx)

view : View(Model)
view = Params.view

start : Model
start = { rows: [{ id: 1, n: 0 }], draft: "", count: 0, now: 0, event: "" }

expect {
	h = TestHost.start(view, start).fire_on("#inc", 0, "click", "ignored").fire_on("#ev", 0, "blur", "x")
	m = h.model()
	m.count == 1 and m.event == "x" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("li button", 0, "input", "7").fire_on("every", 0, "every", "42").fire_on("#ev", 0, "input", "typed")
	m = h.model()
	m.rows.map(|r| r.n) == [7] and m.now == 42 and m.event == "typed" and h.lawful()
}
