import Motion

## A play head on a time line (docs/KEYFRAMES_DESIGN.md 1.3): held in the model and stepped
## by a frame subscription, as `Motion`. The tracks are not in the model: the view gives their
## keys and reads them at the play head. It is pure and deterministic in the time.
##
## ```roc
## Model : { show : Timeline }
## # init:    { show: Timeline.new({ duration: 3000 }).play() }
## # .boink:  {#if show.moving()}<boink:frame on={|t| show = show.step(t)} />{/if}
## # track:   show.eased(CubicOut, [(0, 300.0), (0.6, 0.0)])
## ```
##
## A time line has passes of `duration` ms: `repeat` of them, or `Forever`. With `alternate`
## each second pass runs from 1 to 0. `play`, `reverse` and `seek` take effect at the next
## `step(t)`: that frame gives the place it had, and the head moves from there.
Timeline :: {
	duration : F64,
	# 0 is `Forever`.
	repeat : U64,
	alternate : Bool,
	head : F64,
	from : F64,
	start : F64,
	forward : Bool,
	phase : [Settled, Pending, Running],
}.{
	is_eq : _

	Options := { duration : U64 ?? 400, repeat : [Times(U64), Forever] ?? Times(1), alternate : Bool ?? Bool.False }

	## A time line that stands at 0, with passes of `duration` ms (400, at least 1), `repeat`
	## `Times(n)` (`Times(1)`, at least 1) or `Forever`, and `alternate` (false).
	new : Options -> Timeline
	new = |o| {
		duration: U64.max(o.duration, 1).to_f64(),
		repeat: match o.repeat {
			Times(n) => U64.max(n, 1)
			Forever => 0
		},
		alternate: o.alternate,
		head: 0.0,
		from: 0.0,
		start: 0.0,
		forward: Bool.True,
		phase: Settled,
	}

	## Go on forward from the play head. At the end it starts at 0.
	play : Timeline -> Timeline
	play = |m| if (m.phase != Settled and m.forward) m else go(m, if (m.head >= total(m)) 0.0 else m.head, Bool.True)

	## Go on back from the play head. At 0 it starts at the end; a `Forever` has no end, so
	## it stays at 0.
	reverse : Timeline -> Timeline
	reverse = |m|
		if m.phase != Settled and !m.forward {
			m
		} else if m.head > 0.0 {
			go(m, m.head, Bool.False)
		} else if m.repeat == 0 {
			{ ..m, phase: Settled }
		} else {
			go(m, total(m), Bool.False)
		}

	## Set the play head to `ms`, kept from 0 to the end. A time line that moves goes on from there.
	seek : Timeline, F64 -> Timeline
	seek = |m, ms| {
		to = F64.min(F64.max(ms, 0.0), total(m))
		if (m.phase == Settled) { ..m, head: to } else go(m, to, m.forward)
	}

	## Stay at the play head.
	stop : Timeline -> Timeline
	stop = |m| { ..m, phase: Settled }

	## Go to the end and stay (a `Forever`: to 0).
	finish : Timeline -> Timeline
	finish = |m| { ..m, head: if (m.repeat == 0) 0.0 else total(m), phase: Settled }

	## Move the play head to time `t` (ms of the host clock: the frame subscription's time).
	## It settles at the end, or at 0 when it goes back.
	step : Timeline, F64 -> Timeline
	step = |m, t|
		match m.phase {
			Settled => m
			Pending => { ..m, start: t, phase: Running }
			Running => {
				elapsed = F64.max(t - m.start, 0.0)
				if m.forward {
					to = m.from + elapsed
					if (to >= total(m)) { ..m, head: total(m), phase: Settled } else { ..m, head: to }
				} else {
					to = m.from - elapsed
					if (to <= 0.0) { ..m, head: 0.0, phase: Settled } else { ..m, head: to }
				}
			}
		}

	## It moves: keep the frame subscription mounted.
	moving : Timeline -> Bool
	moving = |m| m.phase != Settled

	## The play head, in ms from the start of the first pass.
	head : Timeline -> F64
	head = |m| m.head

	## The place in the pass, 0 to 1 (a pass that alternates goes back to 0).
	value : Timeline -> F64
	value = |m| {
		passes = m.head / m.duration
		# At the end the place is the end of the last pass, not the start of one more.
		k = if (m.repeat != 0 and m.head >= total(m)) m.repeat - 1 else F64.to_u64_wrap(passes)
		f = passes - k.to_f64()
		if (m.alternate and k % 2 == 1) 1.0 - f else f
	}

	## The number of a track of keys `(place, value)`, in the order of their places: linear
	## between two keys, constant before the first and after the last (0 for no key).
	keys : Timeline, List((F64, F64)) -> F64
	keys = |m, ks| eased(m, Linear, ks)

	## As `keys`, with the easing on each segment.
	eased : Timeline, Motion.Easing, List((F64, F64)) -> F64
	eased = |m, easing, ks| track(easing, ks, value(m))

	## The length of all passes, in ms.
	total : Timeline -> F64
	total = |m| if (m.repeat == 0) F64.infinity else m.duration * m.repeat.to_f64()

	go : Timeline, F64, Bool -> Timeline
	go = |m, at_ms, forward| { ..m, head: at_ms, from: at_ms, forward, phase: Pending }

	track : Motion.Easing, List((F64, F64)), F64 -> F64
	track = |easing, ks, p| {
		var $a = match ks.first() {
			Ok(k) => k
			Err(_) => (0.0, 0.0)
		}
		for (t, v) in ks {
			(t0, v0) = $a
			if t > p {
				return if (p <= t0) v0 else v0 + (v - v0) * Motion.ease(easing, (p - t0) / (t - t0))
			}
			$a = (t, v)
		}
		$a.1
	}
}

