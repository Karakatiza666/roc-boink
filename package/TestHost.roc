import Out
import Attr
import Ctx
import Html
import Lens
import Await

# Test backend: a pure model of the block host (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 6.5, 6.6).
# Mount builds a live tree with one cell for each hole. A handler writes the
# model, then only the scopes it can reach are refreshed.

# One step of a scope path: an `each` item by key, or a `focus_keyed` scope.
Step : [Item(Str), Key(Str)]

# Counters: holes called, DOM writes made.
Stats : { evals : U64, writes : U64 }

# The kind of a write (4.6). `Quiet` changes no list an `each` shows. `Shape`
# changes no item that stays in a list. Both: other than the items around the handler.
Write : [Full, Quiet, Shape]

# The origin of a handler's write: `up` is the scope of the list around its item.
Origin : { up : Bool, write : Write }

# Attributes as mounted. Dynamic ones keep their last value.
LAttr(s) := [
	LStatic(Str, Str),
	LDyn(Str, Out.Text(s), Str),
	LProp(Str, Out.Text(s), Str),
	LBool(Str, Out.Text(s), Bool),
	LStyle(Str, Out.Text(s), Str),
	LOn(Str, Origin, Out.Fn(s)),
	LOnWith(Str, Ctx.Act(s)),
	LNoop(Str),
]

# The selection of an `each_sel`: selected key hole and its last value. Declared before `Live` (10).
LSel(s) := [NoSel, HasSel(Out.Text(s), Str)]

# What the host keeps for each mounted node.
Live(s) := [
	LText(Str),
	LHole(Out.Text(s), Str),
	LEl(Str, List(LAttr(s)), List(Live(s))),

	## Keys hole, item template, live items by key, selection.
	LEach(Out.Keys(s), Html(s), List((Str, Live(s))), LSel(s)),

	## Flag hole, template, live child (empty when hidden).
	LShow(Out.Text(s), Html(s), List(Live(s))),

	## Key hole, branches, template cache, current key, live branch.
	LSwitch(Out.Text(s), (Str -> Html(s)), List((Str, Html(s))), Str, Live(s)),
	LKeyed(Str, Live(s)),
	LSub(Str, Str, Attr(s)),
]

# A mounted element, as a selector sees it.
Elem : { tag : Str, id : Str, classes : List(Str) }

