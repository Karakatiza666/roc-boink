## The state of a value that loads: before the first load, while a load
## runs, its result, its error. A `Query` cache (`View.query`) keeps one per key.
Remote(a, e) := [Idle, Loading, Ready(a), Failed(e)].{

	## Derived `==` (when `a` and `e` have it): a part that holds a `Remote`
	## can use a gated `each`/`focus`, and `m.hits == Loading` reads well.
	is_eq : _

	## The state of a finished load: `Ok` is `Ready`, `Err` is `Failed`.
	of : Try(a, e) -> Remote(a, e)
	of = |r|
		match r {
			Ok(v) => Ready(v)
			Err(e) => Failed(e)
		}

	## The value, if it is there. Else the error is the state, so `?` returns
	## the state to wait in, and `?? default` gives a value in its place.
	ready : Remote(a, e) -> Try(a, [Idle, Loading, Failed(e)])
	ready = |r|
		match r {
			Ready(v) => Ok(v)
			Idle => Err(Idle)
			Loading => Err(Loading)
			Failed(e) => Err(Failed(e))
		}

	## Change the value of `Ready`. The other states stay.
	map : Remote(a, e), (a -> b) -> Remote(b, e)
	map = |r, f|
		match r {
			Ready(v) => Ready(f(v))
			Idle => Idle
			Loading => Loading
			Failed(e) => Failed(e)
		}

	## Change the error of `Failed`. The other states stay. Use it to combine
	## states that have different error types.
	map_err : Remote(a, e), (e -> f) -> Remote(a, f)
	map_err = |r, f|
		match r {
			Ready(v) => Ready(v)
			Idle => Idle
			Loading => Loading
			Failed(e) => Failed(f(e))
		}

	## The next state for a `Ready` value. The other states stay.
	and_then : Remote(a, e), (a -> Remote(b, e)) -> Remote(b, e)
	and_then = |r, f|
		match r {
			Ready(v) => f(v)
			Idle => Idle
			Loading => Loading
			Failed(e) => Failed(e)
		}

	## `Ready` with the pair when both are `Ready`. Else a failure wins (the
	## first one, when both failed), then `Loading`, then `Idle`.
	both : Remote(a, e), Remote(b, e) -> Remote((a, b), e)
	both = |x, y|
		match (x, y) {
			(Failed(e), _) => Failed(e)
			(_, Failed(e)) => Failed(e)
			(Loading, _) => Loading
			(_, Loading) => Loading
			(Idle, _) => Idle
			(_, Idle) => Idle
			(Ready(a), Ready(b)) => Ready((a, b))
		}

	## `both`, then `f` on the two values. It gives the record form
	## `{ user, projects }.Remote`.
	map2 : Remote(a, e), Remote(b, e), (a, b -> c) -> Remote(c, e)
	map2 = |x, y, f| Remote.map(Remote.both(x, y), |(a, b)| f(a, b))

	## `both` over a list: `Ready` with all values, in the order of the list.
	## An empty list is `Ready([])`.
	all : List(Remote(a, e)) -> Remote(List(a), e)
	all = |rs|
		rs.fold(Ready([]), |acc, r| Remote.map2(acc, r, |vs, v| vs.append(v)))
}

expect {
	a : Remote(Str, [Oops])
	a = Ready("x")
	b : Remote(Str, [Oops])
	b = Loading
	a == Ready("x") and a != b and b == Loading
}

# `ready` gives the state as its error.
expect {
	i : Remote(U64, [Oops])
	i = Idle
	l : Remote(U64, [Oops])
	l = Loading
	f : Remote(U64, [Oops])
	f = Failed(Oops)
	r : Remote(U64, [Oops])
	r = Ready(1)
	i.ready() == Err(Idle) and l.ready() == Err(Loading) and f.ready() == Err(Failed(Oops)) and r.ready() == Ok(1)
}

# `?` on `ready` returns the state from a function.
expect {
	next : Remote(U64, [Oops]) -> Try(U64, [Idle, Loading, Failed([Oops])])
	next = |r| {
		v = r.ready()?
		Ok(v + 1)
	}
	next(Ready(1)) == Ok(2) and next(Loading) == Err(Loading) and next(Idle) == Err(Idle) and next(Failed(Oops)) == Err(Failed(Oops))
}

expect {
	add : U64 -> U64
	add = |n| n + 1
	r : Remote(U64, [Oops])
	r = Ready(1)
	i : Remote(U64, [Oops])
	i = Idle
	l : Remote(U64, [Oops])
	l = Loading
	f : Remote(U64, [Oops])
	f = Failed(Oops)
	r.map(add) == Ready(2) and i.map(add) == Idle and l.map(add) == Loading and f.map(add) == Failed(Oops)
}

