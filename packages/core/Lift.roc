import Out
import Attr
import Ctx
import Lazy
import Lens
import View

## Typed lifting (liftC): a view of a part becomes a view of the whole model.
## Each part type gets one instance of `lift` (docs/BOINK_LAYERS_AND_TEMPLATES.md, 5.2).
## The `Html` package calls these. Paid one time, when the view is built.
Lift :: [].{

	## The part an item of an `each_sel` reads: its item, and whether it is
	## selected. Only `each_sel` makes one, so a handler cannot change the
	## selection through it (docs/BOINK_SIGNALS.md, 6.6).
	Sel(a) :: { item : a, sel : Str, key : a -> Str }.{
		item : Lift.Sel(a) -> a
		item = |w| w.item

		## True when the key of the item is the selected key.
		selected : Lift.Sel(a) -> Bool
		selected = |w| (w.key)(w.item) == w.sel

		## Change the item. The selection stays.
		map : Lift.Sel(a), (a -> a) -> Lift.Sel(a)
		map = |w, f| sel_map(w, f)

		## A lens to the item, to use a `View(a)` in the item with `focus`.
		lens : {} -> Lens(Lift.Sel(a), a)
		lens = |{}| Lens.new(|w| w.item, |w, f| sel_map(w, f))
	}

	## A view of the part behind `lens`.
	focus : Lens(s, a), View(a) -> View(s)
	focus = |lens, child| lift(child, lens_zoom(lens))

	## A label scope (docs/BOINK_WRITES.md 3.1): `labels` (paths of the model
	## split by a space, relative to the scope around it) name what `child` reads and
	## writes. A host with read sets skips its holes after a write that misses them,
	## and its handlers without `Attr.writes` write them. A promise, which the check
	## host verifies: `child` reads and writes only under `labels`.
	## `scope("todos", focus(todos, text_of(...)))`. A `Keyed` whose key starts with
	## byte 1, so it costs no code of its own; a host without sets treats it as a plain
	## scope.
	scope : Str, View(s) -> View(s)
	scope = |labels, child| Keyed("\u(1)${labels}", child)

	## `focus` with a parent policy (child proposes, parent decides): after
	## every write from inside the child (a handler, a reply, a task write) the
	## parent runs `policy` on the whole model. It can derive a summary, clamp
	## or revise the change, reset a draft to its committed value (a veto), or
	## route a request field the child set (`open : [None, Open(Str)]`) to a
	## sibling. In place: no copy of the part. The child writes only its part,
	## so it stays reusable; the parent owns the rules.
	focus_policy : Lens(s, a), (s -> s), View(a) -> View(s)
	focus_policy = |lens, policy, child| Lift.focus(Lens.new(|s| lens.read(s), |s, f| policy(lens.modify(s, f))), child)

	## `each` with a parent policy: `policy(key, model)` runs after every write
	## from inside the item with that key (a handler, a reply, a task write,
	## its removal, an `on_list`). The policy may change other items, so the
	## list is gated (`==`) and the host compares every kept item after an item
	## write too, not only the writer. Its handlers write as `on_list` does (the
	## scope of the list), so a host without the gate engine refreshes every
	## item after a handler. Item writes keep the list's length and order
	## (as `each_computed`), so it also takes a filtered lens.
	each_policy : Lens(s, List(a)), (a -> Str), (Str, s -> s), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	each_policy = |lens, key, policy, item| {
		key_at = |s, env, d| key(item_at(lens.read(s), item_at(env, d)))
		z = {
			get: |s, env, d| item_at(lens.read(s), item_at(env, d)),
			over: |s, env, d, f| {
				s1 = item_over(lens)(s, env, d, f)
				policy(key_at(s1, env, d), s1)
			},
			take!: shared_take(|s, env, d| item_at(lens.read(s), item_at(env, d))),
			put: |s, env, d, a| {
				s1 = item_over(lens)(s, env, d, |_| a)
				policy(key_at(s1, env, d), s1)
			},
			step: 1,
			list: Ok(
				|s, env, d, f| {
					k = key_at(s, env, d)
					policy(k, lens.modify(s, |xs| f(item_at(env, d), xs)))
				},
			),
			drop: Ok(
				|s, env, d, p| {
					k = key_at(s, env, d)
					policy(k, lens.modify(s, |xs| drop_if(xs, item_at(env, d), p)))
				},
			),
			select: Err(Pass),
			drop_self: Bool.False,
		}
		Gate(|old, new, _, _, map| diff_wide(lens.read(old) == lens.read(new), lens.read(old), lens.read(new), map), Each(|s, _, _| lens.read(s).map(key), up_all(lift(item, z))))
	}

	## A read-only view of a value derived from the model (a chart, a
	## summary): `child` refreshes only when `project(model)` is not `==` to
	## its old value. A memo has no handlers: a write through a projection
	## would be lost, so a handler or a subscription directly in `child`
	## crashes when the view is built, and any other write through it (in a
	## `switch` branch) crashes when it runs. Signed zero as for `each_eq`.
	memo : (s -> k), View(k) -> View(s) where [k.is_eq : k, k -> Bool]
	memo = |project, child|
		match writer_in(child) {
			Ok(what) => crash "Lift.memo: the view has ${what}; a memo is read-only (a write through its projection would be lost). Use focus with a lens."
			Err(None) => Lift.focus_eq(Lens.new(project, |_, _| crash "Lift.memo: a handler wrote through a memo; a memo is read-only"), child)
		}

	## A keyed list. Each item reads only its own item. Every item write (a handler, a
	## task start, a reply, a task write) writes the item at its index and keeps the
	## list's length and order, so a list that `lens` computes (`Lens.filtered`)
	## round-trips too: hidden items stay in their places. The each has the stored mark:
	## edit reports (a handler labelled `=`) are indexes of the list it shows, so for a
	## list that `lens` computes use `each_computed`, which has no mark.
	##
	## Copies: a plain handler, a reply and a task write change the item in place. A
	## handler with a `Ctx` shares its item with the list while it runs, so its write
	## copies the parts of the item it changes. A field (a number, a flag) costs no
	## allocation; an append to a list inside the item copies that list, one
	## allocation of its size for each write (12 KB at 1,000 `U64`s). To append in
	## place, use a plain handler, or let the handler's reply or task do the write.
	each : Lens(s, List(a)), (a -> Str), View(a) -> View(s)
	each = |lens, key, item| stored(each_of(lens, key, item, Bool.True))

	## `each` over a list that `lens` computes, such as the visible items of a
	## filtered list, with no stored mark: a removal from an item and an edit report
	## are not read as indexes of the list the model stores. Item writes and their
	## cost are as for `each`.
	each_computed : Lens(s, List(a)), (a -> Str), View(a) -> View(s)
	each_computed = |lens, key, item| each_of(lens, key, item, Bool.False)

	## `each` with an equality gate. After a full write (a plain handler, a
	## reply, a task write) an unchanged list costs one `==` and no keys call,
	## and a changed list refreshes only the items that are new or not `==` to
	## their old value (and the item whose handler wrote). So a plain handler
	## is about as cheap as a labelled or shape one, up to the O(n) compare. The
	## host keeps the model from before the write for the compare: a write
	## that changes the list copies it one time (docs/gpu/improve-A-model.md, 1.3).
	##
	## Signed zero: `==` says `0.0 == -0.0`, but `to_str` prints "0" and "-0".
	## An item that changes only from one to the other keeps its old text. Use
	## `each` (ungated) for items where that matters. The gate, then the stored mark,
	## then the each: on a host without the gate engine (the gate is its child) it is a
	## stored `each`, so edit reports apply to it (W6).
	each_eq : Lens(s, List(a)), (a -> Str), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	each_eq = |lens, key, item| gate_list(lens, stored(each_of(lens, key, item, Bool.True)))

	## `each_eq` over a list that `lens` computes (`each_computed`).
	each_eq_computed : Lens(s, List(a)), (a -> Str), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	each_eq_computed = |lens, key, item| gate_list(lens, Lift.each_computed(lens, key, item))

	## `focus` with an equality gate: after a full write the part refreshes only
	## when it is not `==` to its old value. No promise to keep. Signed zero as
	## for `each_eq`.
	focus_eq : Lens(s, a), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
	focus_eq = |lens, child| Gate(|old, new, _, _, _| if (lens.read(old) == lens.read(new)) [] else [Bool.True], Lift.focus(lens, child))

	## A keyed list with a selection, as `createSelector` in Solid. `sel` is the
	## selected key ("" for none). An item reads its own item and whether it is
	## selected (`Lift.Sel`). When the selected key changes, only the old and
	## the new selected item refresh. `Select` in an item writes `sel`.
	each_sel : Lens(s, List(a)), (a -> Str), Lens(s, Str), View(Lift.Sel(a)) -> View(s)
	each_sel = |lens, key, sel, item| stored(EachBy(0, |s, env, d| range_of(lens.read(s), env, d).map(key), |s, _, _| sel.read(s), lift(item, sel_zoom(lens, key, sel))))

	## The part of a component with shared state (`Lens.Shared`): `local` and `shared`.
	Shared(a, b) : Lens.Shared(a, b)

	## A view of the part behind `local` that also reads and writes the shared
	## state behind `shared`. The scope refreshes as an unkeyed `focus`, so a
	## write of the shared state anywhere refreshes it.
	focus_with : Lens(s, a), Lens(s, b), View(Lens.Shared(a, b)) -> View(s)
	focus_with = |local, sh, child| Lift.focus(Lens.with_shared(local, sh), child)

	## `focus_with` with the `shared` field of the model (`Lens.shared`).
	focus_shared : Lens({ shared : b, ..r }, a), View(Lens.Shared(a, b)) -> View({ shared : b, ..r })
	focus_shared = |local, child| Lift.focus_with(local, Lens.shared({}), child)

	## A keyed list whose items also read and write the shared state behind
	## `shared`. An item reads its own item (`local`) and the shared state
	## (`shared`). On a host with read sets the list sits right under a pair
	## scope (`scope("rows|shared", ...)`): a write that overlaps the shared side
	## refreshes all items, and an item handler labelled `@local` only its item.
	## Unlabelled, or on a host without sets (TestHost), every write refreshes
	## all items, an item write too: the host does not know what the items read.
	each_with : Lens(s, List(a)), (a -> Str), Lens(s, b), View(Lens.Shared(a, b)) -> View(s)
	each_with = |lens, key, sh, item| stored(EachBy(1, |s, env, d| range_of(lens.read(s), env, d).map(key), |_, _, _| "", lift(item, with_zoom(lens, sh))))

	## `each_with` with an equality gate: after any full write, an unchanged
	## list and shared state cost two `==`; when the shared state changed, all items refresh; else
	## only the items that changed (also after an item write: an item can
	## write the shared state). Needs the gate engine (the desktop host, the
	## web gates flavor). A shape hint promises the write changes no shared state
	## either.
	each_with_eq : Lens(s, List(a)), (a -> Str), Lens(s, b), View(Lens.Shared(a, b)) -> View(s) where [a.is_eq : a, a -> Bool, b.is_eq : b, b -> Bool]
	each_with_eq = |lens, key, sh, item| {
		diff = |old, new, _, _, map|
			if sh.read(old) == sh.read(new) {
				diff_wide(lens.read(old) == lens.read(new), lens.read(old), lens.read(new), map)
			} else if map.is_empty() {
				[Bool.True, Bool.True]
			} else {
				map.map(|_| Bool.True)
			}
		Gate(diff, Each(|s, _, _| lens.read(s).map(key), lift(item, with_zoom(lens, sh))))
	}

	## `each_with_eq` with the `shared` field of the model (`Lens.shared`).
	each_shared_eq : Lens({ shared : b, ..r }, List(a)), (a -> Str), View(Lens.Shared(a, b)) -> View({ shared : b, ..r }) where [a.is_eq : a, a -> Bool, b.is_eq : b, b -> Bool]
	each_shared_eq = |lens, key, item| Lift.each_with_eq(lens, key, Lens.shared({}), item)

	## A keyed list that mounts only the rows in view (WN): the host finds the scroll box
	## around it, measures the rows and mounts the rows at places `[start, end)` of the list,
	## plus `overscan` rows past each edge of the view and the row that holds the focus.
	## A host with no layout mounts places `[0, initial)` (`Lazy`). Item writes, `drop` and edit
	## reports are as for `each` (a stored list). `on_range` of the options gets the rows in
	## view (`Lazy.Shown`) after the host moves them. The app writes its own scroll box
	## around it (`overflow-y: auto`), or the document scrolls.
	each_lazy : Lens(s, List(a)), (a -> Str), Lazy(s), View(a) -> View(s)
	each_lazy = |lens, key, opts, item| stored(EachBy(3, |s, env, d| Lift.lazy_keys(lens.read(s), env, d, key), |s, env, d| Lift.lazy_header(lens.read(s), env, d, key), lazy_part(opts, lift(item, item_zoom(lens, Bool.True)))))

	## `each_lazy` over the items of the list that `keep` keeps (`{#each xs.keep_if(f) ... lazy}`):
	## the places count kept items, and a row's env entry is its index in the list, so item
	## writes reach the source item. No stored mark: an edit report names indexes of the list.
	each_lazy_kept : Lens(s, List(a)), (a -> Bool), (a -> Str), Lazy(s), View(a) -> View(s)
	each_lazy_kept = |lens, keep, key, opts, item| EachBy(3, |s, env, d| Lift.lazy_kept_keys(lens.read(s), keep, env, d, key), |s, env, d| Lift.lazy_kept_header(lens.read(s), keep, env, d, key), lazy_part(opts, lift(item, item_zoom(lens, Bool.False))))

	# The plan of a lazy each, one helper for each hole, so that the L3 form and the code
	# that boink generates share one plan. The places come from the env (`start`, `end`, `pin`
	# at `d`, `View.EachBy` kind 3), clamped to the length.

	## The keys hole of a lazy each: the indexed keys (`View.item_at`) of the places `[start, end)`
	## and of the pinned place, in place order. Every place when the env has no range.
	lazy_keys : List(a), List(U64), U64, (a -> Str) -> List(Str)
	lazy_keys = |xs, env, d, key| lazy_place_keys(lazy_plan(xs.len(), env, d), |i| "\u(1)${i.to_str()} ${key(item_at(xs, i))}")

	## The header hole of a lazy each: "<len> <la> <lz> <lp> A Z P", the length, then the keys
	## of the row just above the places (A), just below them (Z) and at the pinned place (P),
	## each after its byte length ("-" and "" for no row). The engine reads the edges as MC4b
	## does and unpins when P is not the key it pinned. With a selection (flag 2 of the options)
	## boink adds " " and the selected key.
	lazy_header : List(a), List(U64), U64, (a -> Str) -> Str
	lazy_header = |xs, env, d, key| {
		p = lazy_plan(xs.len(), env, d)
		at = |i| xs.get(i).map_ok(key)
		lazy_head(
			p,
			if (p.start > 0) at(p.start - 1) else Err(None),
			at(p.end),
			match p.pin {
				Ok(i) => at(i)
				Err(_) => Err(None)
			},
		)
	}

	## `lazy_keys` over the kept items: a place counts kept items, a row's env entry is its
	## index in `xs`. One pass.
	lazy_kept_keys : List(a), (a -> Bool), List(U64), U64, (a -> Str) -> List(Str)
	lazy_kept_keys = |xs, keep, env, d, key| {
		k = kept_scan(xs, keep, env, d)
		ids = k.ids
		row = |at| {
			i = if (at >= k.plan.start and at < k.plan.end) item_at(ids, at - k.plan.start) else k.pin_id
			"\u(1)${i.to_str()} ${key(item_at(xs, i))}"
		}
		lazy_place_keys(k.plan, row)
	}

	## `lazy_header` over the kept items. One pass.
	lazy_kept_header : List(a), (a -> Bool), List(U64), U64, (a -> Str) -> Str
	lazy_kept_header = |xs, keep, env, d, key| {
		k = kept_scan(xs, keep, env, d)
		of = |e| e.map_ok(|i| key(item_at(xs, i)))
		lazy_head(
			k.plan,
			of(k.above),
			of(k.below),
			match k.plan.pin {
				Ok(_) => Ok(key(item_at(xs, k.pin_id)))
				Err(_) => Err(None)
			},
		)
	}

	## A paged lazy each (MC-S23): a list of `count` places of which the app holds one page,
	## `xs`, at places `offset` to `offset + len(xs)`. A place outside the page shows
	## `placeholder`; an item write from that row does nothing. `opts.count` and
	## `opts.offset` read the model (`Lazy.count`, `Lazy.offset`); with no `count` the
	## places are the items. No stored mark: an edit report names indexes of the page.
	each_paged : Lens(s, List(a)), (a -> Str), a, Lazy(s), View(a) -> View(s)
	each_paged = |lens, key, placeholder, opts, item| {
		count = |s| match opts.?count {
			Ok(f) => f(s)
			Err(_) => lens.read(s).len()
		}
		offset = |s| match opts.?offset {
			Ok(f) => f(s)
			Err(_) => 0
		}
		keys = |s, env, d| Lift.lazy_paged_keys(lens.read(s), count(s), offset(s), env, d, key)
		header = |s, env, d| Lift.lazy_paged_header(lens.read(s), count(s), offset(s), env, d, key)
		EachBy(3, keys, header, lazy_part(opts, lift(item, paged_zoom(lens, placeholder))))
	}

	## The keys hole of a paged lazy each: the indexed keys of the places `[start, end)` and
	## of the pinned place. A held place has the index of its item in `xs`; a place outside
	## `xs` has the index `paged_none` and the key "\u(2)PLACE". With no range in the env
	## (a find) the places stop at the end of the page, not at `count`.
	lazy_paged_keys : List(a), U64, U64, List(U64), U64, (a -> Str) -> List(Str)
	lazy_paged_keys = |xs, count, offset, env, d, key|
		lazy_place_keys(
			paged_plan(xs.len(), count, offset, env, d),
			|p|
				match paged_item(xs, offset, p) {
					Ok(x) => "\u(1)${(p - offset).to_str()} ${key(x)}"
					Err(None) => "\u(1)${paged_none.to_str()} ${paged_key(p)}"
				},
		)

	## The header hole of a paged lazy each: as `lazy_header`, with the length `count` and the
	## key "\u(2)PLACE" at a place outside the page.
	lazy_paged_header : List(a), U64, U64, List(U64), U64, (a -> Str) -> Str
	lazy_paged_header = |xs, count, offset, env, d, key| {
		p = paged_plan(xs.len(), count, offset, env, d)
		at = |i| if (i < count) Ok(paged_item(xs, offset, i).map_ok(key) ?? paged_key(i)) else Err(None)
		lazy_head(
			p,
			if (p.start > 0) at(p.start - 1) else Err(None),
			at(p.end),
			match p.pin {
				Ok(i) => at(i)
				Err(_) => Err(None)
			},
		)
	}

	## liftMC: show `child` on the `Ok` part, and nothing on `Err`.
	focus_try : Lens(s, Try(a, e)), View(a) -> View(s)
	focus_try = |lens, child| {
		get = |s, _, _|
			match lens.read(s) {
				Ok(a) => a
				Err(_) => crash "focus_try read an Err"
			}
		over = |s, _, _, f| lens.modify(s, |t| t.map_ok(f))
		z = { get, over, take!: shared_take(get), put: over_put(over), step: 0, list: Err(Pass), drop: Err(Pass), select: Err(Pass), drop_self: Bool.False }
		Show(View.flag_fn(|s| lens.read(s).is_ok()), lift(child, z))
	}

}