## A mounted view with its model and the cost of the last step.
TestHost(s) :: { view : Html(s), model : s, live : Live(s), stats : Stats }.{

	## Mount `view` on `model`.
	start : Html(s), s -> TestHost(s)
	start = |view, model| {
		(live, stats) = mount(view, model, [], [], { evals: 0, writes: 0 })
		{ view, model, live, stats }
	}

	model : TestHost(s) -> s
	model = |h| h.model

	## The live DOM, printed.
	html : TestHost(s) -> Str
	html = |h| print(h.live)

	## The render law: the live DOM equals a static render of the model.
	lawful : TestHost(s) -> Bool
	lawful = |h| print(h.live) == Html.render(h.view, h.model)

	## Holes called in the last step.
	evals : TestHost(s) -> U64
	evals = |h| h.stats.evals

	## DOM writes in the last step.
	writes : TestHost(s) -> U64
	writes = |h| h.stats.writes

	## Fire pure handler number `n` (document order) with event data `ev`.
	fire : TestHost(s), U64, Str -> TestHost(s)
	fire = |h, n, ev| {
		pure = entries(h.live).keep_if(|e| is_pure(e.act))
		match pure.get(n) {
			Ok(e) => apply(h, [e], ev)
			Err(_) => crash "no handler with this number"
		}
	}

	## Fire `event` on match `nth` of `selector`, with event data `ev`.
	## A selector is compounds like `tag.class#id`, split by spaces for descendants.
	## A subscription is an element with its kind as the tag ("every", "window", "key", "port", "url").
	## Its event is the kind, or the window event.
	fire_on : TestHost(s), Str, U64, Str, Str -> TestHost(s)
	fire_on = |h, selector, nth, event, ev| apply(h, pick(h, selector, nth, event), ev)

	## Like `fire_on`, also runs the handlers that take a Ctx.
	fire_on_with! : TestHost(s), Str, U64, Str, Str, Ctx(s) => TestHost(s)
	fire_on_with! = |h, selector, nth, event, ev, ctx| {
		es = pick(h, selector, nth, event)
		var $m = h.model
		for e in es {
			$m = match e.act {
				Pure(k) => Out.new(k, $m, e.env, ev)
				WithCtx(k) => k($m, e.env, 0, ev, ctx)
				Noop => $m
			}
		}
		next = $m
		refresh_all(h, next, es)
	}

	## Apply a write to the whole model and refresh from the root, as the host
	## applies the write of a task (or a reply) of the root block.
	write : TestHost(s), (s -> s) -> TestHost(s)
	write = |h, f| {
		next = f(h.model)
		(live, stats) = refresh(h.live, next, [], [], [], Full, { evals: 0, writes: 0 })
		{ view: h.view, model: next, live, stats }
	}

	## Run a direct-style task of the root block (docs 5.3) with `aw`, for
	## example `Await.scripted`, then apply its write. `roc test` cannot run it:
	## an `expect` cannot call an effectful function.
	run_task! : TestHost(s), (Await => (s -> s)), Await => TestHost(s)
	run_task! = |h, task!, aw| TestHost.write(h, task!(aw))

	## Run a task of a nested block (a `focus` part or an `each` item) with
	## `aw`, then apply its write through `lens`, the lens from the root to the
	## part. A handler cannot give the task it starts to `TestHost`: `Ctx`
	## functions give `{}`, and Roc has no mutable cell (docs 5.3). So the test
	## names the task and the lens. All scopes refresh, as after `write`.
	run_task_in! : TestHost(s), Lens(s, a), (Await => (a -> a)), Await => TestHost(s)
	run_task_in! = |h, lens, task!, aw| {
		f = task!(aw)
		TestHost.write(h, |m| lens.modify(m, f))
	}

	## Number of elements that match `selector`.
	count : TestHost(s), Str -> U64
	count = |h, selector| {
		sel = parse_selector(selector)
		elems(h.live, []).keep_if(|chain| matches(sel, chain)).len()
	}
}

# ---- mount ----

mount_attr : Attr(s), s, List(U64), Stats -> (LAttr(s), Stats)
mount_attr = |a, model, env, st| {
	hole = { evals: st.evals + 1, writes: st.writes + 1 }
	match a {
		Static(n, v) => (LStatic(n, v), st)
		Hole(k, n, f) =>
			if k == 13 {
				(LBool(n, f, Out.flag(f, model, env)), hole)
			} else if k == 12 {
				(LProp(n, f, Out.str(f, model, env)), hole)
			} else if k == 14 {
				(LStyle(n, f, Out.str(f, model, env)), hole)
			} else {
				(LDyn(n, f, Out.str(f, model, env)), hole)
			}
		On(e, m, Pure(k)) => (LOn(e, { up: m.bitwise_and(1) != 0, write: write_of(m) }, k), st)
		On(e, _, With(k)) => (LOnWith(e, k), st)
		RemoveIf(e, _) | OnList(e, _) | Select(e) => (LNoop(e), st)
	}
}

# The write kind of handler mode `m` (`Attr.On`).
write_of : U8 -> Write
write_of = |m| if m.bitwise_and(2) != 0 Quiet else if m.bitwise_and(4) != 0 Shape else Full

mount_list : List(Html(s)), s, List(U64), List(Step), Stats -> (List(Live(s)), Stats)
mount_list = |nodes, model, env, path, st|
	nodes.fold(
		([], st),
		|(acc, s1), c| {
			(lc, s2) = mount(c, model, env, path, s1)
			(acc.append(lc), s2)
		},
	)

