import Out
import Attr
import Ctx
import View
import Lazy
import Lens
import Await

# Test backend: a pure model of the block host (docs/BOINK_SIGNALS.md, 6.5, 6.6).
# Mount builds a live tree with one cell for each hole. A handler writes the
# model, then only the scopes it can reach are refreshed.

# One step of a scope path: an `each` item, by the identity of its `each` and its key. An
# item of another `each` over the same list can have the same key (SE1).
Step : [Item(U64, Str)]

# Counters: holes called, DOM writes made; and the identity the next mounted element and the
# next mounted `each` get (`next`, `each`: they go on from step to step, so an element or an
# `each` keeps its identity while it stays).
# `done`: the holes and writes of every update before this one (the totals since the start
# are `done` plus this update's: `total_evals`, `total_writes`; the spec runner's
# `expect-react` window, docs/BOINK_SPECS.md 17).
Stats : { evals : U64, writes : U64, next : U64, each : U64, done : { evals : U64, writes : U64 } }

# The kind of a write (4.6). `Select` (`on_select`, mode 3) writes only the selection:
# it changes no list an `each` shows. `Shape` changes no item that stays in a list.
# Both: other than the items around the handler. TestHost has no read sets, so labels
# (`Attr.writes`) change nothing here: a full write.
Write : [Full, Select, Shape]

# The origin of a handler's write: `up` is the scope of the list around its item. `flags`:
# the mode of the handler (`Attr.On`), which `flagged` reads (`|prevent`, `|capture`).
Origin : { up : Bool, write : Write, flags : U16 }

# The gate rule of a refresh (docs/gpu/improve-A-model.md, 1.4): the model
# before the write, and whether gates apply. They apply after a full write,
# in a block whose env did not change in this refresh (no enclosing item moved).
Gating(s) : { old : s, on : Bool }

# Attributes as mounted. Dynamic ones keep their last value.
LAttr(s) := [
	LStatic(Str, Str),
	LDyn(Str, Out.Text(s), Str),
	LProp(Str, Out.Text(s), Str),
	LBool(Str, Out.Text(s), Bool),
	LStyle(Str, Out.Text(s), Str),
	LOn(Str, Origin, Out.Fn(s)),
	LOnWith(Str, U16, Ctx.Act(s)),
	LNoop(Str),
]

# The selection of an `each_sel`: selected key hole and its last value. Declared before `Live` (10).
# `AllItems`: an `each_with`, whose items all refresh at each refresh (no read sets here).
LSel(s) := [NoSel, HasSel(Out.Text(s), Str, Bool), AllItems]

# The item template of a mounted `each`, with the identity of the `each` (a step names it).
# `ix`: the each has an index mark (IX1), so a kept item whose index changed refreshes.
EachItem(s) : { id : U64, view : View(s), ix : Bool, range : List(U64) }

# A lazy each (WN): its options, its holes, its range handler (a pure one; `Err` for none or
# one with a Ctx), the places it mounts as asked (`rows`, clamped to `len` when used), the
# length the header gave, and the rows in view last sent to the range handler.
LazyLive(s) : { initial : U64, keys : Out.Keys(s), head : Out.Text(s), on_range : Try(Out.Fn(s), [None]), rows : View.Rows, len : U64, sent : Try(Lazy.Shown, [None]) }

# What the host keeps for each mounted node.
Live(s) := [
	LText(Str),
	LHole(Out.Text(s), Str),

	## Identity, tag, attributes, children.
	LEl(U64, Str, List(LAttr(s)), List(Live(s))),

	## Keys hole, item template and identity, live items by key, selection.
	LEach(Out.Keys(s), EachItem(s), List((Str, Live(s))), LSel(s)),

	## Flag hole, template, live child (empty when hidden).
	LShow(Out.Text(s), View(s), List(Live(s))),

	## Key hole, branches, template cache, current key, live branch.
	LSwitch(Out.Text(s), (Str -> View(s)), List((Str, View(s))), Str, Live(s)),

	## A gate and its live child (a list, or the part of a `focus_eq`).
	LGate(Out.Diff(s), Live(s)),

	## A lazy each and its rows: an `LEach` whose keys read the range of the lazy each.
	LLazy(LazyLive(s), Live(s)),
	LSub(U64, Str, Str, Attr(s)),

	## A derive: the next derive (it holds the value) and the live child of the value.
	LDerive(View(s), Live(s)),

	## An await: key hole, pending part, the start of its task, the key it mounted with,
	## the settled part (`Err(Pending)` while the task runs) and the live part it shows.
	LAwait(Out.Text(s), View(s), Start(s), Str, Try(View(s), [Pending]), Live(s)),
]

# The start of an await's task (`View.Await`): the model, env and depth of its call, the
# key, the Ctx of its block, the settle.
Start(s) : (s, List(U64), U64, Str, Ctx(s), (View(s) => {}) => {})

# A mounted element, as a selector sees it, with its identity (`node`).
Elem : { node : U64, tag : Str, id : Str, classes : List(Str) }

