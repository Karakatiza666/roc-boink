import core.Attr
import core.Codec
import core.Lazy
import core.Lens
import core.Lift
import core.Stored
import core.TestHost
import core.View
import html.Html

## Expects of the test backend (`packages/core/TestHost.roc`), written with the `Html` package.
TestHostTests :: [].{}

# Keyed reconcile: reversing 4 items moves 3 of them and mounts none.
expect {
	lens = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	view = Html.el("div", [Html.on_click(|m| { ..m, xs: m.xs.rev() })], [Html.each(lens, |x| x, Html.el("p", [], [Html.text_of(|x| x)]))])
	h = TestHost.start(view, { xs: ["a", "b", "c", "d"] }).fire_on("div", 0, "click", "")
	h.writes() == 3 and h.lawful() and h.html() == "<div><p>d</p><p>c</p><p>b</p><p>a</p></div>"
}

# Keyed reconcile: a new key mounts one item, a gone key removes one, the rest stay in place.
expect {
	lens = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	view = Html.el("div", [Html.on_click(|m| { ..m, xs: ["a", "x", "c", "d"] })], [Html.each(lens, |x| x, Html.el("p", [], [Html.text_of(|x| x)]))])
	h = TestHost.start(view, { xs: ["a", "b", "c", "d"] }).fire_on("div", 0, "click", "")
	# Remove b (1), mount x: element and hole (2).
	h.writes() == 3 and h.lawful()
}

# Nested each: remove_if removes the item of the nearest each. Only the hot row is visited.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	cells = Lens.new(|r| r.cells, |r, f| { ..r, cells: f(r.cells) })
	cell = Html.el("td", [Html.on_click_remove({})], [Html.text_of(|c| c)])
	view = Html.el("table", [], [Html.each(rows, |r| r.id, Html.el("tr", [], [Html.each(cells, |c| c, cell)]))])
	model = { rows: [{ id: "r0", cells: ["a", "b"] }, { id: "r1", cells: ["c", "d"] }] }
	h = TestHost.start(view, model).fire_on("td", 2, "click", "")
	h.model() == { rows: [{ id: "r0", cells: ["a", "b"] }, { id: "r1", cells: ["d"] }] } and h.evals() == 2 and h.writes() == 1 and h.lawful()
}

# on_list: an item handler writes the list. All items refresh, so the old selection clears.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	row = Html.el("p", [Html.class_of(|r| if (r.sel) "danger" else ""), Html.on_click_list(|i, xs| xs.map_with_index(|r, j| { ..r, sel: j == i }))], [Html.text_of(|r| r.id)])
	view = Html.el("div", [], [Html.each(rows, |r| r.id, row)])
	model = { rows: ["a", "b", "c"].map(|id| { id, sel: Bool.False }) }
	h = TestHost.start(view, model).fire_on("p", 1, "click", "")
	h2 = h.fire_on("p", 2, "click", "")
	h.lawful() and h2.lawful() and h2.html() == "<div><p class=\"\">a</p><p class=\"\">b</p><p class=\"danger\">c</p></div>" and h2.evals() == 7
}

# each_sel: a select refreshes only the old and the new selected item, not the list.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	sel = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) })
	row : View(Html.Sel(Str))
	row = Html.el("p", [Html.class_of(|r| if (r.selected()) "on" else ""), Html.on_click_select({})], [Html.text_of(|r| r.item())])
	view = Html.el("div", [], [Html.text_of(|m| m.sel), Html.each_sel(rows, |r| r, sel, row)])
	h = TestHost.start(view, { rows: ["a", "b", "c", "d"], sel: "" }).fire_on("p", 1, "click", "")
	h2 = h.fire_on("p", 2, "click", "")
	# First: root text, selected key, 2 holes of "b". Second: also the 2 holes of "b" again. Writes: root text, 2 classes.
	h.evals() == 4 and h2.evals() == 6 and h2.writes() == 3 and h2.lawful() and h2.html() == "<div>c<p class=\"\">a</p><p class=\"\">b</p><p class=\"on\">c</p><p class=\"\">d</p></div>"
}

