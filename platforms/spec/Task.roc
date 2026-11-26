import core.Io

## `pf.Task` of the spec platform: the web platform's API (platforms/web/Task.roc),
## so an app's tasks compile unchanged. The native runner runs a task to its end
## when it starts (docs/BOINK_SPECS.md 16.5), as `Io.scripted` does: a child runs
## at its `spawn!`, in order, on the caller's stack; `all!` gives every result in
## order, `race!` and `timeout!` the first child's.
Task :: [].{

	## A child that ended, with its result.
	Fut(a) :: [Done(a)].{

		## The child's result.
		await! : Task.Fut(Try(a, [Canceled, ..e])) => Try(a, [Canceled, ..e])
		await! = |fut|
			match fut {
				Done(v) => v
			}
	}

	## Run `child!` to its end now.
	spawn! : Io(s), (Io(s) => Try(a, [Canceled, ..e])) => Task.Fut(Try(a, [Canceled, ..e]))
	spawn! = |io, child!| Done(child!(io))

	## Run `body!`.
	scope! : Io(s), (Io(s) => a) => a
	scope! = |io, body!| body!(io)

	## Run each child in order; the first error is the result.
	all! : Io(s), List((Io(s) => Try(a, [Canceled, ..e]))) => Try(List(a), [Canceled, ..e])
	all! = |io, children| {
		var $got = []
		for child! in children {
			$got = $got.append(child!(io)?)
		}
		Ok($got)
	}

	## The first child's result (each child ends at once, so the first ends first).
	race! : Io(s), List((Io(s) => Try(a, [Canceled, ..e]))) => Try(a, [Canceled, ..e])
	race! = |io, children|
		match children {
			[first!, ..] => first!(io)
			[] => Err(Canceled)
		}

	## `child!`: it ends at once, before any timeout.
	timeout! : Io(s), U64, (Io(s) => Try(a, [Canceled, TimedOut, ..e])) => Try(a, [Canceled, TimedOut, ..e])
	timeout! = |io, _ms, child!| child!(io)
}
