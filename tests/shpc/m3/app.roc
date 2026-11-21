app [Model, init!, view] {
	pf: platform "../../../platforms/shpadoinkle/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.TestHost
import Clock

# Compile check of the golden Clock.roc, and expects on the test host
# (scripts/shpc-test.sh runs `roc check` and `roc test`). The handlers with a
# `Ctx` cannot run in an `expect`: the browser tests cover them (stress).
Model : Clock.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Clock.init!(flags, ctx)

view : View(Model)
view = Clock.view

start : Model
start = { items: [{ id: 1, n: 0 }, { id: 2, n: 10 }], now: 0, resizes: 0, url: "/", query: "", polls: 0, found: "" }

# A timer tick, a window event and a URL change write the model.
expect {
	h = TestHost.start(view, start).fire_on("every", 0, "every", "1234").fire_on("window", 0, "resize", "").fire_on("url", 0, "url", "/about")
	m = h.model()
	m.now == 1234 and m.resizes == 1 and m.url == "/about" and h.lawful() and h.html().contains("<p>1234 1 /about 0 </p>")
}

# A port subscription in an item writes its item.
expect {
	h = TestHost.start(view, start).fire_on("port", 1, "port", "3")
	h.model().items.map(|it| it.n) == [0, 13] and h.lawful() and h.html().contains("<li>13<button>later</button></li>")
}

# The task nodes are live: two tasks, the second under the key.
expect {
	h = TestHost.start(view, start)
	h.count("task") == 2
}