# each_sel: item writes, removes (a click selects, then removes) and root writes keep the selection right.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	sel = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) })
	row : View(Html.Sel(Str))
	row = Html.el(
		"p",
		[Html.class_of(|r| if (r.selected()) "on" else ""), Html.on_click_select({}), Html.on_dblclick(|r| r.map(|x| Str.concat(x, "!"))), Html.on_click_remove({})],
		[Html.focus(Html.Sel.lens({}), Html.text_of(|x| x))],
	)
	view = Html.el("div", [Html.on_key(|e, m| { ..m, sel: e.key })], [Html.each_sel(rows, |r| r, sel, row)])
	h = TestHost.start(view, { rows: ["a", "b", "c"], sel: "c" }).fire_on("p", 1, "dblclick", "")
	h2 = h.fire_on("p", 0, "click", "")
	h3 = h2.fire_on("div", 0, "keydown", "b!")
	h.lawful() and h2.lawful() and h3.lawful() and h2.model() == { rows: ["b!", "c"], sel: "a" } and h3.html() == "<div><p class=\"on\">b!</p><p class=\"\">c</p></div>"
}

# Subscriptions fire as elements "every" and "window". Fire by position also works.
expect {
	view : View(I64)
	view = Html.el("div", [Html.on_click(|n| n * 2)], [Html.text_of(|n| n.to_str()), Html.every(1000, |_, n| n + 1), Html.on_window("keydown", |k, n| if (k == "Escape") 0 else n)])
	h = TestHost.start(view, 5).fire_on("every", 0, "every", "").fire_on("every", 0, "every", "")
	h2 = h.fire(0, "")
	h3 = h2.fire_on("window", 0, "keydown", "Escape")
	h.model() == 7 and h2.model() == 14 and h3.model() == 0 and h3.lawful() and Html.render(view, 5) == "<div>5</div>"
}

# Selectors: descendant compounds, classes and id.
expect {
	view : View({})
	view = Html.el("div", [Html.attr("id", "app")], [Html.el("ul", [Html.class("a b")], [Html.el("li", [], []), Html.el("li", [Html.class("x")], [])])])
	h = TestHost.start(view, {})
	h.count("#app li") == 2 and h.count("ul.a.b li.x") == 1 and h.count("div#app ul.c li") == 0 and h.count("li ul") == 0
}

# The write of a task at the root: all scopes refresh, as after a root handler, and the render law holds.
expect {
	lens = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	view = Html.el("div", [], [Html.text_of(|m| m.done), Html.each(lens, |x| x, Html.el("i", [], [Html.text_of(|x| x)]))])
	h = TestHost.start(view, { done: "", xs: ["a"] }).write(|m| { ..m, done: "yes", xs: m.xs.append("b") })
	h.lawful() and h.html() == "<div>yes<i>a</i><i>b</i></div>" and h.evals() == 4
}

# `on_click_shape`: a write that adds and moves items calls the keys hole, mounts the new item and skips the kept items.
# The items read no index, so the each has no index mark (IX1) and a moved item does not refresh (TX1).
expect {
	xs = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	item = Html.el("p", [], [Html.text_of(|x| x)])
	add = |m| { ..m, n: m.n + 1, xs: m.xs.rev().append("e") }
	shape = Html.el("div", [Html.on_click_shape(add)], [Html.text_of(|m| m.n.to_str()), Html.each(xs, |x| x, item)])
	full = Html.el("div", [Html.on_click(add)], [Html.text_of(|m| m.n.to_str()), Html.each(xs, |x| x, item)])
	model = { xs: ["a", "b", "c", "d"], n: 0 }
	h = TestHost.start(shape, model).fire_on("div", 0, "click", "")
	h2 = TestHost.start(full, model).fire_on("div", 0, "click", "")
	# Root text, keys, the hole of the new item. Writes: root text, 3 moves, the new item (element and hole).
	h.evals() == 3 and h.writes() == 6 and h.lawful() and h2.evals() == 7 and h2.html() == h.html()
}

# `on_click_shape` in an item: the item around the handler refreshes. In its nested list the kept items are skipped.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	tags = Lens.new(|r| r.tags, |r, f| { ..r, tags: f(r.tags) })
	tag = Html.el("i", [], [Html.text_of(|t| t)])
	row = Html.el("li", [Html.on_click_shape(|r| { ..r, n: r.n + 1, tags: r.tags.append("t${r.n.to_str()}") })], [Html.text_of(|r| r.n.to_str()), Html.each(tags, |t| t, tag)])
	view = Html.el("ul", [], [Html.each(rows, |r| r.id, row)])
	h = TestHost.start(view, { rows: [{ id: "a", n: 1.U64, tags: ["x"] }, { id: "b", n: 1.U64, tags: ["y"] }] }).fire_on("li", 1, "click", "")
	# Keys of the rows, the text of "b", keys of its tags, the hole of the new tag.
	h.evals() == 4 and h.lawful() and h.html() == "<ul><li>1<i>x</i></li><li>2<i>y</i><i>t1</i></li></ul>"
}

