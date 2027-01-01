app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Shapes

# Compile check of the golden Shapes.roc (the names in the patterns of `{#match}` and `{#each}`), and
# expects on the test host (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Shapes.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Shapes.init!(flags, ctx)

view : View(Model)
view = Shapes.view

start : Model
start = { shapes: [Dot({ kind: "red", size: 2 }), Box("b", { kind: "big" })], one: Empty }

# An or-pattern and the pattern of an `{#each}` name a field.
expect {
	h = TestHost.start(view, start)
	h.html().contains("<p>none</p><div><i>red</i></div><div><i>big</i></div><b>x1</b>") and h.lawful()
}

# A field with another name, and the rest of the record.
expect {
	h = TestHost.start(view, start).fire_on("#dot", 0, "click", "")
	h.html().contains("<p>red 2</p>") and h.lawful()
}

# A field of the second argument, and the whole value.
expect {
	h = TestHost.start(view, start).fire_on("#box", 0, "click", "")
	h.html().contains("<p>b big Box(") and h.lawful()
}

# Fields with one name in two records, and `as` in a record.
expect {
	h = TestHost.start(view, start).fire_on("#group", 0, "click", "")
	h.html().contains("<p>far Deep(") and h.lawful()
}
