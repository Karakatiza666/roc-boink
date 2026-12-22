import Io
import Lens
import Loaded
import Query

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

	## Writer `k` of the task of `io`, through `get` and `over`, which take the env of each
	## read and write (docs/EFFECT_DESIGN.md 7). For the effects of a component: the place
	## of a bind is found again at each write, so a row that moved keeps its writes.
	placed : Io(s), U32, (s, List(U64) -> a), (s, List(U64), (a -> a) -> s) -> Writer(a)
	placed = |io, k, get, over| { access!: Io.placed_access(io, k, get, over) }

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

	## A task that waits `ms` milliseconds, then changes the place with `f`. Under a key of
	## `latest!` it is a debounce: `ctx.at(text).debounce!(key, ms, f)` in a template is
	## `ctx.at(text).latest!(key, Writer.late(ms, f))`.
	late : U64, (a -> a) -> (Io({}), Writer(a) => Try({}, [Canceled]))
	late = |ms, f| |io, w| {
		io.sleep!(ms)?
		w.write!(f)
		Ok({})
	}

	## The task of `<boink:query>` in a page or a layout: when `key` is due in the cache, load
	## it with `load!` and write the result. `View.query` is the node of an app; here boink
	## writes the node, with one writer, so a load wakes only the readers of the cache.
	load_due : Str, U64, (Str, Io({}) => Try(a, [Canceled, ..e])) -> (Io({}), Writer(Query(a, [Canceled, ..e])) => Try({}, [Canceled]))
	load_due = |key, max_age_ms, load!| |io, w| {
		now = io.now!()
		if w.read!(|q| q.due(key, max_age_ms, now)) {
			w.write!(|q| q.started(key, now))
			match load!(key, io) {
				Err(Canceled) => {}
				result => {
					at = io.now!()
					w.write!(|q| q.finished(key, result, at))
				}
			}
		}
		Ok({})
	}

	## The task of a load on the writer of its cache (docs/LOAD_DESIGN.md 3.7). For `Ok(k)`: when
	## the entry of `k` is due, it writes `started`, runs `load!` and writes `finished`, with a
	## `defer!` of `stopped` for a cancel or a crash; a shown node in a sweep writes `mark`; a
	## load that runs is joined. For an `Err` it does nothing. `View.load` runs it on `Ctx.root`,
	## the code that boink writes on `Ctx.top`.
	load : Try(k, w), (k, Io({}) => Try(a, [Canceled, ..e])) -> (Io({}), Writer(Loaded(k, a, [Canceled, ..e])) => Try({}, [Canceled])) where [k.is_eq : k, k -> Bool]
	load = |key, load!| |io, w|
		match key {
			Ok(k) => {
				now = io.now!()
				match w.read!(|q| q.due(k, now)) {
					Fresh => {}
					Join => {}
					Mark => w.write!(|q| q.mark(k))
					Load => {
						# No wait between the read of `due` and this write: two nodes that mount together start one load.
						w.write!(|q| q.started(k, now))
						run = w.read!(|q| q.last_run())
						w.defer!(|q| q.stopped(k, run))
						result = load!(k, io)
						at = io.now!()
						w.write!(|q| q.finished(k, run, result, at))
					}
				}
				Ok({})
			}
			Err(_) => Ok({})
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