# `on_click_shape` that also changes the selection of an `each_sel`: the new selected item refreshes, the other kept items do not.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	sel = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) })
	row : View(Html.Sel(Str))
	row = Html.el("p", [Html.class_of(|r| if (r.selected()) "on" else "")], [Html.text_of(|r| r.item())])
	view = Html.el("div", [Html.on_click_shape(|m| { rows: m.rows.append("e"), sel: "a" })], [Html.each_sel(rows, |r| r, sel, row)])
	h = TestHost.start(view, { rows: ["a", "b", "c"], sel: "" }).fire_on("div", 0, "click", "")
	# Keys, selected key, 2 holes of "a", 2 holes of the new item.
	h.evals() == 6 and h.lawful()
}

# `on_click_shape` with a handler that is not shape on the same event: the refresh is full.
expect {
	xs = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	edit = |m| { ..m, xs: m.xs.map(|x| { ..x, t: Str.concat(x.t, "!") }) }
	view = Html.el("div", [Html.on_click_shape(|m| { ..m, xs: m.xs.append({ id: "c", t: "c" }) }), Html.on_click(edit)], [Html.each(xs, |x| x.id, Html.el("p", [], [Html.text_of(|x| x.t)]))])
	h = TestHost.start(view, { xs: [{ id: "a", t: "a" }, { id: "b", t: "b" }] }).fire_on("div", 0, "click", "")
	h.lawful() and h.html() == "<div><p>a!</p><p>b!</p><p>c!</p></div>"
}

# ---- equality gates (docs/gpu/improve-A-model.md, 1) ----

# A gated each after a plain write that leaves the list alone: no keys call, no item visited.
# The ungated each calls the keys hole and every item (TestHost has no read sets).
expect {
	xs = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	input = |items| Html.el("div", [], [Html.el("input", [Html.prop_of("value", |m| m.name), Html.on_input(|v, m| { ..m, name: v })], []), items])
	gated = Lift.each_eq(xs, |x| x, Html.el("p", [], [Html.text_of(|x| x)]))
	plain = Html.each(xs, |x| x, Html.el("p", [], [Html.text_of(|x| x)]))
	model = { xs: ["a", "b", "c"], name: "" }
	h = TestHost.start(input(gated), model).fire_on("input", 0, "input", "z")
	h3 = TestHost.start(input(plain), model).fire_on("input", 0, "input", "z")
	h.evals() == 1 and h.lawful() and h3.evals() == 5 and h.model() == h3.model()
}

# A gated each after a root write that changes one item: the keys hole and that item only.
expect {
	xs = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	item = Html.el("p", [Html.class_of(|x| if (x.done) "done" else "")], [Html.text_of(|x| x.id)])
	view = Html.el("div", [Html.on_click(|m| { xs: m.xs.map(|x| if (x.id == "b") { ..x, done: !x.done } else x) })], [Lift.each_eq(xs, |x| x.id, item)])
	h = TestHost.start(view, { xs: ["a", "b", "c"].map(|id| { id, done: Bool.False }) }).fire_on("div", 0, "click", "")
	h.evals() == 3 and h.writes() == 1 and h.lawful()
}

# A gated each: a new item mounts, a removed one goes, kept equal items are not visited.
# "b" and "c" move, but they read no index: no index mark, no refresh (TX1).
# `keeps_items()` skips the compare too and gives the same counts.
expect {
	xs = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	item = Html.el("p", [], [Html.text_of(|x| x)])
	view = |hint| Html.el("div", [hint(Html.on_click(|m| { xs: m.xs.drop_first(1).append("d") }))], [Lift.each_eq(xs, |x| x, item)])
	h = TestHost.start(view(|a| a), { xs: ["a", "b", "c"] }).fire_on("div", 0, "click", "")
	h2 = TestHost.start(view(|a| a.keeps_items()), { xs: ["a", "b", "c"] }).fire_on("div", 0, "click", "")
	h.evals() == 2 and h.lawful() and h.html() == "<div><p>b</p><p>c</p><p>d</p></div>" and h2.evals() == h.evals() and h2.html() == h.html()
}

# A gated focus refreshes only when its part changed.
expect {
	a = Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) })
	part : View({ n : I64 })
	part = Html.el("p", [], [Html.text_of(|p| p.n.to_str()), Html.text_of(|p| (p.n * 2).to_str())])
	view = Html.el("div", [Html.on_click(|m| { ..m, b: m.b + 1 }), Html.on("dblclick", |_, m| { ..m, a: { n: m.a.n + 1 } })], [Html.text_of(|m| m.b.to_str()), Lift.focus_eq(a, part)])
	h = TestHost.start(view, { a: { n: 1 }, b: 0.I64 }).fire_on("div", 0, "click", "")
	h2 = h.fire_on("div", 0, "dblclick", "")
	h.evals() == 1 and h.lawful() and h2.evals() == 3 and h2.lawful() and h2.html() == "<div>1<p>24</p></div>"
}