# The places a lazy each mounts: `start` to `end` of a list of `len`, and the pinned place
# (in the list, or `Err`).
LazyPlan : { len : U64, start : U64, end : U64, pin : Try(U64, [None]) }

# The range in the env of a lazy each's holes (`View.EachBy` kind 3) before the length clamps
# it: `start`, `end` and the pinned place. Every place when the env has none.
lazy_bounds : List(U64), U64 -> { lo : U64, hi : U64, pin : Try(U64, [None]) }
lazy_bounds = |env, d|
	match (env.get(d), env.get(d + 1), env.get(d + 2)) {
		(Ok(lo), Ok(hi), Ok(p)) => { lo, hi, pin: if (p > 0) Ok(p - 1) else Err(None) }
		_ => { lo: 0, hi: U64.highest, pin: Err(None) }
	}

lazy_clamp : U64, { lo : U64, hi : U64, pin : Try(U64, [None]) } -> LazyPlan
lazy_clamp = |len, b| {
	end = U64.min(b.hi, len)
	pin = match b.pin {
		Ok(p) if p < len => Ok(p)
		_ => Err(None)
	}
	{ len, start: U64.min(b.lo, end), end, pin }
}

lazy_plan : U64, List(U64), U64 -> LazyPlan
lazy_plan = |len, env, d| lazy_clamp(len, lazy_bounds(env, d))