mount : Html(s), s, List(U64), List(Step), Stats -> (Live(s), Stats)
mount = |node, model, env, path, st|
	match node {
		Text(t) => (LText(t), { ..st, writes: st.writes + 1 })
		TextOf(f) => (LHole(f, Out.str(f, model, env)), { evals: st.evals + 1, writes: st.writes + 1 })
		El(tag, attrs, cs) => {
			(las, st1) = attrs.fold(
				([], { ..st, writes: st.writes + 1 }),
				|(acc, s1), a| {
					(la, s2) = mount_attr(a, model, env, s1)
					(acc.append(la), s2)
				},
			)
			(lcs, st2) = mount_list(cs, model, env, path, st1)
			(LEl(tag, las, lcs), st2)
		}
		Each(keys, item) => mount_each(keys, item, NoSel, model, env, path, st)
		EachSel(keys, sel, item) => mount_each(keys, item, HasSel(sel, Out.str(sel, model, env)), model, env, path, { ..st, evals: st.evals + 1 })
		Show(f, c) => {
			st1 = { ..st, evals: st.evals + 1 }
			if Out.flag(f, model, env) {
				(lc, st2) = mount(c, model, env, path, st1)
				(LShow(f, c, [lc]), st2)
			} else {
				(LShow(f, c, []), st1)
			}
		}
		Switch(k, branch) => {
			key = Out.str(k, model, env)
			tmpl = branch(key)
			(lc, st1) = mount(tmpl, model, env, path, { ..st, evals: st.evals + 1 })
			(LSwitch(k, branch, [(key, tmpl)], key, lc), st1)
		}
		Keyed(key, c) => {
			(lc, st1) = mount(c, model, env, path.append(Key(key)), st)
			(LKeyed(key, lc), st1)
		}
		Sub(kind, arg, k) => (LSub(kind, arg, k), st)
	}

mount_each : Out.Keys(s), Html(s), LSel(s), s, List(U64), List(Step), Stats -> (Live(s), Stats)
mount_each = |keys, item, lsel, model, env, path, st| {
	ks = Out.keys(keys, model, env)
	(items, st1) = ks.fold(
		([], { ..st, evals: st.evals + 1 }),
		|(acc, s1), k| {
			(li, s2) = mount(item, model, env.append(acc.len()), path.append(Item(k)), s1)
			(acc.append((k, li)), s2)
		},
	)
	(LEach(keys, item, items, lsel), st1)
}

# ---- refresh (update rule, 6.6) ----

# Call a hole again. Write the DOM only when the value changed.
again : Stats, Bool -> Stats
again = |st, same| { evals: st.evals + 1, writes: if same st.writes else st.writes + 1 }

refresh_attr : LAttr(s), s, List(U64), Stats -> (LAttr(s), Stats)
refresh_attr = |a, model, env, st|
	match a {
		LDyn(n, f, old) => {
			v = Out.str(f, model, env)
			(LDyn(n, f, v), again(st, v == old))
		}
		LProp(n, f, old) => {
			v = Out.str(f, model, env)
			(LProp(n, f, v), again(st, v == old))
		}
		LBool(n, f, old) => {
			v = Out.flag(f, model, env)
			(LBool(n, f, v), again(st, v == old))
		}
		LStyle(n, f, old) => {
			v = Out.str(f, model, env)
			(LStyle(n, f, v), again(st, v == old))
		}
		LStatic(_, _) | LOn(_, _, _) | LOnWith(_, _) | LNoop(_) => (a, st)
	}

# The next step of the origin below `path`, when the origin is inside `path`.
next_step : List(Step), List(Step) -> Try(Step, [Outside])
next_step = |path, origin| {
	depth = path.len()
	if origin.len() > depth and origin.take_first(depth) == path {
		origin.get(depth).map_err(|_| Outside)
	} else {
		Err(Outside)
	}
}