# A write in an item of a gated each: only that item is visited (rule 4.6), and an
# item handler that changes nothing leaves the list alone (no keys call).
expect {
	xs = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	item = Html.el("p", [Html.on_click(|x| { ..x, n: x.n + 1 }), Html.on("dblclick", |_, x| x)], [Html.text_of(|x| "${x.id}${x.n.to_str()}")])
	view = Html.el("div", [], [Lift.each_eq(xs, |x| x.id, item)])
	h = TestHost.start(view, { xs: ["a", "b", "c"].map(|id| { id, n: 0.I64 }) }).fire_on("p", 1, "click", "")
	h2 = h.fire_on("p", 2, "dblclick", "")
	h.evals() == 2 and h.lawful() and h.html() == "<div><p>a0</p><p>b1</p><p>c0</p></div>" and h2.evals() == 0 and h2.lawful()
}

# Gates in a moved item do not apply (the item reads with a new env): reverse a list whose
# items hold a gated list, and change an inner item in the same write.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	cells = Lens.new(|r| r.cells, |r, f| { ..r, cells: f(r.cells) })
	row = Html.el("tr", [], [Lift.each_eq(cells, |c| c, Html.el("td", [], [Html.text_of(|c| c)]))])
	flip = |m| { rows: m.rows.rev().map(|r| if (r.id == "r1") { ..r, cells: r.cells.append("z") } else r) }
	view = Html.el("table", [Html.on_click(flip)], [Lift.each_eq(rows, |r| r.id, row)])
	model = { rows: [{ id: "r0", cells: ["a"] }, { id: "r1", cells: ["b"] }, { id: "r2", cells: ["c"] }] }
	h = TestHost.start(view, model).fire_on("table", 0, "click", "")
	h.lawful() and h.html() == "<table><tbody><tr><td>c</td></tr><tr><td>b</td><td>z</td></tr><tr><td>a</td></tr></tbody></table>"
}

# F2: `==` says 0.0 == -0.0, but `to_str` prints "0" and "-0". A gated each keeps the
# old text of an item that changes only that way (the documented caveat: the render
# law breaks); the ungated each is exact.
expect {
	xs = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	item : View(F64)
	item = Html.el("p", [], [Html.text_of(|x| x.to_str())])
	flip = |m| { xs: m.xs.map(|x| -x) }
	model : { xs : List(F64) }
	model = { xs: [0.0] }
	h = TestHost.start(Html.el("div", [Html.on_click(flip)], [Lift.each_eq(xs, |_| "k", item)]), model).fire_on("div", 0, "click", "")
	h2 = TestHost.start(Html.el("div", [Html.on_click(flip)], [Html.each(xs, |_| "k", item)]), model).fire_on("div", 0, "click", "")
	Bool.not(h.lawful()) and h2.lawful() and h2.html() != h.html()
}

# ---- batch 3A: policies, memo, switch_on, Lens.case, each_with_eq ----

# focus_policy: the parent vetoes a change above 3 by resetting the draft to the accepted value.
expect {
	card_lens = Lens.new(|m| m.card, |m, f| { ..m, card: f(m.card) })
	review = |m| if (m.card <= 3) { ..m, ok: m.card } else { ..m, card: m.ok }
	part : View(I64)
	part = Html.el("b", [Html.on_click(|n| n + 2)], [Html.text_of(|n| n.to_str())])
	view = Html.el("div", [], [Html.focus_policy(card_lens, review, part), Html.text_of(|m| "ok ${m.ok.to_str()}")])
	h1 = TestHost.start(view, { card: 0, ok: 0 }).fire_on("b", 0, "click", "")
	h2 = h1.fire_on("b", 0, "click", "")
	h1.model() == { card: 2, ok: 2 } and h2.model() == { card: 2, ok: 2 } and h1.lawful() and h2.lawful()
}