# The env index of a row at a place outside the page of a paged lazy each: past any page, so
# the item read gives the placeholder (the engine's place type is 32 bits).
paged_none : U64
paged_none = 4294967295

# The plan of a paged lazy each: `count` places. The engine's find asks for every place
# (`end` NONE, 2^32 - 1): it stops at the end of the page, as no later place has a key to find.
paged_plan : U64, U64, U64, List(U64), U64 -> LazyPlan
paged_plan = |len, count, offset, env, d| {
	b = lazy_bounds(env, d)
	hi = if (b.hi == paged_none) U64.min(b.hi, offset + len) else b.hi
	lazy_clamp(count, { ..b, hi })
}

# The item at place `p` of a page that starts at place `offset`.
paged_item : List(a), U64, U64 -> Try(a, [None])
paged_item = |xs, offset, p| if (p < offset) Err(None) else xs.get(p - offset).map_err(|_| None)

# The key of a place outside the page.
paged_key : U64 -> Str
paged_key = |p| "\u(2)${p.to_str()}"

# The zoom of a paged lazy each's item: the item at index `env[d]` of the page, else the
# placeholder; a write to a place outside the page does nothing.
paged_zoom : Lens(s, List(a)), a -> Zoom(s, a)
paged_zoom = |lens, placeholder| {
	held = |s, env, d| lens.read(s).get(item_at(env, d))
	get = |s, env, d| held(s, env, d) ?? placeholder
	over = |s, env, d, f| if (held(s, env, d).is_ok()) item_over(lens)(s, env, d, f) else s
	{
		get,
		over,
		take!: shared_take(get),
		put: over_put(over),
		step: 1,
		list: Ok(|s, env, d, f| if (held(s, env, d).is_ok()) lens.modify(s, |xs| f(item_at(env, d), xs)) else s),
		drop: Ok(|s, env, d, p| if (held(s, env, d).is_ok()) lens.modify(s, |xs| drop_if(xs, item_at(env, d), p)) else s),
		select: Err(Pass),
		drop_self: Bool.False,
	}
}

