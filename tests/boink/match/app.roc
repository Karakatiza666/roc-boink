app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Quote

# Compile check of the golden Quote.roc (`{#match}`, JF5), and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Quote.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Quote.init!(flags, ctx)

view : View(Model)
view = Quote.view

start : Model
start = { quote: Idle, retries: 0, rows: [{ id: 1, state: On("a") }, { id: 2, state: Off }], box: Box("b") }

# The case `Failed(_) | Idle` at the start; the items match their own state.
expect {
	h = TestHost.start(view, start)
	h.html().contains("<i>nothing</i>") and h.html().contains("<em>b</em>") and h.html().contains("<li><b>a</b></li><li><s>off</s></li>") and h.lawful()
}

# A case change mounts the new case with its payload.
expect {
	h = TestHost.start(view, start).fire_on("#load", 0, "click", "")
	h.html().contains("<p class=\"loading\">/q</p>") and h.lawful()
}

# Two payload names in one case, in an attribute and in text.
expect {
	h = TestHost.start(view, start).fire_on("#done", 0, "click", "")
	h.html().contains("<figure class=\"Title\">Title: 3 words</figure>") and h.lawful()
}

# The guard: `Failed(e) if retries < 3` until the third retry, then `Failed(_) | Idle`.
expect {
	h = TestHost.start(view, start).fire_on("#fail", 0, "click", "")
	h3 = h.fire_on("#more", 0, "click", "").fire_on("#more", 0, "click", "").fire_on("#more", 0, "click", "")
	h.html().contains("<p class=\"failed\">boom") and h3.html().contains("<i>nothing</i>") and h3.lawful()
}

# A handler in a case: retry goes back to `Loading`.
expect {
	h = TestHost.start(view, start).fire_on("#fail", 0, "click", "").fire_on("#retry", 0, "click", "")
	h.model().quote == Loading("/q") and h.lawful()
}
