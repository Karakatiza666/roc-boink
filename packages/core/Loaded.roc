import Io
import Remote

## A typed cache of loaded values in the model, one entry for each key (docs/LOAD_DESIGN.md 3).
## Make it in `init!` with `empty`, read it with `at`, and change it with `set`, `update`,
## `invalidate`, `recheck`, `remove` and `cancel`. A load keeps an entry loaded while its node is
## mounted: `users.at(user_id).from(get_user!)` in a template, `View.load` in L3.
##
## A lookup finds the entry whose key is `==` to the given key. A key type of your own needs an
## `is_eq` and a `to_inspect` that agree: equal keys print the same text, other keys do not.
Loaded(k, a, e) :: {
	keep : U64,
	max_age : U64,
	# The limit of entries before the next sweep (3.5).
	limit : U64,
	# The last run number, and the number of the last start or `set`.
	runs : U64,
	# Changes when every node must look at its entry again.
	checks : U64,
	# The sweep: its number, whether it runs, and when it started.
	round : U64,
	sweeping : Bool,
	sweep_at : I64,
	entries : List(
		{
			key : k,
			value : Try(a, [None]),
			problem : Try(e, [None]),
			# When the value was loaded, and when the last run ended (Unix ms).
			at : I64,
			ended : I64,
			stale : Bool,
			# A first load was canceled: no node loads the entry until the app asks.
			held : Bool,
			# The run that loads the entry, 0: none. Only that run can end it.
			run : U64,
			# The number of the last start or `set`: the oldest goes first at a sweep.
			order : U64,
			# The last sweep in which a shown node marked the entry.
			seen : U64,
		},
	),
}.{

	## Derived `==` (when `k`, `a` and `e` have it).
	is_eq : _

	## A key and a cache: what `entry` gives, before `from` names the function that loads.
	Entry(k, a, e) : LoadedEntry(k, a, e)

	## A load: a cache, the key of its entry, and the function that loads it.
	Load(k, a, e) : LoadedLoad(k, a, e)

	## An empty cache. `keep`: about how many entries stay after a sweep (3.5). `max_age`: the
	## ms after which a value is due. 0: each mount loads. `U64.highest`: a value never gets too old.
	empty : { keep : U64, max_age : U64 } -> Loaded(k, a, e)
	empty = |{ keep, max_age }| {
		keep,
		max_age,
		limit: keep,
		runs: 0,
		checks: 0,
		round: 0,
		sweeping: Bool.False,
		sweep_at: 0,
		entries: [],
	}

	## The state of `key`: `Ready` when there is a value, also while it loads again and after a
	## failed reload. Else `Failed` when the last load failed. Else `Loading`, also for a key that
	## is not in the cache.
	at : Loaded(k, a, e), k -> Remote(a, e) where [k.is_eq : k, k -> Bool]
	at = |q, key|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) =>
				match x.value {
					Ok(v) => Ready(v)
					Err(_) =>
						match x.problem {
							Ok(e) => Failed(e)
							Err(_) => Loading
						}
				}
			Err(_) => Loading
		}

	## A load of `key` runs, also with an old value shown. For a spinner.
	loading : Loaded(k, a, e), k -> Bool where [k.is_eq : k, k -> Bool]
	loading = |q, key| q.entries.any(|x| x.key == key and x.run != 0)

	## The error of the last load of `key`, also with an old value shown.
	problem : Loaded(k, a, e), k -> Try(e, [None]) where [k.is_eq : k, k -> Bool]
	problem = |q, key|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) => x.problem
			Err(_) => Err(None)
		}

	## Put a value that was loaded at time `time` (Unix ms). The result of a load that runs is not used.
	set : Loaded(k, a, e), k, a, I64 -> Loaded(k, a, e) where [k.is_eq : k, k -> Bool]
	set = |q, key, value, time| {
		order = q.runs + 1
		(seen, ended) = q.entry_marks(key)
		x = { key, value: Ok(value), problem: Err(None), at: time, ended, stale: Bool.False, held: Bool.False, run: 0, order, seen }
		{ ..q, runs: order }.put(x)
	}

	## Change a value that is there. Its age stays. The result of a load that runs is not used,
	## so end the change with an `invalidate`. No value: no change.
	update : Loaded(k, a, e), k, (a -> a) -> Loaded(k, a, e) where [k.is_eq : k, k -> Bool]
	update = |q, key, f|
		q.edit(
			key,
			|x|
				match x.value {
					Ok(v) => { ..x, value: Ok(f(v)), run: 0 }
					Err(_) => x
				},
		)

	## Mark the entry stale: a mounted load of it loads now, and another at its next mount.
	invalidate : Loaded(k, a, e), k -> Loaded(k, a, e) where [k.is_eq : k, k -> Bool]
	invalidate = |q, key| q.edit(key, |x| { ..x, stale: Bool.True, held: Bool.False })

	## `invalidate` for each key that passes `f`.
	invalidate_if : Loaded(k, a, e), (k -> Bool) -> Loaded(k, a, e)
	invalidate_if = |q, f| { ..q, entries: q.entries.map(|x| if (f(x.key)) { ..x, stale: Bool.True, held: Bool.False } else x) }

	## Each mounted load looks at the age of its entry again: for a trigger such as the window
	## that gets the focus. No entry stays held.
	recheck : Loaded(k, a, e) -> Loaded(k, a, e)
	recheck = |q| { ..q, checks: q.checks + 1, entries: q.entries.map(|x| { ..x, held: Bool.False }) }

	## Forget the entry. If it is shown, it loads again now.
	remove : Loaded(k, a, e), k -> Loaded(k, a, e) where [k.is_eq : k, k -> Bool]
	remove = |q, key| { ..q, entries: q.entries.drop_if(|x| x.key == key) }

	## `remove` for each key that passes `f` (at a logout).
	remove_if : Loaded(k, a, e), (k -> Bool) -> Loaded(k, a, e)
	remove_if = |q, f| { ..q, entries: q.entries.drop_if(|x| f(x.key)) }

	## The result of the load of `key` that runs is not used. With no value, the entry is
	## `Failed(Canceled)` and stays so: no mount loads it until `invalidate`, `invalidate_if`,
	## `recheck`, `set` or `remove`. With an old value, that value stays and `problem` is
	## `Canceled`. When no load runs: no change. The request itself goes on to its end.
	cancel : Loaded(k, a, [Canceled, ..e]), k -> Loaded(k, a, [Canceled, ..e]) where [k.is_eq : k, k -> Bool]
	cancel = |q, key|
		q.edit(
			key,
			|x|
				if x.run != 0 {
					{ ..x, run: 0, stale: Bool.False, problem: Ok(Canceled), held: x.value.is_err() }
				} else {
					x
				},
		)

	## The entry of `key`, to say what loads it: `m.users.entry(m.user_id).from(get_user!)`.
	## For L3 and the code that boink writes.
	entry : Loaded(k, a, e), k -> Loaded.Entry(k, a, e)
	entry = |q, k| { q, key: Ok(k) }

	## The entry of a key that reads another load: `Err` is the state that the key waits in.
	## For L3 and the code that boink writes.
	entry_try : Loaded(k, a, e), (() -> Try(k, [Idle, Loading, Failed(e)])) -> Loaded.Entry(k, a, e)
	entry_try = |q, f| { q, key: f() }

	## Internal (`Load`, the code that boink writes): the state of a key that can wait.
	get : Loaded(k, a, e), Try(k, [Idle, Loading, Failed(e)]) -> Remote(a, e) where [k.is_eq : k, k -> Bool]
	get = |q, key|
		match key {
			Ok(k) => q.at(k)
			Err(Idle) => Idle
			Err(Loading) => Loading
			Err(Failed(e)) => Failed(e)
		}

	## Internal (`View.load`, the code that boink writes): the key of the node of `key`. It
	## changes when the node must look at its entry again: a new key, an entry that needs a load
	## (none, or stale with no load), a `recheck`, the end of a load whose entry is gone, a sweep.
	## `Err`: the empty text, and the node does nothing.
	marker : Loaded(k, a, e), Try(k, w) -> Str where [k.is_eq : k, k -> Bool]
	marker = |q, key|
		match key {
			Ok(k) => {
				needs =
					match q.entries.find_first(|x| x.key == k) {
						Ok(x) => x.stale and x.run == 0
						Err(_) => Bool.True
					}
				"${Str.inspect(k)}\t${if (needs) "!" else ""}${q.checks.to_str()}.${q.round.to_str()}"
			}
			Err(_) => ""
		}

	## Internal (`Writer.load`): what a node of `key` must do at time `now` (3.4). `Join`: a load
	## of the key runs. `Mark`: write `mark`. A key that is not equal to itself (NaN) is `Fresh`.
	due : Loaded(k, a, e), k, I64 -> [Load, Mark, Fresh, Join] where [k.is_eq : k, k -> Bool]
	due = |q, key, now|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) => {
				unmarked = x.seen < q.round
				if x.run != 0 {
					if (unmarked) Mark else Join
				} else if x.stale or (x.value.is_err() and x.problem.is_err()) {
					Load
				} else if x.held {
					if (unmarked) Mark else Fresh
				} else if unmarked and q.sweeping and now - q.sweep_at < 500 {
					Mark
				} else if (x.problem.is_ok() or q.too_old(x.at, now)) and now - x.ended >= 100 {
					Load
				} else if unmarked {
					Mark
				} else {
					Fresh
				}
			}
			Err(_) => if (key == key) Load else Fresh
		}

	## Internal (`Writer.load`): a shown node marks the entry of `key` in this sweep.
	mark : Loaded(k, a, e), k -> Loaded(k, a, e) where [k.is_eq : k, k -> Bool]
	mark = |q, key| {
		round = q.round
		q.edit(key, |x| { ..x, seen: round })
	}

	## Internal (`Writer.load`): a load of `key` starts at `now`. Its run number has the time in
	## it, so it is later than each run of a cache that was here before (a new cache at a
	## logout). An error stays until the run ends.
	started : Loaded(k, a, e), k, I64 -> Loaded(k, a, e) where [k.is_eq : k, k -> Bool]
	started = |q, key, now| {
		base = if (now > 0) now.to_u64_wrap() * 1024 else 0
		run = if (q.runs + 1 > base) q.runs + 1 else base
		x0 =
			match q.entries.find_first(|x| x.key == key) {
				Ok(x) => x
				Err(_) => { key, value: Err(None), problem: Err(None), at: now, ended: 0, stale: Bool.False, held: Bool.False, run: 0, order: 0, seen: 0 }
			}
		{ ..q, runs: run }.put({ ..x0, stale: Bool.False, held: Bool.False, run, order: run, seen: q.round })
	}

	## Internal (`Writer.load`): the number of the run that `started` gave.
	last_run : Loaded(k, a, e) -> U64
	last_run = |q| q.runs

	## Internal (`Writer.load`, at the end of the task): run `run` of `key` ended with no result
	## (a cancel of the task, or a crash). The entry is `Failed(Canceled)` when it has no value.
	stopped : Loaded(k, a, [Canceled, ..e]), k, U64 -> Loaded(k, a, [Canceled, ..e]) where [k.is_eq : k, k -> Bool]
	stopped = |q, key, run|
		q.edit(
			key,
			|x|
				if x.run == run and run != 0 {
					{ ..x, run: 0, problem: if (x.value.is_ok()) x.problem else Ok(Canceled) }
				} else {
					x
				},
		)

	## Internal (`Writer.load`): run `run` of `key` ended at `now` with `result`. A failure keeps
	## the value. A run that the entry does not have changes no value. Then the sweep (3.5).
	finished : Loaded(k, a, e), k, U64, Try(a, e), I64 -> Loaded(k, a, e) where [k.is_eq : k, k -> Bool]
	finished = |q, key, run, result, now|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) =>
				if x.run == run and run != 0 {
					y = { ..x, run: 0, ended: now, seen: q.round }
					done =
						match result {
							Ok(v) => { ..y, value: Ok(v), problem: Err(None), at: now }
							Err(e) => { ..y, problem: Ok(e) }
						}
					q.put(done).tidy(now)
				} else if x.stale {
					{ ..q, checks: q.checks + 1 }
				} else {
					q
				}
			Err(_) => { ..q, checks: q.checks + 1 }
		}

	## Internal (`finished`): end a sweep that is 500 ms old, or start one when the cache is over its limit.
	tidy : Loaded(k, a, e), I64 -> Loaded(k, a, e)
	tidy = |q, now|
		if q.sweeping {
			if (now - q.sweep_at >= 500) q.swept() else q
		} else if q.entries.len() > q.limit {
			{ ..q, round: q.round + 1, sweeping: Bool.True, sweep_at: now }
		} else {
			q
		}

	## Internal: the end of a sweep. Entries that no node marked and that do not load go, the
	## lowest `order` first, until `keep` are left. Then the limit is the larger of `keep` and twice
	## the entries that are left.
	swept : Loaded(k, a, e) -> Loaded(k, a, e)
	swept = |q| {
		round = q.round
		spare = |x| x.seen < round and x.run == 0
		over = if (q.entries.len() > q.keep) q.entries.len() - q.keep else 0
		all = q.entries
		entries = all.keep_if(|x| !spare(x) or all.count_if(|y| spare(y) and y.order < x.order) >= over)
		n = entries.len()
		{ ..q, entries, sweeping: Bool.False, limit: if (n * 2 > q.keep) n * 2 else q.keep }
	}

	# The age of a value at `at` is `max_age` or more at `now`. An age below 0 is no age.
	too_old : Loaded(k, a, e), I64, I64 -> Bool
	too_old = |q, since, now| now >= since and (now - since).to_u64_wrap() >= q.max_age

	entry_marks : Loaded(k, a, e), k -> (U64, I64) where [k.is_eq : k, k -> Bool]
	entry_marks = |q, key|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) => (x.seen, x.ended)
			Err(_) => (q.round, 0)
		}

	# The entries are a list, and each change maps it (no `Dict`: roc-lang/roc#13968).
	put = |q, x|
		if q.entries.any(|y| y.key == x.key) {
			{ ..q, entries: q.entries.map(|y| if (y.key == x.key) x else y) }
		} else {
			{ ..q, entries: q.entries.append(x) }
		}

	edit = |q, key, f| { ..q, entries: q.entries.map(|x| if (x.key == key) f(x) else x) }
}

