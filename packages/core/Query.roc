import Remote

## A cache of loaded values by key, kept in the model (docs/design/f11-query.md). A
## `View.query` node (`<boink:query>` in a template) loads the value of its key when the
## key is due and writes it here; the app reads it with `get` and changes it with `set`,
## `invalidate` and `remove` in its own writes (after a mutation, an optimistic update).
## The cache keeps at most `keep` entries: past that, the least recently loaded go first.
Query(a, e) :: {
	entries : List({ key : Str, state : Remote(a, e), last : Try(a, [None]), at : I64, stale : Bool, loading : Bool }),
	keep : U64,
	checks : U64,
}.{

	## Derived `==` (when `a` and `e` have it).
	is_eq : _

	## An empty cache that keeps at most `keep` entries (at least 1).
	empty : U64 -> Query(a, e)
	empty = |keep| { entries: [], keep: if (keep == 0) 1 else keep, checks: 0 }

	## The state of `key`: `Idle` when it is not cached, `Loading` while its first load
	## runs, then `Ready` or `Failed`. A refetch keeps `Ready(old)` until it ends
	## (stale-while-revalidate); `loading` says that one runs.
	get : Query(a, e), Str -> Remote(a, e)
	get = |q, key|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) => x.state
			Err(_) => Idle
		}

	## The last value `key` had: also while a refetch runs and after one failed.
	last : Query(a, e), Str -> Try(a, [Missing])
	last = |q, key|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) => x.last.map_err(|_| Missing)
			Err(_) => Err(Missing)
		}

	## A load of `key` runs: its first one, or a refetch.
	loading : Query(a, e), Str -> Bool
	loading = |q, key|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) => x.loading
			Err(_) => Bool.False
		}

	## Put `value` at `key`, loaded at time `at` (ms since the Unix epoch, `io.now!`):
	## after a mutation, or an optimistic update (roll back with `set` of the old value,
	## or `remove`).
	set : Query(a, e), Str, a, I64 -> Query(a, e)
	set = |q, key, value, at| {
		out = q.loading(key)
		q.put({ key, state: Ready(value), last: Ok(value), at, stale: Bool.False, loading: out }).evict(key)
	}

	## Mark `key` stale: a mounted node of it loads again now, another at its next mount.
	invalidate : Query(a, e), Str -> Query(a, e)
	invalidate = |q, key|
		if q.entries.any(|x| x.key == key) {
			q.put({ key, state: q.get(key), last: q.kept(key), at: q.at_of(key, 0), stale: Bool.True, loading: q.loading(key) })
		} else {
			q
		}

	## Mark every key that starts with `prefix` stale (`"users/"`).
	invalidate_prefix : Query(a, e), Str -> Query(a, e)
	invalidate_prefix = |q, prefix| { ..q, entries: q.entries.map(|x| if (x.key.starts_with(prefix)) { ..x, stale: Bool.True } else x) }

	## Every mounted node of this cache checks the age of its value again now, and loads
	## it when it is older than its max age: a trigger such as the window gaining focus
	## (`Html.on_window("focus", |_, m| { ..m, users: m.users.recheck() })`) or the network
	## coming back (`"online"`). To load whatever the age (a timer), `invalidate`.
	recheck : Query(a, e) -> Query(a, e)
	recheck = |q| { ..q, checks: q.checks + 1 }

	## Drop `key`. A mounted node of it loads it again.
	remove : Query(a, e), Str -> Query(a, e)
	remove = |q, key| { ..q, entries: q.entries.drop_if(|x| x.key == key) }

	## `key` must load at time `now` with this max age: it is missing, stale, failed, loading
	## (a running load is shared, so a second start does nothing; a load that was canceled
	## starts again), or its value is older than `max_age_ms`.
	due : Query(a, e), Str, U64, I64 -> Bool
	due = |q, key, max_age_ms, now|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) =>
				match x.state {
					Ready(_) => x.stale or x.loading or now - x.at >= max_age_ms.to_i64_wrap()
					_ => Bool.True
				}
			Err(_) => Bool.True
		}

	## For `View.query`: `key` is missing, or stale with no load running, so a mounted node
	## of it loads.
	needs : Query(a, e), Str -> Bool
	needs = |q, key|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) => x.stale and !x.loading
			Err(_) => Bool.True
		}

	## For `View.query`: the key of the node of `key`. It changes (so the node mounts again
	## and checks `due`) when the entry appears or goes, turns stale, or at a `recheck`; a
	## load's end keeps it (`started` makes the entry fresh), so a failure does not load
	## again by itself.
	marker : Query(a, e), Str -> Str
	marker = |q, key| "${key}\t${if (q.needs(key)) "!" else ""}${q.checks.to_str()}"

	## For `View.query`: a load of `key` starts at `now`. A new entry is `Loading`; a cached
	## value stays (stale-while-revalidate). The load answers a staleness set before it, so
	## it clears `stale`; an `invalidate` while it runs marks it again, and the node loads
	## once more after it.
	started : Query(a, e), Str, I64 -> Query(a, e)
	started = |q, key, now|
		{
			state = match q.get(key) {
				Ready(v) => Ready(v)
				_ => Loading
			}
			q.put({ key, state, last: q.kept(key), at: q.at_of(key, now), stale: Bool.False, loading: Bool.True })
		}

	## For `View.query`: the load of `key` ended at `now` with `result`. `Ready` keeps the
	## value as the last one; `Failed` keeps the last value. An `invalidate` while it ran
	## stays. Then entries past `keep` go.
	finished : Query(a, e), Str, Try(a, e), I64 -> Query(a, e)
	finished = |q, key, result, now| {
		held = match result {
			Ok(v) => Ok(v)
			Err(_) => q.kept(key)
		}
		q.put({ key, state: Remote.of(result), last: held, at: now, stale: q.stale_of(key), loading: Bool.False }).evict(key)
	}

	# The entries are a list, not a `Dict`, and the writers read the fields of an entry
	# through these calls, never by a `match` in their own body: with `--opt=speed
	# --specialize=yes` (nightly-2026-12-16-0107675) a `Dict` of these records was changed in
	# place while another value still held it, and on the web it came to hold one key twice
	# (docs/gpu/roc-compiler-bugs.md 19). A cache holds at most `keep` entries, so a list is
	# small.
	put : Query(a, e), { key : Str, state : Remote(a, e), last : Try(a, [None]), at : I64, stale : Bool, loading : Bool } -> Query(a, e)
	put = |q, entry| { ..q, entries: q.entries.drop_if(|x| x.key == entry.key).append(entry) }

	kept : Query(a, e), Str -> Try(a, [None])
	kept = |q, key|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) => x.last
			Err(_) => Err(None)
		}

	at_of : Query(a, e), Str, I64 -> I64
	at_of = |q, key, otherwise|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) => x.at
			Err(_) => otherwise
		}

	stale_of : Query(a, e), Str -> Bool
	stale_of = |q, key|
		match q.entries.find_first(|x| x.key == key) {
			Ok(x) => x.stale
			Err(_) => Bool.False
		}

	## Drop the least recently loaded entries other than `key` while there are more than `keep`.
	evict : Query(a, e), Str -> Query(a, e)
	evict = |q, key|
		if q.entries.len() <= q.keep {
			q
		} else {
			oldest = q.entries.fold(
				Err(None),
				|acc, x|
					if x.key == key {
						acc
					} else {
						match acc {
							Ok((_, at)) if at <= x.at => acc
							_ => Ok((x.key, x.at))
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

# A first load is `Loading` until it ends; a refetch keeps the value
# (stale-while-revalidate); a failed one keeps the last value. The node's key changes
# at the first load's start, a `recheck` and an `invalidate`, not at a load's end.
expect {
	q0 : Query(Str, [Oops])
	q0 = Query.empty(10)
	a = q0.started("k", 5)
	b = a.finished("k", Ok("v1"), 10)
	c = b.invalidate("k").started("k", 20)
	d = c.finished("k", Err(Oops), 30)
	a.get("k") == Loading
		and a.loading("k")
		and !a.needs("k")
		and q0.marker("k") != a.marker("k")
		and a.marker("k") == b.marker("k")
		and b.marker("k") != b.recheck().marker("k")
		and b.marker("k") != b.invalidate("k").marker("k")
		and c.marker("k") == d.marker("k")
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

# An `invalidate` while a load runs: the node's key keeps until the load ends, then it
# changes and the node loads once more.
expect {
	q0 : Query(Str, [Oops])
	q0 = Query.empty(10)
	b = q0.started("k", 5).finished("k", Ok("v1"), 10)
	c = b.started("k", 20)
	d = c.invalidate("k")
	e = d.finished("k", Ok("v2"), 30)
	c.marker("k") == d.marker("k")
		and e.marker("k") != d.marker("k")
		and e.needs("k")
		and e.get("k") == Ready("v2")
		and e.due("k", 1000, 31)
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
