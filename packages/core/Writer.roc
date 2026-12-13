import Io
import Lens

## A writer of one place of a task (docs/BOINK_TASK_WRITES.md 3.1 and Y0b): the
## task writes the model only through its writers, and each write through one
## has that writer's write set, so it wakes only the holes that read its place.
## The effects go through the task's `Io({})` (`Io.effects`).
##
## ```
## search! : Str, Io({}), { hits : Writer(List(Str)), busy : Writer(Bool) } => Try({}, [Canceled])
## search! = |q, io, w| {
##     w.busy.write!(|_| Bool.True)
##     w.busy.defer!(|_| Bool.False)
##     body = Http.get("/search?q=${q}").send!(io, Http.as_text)?
##     w.hits.write!(|_| body.split_on("\n"))
##     Ok({})
## }
## ```
##
## Writer `k` names token `k` (from 0) of the writer tokens of the handler or
## task node that starts the task: `>hits`, `>busy`, a group `>busy+error`
## (one write, one refresh, the union of its paths), or `>/` (the whole model).
## boink writes the tokens and the writers from one path list; in L3 the index
## and the token are written apart (a promise). A writer with no token writes
## the task's own set. A child task started on the effects `Io` writes through
## the writers it captures, with their sets.
Writer(a) :: {
	access! : U32, (a -> a) => [Value(a), Wrote, Canceled],
}.{

	## Writer `k` of the task of `io`, through `lens`.
	of : Io(s), U32, Lens(s, a) -> Writer(a)
	of = |io, k, lens| { access!: Io.writer_access(io, k, lens) }

	## Change the place now, as `Io.write!`.
	write! : Writer(a), (a -> a) => {}
	write! = |w, f| {
		_ = (w.access!)(0, f)
		{}
	}

	## Change the place when the current scope ends, as `Io.defer!`.
	defer! : Writer(a), (a -> a) => {}
	defer! = |w, f| {
		_ = (w.access!)(1, f)
		{}
	}

	## Read the place now through `g`, as `Io.read!`.
	read! : Writer(a), (a -> b) => b
	read! = |w, g|
		match (w.access!)(2, |a| a) {
			Value(a) => g(a)
			_ => crash "Writer.read!: the host gave no value"
		}

	## Wait until `g` of the place is `Ok`, as `Io.when!`: a cancellation point,
	## then `g` again after each write to the model.
	when! : Writer(a), (a -> Try(b, e)) => Try(b, [Canceled])
	when! = |w, g| {
		match (w.access!)(4, |a| a) {
			Canceled => return Err(Canceled)
			_ => {}
		}
		var $got = w.read!(g)
		while $got.is_err() {
			match (w.access!)(3, |a| a) {
				Value(a) => {
					$got = g(a)
				}
				_ => return Err(Canceled)
			}
		}
		match $got {
			Ok(b) => Ok(b)
			Err(_) => Err(Canceled)
		}
	}
}
