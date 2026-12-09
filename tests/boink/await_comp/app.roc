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
import Parent

# Compile check of the goldens Parent.roc and Child.roc (step AW6.3, docs/BOINK_TASK_WRITES.md
# "AW6.3 result"): an `{#await}` in a component, used twice (at the root field `a` and in each
# item of `rows`). The tests run on the test host, which runs no task: each use mounts its own
# pending part with its own key. The tasks and settles run in the browser test of
# examples/comps_tpl (tests/e2e/comps_tpl_test.roc).
Model : Parent.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Parent.init!(flags, ctx)

view : View(Model)
view = Parent.view

start : Model
start = { a: { q: "a", n: 0, tags: ["x"] }, title: "T", rows: [{ id: 1, c: { q: "r", n: 0, tags: [] } }, { id: 2, c: { q: "s", n: 0, tags: ["y", "z"] } }] }

# Each use has its own key: the state field `q` and the prop `label` the task reads.
expect {
	h = TestHost.start(view, start)
	h.awaits() == ["(\"a\", \"one\")", "(\"r\", \"T\")", "(\"s\", \"T\")"] and h.lawful()
}

# A write of `a.q` changes the key of use 1 only.
expect {
	h = TestHost.start(view, start).fire_on("button.edit-a", 0, "click", "")
	h.awaits() == ["(\"ax\", \"one\")", "(\"r\", \"T\")", "(\"s\", \"T\")"] and h.lawful()
}

# A write of `title` changes the keys of the uses in the items (their prop) only.
expect {
	h = TestHost.start(view, start).fire_on("button.title", 0, "click", "")
	h.awaits() == ["(\"a\", \"one\")", "(\"r\", \"T!\")", "(\"s\", \"T!\")"] and h.lawful()
}

# The component's own handler writes the state of its use: `n` of the second item, no key changes.
expect {
	h = TestHost.start(view, start).fire_on("button.bump", 2, "click", "")
	m = h.model()
	m.rows.map(|r| r.c.n) == [0, 1] and m.a.n == 0 and h.awaits() == ["(\"a\", \"one\")", "(\"r\", \"T\")", "(\"s\", \"T\")"] and h.lawful() and h.html().contains("bump 1")
}

# A drop of an item drops its use and its await.
expect {
	h = TestHost.start(view, start).fire_on("button.drop", 0, "click", "")
	h.awaits() == ["(\"a\", \"one\")", "(\"s\", \"T\")"] and h.lawful()
}

# The op list boink emits (`Parent.ops`, with `Child.ops` and the start box of its await) is
# the one `Template.lower` makes from the view: codes, counts and texts.
shape : Template(Model) -> List(Str)
shape = |t|
	# boink puts a label table (op 7, `n` 2) around the root and a label scope (op 7, `n` 1)
	# around each use (W3); `lower` has none.
	Template.ops_of(t).keep_if(|o| !(o.code == 7)).map(|o| "${o.code.to_str()} ${o.n.to_str()} ${o.a}")

expect {
	cx = |_| Ctx.none({})
	shape(Parent.ops(cx, |_, _| {})) == shape(Template.lower(view, cx))
}
