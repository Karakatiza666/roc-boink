app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Arms

# Compile check of the golden Arms.roc (V2, docs/BOINK_RUN_WRITES.md 15), and expects on
# the test host. The handlers with a `Ctx` (the effect, the edit) are checked by the golden
# text: the test host runs pure handlers only.
Model : Arms.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Arms.init!(flags, ctx)

view : View(Model)
view = Arms.view

start : Model
start = { count: 0, note: "", todos: [], next: 1, log: [] }

# The pure acts with arms still run on the test host: it drops their mask.
expect {
	h = TestHost.start(view, start).fire_on("main", 0, "keydown", "+").fire_on("main", 0, "keydown", "+").fire_on("main", 0, "keydown", "-").fire_on("main", 0, "keydown", "x")
	m = h.model()
	m.count == 1 and m.note == "down" and h.lawful()
}

# KE1: the Primary+S arm reads the key and the modifiers of the KE1 text ("s", TAB, "KeyS",
# TAB, 64 + 1); a plain "s" (no modifier) and Primary+Shift+S do not match it.
expect {
	h = TestHost.start(view, start).fire_on("main", 0, "keydown", "s\tKeyS\t@").fire_on("main", 0, "keydown", "s\tKeyS\tC")
	h.model().note == "" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("main", 0, "keydown", "s\tKeyS\tA")
	h.model().note == "saved" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("#flip", 0, "click", "").fire_on("#loop", 0, "click", "")
	m = h.model()
	m.note == "flip" and m.count == 2 and h.lawful()
}

expect {
	t = { id: 1, title: "a", draft: "b", editing: Bool.True }
	h = TestHost.start(view, { ..start, todos: [t, { ..t, id: 2 }] }).fire_on("li", 1, "keydown", "Escape").fire_on("li", 0, "keydown", "Enter")
	m = h.model()
	m.todos == [{ ..t, title: "b", editing: Bool.False }, { ..t, id: 2, draft: "a", editing: Bool.False }] and h.lawful()
}