# `origin` is the scope path of the handler that wrote, `w` the kind of the write.
refresh : Live(s), s, List(U64), List(Step), List(Step), Write, Stats -> (Live(s), Stats)
refresh = |live, model, env, path, origin, w, st|
	match live {
		LText(_) | LSub(_, _, _) => (live, st)
		LHole(f, old) => {
			v = Out.str(f, model, env)
			(LHole(f, v), again(st, v == old))
		}
		LEl(tag, las, lcs) => {
			(las2, st1) = las.fold(
				([], st),
				|(acc, s1), a| {
					(la, s2) = refresh_attr(a, model, env, s1)
					(acc.append(la), s2)
				},
			)
			(lcs2, st2) = lcs.fold(
				([], st1),
				|(acc, s1), c| {
					(lc, s2) = refresh(c, model, env, path, origin, w, s1)
					(acc.append(lc), s2)
				},
			)
			(LEl(tag, las2, lcs2), st2)
		}
		LEach(keys, item, olds, lsel) => {
			# Only the item that holds the write can have changed. Other items read only their own item.
			hot = match next_step(path, origin) {
				Ok(Item(k)) => Ok(k)
				_ => Err(All)
			}
			# The old and the new selected key, when the selection changed. These items refresh fully.
			(lsel2, fan, st0) = match lsel {
				HasSel(f, old) => {
					v = Out.str(f, model, env)
					(HasSel(f, v), if v == old [] else [old, v], { ..st, evals: st.evals + 1 })
				}
				NoSel => (NoSel, [], st)
			}
			if w == Quiet {
				# No keys call and no reconcile: the list did not change.
				(items, st1) = olds.fold(
					([], st0),
					|(acc, s1), (k, li)| {
						ienv = env.append(acc.len())
						ipath = path.append(Item(k))
						if fan.contains(k) {
							(li2, s2) = refresh(li, model, ienv, ipath, [], w, s1)
							(acc.append((k, li2)), s2)
						} else if hot == Ok(k) {
							(li2, s2) = refresh(li, model, ienv, ipath, origin, w, s1)
							(acc.append((k, li2)), s2)
						} else {
							(acc.append((k, li)), s1)
						}
					},
				)
				(LEach(keys, item, items, lsel2), st1)
			} else {
				refresh_each({ keys, item, lsel: lsel2, fan, hot, w }, olds, model, env, path, origin, st0)
			}
		}
		LShow(f, tmpl, cur) => {
			on = Out.flag(f, model, env)
			st1 = { ..st, evals: st.evals + 1 }
			match cur {
				[lc] if on => {
					(lc2, st2) = refresh(lc, model, env, path, origin, w, st1)
					(LShow(f, tmpl, [lc2]), st2)
				}
				[] if on => {
					(lc, st2) = mount(tmpl, model, env, path, st1)
					(LShow(f, tmpl, [lc]), st2)
				}
				[] => (LShow(f, tmpl, []), st1)
				_ => (LShow(f, tmpl, []), { ..st1, writes: st1.writes + 1 })
			}
		}
		LSwitch(k, branch, cache, old_key, lc) => {
			key = Out.str(k, model, env)
			st1 = { ..st, evals: st.evals + 1 }
			if key == old_key {
				(lc2, st2) = refresh(lc, model, env, path, origin, w, st1)
				(LSwitch(k, branch, cache, key, lc2), st2)
			} else {
				(tmpl, cache2) = match cache.find_first(|(ck, _)| ck == key) {
					Ok((_, t)) => (t, cache)
					Err(_) => {
						t = branch(key)
						(t, cache.append((key, t)))
					}
				}
				(lc2, st2) = mount(tmpl, model, env, path, { ..st1, writes: st1.writes + 1 })
				(LSwitch(k, branch, cache2, key, lc2), st2)
			}
		}
		LKeyed(key, lc) =>
			match next_step(path, origin) {
				# A sibling keyed scope wrote. The user states the lenses are disjoint.
				Ok(Key(other)) if other != key => (live, st)
				_ => {
					(lc2, st1) = refresh(lc, model, env, path.append(Key(key)), origin, w, st)
					(LKeyed(key, lc2), st1)
				}
			}
	}

# An `each` in a refresh: hot item key (or all), selection, the selected keys that changed, and the write kind.
EachRefresh(s) : { keys : Out.Keys(s), item : Html(s), lsel : LSel(s), fan : List(Str), hot : Try(Str, [All]), w : Write }

