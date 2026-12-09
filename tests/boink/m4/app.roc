app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Board

# Compile check of the golden Board.roc, and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`): an `{#each}` over a
# derived index list (docs/TEMPLATES_DESIGN.md 5.12).
Model : Board.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Board.init!(flags, ctx)

view : View(Model)
view = Board.view

start : Model
start = { jobs: [{ id: 1, title: "a", done: Bool.False }, { id: 2, title: "b", done: Bool.True }, { id: 3, title: "c", done: Bool.False }], show_done: Bool.False, flips: 0 }

titles : TestHost(Model) -> List(Str)
titles = |h| h.html().split_on("<li").drop_first(1).map(|li| li.split_first(">").map_ok(|p| p.after.split_first("<").map_ok(|q| q.before) ?? "") ?? "")

# Only the kept items show, in source order.
expect {
	h = TestHost.start(view, start)
	titles(h) == ["a", "c"] and h.lawful()
}

# A handler in the second shown item writes its source item (index 2), not item 1:
# the item's env holds its index in the source list. The toggled item leaves the list.
expect {
	h = TestHost.start(view, start).fire_on("button.toggle", 1, "click", "")
	h.model().jobs.map(|j| j.done) == [Bool.False, Bool.True, Bool.True] and titles(h) == ["a"] and h.lawful()
}

# `drop` in a kept item removes its source item.
expect {
	h = TestHost.start(view, start).fire_on("button.drop", 1, "click", "")
	h.model().jobs.map(|j| j.id) == [1, 2] and titles(h) == ["a"] and h.lawful()
}

# A write to a field the filter reads changes the list; the items keep their keys.
expect {
	h = TestHost.start(view, start).fire_on("button.flip", 0, "click", "")
	titles(h) == ["a", "b", "c"] and h.lawful()
}

# After a flip, a handler in the third shown item writes source item 2.
expect {
	h = TestHost.start(view, start).fire_on("button.flip", 0, "click", "").fire_on("button.toggle", 2, "click", "")
	h.model().jobs.map(|j| j.done) == [Bool.False, Bool.True, Bool.True] and titles(h) == ["a", "b", "c"] and h.lawful()
}

# No kept item: the `{:else}` part.
expect {
	h = TestHost.start(view, start).fire_on("button.toggle", 0, "click", "").fire_on("button.toggle", 0, "click", "")
	titles(h) == ["none"] and h.lawful()
}

# The op list boink emits (`Board.ops`, for the release-ops platform flavor) is the one
# `Template.lower` makes from the view: codes, counts and texts, also in switch branches.
# A model for the branch calls (a branch gets its key in `ev`, step K1); they do not read it.
branch_model : Model
branch_model = { jobs: [], show_done: Bool.False, flips: 0 }

shape : Template(Model), U64 -> List(Str)
shape = |t, depth|
	# boink puts a label table (op 7, `n` 2) around each template root (W1) and label scopes
	# (op 7, `n` 1) around components, plain views and wide subscriptions (W3); `lower` has none.
	Template.ops_of(t).keep_if(|o| !(o.code == 7 and o.n != 0)).fold(
		[],
		|acc, o| {
			# `b` of a hole, each, switch or handler: boink puts its read or write sets there (5.11).
			b = if o.code == 10 or o.code == 8 o.b else ""
			# A subscription's `n`: boink adds its write set above the mode bits (E2).
			n = if o.code == 8 o.n.bitwise_and(7) else o.n
			line = "${o.code.to_str()} ${n.to_str()} ${o.a} ${b}"
			if o.code == 6 and depth < 4 {
				br = Box.unbox(o.branch)
				["0", "1", "2", "x"].fold(acc.append(line), |a2, k| a2.concat(shape(br({ model: Box.box(branch_model), env: [], ev: k, block: 0 }), depth + 1)))
			} else {
				acc.append(line)
			}
		},
	)

expect {
	cx = |_| Ctx.none({})
	shape(Board.ops(cx, |_, _| {}), 0) == shape(Template.lower(view, cx), 0)
}