# One pass forward: the first step after `play` is the start; it settles at the end and stays.
expect {
	a = Timeline.new({ duration: 100 }).play()
	b = a.step(1000.0)
	end = b.step(1100.0)
	[a, b, b.step(1025.0), b.step(1050.0), end, end.step(1500.0)].map(|m| m.head()) == [0.0, 0.0, 25.0, 50.0, 100.0, 100.0]
		and a.moving() and b.step(1099.0).moving() and !end.moving()
		and end.value() == 1.0 and b.step(9000.0).value() == 1.0
}

# The defaults: one pass of 400 ms, at 0, not moving.
expect {
	a = Timeline.new({})
	!a.moving() and a.head() == 0.0 and a.value() == 0.0 and a.finish().head() == 400.0 and a.step(10.0) == a
}

# A duration of 0 and a repeat of 0 are 1.
expect {
	a = Timeline.new({ duration: 0, repeat: Times(0) }).finish()
	a.head() == 1.0 and a.value() == 1.0
}

# Alternate: the second pass plays back, and an even count ends at 0.
expect {
	a = Timeline.new({ duration: 100, repeat: Times(2), alternate: Bool.True }).play().step(0.0)
	[a.step(25.0), a.step(100.0), a.step(125.0), a.step(200.0)].map(|m| m.value()) == [0.25, 1.0, 0.75, 0.0]
}

# Without alternate each pass starts at 0, and the last one ends at 1.
expect {
	a = Timeline.new({ duration: 100, repeat: Times(3) }).play().step(0.0)
	[a.step(100.0), a.step(125.0), a.step(300.0)].map(|m| m.value()) == [0.0, 0.25, 1.0]
}

# Reverse goes back from the play head, not from the end; it settles at 0.
expect {
	a = Timeline.new({ duration: 100 }).play().step(0.0).step(60.0).reverse()
	b = a.step(70.0)
	[a.head(), b.head(), b.step(100.0).head(), b.step(130.0).head()] == [60.0, 60.0, 30.0, 0.0]
		and b.step(129.0).moving() and !b.step(130.0).moving()
}

# Reverse at 0 starts at the end; play at the end starts at 0.
expect {
	a = Timeline.new({ duration: 100, repeat: Times(2) })
	back = a.reverse().step(0.0).step(50.0)
	back.head() == 150.0 and a.finish().play().head() == 0.0
}

# A `Forever` moves on, stays at 0 on `reverse` and finishes at 0.
expect {
	a = Timeline.new({ duration: 100, repeat: Forever })
	b = a.play().step(0.0).step(100050.0)
	b.moving() and b.value() == 0.5 and b.finish().head() == 0.0 and !b.finish().moving() and a.reverse() == a
}

# `play` and `reverse` again in the same direction change nothing.
expect {
	a = Timeline.new({ duration: 100 }).play().step(0.0).step(40.0)
	b = a.reverse().step(50.0).step(60.0)
	a.play() == a and b.reverse() == b
}

# `stop` stays; `seek` moves the head, inside the time line, and a move goes on from there.
expect {
	a = Timeline.new({ duration: 100 }).play().step(0.0).step(30.0)
	s = a.stop()
	s.step(500.0).head() == 30.0
		and s.seek(90.0).head() == 90.0 and !s.seek(90.0).moving()
		and s.seek(-5.0).head() == 0.0 and s.seek(500.0).head() == 100.0
		and a.seek(80.0).step(40.0).step(50.0).head() == 90.0
}

# Tracks: linear between two keys, constant outside them, eased on each segment.
expect {
	a = Timeline.new({ duration: 100 })
	ks = [(0.2, 10.0), (0.5, 20.0), (1, 0.0)]
	[0.0, 20.0, 35.0, 50.0, 75.0, 100.0].map(|ms| a.seek(ms).keys(ks)) == [10.0, 10.0, 15.0, 20.0, 10.0, 0.0]
		and a.seek(75.0).eased(QuadIn, ks) == 15.0
		and a.seek(75.0).keys([]) == 0.0
}
