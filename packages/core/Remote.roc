## The state of a value that loads: before the first load, while a load
## runs, its result, its error. `View.load` keeps one up to date.
Remote(a, e) := [Idle, Loading, Ready(a), Failed(e)].{

	## The value, if it is there.
	ready : Remote(a, e) -> Try(a, [NotReady])
	ready = |r|
		match r {
			Ready(v) => Ok(v)
			_ => Err(NotReady)
		}
}
