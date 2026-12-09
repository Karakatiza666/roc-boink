app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Lists

# Compile check of the golden Lists.roc (`{#match}`, JF5), and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Lists.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Lists.init!(flags, ctx)

view : View(Model)
view = Lists.view

start : Model
start = { st: Loading, note: "", one: Only("x"), next: 3 }


# The payload names are writable: a handler write and `bind:value` go through the updater.
expect {
	h = TestHost.start(view, start).fire_on("#load", 0, "click", "").fire_on("#title-in", 0, "input", "New").fire_on("#add", 0, "click", "")
	h.model().st == Loaded("New", [{ id: 1, label: "a", done: Bool.False }, { id: 2, label: "b", done: Bool.False }, { id: 3, label: "n3", done: Bool.False }]) and h.model().next == 4 and h.html().contains("<h1 id=\"title\">New</h1>") and h.lawful()
}

# An item of a payload list: `bind:checked` and `drop`.
expect {
	h = TestHost.start(view, start).fire_on("#load", 0, "click", "").fire_on("#c2", 0, "change", "true").fire_on("#d1", 0, "click", "")
	h.model().st == Loaded("Tasks", [{ id: 2, label: "b", done: Bool.True }]) and h.html().contains("<span>b!</span>") and h.lawful()
}

# A write that changes the case: a later read in the act gets the payload at the act start.
expect {
	h = TestHost.start(view, start).fire_on("#load", 0, "click", "").fire_on("#fail", 0, "click", "")
	h.model().st == Failed("gave up") and h.model().note == "Tasks" and h.html().contains("<p id=\"error\">gave up</p>") and h.lawful()
}

# A one-tag union: no case is stale, and no warning.
expect {
	h = TestHost.start(view, start).fire_on("#only", 0, "input", "y")
	h.model().one == Only("y") and h.lawful()
}