## A key and a cache, before `from` (`Loaded.Entry`).
LoadedEntry(k, a, e) := { q : Loaded(k, a, e), key : Try(k, [Idle, Loading, Failed(e)]) }.{

	## The load of the entry, with the function that loads it: `k, Io({}) => Try(a, e)`.
	from : Loaded.Entry(k, a, e), (k, Io({}) => Try(a, e)) -> Loaded.Load(k, a, e)
	from = |x, load!| { q: x.q, key: x.key, load! }
}

## A load (`Loaded.Load`): the cache as it is, the key of its entry, and the function that loads it.
## Its functions read and change the entry of the key. `.key` is the key, or the state it waits in.
LoadedLoad(k, a, e) := { q : Loaded(k, a, e), key : Try(k, [Idle, Loading, Failed(e)]), load! : k, Io({}) => Try(a, e) }.{

	## The state of the entry. For a key that waits: the state it waits in.
	state : Loaded.Load(k, a, e) -> Remote(a, e) where [k.is_eq : k, k -> Bool]
	state = |l| l.q.get(l.key)

	## The value, or the state to wait in (`Remote.ready`).
	ready : Loaded.Load(k, a, e) -> Try(a, [Idle, Loading, Failed(e)]) where [k.is_eq : k, k -> Bool]
	ready = |l| l.q.get(l.key).ready()

	## Change the value of the state (`Remote.map`).
	map : Loaded.Load(k, a, e), (a -> b) -> Remote(b, e) where [k.is_eq : k, k -> Bool]
	map = |l, f| l.q.get(l.key).map(f)

	## A load of the key runs. `False` for a key that waits.
	loading : Loaded.Load(k, a, e) -> Bool where [k.is_eq : k, k -> Bool]
	loading = |l|
		match l.key {
			Ok(k) => l.q.loading(k)
			Err(_) => Bool.False
		}

	## The error of the last load of the key.
	problem : Loaded.Load(k, a, e) -> Try(e, [None]) where [k.is_eq : k, k -> Bool]
	problem = |l|
		match l.key {
			Ok(k) => l.q.problem(k)
			Err(_) => Err(None)
		}

	## The new cache: `invalidate` of the key. For a key that waits, the cache as it is.
	reload : Loaded.Load(k, a, e) -> Loaded(k, a, e) where [k.is_eq : k, k -> Bool]
	reload = |l|
		match l.key {
			Ok(k) => l.q.invalidate(k)
			Err(_) => l.q
		}

	## The new cache: `cancel` of the key. For a key that waits, the cache as it is.
	cancel : Loaded.Load(k, a, [Canceled, ..e]) -> Loaded(k, a, [Canceled, ..e]) where [k.is_eq : k, k -> Bool]
	cancel = |l|
		match l.key {
			Ok(k) => l.q.cancel(k)
			Err(_) => l.q
		}

	## The new cache: `update` of the key.
	update : Loaded.Load(k, a, e), (a -> a) -> Loaded(k, a, e) where [k.is_eq : k, k -> Bool]
	update = |l, f|
		match l.key {
			Ok(k) => l.q.update(k, f)
			Err(_) => l.q
		}

	## The new cache: `set` of the key.
	set : Loaded.Load(k, a, e), a, I64 -> Loaded(k, a, e) where [k.is_eq : k, k -> Bool]
	set = |l, v, time|
		match l.key {
			Ok(k) => l.q.set(k, v, time)
			Err(_) => l.q
		}

	## Internal (`View.load`): the key of the node (`Loaded.marker`).
	marker : Loaded.Load(k, a, e) -> Str where [k.is_eq : k, k -> Bool]
	marker = |l| l.q.marker(l.key)
}