# Keyed reconcile of an `each`, then refresh of the items the rule selects.
refresh_each : EachRefresh(s), List((Str, Live(s))), s, List(U64), List(Step), List(Step), Stats -> (Live(s), Stats)
refresh_each = |e, olds, model, env, path, origin, st| {
	ks = Out.keys(e.keys, model, env)
	old_at = olds.fold({ d: Dict.empty(), i: 0 }, |acc, (k, _)| { d: acc.d.insert(k, acc.i), i: acc.i + 1 }).d
	new_set = ks.fold(Dict.empty(), |d, k| d.insert(k, {}))
	removed = olds.keep_if(|(k, _)| new_set.get(k).is_err()).len()
	(items, kept, st1) = ks.fold(
		([], [], { ..st, evals: st.evals + 1 }),
		|(acc, ks1, s1), k| {
			ienv = env.append(acc.len())
			ipath = path.append(Item(k))
			match old_at.get(k) {
				Ok(oi) => {
					li = match olds.get(oi) {
						Ok((_, x)) => x
						Err(_) => crash "bad old index"
					}
					if e.fan.contains(k) {
						(li2, s2) = refresh(li, model, ienv, ipath, [], e.w, s1)
						(acc.append((k, li2)), ks1.append(oi), s2)
					} else if e.hot == Ok(k) or (e.hot == Err(All) and e.w != Shape) {
						# A shape write did not change the kept items.
						(li2, s2) = refresh(li, model, ienv, ipath, origin, e.w, s1)
						(acc.append((k, li2)), ks1.append(oi), s2)
					} else {
						(acc.append((k, li)), ks1.append(oi), s1)
					}
				}
				Err(_) => {
					(li, s2) = mount(e.item, model, ienv, ipath, s1)
					(acc.append((k, li)), ks1, s2)
				}
			}
		},
	)
	# Kept items not in the longest increasing run of old indexes move.
	moves = kept.len() - lis_len(kept)
	(LEach(e.keys, e.item, items, e.lsel), { ..st1, writes: st1.writes + removed + moves })
}

# Length of the longest strictly increasing run (patience sort, O(n log n)).
lis_len : List(U64) -> U64
lis_len = |xs|
	xs.fold(
		[],
		|tails, x| {
			# First tail that is not smaller than x.
			pos = lower_bound(tails, x, 0, tails.len())
			if pos == tails.len() tails.append(x) else tails.set(pos, x) ?? tails
		},
	).len()

lower_bound : List(U64), U64, U64, U64 -> U64
lower_bound = |tails, x, lo, hi|
	if lo >= hi {
		lo
	} else {
		mid = lo + (hi - lo) // 2
		if (tails.get(mid) ?? 0) < x lower_bound(tails, x, mid + 1, hi) else lower_bound(tails, x, lo, mid)
	}

# ---- the live DOM, printed ----

resolved : List(LAttr(s)) -> List([Pair(Str, Str), Bare(Str), Style(Str, Str)])
resolved = |las|
	las.keep_oks(
		|a|
			match a {
				LStatic(n, v) | LDyn(n, _, v) | LProp(n, _, v) => Ok(Pair(n, v))
				LBool(n, _, b) => if b Ok(Bare(n)) else Err(Off)
				LStyle(n, _, v) => Ok(Style(n, v))
				LOn(_, _, _) | LOnWith(_, _) | LNoop(_) => Err(Off)
			},
	)

print : Live(s) -> Str
print = |live|
	match live {
		LText(t) | LHole(_, t) => Html.escape_text(t)
		LEl(tag, las, lcs) => {
			inner = lcs.fold("", |acc, c| Str.concat(acc, print(c)))
			"${Html.open_tag(tag, resolved(las))}${inner}${Html.close_tag(tag)}"
		}
		LEach(_, _, items, _) => items.fold("", |acc, (_, li)| Str.concat(acc, print(li)))
		LShow(_, _, cur) => cur.fold("", |acc, c| Str.concat(acc, print(c)))
		LSwitch(_, _, _, _, lc) | LKeyed(_, lc) => print(lc)
		LSub(_, _, _) => ""
	}

# ---- handlers and selectors ----

Act(s) : [Pure(Out.Fn(s)), WithCtx(Ctx.Act(s)), Noop]

