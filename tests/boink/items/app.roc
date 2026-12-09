app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Items

# Compile check of the golden Items.roc, and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Items.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Items.init!(flags, ctx)

view : View(Model)
view = Items.view

start : Model
start = { rows: [{ id: 1, n: 0 }, { id: 2, n: 5 }] }

# An item write (`rows[].n`) shows in both lists: the first row's n becomes 1, so the derived
# list (n > 0) gains it.
expect {
	h = TestHost.start(view, start).fire_on("button.inc", 0, "click", "")
	h.model().rows.map(|r| r.n) == [1, 5] and h.lawful() and h.html().contains("<ol><li><button class=\"dec\">1</button></li><li><button class=\"dec\">5</button></li></ol>")
}

# A write through the derived list. (Not `lawful()`: TestHost's refresh after an item write
# through a `keep_if` list differs from a fresh render, with boink 0.12.0 too; a finding of W6.)
expect {
	h = TestHost.start(view, start).fire_on("button.dec", 0, "click", "")
	h.model().rows.map(|r| r.n) == [0, 4]
}

# A key write moves the row's key.
expect {
	h = TestHost.start(view, start).fire_on("button.move", 1, "click", "")
	h.model().rows.map(|r| r.id) == [1, 102] and h.lawful()
}
