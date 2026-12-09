## A lens with a modify function. It has no `set`: `get` then `set` copies the
## model, `over` writes in place (docs/BOINK_SIGNALS.md, 5.1).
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
## - stored or computed lists: an item write of an `each` (a handler, a task start, a
##   reply, a task write) writes the item at its index and keeps the list's length and
##   order, so a list lens whose `get` computes the list (a filter, a sort) may be used
##   with any `each`, and only the item it wrote changes in the stored list. The
##   exceptions are edit reports, which are indexes of the list an `each` shows: use
##   `each_computed` for a computed list. An effectful (`Ctx`) item handler shares its
##   item with the list while it runs, so its write copies the parts of the item it
##   changes (a list inside it, for an append); a plain handler, a reply and a task
##   write are in place (`Lift.each`). So a write to a list inside the item from an
##   L3 `Ctx` item handler copies that list once per write. To avoid the copy, do the
##   effects in the `Ctx` handler and the inner-list write in a plain handler, a reply
##   (`ctx.after!(0, ...)`) or a template, whose `{#each}` writes the item in place.
## - filtered lenses (a list lens whose `get` keeps some items): get-over holds
##   for writes that keep the filter true of the kept items; an item that stops
##   matching leaves the view, as intended. Through an `each`, a write keeps
##   the length and the order of the visible list (an item edit), drops one item
##   (`on_click_remove`), or is the whole new list (`on_list`), so a
##   setter that puts the visible items back by key and drops the visible keys
##   that are gone is enough (tests/dvui/apps/lists.roc).
Lens(s, a) := { get : s -> a, over : s, (a -> a) -> s }.{
	new : (s -> a), (s, (a -> a) -> s) -> Lens(s, a)
	new = |get, over| { get, over }

	## Read the part.
	read : Lens(s, a), s -> a
	read = |lens, s| (lens.get)(s)

	## Change the part in place.
	modify : Lens(s, a), s, (a -> a) -> s
	modify = |lens, s, f| (lens.over)(s, f)

	## The visible items of a list: the items for which `keep(s, item)` is
	## true. A write merges the new visible list back by key:
	## hidden items keep their places, a visible item whose key is gone leaves
	## its place, the kept places take the kept items in their new order, and a
	## new item goes right after the item before it in the new visible list.
	## So edits, removals, additions and reorders through an `each` keep the
	## hidden items where they were. Keys must be unique (as for `each`).
	## Show it with `Dvui.each` or `Html.each_computed`: a plain `Html.each`
	## (`Lift.each`) keeps hidden items where they are too, but its edit reports
	## (handlers labelled `=`) are indexes of the list it shows.
	## O(n) per write, as any filtered setter.
	filtered : Lens(s, List(a)), (s, a -> Bool), (a -> Str) -> Lens(s, List(a))
	filtered = |lens, keep, key| {
		get: |s| lens.read(s).keep_if(|x| keep(s, x)),
		over: |s, f| {
			flags = lens.read(s).map(|x| keep(s, x))
			after = f(lens.read(s).keep_if(|x| keep(s, x)))
			lens.modify(s, |xs| keyed_merge(xs, flags, after, key))
		},
	}

	## A lens to one case of a tag union (a prism), for `focus_try`:
	## `Lens.case(|p| match p { Settings(m) => Is(m), other => Isnt(other) }, |m| Settings(m))`.
	## `split` takes the value apart without a copy; `wrap` builds the case
	## again. A write to another case changes nothing.
	case : (s -> [Is(a), Isnt(s)]), (a -> s) -> Lens(s, Try(a, [Other]))
	case = |split, wrap| {
		get: |s|
			match split(s) {
				Is(a) => Ok(a)
				Isnt(_) => Err(Other)
			},
		over: |s, f|
			match split(s) {
				Is(a) =>
					match f(Ok(a)) {
						Ok(a2) => wrap(a2)
						Err(_) => crash "Lens.case: a write cannot leave the case"
					}
				Isnt(other) => other
			},
	}

	## Replace the part (a `set`). It drops the old part, so it is in place
	## only when nothing else holds the old part.
	put : Lens(s, a), s, a -> s
	put = |lens, s, a| (lens.over)(s, |_| a)

	## The first item of a list for which `p` is true : a stable alternative to an index lens for `Io.focus` (rule R18). A write
	## to a missing item changes nothing.
	find : (a -> Bool) -> Lens(List(a), Try(a, [Missing]))
	find = |p| {
		get: |xs| xs.find_first(p).map_err(|_| Missing),
		over: |xs, f|
			match xs.find_first_index(p) {
				Ok(i) =>
					xs.update(
						i,
						|x|
							match f(Ok(x)) {
								Ok(y) => y
								Err(_) => crash "Lens.find: a write cannot remove the item"
							},
					)
						?? xs
				Err(_) => xs
			},
	}

	## The lens laws on one sample, for an `expect`: a write is seen by a read
	## (get-over), the identity write changes nothing (over-identity), and two
	## writes are one composed write (over-over). `each` and `focus` need them.
	## `expect Lens.lawful(visible, sample_model, |xs| xs.drop_first(1))`.
	lawful : Lens(s, a), s, (a -> a) -> Bool where [s.is_eq : s, s -> Bool, a.is_eq : a, a -> Bool]
	lawful = |lens, s, f|
		lens.read(lens.modify(s, f)) == f(lens.read(s))
			and lens.modify(s, |a| a) == s
			and lens.modify(lens.modify(s, f), f) == lens.modify(s, |a| f(f(a)))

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

	## Change the `local` part of a `Shared` part: `Lens.map_local(p, |l| { ..l, note: v })`
	## instead of `{ ..p, local: { ..p.local, note: v } }`.
	map_local : Lens.Shared(a, b), (a -> a) -> Lens.Shared(a, b)
	map_local = |p, f|
		match p {
			{ local: l, shared: sh } => { local: f(l), shared: sh }
		}

	## Change the `shared` part of a `Shared` part.
	map_shared : Lens.Shared(a, b), (b -> b) -> Lens.Shared(a, b)
	map_shared = |p, f|
		match p {
			{ local: l, shared: sh } => { local: l, shared: f(sh) }
		}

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

expect {
	xs = Lens.new(|r| r.xs, |r, f| { ..r, xs: f(r.xs) })
	m = { xs: [{ id: "a", n: 1 }, { id: "b", n: 2 }] }
	b = xs.compose(Lens.find(|x| x.id == "b"))
	b.read(m) == Ok({ id: "b", n: 2 }) and Lens.lawful(xs, m, |l| l.drop_at(0)) and b.modify(m, |t| t.map_ok(|x| { ..x, n: 9 })).xs == [{ id: "a", n: 1 }, { id: "b", n: 9 }]
}

# The keyed merge of `filtered`.
keyed_merge : List(a), List(Bool), List(a), (a -> Str) -> List(a)
keyed_merge = |items, flags, after, key| {
	shown = |i| flags.get(i) ?? Bool.False
	old_keys = Set.from_list(items.fold_with_index([], |ks, x, i| if (shown(i)) ks.append(key(x)) else ks))
	new_keys = Set.from_list(after.map(key))
	split = after.fold(
		{ lead: [], runs: [] },
		|acc, x|
			if old_keys.contains(key(x)) {
				{ ..acc, runs: acc.runs.append([x]) }
			} else {
				match acc.runs.last() {
					Ok(run) => { ..acc, runs: acc.runs.drop_last(1).append(run.append(x)) }
					Err(_) => { ..acc, lead: acc.lead.append(x) }
				}
			},
	)
	st = items.fold_with_index(
		{ out: [], runs: split.runs, lead: split.lead },
		|acc, x, i|
			if !shown(i) {
				{ ..acc, out: acc.out.append(x) }
			} else if !new_keys.contains(key(x)) {
				acc
			} else {
				match acc.runs {
					[run, .. as more] => { out: acc.out.concat(acc.lead).concat(run), runs: more, lead: [] }
					_ => acc
				}
			},
	)
	st.out.concat(st.lead)
}

expect {
	m = { xs: [{ id: "a", on: Bool.False }, { id: "b", on: Bool.True }, { id: "c", on: Bool.True }, { id: "d", on: Bool.False }] }
	xs = Lens.new(|r| r.xs, |r, f| { ..r, xs: f(r.xs) })
	vis = Lens.filtered(xs, |_, x| x.on, |x| x.id)
	ids = |r| Str.join_with(r.xs.map(|x| x.id), "")
	ids(vis.modify(m, |l| l.drop_at(0))) == "acd" and ids(vis.modify(m, |l| l.append({ id: "z", on: Bool.True }))) == "abczd" and vis.read(m).len() == 2
}

expect {
	Page : [Home(Str), Settings({ dark : Bool })]
	settings : Lens(Page, Try({ dark : Bool }, [Other]))
	settings = Lens.case(
		|p| match p {
			Settings(x) => Is(x)
			other => Isnt(other)
		},
		|x| Settings(x),
	)
	on : Page
	on = Settings({ dark: Bool.False })
	home : Page
	home = Home("x")
	settings.modify(on, |t| t.map_ok(|x| { dark: !x.dark })) == Settings({ dark: Bool.True }) and settings.modify(home, |t| t) == home
}

# Hidden items keep their places through edits, removals and reorders of the visible list.
fm = { xs: [{ id: "a", on: Bool.True }, { id: "b", on: Bool.False }, { id: "c", on: Bool.True }, { id: "d", on: Bool.False }, { id: "e", on: Bool.True }] }

fvis = Lens.filtered(Lens.new(|r| r.xs, |r, f| { ..r, xs: f(r.xs) }), |_, x| x.on, |x| x.id)

fids = |r| Str.join_with(r.xs.map(|x| x.id), "")
expect fids(fvis.modify(fm, |l| l.rev())) == "ebcda"
expect fids(fvis.modify(fm, |l| l.drop_at(1))) == "abde"
expect fids(fvis.modify(fm, |l| l.prepend({ id: "z", on: Bool.True }))) == "zabcde"
expect Lens.lawful(fvis, fm, |l| l.drop_at(0))

expect {
	p = { local: { n: 1 }, shared: { user: "ann" } }
	Lens.map_local(p, |l| { n: l.n + 1 }) == { local: { n: 2 }, shared: { user: "ann" } } and Lens.map_shared(p, |_| { user: "bo" }).shared == { user: "bo" }
}

expect {
	n = Lens.new(|r| r.n, |r, f| { ..r, n: f(r.n) })
	n.put({ n: 1, m: 2 }, 5) == { n: 5, m: 2 } and Lens.lawful(n, { n: 1, m: 2 }, |x| x + 1)
}