# each_policy: the policy marks the row with the most clicks; the other rows refresh
# (item handlers write at the list), and a removal runs the policy with its key.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	best = |k, m| {
		top = m.rows.fold(0, |acc, r| if (r.n > acc) r.n else acc)
		{ ..m, rows: m.rows.map(|r| { ..r, best: r.n == top and top > 0 }), log: m.log.append(k) }
	}
	row = Html.el("p", [Html.class_of(|r| if (r.best) "best" else ""), Html.on_click(|r| { ..r, n: r.n + 1 }), Html.remove_if("dblclick", |_, _| Bool.True)], [Html.text_of(|r| r.id)])
	view = Html.el("div", [], [Lift.each_policy(rows, |r| r.id, best, row)])
	m0 = { rows: ["a", "b", "c"].map(|id| { id, n: 0, best: Bool.False }), log: [] }
	h1 = TestHost.start(view, m0).fire_on("p", 0, "click", "")
	h2 = h1.fire_on("p", 1, "click", "").fire_on("p", 1, "click", "")
	h3 = h2.fire_on("p", 2, "dblclick", "")
	h1.lawful() and h2.lawful() and h3.lawful() and h2.html() == "<div><p class=\"\">a</p><p class=\"best\">b</p><p class=\"\">c</p></div>" and h3.model().log == ["a", "b", "b", "c"]
}

# each_policy: a write from an item that is not a handler (a subscription in the
# row) runs the policy too, and the wide gate refreshes the sibling it changed.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	only = |k, m| { ..m, rows: m.rows.map(|r| { ..r, on: r.id == k }) }
	row = Html.el("p", [Html.class_of(|r| if (r.on) "on" else "")], [Html.text_of(|r| r.id), Html.on_port("tick", |_, r| r)])
	view = Html.el("div", [], [Lift.each_policy(rows, |r| r.id, only, row)])
	m0 = { rows: [{ id: "a", on: Bool.True }, { id: "b", on: Bool.False }] }
	h = TestHost.start(view, m0).fire_on("port", 1, "port", "")
	h.model().rows == [{ id: "a", on: Bool.False }, { id: "b", on: Bool.True }] and h.lawful()
}

# each_with_eq: an item writes the shared state; every item shows it. A write
# elsewhere that changes neither the list nor the shared state calls no item hole.
expect {
	items = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })
	sh = Lens.new(|m| m.sh, |m, f| { ..m, sh: f(m.sh) })
	row = Html.el("p", [Html.on_click(|p| Lens.map_shared(p, |c| c + 1))], [Html.text_of(|p| "${p.local} ${p.shared.to_str()}")])
	view = Html.el("div", [Html.on_dblclick(|m| { ..m, other: m.other + 1 })], [Lift.each_with_eq(items, |x| x, sh, row), Html.text_of(|m| m.other.to_str())])
	h1 = TestHost.start(view, { items: ["a", "b"], sh: 0.I64, other: 0.I64 }).fire_on("p", 0, "click", "")
	h2 = h1.fire_on("div", 0, "dblclick", "")
	h1.lawful() and h1.html() == "<div><p>a 1</p><p>b 1</p>0</div>" and h2.lawful() and h2.evals() == 1
}

# memo: the child refreshes only when the projection changed.
expect {
	view = Html.el("div", [Html.on_click(|m| { ..m, other: m.other + 1 }), Html.on_dblclick(|m| { ..m, xs: m.xs.append("z") })], [Lift.memo(|m| m.xs.len(), Html.text_of(|n| "${n.to_str()} items"))])
	h1 = TestHost.start(view, { xs: ["a"], other: 0 }).fire_on("div", 0, "click", "")
	h2 = h1.fire_on("div", 0, "dblclick", "")
	h1.evals() == 0 and h2.evals() == 1 and h2.html() == "<div>2 items</div>" and h2.lawful()
}

# switch_on over a tag union, with Lens.case and focus_try for the case's state.
expect {
	Page : [Home, Count(I64), About]
	page_lens : Lens({ page : Page }, Page)
	page_lens = Lens.new(|m| m.page, |m, f| { ..m, page: f(m.page) })
	count = page_lens.compose(
		Lens.case(
			|p| match p {
				Count(n) => Is(n)
				other => Isnt(other)
			},
			|n| Count(n),
		),
	)
	kind = |p| match p {
		Home => HomeId
		Count(_) => CountId
		About => AboutId
	}
	counter : View(I64)
	counter = Html.el("b", [Html.on_click(|n| n + 1)], [Html.text_of(|n| n.to_str())])
	page_view = |id| match id {
		HomeId => Html.text("home")
		CountId => Html.focus_try(count, counter)
		AboutId => Html.text("about")
	}
	view = Html.el("div", [Html.on_dblclick(|_| { page: Count(5) })], [Html.switch_on(|m| kind(m.page), [HomeId, CountId, AboutId], page_view)])
	h1 = TestHost.start(view, { page: Home }).fire_on("div", 0, "dblclick", "")
	h2 = h1.fire_on("b", 0, "click", "")
	h1.html() == "<div><b>5</b></div>" and h2.model() == { page: Count(6) } and h2.lawful()
}

