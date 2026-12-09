app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Forms

# Compile check of the golden Forms.roc, and expects on the test host (R1,
# docs/BOINK_HANDLER_BODIES.md 3): `match` with a guard and a binder, `for` with an edit,
# locals, continued lines, a record in an `if` condition, `;`. The handlers with a `Ctx`
# (the effect in a `match` branch, the edits in a loop) are checked by the golden text:
# the test host runs pure handlers only.
Model : Forms.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Forms.init!(flags, ctx)

view : View(Model)
view = Forms.view

start : Model
start = { count: 0, total: 0, draft: "", pos: { x: 0, y: 0 }, todos: [], next: 1, note: "" }

expect {
	h = TestHost.start(view, start).fire_on("main", 0, "keydown", "+").fire_on("main", 0, "keydown", "+").fire_on("main", 0, "keydown", "-").fire_on("main", 0, "keydown", "x")
	m = h.model()
	m.count == 1 and m.note == "down -" and h.lawful()
}

expect {
	h = TestHost.start(view, { ..start, todos: [{ id: 1, title: "a", done: Bool.False }] }).fire_on("#draft", 0, "input", "a").fire_on("main", 0, "keydown", "Enter").fire_on("li", 0, "click", "")
	m = h.model()
	m.todos.map(|t| t.done) == [Bool.True] and m.next == 2 and m.draft == "" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("#draft", 0, "input", "7").fire_on("#lines", 0, "click", "")
	m = h.model()
	m.count == 2 and m.total == 2 and m.draft == "7!" and m.note == "small" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("#origin", 0, "click", "")
	h2 = h.fire_on("#origin", 0, "click", "")
	h.model().pos.x == 1 and h2.model().pos.x == 0 and h2.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("#draft", 0, "input", "40").fire_on("#parse", 0, "click", "").fire_on("#lines", 0, "click", "").fire_on("#semi", 0, "click", "")
	m = h.model()
	m.count == 0 and m.total == 0 and m.draft == "40!" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("#draft", 0, "input", "x").fire_on("#parse", 0, "click", "").fire_on("#draft", 0, "input", "5").fire_on("#parse", 0, "click", "")
	m = h.model()
	m.note == "not a number" and m.total == 5 and h.lawful()
}
