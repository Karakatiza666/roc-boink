import core.Io

## Timers for tasks (DESIGN.md "Batch 3C"). No handles: the task that runs a
## timer owns it, so canceling the task (hiding its node, a new key) stops it.
##
## When to use which: `Dvui.every` for a model write per tick (a clock face);
## `Timer.every!` for work per tick (polling, sampling); `Timer.debounce!` (or
## `on_input_latest` with a sleep) to wait until the input settles.
Timer :: [].{

	## Run `tick!` every `ms` milliseconds, with the tick's number (1, 2, ...),
	## until it fails or the task is canceled. The schedule does not drift: tick
	## n is due at start + n * ms on the monotonic clock, however long each tick
	## took. A tick that is late by a whole period is skipped, not queued (the
	## numbers then jump).
	every! : Io(s), U64, (U64, Io(s) => Try({}, [Canceled, ..e])) => Try({}, [Canceled, ..e])
	every! = |io, ms, tick!| {
		period = if (ms == 0) 1 else ms
		start = Timer.monotonic!(io)
		var $n = 1
		while Bool.True {
			due = start + $n * period
			now = Timer.monotonic!(io)
			if now < due {
				io.sleep!(due - now)?
			}
			tick!($n, io)?
			# Skip the ticks whose time has already passed.
			after = Timer.monotonic!(io)
			late = if (after > due) (after - due) // period else 0
			$n = $n + 1 + late
		}
	}

	## Run `task!` after `ms` milliseconds of quiet: a new `debounce!` with the
	## same key (in the same key table: this item, or the top level) cancels the
	## waiting one. `ctx.debounce!` for tasks.
	debounce! : Io(s), Str, U64, (Io(s) => Try({}, [Canceled, ..e])) => {}
	debounce! = |io, key, ms, task!|
		io.latest!(
			key,
			|c| {
				c.sleep!(ms)?
				task!(c)
			},
		)

	## Milliseconds on a monotonic clock (not the wall clock: it never jumps
	## when the system time changes). Only differences mean something. The
	## virtual clock in the simulation host.
	monotonic! : Io(s) => U64
	monotonic! = |io| io.op!(18, 0, "", []).num
}