expect {
	xs = ["a", "b", "c"]
	# Places 4 to 8 of 1,000 (end 9), the page at places 5 to 7: a placeholder each side.
	Lift.lazy_paged_keys(xs, 1000, 5, [4, 9, 0], 0, |x| x) == ["\u(1)4294967295 \u(2)4", "\u(1)0 a", "\u(1)1 b", "\u(1)2 c", "\u(1)4294967295 \u(2)8"]
}

expect {
	xs = ["a", "b", "c"]
	# The length is `count`; the edges are the places 4 (held) and 7 (not held).
	Lift.lazy_paged_header(xs, 1000, 4, [5, 7, 0], 0, |x| x) == "1000 1 2 - a \u(2)7 "
}

expect {
	xs = ["a", "b"]
	# A find (end NONE) stops at the end of the page; no env: every place.
	Lift.lazy_paged_keys(xs, 1000, 1, [0, 4294967295, 0], 0, |x| x).len() == 3 and Lift.lazy_paged_keys(xs, 10, 1, [], 0, |x| x).len() == 10
}

# The keys of the places of a plan; `row(p)` is the key of the row at place `p`. The pinned
# row is at its place: before the others when it is above them, after them when below.
lazy_place_keys : LazyPlan, (U64 -> Str) -> List(Str)
lazy_place_keys = |p, row| {
	keys = (p.start..<p.end).iter().map(row).collect()
	match p.pin {
		Ok(i) if i < p.start => [row(i)].concat(keys)
		Ok(i) if i >= p.end => keys.append(row(i))
		_ => keys
	}
}

# The header text of a plan (`Lift.lazy_header`).
lazy_head : LazyPlan, Try(Str, e), Try(Str, f), Try(Str, g) -> Str
lazy_head = |p, a, z, pk| {
	n = |k|
		match k {
			Ok(x) => x.count_utf8_bytes().to_str()
			Err(_) => "-"
		}
	"${p.len.to_str()} ${n(a)} ${n(z)} ${n(pk)} ${a ?? ""} ${z ?? ""} ${pk ?? ""}"
}

# One pass over the kept items of `xs` for a lazy each: the plan (places count kept items),
# the source indexes of the places `start` to `end`, of the places just above and below them
# and of the pinned place.
kept_scan : List(a), (a -> Bool), List(U64), U64 -> { plan : LazyPlan, ids : List(U64), above : Try(U64, [None]), below : Try(U64, [None]), pin_id : U64 }
kept_scan = |xs, keep, env, d| {
	b = lazy_bounds(env, d)
	s = xs.fold_with_index(
		{ len: 0, ids: [], above: Err(None), below: Err(None), last: Err(None), pin_id: 0 },
		|acc, x, i|
			if keep(x) {
				{
					len: acc.len + 1,
					ids: if (acc.len >= b.lo and acc.len < b.hi) acc.ids.append(i) else acc.ids,
					above: if (acc.len + 1 == b.lo) Ok(i) else acc.above,
					below: if (acc.len == b.hi) Ok(i) else acc.below,
					last: Ok(i),
					pin_id: if (b.pin == Ok(acc.len)) i else acc.pin_id,
				}
			} else {
				acc
			},
	)
	# A range past the end starts at the end: the last kept item is above it.
	{ plan: lazy_clamp(s.len, b), ids: s.ids, above: if (b.lo > s.len) s.last else s.above, below: s.below, pin_id: s.pin_id }
}

