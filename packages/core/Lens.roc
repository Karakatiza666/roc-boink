## A lens with a modify function. It has no `set`: `get` then `set` copies the
## model, `over` writes in place (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 5.1).
##
## The laws a lens must keep (signals 4.7). `focus`, `each` and their gates
## rely on them; nothing checks them at run time:
##
## - get-over: `lens.read(lens.modify(s, f)) == f(lens.read(s))`. Every hole
##   reads what a handler wrote.
## - over-identity: `lens.modify(s, |a| a) == s`. A scope that writes nothing
##   changes nothing. An effectful item handler (a task starter) writes its
##   item back unchanged through the lens, so a lens that breaks this law
##   changes the model when a task starts.
## - over-over: `lens.modify(lens.modify(s, f), g) == lens.modify(s, |a| g(f(a)))`.
##   Replies and task writes compose.
## - in place: `over` passes `f` a part that is unique when `s` is (never
##   get-then-set). Only performance depends on it.
## - stored or computed lists: `each` takes an item out of its list while an
##   effectful (`Ctx`) item handler runs, so the item is unique there and its
##   write is in place. It writes the list one item shorter, then one longer,
##   through the lens, which a lens to a stored list (a field) keeps as it is.
##   A list lens whose `get` computes the list (a filter, a sort) must not see
##   those writes: use `each_computed` (`Lift`, `Html`) for it, which keeps the
##   list's length and order for every item write (finding F1 of
##   docs/gpu/improve-A-model.md, 4.1); its `Ctx` item handlers copy the parts
##   of the item they write.
## - filtered lenses (a list lens whose `get` keeps some items): get-over holds
##   for writes that keep the filter true of the kept items; an item that stops
##   matching leaves the view, as intended. Through an `each_computed`, a write
##   keeps the length and the order of the visible list (an item edit), drops
##   one item (`on_click_remove`), or is the whole new list (`on_list`), so a
##   setter that puts the visible items back by key and drops the visible keys
##   that are gone is enough (tests/desktop/apps/lists.roc).
Lens(s, a) := { get : s -> a, over : s, (a -> a) -> s }.{
	new : (s -> a), (s, (a -> a) -> s) -> Lens(s, a)
	new = |get, over| { get, over }

	## Read the part.
	read : Lens(s, a), s -> a
	read = |lens, s| (lens.get)(s)

	## Change the part in place.
	modify : Lens(s, a), s, (a -> a) -> s
	modify = |lens, s, f| (lens.over)(s, f)

	## The part of a component that reads shared state: its own state
	## (`local`) and the shared state (`shared`). The root model of an app with
	## shared state has a `shared` field too, so a composable typed on
	## `{ shared : { auth : Auth, .. }, .. }` works at the root and in any such part.
	Shared(a, b) : { local : a, shared : b }

	## A lens to the `shared` field of any record: the root model, or a `Shared` part.
	shared : {} -> Lens({ shared : a, ..r }, a)
	shared = |{}| { get: |m| m.shared, over: |m, f| { ..m, shared: f(m.shared) } }

	## A lens to the `local` part of a `Shared` part: `io.focus(Lens.local({}))`
	## writes a component's own state without `{ ..p, local: { ..p.local, .. } }`.
	local : {} -> Lens(Lens.Shared(a, b), a)
	local = |{}| { get: |p| p.local, over: |p, f| { ..p, local: f(p.local) } }

	## A lens that pairs the part behind `local` with the shared state behind
	## `shared`. The two must not overlap. A write through it writes both.
	with_shared : Lens(s, a), Lens(s, b) -> Lens(s, Lens.Shared(a, b))
	with_shared = |loc, sh| {
		get: |s| { local: (loc.get)(s), shared: (sh.get)(s) },
		over: |s, f| {
			p = f({ local: (loc.get)(s), shared: (sh.get)(s) })
			(sh.over)((loc.over)(s, |_| p.local), |_| p.shared)
		},
	}

	## A lens to a part of a part.
	compose : Lens(s, a), Lens(a, b) -> Lens(s, b)
	compose = |outer, inner| {
		get: |s| (inner.get)((outer.get)(s)),
		over: |s, f| (outer.over)(s, |a| (inner.over)(a, f)),
	}
}

expect {
	pair = Lens.new(|(a, _)| a, |(a, b), f| (f(a), b))
	inner = Lens.new(|r| r.n, |r, f| { ..r, n: f(r.n) })
	l = pair.compose(inner)
	l.read(({ n: 1 }, "x")) == 1 and l.modify(({ n: 1 }, "x"), |n| n + 1) == ({ n: 2 }, "x")
}

expect {
	m = { shared: { user: "" }, a: 1, b: 2 }
	a = Lens.new(|r| r.a, |r, f| { ..r, a: f(r.a) })
	l = Lens.with_shared(a, Lens.shared({}))
	m2 = l.modify(m, |p| { local: p.local + 10, shared: { user: "ann" } })
	l.read(m) == { local: 1, shared: { user: "" } } and m2 == { shared: { user: "ann" }, a: 11, b: 2 }
}

expect {
	p = { local: { n: 1 }, shared: { user: "ann" } }
	l = Lens.local({})
	l.read(p) == { n: 1 } and l.modify(p, |a| { n: a.n + 1 }) == { local: { n: 2 }, shared: { user: "ann" } }
}