# Lens.find: a stable lens to the row with an id, for focus_try (or Io.focus).
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	b = rows.compose(Lens.find(|r| r.id == "b"))
	part = Html.el("i", [Html.on_click(|r| { ..r, n: r.n + 1 })], [Html.text_of(|r| r.n.to_str())])
	view = Html.el("div", [], [Html.focus_try(b, part)])
	h = TestHost.start(view, { rows: [{ id: "a", n: 0 }, { id: "b", n: 0 }] }).fire_on("i", 0, "click", "")
	h.model().rows == [{ id: "a", n: 0 }, { id: "b", n: 1 }] and h.lawful()
}

# A windowed each (the rows each of kind 2 under the window mark) refreshes after an
# insert at the top of its full window: the new row comes in, the last row goes (MC4b).
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	win = Lens.new(|m| m.win, |m, f| { ..m, win: f(m.win) })
	add = Html.el("button", [Html.on_click(|m| { ..m, rows: ["x"].concat(m.rows) })], [])
	view = Html.el("div", [], [add, Html.each_window([Html.attr("id", "box")], rows, |r| r, win, Html.el("p", [], [Html.text_of(|r| r)]))])
	h = TestHost.start(view, { rows: ["a", "b", "c", "d", "e"], win: { ..Html.list_window(10, 20), overscan: 0 } }).fire_on("button", 0, "click", "")
	h.count("#box p") == 3 and h.html().contains("<p>x</p><p>a</p><p>b</p>") and !h.html().contains("<p>c</p>") and h.lawful()
}

# View.persist (ST8): at mount one task node "persist 0" (the change number) and the `storage` subscription of the
# key (area 0, a tab, the name); it shows nothing; a changed value is a new number (the
# host starts the node again), the same value is not; a write that touches nothing else keeps it.
expect {
	theme = Stored.local("prefs.theme", Codec.text)
	lens = Lens.new(|m| m.theme, |m, f| { ..m, theme: f(m.theme) })
	view = Html.el("p", [], [View.persist(theme, lens, |_, m| m), Html.text_of(|m| m.theme)])
	h0 = TestHost.start(view, { theme: "light", n: 0 })
	h1 = h0.write(|m| { ..m, n: 1 })
	h2 = h1.write(|m| { ..m, theme: "dark" })
	h3 = h2.write(|m| { ..m, theme: "dark", n: 2 })
	h4 = h3.write(|m| { ..m, theme: "light" })
	storage = |h| h.dom().map(
		|n| match n {
			El(e) => e.children.keep_if(
				|c| match c {
					Sub(x) => x.kind == "storage" and x.arg == "0\tprefs.theme"
					_ => Bool.False
				},
			).len()
			_ => 0
		},
	)
	h0.tasks() == ["persist 0"] and h1.tasks() == ["persist 0"] and h2.tasks() == ["persist 1"] and h3.tasks() == ["persist 1"] and h4.tasks() == ["persist 2"] and storage(h0) == [1] and storage(h4) == [1] and h0.html() == "<p>light</p>" and h2.html() == "<p>dark</p>" and Stored.sub_arg(theme) == "0\tprefs.theme"
}

# The session area is 1 in the subscription's argument.
expect {
	tab = Stored.session("tab", Codec.text)
	lens = Lens.new(|m| m.t, |m, f| { ..m, t: f(m.t) })
	h = TestHost.start(View.persist(tab, lens, |_, m| m), { t: "" })
	h.tasks() == ["persist 0"] and Stored.sub_arg(tab) == "1\ttab"
}

# ---- lazy eaches (WN1): TestHost has no layout, so a lazy each mounts places [0, initial) ----

# One model for all the lazy tests: each model type specializes all of TestHost again
# (`roc test --specialize=yes`), so the tests share one.
LazyModel : { rows : List(U64), other : U64, shown : Lazy.Shown, fires : U64, gs : List(Group), sel : U64 }

lazy_model : U64 -> LazyModel
lazy_model = |n| { rows: (0.U64..<n).iter().collect(), other: 0, shown: { start: 0, end: 0, len: 0, pinned: Err(None) }, fires: 0, gs: [], sel: 0 }

lazy_rows : Lens(LazyModel, List(U64))
lazy_rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

# A row: its number, a button that adds 1000 to it and one that removes it.
lazy_row : View(U64)
lazy_row = Html.el("p", [], [Html.text_of(|x| x.to_str()), Html.el("button", [Html.on_click(|x| x + 1000)], []), Html.el("i", [Html.on_click_remove({})], [])])

