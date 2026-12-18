## A value that moves over time (docs/ANIMATION_DESIGN.md 3.4, 8.7): a tween or a spring,
## held in the model and stepped by a frame subscription. It is pure and deterministic in
## the time: `step(t)` gives the same value at the same `t`, whatever frames came before, so
## the values at virtual times of a test are exact.
##
## ```roc
## Model : { bar : Motion.Tween }
## # handler: { ..m, bar: m.bar.to(0.8) }
## # view:    Html.show(|m| m.bar.moving(), Html.on_frame(|t, m| { ..m, bar: m.bar.step(t) }))
## # .boink:  {#if bar.moving()}<boink:frame on={|t| bar = bar.step(t)} />{/if}
## ```
##
## `to(x)` sets a new target; the motion starts at the next `step(t)` (that frame gives the
## value it had) and runs from there. A new target while it moves starts from the value it
## has (a spring keeps its velocity). The frame subscription is mounted only while
## `moving()`, so the host is idle when the value settled.
Motion :: {
	kind : [Tween(F64, [Linear, QuadIn, QuadOut, QuadInOut, CubicIn, CubicOut, CubicInOut, SineIn, SineOut, SineInOut]), Spring(F64, F64, F64)],
	value : F64,
	target : F64,
	from : F64,
	velocity : F64,
	kick : F64,
	start : F64,
	phase : [Settled, Pending, Running],
}.{
	is_eq : _

	## The easing curve of a tween (Svelte's `svelte/easing` names).
	Easing : [Linear, QuadIn, QuadOut, QuadInOut, CubicIn, CubicOut, CubicInOut, SineIn, SineOut, SineInOut]

	## A motion made by `tween` (a name for the model's type).
	Tween : Motion

	## A motion made by `spring` (a name for the model's type).
	Spring : Motion

	TweenOptions := { value : F64 ?? 0.0, duration : U64 ?? 400, easing : [Linear, QuadIn, QuadOut, QuadInOut, CubicIn, CubicOut, CubicInOut, SineIn, SineOut, SineInOut] ?? Linear }

	## A tween from `value` (0) that goes to each new target in `duration` ms (400) along
	## `easing` (`Linear`).
	tween : TweenOptions -> Motion
	tween = |o| settled(Tween(o.duration.to_f64(), o.easing), o.value)

	SpringOptions := { value : F64 ?? 0.0, stiffness : F64 ?? 170.0, damping : F64 ?? 26.0, precision : F64 ?? 0.01 }

	## A spring from `value` (0): a mass of 1 on a spring of `stiffness` (170, in N/m) with
	## `damping` (26, in N s/m); time in seconds. It settles when the distance to the target
	## and the velocity (per second) are both below `precision` (0.01). Its value at a time is
	## the exact solution, not a step by step integration. `stiffness` must be above 0.
	spring : SpringOptions -> Motion
	spring = |o| settled(Spring(o.stiffness, o.damping, o.precision), o.value)

	## Go to `target`. The motion starts at the next `step`. The same target as now changes nothing.
	to : Motion, F64 -> Motion
	to = |m, x|
		if x == m.target {
			m
		} else {
			{ ..m, target: x, from: m.value, kick: m.velocity, phase: Pending }
		}

	## Jump to `value`: no motion, settled.
	set : Motion, F64 -> Motion
	set = |m, x| { ..m, value: x, target: x, from: x, velocity: 0.0, kick: 0.0, phase: Settled }

	## The value at time `t` (ms of the host clock: the frame subscription's time). The first
	## step after `to` marks the start; a time before the start counts as the start.
	step : Motion, F64 -> Motion
	step = |m, t|
		match m.phase {
			Settled => m
			Pending => at({ ..m, start: t, phase: Running }, t)
			Running => at(m, t)
		}

	## It has not settled yet: keep the frame subscription mounted.
	moving : Motion -> Bool
	moving = |m| m.phase != Settled

	## The value now.
	value : Motion -> F64
	value = |m| m.value

	## The value it goes to.
	target : Motion -> F64
	target = |m| m.target

	## The velocity now, per second (a spring; 0 for a tween).
	velocity : Motion -> F64
	velocity = |m| m.velocity

	settled : [Tween(F64, Motion.Easing), Spring(F64, F64, F64)], F64 -> Motion
	settled = |kind, v| { kind, value: v, target: v, from: v, velocity: 0.0, kick: 0.0, start: 0.0, phase: Settled }

	## The motion of a running segment at time `t`.
	at : Motion, F64 -> Motion
	at = |m, t| {
		elapsed = F64.max(t - m.start, 0.0)
		match m.kind {
			Tween(duration, easing) =>
				if elapsed >= duration {
					{ ..m, value: m.target, from: m.target, velocity: 0.0, kick: 0.0, phase: Settled }
				} else {
					{ ..m, value: m.from + (m.target - m.from) * ease(easing, elapsed / duration) }
				}
			Spring(stiffness, damping, precision) => {
				(d, v) = oscillate(m.from - m.target, m.kick, stiffness, damping, elapsed / 1000.0)
				if F64.abs(d) < precision and F64.abs(v) < precision {
					{ ..m, value: m.target, from: m.target, velocity: 0.0, kick: 0.0, phase: Settled }
				} else {
					{ ..m, value: m.target + d, velocity: v }
				}
			}
		}
	}

	## A damped spring of mass 1: the distance to the target and the velocity after `s`
	## seconds, from distance `d0` and velocity `v0`.
	oscillate : F64, F64, F64, F64, F64 -> (F64, F64)
	oscillate = |d0, v0, k, c, s| {
		w0 = F64.sqrt(k)
		zeta = c / (2.0 * w0)
		if zeta < 1.0 {
			wd = w0 * F64.sqrt(1.0 - zeta * zeta)
			e = exp(-zeta * w0 * s)
			a = d0
			b = (v0 + zeta * w0 * d0) / wd
			cs = F64.cos(wd * s)
			sn = F64.sin(wd * s)
			(e * (a * cs + b * sn), e * ((b * wd - zeta * w0 * a) * cs - (a * wd + zeta * w0 * b) * sn))
		} else if zeta == 1.0 {
			e = exp(-w0 * s)
			b = v0 + w0 * d0
			(e * (d0 + b * s), e * (b - w0 * (d0 + b * s)))
		} else {
			r = w0 * F64.sqrt(zeta * zeta - 1.0)
			r1 = -zeta * w0 + r
			r2 = -zeta * w0 - r
			c2 = (v0 - r1 * d0) / (r2 - r1)
			c1 = d0 - c2
			e1 = exp(r1 * s)
			e2 = exp(r2 * s)
			(c1 * e1 + c2 * e2, r1 * c1 * e1 + r2 * c2 * e2)
		}
	}

	exp : F64 -> F64
	exp = |x| F64.pow(F64.e, x)

	## The easing curves of `svelte/easing`, from 0 at `p` 0 to 1 at `p` 1.
	ease : Motion.Easing, F64 -> F64
	ease = |easing, p|
		match easing {
			Linear => p
			QuadIn => p * p
			QuadOut => -p * (p - 2.0)
			QuadInOut => if (p < 0.5) 2.0 * p * p else -1.0 + (4.0 - 2.0 * p) * p
			CubicIn => p * p * p
			CubicOut => {
				f = p - 1.0
				f * f * f + 1.0
			}
			CubicInOut =>
				if p < 0.5 {
					4.0 * p * p * p
				} else {
					f = 2.0 * p - 2.0
					0.5 * f * f * f + 1.0
				}
			SineIn => 1.0 - F64.cos(p * F64.pi / 2.0)
			SineOut => F64.sin(p * F64.pi / 2.0)
			SineInOut => -0.5 * (F64.cos(F64.pi * p) - 1.0)
		}
}

