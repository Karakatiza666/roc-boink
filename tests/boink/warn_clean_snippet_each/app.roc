app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Parent

# Snippets with each blocks whose sources read a parameter that is a path (`t`, `o`): an alias of
# an item, and an alias of that alias. The eaches are read again after the render (their items
# and keys), so the alias must still name the item of `all`.
Model : Parent.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Parent.init!(flags, ctx)

view : View(Model)
view = Parent.view

start : Model
start = { all: { all: [{ slug: "a", on: False, tags: ["x"] }, { slug: "b", on: False, tags: [] }] } }

# Each render of `inner` shows its own item.
expect {
	h = TestHost.start(view, start)
	h.html().contains("a! a off") and h.html().contains("n a off") and h.html().contains("b! b off") and h.html().contains("x-a") and h.lawful()
}

# A click in the nested each writes the item of the second group alone.
expect {
	h = TestHost.start(view, start).fire_on("button.flip", 4, "click", "")
	h.model().all.all.map(|r| r.on) == [False, True] and h.html().contains("n b on") and h.html().contains("n a off") and h.lawful()
}