QE : [Canceled, Down]

# Run `k` from `t0` to `t1` with `result`.
ran : Loaded(U64, Str, QE), U64, I64, Try(Str, QE), I64 -> Loaded(U64, Str, QE)
ran = |q, k, t0, result, t1| {
	s = q.started(k, t0)
	s.finished(k, s.last_run(), result, t1)
}

keys_of : Loaded(U64, Str, QE) -> List(U64)
keys_of = |q| q.entries.map(|x| x.key)

# 3.4, `due`: each row, the first that fits.
expect {
	q0 : Loaded(U64, Str, QE)
	q0 = Loaded.empty({ keep: 10, max_age: 1000 })
	busy = q0.started(1, 5)
	ok = ran(q0, 1, 5, Ok("v"), 10)
	failed = ran(q0, 1, 5, Err(Down), 10)
	held = busy.cancel(1)
	# A sweep starts: keep 1, two entries, the end of the second load.
	sw = ran(ran({ ..q0, keep: 1, limit: 1, max_age: 0 }, 1, 5, Ok("a"), 10), 2, 10, Ok("b"), 20)
	q0.due(1, 0) == Load
		and busy.due(1, 6) == Join
		and { ..busy, round: 1 }.due(1, 6) == Mark
		and ok.invalidate(1).due(1, 11) == Load
		and held.due(1, 99_999) == Fresh
		and { ..held, round: 1 }.due(1, 7) == Mark
		and sw.sweeping
		and sw.due(1, 519) == Mark
		and sw.due(1, 520) == Load
		and failed.due(1, 109) == Fresh
		and failed.due(1, 110) == Load
		and ok.due(1, 1009) == Fresh
		and ok.due(1, 1010) == Load
		and { ..ok, round: 1 }.due(1, 500) == Mark
		and ok.due(1, 500) == Fresh
}