# A tween at fixed times: the start is the first step after `to`.
expect {
	a = Motion.tween({ duration: 200 }).to(1.0)
	b = a.step(1000.0)
	[a.value(), b.value(), b.step(1050.0).value(), b.step(1100.0).value(), b.step(1150.0).value(), b.step(1200.0).value()]
		== [0.0, 0.0, 0.25, 0.5, 0.75, 1.0]
}

# Deterministic in t: the frames before do not change the value.
expect {
	a = Motion.tween({ duration: 200, easing: CubicOut }).to(1.0).step(0.0)
	a.step(16.0).step(33.0).step(70.0).step(120.0).value() == a.step(120.0).value()
}

# Moving until the end; settled at and after it, with the target as the value.
expect {
	a = Motion.tween({ value: 2.0, duration: 100 })
	b = a.to(4.0)
	c = b.step(0.0)
	[a.moving(), b.moving(), c.moving(), c.step(99.0).moving(), c.step(100.0).moving(), c.step(500.0).moving()]
		== [Bool.False, Bool.True, Bool.True, Bool.True, Bool.False, Bool.False]
		and c.step(100.0).value() == 4.0
		and c.step(500.0).step(600.0).value() == 4.0
}

# A step of a settled motion and the same target change nothing.
expect {
	a = Motion.tween({ value: 3.0 })
	a.step(10.0) == a and a.to(3.0) == a and !a.to(3.0).moving()
}