# A mounted handler: its element (number and ancestor chain), event, env, origin scope path, and the kind of its write.
Entry(s) : { elem : U64, chain : List(Elem), event : Str, env : List(U64), path : List(Step), write : Write, act : Act(s) }

is_pure : Act(s) -> Bool
is_pure = |act|
	match act {
		Pure(_) => Bool.True
		_ => Bool.False
	}

elem_of : Str, List(LAttr(s)) -> Elem
elem_of = |tag, las|
	resolved(las).fold(
		{ tag, id: "", classes: [] },
		|e, r|
			match r {
				Pair("id", v) => { ..e, id: v }
				Pair("class", v) => { ..e, classes: e.classes.concat(v.split_on(" ").keep_if(|c| !c.is_empty())) }
				_ => e
			},
	)

entries : Live(s) -> List(Entry(s))
entries = |live| walk(live, [], [], [], { n: 0, out: [] }).out

Walk(s) : { n : U64, out : List(Entry(s)) }

walk : Live(s), List(U64), List(Step), List(Elem), Walk(s) -> Walk(s)
walk = |live, env, path, chain, acc|
	match live {
		LText(_) | LHole(_, _) => acc
		LEl(tag, las, lcs) => {
			me = chain.append(elem_of(tag, las))
			own = las.keep_oks(
				|a|
					match a {
						# An `up` write is the list around the item: the origin is the scope of the list.
						LOn(e, o, k) => Ok({ elem: acc.n, chain: me, event: e, env, path: if o.up list_path(path) else path, write: o.write, act: Pure(k) })
						LOnWith(e, k) => Ok({ elem: acc.n, chain: me, event: e, env, path, write: Full, act: WithCtx(k) })
						LNoop(e) => Ok({ elem: acc.n, chain: me, event: e, env, path, write: Full, act: Noop })
						_ => Err(NotHandler)
					},
			)
			lcs.fold({ n: acc.n + 1, out: acc.out.concat(own) }, |a2, c| walk(c, env, path, me, a2))
		}
		LEach(_, _, items, _) =>
			items.fold({ w: acc, i: 0 }, |st, (k, li)| { w: walk(li, env.append(st.i), path.append(Item(k)), chain, st.w), i: st.i + 1 }).w
		LShow(_, _, cur) => cur.fold(acc, |a2, c| walk(c, env, path, chain, a2))
		LSwitch(_, _, _, _, lc) => walk(lc, env, path, chain, acc)
		LKeyed(key, lc) => walk(lc, env, path.append(Key(key)), chain, acc)
		LSub(kind, arg, a) => {
			event = if kind == "window" arg else kind
			me = chain.append({ tag: kind, id: "", classes: [] })
			act = match a {
				On(_, _, Pure(k)) => Pure(k)
				On(_, _, With(k)) => WithCtx(k)
				_ => Noop
			}
			{ n: acc.n + 1, out: acc.out.append({ elem: acc.n, chain: me, event, env, path, write: Full, act }) }
		}
	}

# Ancestor chains of all elements, in document order.
elems : Live(s), List(Elem) -> List(List(Elem))
elems = |live, chain|
	match live {
		LText(_) | LHole(_, _) => []
		LEl(tag, las, lcs) => {
			me = chain.append(elem_of(tag, las))
			lcs.fold([me], |acc, c| acc.concat(elems(c, me)))
		}
		LEach(_, _, items, _) => items.fold([], |acc, (_, li)| acc.concat(elems(li, chain)))
		LShow(_, _, cur) => cur.fold([], |acc, c| acc.concat(elems(c, chain)))
		LSwitch(_, _, _, _, lc) | LKeyed(_, lc) => elems(lc, chain)
		LSub(kind, _, _) => [chain.append({ tag: kind, id: "", classes: [] })]
	}

Compound : { tag : Str, id : Str, classes : List(Str) }

parse_compound : Str -> Compound
parse_compound = |text|
	match text.split_on(".") {
		[head, .. as classes] =>
			match head.split_on("#") {
				[tag, id] => { tag, id, classes }
				_ => { tag: head, id: "", classes }
			}
		[] => { tag: "", id: "", classes: [] }
	}

