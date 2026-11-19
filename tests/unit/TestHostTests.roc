import core.Lens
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

# focus_keyed: a write in scope "a" skips the keyed sibling "b", but not the unkeyed focus.
expect {
	la = Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) })
	lb = Lens.new(|m| m.b, |m, f| { ..m, b: f(m.b) })
	part : View(I64)
	part = Html.el("p", [Html.on_click(|n| n + 1)], [Html.text_of(|n| n.to_str())])
	view = Html.el("div", [], [Html.focus_keyed("a", la, part), Html.focus_keyed("b", lb, part), Html.focus(lb, part)])
	h = TestHost.start(view, { a: 0, b: 0 }).fire_on("p", 0, "click", "")
	h.evals() == 2 and h.writes() == 1 and h.lawful() and h.model() == { a: 1, b: 0 }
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
	row = Html.el("p", [Html.class_of(|r| if r.sel "danger" else ""), Html.on_click_list(|i, xs| xs.map_with_index(|r, j| { ..r, sel: j == i }))], [Html.text_of(|r| r.id)])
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
	row = Html.el("p", [Html.class_of(|r| if r.selected() "on" else ""), Html.on_click_select({})], [Html.text_of(|r| r.item())])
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
		[Html.class_of(|r| if r.selected() "on" else ""), Html.on_click_select({}), Html.on_dblclick(|r| r.map(|x| Str.concat(x, "!"))), Html.on_click_remove({})],
		[Html.focus(Html.Sel.lens({}), Html.text_of(|x| x))],
	)
	view = Html.el("div", [Html.on("keydown", |k, m| { ..m, sel: k })], [Html.each_sel(rows, |r| r, sel, row)])
	h = TestHost.start(view, { rows: ["a", "b", "c"], sel: "c" }).fire_on("p", 1, "dblclick", "")
	h2 = h.fire_on("p", 0, "click", "")
	h3 = h2.fire_on("div", 0, "keydown", "b!")
	h.lawful() and h2.lawful() and h3.lawful() and h2.model() == { rows: ["b!", "c"], sel: "a" } and h3.html() == "<div><p class=\"on\">b!</p><p class=\"\">c</p></div>"
}

# `on_input_at`: a write that changes no list does not call the keys hole or visit the items.
expect {
	xs = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	name = Lens.new(|m| m.name, |m, f| { ..m, name: f(m.name) })
	items = Html.each(xs, |x| x, Html.el("p", [], [Html.text_of(|x| x)]))
	quiet = Html.el("div", [], [Html.el("input", [Html.prop_of("value", |m| m.name), Html.on_input_at(name, |v, _| v)], []), items])
	loud = Html.el("div", [], [Html.el("input", [Html.prop_of("value", |m| m.name), Html.on_input(|v, m| { ..m, name: v })], []), items])
	model = { xs: ["a", "b", "c"], name: "" }
	h = TestHost.start(quiet, model).fire_on("input", 0, "input", "z")
	h2 = TestHost.start(loud, model).fire_on("input", 0, "input", "z")
	h.evals() == 1 and h.writes() == 1 and h.lawful() and h2.evals() == 5 and h2.model() == h.model()
}

# `on_input_at` with a handler that is not quiet on the same event: the refresh is not quiet.
expect {
	xs = Lens.new(|m| m.xs, |m, f| { ..m, xs: f(m.xs) })
	name = Lens.new(|m| m.name, |m, f| { ..m, name: f(m.name) })
	input = Html.el("input", [Html.on_input_at(name, |v, _| v), Html.on_input(|v, m| { ..m, xs: m.xs.append(v) })], [])
	view = Html.el("div", [], [input, Html.each(xs, |x| x, Html.el("p", [], [Html.text_of(|x| x)]))])
	h = TestHost.start(view, { xs: ["a"], name: "" }).fire_on("input", 0, "input", "z")
	h.lawful() and h.count("p") == 2
}

# `on_input_at` in an item: the item around the handler refreshes, the other items do not.
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	draft = Lens.new(|r| r.draft, |r, f| { ..r, draft: f(r.draft) })
	row = Html.el("input", [Html.prop_of("value", |r| r.draft), Html.on_input_at(draft, |v, _| v)], [])
	view = Html.el("div", [], [Html.text_of(|m| m.rows.len().to_str()), Html.each(rows, |r| r.id, row)])
	h = TestHost.start(view, { rows: ["a", "b", "c"].map(|id| { id, draft: "" }) }).fire_on("input", 1, "input", "z")
	# Root text and the value of item "b".
	h.evals() == 2 and h.writes() == 1 and h.lawful()
}

# Subscriptions fire as elements "every" and "window". Fire by position also works.
expect {
	view : View(I64)
	view = Html.el("div", [Html.on_click(|n| n * 2)], [Html.text_of(|n| n.to_str()), Html.every(1000, |_, n| n + 1), Html.on_window("keydown", |k, n| if k == "Escape" 0 else n)])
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
	row = Html.el("p", [Html.class_of(|r| if r.selected() "on" else "")], [Html.text_of(|r| r.item())])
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
