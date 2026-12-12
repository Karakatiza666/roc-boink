app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Pad

# Compile check of the golden Pad.roc, and expects on the test host (scripts/boink-test.sh
# runs `roc check` and `roc test`). EV1: the typed pointer, wheel, hover and lock handlers.
Model : Pad.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Pad.init!(flags, ctx)

view : View(Model)
view = Pad.view

start : Model
start = { at: 0.0, n: 0, ink: 0, zoom: 1.0, over: Bool.False, locked: Bool.False }

# A down: the local point and the click count; an up: the viewport point; hover.
expect {
	h = TestHost.start(view, start).fire_on("#pad", 0, "pointerdown", "500 600 250 0 1000 1000 0 0 1 1 16 0 1 2").fire_on("#pad", 0, "hover", "true")
	m = h.model()
	m.at == 2.5 and m.n == 2 and m.over and h.lawful()
}

expect TestHost.start(view, start).fire_on("#pad", 0, "pointerup", "-125 0").model().at == -1.25

# The samples of a move, read in the handler and through a function.
expect {
	move = "0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0;1 1 0 0 0 0 2 2 0 0 0 0 3 3 0 0 0 0"
	h = TestHost.start(view, start).fire_on("#pad", 0, "pointermove", move).fire_on("#ink", 0, "pointermove", move)
	h.model().ink == 6 and h.lawful()
}

# The wheel's zoom; a drag reads the buttons and the movement; lock, context menu, aux click.
expect {
	h = TestHost.start(view, start).fire_on("#ink", 0, "wheel", "0 0 0 50 0 1 0").fire_on("#ink", 0, "wheel", "0 0 0 50 0 0 0")
	h.model().zoom == 1.5
}

expect TestHost.start(view, start).fire_on("#drag", 0, "pointermove", "0 0 0 0 0 0 -300 0 0 1").model().at == -3.0

expect {
	h = TestHost.start(view, start).fire_on("#lock", 0, "pointerdown", "").fire_on("#lock", 0, "lock", "true")
	h.model().n == 9 and h.model().locked and h.lawful()
}

expect TestHost.start(view, start).fire_on("#lock", 0, "contextmenu", "0 0 0 0 0 0 0 0 3 0 0 0 0 1").model().n == 1
expect TestHost.start(view, start).fire_on("#lock", 0, "auxclick", "0 0 0 0 0 0 0 0 2").model().n == 7