parse_selector : Str -> List(Compound)
parse_selector = |text| text.split_on(" ").keep_if(|p| !p.is_empty()).map(parse_compound)

matches_one : Compound, Elem -> Bool
matches_one = |c, e| {
	tag_ok = c.tag == "" or c.tag == e.tag
	id_ok = c.id == "" or c.id == e.id
	tag_ok and id_ok and c.classes.all(|k| e.classes.contains(k))
}

# The last compound matches the element. The others match ancestors, nearest first.
matches : List(Compound), List(Elem) -> Bool
matches = |sel, chain|
	match (sel.last(), chain.last()) {
		(Ok(c), Ok(e)) if matches_one(c, e) => {
			found = sel.drop_last(1).fold_rev(
				Ok(chain.drop_last(1)),
				|comp, left|
					match left {
						Ok(anc) =>
							match anc.find_last_index(|a| matches_one(comp, a)) {
								Ok(i) => Ok(anc.take_first(i))
								Err(_) => Err(NoMatch)
							}
						Err(e2) => Err(e2)
					},
			)
			match found {
				Ok(_) => Bool.True
				Err(_) => Bool.False
			}
		}
		_ => Bool.False
	}

# The scope path without its last item step (and the steps inside that item).
list_path : List(Step) -> List(Step)
list_path = |path|
	match path.find_last_index(
		|st| match st {
			Item(_) => Bool.True
			Key(_) => Bool.False
		},
	) {
		Ok(i) => path.take_first(i)
		Err(_) => path
	}

# The handlers of `event` on match `nth` of `selector`.
pick : TestHost(s), Str, U64, Str -> List(Entry(s))
pick = |h, selector, nth, event| {
	sel = parse_selector(selector)
	found = entries(h.live).keep_if(|e| e.event == event and matches(sel, e.chain))
	ids = found.fold([], |acc, e| if acc.contains(e.elem) acc else acc.append(e.elem))
	match ids.get(nth) {
		Ok(id) => found.keep_if(|e| e.elem == id)
		Err(_) => crash "no element matches the selector: ${selector} ${event}"
	}
}

# Run the pure handlers of one element, then refresh from its scope.
apply : TestHost(s), List(Entry(s)), Str -> TestHost(s)
apply = |h, es, ev| {
	next = es.fold(
		h.model,
		|m, e|
			match e.act {
				Pure(k) => Out.new(k, m, e.env, ev)
				_ => m
			},
	)
	refresh_all(h, next, es)
}

refresh_all : TestHost(s), s, List(Entry(s)) -> TestHost(s)
refresh_all = |h, model, es| {
	# The shortest path: an `on_list` handler writes the scope of its list.
	origin = match es.first() {
		Ok(e) => es.fold(e.path, |p, e2| if e2.path.len() < p.len() e2.path else p)
		Err(_) => []
	}
	# Quiet (shape) only when all handlers are quiet (shape) and write at the same scope.
	same = |w| es.all(|e| e.write == w and e.path == origin)
	w = if same(Quiet) Quiet else if same(Shape) Shape else Full
	(live, stats) = refresh(h.live, model, [], [], origin, w, { evals: 0, writes: 0 })
	{ view: h.view, model, live, stats }
}

# ---- tests ----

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
	part : Html(I64)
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
	row : Html(Html.Sel(Str))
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
	row : Html(Html.Sel(Str))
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
	view : Html(I64)
	view = Html.el("div", [Html.on_click(|n| n * 2)], [Html.text_of(|n| n.to_str()), Html.every(1000, |_, n| n + 1), Html.on_window("keydown", |k, n| if k == "Escape" 0 else n)])
	h = TestHost.start(view, 5).fire_on("every", 0, "every", "").fire_on("every", 0, "every", "")
	h2 = h.fire(0, "")
	h3 = h2.fire_on("window", 0, "keydown", "Escape")
	h.model() == 7 and h2.model() == 14 and h3.model() == 0 and h3.lawful() and Html.render(view, 5) == "<div>5</div>"
}

# Selectors: descendant compounds, classes and id.
expect {
	view : Html({})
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
	row : Html(Html.Sel(Str))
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