# 3.4, what changes an entry: `started`, `finished`, `stopped`.
expect {
	q0 : Loaded(U64, Str, QE)
	q0 = Loaded.empty({ keep: 10, max_age: 1000 })
	a = q0.started(1, 5)
	r = a.last_run()
	b = a.finished(1, r, Ok("v1"), 10)
	c = b.invalidate(1).started(1, 20)
	d = c.finished(1, c.last_run(), Err(Down), 30)
	f = ran(q0, 1, 5, Err(Down), 10).started(1, 200)
	r == 5 * 1024
		and q0.at(1) == Loading
		and a.at(1) == Loading and a.loading(1) and a.problem(1) == Err(None)
		and b.at(1) == Ready("v1") and !b.loading(1) and b.problem(1) == Err(None)
		and c.at(1) == Ready("v1") and c.loading(1) and c.due(1, 21) == Join
		# B6: a failed reload keeps the value, and `problem` has the error.
		and d.at(1) == Ready("v1") and d.problem(1) == Ok(Down) and !d.loading(1)
		# The error stays while the entry loads again.
		and f.at(1) == Failed(Down) and f.loading(1)
		and f.finished(1, f.last_run(), Ok("w"), 210).at(1) == Ready("w")
		and f.finished(1, f.last_run(), Ok("w"), 210).problem(1) == Err(None)
		# `stopped` acts only on its own run.
		and a.stopped(1, r + 1) == a
		and a.stopped(1, r).at(1) == Failed(Canceled)
		and !a.stopped(1, r).loading(1)
		and c.stopped(1, c.last_run()).at(1) == Ready("v1")
		and c.stopped(1, c.last_run()).problem(1) == Err(None)
		and b.stopped(1, r) == b
		# A later run number for a later start, also when the clock is the same.
		and a.started(2, 5).last_run() == r + 1
}

