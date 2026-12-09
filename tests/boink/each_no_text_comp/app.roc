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

# Compile check of the goldens Parent.roc and Tags.roc (BG3: a component with an `{#each}` and
# no text hole), and expects on the test host (scripts/boink-test.sh runs `roc check` and
# `roc test`).
Model : Parent.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Parent.init!(flags, ctx)

view : View(Model)
view = Parent.view

start : Model
start = { a: { tags: ["x", "y", "z"] }, title: "T" }

# One item for each tag of the component's state.
expect {
	h = TestHost.start(view, start)
	h.html().split_on("<li").len() == 4 and h.lawful()
}

# A click on the second item drops its tag from the component's state.
expect {
	h = TestHost.start(view, start).fire_on("li.tag", 1, "click", "")
	h.model().a.tags == ["x", "z"] and h.lawful()
}
