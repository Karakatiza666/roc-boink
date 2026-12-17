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
import Many

# The golden Many.roc (IT1) type-checks, and the test host mounts it: `{#each}` over a `Dict`, a
# `Set`, a range, a call and an `Iter` chain, tuple and record patterns, and a List field with a
# pattern. After each write the live DOM equals the static render (the render law), so the
# keys, the item reads and the index holes follow the source.
Model : Many.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Many.init!(flags, ctx)

view : View(Model)
view = Many.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Many.ops

start : Model
start = {
	users: Dict.empty().insert(1, { name: "ann", age: 2 }).insert(2, { name: "bo", age: 1 }).insert(3, { name: "cy", age: 0 }),
	tags: Set.empty().insert("a").insert("b"),
	rows: [{ id: 1, label: "x", note: "n" }, { id: 2, label: "y", note: "m" }],
	groups: Dict.empty().insert(1, ["p", "q"]),
	stars: 2,
	picked: 0,
}

shows : Str, Str -> Bool
shows = |html, part| html.contains(part)

expect {
	h = TestHost.start(view, start)
	html = h.html()
	h.lawful() and shows(html, "ann") and shows(html, "<b>cy</b>") and shows(html, "1: y") and shows(html, "<i>1</i>")
}

# An insert, an update of an existing key and a remove (the positions of the rows after it move: the
# odd class and the index of each row follow), and a write of another field.
expect {
	h = TestHost.start(view, start)
	a = h.write(|m| { ..m, users: m.users.insert(4, { name: "di", age: 1 }) })
	b = a.write(|m| { ..m, users: m.users.insert(2, { name: "bob", age: 1 }) })
	c = b.write(|m| { ..m, users: m.users.remove(1) })
	d = c.write(|m| { ..m, stars: 4, tags: m.tags.remove("a") })
	e = d.write(|m| { ..m, groups: m.groups.insert(2, ["r"]), rows: m.rows.append({ id: 3, label: "z", note: "o" }) })
	a.lawful() and shows(a.html(), "di") and b.lawful() and shows(b.html(), "bob") and c.lawful() and !shows(c.html(), "ann") and d.lawful() and shows(d.html(), "<i>3</i>") and e.lawful() and shows(e.html(), "2: z")
}

# IT2: an iterated each in an item of another (its list made from the outer item): a write of
# an outer item changes the inner items, and of the outer list adds an outer item with its own.
expect {
	h = TestHost.start(view, start)
	a = h.write(|m| { ..m, rows: m.rows.map(|r| if r.id == 2 { ..r, note: "w" } else r) })
	b = a.write(|m| { ..m, rows: m.rows.append({ id: 5, label: "k", note: "v" }) })
	h.lawful() and shows(h.html(), "<i>m2</i>") and a.lawful() and shows(a.html(), "<i>w2</i>") and !shows(a.html(), "<i>m2</i>") and b.lawful() and shows(b.html(), "<i>v5</i>") and shows(b.html(), "<b>5</b>")
}

# Emptied: the `{:else}` shows.
expect {
	h = TestHost.start(view, start).write(|m| { ..m, users: Dict.empty() })
	h.lawful() and shows(h.html(), "No users")
}
