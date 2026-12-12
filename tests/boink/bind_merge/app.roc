app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Merge

# FM2: the bind's write and the handler of its event are one act, the write first.
Model : Merge.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Merge.init!(flags, ctx)

view : View(Model)
view = Merge.view

start : Model
start = { text: "", seen: "", echo: "", on: Bool.False, seen_on: "", mark: "", rows: [{ id: 1, name: "", seen: "" }] }

expect {
	h = TestHost.start(view, start).fire_on("#t", 0, "input", "abc")
	m = h.model()
	m.text == "abc" and m.seen == "abc" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("#e", 0, "input", "xyz")
	m = h.model()
	m.text == "xyz" and m.echo == "xyz" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("#r", 0, "input", "q")
	m = h.model()
	m.text == "q" and m.mark == "q" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("#c", 0, "change", "true")
	m = h.model()
	m.on and m.seen_on == "on" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("#k", 0, "input", "k").fire_on("#k", 0, "blur", "")
	m = h.model()
	m.text == "k" and m.mark == "blur" and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on(".item", 0, "input", "item")
	m = h.model()
	m.rows == [{ id: 1, name: "item", seen: "item" }] and h.lawful()
}