# A time before the start counts as the start.
expect Motion.tween({ duration: 100 }).to(1.0).step(500.0).step(400.0).value() == 0.0

# Retarget mid-way: from the value it has, at the next step.
expect {
	a = Motion.tween({ duration: 200 }).to(1.0).step(0.0).step(100.0)
	b = a.to(0.0)
	c = b.step(120.0)
	[a.value(), b.value(), c.value(), c.step(220.0).value(), c.step(320.0).value()]
		== [0.5, 0.5, 0.5, 0.25, 0.0]
		and !c.step(320.0).moving()
}

# `set` jumps and settles.
expect {
	a = Motion.tween({}).to(1.0).step(0.0).step(100.0).set(7.0)
	a.value() == 7.0 and !a.moving() and a.target() == 7.0
}

# The easings: 0 at 0, 1 at 1, and known middle values.
expect {
	all = [Linear, QuadIn, QuadOut, QuadInOut, CubicIn, CubicOut, CubicInOut, SineIn, SineOut, SineInOut]
	ends = all.all(|e| F64.abs(Motion.ease(e, 0.0)) < 0.000000001 and F64.abs(Motion.ease(e, 1.0) - 1.0) < 0.000000001)
	ends
		and Motion.ease(QuadIn, 0.5) == 0.25
		and Motion.ease(QuadOut, 0.5) == 0.75
		and Motion.ease(CubicIn, 0.5) == 0.125
		and Motion.ease(CubicOut, 0.5) == 0.875
		and Motion.ease(CubicInOut, 0.25) == 0.0625
		and Motion.ease(QuadInOut, 0.75) == 0.875
		and F64.abs(Motion.ease(SineInOut, 0.5) - 0.5) < 0.000000001
}

# An eased tween: CubicOut at half time is 0.875 of the way.
expect Motion.tween({ duration: 200, easing: CubicOut }).to(10.0).step(0.0).step(100.0).value() == 8.75

# A critically damped spring (stiffness 100, damping 20) at fixed times: d(s) = (1 + 10 s) e^(-10 s).
expect {
	a = Motion.spring({ stiffness: 100.0, damping: 20.0 }).to(1.0).step(0.0)
	got = a.step(100.0)
	want = 1.0 - 2.0 * Motion.exp(-1.0)
	F64.abs(got.value() - want) < 0.000000001 and got.moving()
}

# An underdamped spring overshoots and comes back; deterministic in t; it settles.
expect {
	a = Motion.spring({ stiffness: 170.0, damping: 10.0 }).to(1.0).step(0.0)
	peak = a.step(250.0).value()
	same = a.step(50.0).step(130.0).step(250.0).value() == peak
	end = a.step(5000.0)
	peak > 1.0 and same and !end.moving() and end.value() == 1.0
}

# An overdamped spring does not overshoot.
expect {
	a = Motion.spring({ stiffness: 100.0, damping: 50.0 }).to(1.0).step(0.0)
	v1 = a.step(100.0).value()
	v2 = a.step(400.0).value()
	v1 > 0.0 and v1 < v2 and v2 < 1.0
}

# A spring retargeted mid-way keeps its velocity: it still goes up for a while.
expect {
	a = Motion.spring({ stiffness: 100.0, damping: 20.0 }).to(1.0).step(0.0).step(100.0)
	b = a.to(0.0).step(100.0)
	a.velocity() > 0.0 and F64.abs(b.velocity() - a.velocity()) < 0.000000001 and b.step(110.0).value() > a.value()
}

# The settle threshold: moving while the distance or the velocity is at the precision or above.
expect {
	a = Motion.spring({ stiffness: 100.0, damping: 20.0, precision: 0.5 }).to(1.0).step(0.0)
	# At 100 ms the distance is 2 e^-1 = 0.74 (moving); at 300 ms 4 e^-3 = 0.2 and the velocity 100 * 0.3 e^-3 = 1.49 (moving); at 600 ms 7 e^-6 = 0.017, velocity 60 e^-6 = 0.149 (settled).
	[a.step(100.0).moving(), a.step(300.0).moving(), a.step(600.0).moving()] == [Bool.True, Bool.True, Bool.False]
}
