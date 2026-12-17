app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Nested

# Compile check of the goldens Nested.roc and Items.roc, and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`): a lazy each in the item of another
# `{#each}` (each item has its own range), and in a component (each use has its own range).
Model : Nested.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Nested.init!(flags, ctx)

view : View(Model)
view = Nested.view

start : Model
start = {
	gs: [{ id: "g1", rows: [1, 2, 3, 4, 5] }, { id: "g2", rows: [6, 7, 8, 9, 10, 11] }],
	mark: "",
	a: ["a0", "a1", "a2", "a3", "a4", "a5"],
	b: ["b0", "b1", "b2", "b3", "b4"],
}

# The text of the rows of a render: `<p>` to `</p>`.
rows : TestHost(m) -> List(Str)
rows = |h| TestHost.html(h).split_on("<p>").drop_first(1).map(|p| p.split_on("</p>").first() ?? "")

# Each of the four lazy eaches mounts places [0, 3): two in the groups, two in the uses of `Items`.
expect {
	h = TestHost.start(view, start)
	rows(h) == ["g1:1", "g1:2", "g1:3", "g2:6", "g2:7", "g2:8", "a0", "a1", "a2", "b0", "b1", "b2"]
		and h.lawful()
}

# The ranges are in document order (the render law takes them so): the groups first, then the uses.
# A `scroll` of one selector moves the first lazy each at or in it.
expect {
	h = TestHost.start(view, start)
	g2 = h.scroll("#g2", 3, 3)
	items = h.scroll("section.items", 4, 3)
	rows(g2) == ["g1:1", "g1:2", "g1:3", "g2:9", "g2:10", "g2:11", "a0", "a1", "a2", "b0", "b1", "b2"]
		and g2.range("#g2") == Ok({ start: 3, end: 6, len: 6, pinned: Err(None) })
		and g2.range("#g1") == Ok({ start: 0, end: 3, len: 5, pinned: Err(None) })
		and g2.lawful()
		and rows(items) == ["g1:1", "g1:2", "g1:3", "g2:6", "g2:7", "g2:8", "a4", "a5", "b0", "b1", "b2"]
		and items.lawful()
}

# An outer field (`mark`, read by the rows of the groups) refreshes the mounted rows of each group.
expect {
	h = TestHost.fire_on(TestHost.start(view, start).scroll("#g1", 2, 3), "button.mark", 0, "click", "")
	rows(h) == ["g1:3!", "g1:4!", "g1:5!", "g2:6!", "g2:7!", "g2:8!", "a0", "a1", "a2", "b0", "b1", "b2"] and h.lawful()
}