## A mounted view with its model and the cost of the last step.
TestHost(s) :: { view : View(s), model : s, live : Live(s), stats : Stats }.{

	## Mount `view` on `m`.
	start : View(s), s -> TestHost(s)
	start = |view, m| {
		(live, stats) = mount(view, m, [], [], { evals: 0, writes: 0, next: 0, each: 0, done: { evals: 0, writes: 0 } })
		fire_ranges({ view, model: m, live, stats })
	}

	model : TestHost(s) -> s
	model = |h| h.model

	## The live DOM, printed.
	html : TestHost(s) -> Str
	html = |h| print(h.live)

	## The render law: the live DOM equals a static render of the model. The static
	## render shows an await's pending part; a settled await's part is checked against
	## the static render of that part (docs/BOINK_TASK_WRITES.md 4.2, Q5).
	lawful : TestHost(s) -> Bool
	lawful = |h| law_ok(h.live, without_notes(View.render_law(h.view, h.model, [])), h.model, [])

	## The places each lazy each mounts, in document order (those in settled await parts not
	## included): the ranges of the render law (`View.render_ranged`).
	ranges : TestHost(s) -> List(View.Rows)
	ranges = |h| lazy_walk(h.live, [], [], [], Bool.False).map(|z| lazy_clamped(z.lz))

	## The awaits mounted now, in document order (those in settled parts too), as
	## "key" while the task runs and "key settled" after it settled.
	awaits : TestHost(s) -> List(Str)
	awaits = |h| awaits_of(h.live, []).map(|a| if (a.settled) "${View.undelay(a.key)} settled" else View.undelay(a.key))

	## Run the task of await number `n` (in the order of `awaits`) with `aw`, for example
	## `Await.scripted`, as a host runs a pending block's task: at once, with the key it
	## mounted with. When the task ends with a value or an error, `next!` gets the host
	## with that part mounted in place of the pending part; a task that ends `Canceled`
	## settles nothing, and `next!` is not called. Roc has no mutable cell, so the steps
	## after a settle go in `next!` (continuation passing), and `settle!` returns when the
	## task ends. `roc test` cannot run it: an `expect` cannot call an effectful function.
	settle! : TestHost(s), U64, Await, (TestHost(s) => {}) => {}
	settle! = |h, n, aw, next!|
		match awaits_of(h.live, []).get(n) {
			Ok(a) =>
				(a.start)(
					h.model,
					a.env,
					0,
					a.key,
					task_ctx(h.model, a.env, aw),
					|part| {
						(live, stats, _) = settle_in(h.live, n, part, h.model, [], [], next_stats(h.stats), 0)
						next!(fire_ranges({ view: h.view, model: h.model, live, stats }))
					},
				)
			Err(_) => crash "no await with this number"
		}

	## The task nodes mounted now that a runner may start itself: their identity (`node`), their
	## label ("name key"), their handler and the env of their block, in document order. The
	## spec runner of `Native` starts those of `View.persist` (the label "persist N": a handler
	## that sends replies only), as a host does at a mount.
	task_starts : TestHost(s) -> List({ node : U64, label : Str, act : Ctx.Act(s), env : List(U64) })
	task_starts = |h| task_subs_of(h.live, [])

	## The task nodes mounted now, in document order, as "name key" (a
	## `task` has the key "", an `effect` the name ""): which tasks this
	## model runs, and with which keys. The test host runs no task.
	tasks : TestHost(s) -> List(Str)
	tasks = |h| task_list(h.live)

	## Holes called in the last step.
	evals : TestHost(s) -> U64
	evals = |h| h.stats.evals

	## DOM writes in the last step.
	writes : TestHost(s) -> U64
	writes = |h| h.stats.writes

	## Holes called since the start, the mount included.
	total_evals : TestHost(s) -> U64
	total_evals = |h| h.stats.done.evals + h.stats.evals

	## DOM writes made since the start, the mount included.
	total_writes : TestHost(s) -> U64
	total_writes = |h| h.stats.done.writes + h.stats.writes

	## Fire pure handler number `n` (document order) with event data `ev`. The
	## count skips the handlers that take a Ctx: use `fire_on_with!` for them.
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
	## A subscription is an element with its kind as the tag ("every", "window", "key", "port", "media").
	## Its event is the kind, or the window event.
	## Only pure handlers run. A handler that takes a Ctx (for example a template
	## handler with an edit statement, such as `rows = rows.swap(0, 2)`) crashes
	## with "handler takes a Ctx: use fire_on_with!". The list modes (`remove_if`,
	## `on_list`, `on_select`) do not run.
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
		(live, stats) = refresh(h.live, next, [], [], [], Full, { old: h.model, on: Bool.True }, next_stats(h.stats))
		fire_ranges({ view: h.view, model: next, live, stats })
	}

	## The rows in view of the first lazy each at or in the first element that matches
	## `selector` (`Lazy.Shown`): on this host, which has no layout, the places it mounts.
	range : TestHost(s), Str -> Try(Lazy.Shown, [NoLazy])
	range = |h, selector| lazy_in(h, selector).map_ok(|(_, z)| lazy_shown(z.lz))

	## A spec's `scroll` step on a host with no layout: the first lazy each at or in the first
	## element that matches `selector` mounts places `[first, first + count)`, as a window move
	## (the rows that stay are not refreshed). Then its range event, if it has a handler.
	scroll : TestHost(s), Str, U64, U64 -> TestHost(s)
	scroll = |h, selector, first, rows_n|
		match lazy_in(h, selector) {
			Ok((n, z)) => fire_ranges(set_rows(h, n, { start: first, end: first + rows_n, pin: z.lz.rows.pin }))
			Err(_) => h
		}

	## The effect of `ctx.scroll_to!` (`Ctx.say!` kind 3: `a` the selector, `b` the target) on a
	## host with no layout. The place: `Index(i)` clamped to the length, `Key(k)` the place of
	## the row with that key (none: nothing). `start` then puts it first in a slice of `initial`
	## rows, `center` in the middle, `end` last; `nearest` moves the slice only when the place
	## is out of it, as little as it can.
	scroll_to : TestHost(s), Str, Str -> TestHost(s)
	scroll_to = |h, selector, target|
		match lazy_in(h, selector) {
			Ok((n, z)) =>
				match lazy_target(z, h.model, target) {
					Ok((i, align)) => {
						r = z.lz.rows
						size = z.lz.initial
						at = |from| { start: from, end: from + size, pin: r.pin }
						rows =
							if align == "center" {
								at(i.minus_saturated(size // 2))
							} else if align == "end" or (align == "nearest" and i >= r.end) {
								at((i + 1).minus_saturated(size))
							} else if align == "nearest" and i >= r.start {
								r
							} else {
								at(i)
							}
						if (rows == r) h else fire_ranges(set_rows(h, n, rows))
					}
					Err(_) => h
				}
			Err(_) => h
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

	## A mounted node, as the spec runner's DOM sees it (docs/BOINK_SPECS.md 5):
	## an element with its identity (`node`, kept while the element stays
	## mounted), tag, attributes (a boolean attribute has the value ""), style
	## properties and children; a text; or a subscription with its identity,
	## kind and argument (as `View.Sub`). `props`: the names of the holes a web
	## host also writes as DOM properties when their value changes (kinds 12
	## and 13, `runtime.js` PROP and BOOL; a flag that is off is listed too),
	## so a runner knows which writes replace what the user typed or checked.
	Node := [
		El({ node : U64, tag : Str, attrs : List((Str, Str)), props : List(Str), styles : List((Str, Str)), children : List(TestHost.Node) }),
		Text(Str),
		Sub({ node : U64, kind : Str, arg : Str }),
	]

	## The live DOM as a tree: the top nodes of the view, in document order.
	dom : TestHost(s) -> List(TestHost.Node)
	dom = |h| dom_of(h.live, Html)

	## Dispatch `event` with data `ev` at the element or subscription `node`, as
	## the web host does (`runtime.js` `onEvent`): the handlers of the element
	## and of its ancestors, nearest first, each with its own refresh, so the
	## stats are those of the last. An event that does not bubble (`focus`,
	## `blur`, `mouseenter`, `mouseleave`) reaches the element only. With no
	## handler the host is unchanged. A handler that takes a Ctx cannot run in
	## a pure step (`NeedsCtx`), and TestHost does not run the list modes
	## (`remove_if`, `on_list`, `on_select`: `NotModeled`); then nothing runs.
	dispatch : TestHost(s), U64, Str, Str -> Try(TestHost(s), [NeedsCtx, NotModeled, NoNode])
	dispatch = |h, node, event, ev|
		match TestHost.dispatch_given(h, node, event, ev, []) {
			Ok((h1, _)) => Ok(h1)
			Err(NeedsCtx(_)) => Err(NeedsCtx)
			Err(NotModeled) => Err(NotModeled)
			Err(NoNode) => Err(NoNode)
		}

	## `dispatch` that also runs the handlers that take a Ctx, with their
	## models from `given`: the model each Ctx handler gave, in the order the
	## dispatch reaches them. The first Ctx handler past `given` stops it with
	## `NeedsCtx(call)`, and nothing is applied; the caller runs `call` with a
	## Ctx (an effect) and dispatches again from the same host with its model
	## added. A pure step stays pure: the spec runner replays the step with the
	## models it got (docs/BOINK_SPECS.md 16.11). Gives the host and how many of
	## `given` it used.
	dispatch_given : TestHost(s), U64, Str, Str, List(s) -> Try((TestHost(s), U64), [NeedsCtx(TestHost.CtxCall(s)), NotModeled, NoNode])
	dispatch_given = |h, node, event, ev, given| {
		chain = elems(h.live, []).find_first(|c| node_of(c) == node) ? |_| NoNode
		bubbles = !["focus", "blur", "mouseenter", "mouseleave", "hover", "lock"].contains(event)
		hops = if (bubbles) chain.map(|e| e.node).rev() else [node]
		all = entries(h.live).keep_if(|e| e.event == event)
		groups = hops.map(|n| all.keep_if(|e| node_of(e.chain) == n)).keep_if(|g| !g.is_empty())
		if groups.any(|g| g.any(|e| is_noop(e.act))) {
			return Err(NotModeled)
		}
		var $h = h
		var $used = 0.U64
		for g in groups {
			var $m = $h.model
			for e in g {
				match e.act {
					Pure(k) => {
						$m = Out.new(k, $m, e.env, ev)
					}
					WithCtx(k) =>
						match given.get($used) {
							Ok(m2) => {
								$m = m2
								$used = $used + 1
							}
							Err(_) => return Err(NeedsCtx({ act: k, model: $m, env: e.env, event, ev, block: { path: e.path, env: e.env } }))
						}
					Noop => {}
				}
			}
			$h = refresh_all($h, $m, g)
		}
		Ok(($h, $used))
	}

	## The nearest element on the path of `node` (itself, then its ancestors) that has a
	## handler of `event` whose mode has a bit of `bits` (`Attr.On`: 32 `|prevent`, 128
	## `|capture`), and its node. The spec runner reads the static flags of a click or a
	## pointer press with it (G5, G7).
	flagged : TestHost(s), U64, Str, U16 -> Try(U64, [None])
	flagged = |h, node, event, bits| {
		chain = match elems(h.live, []).find_first(|c| node_of(c) == node) {
			Ok(c) => c
			Err(_) => return Err(None)
		}
		all = entries(h.live).keep_if(|e| e.event == event and e.flags.bitwise_and(bits) != 0)
		match chain.map(|e| e.node).rev().find_first(|n| all.any(|e| node_of(e.chain) == n)) {
			Ok(n) => Ok(n)
			Err(_) => Err(None)
		}
	}

	## A handler that takes a Ctx, reached by `dispatch_given`: call `act` with
	## `model`, `env`, depth 0, the event data `ev` and a Ctx of `block`.
	CtxCall(s) : { act : Ctx.Act(s), model : s, env : List(U64), event : Str, ev : Str, block : TestHost.Block }

	## Where a handler or task lives: the `each` items around it (each by its `each` and key),
	## and its env when it ran. A reply finds the block again by these steps, so a
	## moved item gets the reply at its new place and a removed one none (as
	## the web host).
	Block :: { path : List(Step), env : List(U64) }

	## The block of the root (`init!`, the top-level handlers).
	root : TestHost.Block
	root = { path: [], env: [] }

	## The env of `block` now. `Gone` when its item left.
	env_of : TestHost(s), TestHost.Block -> Try(List(U64), [Gone])
	env_of = |h, block| block_env(h.live, block.path, [], [])

	## What a recording Ctx saw: an effect with its reply, or a task (`Ctx.Send`,
	## with the block of the handler that sent it); or an effect without a
	## reply (`Ctx.say!`: kind, a, b). It wraps `Ctx.Send`, so a new send case
	## needs no change here.
	Sent(s) : [Sent(Ctx.Send(s), TestHost.Block), Said(U8, Str, Str)]

	## A `Call` effect (`Ctx.Effect`) by name, so a test reads `StoredGet(Local, "laps")`, not
	## `Call(70, 0, "laps", [])`. The kinds of docs/gpu/DESIGN.md 5.3: 6 the current URL,
	## 16 a digest, 70 to 79 storage (`num` 0 local, any other the session, as the web host: 70 and
	## 71 text, 72 remove, 73 keys, 74 and 75 bytes, 76 clear an area, 77 durable storage, 78 take
	## and 79 release an exclusive lock), 80 to 84 picked files (read, digest, save, release, URL). Test code: a release build does not reach it, so it costs no bytes there.
	CallOp : [
		CurrentUrl,
		Digest(Str, List(U8)),
		DigestFile(Str, U32),
		StoredGet([Local, Session], Str),
		StoredSet([Local, Session], Str, Str),
		StoredGetBytes([Local, Session], Str),
		StoredSetBytes([Local, Session], Str, List(U8)),
		StoredRemove([Local, Session], Str),
		StoredKeys([Local, Session]),
		StoredClear([Local, Session]),
		StoredDurable,
		StoredLock(Str),
		StoredUnlock(U64),
		ReadFile(U32),
		ReadRange(U32, U64, U64),
		SaveFile(Str, List(U8)),
		SaveCopy(U32, Str),
		ReleaseFile(U32),
		FileUrl(U32),
		Other(U32, U64, Str, List(U8)),
	]

	## The name of `Call(kind, num, text, bytes)`; `Other` for a kind it does not know.
	call_op : U32, U64, Str, List(U8) -> TestHost.CallOp
	call_op = |kind, num, text, bytes|
		match (kind, num) {
			(6, _) => CurrentUrl
			(16, _) => Digest(text, bytes)
			(81, _) => DigestFile(text, num.to_u32_wrap())
			(70, 0) => StoredGet(Local, text)
			(70, _) => StoredGet(Session, text)
			(71, 0) => StoredSet(Local, text, Str.from_utf8_lossy(bytes))
			(71, _) => StoredSet(Session, text, Str.from_utf8_lossy(bytes))
			(72, 0) => StoredRemove(Local, text)
			(72, _) => StoredRemove(Session, text)
			(73, 0) => StoredKeys(Local)
			(73, _) => StoredKeys(Session)
			(74, 0) => StoredGetBytes(Local, text)
			(74, _) => StoredGetBytes(Session, text)
			(75, 0) => StoredSetBytes(Local, text, bytes)
			(75, _) => StoredSetBytes(Session, text, bytes)
			(76, 0) => StoredClear(Local)
			(76, _) => StoredClear(Session)
			(77, _) => StoredDurable
			(78, _) => StoredLock(text)
			(79, _) => StoredUnlock(num)
			(80, _) =>
				match text.split_on("\t") {
					[a, b] => ReadRange(num.to_u32_wrap(), U64.from_str(a) ?? 0, U64.from_str(b) ?? 0)
					_ => ReadFile(num.to_u32_wrap())
				}
			(82, 0) => SaveFile(text, bytes)
			(82, _) => SaveCopy(num.to_u32_wrap(), text)
			(83, _) => ReleaseFile(num.to_u32_wrap())
			(84, _) => FileUrl(num.to_u32_wrap())
			_ => Other(kind, num, text, bytes)
		}

	## A Ctx for tests: each send goes to `record!`, a task's model access to
	## `access!`. The spec runner makes both from its platform's cell.
	recorder : (TestHost.Sent(s) => {}), (U32, Out.Reply(s) => (s, List(U64))), TestHost.Block -> Ctx(s)
	recorder = |record!, access!, block| {
		send!: |q| record!(Sent(q, block)),
		say!: |kind, a, b| record!(Said(kind, a, b)),
		access!: access!,
	}

	## Apply a reply (an effect's answer, a task's write or end) with the env
	## of its block now; dropped when the block is gone. All scopes refresh.
	reply : TestHost(s), Out.Reply(s), TestHost.Block -> TestHost(s)
	reply = |h, r, block|
		match TestHost.env_of(h, block) {
			Ok(env) => TestHost.write(h, |m| r(m, env, 0))
			Err(Gone) => h
		}
}

# The env of the block with item keys `want`, searched from `live` at `path` and `env`.
block_env : Live(s), List(Step), List(Step), List(U64) -> Try(List(U64), [Gone])
block_env = |live, want, path, env|
	if path == want {
		Ok(env)
	} else {
		match live {
			LText(_) | LHole(_, _) | LSub(_, _, _, _) => Err(Gone)
			LEl(_, _, _, lcs) => first_env(lcs, want, path, env)
			LShow(_, _, cur) => first_env(cur, want, path, env)
			LSwitch(_, _, _, _, lc) | LGate(_, lc) | LLazy(_, lc) | LDerive(_, lc) | LAwait(_, _, _, _, _, lc) => block_env(lc, want, path, env)
			LEach(_, ei, items, _) =>
				match want.get(path.len()) {
					Ok(Item(e, key)) if e == ei.id => {
						var $i = 0.U64
						for item in items {
							(k, li) = item
							if k == key {
								return block_env(li, want, path.append(Item(ei.id, k)), env.append(View.item_at(k, $i)))
							}
							$i = $i + 1
						}
						Err(Gone)
					}
					_ => Err(Gone)
				}
		}
	}

first_env : List(Live(s)), List(Step), List(Step), List(U64) -> Try(List(U64), [Gone])
first_env = |lives, want, path, env| {
	for live in lives {
		match block_env(live, want, path, env) {
			Ok(found) => return Ok(found)
			Err(_) => {}
		}
	}
	Err(Gone)
}

# The identity of the last element of a chain.
node_of : List(Elem) -> U64
node_of = |chain|
	match chain.last() {
		Ok(e) => e.node
		Err(_) => U64.highest
	}

# The nodes of `live` in a place of namespace `ns`. An HTML raw text element has one text, as the
# engine writes it (`View.raw_join`, docs/BOINK_SPECS.md "Raw text").
dom_of : Live(s), [Html, Svg, Math] -> List(TestHost.Node)
dom_of = |live, ns|
	match live {
		LText(t) | LHole(_, t) => [Text(t)]
		LEl(node, tag, las, lcs) => {
			(attrs, styles) = resolved(tag, las).fold(
				([], []),
				|(xs, ss), r|
					match r {
						Pair(n, v) => (xs.append((n, v)), ss)
						Bare(n) => (xs.append((n, "")), ss)
						Style(n, v) => (xs, if (View.keeps_style(n, v)) ss.append((n, v)) else ss)
					},
			)
			props = las.keep_oks(
				|a|
					match a {
						LProp(n, _, _) | LBool(n, _, _) => Ok(n)
						_ => Err(NotProp)
					},
			)
			own = View.ns_of(tag, ns)
			kids = View.kids_ns(own, tag)
			texts = lcs.keep_oks(
				|c|
					match c {
						LText(t) | LHole(_, t) => Ok(t)
						_ => Err(NoText)
					},
			)
			children =
				if own == Html and View.is_raw_text(tag) and texts.len() == lcs.len() {
					raw = View.raw_join(tag, texts, lcs.any(is_hole))
					if (raw == "") [] else [Text(raw)]
				} else {
					lcs.fold([], |acc, c| acc.concat(dom_of(c, kids)))
				}
			[El({ node, tag, attrs, props, styles, children })]
		}
		LEach(_, _, items, _) => items.fold([], |acc, (_, li)| acc.concat(dom_of(li, ns)))
		LShow(_, _, cur) => cur.fold([], |acc, c| acc.concat(dom_of(c, ns)))
		LSwitch(_, _, _, _, lc) | LGate(_, lc) | LLazy(_, lc) | LDerive(_, lc) | LAwait(_, _, _, _, _, lc) => dom_of(lc, ns)
		LSub(node, kind, arg, _) => [Sub({ node, kind, arg })]
	}

# ---- mount ----

mount_attr : Attr(s), s, List(U64), Stats -> (LAttr(s), Stats)
mount_attr = |a, model, env, st| {
	hole = { ..st, evals: st.evals + 1, writes: st.writes + 1 }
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
		# The event alone: write labels may follow it after a space (`Attr.writes`).
		On(e, m, Pure(k)) => (LOn(event_of(e), { up: m.bitwise_and(1) != 0, write: write_of(m), flags: m }, k), st)
		On(e, m, With(k)) => (LOnWith(event_of(e), m, k), st)
		RemoveIf(e, _) | OnList(e, _) | Select(e) => (LNoop(e), st)
	}
}

# The write kind of handler mode `m` (`Attr.On`).
# The event of a handler: the text before its write labels (`Attr.writes`).
event_of : Str -> Str
event_of = |e| e.split_on(" ").first() ?? e

write_of : U16 -> Write
write_of = |m| if (m.bitwise_and(3) == 3) Select else if (m.bitwise_and(4) != 0) Shape else Full

mount_list : List(View(s)), s, List(U64), List(Step), Stats -> (List(Live(s)), Stats)
mount_list = |nodes, model, env, path, st|
	nodes.fold(
		([], st),
		|(acc, s1), c| {
			(lc, s2) = mount(c, model, env, path, s1)
			(acc.append(lc), s2)
		},
	)

mount : View(s), s, List(U64), List(Step), Stats -> (Live(s), Stats)
mount = |node, model, env, path, st|
	match node {
		Text(t) => (LText(t), { ..st, writes: st.writes + 1 })
		TextOf(f) => (LHole(f, Out.str(f, model, env)), { ..st, evals: st.evals + 1, writes: st.writes + 1 })
		El(tag, attrs, cs) => {
			# As the engine: what is no name is not mounted, and its hole is not called.
			named = attrs.keep_if(
				|a|
					match a {
						Static(n, _) => View.keeps_name(n)
						Hole(k, n, _) => k == 14 or View.keeps_name(n)
						_ => Bool.True
					},
			)
			(las, st1) = named.fold(
				([], { ..st, writes: st.writes + 1, next: st.next + 1 }),
				|(acc, s1), a| {
					(la, s2) = mount_attr(a, model, env, s1)
					(acc.append(la), s2)
				},
			)
			(lcs, st2) = mount_list(cs, model, env, path, st1)
			(LEl(st.next, View.tag_of(tag), las, lcs), st2)
		}
		Each(_, _) | EachBy(_, _, _, _) => mount_marked(node, Bool.False, model, env, path, st)
		Show(f, c) => {
			st1 = { ..st, evals: st.evals + 1 }
			if Out.flag(f, model, env) {
				(lc, st2) = mount(c, model, env, path, st1)
				(LShow(f, c, [lc]), st2)
			} else {
				(LShow(f, c, []), st1)
			}
		}
		Switch(_, k, branch) => {
			key = Out.str(k, model, env)
			tmpl = branch(key)
			(lc, st1) = mount(tmpl, model, env, path, { ..st, evals: st.evals + 1 })
			(LSwitch(k, branch, [(key, tmpl)], key, lc), st1)
		}
		# An index mark (IX1, token 0 is `#`) marks the each after it.
		Keyed(label, c) if label == "\u(1)#" or label.starts_with("\u(1)# ") => mount_marked(c, Bool.True, model, env, path, st)
		# A scope (a label scope, a stored mark or any other key) is a plain scope: its child alone.
		Keyed(_, c) => mount(c, model, env, path, st)
		Gate(d, c) => {
			(lc, st1) = mount(c, model, env, path, st)
			(LGate(d, lc), st1)
		}
		Sub(kind, arg, k) => (LSub(st.next, kind, arg, k), { ..st, next: st.next + 1 })
		# An await mounts its pending part; its task runs when a test settles it (`settle!`).
		Await(k, p, t) => {
			(lc, st1) = mount(p, model, env, path, { ..st, evals: st.evals + 1 })
			(LAwait(k, p, t, Out.str(k, model, env), Err(Pending), lc), st1)
		}
		# A derive mounts its child as of the model (its first call always gives one).
		Derive(g) =>
			match g(model, env, 0) {
				Ok((c, nx)) => {
					(lc, st1) = mount(c, model, env, path, st)
					(LDerive(nx, lc), st1)
				}
				Err(_) => (LText(""), st)
			}
	}

# An `each`. `ix` (an index mark before it) goes on through a stored mark or a gate, as on the hosts.
mount_marked : View(s), Bool, s, List(U64), List(Step), Stats -> (Live(s), Stats)
mount_marked = |view, ix, model, env, path, st|
	match view {
		Each(keys, item) => mount_each(keys, item, ix, [], NoSel, model, env, path, st)
		EachBy(1, keys, _, item) => mount_each(keys, item, ix, [], AllItems, model, env, path, st)
		# Kind 3: a lazy each; its part is the carrier of its options, range handler and item.
		EachBy(3, keys, head, El(o, _, parts)) => {
			n = Lazy.numbers(o)
			item = parts.last() ?? Text("")
			on_range =
				match parts {
					[Sub(_, _, On(_, _, Pure(k))), ..] => Ok(k)
					_ => Err(None)
				}
			lz = { initial: n.initial, keys, head, on_range, rows: { start: 0, end: n.initial, pin: 0 }, len: lazy_len(head, { start: 0, end: n.initial, pin: 0 }, model, env), sent: Err(None) }
			# Flag 1: the items read outer fields (every item refreshes); flag 2: a selection, after the header.
			lsel =
				if n.flags.bitwise_and(1) != 0 {
					AllItems
				} else if n.flags.bitwise_and(2) != 0 {
					HasSel(head, lazy_sel(Out.str(head, model, env.concat([0, 0, 0]))), Bool.True)
				} else {
					NoSel
				}
			(inner, st1) = mount_each(keys, item, ix, lazy_range(lz.rows), lsel, model, env, path, { ..st, evals: st.evals + 1 })
			(LLazy(lz, inner), st1)
		}
		EachBy(_, keys, f, item) => {
			v = Out.str(f, model, env)
			mount_each(keys, item, ix, [], HasSel(f, v, Bool.False), model, env, path, { ..st, evals: st.evals + 1 })
		}
		Keyed(_, c) => mount_marked(c, ix, model, env, path, st)
		Gate(d, c) => {
			(lc, st1) = mount_marked(c, ix, model, env, path, st)
			(LGate(d, lc), st1)
		}
		_ => mount(view, model, env, path, st)
	}

# `range`: the env entries of a lazy each's range, after those of the each, for its keys hole
# only (data, not a new keys closure: each closure type compiles `mount_each` and all it calls
# again under `--specialize=yes`; it took a spec app 40 s to build in place of 3 s).
mount_each : Out.Keys(s), View(s), Bool, List(U64), LSel(s), s, List(U64), List(Step), Stats -> (Live(s), Stats)
mount_each = |keys, item, ix, range, lsel, model, env, path, st| {
	ks = Out.keys(keys, model, env.concat(range))
	id = st.each
	(items, st1) = ks.fold(
		([], { ..st, evals: st.evals + 1, each: id + 1 }),
		|(acc, s1), k| {
			(li, s2) = mount(item, model, env.append(View.item_at(k, acc.len())), path.append(Item(id, k)), s1)
			(acc.append((k, li)), s2)
		},
	)
	(LEach(keys, { id, view: item, ix, range }, items, lsel), st1)
}

# ---- refresh (update rule, 6.6) ----

# Call a hole again. Write the DOM only when the value changed.
again : Stats, Bool -> Stats
again = |st, same| { ..st, evals: st.evals + 1, writes: if (same) st.writes else st.writes + 1 }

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
		LStatic(_, _) | LOn(_, _, _) | LOnWith(_, _, _) | LNoop(_) => (a, st)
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

# `origin` is the scope path of the handler that wrote, `w` the kind of the write, `g` the gate rule.
refresh : Live(s), s, List(U64), List(Step), List(Step), Write, Gating(s), Stats -> (Live(s), Stats)
refresh = |live, model, env, path, origin, w, g, st|
	match live {
		LText(_) | LSub(_, _, _, _) => (live, st)
		LHole(f, old) => {
			v = Out.str(f, model, env)
			(LHole(f, v), again(st, v == old))
		}
		LEl(id, tag, las, lcs) => {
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
					(lc, s2) = refresh(c, model, env, path, origin, w, g, s1)
					(acc.append(lc), s2)
				},
			)
			(LEl(id, tag, las2, lcs2), st2)
		}
		LEach(keys, item, olds, lsel) => {
			# Only the item that holds the write can have changed. Other items read only their own item.
			# An item of another `each` is not hot, though its key can be the same (SE1).
			hot = match next_step(path, origin) {
				Ok(Item(e, k)) if e == item.id => Ok(k)
				_ => Err(All)
			}
			# A select write from an item of a sibling `each` can write a field of an item of
			# this list (`select={x.name}`): every item refreshes (SE1).
			sibling = match next_step(path, origin) {
				Ok(Item(e, _)) => e != item.id
				_ => Bool.False
			}
			# The old and the new selected key, when the selection changed, or all
			# items of an `each_with`. These items refresh fully. An item is matched by the key part of
			# its key (`key_part`: a lazy each gives indexed keys).
			(lsel2, fan, st0) = match lsel {
				HasSel(f, old, head) => {
					v = if (head) lazy_sel(Out.str(f, model, env.concat([0, 0, 0]))) else Out.str(f, model, env)
					(HasSel(f, v, head), if (v == old) [] else [old, v], { ..st, evals: st.evals + 1 })
				}
				AllItems => (AllItems, olds.map(|(k, _)| key_part(k)), st)
				NoSel => (NoSel, [], st)
			}
			if w == Select {
				# No keys call and no reconcile: the list did not change.
				(items, st1) = olds.fold(
					([], st0),
					|(acc, s1), (k, li)| {
						ienv = env.append(View.item_at(k, acc.len()))
						ipath = path.append(Item(item.id, k))
						if fan.contains(key_part(k)) or sibling {
							(li2, s2) = refresh(li, model, ienv, ipath, [], w, g, s1)
							(acc.append((k, li2)), s2)
						} else if hot == Ok(k) {
							(li2, s2) = refresh(li, model, ienv, ipath, origin, w, g, s1)
							(acc.append((k, li2)), s2)
						} else {
							(acc.append((k, li)), s1)
						}
					},
				)
				(LEach(keys, item, items, lsel2), st1)
			} else {
				refresh_each({ keys, item, lsel: lsel2, fan, hot, w, gate: Err(NoGate), wide: Bool.False }, olds, model, env, path, origin, g, st0)
			}
		}
		LShow(f, tmpl, cur) => {
			on = Out.flag(f, model, env)
			st1 = { ..st, evals: st.evals + 1 }
			match cur {
				[lc] if on => {
					(lc2, st2) = refresh(lc, model, env, path, origin, w, g, st1)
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
				(lc2, st2) = refresh(lc, model, env, path, origin, w, g, st1)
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
		# A changed value remounts the child; the same value refreshes it (no read sets here).
		LDerive(next, lc) =>
			match next {
				Derive(f) =>
					match f(model, env, 0) {
						Ok((c, nx)) => {
							(lc2, st1) = mount(c, model, env, path, { ..st, writes: st.writes + 1 })
							(LDerive(nx, lc2), st1)
						}
						Err(_) => {
							(lc2, st1) = refresh(lc, model, env, path, origin, w, g, st)
							(LDerive(next, lc2), st1)
						}
					}
				_ => (live, st)
			}
		# A new key frees the part (the host cancels the task) and mounts the pending part
		# again; the same key refreshes the part it shows.
		LAwait(k, p, t, old_key, part, lc) => {
			key = Out.str(k, model, env)
			st1 = { ..st, evals: st.evals + 1 }
			if key == old_key {
				(lc2, st2) = refresh(lc, model, env, path, origin, w, g, st1)
				(LAwait(k, p, t, key, part, lc2), st2)
			} else {
				(lc2, st2) = mount(p, model, env, path, { ..st1, writes: st1.writes + 1 })
				(LAwait(k, p, t, key, Err(Pending), lc2), st2)
			}
		}
		# The header gives the length (no call after a select write, which changed no list), then
		# the rows refresh as an `each` over the range.
		LLazy(lz, lc) => {
			(len, st1) = if (w == Select) (lz.len, st) else (lazy_len(lz.head, lz.rows, model, env), { ..st, evals: st.evals + 1 })
			(lc2, st2) = refresh(lc, model, env, path, origin, w, g, st1)
			(LLazy({ ..lz, len }, lc2), st2)
		}
		LGate(d, lc) =>
			if !g.on {
				(lc2, st1) = refresh(lc, model, env, path, origin, w, g, st)
				(LGate(d, lc2), st1)
			} else {
				first = d(g.old, model, env, 0, [])
				if first.is_empty() {
					# The part is equal to its old value: nothing in it changed.
					(live, st)
				} else {
					refresh_gated(d, first.len() >= 2, lc, model, env, path, origin, w, g, st)
				}
			}
	}

# A gated scope whose part changed. `wide` (two Bools from the first call: an
# `each_policy` or `each_with_eq`, whose items can change other items): the kept
# items are compared after an item write too.
refresh_gated : Out.Diff(s), Bool, Live(s), s, List(U64), List(Step), List(Step), Write, Gating(s), Stats -> (Live(s), Stats)
refresh_gated = |d, wide, lc, model, env, path, origin, w, g, st|
	match lc {
		LEach(keys, item, olds, NoSel) => {
			hot = match next_step(path, origin) {
				Ok(Item(e, k)) if e == item.id => Ok(k)
				_ => Err(All)
			}
			(lc2, st1) = refresh_each({ keys, item, lsel: NoSel, fan: [], hot, w, gate: Ok(d), wide }, olds, model, env, path, origin, g, st)
			(LGate(d, lc2), st1)
		}
		_ => {
			(lc2, st1) = refresh(lc, model, env, path, origin, w, g, st)
			(LGate(d, lc2), st1)
		}
	}

# An `each` in a refresh: hot item key (or all), selection, the selected keys that changed, and the write kind.
# `gate`: the gate of a gated list whose part changed.
EachRefresh(s) : { keys : Out.Keys(s), item : EachItem(s), lsel : LSel(s), fan : List(Str), hot : Try(Str, [All]), w : Write, gate : Try(Out.Diff(s), [NoGate]), wide : Bool }

# Keyed reconcile of an `each`, then refresh of the items the rule selects.
refresh_each : EachRefresh(s), List((Str, Live(s))), s, List(U64), List(Step), List(Step), Gating(s), Stats -> (Live(s), Stats)
refresh_each = |e, olds, model, env, path, origin, g, st| {
	ks = Out.keys(e.keys, model, env.concat(e.item.range))
	old_at = olds.fold({ d: Dict.empty(), i: 0 }, |acc, (k, _)| { d: acc.d.insert(k, acc.i), i: acc.i + 1 }).d
	# A gated list after a write from outside its items: which kept items
	# changed. After an item write the other items cannot have changed (4.6).
	gate_mask = match e.gate {
		Ok(d) if e.hot == Err(All) or e.wide => Ok(d(g.old, model, env, 0, ks.map(|k| old_at.get(k) ?? U64.highest)))
		_ => Err(NoGate)
	}
	changed = |n|
		match gate_mask {
			Ok(bits) => bits.get(n) ?? Bool.True
			Err(_) => Bool.True
		}
	new_set = ks.fold(Dict.empty(), |d, k| d.insert(k, {}))
	removed = olds.keep_if(|(k, _)| new_set.get(k).is_err()).len()
	(items, kept, st1) = ks.fold(
		([], [], { ..st, evals: st.evals + 1 }),
		|(acc, ks1, s1), k| {
			ienv = env.append(View.item_at(k, acc.len()))
			ipath = path.append(Item(e.item.id, k))
			match old_at.get(k) {
				Ok(oi) => {
					li = match olds.get(oi) {
						Ok((_, x)) => x
						Err(_) => crash "bad old index"
					}
					# A moved item reads with a new env: gates in it do not apply.
					ig = if (oi == acc.len()) g else { ..g, on: Bool.False }
					# Its env index changed (an indexed key keeps its index) under an index mark
					# (IX1): its index holes are stale. As on a host without read sets, the item
					# refreshes as after a full write.
					moved = e.item.ix and View.item_at(k, oi) != View.item_at(k, acc.len())
					iw = if (moved) Full else e.w
					if e.fan.contains(key_part(k)) {
						(li2, s2) = refresh(li, model, ienv, ipath, [], iw, ig, s1)
						(acc.append((k, li2)), ks1.append(oi), s2)
					} else if e.hot == Ok(k) or ((e.hot == Err(All) or e.wide) and e.w != Shape and changed(acc.len())) {
						(li2, s2) = refresh(li, model, ienv, ipath, origin, iw, ig, s1)
						(acc.append((k, li2)), ks1.append(oi), s2)
					} else if moved {
						(li2, s2) = refresh(li, model, ienv, ipath, [], Full, ig, s1)
						(acc.append((k, li2)), ks1.append(oi), s2)
					} else {
						# A shape write or a gate skips the item.
						(acc.append((k, li)), ks1.append(oi), s1)
					}
				}
				Err(_) => {
					(li, s2) = mount(e.item.view, model, ienv, ipath, s1)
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
			if (pos == tails.len()) tails.append(x) else tails.set(pos, x) ?? tails
		},
	).len()

lower_bound : List(U64), U64, U64, U64 -> U64
lower_bound = |tails, x, lo, hi|
	if lo >= hi {
		lo
	} else {
		mid = lo + (hi - lo) // 2
		if ((tails.get(mid) ?? 0) < x) lower_bound(tails, x, mid + 1, hi) else lower_bound(tails, x, lo, mid)
	}

# ---- the live DOM, printed ----

resolved : Str, List(LAttr(s)) -> List([Pair(Str, Str), Bare(Str), Style(Str, Str)])
resolved = |tag, las|
	las.keep_oks(
		|a|
			match a {
				LStatic(n, v) | LDyn(n, _, v) | LProp(n, _, v) => if (View.refuses(tag, n, v)) Err(Off) else Ok(Pair(n, v))
				LBool(n, _, b) => if (b and !View.refuses(tag, n, "")) Ok(Bare(n)) else Err(Off)
				LStyle(n, _, v) => Ok(Style(n, v))
				LOn(_, _, _) | LOnWith(_, _, _) | LNoop(_) => Err(Off)
			},
	)

print : Live(s) -> Str
print = |live| printed(live, Bool.False)

# The live DOM. `law`: an await's part is between the bytes 2 and 3, and a settled
# part is byte 5 (`law_ok` checks it against its own static render).
printed : Live(s), Bool -> Str
printed = |live, law| printed_in(live, law, Html, NoPick)

# `printed` in a place of namespace `ns`: an HTML void element has no children, and the text
# of an HTML raw text element is as it is, without a text that would end it; form fields are
# in their page form, `chosen` the value of the select an option is in (`View.render`).
printed_in : Live(s), Bool, [Html, Svg, Math], [NoPick, Pick(Str)] -> Str
printed_in = |live, law, ns, chosen|
	match live {
		LText(t) | LHole(_, t) => View.escape_text(t)
		LEl(_, tag, las, lcs) => {
			own = View.ns_of(tag, ns)
			kids = View.kids_ns(own, tag)
			raw = own == Html and View.is_raw_text(tag)
			field = if (own == Html) View.page_field(tag, resolved(tag, las)) else { attrs: resolved(tag, las), text: NoText, pick: NoPick }
			kid_pick = if (tag == "optgroup") chosen else field.pick
			inner =
				match field.text {
					Text(t) => t
					NoText =>
						if View.is_void_in(own, tag) {
							""
						} else if raw {
							View.raw_join(
								tag,
								lcs.map(
									|c|
										match c {
											LText(t) | LHole(_, t) => t
											_ => printed_in(c, law, kids, NoPick)
										},
								),
								lcs.any(is_hole),
							)
						} else {
							lcs.fold("", |acc, c| Str.concat(acc, printed_in(c, law, kids, kid_pick)))
						}
				}
			rattrs = if (tag == "option") View.option_attrs(field.attrs, chosen, |_| plain_text(lcs)) else field.attrs
			"${View.open_tag(tag, rattrs)}${inner}${View.close_in(own, tag)}"
		}
		LEach(_, _, items, _) => items.fold("", |acc, (_, li)| Str.concat(acc, printed_in(li, law, ns, chosen)))
		LShow(_, _, cur) => cur.fold("", |acc, c| Str.concat(acc, printed_in(c, law, ns, chosen)))
		LSwitch(_, _, _, _, lc) | LGate(_, lc) | LLazy(_, lc) | LDerive(_, lc) => printed_in(lc, law, ns, chosen)
		LAwait(_, _, _, _, part, lc) =>
			if !law {
				printed_in(lc, law, ns, chosen)
			} else {
				match part {
					Ok(_) => "\u(2)\u(5)\u(3)"
					Err(Pending) => "\u(2)${printed_in(lc, law, ns, chosen)}\u(3)"
				}
			}
		LSub(_, _, _, _) => ""
	}

is_hole : Live(s) -> Bool
is_hole = |live|
	match live {
		LHole(_, _) => Bool.True
		_ => Bool.False
	}

# The text of an option's live children: its value when it has no `value` attribute.
plain_text : List(Live(s)) -> Str
plain_text = |lcs|
	lcs.fold(
		"",
		|acc, c|
			match c {
				LText(t) | LHole(_, t) => Str.concat(acc, t)
				LEl(_, _, _, inner) => Str.concat(acc, plain_text(inner))
				_ => acc
			},
	)

# ---- awaits ----

# The render law of `live` against `stat`, the static render of its view at `env` with
# await parts marked: the live DOM with each settled part as byte 5 equals `stat` with
# the same parts masked, and each settled part's live DOM equals its own static render.
law_ok : Live(s), Str, s, List(U64) -> Bool
law_ok = |live, stat, model, env| {
	outer = awaits_of(live, env).keep_if(|a| a.outer)
	# The rows of the lazy eaches first: an await in a row that is not mounted is not in `outer`.
	page = printed(live, Bool.True) == mask(View.ranged(stat, lazy_ranges(live)), outer.map(|a| a.settled))
	page and settled_parts(live, env).all(|(part, lc, e)| law_ok(lc, View.render_law(part, model, e), model, e))
}

# The static render with the await parts that settled (`settled`, by await in
# document order) replaced by byte 5. An await in a masked part has no entry.
mask : Str, List(Bool) -> Str
mask = |stat, settled| {
	var $out = []
	var $k = 0
	# The depth inside a masked part (0: not in one).
	var $skip = 0
	for b in stat.to_utf8() {
		if $skip > 0 {
			if b == 2 {
				$skip = $skip + 1
			} else if b == 3 {
				$skip = $skip - 1
				if $skip == 0 {
					$out = $out.append(3)
				}
			}
		} else if b == 2 {
			$out = $out.append(2)
			if settled.get($k) ?? Bool.False {
				$out = $out.append(5)
				$skip = 1
			}
			$k = $k + 1
		} else {
			$out = $out.append(b)
		}
	}
	Str.from_utf8_lossy($out)
}

# A mounted await, as `awaits` lists it. `outer`: not in a settled part.
Found(s) : { key : Str, start : Start(s), env : List(U64), settled : Bool, outer : Bool }

# The awaits of `live` in document order, those in settled parts too.
awaits_of : Live(s), List(U64) -> List(Found(s))
awaits_of = |live, env|
	match live {
		LText(_) | LHole(_, _) | LSub(_, _, _, _) => []
		LEl(_, _, _, lcs) => lcs.fold([], |acc, c| acc.concat(awaits_of(c, env)))
		LEach(_, _, items, _) => items.fold_with_index([], |acc, (k, li), i| acc.concat(awaits_of(li, env.append(View.item_at(k, i)))))
		LShow(_, _, cur) => cur.fold([], |acc, c| acc.concat(awaits_of(c, env)))
		LSwitch(_, _, _, _, lc) | LGate(_, lc) | LLazy(_, lc) | LDerive(_, lc) => awaits_of(lc, env)
		LAwait(_, _, t, key, part, lc) => {
			settled = part.is_ok()
			inner = awaits_of(lc, env).map(|a| if (settled) { ..a, outer: Bool.False } else a)
			[{ key, start: t, env, settled, outer: Bool.True }].concat(inner)
		}
	}

# The settled parts of `live` that are in no settled part, with their live DOM and env.
settled_parts : Live(s), List(U64) -> List((View(s), Live(s), List(U64)))
settled_parts = |live, env|
	match live {
		LText(_) | LHole(_, _) | LSub(_, _, _, _) => []
		LEl(_, _, _, lcs) => lcs.fold([], |acc, c| acc.concat(settled_parts(c, env)))
		LEach(_, _, items, _) => items.fold_with_index([], |acc, (k, li), i| acc.concat(settled_parts(li, env.append(View.item_at(k, i)))))
		LShow(_, _, cur) => cur.fold([], |acc, c| acc.concat(settled_parts(c, env)))
		LSwitch(_, _, _, _, lc) | LGate(_, lc) | LLazy(_, lc) | LDerive(_, lc) => settled_parts(lc, env)
		LAwait(_, _, _, _, part, lc) =>
			match part {
				Ok(p) => [(p, lc, env)]
				Err(Pending) => settled_parts(lc, env)
			}
	}

# Await number `n` of `live` (document order, `i` the awaits before `live`) with `part`
# mounted in place of what it shows. Gives the live tree, the stats and the awaits seen.
settle_in : Live(s), U64, View(s), s, List(U64), List(Step), Stats, U64 -> (Live(s), Stats, U64)
settle_in = |live, n, part, model, env, path, st, i|
	if i > n {
		(live, st, i)
	} else {
		match live {
			LText(_) | LHole(_, _) | LSub(_, _, _, _) => (live, st, i)
			LEl(id, tag, las, lcs) => {
				(lcs2, st1, i1) = settle_list(lcs, n, part, model, env, path, st, i)
				(LEl(id, tag, las, lcs2), st1, i1)
			}
			LEach(keys, item, items, sel) => {
				(items2, st1, i1, _) = items.fold(
					([], st, i, 0),
					|(acc, s1, j, x), (k, li)| {
						(li2, s2, j2) = settle_in(li, n, part, model, env.append(View.item_at(k, x)), path.append(Item(item.id, k)), s1, j)
						(acc.append((k, li2)), s2, j2, x + 1)
					},
				)
				(LEach(keys, item, items2, sel), st1, i1)
			}
			LShow(f, tmpl, cur) => {
				(cur2, st1, i1) = settle_list(cur, n, part, model, env, path, st, i)
				(LShow(f, tmpl, cur2), st1, i1)
			}
			LSwitch(k, br, cache, key, lc) => {
				(lc2, st1, i1) = settle_in(lc, n, part, model, env, path, st, i)
				(LSwitch(k, br, cache, key, lc2), st1, i1)
			}
			LGate(d, lc) => {
				(lc2, st1, i1) = settle_in(lc, n, part, model, env, path, st, i)
				(LGate(d, lc2), st1, i1)
			}
			LLazy(lz, lc) => {
				(lc2, st1, i1) = settle_in(lc, n, part, model, env, path, st, i)
				(LLazy(lz, lc2), st1, i1)
			}
			LDerive(nx, lc) => {
				(lc2, st1, i1) = settle_in(lc, n, part, model, env, path, st, i)
				(LDerive(nx, lc2), st1, i1)
			}
			LAwait(k, p, t, key, old, lc) =>
				if i == n {
					(lc2, st1) = mount(part, model, env, path, { ..st, writes: st.writes + 1 })
					(LAwait(k, p, t, key, Ok(part), lc2), st1, i + 1)
				} else {
					(lc2, st1, i1) = settle_in(lc, n, part, model, env, path, st, i + 1)
					(LAwait(k, p, t, key, old, lc2), st1, i1)
				}
		}
	}

settle_list : List(Live(s)), U64, View(s), s, List(U64), List(Step), Stats, U64 -> (List(Live(s)), Stats, U64)
settle_list = |lives, n, part, model, env, path, st, i|
	lives.fold(
		([], st, i),
		|(acc, s1, j), c| {
			(c2, s2, j2) = settle_in(c, n, part, model, env, path, s1, j)
			(acc.append(c2), s2, j2)
		},
	)

# The Ctx of an await's block in `settle!`: `send!` runs a task at once with `aw` and
# drops its end write (an await task writes nothing); effects with a reply and the
# effects without one do nothing; reads see the model and the env of the block.
task_ctx : s, List(U64), Await -> Ctx(s)
task_ctx = |model, env, aw| {
	send!: |q|
		match q {
			Task(g) => {
				_ = g(aw)
				{}
			}
			Reply(_, _) => {}
		},
	say!: |_, _, _| {},
	access!: |_, _| (model, env),
}

# The task nodes of `live` with a handler that has a Ctx, in document order, with their env.
task_subs_of : Live(s), List(U64) -> List({ node : U64, label : Str, act : Ctx.Act(s), env : List(U64) })
task_subs_of = |live, env|
	match live {
		LSub(node, "task", label, On(_, _, With(act))) => [{ node, label, act, env }]
		LText(_) | LHole(_, _) | LSub(_, _, _, _) => []
		LEl(_, _, _, lcs) => lcs.fold([], |acc, c| acc.concat(task_subs_of(c, env)))
		LEach(_, _, items, _) => items.fold_with_index([], |acc, (k, li), i| acc.concat(task_subs_of(li, env.append(View.item_at(k, i)))))
		LShow(_, _, cur) => cur.fold([], |acc, c| acc.concat(task_subs_of(c, env)))
		LSwitch(_, _, _, _, lc) | LGate(_, lc) | LLazy(_, lc) | LDerive(_, lc) | LAwait(_, _, _, _, _, lc) => task_subs_of(lc, env)
	}

task_list : Live(s) -> List(Str)
task_list = |live|
	match live {
		LSub(_, "task", label, _) => [label]
		LText(_) | LHole(_, _) | LSub(_, _, _, _) => []
		# A keyed task node: one template for all keys, so its node's name has no key: " "
		# (`View.effect`) or "" (an unnamed `<boink:effect key>`, EF3); it shows the key it
		# runs with, as "name key".
		LSwitch(_, _, _, key, LSub(_, "task", " ", _)) | LSwitch(_, _, _, key, LSub(_, "task", "", _)) => [" ${key}"]
		LEl(_, _, _, lcs) => lcs.fold([], |acc, c| acc.concat(task_list(c)))
		LEach(_, _, items, _) => items.fold([], |acc, (_, li)| acc.concat(task_list(li)))
		LShow(_, _, cur) => cur.fold([], |acc, c| acc.concat(task_list(c)))
		LSwitch(_, _, _, _, lc) | LGate(_, lc) | LLazy(_, lc) | LDerive(_, lc) | LAwait(_, _, _, _, _, lc) => task_list(lc)
	}

# ---- handlers and selectors ----

Act(s) : [Pure(Out.Fn(s)), WithCtx(Ctx.Act(s)), Noop]

# A mounted handler: its element (number and ancestor chain), event, env, origin scope path, and the kind of its write.
Entry(s) : { elem : U64, chain : List(Elem), event : Str, env : List(U64), path : List(Step), write : Write, flags : U16, act : Act(s) }

is_noop : Act(s) -> Bool
is_noop = |act|
	match act {
		Noop => Bool.True
		_ => Bool.False
	}

is_pure : Act(s) -> Bool
is_pure = |act|
	match act {
		Pure(_) => Bool.True
		_ => Bool.False
	}

elem_of : U64, Str, List(LAttr(s)) -> Elem
elem_of = |node, tag, las|
	resolved(tag, las).fold(
		{ node, tag, id: "", classes: [] },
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
		LEl(node, tag, las, lcs) => {
			me = chain.append(elem_of(node, tag, las))
			own = las.keep_oks(
				|a|
					match a {
						# An `up` write is the list around the item: the origin is the scope of the list.
						LOn(e, o, k) => Ok({ elem: acc.n, chain: me, event: e, env, path: if (o.up) list_path(path) else path, write: o.write, flags: o.flags, act: Pure(k) })
						LOnWith(e, m, k) => Ok({ elem: acc.n, chain: me, event: e, env, path, write: Full, flags: m, act: WithCtx(k) })
						LNoop(e) => Ok({ elem: acc.n, chain: me, event: e, env, path, write: Full, flags: 0, act: Noop })
						_ => Err(NotHandler)
					},
			)
			lcs.fold({ n: acc.n + 1, out: acc.out.concat(own) }, |a2, c| walk(c, env, path, me, a2))
		}
		LEach(_, ei, items, _) =>
			items.fold({ w: acc, i: 0 }, |st, (k, li)| { w: walk(li, env.append(View.item_at(k, st.i)), path.append(Item(ei.id, k)), chain, st.w), i: st.i + 1 }).w
		LShow(_, _, cur) => cur.fold(acc, |a2, c| walk(c, env, path, chain, a2))
		LSwitch(_, _, _, _, lc) | LGate(_, lc) | LLazy(_, lc) | LDerive(_, lc) | LAwait(_, _, _, _, _, lc) => walk(lc, env, path, chain, acc)
		LSub(node, kind, arg, a) => {
			event = if (kind == "window") arg else kind
			me = chain.append({ node, tag: kind, id: "", classes: [] })
			act = match a {
				On(_, _, Pure(k)) => Pure(k)
				On(_, _, With(k)) => WithCtx(k)
				_ => Noop
			}
			{ n: acc.n + 1, out: acc.out.append({ elem: acc.n, chain: me, event, env, path, write: Full, flags: 0, act }) }
		}
	}

# Ancestor chains of all elements, in document order.
elems : Live(s), List(Elem) -> List(List(Elem))
elems = |live, chain|
	match live {
		LText(_) | LHole(_, _) => []
		LEl(node, tag, las, lcs) => {
			me = chain.append(elem_of(node, tag, las))
			lcs.fold([me], |acc, c| acc.concat(elems(c, me)))
		}
		LEach(_, _, items, _) => items.fold([], |acc, (_, li)| acc.concat(elems(li, chain)))
		LShow(_, _, cur) => cur.fold([], |acc, c| acc.concat(elems(c, chain)))
		LSwitch(_, _, _, _, lc) | LGate(_, lc) | LLazy(_, lc) | LDerive(_, lc) | LAwait(_, _, _, _, _, lc) => elems(lc, chain)
		LSub(node, kind, _, _) => [chain.append({ node, tag: kind, id: "", classes: [] })]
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
			Item(_, _) => Bool.True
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
	ids = found.fold([], |acc, e| if (acc.contains(e.elem)) acc else acc.append(e.elem))
	match ids.get(nth) {
		Ok(id) => found.keep_if(|e| e.elem == id)
		Err(_) => crash "no element matches the selector: ${selector} ${event}"
	}
}

# Run the pure handlers of one element, then refresh from its scope. A handler that takes
# a Ctx cannot run in a pure step: it stops the test, so that its write is not lost
# without a word. The list modes (`Noop`) do not run.
apply : TestHost(s), List(Entry(s)), Str -> TestHost(s)
apply = |h, es, ev| fire_ranges(apply_plain(h, es, ev))

# The update of `apply` without the range events: the handlers, then the refresh. A range
# event goes through it too (`fire_ranges`), as an entry of its range handler.
apply_plain : TestHost(s), List(Entry(s)), Str -> TestHost(s)
apply_plain = |h, es, ev| {
	next = es.fold(
		h.model,
		|m, e|
			match e.act {
				Pure(k) => Out.new(k, m, e.env, ev)
				WithCtx(_) => crash "handler takes a Ctx: use fire_on_with!"
				Noop => m
			},
	)
	refresh_plain(h, next, es)
}

# The counters of a new update: this one's go to `done`.
next_stats : Stats -> Stats
next_stats = |st| { evals: 0, writes: 0, next: st.next, each: st.each, done: { evals: st.done.evals + st.evals, writes: st.done.writes + st.writes } }

# A step's refresh, then the range events it made due (`fire_ranges`).
refresh_all : TestHost(s), s, List(Entry(s)) -> TestHost(s)
refresh_all = |h, model, es| fire_ranges(refresh_plain(h, model, es))

refresh_plain : TestHost(s), s, List(Entry(s)) -> TestHost(s)
refresh_plain = |h, model, es| {
	# The shortest path: an `on_list` handler writes the scope of its list.
	origin = match es.first() {
		Ok(e) => es.fold(e.path, |p, e2| if (e2.path.len() < p.len()) e2.path else p)
		Err(_) => []
	}
	# Select (shape) only when all handlers are selects (shape) and write at the same scope.
	same = |w| es.all(|e| e.write == w and e.path == origin)
	w = if (same(Select)) Select else if (same(Shape)) Shape else Full
	(live, stats) = refresh(h.live, model, [], [], origin, w, { old: h.model, on: w == Full }, next_stats(h.stats))
	{ view: h.view, model, live, stats }
}

# Task nodes: which tasks a model runs, and their keys after a write.
expect {
	view : View({ q : Str, on : Bool })
	view = View.el("div", [], [View.effect(|m| m.q, |_, _| Ok({})), View.show(|m| m.on, View.task("sock", |_| Ok({})))])
	h = TestHost.start(view, { q: "a", on: Bool.True })
	h2 = h.write(|m| { ..m, q: "b", on: Bool.False })
	h.tasks() == [" a", "sock "] and h2.tasks() == [" b"] and h2.lawful()
}

# An unnamed `<boink:effect key>` (EF3): its task node is "" in a switch of kind 2, and it lists its key too.
expect {
	view : View({ q : Str })
	view = View.el("div", [], [Switch(2, View.str_fn(|m| m.q), |_| Sub("task", "", On("task", 0, Pure(|m, _, _, _| m))))])
	h = TestHost.start(view, { q: "a" })
	h.tasks() == [" a"] and h.write(|_| { q: "b" }).tasks() == [" b"]
}

# A `Keyed` that is no label scope is a plain scope (C1): a write in scope "a" refreshes scope "b".
expect {
	inc : Attr({ n : U64 })
	inc = On("click", 0, Pure(|m, _, _, _| { n: m.n + 1 }))
	view : View({ n : U64 })
	view = View.el("div", [], [Keyed("a", View.el("button", [inc], [])), Keyed("b", View.el("p", [], [View.text_of(|m| m.n.to_str())]))])
	h = TestHost.start(view, { n: 0 }).fire_on("button", 0, "click", "")
	h.html() == "<div><button></button><p>1</p></div>" and h.lawful()
}

# A shape write that shifts the kept items (TH1, F3 case b). The each has the index mark
# (TX1, as boink gives it when a hole reads `{i}`): a kept item whose index changed
# refreshes, so its index hole shows the new index. Calls: keys, 2 holes of "b", 2 of "c".
expect {
	cut : Attr({ rows : List(Str) })
	cut = On("click", 4, Pure(|m, _, _, _| { rows: m.rows.drop_first(1) }))
	row : View({ rows : List(Str) })
	row = View.el("i", [], [TextOf(|_, env, _| (env.last() ?? 99).to_str()), TextOf(|m, env, _| m.rows.get(env.last() ?? 99) ?? "?")])
	view : View({ rows : List(Str) })
	view = View.el("div", [], [View.el("button", [cut], []), Keyed("\u(1)# /rows#", Keyed("\u(1)=", Each(|m, _, _| m.rows, row)))])
	h = TestHost.start(view, { rows: ["a", "b", "c"] }).fire_on("button", 0, "click", "")
	h.html() == "<div><button></button><i>0b</i><i>1c</i></div>" and h.lawful() and h.evals() == 5
}

# TX1: with no index mark, a shape write that shifts the kept items does not refresh them,
# as on the hosts. An item with no index hole stays right: the keys call only. An item with
# an index hole and no mark keeps its old index, and the render law tells it.
expect {
	cut : Attr({ rows : List(Str) })
	cut = On("click", 4, Pure(|m, _, _, _| { rows: m.rows.drop_first(1) }))
	letter : View({ rows : List(Str) })
	letter = TextOf(|m, env, _| m.rows.get(env.last() ?? 99) ?? "?")
	plain = View.el("i", [], [letter])
	indexed = View.el("i", [], [TextOf(|_, env, _| (env.last() ?? 99).to_str()), letter])
	view = |row| View.el("div", [], [View.el("button", [cut], []), Each(|m, _, _| m.rows, row)])
	h = TestHost.start(view(plain), { rows: ["a", "b", "c"] }).fire_on("button", 0, "click", "")
	stale = TestHost.start(view(indexed), { rows: ["a", "b", "c"] }).fire_on("button", 0, "click", "")
	h.html() == "<div><button></button><i>b</i><i>c</i></div>" and h.lawful() and h.evals() == 1 and stale.html() == "<div><button></button><i>1b</i><i>2c</i></div>" and !stale.lawful()
}

# TX1: an inner item reads the index of the outer each (`# ^`). A moved outer item
# refreshes as after a full write, so its inner items refresh too. Calls: outer keys,
# then inner keys and the inner hole of "b" and of "c".
expect {
	cut : Attr({ rows : List(Str) })
	cut = On("click", 4, Pure(|m, _, _, _| { rows: m.rows.drop_first(1) }))
	inner : View({ rows : List(Str) })
	inner = Keyed("\u(1)# ^", Keyed("\u(1)=", Each(|_, _, _| ["x"], View.el("i", [], [TextOf(|_, env, _| (env.first() ?? 99).to_str())]))))
	view : View({ rows : List(Str) })
	view = View.el("div", [], [View.el("button", [cut], []), Keyed("\u(1)# /rows#", Keyed("\u(1)=", Each(|m, _, _| m.rows, View.el("p", [], [inner]))))])
	h = TestHost.start(view, { rows: ["a", "b", "c"] }).fire_on("button", 0, "click", "")
	h.html() == "<div><button></button><p><i>0</i></p><p><i>1</i></p></div>" and h.lawful() and h.evals() == 5
}

# A derive of the count of `n` digits, as `View.computed` makes it; its child
# shows the value.
test_derive : Try(U64, [None]) -> View({ n : U64 })
test_derive = |old|
	Derive(
		|m, _, _| {
			v = m.n.to_str().count_utf8_bytes()
			if (old == Ok(v)) Err(Same) else Ok((View.el("b", [], [View.text(v.to_str())]), test_derive(Ok(v))))
		},
	)

# A derive runs from nothing at mount and after each write: the same value keeps its
# child (no write), a changed one remounts it. The render law holds.
expect {
	inc : Attr({ n : U64 })
	inc = On("click", 0, Pure(|m, _, _, _| { n: m.n + 5 }))
	view : View({ n : U64 })
	view = View.el("div", [], [View.el("button", [inc], []), test_derive(Err(None))])
	h0 = TestHost.start(view, { n: 0 })
	h1 = h0.fire_on("button", 0, "click", "")
	h2 = h1.fire_on("button", 0, "click", "")
	h0.html() == "<div><button></button><b>1</b></div>" and h1.html() == h0.html() and h1.writes() == 0 and h2.html() == "<div><button></button><b>2</b></div>" and h2.writes() > 0 and h2.lawful()
}

# A handler with a Ctx stops `dispatch_given` until its model is given; its
# block finds its item again after a keyed move, and is gone once the item left.
expect {
	go : Attr({ keys : List(Str), n : U64 })
	go = On("click", 0, With(|m, _, _, _, _| { ..m, n: m.n + 10 }))
	view : View({ keys : List(Str), n : U64 })
	view = View.el("div", [], [Each(|m, _, _| m.keys, View.el("button", [go], [])), View.text_of(|m| m.n.to_str())])
	h = TestHost.start(view, { keys: ["a", "b"], n: 0 })
	buttons = elems(h.live, []).keep_if(|c| c.last().map_ok(|e| e.tag) == Ok("button"))
	b = buttons.get(1).map_ok(node_of) ?? 0
	bump = |m, _, _| { ..m, n: m.n + 1 }
	match TestHost.dispatch_given(h, b, "click", "", []) {
		Err(NeedsCtx(call)) =>
			match TestHost.dispatch_given(h, b, "click", "", [{ ..call.model, n: 5 }]) {
				Ok((h1, 1)) => {
					moved = h1.write(|m| { ..m, keys: ["b"] })
					gone = h1.write(|m| { ..m, keys: ["a"] })
					call.model.n == 0 and call.event == "click" and h1.model().n == 5 and h1.lawful() and TestHost.env_of(moved, call.block) == Ok([View.item_at("b", 0)]) and TestHost.env_of(gone, call.block) == Err(Gone) and TestHost.reply(moved, bump, call.block).model().n == 6 and TestHost.reply(gone, bump, call.block).model().n == 5
				}
				_ => Bool.False
			}
		_ => Bool.False
	}
}

# `call_op` names the `Call` effects a recording Ctx sees: `digest!` and `current_url!`
# send kinds 16 and 6; a storage get of the design table reads as `StoredGet`; any
# `num` but 0 is the session area, as on the web host.
expect {
	digest = TestHost.call_op(16, 0, "SHA-256", [1, 2])
	url = TestHost.call_op(6, 0, "", [])
	get = TestHost.call_op(70, 0, "laps", [])
	set = TestHost.call_op(71, 1, "tab", "x".to_utf8())
	other = TestHost.call_op(99, 3, "t", [])
	session = [TestHost.call_op(70, 2, "k", []), TestHost.call_op(72, 5, "k", []), TestHost.call_op(73, 9, "", [])]
	bytes = [TestHost.call_op(74, 0, "b", []), TestHost.call_op(75, 1, "b", [1]), TestHost.call_op(76, 1, "", []), TestHost.call_op(77, 0, "", []), TestHost.call_op(78, 0, "l", []), TestHost.call_op(79, 4, "", [])]
	files = [TestHost.call_op(80, 3, "", []), TestHost.call_op(80, 3, "0\t64", []), TestHost.call_op(82, 0, "a.txt", [1]), TestHost.call_op(82, 3, "b", []), TestHost.call_op(83, 3, "", []), TestHost.call_op(84, 3, "", [])]
	digest == Digest("SHA-256", [1, 2]) and url == CurrentUrl and get == StoredGet(Local, "laps") and set == StoredSet(Session, "tab", "x") and other == Other(99, 3, "t", []) and session == [StoredGet(Session, "k"), StoredRemove(Session, "k"), StoredKeys(Session)] and bytes == [StoredGetBytes(Local, "b"), StoredSetBytes(Session, "b", [1]), StoredClear(Session), StoredDurable, StoredLock("l"), StoredUnlock(4)] and files == [ReadFile(3), ReadRange(3, 0, 64), SaveFile("a.txt", [1]), SaveCopy(3, "b"), ReleaseFile(3), FileUrl(3)]
}

# The render law without the notes of a form (the bytes 6 to 7, which the check host takes out).
without_notes : Str -> Str
without_notes = |page|
	match page.split_on("\u(6)") {
		[] => page
		[first, .. as rest] => rest.fold(first, |acc, part| Str.concat(acc, part.split_on("\u(7)").drop_first(1).fold("", |a, b| if (a == "") b else "${a}\u(7)${b}")))
	}

# ---- lazy eaches (WN) ----

# The length the header hole of a lazy each gives at `rows`.
lazy_len : Out.Text(s), View.Rows, s, List(U64) -> U64
lazy_len = |head, rows, model, env| U64.from_str(head(model, env.concat([rows.start, rows.end, rows.pin]), 0).split_on(" ").first() ?? "") ?? 0

# The keys hole of a lazy each at `rows`: the env entries of the range after those of the each.
lazy_range : View.Rows -> List(U64)
lazy_range = |rows| [rows.start, rows.end, rows.pin]

# The selected key of a lazy each with a selection: the header after its edge and pin keys.
lazy_sel : Str -> Str
lazy_sel = |h| {
	ws = h.split_on(" ")
	n = |i|
		match ws.get(i) {
			Ok(w) => U64.from_str(w) ?? 0
			Err(_) => 0
		}
	skip = ws.take_first(4).fold(0, |acc, w| acc + w.count_utf8_bytes() + 1) + n(1) + n(2) + n(3) + 3
	Str.from_utf8_lossy(h.to_utf8().drop_first(skip))
}

# The places a lazy each mounts: its rows clamped to its length.
lazy_clamped : LazyLive(s) -> View.Rows
lazy_clamped = |lz| {
	end = U64.min(lz.rows.end, lz.len)
	{ start: U64.min(lz.rows.start, end), end, pin: if (lz.rows.pin > 0 and lz.rows.pin <= lz.len) lz.rows.pin else 0 }
}

lazy_shown : LazyLive(s) -> Lazy.Shown
lazy_shown = |lz| {
	r = lazy_clamped(lz)
	{ start: r.start, end: r.end, len: lz.len, pinned: if (r.pin > 0) Ok(r.pin - 1) else Err(None) }
}

# A mounted lazy each: its state, env, scope path and the elements around it.
LazyAt(s) : { lz : LazyLive(s), env : List(U64), path : List(Step), nodes : List(U64) }

# The lazy eaches of `live` in document order (a lazy each before those in its rows). `all`:
# also those in settled await parts.
lazy_walk : Live(s), List(U64), List(Step), List(U64), Bool -> List(LazyAt(s))
lazy_walk = |live, env, path, nodes, all|
	match live {
		LText(_) | LHole(_, _) | LSub(_, _, _, _) => []
		LEl(node, _, _, lcs) => lcs.fold([], |acc, c| acc.concat(lazy_walk(c, env, path, nodes.append(node), all)))
		LEach(_, ei, items, _) => items.fold_with_index([], |acc, (k, li), i| acc.concat(lazy_walk(li, env.append(View.item_at(k, i)), path.append(Item(ei.id, k)), nodes, all)))
		LShow(_, _, cur) => cur.fold([], |acc, c| acc.concat(lazy_walk(c, env, path, nodes, all)))
		LAwait(_, _, _, _, Ok(_), _) if !all => []
		LSwitch(_, _, _, _, lc) | LGate(_, lc) | LDerive(_, lc) | LAwait(_, _, _, _, _, lc) => lazy_walk(lc, env, path, nodes, all)
		LLazy(lz, lc) => [{ lz, env, path, nodes }].concat(lazy_walk(lc, env, path, nodes, all))
	}

# The number (`lazy_walk` order) and the state of the first lazy each at or in the first
# element that matches `selector`.
lazy_in : TestHost(s), Str -> Try((U64, LazyAt(s)), [NoLazy])
lazy_in = |h, selector| {
	sel = parse_selector(selector)
	node = match elems(h.live, []).find_first(|c| matches(sel, c)) {
		Ok(c) => node_of(c)
		Err(_) => return Err(NoLazy)
	}
	all = lazy_walk(h.live, [], [], [], Bool.True)
	match all.find_first_index(|z| z.nodes.contains(node)) {
		Ok(n) => all.get(n).map_ok(|z| (n, z)).map_err(|_| NoLazy)
		Err(_) => Err(NoLazy)
	}
}

# The place and the alignment of a `scroll_to!` target ("i <index> <align>" or
# "k <key> <align>"): `Err` when the key is not shown or the list is empty.
lazy_target : LazyAt(s), s, Str -> Try((U64, Str), [NoPlace])
lazy_target = |z, model, target| {
	ws = target.split_on(" ")
	align = ws.last() ?? ""
	what = Str.join_with(ws.drop_first(1).drop_last(1), " ")
	if z.lz.len == 0 {
		return Err(NoPlace)
	}
	match ws.first() {
		Ok("i") => Ok((U64.min(U64.from_str(what) ?? 0, z.lz.len - 1), align))
		Ok("k") =>
		# Every place: the keys hole with no range.
			match (z.lz.keys)(model, z.env, 0).find_first_index(|k| key_part(k) == what) {
				Ok(i) => Ok((i, align))
				Err(_) => Err(NoPlace)
			}
		_ => Err(NoPlace)
	}
}

# The key of an indexed key (`View.item_at`): after the index.
key_part : Str -> Str
key_part = |k|
	if k.starts_with("\u(1)") {
		match k.split_first(" ") {
			Ok({ after, .. }) => after
			Err(_) => k
		}
	} else {
		k
	}

# Lazy each number `n` mounts `rows`, as a window move: the header, then the keys; the rows
# that stay are not refreshed (a shape write), the new ones mount.
set_rows : TestHost(s), U64, View.Rows -> TestHost(s)
set_rows = |h, n, rows| {
	model = h.model
	move = |k, lz, lc, env, path, st|
		if k != n {
			(lz, lc, st)
		} else {
			lc2 = match lc {
				LEach(keys, item, olds, lsel) => LEach(keys, { ..item, range: lazy_range(rows) }, olds, lsel)
				_ => lc
			}
			len = lazy_len(lz.head, rows, model, env)
			(lc3, st1) = refresh(lc2, model, env, path, [], Shape, { old: model, on: Bool.False }, { ..st, evals: st.evals + 1 })
			({ ..lz, rows, len }, lc3, st1)
		}
	(live, acc) = lazy_step(h.live, move, [], [], { n: 0, st: next_stats(h.stats) })
	{ view: h.view, model, live, stats: acc.st }
}

# The range events that are due (a lazy each with a pure range handler whose rows in view
# changed since the last one it got), after a mount, a write or a range move: one at a time,
# each as an update of its handler (`apply_plain`); at most 8 (a handler that changes the
# length makes the next one due).
fire_ranges : TestHost(s) -> TestHost(s)
fire_ranges = |h| {
	var $h = h
	var $round = 0
	while $round < 8 {
		(live, due) = lazy_fire($h.live, Err(None), [], [])
		match due {
			Ok((e, data)) => {
				$h = apply_plain({ ..$h, live }, [e], data)
				$round = $round + 1
			}
			Err(_) => {
				$round = 8
			}
		}
	}
	$h
}

# The first due lazy each of `live` (`fire_ranges`), marked sent: the entry of its range
# handler and its event data.
Due(s) : Try((Entry(s), Str), [None])

lazy_fire : Live(s), Due(s), List(U64), List(Step) -> (Live(s), Due(s))
lazy_fire = |live, due, env, path|
	if due.is_ok() {
		(live, due)
	} else {
		match live {
			LText(_) | LHole(_, _) | LSub(_, _, _, _) => (live, due)
			LEl(id, tag, las, lcs) => {
				(lcs2, d1) = lazy_fires(lcs, due, env, path)
				(LEl(id, tag, las, lcs2), d1)
			}
			LEach(keys, ei, items, sel) => {
				(items2, d1, _) = items.fold(
					([], due, 0),
					|(out, d, i), (k, li)| {
						(li2, d2) = lazy_fire(li, d, env.append(View.item_at(k, i)), path.append(Item(ei.id, k)))
						(out.append((k, li2)), d2, i + 1)
					},
				)
				(LEach(keys, ei, items2, sel), d1)
			}
			LShow(fl, tmpl, cur) => {
				(cur2, d1) = lazy_fires(cur, due, env, path)
				(LShow(fl, tmpl, cur2), d1)
			}
			LSwitch(k, br, cache, key, lc) => {
				(lc2, d1) = lazy_fire(lc, due, env, path)
				(LSwitch(k, br, cache, key, lc2), d1)
			}
			LGate(d, lc) => {
				(lc2, d1) = lazy_fire(lc, due, env, path)
				(LGate(d, lc2), d1)
			}
			LDerive(nx, lc) => {
				(lc2, d1) = lazy_fire(lc, due, env, path)
				(LDerive(nx, lc2), d1)
			}
			LAwait(k, p, t, key, part, lc) => {
				(lc2, d1) = lazy_fire(lc, due, env, path)
				(LAwait(k, p, t, key, part, lc2), d1)
			}
			LLazy(lz, lc) => {
				shown = lazy_shown(lz)
				match lz.on_range {
					Ok(f) if lz.sent != Ok(shown) => {
						e = { elem: 0, chain: [], event: "range", env, path, write: Full, flags: 0, act: Pure(f) }
						(LLazy({ ..lz, sent: Ok(shown) }, lc), Ok((e, Lazy.data(shown))))
					}
					_ => {
						(lc2, d1) = lazy_fire(lc, due, env, path)
						(LLazy(lz, lc2), d1)
					}
				}
			}
		}
	}

lazy_fires : List(Live(s)), Due(s), List(U64), List(Step) -> (List(Live(s)), Due(s))
lazy_fires = |lives, due, env, path|
	lives.fold(
		([], due),
		|(out, d), c| {
			(c2, d2) = lazy_fire(c, d, env, path)
			(out.append(c2), d2)
		},
	)

# The places each lazy each of `live` mounts, in `lazy_walk` order (the render law). Plain
# data, for the same reason as `lazy_fire`.
lazy_ranges : Live(s) -> List(View.Rows)
lazy_ranges = |live|
	match live {
		LText(_) | LHole(_, _) | LSub(_, _, _, _) => []
		LEl(_, _, _, lcs) | LShow(_, _, lcs) => lcs.join_map(lazy_ranges)
		LEach(_, _, items, _) => items.join_map(|(_, li)| lazy_ranges(li))
		LAwait(_, _, _, _, Ok(_), _) => []
		LSwitch(_, _, _, _, lc) | LGate(_, lc) | LDerive(_, lc) | LAwait(_, _, _, _, _, lc) => lazy_ranges(lc)
		LLazy(lz, lc) => [lazy_clamped(lz)].concat(lazy_ranges(lc))
	}

# `f` for each lazy each of `live` in `lazy_walk` order (number, state, rows, env, path).
lazy_step : Live(s), (U64, LazyLive(s), Live(s), List(U64), List(Step), Stats -> (LazyLive(s), Live(s), Stats)), List(U64), List(Step), { n : U64, st : Stats } -> (Live(s), { n : U64, st : Stats })
lazy_step = |live, f, env, path, acc|
	match live {
		LText(_) | LHole(_, _) | LSub(_, _, _, _) => (live, acc)
		LEl(id, tag, las, lcs) => {
			(lcs2, acc1) = lazy_steps(lcs, f, env, path, acc)
			(LEl(id, tag, las, lcs2), acc1)
		}
		LEach(keys, ei, items, sel) => {
			(items2, acc1, _) = items.fold(
				([], acc, 0),
				|(out, a, i), (k, li)| {
					(li2, a2) = lazy_step(li, f, env.append(View.item_at(k, i)), path.append(Item(ei.id, k)), a)
					(out.append((k, li2)), a2, i + 1)
				},
			)
			(LEach(keys, ei, items2, sel), acc1)
		}
		LShow(fl, tmpl, cur) => {
			(cur2, acc1) = lazy_steps(cur, f, env, path, acc)
			(LShow(fl, tmpl, cur2), acc1)
		}
		LSwitch(k, br, cache, key, lc) => {
			(lc2, acc1) = lazy_step(lc, f, env, path, acc)
			(LSwitch(k, br, cache, key, lc2), acc1)
		}
		LGate(d, lc) => {
			(lc2, acc1) = lazy_step(lc, f, env, path, acc)
			(LGate(d, lc2), acc1)
		}
		LDerive(nx, lc) => {
			(lc2, acc1) = lazy_step(lc, f, env, path, acc)
			(LDerive(nx, lc2), acc1)
		}
		LAwait(k, p, t, key, part, lc) => {
			(lc2, acc1) = lazy_step(lc, f, env, path, acc)
			(LAwait(k, p, t, key, part, lc2), acc1)
		}
		LLazy(lz, lc) => {
			(lz2, lc2, st1) = f(acc.n, lz, lc, env, path, acc.st)
			(lc3, acc1) = lazy_step(lc2, f, env, path, { n: acc.n + 1, st: st1 })
			(LLazy(lz2, lc3), acc1)
		}
	}

lazy_steps : List(Live(s)), (U64, LazyLive(s), Live(s), List(U64), List(Step), Stats -> (LazyLive(s), Live(s), Stats)), List(U64), List(Step), { n : U64, st : Stats } -> (List(Live(s)), { n : U64, st : Stats })
lazy_steps = |lives, f, env, path, acc|
	lives.fold(
		([], acc),
		|(out, a), c| {
			(c2, a2) = lazy_step(c, f, env, path, a)
			(out.append(c2), a2)
		},
	)