# The part of a lazy each (`View.EachBy` kind 3): the carrier of its options, its range
# handler (a subscription, a full write) when it has one, and its item.
lazy_part : Lazy(s), View(s) -> View(s)
lazy_part = |opts, item| {
	range =
		match opts.?on_range {
			Ok(f) => [Sub("range", "", On("range", 0, Pure(|s, _, _, ev| f(Lazy.shown(ev), s))))]
			Err(_) => []
		}
	El(opts.options(0), [], range.append(item))
}

# Add attributes to the root element of a view (a row's focus handlers).
with_attrs : View(s), List(Attr(s)) -> View(s)
with_attrs = |v, extra|
	match v {
		El(tag, attrs, cs) => El(tag, attrs.concat(extra), cs)
		_ => v
	}

# A zoom is how a child scope reads and writes its part of the parent.
# `step` is the env entries it uses: 0 for `focus`, 1 for `each`.
# `take!` gives the part to an effectful handler, `put` writes it back.
# `take!` passes the part to a function, not in a tuple: a destructured
# tuple keeps its fields shared, so a write to the part would copy it.
# For an `each` item see `item_over`.
# `list` writes the list with the index of the item, `drop` removes the item
# when a test is true, only for `each`. `select` writes the selection of an `each_sel`.
Zoom(s, a) : Ctx.Zoom(s, a)

lens_zoom : Lens(s, a) -> Zoom(s, a)
lens_zoom = |lens| {
	get = |s, _, _| lens.read(s)
	over = |s, _, _, f| lens.modify(s, f)
	{ get, over, take!: shared_take(get), put: over_put(over), step: 0, list: Err(Pass), drop: Err(Pass), select: Err(Pass), drop_self: Bool.False }
}

# The zoom of an `each` item.
each_of : Lens(s, List(a)), (a -> Str), View(a), Bool -> View(s)
each_of = |lens, key, item, is_stored| Each(|s, env, d| range_of(lens.read(s), env, d).map(key), lift(item, item_zoom(lens, is_stored)))

# The zoom of the item at index `env[d]` of the list behind `lens` (`each`, `each_lazy`).
item_zoom : Lens(s, List(a)), Bool -> Zoom(s, a)
item_zoom = |lens, is_stored| {
	get = |s, env, d| item_at(lens.read(s), item_at(env, d))
	over = item_over(lens)
	{
		get,
		over,
		take!: shared_take(get),
		put: over_put(over),
		step: 1,
		list: Ok(|s, env, d, f| lens.modify(s, |xs| f(item_at(env, d), xs))),
		drop: Ok(|s, env, d, p| lens.modify(s, |xs| drop_if(xs, item_at(env, d), p))),
		select: Err(Pass),
		drop_self: is_stored,
	}
}

# The stored mark (W5, docs/BOINK_WRITES.md 3.3): a label scope whose labels are
# `=` around an each over a stored list, shown index for index. The host applies the
# edit reports of a handler that names the list (`=` in its labels) to it.
stored : View(s) -> View(s)
stored = |each_view| Keyed("\u(1)=", each_view)

# The items of a keys call: all of them, or the range the host asks for, as a
# start and a count after the env entries of the each (docs/BOINK_WRITES.md
# 3.3): after a drop-self handler, the key at the writer's index.
range_of : List(a), List(U64), U64 -> List(a)
range_of = |xs, env, d|
	match (env.get(d), env.get(d + 1)) {
		(Ok(start), Ok(len)) => xs.sublist({ start, len })
		_ => xs
	}

# The zoom of an `each_sel` item: its item and the selected key.
sel_zoom : Lens(s, List(a)), (a -> Str), Lens(s, Str) -> Zoom(s, Lift.Sel(a))
sel_zoom = |lens, key, sel| {
	wrap = |x, sk| sel_of(x, sk, key)
	get = |s, env, d| wrap(item_at(lens.read(s), item_at(env, d)), sel.read(s))
	{
		get,
		over: |s, env, d, f| {
			sk = sel.read(s)
			lens.modify(s, |xs| update_at(xs, item_at(env, d), |x| f(wrap(x, sk)).item))
		},
		take!: shared_take(get),
		put: |s, env, d, w| item_over(lens)(s, env, d, |_| w.item),
		step: 1,
		# No `on_list` in an item of an `each_sel`: use the selection.
		list: Err(Pass),
		drop: Ok(
			|s, env, d, p| {
				sk = sel.read(s)
				lens.modify(s, |xs| drop_if(xs, item_at(env, d), |x| p(wrap(x, sk))))
			},
		),
		select: Ok(
			|s, env, d| {
				k = key(item_at(lens.read(s), item_at(env, d)))
				sel.modify(s, |_| k)
			},
		),
		drop_self: Bool.True,
	}
}

# The zoom of an `each_with` item: its item (`local`) and the shared state.
with_zoom : Lens(s, List(a)), Lens(s, b) -> Zoom(s, Lens.Shared(a, b))
with_zoom = |lens, sh| {
	part = |s, env, d| { local: item_at(lens.read(s), item_at(env, d)), shared: sh.read(s) }
	# Write the item, then the shared state. The item stays in the list
	# during `f`, so a write to it copies it one time.
	write = |s, env, d, p| sh.modify(lens.modify(s, |xs| update_at(xs, item_at(env, d), |_| p.local)), |_| p.shared)
	{
		get: part,
		over: |s, env, d, f| write(s, env, d, f(part(s, env, d))),
		take!: shared_take(part),
		put: write,
		step: 1,
		# No `on_list` in an item of an `each_with`.
		list: Err(Pass),
		drop: Ok(
			|s, env, d, p| {
				shared = sh.read(s)
				lens.modify(s, |xs| drop_if(xs, item_at(env, d), |x| p({ local: x, shared })))
			},
		),
		select: Err(Pass),
		drop_self: Bool.True,
	}
}

# The gate of a list whose items can change other items (`each_policy`,
# `each_with_eq`): unequal gives [True, True] on the first call, which tells
# the host to compare the kept items after an item write too.
diff_wide : Bool, List(a), List(a), List(U64) -> List(Bool) where [a.is_eq : a, a -> Bool]
diff_wide = |same, old, new, map|
	if map.is_empty() {
		if (same) [] else [Bool.True, Bool.True]
	} else {
		diff_lists(old, new, map)
	}

# Every handler of a view writes as `on_list` does: at the scope of the list
# around its item (mode bit 1). For `each_policy`.
up_all : View(s) -> View(s)
up_all = |node|
	match node {
		El(tag, attrs, cs) =>
			El(
				tag,
				attrs.map(
					|a|
						match a {
							On(e, m, h) => On(e, m.bitwise_or(1), h)
							_ => a
						},
				),
				cs.map(up_all),
			)
		Each(k, c) => Each(k, up_all(c))
		EachBy(n, k, w, c) => EachBy(n, k, w, up_all(c))
		Show(f, c) => Show(f, up_all(c))
		Switch(n, k, br) => Switch(n, k, |key| up_all(br(key)))
		Keyed(key, c) => Keyed(key, up_all(c))
		Gate(g, c) => Gate(g, up_all(c))
		_ => node
	}