# `finished` of another run or of no entry; `cancel`, `invalidate`, `recheck`, `set`, `update`, `remove`.
expect {
	q0 : Loaded(U64, Str, QE)
	q0 = Loaded.empty({ keep: 10, max_age: 1000 })
	a = q0.started(1, 5)
	r = a.last_run()
	mine = a.set(1, "mine", 6)
	stop = a.cancel(1)
	opt = q0.set(1, "a", 1).started(1, 2)
	# B4: a `set` during a load stays; the end of the load does not change it.
	mine.finished(1, r, Ok("old"), 9).at(1) == Ready("mine")
		and !mine.loading(1)
		and mine.finished(1, r, Ok("old"), 9).marker(Ok(1)) == mine.marker(Ok(1))
		# One `invalidate` after it: one load.
		and mine.invalidate(1).due(1, 10) == Load
		and mine.invalidate(1).finished(1, r, Ok("old"), 9).at(1) == Ready("mine")
		and mine.invalidate(1).finished(1, r, Ok("old"), 9).marker(Ok(1)) != mine.invalidate(1).marker(Ok(1))
		# The end of a load whose entry is gone: every node looks again.
		and a.remove(1).finished(1, r, Ok("x"), 9).marker(Ok(2)) != a.remove(1).marker(Ok(2))
		and a.remove(1).finished(1, r, Ok("x"), 9).at(1) == Loading
		# B1: a canceled first load is `Failed(Canceled)` and stays so.
		and stop.at(1) == Failed(Canceled)
		and !stop.loading(1)
		and stop.finished(1, r, Ok("late"), 9).at(1) == Failed(Canceled)
		and stop.stopped(1, r) == stop
		and stop.due(1, 7) == Fresh
		and stop.due(1, 90_000) == Fresh
		and stop.marker(Ok(1)) == a.marker(Ok(1))
		and stop.invalidate(1).due(1, 7) == Load
		and stop.invalidate_if(|k| k == 1).due(1, 7) == Load
		and stop.invalidate_if(|k| k == 2).due(1, 7) == Fresh
		and stop.recheck().due(1, 700) == Load
		and stop.recheck().marker(Ok(1)) != stop.marker(Ok(1))
		and stop.set(1, "s", 7).at(1) == Ready("s")
		and stop.remove(1).due(1, 7) == Load
		# A cancel with an old value: the value stays, `problem` is `Canceled`, not held.
		and opt.cancel(1).at(1) == Ready("a")
		and opt.cancel(1).problem(1) == Ok(Canceled)
		and opt.cancel(1).due(1, 500) == Load
		# No load runs: no change.
		and q0.set(1, "a", 1).cancel(1) == q0.set(1, "a", 1)
		# `set` on a failed entry: no problem.
		and ran(q0, 1, 1, Err(Down), 2).set(1, "s", 3).problem(1) == Err(None)
		# `update` changes a value that is there, keeps its age, and drops the run.
		and opt.update(1, |s| "${s}b").at(1) == Ready("ab")
		and !opt.update(1, |s| "${s}b").loading(1)
		and opt.update(1, |s| "${s}b").finished(1, opt.last_run(), Ok("old"), 3).at(1) == Ready("ab")
		and q0.set(1, "a", 1).update(1, |s| s).due(1, 1001) == Load
		and q0.update(1, |s| s) == q0
		# `remove`.
		and q0.set(1, "a", 1).set(2, "b", 1).remove(1).at(1) == Loading
		and q0.set(1, "a", 1).set(2, "b", 1).remove_if(|k| k > 0) == { ..q0, runs: 2 }
}