lazy_view : Lazy(LazyModel) -> View(LazyModel)
lazy_view = |opts| Html.el("div", [Html.on_click(|m| { ..m, other: m.other + 1 })], [Html.el("section", [], [Lift.each_lazy(lazy_rows, |x| x.to_str(), opts, lazy_row)])])

# `initial`: 50 by default, or the app's; the render law over the host's range.
expect {
	h = TestHost.start(lazy_view(Lazy.{}), lazy_model(100))
	h7 = TestHost.start(lazy_view(Lazy.{ initial: 7 }), lazy_model(100))
	short = TestHost.start(lazy_view(Lazy.{ initial: 7 }), lazy_model(3))
	h.count("p") == 50
		and h7.count("p") == 7
		and short.count("p") == 3
		and h.lawful()
		and h7.lawful()
		and short.lawful()
		and h7.range("section") == Ok({ start: 0, end: 7, len: 100, pinned: Err(None) })
		and TestHost.ranges(h7) == [{ start: 0, end: 7, pin: 0 }]
		and h7.range("i") == Err(NoLazy)
}

# `scroll`: the slice moves as a window move: the rows that stay are kept (no hole call),
# the new rows mount. Calls: the header and the keys, then one hole for each new row.
expect {
	h = TestHost.start(lazy_view(Lazy.{ initial: 7 }), lazy_model(100)).scroll("section", 10, 5)
	h2 = h.scroll("section", 12, 5)
	h.count("p") == 5
		and h.lawful()
		and Str.contains(h.html(), "<p>10<button>")
		and !Str.contains(h.html(), "<p>9<button>")
		and h.range("section") == Ok({ start: 10, end: 15, len: 100, pinned: Err(None) })
		and h2.evals() == 4
		and h2.lawful()
		and h2.scroll("section", 95, 10).range("section") == Ok({ start: 95, end: 100, len: 100, pinned: Err(None) })
}

# An item write reaches the source item; `drop` removes it; a write outside the list calls
# the header, the keys and the mounted rows' holes only (no read sets here).
expect {
	h = TestHost.start(lazy_view(Lazy.{ initial: 7 }), lazy_model(100)).scroll("section", 10, 5)
	w = h.fire_on("button", 1, "click", "")
	d = h.fire_on("i", 0, "click", "")
	o = h.fire_on("div", 0, "click", "")
	w.model().rows.get(11) == Ok(1011)
		and w.lawful()
		and d.model().rows.len() == 99
		and d.model().rows.get(10) == Ok(11)
		and d.lawful()
		and d.count("p") == 5
		and o.evals() == 2 + 5
		and o.lawful()
}

# The range event: on mount, after a scroll and after a write that changes the length; not
# after a write that changes none of its four values.
expect {
	opts : Lazy(LazyModel)
	opts = Lazy.{ initial: 7, on_range: |r, m| { ..m, shown: r, fires: m.fires + 1 } }
	h = TestHost.start(lazy_view(opts), lazy_model(100))
	s = h.scroll("section", 20, 5)
	o = s.fire_on("div", 0, "click", "")
	grow = o.write(|m| { ..m, rows: m.rows.append(100) })
	h.model().shown == { start: 0, end: 7, len: 100, pinned: Err(None) }
		and h.model().fires == 1
		and s.model().shown == { start: 20, end: 25, len: 100, pinned: Err(None) }
		and s.model().fires == 2
		and o.model().fires == 2
		and grow.model().fires == 3
		and grow.model().shown.len == 101
		and grow.lawful()
}

# `scroll_to!` on a host with no layout (`Ctx.say!` kind 3): Key and Index, the four alignments.
expect {
	h = TestHost.start(lazy_view(Lazy.{ initial: 10 }), lazy_model(100))
	at = |x, t| (x.scroll_to("section", t).range("section") ?? { start: 0, end: 0, len: 0, pinned: Err(None) }).start
	at(h, "i 40 start") == 40
		and at(h, "i 40 center") == 35
		and at(h, "i 40 end") == 31
		and at(h, "i 4 nearest") == 0
		and at(h, "i 40 nearest") == 31
		and at(h.scroll("section", 50, 10), "i 45 nearest") == 45
		and at(h, "k 70 start") == 70
		and at(h, "k nope start") == 0
		and at(h, "i 500 start") == 99
		and h.scroll_to("section", "k 70 center").lawful()
}

