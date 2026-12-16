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

	## The value, if it is there.
	ready : Remote(a, e) -> Try(a, [NotReady])
	ready = |r|
		match r {
			Ready(v) => Ok(v)
			_ => Err(NotReady)
		}
}

expect {
	a : Remote(Str, [Oops])
	a = Ready("x")
	b : Remote(Str, [Oops])
	b = Loading
	a == Ready("x") and a != b and b == Loading
}
