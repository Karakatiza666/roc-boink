app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Tags

# Compile check of the golden Tags.roc (BG3: an app template with an `{#each}` and no text
# hole), and expects on the test host (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Tags.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Tags.init!(flags, ctx)

view : View(Model)
view = Tags.view

start : Model
start = { tags: ["x", "y", "z"] }

# One item for each tag.
expect {
	h = TestHost.start(view, start)
	h.html().split_on("<li").len() == 4 and h.lawful()
}

# A click on the second item drops its tag.
expect {
	h = TestHost.start(view, start).fire_on("li.tag", 1, "click", "")
	h.model().tags == ["x", "z"] and h.lawful()
}
