app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Reducer

# Compile check of the golden Reducer.roc (WI1, docs/WRITE_INFERENCE_DESIGN.md): `st = step(st, x)`
# writes the fields that `step` changes in some branch (10 of 12; Reducer.explain.txt).
Model : Reducer.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Reducer.init!(flags, ctx)

view : View(Model)
view = Reducer.view

start : Model
start = { st: { a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: "g", h: "h", i: Bool.False, j: Bool.True, k: [], l: 0 }, log: "" }

# The render law holds after each action (the hole calls: tests/spec/specs/reducer.scm).
expect {
	h = TestHost.start(view, start).fire_on("#inc", 0, "click", "").fire_on("#dec", 0, "click", "").fire_on("#setg", 0, "click", "").fire_on("#toggle", 0, "click", "").fire_on("#push", 0, "click", "").fire_on("#reset", 0, "click", "").fire_on("#swap", 0, "click", "").fire_on("#tick", 0, "click", "")
	m = h.model().st
	h.lawful() and m.a == 2 and m.b == 1 and m.g == "x" and m.i and m.k == ["y"] and m.c == 0 and m.d == 0 and m.e == 6 and m.f == 5 and m.l == 1
}