# The first handler or subscription in a view (not in `switch` branches), for `memo`.
writer_in : View(s) -> Try(Str, [None])
writer_in = |node|
	match node {
		El(_, attrs, cs) =>
			match attrs.find_first(|a| is_writer(a)) {
				Ok(_) => Ok("a handler")
				Err(_) => first_writer(cs)
			}
		Each(_, c) | EachBy(_, _, _, c) | Show(_, c) | Keyed(_, c) | Gate(_, c) => writer_in(c)
		Sub(kind, _, _) => Ok("a \"${kind}\" subscription")
		_ => Err(None)
	}

first_writer : List(View(s)) -> Try(Str, [None])
first_writer = |cs|
	match cs {
		[] => Err(None)
		[c, .. as rest] =>
			match writer_in(c) {
				Ok(w) => Ok(w)
				Err(_) => first_writer(rest)
			}
	}

is_writer : Attr(s) -> Bool
is_writer = |a|
	match a {
		Static(_, _) | Hole(_, _, _) => Bool.False
		_ => Bool.True
	}

gate_list : Lens(s, List(a)), View(s) -> View(s) where [a.is_eq : a, a -> Bool]
gate_list = |lens, each| Gate(|old, new, _, _, map| diff_lists(lens.read(old), lens.read(new), map), each)

# The write of the item at index `env[d]` (the `over` of an `each` item). An `each` zoom
# takes its item with `shared_take` of its `get` and puts it back with `over_put` of this, so
# an effectful (`Ctx`) handler reads and writes the item at its index: the list keeps its
# length and order through the lens, and any lawful lens round-trips, also one that computes
# its list (a filter); no other item of the stored list changes or moves (RL2,
# docs/BOINK_CONSOLIDATE.md; F1, docs/gpu/improve-A-model.md 4.1). The item is shared with the
# list while the handler runs, so a handler that writes it copies the parts it writes (an
# append to a list inside the item copies that list). A handler that only starts a task gives
# the item back unchanged. No separate take and put: RL3.
item_over : Lens(s, List(a)) -> (s, List(U64), U64, (a -> a) -> s)
item_over = |lens| |s, env, d, f| lens.modify(s, |xs| update_at(xs, item_at(env, d), f))

# The gate of an `each_eq`. With no map: [] when the lists are equal. With a
# map (the old index of each new item): True for each new item that is new
# or not equal to its old value.
diff_lists : List(a), List(a), List(U64) -> List(Bool) where [a.is_eq : a, a -> Bool]
diff_lists = |old, new, map|
	if map.is_empty() {
		if (old == new) [] else [Bool.True]
	} else {
		map.map_with_index(
			|j, i|
				match (old.get(j), new.get(i)) {
					(Ok(x), Ok(y)) => x != y
					_ => Bool.True
				},
		)
	}

sel_of : a, Str, (a -> Str) -> Lift.Sel(a)
sel_of = |item, sel, key| { item, sel, key }

# A `match` takes the fields out of `w`, so a unique item is written in place.
# Field access (`f(w.item)`), a record update and a destructured argument all
# keep the item shared and copy it (nightly 2026-10-11, 11.4).
sel_map : Lift.Sel(a), (a -> a) -> Lift.Sel(a)
sel_map = |w, f|
	match w {
		{ item, sel, key } => { item: f(item), sel, key }
	}

# Remove item `i` when `p` is true. `xs` is used one time after the test, so it is written in place.
drop_if : List(a), U64, (a -> Bool) -> List(a)
drop_if = |xs, i, p| if (p(item_at(xs, i))) xs.drop_at(i) else xs

# A lens zoom cannot take the part out, so the part stays shared with the
# model during an effectful handler: a nested write in the part copies it.
shared_take : (s, List(U64), U64 -> a) -> (s, List(U64), U64, (s, a => s) => s)
shared_take = |get| |s, env, d, k!| k!(s, get(s, env, d))

over_put : (s, List(U64), U64, (a -> a) -> s) -> (s, List(U64), U64, a -> s)
over_put = |over| |s, env, d, a| over(s, env, d, |_| a)

item_at : List(a), U64 -> a
item_at = |xs, i|
	match xs.get(i) {
		Ok(x) => x
		Err(_) => crash "stale each index"
	}

update_at : List(a), U64, (a -> a) -> List(a)
update_at = |xs, i, f|
	# `xs` is used one time, so a unique list is written in place (5.1).
	match xs.update(i, f) {
		Ok(ys) => ys
		Err(_) => crash "stale each index"
	}

# Read holes: read the part, call the hole of the part.
#
# A lifted closure captures the zoom fields it calls (read at lift time), not the zoom
# (Y0e, docs/BOINK_TASK_WRITES.md): when `lift` runs at run time, the compiler's
# call-pattern specialization (SpecConstr) clones a closure that captures a zoom record
# it knows, and the clone and the original are two identical members of one lambda set.
# Captured fields are plain values in the clone, so the closure is not cloned again.

lift_text : Out.Text(a), Zoom(s, a) -> Out.Text(s)
lift_text = |f, z| {
	get = z.get
	step = z.step
	|s, env, d| f(get(s, env, d), env, d + step)
}

lift_keys : Out.Keys(a), Zoom(s, a) -> Out.Keys(s)
lift_keys = |f, z| {
	get = z.get
	step = z.step
	|s, env, d| f(get(s, env, d), env, d + step)
}

# A gate reads the part in the old and the new model with the same env: the
# host calls it only in a block whose env did not change in this refresh.
lift_diff : Out.Diff(a), Zoom(s, a) -> Out.Diff(s)
lift_diff = |g, z| {
	get = z.get
	step = z.step
	|o, n, env, d, map| g(get(o, env, d), get(n, env, d), env, d + step, map)
}

# A handler writes the part in place with `over`.
lift_fn : Out.Fn(a), Zoom(s, a) -> Out.Fn(s)
lift_fn = |k, z| {
	over = z.over
	step = z.step
	|s, env, d, ev| over(s, env, d, |a| k(a, env, d + step, ev))
}

# An effectful handler cannot run inside `over`, so it takes the part out
# first and puts it back after. Its Ctx is lifted by the same zoom
# (`Ctx.zoom`): replies, and the reads and writes of the tasks it starts.
lift_act_with : Ctx.Act(a), Zoom(s, a) -> Ctx.Act(s)
lift_act_with = |k, z|
	|s, env, d, ev, ctx|
		(z.take!)(
			s,
			env,
			d,
			|s1, part| {
				a2 = k(part, env, d + z.step, ev, Ctx.zoom(ctx, z, d))
				(z.put)(s1, env, d, a2)
			},
		)