# `invalidate` and then `cancel` or `finished` in a load; `update` in a first load.
expect {
	q0 : Loaded(U64, Str, QE)
	q0 = Loaded.empty({ keep: 10, max_age: 1000 })
	a = q0.started(1, 5)
	r = a.last_run()
	b = ran(q0, 1, 5, Ok("v1"), 10).started(1, 20)
	rb = b.last_run()
	# An `invalidate` during a first load: the marker keeps (the load runs), and its end gives one more load.
	a.invalidate(1).marker(Ok(1)) == a.marker(Ok(1))
		and a.invalidate(1).due(1, 6) == Join
		and a.invalidate(1).finished(1, r, Ok("v"), 9).at(1) == Ready("v")
		and a.invalidate(1).finished(1, r, Ok("v"), 9).due(1, 10) == Load
		and a.invalidate(1).finished(1, r, Ok("v"), 9).marker(Ok(1)) != a.marker(Ok(1))
		# Then `cancel`: not stale, held, no load.
		and a.invalidate(1).cancel(1).marker(Ok(1)) == a.marker(Ok(1))
		and a.invalidate(1).cancel(1).due(1, 7) == Fresh
		and a.invalidate(1).cancel(1).at(1) == Failed(Canceled)
		# The same in a reload.
		and b.invalidate(1).finished(1, rb, Ok("v2"), 30).due(1, 31) == Load
		and b.invalidate(1).cancel(1).due(1, 21) == Fresh
		and b.invalidate(1).cancel(1).due(1, 110) == Load
		and b.invalidate(1).cancel(1).at(1) == Ready("v1")
		# `update` in a first load: no value, so no change, and the first load goes on.
		and a.update(1, |s| "${s}!") == a
		and a.update(1, |s| "${s}!").loading(1)
		and a.update(1, |s| "${s}!").finished(1, r, Ok("v"), 9).at(1) == Ready("v")
}

