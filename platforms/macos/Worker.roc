import core.Io
import Host

## Roc jobs on background threads (step M18, the twin of upstream's `Worker`): a job is a
## pure function and its input; the host runs it on a worker thread of a pool
## (`engine/workers.zig`), so the window stays responsive while it runs. A task asks for
## it and waits for the answer in place. The asking task is an ordinary `Io` task: when
## it is canceled (a new `latest!` key, `ctx.cancel!`, its block goes), the jobs it asked
## for are canceled with it.
##
## A canceled job that is waiting for a thread never starts. A running one stops at its
## next allocation (`on_cancel: Stop`, the default), or runs to its end and its answer is
## dropped (`on_cancel: Finish`). A job past its `timeout_ms` (from the request) is stopped
## and answered `Timeout`. A job that crashes is lost (`Lost` with the message), and
## the app and the other jobs go on. `on_quit: Finish` makes a quit of the app wait for the
## job; with `Stop`, the default, the quit stops it.
##
## `f` runs off the main thread: it must not be an effect, and it never sees the model
## (give it what it needs as the input). The input and the answer are shared, not copied
## (Roc counts references atomically).
##
## The rule for what a job is given: nothing given to a worker (the input, or a value
## captured by `f`) may hold a recursive type or a `Box`. This includes such values
## inside library types and inside captured functions. From the builtins, `Iter` and
## `Stream` are recursive. From core, `View` is recursive and `Template` holds boxes.
## Records, `List`, `Str`, `Dict`, `Set`, numbers and tag unions that are not recursive
## are fine.
##
## Known issue: the compiler can count such values with non-atomic reference counts
## after they cross to a worker thread (speed and size builds). This was found in the
## compiled code; no crash has been observed. Upstream issue: https://github.com/roc-lang/roc/issues/13629.
Worker :: [].{

	## `name` names the job in traces; `timeout_ms` 0 or left out: none.
	Spec : { name : Str, timeout_ms ?: U64, on_cancel ?: [Stop, Finish], on_quit ?: [Stop, Finish] }

	## Why a job has no answer: `Canceled` when the asking task was canceled.
	Error : [Timeout, Lost(Str), Refused, Canceled]

	## A job that was asked for: wait for it with `await!`. Opaque: its answer is taken only
	## by `await!`, after the host says it is there.
	Job(a) :: { id : U64, take! : U64 => Box(({} -> a)) }

	## Ask for `f(input)` on a worker thread, and go on: wait for it later with `await!`.
	submit! : Io(s), Worker.Spec, (i -> a), i => Worker.Job(a)
	submit! = |_io, spec, f, input| {
		cancel = match spec.?on_cancel {
			Ok(Finish) => "1"
			_ => "0"
		}
		quit = match spec.?on_quit {
			Ok(Finish) => "1"
			_ => "0"
		}
		timeout = spec.?timeout_ms ?? 0
		job = Box.box(
			|{}| {
				out = f(input)
				Box.box(|{}| out)
			},
		)
		{ id: Host.work!("${spec.name}\t${timeout.to_str()}\t${cancel}\t${quit}", job), take!: |id| Host.work_take!(Host.Child.Child(id)) }
	}

	## Wait for a job's answer. A cancellation point: `Err(Canceled)` when this task is
	## canceled (the job is canceled too).
	await! : Io(s), Worker.Job(a) => Try(a, Worker.Error)
	await! = |_io, job| {
		r = Host.call!(143, job.id, "", [])
		match r.status {
			3 => {
				thunk = Box.unbox((job.take!)(job.id))
				Ok(thunk({}))
			}
			7 => Err(Timeout)
			11 => Err(Lost(r.text))
			12 => Err(Refused)
			_ => Err(Canceled)
		}
	}

	## Ask for `f(input)` on a worker thread and wait for the answer.
	ask! : Io(s), Worker.Spec, (i -> a), i => Try(a, Worker.Error)
	ask! = |io, spec, f, input| Worker.await!(io, Worker.submit!(io, spec, f, input))

	## Why a job has no answer, for people.
	describe : Worker.Error -> Str
	describe = |e|
		match e {
			Timeout => "timed out"
			Lost(why) => "lost (${why})"
			Refused => "refused"
			Canceled => "canceled"
		}
}