lift_attr : Attr(a), Zoom(s, a) -> Attr(s)
lift_attr = |attr, z|
	match attr {
		Static(n, v) => Static(n, v)
		Hole(k, n, h) => Hole(k, n, lift_text(h, z))
		On(e, m, Pure(k)) => On(e, m, Pure(lift_fn(k, z)))
		On(e, m, With(k)) => On(e, m, With(lift_act_with(k, z)))
		RemoveIf(e, p) => {
			step = z.step
			match z.drop {
				Ok(dw) => On(e, if (z.drop_self) 8 else 0, Pure(|s, env, d, ev| dw(s, env, d, |x| p(x, env, d + step, ev))))
				Err(Pass) => {
					get = z.get
					RemoveIf(e, |s, env, d, ev| p(get(s, env, d), env, d + step, ev))
				}
			}
		}
		OnList(e, f) =>
			match z.list {
				Ok(lw) => On(e, 1, Pure(|s, env, d, ev| lw(s, env, d, |i, xs| f(ev, i, xs))))
				Err(Pass) => crash "on_list is not in the item template of an each (each_sel and each_with have none)"
			}
		Select(e) =>
			match z.select {
				Ok(sw) => On(e, 3, Pure(|s, env, d, _| sw(s, env, d)))
				Err(Pass) => Select(e)
			}
	}

# liftC on a tree: map over the nodes one time.
lift : View(a), Zoom(s, a) -> View(s)
lift = |node, z|
	match node {
		Text(t) => Text(t)
		TextOf(h) => TextOf(lift_text(h, z))
		El(tag, attrs, cs) => El(tag, attrs.map(|a| lift_attr(a, z)), cs.map(|c| lift(c, z)))
		Each(keys, item) => Each(lift_keys(keys, z), lift(item, z))
		EachBy(k, keys, sel, item) => EachBy(k, lift_keys(keys, z), lift_text(sel, z), lift(item, z))
		Show(f, c) => Show(lift_text(f, z), lift(c, z))
		Switch(n, k, branch) => Switch(n, lift_text(k, z), |key| lift(branch(key), z))
		Keyed(key, c) => Keyed(key, lift(c, z))
		Gate(g, c) => Gate(lift_diff(g, z), lift(c, z))
		Sub(kind, arg, a) => Sub(kind, arg, lift_attr(a, z))
		Derive(g) => Derive(lift_derive(g, z))
		# The start gets the part's model, env and depth, as `lift_derive` gives a derive, the
		# part's Ctx (zoomed at the depth of the call) and the part it settles is lifted.
		# `get` and `step` are taken from the zoom here, at lift time (AW9.1 size ladder
		# v2b: fewer bytes and one lambda-set pair less than reading `z` in the start).
		Await(k, p, t) => {
			get = z.get
			step = z.step
			Await(lift_text(k, z), lift(p, z), |s, env, d, key, cs, settle!| t(get(s, env, d), env, d + step, key, Ctx.zoom(cs, z, d), |part| settle!(lift(part, z))))
		}
	}

lift_derive : (a, List(U64), U64 -> Try((View(a), View(a)), [Same])), Zoom(s, a) -> (s, List(U64), U64 -> Try((View(s), View(s)), [Same]))
lift_derive = |g, z|
	|s, env, d|
		match g((z.get)(s, env, d), env, d + z.step) {
			# The next derive is lifted here, not by `lift`: one `lift` call in this closure.
			Ok((c, Derive(nx))) => Ok((lift(c, z), Derive(lift_derive(nx, z))))
			_ => Err(Same)
		}

expect {
	lens = Lens.new(|m| m.r, |m, f| { ..m, r: f(m.r) })
	view = Lift.focus_try(lens, View.text_of(|n| n.to_str()))
	ok : { r : Try(I64, [None]) }
	ok = { r: Ok(5) }
	none : { r : Try(I64, [None]) }
	none = { r: Err(None) }
	View.render(view, ok) == "5" and View.render(view, none) == ""
}

# The rows of an `each` whose item is a `show` of a `tr` (a filtered table) go in a `tbody` too.
expect {
	row = View.show(|x| x != "b", View.el("tr", [], [View.el("td", [], [View.text_of(|x| x)])]))
	lens = Lens.new(|m| m, |m, f| f(m))
	view = View.el("table", [], [Lift.each(lens, |x| x, row)])
	View.render(view, ["a", "b", "c"]) == "<table><tbody><tr><td>a</td></tr><tr><td>c</td></tr></tbody></table>"
}

# F1 (docs/gpu/improve-A-model.md, 4.1): in an `each_computed` an effectful item
# handler reads its item in place and writes it back with `update_at`, so a
# filtered lens round-trips and hidden items keep their places. Here the
# positional setter of tests/dvui/apps/lists.roc before the fix, with a hidden
# item after the last visible one: the swap-drop-append-swap protocol of `each`
# gave "abdc" for item b or c.
expect {
	shown = |x| x.on
	vis = |m| m.keep_if(shown)
	positional = Lens.new(
		vis,
		|m, f| {
			st = m.fold(
				{ out: [], rest: f(vis(m)) },
				|acc, x|
					if shown(x) {
						match acc.rest {
							[next, .. as more] => { out: acc.out.append(next), rest: more }
							_ => acc
						}
					} else {
						{ out: acc.out.append(x), rest: acc.rest }
					},
			)
			st.out.concat(st.rest)
		},
	)
	m = [{ id: "a", on: Bool.False }, { id: "b", on: Bool.True }, { id: "c", on: Bool.True }, { id: "d", on: Bool.False }]
	ids = |xs| Str.join_with(xs.map(|x| x.id), "")
	put = item_zoom(positional, Bool.False).put
	same = [0, 1].all(|i| put(m, [i], 0, item_at(vis(m), i)) == m)
	edited = put(m, [1], 0, { id: "z", on: Bool.True })
	same and ids(edited) == "abzd" and ids(put(m, [0], 0, { id: "x", on: Bool.True })) == "axcd"
}