# `scroll_to!` with `Key` on a kept list: the place among the kept items, not the source index.
expect {
	odd : Lens(LazyModel, List(U64))
	odd = lazy_rows
	view = Html.el("section", [], [Lift.each_lazy_kept(odd, |x| x % 2 == 1, |x| x.to_str(), Lazy.{ initial: 4 }, lazy_row)])
	h = TestHost.start(view, lazy_model(100))
	h2 = h.scroll_to("section", "k 41 start")
	h.count("p") == 4
		and h.lawful()
		and h2.range("section") == Ok({ start: 20, end: 24, len: 50, pinned: Err(None) })
		and Str.contains(h2.html(), "<p>41<button>")
		and h2.lawful()
		and h2.fire_on("button", 0, "click", "").model().rows.get(41) == Ok(1041)
}

# Two lazy eaches (a component used twice): two ranges; the law over both.
expect {
	part = |id| Html.el("section", [Html.attr("id", id)], [Lift.each_lazy(lazy_rows, |x| x.to_str(), Lazy.{ initial: 3 }, lazy_row)])
	view = Html.el("div", [], [part("a"), part("b")])
	h = TestHost.start(view, lazy_model(20)).scroll("section#b", 5, 4)
	TestHost.ranges(h) == [{ start: 0, end: 3, pin: 0 }, { start: 5, end: 9, pin: 0 }]
		and h.count("p") == 7
		and h.lawful()
}

Group : { id : Str, rows : List(U64) }

group_rows : Lens(Group, List(U64))
group_rows = Lens.new(|g| g.rows, |g, f| { ..g, rows: f(g.rows) })

groups_lens : Lens(LazyModel, List(Group))
groups_lens = Lens.new(|m| m.gs, |m, f| { ..m, gs: f(m.gs) })

group_view : View(Group)
group_view = Html.el("section", [Html.attr_of("id", |g| g.id)], [Lift.each_lazy(group_rows, |x| x.to_str(), Lazy.{ initial: 2 }, Html.el("p", [], [Html.text_of(|x| x.to_str())]))])

# A lazy each in the item of another each: one range for each item that is mounted.
expect {
	view = Html.el("div", [], [Lift.each(groups_lens, |g| g.id, group_view)])
	m = { ..lazy_model(0), gs: [{ id: "a", rows: [1, 2, 3, 4] }, { id: "b", rows: [5, 6, 7, 8, 9] }] }
	h = TestHost.start(view, m).scroll("section#b", 2, 3)
	TestHost.ranges(h) == [{ start: 0, end: 2, pin: 0 }, { start: 2, end: 5, pin: 0 }]
		and h.html() == "<div><section id=\"a\"><p>1</p><p>2</p></section><section id=\"b\"><p>7</p><p>8</p><p>9</p></section></div>"
		and h.lawful()
}

sel_mark : LazyModel, List(U64), U64 -> Str
sel_mark = |m, env, _| {
	x = m.rows.get(env.last() ?? 0) ?? 0
	if (x == m.sel) "*${x.to_str()}" else x.to_str()
}

sel_view : View(LazyModel)
sel_view = {
	pick = On("click", 3, Pure(|m, _, _, _| { ..m, sel: 1 }))
	row = Html.el("p", [], [TextOf(sel_mark)])
	each = EachBy(3, |m, env, d| Lift.lazy_keys(m.rows, env, d, |x| x.to_str()), |m, env, d| "${Lift.lazy_header(m.rows, env, d, |x| x.to_str())} ${m.sel.to_str()}", El(Lazy.options(Lazy.{ initial: 3 }, 2), [], [row]))
	Html.el("div", [], [Html.el("button", [pick], []), each])
}

# A selection (flag 2): the header gives the selected key after the pin key; a select write
# refreshes the old and the new selected row only (the selection hole and two row holes).
expect {
	h = TestHost.start(sel_view, lazy_model(4)).fire_on("button", 0, "click", "")
	h.html() == "<div><button></button><p>0</p><p>*1</p><p>2</p></div>" and h.evals() == 3 and h.lawful()
}

# The render law of a host with lazy eaches: the rows are cut by place to its ranges.
expect {
	page = "<s>\u(16)\u(17)<p>0</p>\u(17)<p>1</p>\u(17)<p>2</p>\u(17)<p>3</p>\u(18)</s>"
	View.ranged(page, [{ start: 1, end: 3, pin: 0 }]) == "<s><p>1</p><p>2</p></s>"
		and View.ranged(page, [{ start: 2, end: 3, pin: 1 }]) == "<s><p>0</p><p>2</p></s>"
		and View.ranged(page, []) == "<s></s>"
}
