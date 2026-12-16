import Remote

## A cache of loaded values by key, kept in the model (docs/design/f11-query.md). A
## `View.query` node (`<boink:query>` in a template) loads the value of its key when the
## key is due and writes it here; the app reads it with `get` and changes it with `set`,
## `invalidate` and `remove` in its own writes (after a mutation, an optimistic update).
## The cache keeps at most `keep` entries: past that, the least recently loaded go first.
Query(a, e) :: {
	entries : Dict(Str, { state : Remote(a, e), last : Try(a, [None]), at : I64, stale : Bool, loading : Bool }),
	keep : U64,
}.{

	## When a mounted node loads again. `max_age_ms`: a value older than this is loaded
	## again at a mount, a key change or a trigger (0: each time; the cached value shows
	## meanwhile). `refetch` (absent: none): `Every(ms)` loads every `ms` whatever the age;
	## `OnFocus` (the window gains focus) and `OnOnline` (the network comes back) load when
	## the value is due. `OnFocus` and `OnOnline` fire on the web only.
	Policy : { max_age_ms : U64, refetch ?: List([OnFocus, OnOnline, Every(U64)]) }

	## Derived `==` (when `a` and `e` have it).
	is_eq : _

	## An empty cache that keeps at most `keep` entries (at least 1).
	empty : U64 -> Query(a, e)
	empty = |keep| { entries: Dict.empty(), keep: if (keep == 0) 1 else keep }

	## The state of `key`: `Idle` when it is not cached, `Loading` while its first load
	## runs, then `Ready` or `Failed`. A refetch keeps `Ready(old)` until it ends
	## (stale-while-revalidate); `loading` says that one runs.
	get : Query(a, e), Str -> Remote(a, e)
	get = |q, key|
		match q.entries.get(key) {
			Ok(x) => x.state
			Err(_) => Idle
		}

	## The last value `key` had: also while a refetch runs and after one failed.
	last : Query(a, e), Str -> Try(a, [Missing])
	last = |q, key|
		match q.entries.get(key) {
			Ok(x) => x.last.map_err(|_| Missing)
			Err(_) => Err(Missing)
		}

	## A load of `key` runs: its first one, or a refetch.
	loading : Query(a, e), Str -> Bool
	loading = |q, key|
		match q.entries.get(key) {
			Ok(x) => x.loading
			Err(_) => Bool.False
		}

	## Put `value` at `key`, loaded at time `at` (ms since the Unix epoch, `io.now!`):
	## after a mutation, or an optimistic update (roll back with `set` of the old value,
	## or `remove`).
	set : Query(a, e), Str, a, I64 -> Query(a, e)
	set = |q, key, value, at| {
		out = q.loading(key)
		{ ..q, entries: q.entries.insert(key, { state: Ready(value), last: Ok(value), at, stale: Bool.False, loading: out }) }.evict(key)
	}

	## Mark `key` stale: a mounted node of it loads again now, another at its next mount.
	invalidate : Query(a, e), Str -> Query(a, e)
	invalidate = |q, key|
		match q.entries.get(key) {
			Ok(x) => { ..q, entries: q.entries.insert(key, { ..x, stale: Bool.True }) }
			Err(_) => q
		}

	## Mark every key that starts with `prefix` stale (`"users/"`).
	invalidate_prefix : Query(a, e), Str -> Query(a, e)
	invalidate_prefix = |q, prefix| { ..q, entries: q.entries.map(|k, x| if (k.starts_with(prefix)) { ..x, stale: Bool.True } else x) }

	## Drop `key`. A mounted node of it loads it again.
	remove : Query(a, e), Str -> Query(a, e)
	remove = |q, key| { ..q, entries: q.entries.remove(key) }

	## `key` must load at time `now` with this max age: it is missing, stale, failed, loading
	## (a running load is shared, so a second start does nothing; a load that was canceled
	## starts again), or its value is older than `max_age_ms`.
	due : Query(a, e), Str, U64, I64 -> Bool
	due = |q, key, max_age_ms, now|
		match q.entries.get(key) {
			Ok(x) =>
				match x.state {
					Ready(_) => x.stale or x.loading or now - x.at >= max_age_ms.to_i64_wrap()
					_ => Bool.True
				}
			Err(_) => Bool.True
		}

	## For `View.query`: `key` is missing or stale, so a mounted node of it loads.
	needs : Query(a, e), Str -> Bool
	needs = |q, key|
		match q.entries.get(key) {
			Ok(x) => x.stale
			Err(_) => Bool.True
		}

	## For `View.query`: a load of `key` starts at `now`. A new entry is `Loading` and stale
	## until the load ends; a cached value stays (stale-while-revalidate).
	started : Query(a, e), Str, I64 -> Query(a, e)
	started = |q, key, now|
		match q.entries.get(key) {
			Ok(x) => {
				state = match x.state {
					Ready(v) => Ready(v)
					_ => Loading
				}
				{ ..q, entries: q.entries.insert(key, { ..x, state, loading: Bool.True }) }
			}
			Err(_) => { ..q, entries: q.entries.insert(key, { state: Loading, last: Err(None), at: now, stale: Bool.True, loading: Bool.True }) }
		}

	## For `View.query`: the load of `key` ended at `now` with `result`. `Ready` keeps the
	## value as the last one; `Failed` keeps the last value. Then entries past `keep` go.
	finished : Query(a, e), Str, Try(a, e), I64 -> Query(a, e)
	finished = |q, key, result, now| {
		kept = match result {
			Ok(v) => Ok(v)
			Err(_) => q.last(key).map_err(|_| None)
		}
		{ ..q, entries: q.entries.insert(key, { state: Remote.of(result), last: kept, at: now, stale: Bool.False, loading: Bool.False }) }.evict(key)
	}

	## Drop the least recently loaded entries other than `key` while there are more than `keep`.
	evict : Query(a, e), Str -> Query(a, e)
	evict = |q, key|
		if q.entries.len() <= q.keep {
			q
		} else {
			oldest = q.entries.to_list().fold(
				Err(None),
				|acc, (k, x)|
					if k == key {
						acc
					} else {
						match acc {
							Ok((_, at)) if at <= x.at => acc
							_ => Ok((k, x.at))
						}
					},
			)
			match oldest {
				Ok((k, _)) => q.remove(k).evict(key)
				Err(_) => q
			}
		}
}

