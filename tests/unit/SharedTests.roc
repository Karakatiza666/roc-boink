import core.Lens
import core.TestHost
import core.View
import html.Html

## Shared state (docs/BOINK_SHARED_STATE.md): `each_with` over
## `Lens.shared({})`, a `focus` of `local.with_shared(...)`, and the refresh rule
## of an `each_with` on a host without read sets (TestHost): all items, at each write.
SharedTests :: [].{}

Row : { id : Str, n : I64 }

Model : { shared : { tag : Str }, rows : List(Row) }

rows : Lens(Model, List(Row))
rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

start : Model
start = { shared: { tag: "a" }, rows: [{ id: "r1", n: 0 }, { id: "r2", n: 0 }, { id: "r3", n: 0 }] }

# A row shows its own count and the shared tag. "i" writes the row, "s" the shared tag.
row : View(Html.Shared(Row, { tag : Str }))
row = Html.el(
	"p",
	[],
	[
		Html.text_of(|p| "${p.local.id}:${p.local.n.to_str()}:${p.shared.tag}"),
		Html.el("i", [Html.on_click(|p| { ..p, local: { ..p.local, n: p.local.n + 1 } })], []),
		Html.el("s", [Html.on_click(|p| { ..p, shared: { tag: "${p.shared.tag}!" } })], []),
	],
)

shared_view : View(Model)
shared_view = Html.el(
	"div",
	[],
	[
		Html.el("b", [Html.on_click(|m| { ..m, shared: { tag: "q" } }).writes("shared.tag")], []),
		Html.el("u", [Html.on_click_shape(|m| { shared: { tag: "z" }, rows: m.rows.append({ id: "r4", n: 0 }) })], []),
		Html.each_with(rows, |r| r.id, Lens.shared({}), row),
	],
)

# A row write refreshes all rows (C2: no fingerprint); only its row's text changes.
# Holes called: the keys and the three rows' texts.
expect {
	h = TestHost.start(shared_view, start).fire_on("i", 1, "click", "")
	h.lawful() and h.writes() == 1 and h.evals() == 4 and h.html().contains("r2:1:a")
}

# A row write of the shared state shows in every row (C2: the other rows refresh with no fingerprint).
expect {
	h = TestHost.start(shared_view, start).fire_on("s", 0, "click", "")
	h.lawful() and h.writes() == 3 and h.html().contains("r1:0:a!") and h.html().contains("r2:0:a!") and h.html().contains("r3:0:a!")
}

# A root write of the shared state refreshes all rows.
expect {
	h = TestHost.start(shared_view, start).fire_on("b", 0, "click", "")
	h.lawful() and h.writes() == 3 and h.html().contains("r1:0:q")
}

# A shape write that changes the shared state refreshes the kept rows too.
expect {
	h = TestHost.start(shared_view, start).fire_on("u", 0, "click", "")
	h.lawful() and h.html().contains("r1:0:z") and h.html().contains("r4:0:z")
}

# Without `each_with`: a plain `each` over a pair of the row and the shared
# state. A row write of the shared state refreshes only that row, so the other
# rows are stale and the render law breaks. This is why `each_with` refreshes
# all its rows.
expect {
	pairs : Lens(Model, List(Html.Shared(Row, { tag : Str })))
	pairs = Lens.new(
		|m| m.rows.map(|r| { local: r, shared: m.shared }),
		|m, f| {
			ps = f(m.rows.map(|r| { local: r, shared: m.shared }))
			changed = ps.find_first(|p| p.shared != m.shared) ?? { local: { id: "", n: 0 }, shared: m.shared }
			{ shared: changed.shared, rows: ps.map(|p| p.local) }
		},
	)
	view = Html.el("div", [], [Html.each(pairs, |p| p.local.id, row)])
	h = TestHost.start(view, start).fire_on("s", 0, "click", "")
	!h.lawful()
}

# A `focus` of `local.with_shared(Lens.shared({}))`: two parts with their own state and the shared state.
expect {
	Part : { n : I64 }
	pm : { shared : { tag : Str }, a : Part, b : Part }
	pm = { shared: { tag: "a" }, a: { n: 0 }, b: { n: 0 } }
	part : View(Html.Shared(Part, { tag : Str }))
	part = Html.el(
		"p",
		[Html.on_click(|p| { local: { n: p.local.n + 1 }, shared: { tag: "x" } })],
		[Html.text_of(|p| "${p.local.n.to_str()}${p.shared.tag}")],
	)
	la = Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) })
	lb = Lens.new(|m| m.b, |m, f| { ..m, b: f(m.b) })
	view = Html.el("div", [], [Html.focus(la.with_shared(Lens.shared({})), part), Html.focus(lb.with_shared(Lens.shared({})), part)])
	h = TestHost.start(view, pm).fire_on("p", 0, "click", "")
	h.lawful() and h.html() == "<div><p>1x</p><p>0x</p></div>"
}
