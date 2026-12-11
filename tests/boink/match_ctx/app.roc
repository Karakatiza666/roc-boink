app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Pick

# Compile check of the golden Pick.roc (`{#match}`, JF5), and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Pick.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Pick.init!(flags, ctx)

view : View(Model)
view = Pick.view

start : Model
start = { state: Picked(Pear), last: "" }

expect {
	h = TestHost.start(view, start)
	h.html().contains("<button id=\"log\">log</button>") and h.lawful()
}