expect {
	wrap : [Oops] -> [Wrapped([Oops])]
	wrap = |e| Wrapped(e)
	r : Remote(U64, [Oops])
	r = Ready(1)
	i : Remote(U64, [Oops])
	i = Idle
	l : Remote(U64, [Oops])
	l = Loading
	f : Remote(U64, [Oops])
	f = Failed(Oops)
	r.map_err(wrap) == Ready(1) and i.map_err(wrap) == Idle and l.map_err(wrap) == Loading and f.map_err(wrap) == Failed(Wrapped(Oops))
}

expect {
	next : U64 -> Remote(U64, [Oops])
	next = |n| if n == 0 Failed(Oops) else if n == 1 Loading else if n == 2 Idle else Ready(n + 1)
	i : Remote(U64, [Oops])
	i = Idle
	l : Remote(U64, [Oops])
	l = Loading
	f : Remote(U64, [Oops])
	f = Failed(Oops)
	Remote.and_then(Ready(3), next) == Ready(4)
		and Remote.and_then(Ready(0), next) == Failed(Oops)
		and Remote.and_then(Ready(1), next) == Loading
		and Remote.and_then(Ready(2), next) == Idle
		and i.and_then(next) == Idle
		and l.and_then(next) == Loading
		and f.and_then(next) == Failed(Oops)
}

expect {
	x : Remote(U64, [Left, Right])
	x = Idle
	y : Remote(U64, [Left, Right])
	y = Idle
	want : Remote((U64, U64), [Left, Right])
	want = Idle
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Idle
	y : Remote(U64, [Left, Right])
	y = Loading
	want : Remote((U64, U64), [Left, Right])
	want = Loading
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Idle
	y : Remote(U64, [Left, Right])
	y = Ready(2)
	want : Remote((U64, U64), [Left, Right])
	want = Idle
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Idle
	y : Remote(U64, [Left, Right])
	y = Failed(Right)
	want : Remote((U64, U64), [Left, Right])
	want = Failed(Right)
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Loading
	y : Remote(U64, [Left, Right])
	y = Idle
	want : Remote((U64, U64), [Left, Right])
	want = Loading
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Loading
	y : Remote(U64, [Left, Right])
	y = Loading
	want : Remote((U64, U64), [Left, Right])
	want = Loading
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Loading
	y : Remote(U64, [Left, Right])
	y = Ready(2)
	want : Remote((U64, U64), [Left, Right])
	want = Loading
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Loading
	y : Remote(U64, [Left, Right])
	y = Failed(Right)
	want : Remote((U64, U64), [Left, Right])
	want = Failed(Right)
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Ready(1)
	y : Remote(U64, [Left, Right])
	y = Idle
	want : Remote((U64, U64), [Left, Right])
	want = Idle
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Ready(1)
	y : Remote(U64, [Left, Right])
	y = Loading
	want : Remote((U64, U64), [Left, Right])
	want = Loading
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Ready(1)
	y : Remote(U64, [Left, Right])
	y = Ready(2)
	want : Remote((U64, U64), [Left, Right])
	want = Ready((1, 2))
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Ready(1)
	y : Remote(U64, [Left, Right])
	y = Failed(Right)
	want : Remote((U64, U64), [Left, Right])
	want = Failed(Right)
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Failed(Left)
	y : Remote(U64, [Left, Right])
	y = Idle
	want : Remote((U64, U64), [Left, Right])
	want = Failed(Left)
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Failed(Left)
	y : Remote(U64, [Left, Right])
	y = Loading
	want : Remote((U64, U64), [Left, Right])
	want = Failed(Left)
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Failed(Left)
	y : Remote(U64, [Left, Right])
	y = Ready(2)
	want : Remote((U64, U64), [Left, Right])
	want = Failed(Left)
	Remote.both(x, y) == want
}

expect {
	x : Remote(U64, [Left, Right])
	x = Failed(Left)
	y : Remote(U64, [Left, Right])
	y = Failed(Right)
	want : Remote((U64, U64), [Left, Right])
	want = Failed(Left)
	Remote.both(x, y) == want
}

# The record form of two states, by `map2`.
expect {
	user : Remote(Str, [Oops])
	user = Ready("u")
	projects : Remote(U64, [Oops])
	projects = Ready(2)
	waits : Remote(U64, [Oops])
	waits = Loading
	ready = { user, projects }.Remote
	pending = { user, projects: waits }.Remote
	ready == Ready({ user: "u", projects: 2 }) and pending == Loading
}

# `map2` gives its function the values in the order of the states.
expect {
	a : Remote(Str, [Oops])
	a = Ready("a")
	b : Remote(Str, [Oops])
	b = Ready("b")
	Remote.map2(a, b, |x, y| "${x}${y}") == Ready("ab")
}

expect {
	none : List(Remote(U64, [Left, Right]))
	none = []
	Remote.all(none) == Ready([])
		and Remote.all([Ready(1), Ready(2), Ready(3)]) == Ready([1, 2, 3])
		and Remote.all([Ready(1), Idle, Loading]) == Loading
		and Remote.all([Ready(1), Idle]) == Idle
		and Remote.all([Loading, Failed(Left), Failed(Right)]) == Failed(Left)
}