# A new cache during a load (a logout): the answer for the old cache never lands in the new one.
expect {
	q0 : Loaded(U64, Str, QE)
	q0 = Loaded.empty({ keep: 10, max_age: 1000 })
	old = q0.started(1, 5)
	r = old.last_run()
	fresh = q0.started(1, 6)
	fresh.last_run() != r
		and fresh.finished(1, r, Ok("other user"), 9).at(1) == Loading
		and fresh.finished(1, r, Ok("other user"), 9).loading(1)
		and fresh.stopped(1, r) == fresh
		and q0.finished(1, r, Ok("x"), 9).at(1) == Loading
}

# 3.5, the sweep: shown keys stay with `keep` 1; the others go, the lowest order first, down to `keep`.
expect {
	q0 : Loaded(U64, Str, QE)
	q0 = Loaded.empty({ keep: 1, max_age: 0 })
	s = ran(ran(q0, 1, 1, Ok("a"), 1), 2, 2, Ok("b"), 2)
	joined = ran(q0.set(3, "c", 1).started(1, 1), 2, 2, Ok("b"), 2)
	# Four entries, `keep` 2; 1 and 2 are shown.
	four = ran(ran(ran({ ..q0, keep: 2, limit: 2 }, 1, 1, Ok("a"), 1), 2, 2, Ok("b"), 2), 3, 3, Ok("c"), 3)
	five = ran(four.mark(1).mark(3), 4, 600, Ok("d"), 600)
	s.sweeping
		and s.marker(Ok(1)) != ran(q0, 1, 1, Ok("a"), 1).marker(Ok(1))
		and s.due(1, 3) == Mark
		and s.due(2, 3) == Mark
		# With `max_age` 0 a node in the sweep only marks.
		and s.mark(1).due(1, 3) == Fresh
		# Before 500 ms: nothing goes.
		and keys_of(ran(s, 3, 100, Ok("c"), 100)) == [1, 2, 3]
		# Marked entries stay; the limit is then twice the entries.
		and keys_of(ran(s.mark(1).mark(2), 3, 600, Ok("c"), 600)) == [1, 2, 3]
		and ran(s.mark(1).mark(2), 3, 600, Ok("c"), 600).limit == 6
		and !ran(s.mark(1).mark(2), 3, 600, Ok("c"), 600).sweeping
		# Unmarked entries go, down to `keep`; the entry that just loaded is marked.
		and keys_of(ran(s, 3, 600, Ok("c"), 600)) == [3]
		and ran(s, 3, 600, Ok("c"), 600).limit == 2
		# A busy entry stays.
		and joined.sweeping
		and joined.due(1, 3) == Mark
		and keys_of(ran(joined, 4, 600, Ok("d"), 600)) == [1, 4]
		# The lowest `order` goes first: 2 of 1, 2 (unmarked) goes; 1, 3 marked; 4 loaded.
		and four.sweeping
		and keys_of(five) == [1, 3, 4]
		# `set` and `invalidate` never evict.
		and keys_of(q0.set(1, "a", 1).set(2, "b", 1).set(3, "c", 1).invalidate(2)) == [1, 2, 3]
}