# RL2: the stored model after an item write through a lens that hides items. `put` is what
# an effectful handler, a task start and every other `With` act write with (`lift_act_with`):
# an unchanged item gives the same model and a changed one changes its own item only, in
# every zoom of an item, at depth 0 and in a list in a list (`env[d]` is the item's index in
# the visible list). The render law compares the view, so it cannot see a hidden item that
# moved.
expect {
	m = {
		xs: [{ id: "a", on: Bool.True, n: 0.U64 }, { id: "b", on: Bool.False, n: 0 }, { id: "c", on: Bool.True, n: 0 }, { id: "d", on: Bool.False, n: 0 }],
		sel: "",
		note: 0.U64,
	}
	shown = |s| s.xs.keep_if(|x| x.on)
	filtered = Lens.filtered(Lens.new(|s| s.xs, |s, f| { ..s, xs: f(s.xs) }), |_, x| x.on, |x| x.id)
	# Written back by position, so a write that makes the visible list longer or shorter (as
	# taking the item out did) changes the model.
	by_place = Lens.new(
		shown,
		|s, f| {
			st = s.xs.fold(
				{ out: [], rest: f(shown(s)) },
				|acc, x|
					if x.on {
						match acc.rest {
							[next, .. as more] => { out: acc.out.append(next), rest: more }
							_ => acc
						}
					} else {
						{ out: acc.out.append(x), rest: acc.rest }
					},
			)
			{ ..s, xs: st.out.concat(st.rest) }
		},
	)
	sel = Lens.new(|s| s.sel, |s, f| { ..s, sel: f(s.sel) })
	note = Lens.new(|s| s.note, |s, f| { ..s, note: f(s.note) })
	vis = shown(m)
	counts = |s| Str.join_with(s.xs.map(|x| "${x.id}${x.n.to_str()}"), " ")
	places = [([0], 0, "a1 b0 c0 d0"), ([1], 0, "a0 b0 c1 d0"), ([1, 0], 1, "a1 b0 c0 d0"), ([0, 1], 1, "a0 b0 c1 d0")]
	[filtered, by_place].all(
		|lens| {
			z = item_zoom(lens, Bool.True)
			zc = item_zoom(lens, Bool.False)
			zs = sel_zoom(lens, |x| x.id, sel)
			zw = with_zoom(lens, note)
			places.all(
				|(env, d, want)| {
					x = item_at(vis, item_at(env, d))
					y = { ..x, n: 1 }
					w = |a| sel_of(a, "", |i| i.id)
					(z.put)(m, env, d, x) == m
						and (zc.put)(m, env, d, x) == m
						and (zs.put)(m, env, d, w(x)) == m
						and (zw.put)(m, env, d, { local: x, shared: 0 }) == m
						and counts((z.put)(m, env, d, y)) == want
						and counts((zc.put)(m, env, d, y)) == want
						and counts((zs.put)(m, env, d, w(y))) == want
						and counts((zw.put)(m, env, d, { local: y, shared: 5 })) == want
						and (zw.put)(m, env, d, { local: y, shared: 5 }).note == 5
				},
			)
		},
	)
}

# Gates: `diff_lists` is [] for equal lists; with a map, True for new or changed items.
expect diff_lists(["a", "b"], ["a", "c", "d"], [0, 1, U64.highest]) == [Bool.False, Bool.True, Bool.True] and diff_lists(["a"], ["a"], []) == [] and diff_lists(["a"], ["b"], []) == [Bool.True]

# A gated each and a gated focus render as their child (the static meaning is unchanged).
expect {
	rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })
	n = Lens.new(|m| m.n, |m, f| { ..m, n: f(m.n) })
	view : View({ rows : List(Str), n : I64 })
	view = View.el("table", [], [Lift.each_eq(rows, |r| r, View.el("tr", [], [View.text_of(|r| r)])), Lift.focus_eq(n, View.text_of(|x| x.to_str()))])
	View.render(view, { rows: ["a", "b"], n: 3 }) == "<table><tbody><tr>a</tr><tr>b</tr></tbody>3</table>"
}

# The lazy plan (WN): the keys of the places `[start, end)` of the env's range, clamped to the
# length, with the pinned place before or after them; every place with no range in the env.
expect {
	xs = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"]
	k = |env| Lift.lazy_keys(xs, env, 0, |x| x)
	ix = |pairs| pairs.map(|(i, x)| "\u(1)${U64.to_str(i)} ${x}")
	k([]).len() == 10
		and k([0, 3, 0]) == ix([(0, "a"), (1, "b"), (2, "c")])
		and k([4, 7, 0]) == ix([(4, "e"), (5, "f"), (6, "g")])
		and k([8, 20, 0]) == ix([(8, "i"), (9, "j")])
		and k([15, 20, 0]) == []
		and Lift.lazy_keys([], [0, 3, 0], 0, |x| x) == []
		and k([5, 7, 2]) == ix([(1, "b"), (5, "f"), (6, "g")])
		and k([0, 2, 9]) == ix([(0, "a"), (1, "b"), (8, "i")])
		and k([0, 3, 2]) == ix([(0, "a"), (1, "b"), (2, "c")])
		and k([0, 2, 30]) == ix([(0, "a"), (1, "b")])
		and Lift.lazy_keys(xs, [99, 4, 7, 0], 1, |x| x) == k([4, 7, 0])
}

# The header: the length, then the keys just above and below the places and at the pinned
# place, each after its byte length ("-" for none).
expect {
	xs = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"]
	h = |env| Lift.lazy_header(xs, env, 0, |x| x)
	h([4, 7, 0]) == "10 1 1 - d h "
		and h([0, 3, 0]) == "10 - 1 -  d "
		and h([5, 7, 2]) == "10 1 1 1 e h b"
		and h([8, 20, 0]) == "10 1 - - h  "
		and h([15, 20, 0]) == "10 1 - - j  "
		and h([]) == "10 - - -   "
		and Lift.lazy_header([], [0, 3, 0], 0, |x| x) == "0 - - -   "
}

# The kept forms equal the plain forms over the kept items, with the source index as the env
# entry of a row.
expect {
	xs = ["a", "B", "c", "D", "E", "f", "g", "H", "i", "j", "K"]
	keep = |x| (x.to_utf8().first() ?? 0) >= 97
	kept = xs.keep_if(keep)
	part = |key|
		match key.split_first(" ") {
			Ok({ after, .. }) => after
			Err(_) => key
		}
	slices = [[0, 3, 0], [2, 5, 0], [4, 20, 0], [9, 12, 0], [1, 3, 6], [3, 5, 1], []]
	same = slices.all(
		|env|
			Lift.lazy_kept_keys(xs, keep, env, 0, |x| x).map(part) == Lift.lazy_keys(kept, env, 0, |x| x).map(part)
				and Lift.lazy_kept_header(xs, keep, env, 0, |x| x) == Lift.lazy_header(kept, env, 0, |x| x),
	)
	same and Lift.lazy_kept_keys(xs, keep, [1, 3, 6], 0, |x| x) == ["\u(1)2 c", "\u(1)5 f", "\u(1)9 j"]
}