expect {
	q0 : Query(Str, [Oops])
	q0 = Query.empty(10)
	q1 = q0.set("users/1", "Ada", 1000)
	q1.get("users/1") == Ready("Ada")
		and !q1.due("users/1", 5000, 2000)
		and q1.due("users/1", 500, 2000)
		and q1.due("users/1", 0, 1000)
		and q1.invalidate_prefix("users/").due("users/1", 5000, 2000)
		and !q1.invalidate_prefix("posts/").due("users/1", 5000, 2000)
		and q1.invalidate("users/1").needs("users/1")
		and !q1.needs("users/1")
		and q0.due("x", 1, 0)
		and q0.needs("x")
		and q0.get("x") == Idle
		and q1.remove("users/1").get("users/1") == Idle
}

# A first load is `Loading` and stale until it ends; a refetch keeps the value
# (stale-while-revalidate); a failed one keeps the last value.
expect {
	q0 : Query(Str, [Oops])
	q0 = Query.empty(10)
	a = q0.started("k", 5)
	b = a.finished("k", Ok("v1"), 10)
	c = b.invalidate("k").started("k", 20)
	d = c.finished("k", Err(Oops), 30)
	a.get("k") == Loading
		and a.loading("k")
		and a.needs("k")
		and a.due("k", 1000, 6)
		and b.get("k") == Ready("v1")
		and !b.loading("k")
		and !b.needs("k")
		and c.get("k") == Ready("v1")
		and c.loading("k")
		and c.due("k", 1000, 21)
		and d.get("k") == Failed(Oops)
		and d.last("k") == Ok("v1")
		and !d.needs("k")
		and d.due("k", 1000, 31)
		and q0.last("k") == Err(Missing)
}

# The least recently loaded entry goes when the cache is full; the one just written stays.
expect {
	q0 : Query(Str, [Oops])
	q0 = Query.empty(2)
	q = q0.set("a", "1", 1).set("b", "2", 2).set("c", "3", 3)
	r = q0.set("b", "2", 5).set("a", "1", 9).finished("c", Ok("3"), 1)
	q.get("a") == Idle
		and q.get("b") == Ready("2")
		and q.get("c") == Ready("3")
		and r.get("b") == Idle
		and r.get("a") == Ready("1")
		and r.get("c") == Ready("3")
}
