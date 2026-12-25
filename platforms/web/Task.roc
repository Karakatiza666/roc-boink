import core.Io
import Host

## Structured concurrency over `Io` (generic, so it lives in the platform:
## only a platform can declare the generic hosted functions it needs). The
## same API and rules as the desktop's `pf.Task`, over JSPI tasks: a child is
## a task of its own that suspends in place; the runtime keeps the tree
## (scopes, joins, cancellation; platforms/web/www/runtime.js).
##
## Every task body is a scope; `scope!` opens a narrower one. A child started
## with `spawn!` belongs to the current scope of the task that started it,
## and is canceled when that scope ends: no child outlives its scope. Awaiting
## a child you need is how you keep it.
Task :: [].{

	## A running child that gives an `a`.
	Fut(a) :: [Running(U64), Done(a)].{

		## Wait for the result: the child's own `Try`, with `Canceled` when the
		## child or this task was canceled. Any number of times.
		await! : Task.Fut(Try(a, [Canceled, ..e])) => Try(a, [Canceled, ..e])
		await! = |fut|
			match fut {
				Done(v) => v
				# Kind 160: wait for the child (3 done, 2 canceled: the child or this task).
				Running(id) =>
					if Host.wait!(160, id, "", "", []).status == 3 {
						thunk = Box.unbox(Host.take!(Host.Child.Child(id)))
						thunk({})
					} else {
						Err(Canceled)
					}
			}

		## Cancel the child and the tasks it started: its `await!` gives
		## `Canceled`. Its siblings and this task run on. Nothing when it ended.
		cancel! : Task.Fut(a) => {}
		cancel! = |fut|
			match fut {
				Done(_) => {}
				# Kind 164: cancel a child (at once, no wait).
				Running(id) => {
					_ = Host.wait!(164, id, "", "", [])
					{}
				}
			}
	}

	## Start `child!` now, beside this task. Await it later.
	spawn! : Io(s), (Io(s) => Try(a, [Canceled, ..e])) => Task.Fut(Try(a, [Canceled, ..e]))
	spawn! = |io, child!| {
		# Erase `child!` first (a boxed function has one erased lambda set):
		# without it, a list of different closures given to `all!`/`race!`
		# inside another combinator's child, or in a closure made by
		# `List.map`, crashes the compiler at `--opt=speed` (SIGSEGV in
		# `lir_gen`, nightly-2026-11-18; docs/gpu/roc-compiler-bugs.md, bug 1).
		erased = Box.box(child!)
		if io.is_scripted!() {
			Done(Box.unbox(erased)(io))
		} else {
			run! = |{}| {
				r = Box.unbox(erased)(io)
				Box.box(|{}| r)
			}
			Running(Host.spawn!(Box.box(run!)))
		}
	}

	## Run `body!` in a new scope. When it returns, its defers apply (last
	## first), and the children it spawned and the connections it opened that
	## still run are canceled and have ended. A reconnect loop opens one
	## scope per connection.
	scope! : Io(s), (Io(s) => a) => a
	scope! = |io, body!|
		if io.is_scripted!() {
			body!(io)
		} else {
			# Kind 62 opens a scope (at once), 63 closes it (a wait: its children
			# are canceled and have ended, its connections closed, its defers applied).
			id = io.op!(62, 0, "", []).num
			r = body!(io)
			_ = io.op!(63, id, "", [])
			r
		}

	## Run all at once; the results in order. The first error cancels the
	## others and is the result. For partial results, let each child write
	## its part and return `Ok` for its failure too.
	all! : Io(s), List((Io(s) => Try(a, [Canceled, ..e]))) => Try(List(a), [Canceled, ..e])
	all! = |io, children|
		Task.scope!(
			io,
			|c| {
				var $futs = []
				for child! in children {
					$futs = $futs.append(Task.spawn!(c, child!))
				}
				var $got = List.repeat(Err(Pending), $futs.len())
				var $left = $futs.map_with_index(|f, i| { at: i, fut: f })
				while !$left.is_empty() {
					k = first_of!(c, $left.map(|p| p.fut))
					match $left.get(k) {
						Ok(p) => {
							v = p.fut.await!()?
							$got = $got.set(p.at, Ok(v)) ?? $got
							$left = $left.drop_at(k)
						}
						Err(_) => {
							$left = []
						}
					}
				}
				Ok($got.keep_oks(|x| x))
			},
		)

	## Run all at once; the first to end gives the result (an `Ok` or an
	## `Err`), the others are canceled.
	race! : Io(s), List((Io(s) => Try(a, [Canceled, ..e]))) => Try(a, [Canceled, ..e])
	race! = |io, children|
		Task.scope!(
			io,
			|c| {
				var $futs = []
				for child! in children {
					$futs = $futs.append(Task.spawn!(c, child!))
				}
				match $futs.get(first_of!(c, $futs)) {
					Ok(f) => f.await!()
					Err(_) => Err(Canceled)
				}
			},
		)

	## `child!`, or `TimedOut` after `ms` ms (then `child!` is canceled, its
	## request with it).
	timeout! : Io(s), U64, (Io(s) => Try(a, [Canceled, TimedOut, ..e])) => Try(a, [Canceled, TimedOut, ..e])
	timeout! = |io, ms, child!|
		# Two `spawn!`s and `first_of!`: the same as `race!` over the two, with
		# no list of closures to build.
		Task.scope!(
			io,
			|c| {
				work = Task.spawn!(c, child!)
				timer = Task.spawn!(
					c,
					|t| {
						t.sleep!(ms)?
						Err(TimedOut)
					},
				)
				match first_of!(c, [work, timer]) {
					0 => work.await!()
					_ => timer.await!()
				}
			},
		)
}

# The index of the first of `futs` to end (0 when scripted: all are done).
first_of! : Io(s), List(Task.Fut(a)) => U64
first_of! = |io, futs|
	if io.is_scripted!() {
		0
	} else {
		# Kind 61: wait until one of the children has ended; its index. A canceled
		# waiter gets 0, and that child's `await!` gives `Canceled`.
		ids = futs.map(
			|f|
				match f {
					Running(id) => id.to_str()
					Done(_) => ""
				},
		)
		io.op!(61, 0, Str.join_with(ids, ","), []).num
	}