# A key that is not equal to itself (NaN) never loads.
expect {
	f : Loaded(F64, Str, QE)
	f = Loaded.empty({ keep: 1, max_age: 0 })
	nan = 0.0 / 0.0
	f.due(nan, 1) == Fresh
		and f.marker(Ok(nan)) == f.marker(Ok(nan))
		and f.at(nan) == Loading
		and f.due(1.5, 1) == Load
}

# `max_age` of `U64.highest`: a value never gets too old. `max_age` 0: each mount loads, 100 ms after the last end.
expect {
	n : Loaded(U64, Str, QE)
	n = Loaded.empty({ keep: 1, max_age: 18_446_744_073_709_551_615 })
	z : Loaded(U64, Str, QE)
	z = Loaded.empty({ keep: 1, max_age: 0 })
	n.set(1, "a", 1).due(1, 9_000_000_000_000) == Fresh
		and n.set(1, "a", 9_000_000).due(1, 1) == Fresh
		and ran(z, 1, 1, Ok("a"), 1).due(1, 101) == Load
		and ran(z, 1, 1, Ok("a"), 1).due(1, 100) == Fresh
		and z.set(1, "a", 1).due(1, 200) == Load
}

## A key with its own `is_eq` and `to_inspect` (3.3): a session number and a token that only
## the session number compares and prints.
Session := { session : U64, token : Str }.{
	is_eq : Session, Session -> Bool
	is_eq = |a, b| a.session == b.session

	to_inspect : Session -> Str
	to_inspect = |s| "session ${s.session.to_str()}"
}

expect {
	q0 : Loaded(Session, Str, QE)
	q0 = Loaded.empty({ keep: 10, max_age: 1000 })
	one = { session: 1, token: "secret-a" }
	other_token = { session: 1, token: "secret-b" }
	two = { session: 2, token: "secret-a" }
	s = q0.started(one, 5)
	b = s.finished(one, s.last_run(), Ok("v"), 10)
	b.at(other_token) == Ready("v")
		and b.due(other_token, 11) == Fresh
		and b.due(two, 11) == Load
		and b.marker(Ok(other_token)) == b.marker(Ok(one))
		and b.marker(Ok(two)) != b.marker(Ok(one))
		and !b.marker(Ok(one)).contains("secret")
}

# `Load` and `Entry`: the functions of a load, and a key that waits.
expect {
	q0 : Loaded(U64, Str, QE)
	q0 = Loaded.empty({ keep: 10, max_age: 1000 })
	get! : U64, Io({}) => Try(Str, QE)
	get! = |_, _| Ok("x")
	q = ran(q0, 1, 5, Ok("v"), 10)
	l = q.entry(1).from(get!)
	busy = q0.started(1, 5).entry(1).from(get!)
	wait = q.entry_try(|| Err(Loading)).from(get!)
	failed = q.entry_try(|| Err(Failed(Down))).from(get!)
	idle = q.entry_try(|| Err(Idle)).from(get!)
	l.state() == Ready("v")
		and l.ready() == Ok("v")
		and l.map(|s| "${s}!") == Ready("v!")
		and !l.loading()
		and busy.loading()
		and l.problem() == Err(None)
		and l.key == Ok(1)
		and l.reload().due(1, 11) == Load
		and l.update(|s| "${s}2").at(1) == Ready("v2")
		and l.set("w", 11).at(1) == Ready("w")
		and busy.cancel().at(1) == Failed(Canceled)
		and l.marker() == q.marker(Ok(1))
		and wait.state() == Loading
		and wait.ready() == Err(Loading)
		and !wait.loading()
		and wait.reload() == q
		and wait.cancel() == q
		and wait.update(|s| s) == q
		and wait.set("z", 1) == q
		and wait.marker() == ""
		and wait.problem() == Err(None)
		and failed.state() == Failed(Down)
		and idle.state() == Idle
}
