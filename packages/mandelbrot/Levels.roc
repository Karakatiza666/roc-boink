import bigfloat.BigFloat
import floatexp.FloatExp
import Camera
import Orbit

## The plan of the octave levels: which grid to draw next, which part of it, and which grids a
## frame shows. It holds no buffer and runs no kernel, so `roc test` covers it.
##
## A level `j` is a grid of the size of the surface with pixel step `step * 2^j` of its
## `Lattice`. The center of a level is on the lattice of its own step, counted from the point of
## the lattice, so every point of level `j + 1` is a point of level `j`. As for a picture, the
## grid pixel `(width // 2, height // 2)` is the center, `x` goes right and `y` down.
##
## The caller keeps a `List(Level)`, asks `next` for one piece of work, does it on the GPU, and
## `put`s the level that the work makes. A frame colours from `order`.
Levels :: [].{

	## The point that all centers count from, and the pixel step of level 0.
	Lattice : { im : BigFloat, re : BigFloat, step : FloatExp }

	## A rectangle of grid pixels.
	Rect : { height : U32, width : U32, x : U32, y : U32 }

	## A grid with something in it. `at`: its center, pixel step and iteration limit. `slot`:
	## the buffer that holds it. `parts`: what is filled, rectangles that do not overlap. A
	## pixel outside them must read as nothing.
	Level : { at : Orbit.View, parts : List(Levels.Rect), slot : U32 }

	## The view that is shown, on a surface of `width` by `height` pixels.
	Screen : { height : U32, view : Orbit.View, width : U32 }

	## The zoom in octaves a second (above 0 is out), and the point that stays where it is: the
	## pointer, in pixels right of and above the middle of the surface.
	Motion : { octaves : F64, x : F64, y : F64 }

	## `octave_ms`: the ms that the levels of one octave take in full (0.75 of a surface): of the GPU,
	## `ms`: the ms a second for them. `slots`: how many levels may be held at once, in the
	## slots below it. A level with a higher slot is one that the caller has elsewhere, on points of
	## the lattice (its finished picture): it is read, and never written or given up. `tiles`: how many tiles the grid of a level is, at least.
	## `wait`: the ms from the choice of a tile until it shows, for a zoom out.
	Budget : { ms : F64, octave_ms : F64, slots : U32, tiles : U32, wait : F64 }

	## One piece of work. `into`: the level as it is after the work (`put` it then). `keep`: the
	## level that had this slot, when its content stays, at its own center: lay it in along.
	## `Copy`: lay the level `from`, which is finer, into it; no solving. `Tile`: solve the
	## pixels of `rect` of `into` and lay them in, with those of `from` when there is one.
	Work : [
		Nothing,
		Copy({ from : Levels.Level, into : Levels.Level, keep : [None, Some(Levels.Level)] }),
		Tile({ from : [None, Some(Levels.Level)], into : Levels.Level, keep : [None, Some(Levels.Level)], rect : Levels.Rect }),
	]

	## The layers that one `colour` dispatch reads.
	layers : U64
	layers = 5

	## A lattice that has the center of `view`, to its last bit, and its pixel step, so that the
	## view is level 0 and its picture can be one.
	lattice : Orbit.View -> Levels.Lattice
	lattice = |view| { im: view.center_im, re: view.center_re, step: view.scale }

	## The pixel step of level `j`.
	step : Levels.Lattice, I64 -> FloatExp
	step = |lat, j| { m: lat.step.m, e: lat.step.e + j.to_i32_wrap() }

	## The `j` of a level of this lattice.
	number : Levels.Lattice, Levels.Level -> I64
	number = |lat, level| level.at.scale.e.to_i64() - lat.step.e.to_i64()

	## The finest level whose pixels are not smaller than those of `view`.
	covering : Levels.Lattice, Orbit.View -> I64
	covering = |lat, view| {
		above = if (view.scale.m.to_f64() > lat.step.m.to_f64() * 1.000001) 1 else 0
		view.scale.e.to_i64() - lat.step.e.to_i64() + above
	}

	## The center of level `j` that is nearest to the center of the view of `screen` as it is
	## when a zoom about the pointer of `motion` has reached the step of that level.
	centre : Levels.Lattice, Levels.Screen, I64, Levels.Motion -> Orbit.View
	centre = |lat, screen, j, motion| {
		view = screen.view
		at = Levels.step(lat, j)
		prec = precision(lat.re.precision().max(lat.im.precision()).max(view.center_re.precision()), at.e.to_i64())
		# `p` pixels of the view, less `p` pixels of the level.
		drift = |p| exact(p * view.scale.m.to_f64(), view.scale.e, prec).minus(exact(p * at.m.to_f64(), at.e, prec))
		(dx, dy) = if (motion.octaves == 0) (0, 0) else (motion.x, motion.y)
		near = |point, origin| {
			m = exact(at.m.to_f64(), 0, prec)
			count = point.minus(origin).with_precision(prec).times_pow2(0 - at.e.to_i64()).div_by(m).plus(exact(0.5, 0, prec)).floor()
			origin.with_precision(prec).plus(count.times(m).times_pow2(at.e.to_i64()))
		}
		{
			center_im: near(view.center_im.with_precision(prec).plus(drift(dy)), lat.im),
			center_re: near(view.center_re.with_precision(prec).plus(drift(dx)), lat.re),
			limit: Camera.limit(at),
			scale: at,
		}
	}

	## The levels that a frame colours from, the first one with an outcome at a pixel wins: those
	## that are finer than the view, the nearest first (the nearest point of a finer grid is as good as a
	## sample of the view itself), then the coarser ones. At most
	## `layers` of those that have something in the view (`order_in`).
	order : List(Levels.Level), Levels.Screen -> List(Levels.Level)
	order = |levels, screen| Levels.order_in(levels, screen, Levels.layers)

	## `order` with at most `most` layers. When there are more, those go first that lie behind the ones before them, as nothing is seen of
	## them, and then the one without which the least of the view is bare, of those the last.
	order_in : List(Levels.Level), Levels.Screen, U64 -> List(Levels.Level)
	order_in = |levels, screen, most| {
		ranked = levels
			.map(|level| { level, rank: rank(grain(level, screen.view)) })
			.keep_if(|r| !shown(r.level, screen).is_empty())
		var $rest = ranked
		var $out = []
		while !$rest.is_empty() {
			best = $rest.fold({ level: no_level, rank: 1.0e18 }, |a, r| if (r.rank < a.rank) r else a)
			$out = $out.append(best.level)
			$rest = $rest.keep_if(|r| r.level.slot != best.level.slot)
		}
		left_by = |some| some.fold([screen_box(screen)], |left, level| minus(left, shown(level, screen)))
		while $out.len() > most {
			$out = {
				all = $out
				found = all.map_with_index(
					|level, i| {
						before = left_by(all.take_first(i))
						hidden = total(minus(before, shown(level, screen))) == total(before)
						{ cost: if (hidden) -1 else total(left_by(all.drop_at(i))), i }
					},
				).fold({ cost: 9223372036854775807.I64, i: 0 }, |a, r| if (r.cost <= a.cost) r else a)
				all.drop_at(found.i)
			}
		}
		$out
	}

	## Whether nothing of the part `tile` of a level in the view is on a finer level of `levels`.
	finest_there : List(Levels.Level), Levels.Screen, Levels.Level -> Bool
	finest_there = |levels, screen, tile| {
		boxes = shown(tile, screen)
		own = grain(tile, screen.view)
		levels.all(|l| grain(l, screen.view) > own * 0.999 or minus(boxes, shown(l, screen)) == boxes)
	}

	## Whether every pixel of the view has a level that fills it with pixels of at most `most`
	## pixels of the view (and not finer than a sixteenth).
	covers : List(Levels.Level), Levels.Screen, F64 -> Bool
	covers = |levels, screen, most|
		levels.fold(
			[screen_box(screen)],
			|left, level| {
				g = grain(level, screen.view)
				if (g > most * 1.000001 or g < 0.06 or left.is_empty()) left else minus(left, shown(level, screen))
			},
		).is_empty()

	## What `level`, a grid of the size of `screen`, does not have and the finer levels of
	## `levels` do not give it: at most 4 rectangles for a ring around one finer level, and for a
	## level that moved.
	missing : Levels.Level, List(Levels.Level), Levels.Screen -> List(Levels.Rect)
	missing = |level, levels, screen| {
		size = { height: screen.height, width: screen.width }
		rects(minus_all(full(size), level, levels, size))
	}

	## The slot to give up: that of the level farthest from the step of the view, of those whose
	## `j` is not in `wanted`.
	evict : List(Levels.Level), Levels.Lattice, Orbit.View, List(I64) -> [None, Some(U32)]
	evict = |levels, lat, view, wanted| {
		at = Levels.covering(lat, view)
		best = levels.fold(
			{ far: -1, slot: 0 },
			|a, level| {
				j = Levels.number(lat, level)
				far = (j - at).abs()
				if (far > a.far and !wanted.contains(j)) { far, slot: level.slot } else a
			},
		)
		if (best.far < 0) None else Some(best.slot)
	}

	## The level that a finished picture of `view` is, when its pixels are points of the lattice:
	## in the slot of the level of that step, else in a free one, else in that of the farthest level.
	picture : Levels.Lattice, List(Levels.Level), Levels.Screen, U32 -> [None, Some(Levels.Level)]
	picture = |lat, levels, screen, slots| {
		view = screen.view
		if !Levels.aligned(lat, view) {
			return None
		}
		j = Levels.covering(lat, view)
		slot = match levels.keep_if(|l| Levels.number(lat, l) == j).first() {
			Ok(old) => Some(old.slot)
			Err(_) => slot_for(lat, levels, view, slots, [j])
		}
		match slot {
			Some(id) => Some({ at: view, parts: rects(full({ height: screen.height, width: screen.width })), slot: id })
			None => None
		}
	}

	## Whether the pixels of `view` are points of the lattice.
	aligned : Levels.Lattice, Orbit.View -> Bool
	aligned = |lat, view| {
		if view.scale.m != lat.step.m {
			return Bool.False
		}
		near = Levels.centre(lat, { height: 1, view, width: 1 }, Levels.covering(lat, view), { octaves: 0, x: 0, y: 0 })
		near.center_im == view.center_im and near.center_re == view.center_re
	}

	## The work for a coarse cover of the view alone (the first goal of `next`): for a jump.
	cover : Levels.Lattice, List(Levels.Level), Levels.Screen, U32 -> Levels.Work
	cover = |lat, levels, screen, slots| {
		if screen.width == 0 or screen.height == 0 or Levels.covers(levels, screen, 16) {
			return Nothing
		}
		j = Levels.covering(lat, screen.view) + 2
		work(lat, levels, screen, { octaves: 0, x: 0, y: 0 }, { ms: 1, octave_ms: 1, slots, tiles: 1, wait: 0 }, { j, part: Seen }, [j])
	}

	## The work for the pixels of the view itself, for a render: what a picture takes as its own (`Render.move!`). `Nothing`
	## when they are there, or are no points of the lattice.
	exact_work : Levels.Lattice, List(Levels.Level), Levels.Screen, U32 -> Levels.Work
	exact_work = |lat, levels, screen, slots| {
		if screen.width == 0 or screen.height == 0 or !Levels.aligned(lat, screen.view) {
			return Nothing
		}
		j = Levels.covering(lat, screen.view)
		match work(lat, levels, screen, { octaves: 0, x: 0, y: 0 }, { ms: 1, octave_ms: 1, slots, tiles: 1, wait: 0 }, { j, part: Seen }, [j, j + 1, j + 2]) {
			# A new level goes to the limit of `screen` at once; one with pixels in it has their limit.
			Tile({ from, into, keep: None, rect }) => Tile({ from, into: { ..into, at: { ..into.at, limit: into.at.limit.max(screen.view.limit) } }, keep: None, rect })
			found => found
		}
	}

	## The rows of the grid that `into` has filled and `old` has not, when `old` is the same grid, with less in it, in the same slot.
	changed : [None, Some(Levels.Level)], Levels.Level -> [None, Some({ from : U32, rows : U32 })]
	changed = |old, into|
		match old {
			Some(was) if was.slot == into.slot and was.at.scale == into.at.scale and was.at.center_re == into.at.center_re and was.at.center_im == into.at.center_im => {
				fresh = hull(minus(boxes_of(into.parts), boxes_of(was.parts)))
				Some({ from: fresh.y0.to_u32_wrap(), rows: (fresh.y1 - fresh.y0).to_u32_wrap() })
			}
			_ => None
		}

	## Whether a level within 4 octaves of the step of the view has a part of it. When none has, the
	## view is a jump, and a new lattice (of its own pixels) serves it better than the old one.
	touches : List(Levels.Level), Levels.Screen -> Bool
	touches = |levels, screen|
		levels.any(
			|level| {
				g = grain(level, screen.view)
				g > 0.06 and g < 16.1 and !shown(level, screen).is_empty()
			},
		)

	## `levels` with `level` in the place of the one that had its slot.
	put : List(Levels.Level), Levels.Level -> List(Levels.Level)
	put = |levels, level| levels.keep_if(|l| l.slot != level.slot).append(level)

	## How far ahead a zoom out draws, in octaves: a piece must be there when the view comes to it, and until then the view goes on for the
	## time that a tile takes to show (`Budget.wait`, 0.1 s at least) and 0.1 s more. At most 2.5: what is farther away is too coarse now.
	lead : Levels.Motion, Levels.Budget -> F64
	lead = |motion, budget| (0.1 + (0.1 + budget.wait.max(100) / 1000) * motion.octaves).min(2.5)

	## Where a zoom out that is about to end comes to rest, when that has the step of a level: its
	## pixels are the finished picture. A glide of `octaves` a second has 0.17 of them left (`Camera.glided`).
	landing : Levels.Lattice, Levels.Screen, Levels.Motion -> [None, Some(Levels.Screen)]
	landing = |lat, screen, motion| {
		left = motion.octaves * 0.17
		if left <= 0 or left > 0.1 {
			return None
		}
		end = later(lat, screen, motion, (2.0.F64).pow(left))
		ratio = Levels.step(lat, Levels.covering(lat, end.view)).div_by(end.view.scale).to_f64()
		if (ratio < 1.0001) Some(end) else if (ratio > 1.9998) Some({ ..end, view: { ..end.view, scale: end.view.scale.times(FloatExp.from_f64(0.9998)) } }) else None
	}

	## The view that a glide ends on: `octaves` a second has 0.17 of them left (`Camera.glided`).
	bound : Levels.Lattice, Levels.Screen, Levels.Motion -> Levels.Screen
	bound = |lat, screen, motion| if (motion.octaves == 0) screen else later(lat, screen, motion, (2.0.F64).pow(motion.octaves * 0.17))

	## The finest step of a zoom in that `budget` has the time for, in octaves coarser than the pixels of its end: all
	## of a surface an octave for 0, and a quarter and a sixteenth of one for 1.
	finest : Levels.Motion, Levels.Budget -> I64
	finest = |motion, budget| {
		fits = |part| motion.octaves.abs() * budget.octave_ms * part / 0.75 <= budget.ms
		if (fits(1)) 0 else if (fits(0.3125)) 1 else 2
	}

	## The next piece of work of a zoom in. The view goes to its end (`bound`), and all that is drawn for it on the way stays good, so
	## that is what is drawn, and not the views before it, which are over sooner than their pixels are done: first
	## with pixels of 4 to 8 of its own, a sixteenth of a surface or less, then twice as fine, then with its own; what
	## is there is not drawn again. So the view gets sharper from the pointer outward from the first frames on, however heavy it is.
	## Then all of the level after that, for the next turn of the wheel. A coarser step takes the slot
	## of a finer one, never the other way round, and none takes one that the view of now needs.
	inward : Levels.Lattice, List(Levels.Level), Levels.Screen, Levels.Motion, Levels.Budget -> Levels.Work
	inward = |lat, levels, screen, motion, budget| {
		then = Levels.bound(lat, screen, motion)
		(at, to) = (Levels.covering(lat, screen.view), Levels.covering(lat, then.view))
		low = Levels.finest(motion, budget)
		bare = if (Levels.covers(levels, screen, 16)) [] else [{ j: at + 2, part: Seen }]
		fine = |seen, g| Levels.covers(levels, seen, (2.0.F64).pow((g + 1).to_f64()))
		# At the end of the glide, or in a slow one, the two views are about the same, and that of now is the wider one.
		close = motion.octaves > -1.5
		steps = [2.I64, 1, 0]
			.keep_if(|g| g >= low and !(fine(then, g) and (!close or fine(screen, g))))
			.map(|g| { j: to + g, part: if (close and !fine(screen, g)) Seen else At(then) })
		goals = bare.concat(steps).concat(if (low == 0) [{ j: to - 1, part: Whole }] else [])
		for goal in goals {
			wanted = [at, at + 1].concat(bare.map(|b| b.j)).concat([2.I64, 1, 0, -1].map(|g| to + g).keep_if(|j| j >= goal.j))
			match work(lat, levels, screen, motion, budget, goal, wanted) {
				Nothing => {}
				# A pointer that moves leaves a strip bare at the edge of a level that is there: the view of now does
				# not see it yet, and it may be less by then.
				Tile({ rect: r, .. }) if goal.j == to and close and fine(screen, 0) and r.width.to_u64() * r.height.to_u64() * 8 < screen.width.to_u64() * screen.height.to_u64() => {}
				found => return found
			}
		}
		Nothing
	}

	## What `next` takes for a zoom out on a GPU that draws the levels of one octave in `gpu` ms of its own, and in `clock` ms by the clock: all
	## of what comes in between is in that, so they may take 0.7 of the time, and a tile takes about 100 ms at most, as the view goes on
	## meanwhile. `wait` is that of `Budget`. The wait for a tile does not get shorter with the tile, so on a machine that is busy a tile is not cut for it.
	pressed : { clock : F64, gpu : F64, wait : F64 }, U32 -> Levels.Budget
	pressed = |{ clock, gpu, wait }, slots| { ms: 700 * gpu / clock.max(0.001), octave_ms: gpu, slots, tiles: (clock.min(gpu * 3) / 75).max(4).min(32).floor_to_i64_try().map_ok(|n| n.to_u32_wrap()) ?? 4, wait }

	## How many octaves coarser than the view the new parts of a zoom out are drawn, from 0 to 3: the fewest for which `budget` has
	## the time at this speed. Each one leaves a quarter of the pixels.
	dulled : Levels.Motion, Levels.Budget -> I64
	dulled = |motion, budget| {
		fits = |part| motion.octaves * budget.octave_ms * part <= budget.ms
		if (fits(1)) 0 else if (fits(0.25)) 1 else if (fits(0.0625)) 2 else 3
	}

	## The next piece of work of a zoom out. All of it is for the view as it will be (`lead`), not as it is: a piece for the view of
	## now comes when that is over, with a bare edge around it, and so does the next one. In this order: a coarse cover
	## of the view to come, a 64th of its pixels or less; what comes into the view, with the pixels that there is the time for (`dulled`);
	## the views on the way there; the level that the glide rests on (`landing`); and in the time that is left, the end of the glide with finer pixels, step by step.
	outward : Levels.Lattice, List(Levels.Level), Levels.Screen, Levels.Motion, Levels.Budget -> Levels.Work
	outward = |lat, levels, screen, motion, budget| {
		c = Levels.dulled(motion, budget)
		ahead = Levels.lead(motion, budget)
		after = |octaves| later(lat, screen, motion, (2.0.F64).pow(octaves))
		soon = after(ahead)
		at = Levels.covering(lat, soon.view)
		fine = |seen, g| Levels.covers(levels, seen, (2.0.F64).pow((g + 1).to_f64()))
		safe = if (Levels.covers(levels, soon, 16)) [] else [{ j: at + 3, part: At(after(ahead + 0.75)) }]
		main =
			if fine(soon, c) {
				[]
			} else {
				# As far as the view goes that needs this level, an octave at most: not a strip for each frame.
				room = Levels.step(lat, at).div_by(screen.view.scale).to_f64().max(1)
				[{ j: at + c, part: At(later(lat, screen, motion, (2.0.F64).pow(ahead + (if (c > 0) 1 else 0.5)).min(room))) }]
			}
		end = Levels.bound(lat, screen, motion)
		lands = match Levels.landing(lat, screen, motion) {
			Some(there) => [{ j: Levels.covering(lat, there.view), part: At(there) }]
			None => []
		}
		finer = [2.I64, 1, 0].keep_if(|g| g < c and !fine(end, g)).map(|g| { j: Levels.covering(lat, end.view) + g, part: At(end) })
		now = Levels.covering(lat, screen.view)
		# When the zoom begins, the levels lie as the view at rest had them, not about the pointer, so one can end short of an edge just
		# before the next one is fine enough.
		between =
			if c > 0 {
				[]
			} else {
				[now, now + 1].keep_if(|j| j < at).map(|j| (j, later(lat, screen, motion, Levels.step(lat, j).div_by(screen.view.scale).to_f64() * 0.99))).keep_if(|(_, seen)| !fine(seen, 0)).map(|(j, seen)| { j, part: At(seen) })
			}
		goals = safe.concat(main).concat(between).concat(lands).concat(finer)
		wanted = [now, now + 1, at + 3].concat(goals.map(|goal| goal.j))
		# No piece takes the buffer of a level that alone has a part of the view as it is when the piece shows: that part would be bare
		# again. Only the cover may, as it has all of that view.
		held = alone(lat, levels, soon)
		# A tile costs a layer whatever its size, so a sliver waits until it is worth one, or the view is half the way to it.
		waits = safe.is_empty() and lands.is_empty() and fine(after(ahead * 0.5), c)
		for goal in goals {
			match work(lat, levels, screen, motion, budget, goal, if (safe.first() == Ok(goal)) wanted else wanted.concat(held)) {
				Nothing => {}
				Tile({ rect: r, .. }) if waits and r.width.to_u64() * r.height.to_u64() * 64 < screen.width.to_u64() * screen.height.to_u64() => {}
				found => return found
			}
		}
		Nothing
	}

	## The next piece of work. A zoom has its own order (`inward`, `outward`). Else: a coarse cover of the view when a part has nothing
	## at all; the level that brings the view to a grain of 2 or less, the part of it that the view sees; and all of the next level out. A tile has at most
	## one part in `Budget.tiles` of the pixels of the surface: the one nearest the view first, of those the one
	## nearest the pointer.
	next : Levels.Lattice, List(Levels.Level), Levels.Screen, Levels.Motion, Levels.Budget -> Levels.Work
	next = |lat, levels, screen, motion, budget| {
		if screen.width == 0 or screen.height == 0 {
			return Nothing
		}
		if motion.octaves < 0 {
			return Levels.inward(lat, levels, screen, motion, budget)
		}
		if motion.octaves > 0 {
			return Levels.outward(lat, levels, screen, motion, budget)
		}
		need = Levels.covering(lat, screen.view)
		bare = if (Levels.covers(levels, screen, 16)) [] else [{ j: need + 2, part: Seen }]
		wanted = bare.map(|goal| goal.j).concat([need, need + 1])
		for goal in bare.concat([{ j: need, part: Seen }, { j: need + 1, part: Whole }]) {
			match work(lat, levels, screen, motion, budget, goal, wanted) {
				Nothing => {}
				found => return found
			}
		}
		Nothing
	}
}

# A box of grid or surface pixels: from `x0` to before `x1`.
Bounds : { x0 : I64, x1 : I64, y0 : I64, y1 : I64 }

Size : { height : U32, width : U32 }

no_level : Levels.Level
no_level = { at: { center_im: BigFloat.zero(1), center_re: BigFloat.zero(1), limit: 0, scale: FloatExp.zero }, parts: [], slot: 0 }

# Limbs that hold every center of a level with a step of `2^e`: exact sums for a lattice that
# has `have` limbs.
precision : U64, I64 -> U64
precision = |have, e| have.max((0 - e).max(0).to_u64_wrap().plus_wrap(64).div_trunc_by(64) + 2)

# `x * 2^e`.
exact : F64, I32, U64 -> BigFloat
exact = |x, e, prec| Camera.number(x, prec).times_pow2(e.to_i64())

# The whole number nearest to `x`, at most `2^40` in size.
nearest : F64 -> I64
nearest = |x| (x + 0.5).max(-1.0e12).min(1.0e12).floor_to_i64_try() ?? 0

ceiling : F64 -> I64
ceiling = |x| 0 - ((0 - x).max(-1.0e12).min(1.0e12).floor_to_i64_try() ?? 0)

# `n / 2^d`, rounded up.
shrunk : I64, U8 -> I64
shrunk = |n, d| (n + (1.I64).shl_wrap(d) - 1).shr_wrap(d)

area : Bounds -> I64
area = |b| (b.x1 - b.x0).max(0) * (b.y1 - b.y0).max(0)

total : List(Bounds) -> I64
total = |boxes| boxes.fold(0, |sum, b| sum + area(b))

full : Size -> List(Bounds)
full = |size| [{ x0: 0, x1: size.width.to_i64(), y0: 0, y1: size.height.to_i64() }]

screen_box : Levels.Screen -> Bounds
screen_box = |s| { x0: 0, x1: s.width.to_i64(), y0: 0, y1: s.height.to_i64() }

intersect : Bounds, Bounds -> Bounds
intersect = |a, b| { x0: a.x0.max(b.x0), x1: a.x1.min(b.x1), y0: a.y0.max(b.y0), y1: a.y1.min(b.y1) }

clipped : List(Bounds), Bounds -> List(Bounds)
clipped = |boxes, to| boxes.map(|b| intersect(b, to)).keep_if(|b| area(b) > 0)

# `box` without `cut`: at most 4 boxes, above, below, left and right.
without : Bounds, Bounds -> List(Bounds)
without = |box, cut| {
	o = intersect(box, cut)
	if area(o) == 0 {
		return [box]
	}
	[
		{ ..box, y1: o.y0 },
		{ ..box, y0: o.y1 },
		{ x0: box.x0, x1: o.x0, y0: o.y0, y1: o.y1 },
		{ x0: o.x1, x1: box.x1, y0: o.y0, y1: o.y1 },
	].keep_if(|b| area(b) > 0)
}

minus : List(Bounds), List(Bounds) -> List(Bounds)
minus = |boxes, cuts| cuts.fold(boxes, |left, cut| left.fold([], |out, b| out.concat(without(b, cut))))

# The boxes of `a` and of `b`, without overlap, neighbours of one width or height as one.
union : List(Bounds), List(Bounds) -> List(Bounds)
union = |a, b| minus(b, a).fold(a, joined)

joined : List(Bounds), Bounds -> List(Bounds)
joined = |boxes, b| {
	meets = |a| (a.x0 == b.x0 and a.x1 == b.x1 and (a.y1 == b.y0 or b.y1 == a.y0)) or (a.y0 == b.y0 and a.y1 == b.y1 and (a.x1 == b.x0 or b.x1 == a.x0))
	match boxes.keep_if(meets).first() {
		Ok(a) => joined(boxes.keep_if(|c| c != a), { x0: a.x0.min(b.x0), x1: a.x1.max(b.x1), y0: a.y0.min(b.y0), y1: a.y1.max(b.y1) })
		Err(_) => boxes.append(b)
	}
}

boxes_of : List(Levels.Rect) -> List(Bounds)
boxes_of = |list| list.map(|r| { x0: r.x.to_i64(), x1: r.x.to_i64() + r.width.to_i64(), y0: r.y.to_i64(), y1: r.y.to_i64() + r.height.to_i64() })

to_rect : Bounds -> Levels.Rect
to_rect = |b| { height: (b.y1 - b.y0).to_u32_wrap(), width: (b.x1 - b.x0).to_u32_wrap(), x: b.x0.to_u32_wrap(), y: b.y0.to_u32_wrap() }

rects : List(Bounds) -> List(Levels.Rect)
rects = |boxes| boxes.map(to_rect)

# The center of `b` minus that of `a`, in pixels of `a`: right and down.
apart : Orbit.View, Orbit.View -> { x : I64, y : I64 }
apart = |a, b| {
	x: nearest(Camera.pixels(b.center_re.minus(a.center_re), a.scale)),
	y: nearest(Camera.pixels(a.center_im.minus(b.center_im), a.scale)),
}

# The filled boxes of the level `a` on the grid of `at`, a level as fine or coarser: the pixels
# of `at` that are points of a filled pixel of `a`.
projected : Levels.Level, Orbit.View, Size -> List(Bounds)
projected = |a, at, size| {
	d = at.scale.e - a.at.scale.e
	# A level 5 octaves finer has a thousandth of the grid, and `Math.source` finds the points of
	# a grid up to 16 times finer exactly.
	if d < 0 or d > 4 {
		return []
	}
	off = apart(a.at, at)
	(half_x, half_y) = (size.width.to_i64().div_trunc_by(2), size.height.to_i64().div_trunc_by(2))
	s = d.to_u8_wrap()
	to = |v, o, half| shrunk(v - o - half, s) + half
	clipped(
		boxes_of(a.parts).map(|b| { x0: to(b.x0, off.x, half_x), x1: to(b.x1, off.x, half_x), y0: to(b.y0, off.y, half_y), y1: to(b.y1, off.y, half_y) }),
		{ x0: 0, x1: size.width.to_i64(), y0: 0, y1: size.height.to_i64() },
	)
}

# `region` without what `level` has and what the finer levels give it.
minus_all : List(Bounds), Levels.Level, List(Levels.Level), Size -> List(Bounds)
minus_all = |region, level, levels, size|
	levels.fold(
		minus(region, boxes_of(level.parts)),
		|left, a|
			if a.at.scale.e < level.at.scale.e and !left.is_empty() {
				minus(left, projected(a, level.at, size))
			} else {
				left
			},
	)

# The view after a zoom out by `factor` about the pointer.
later : Levels.Lattice, Levels.Screen, Levels.Motion, F64 -> Levels.Screen
later = |lat, screen, motion, factor| {
	view = screen.view
	scale = view.scale.times(FloatExp.from_f64(factor))
	prec = precision(lat.re.precision().max(view.center_re.precision()), view.scale.e.to_i64())
	# The point under the pointer stays there.
	moved = |center, p| center.with_precision(prec).minus(exact(p * (factor - 1) * view.scale.m.to_f64(), view.scale.e, prec))
	{ ..screen, view: { ..view, center_im: moved(view.center_im, motion.y), center_re: moved(view.center_re, motion.x), scale } }
}

# A surface pixel `x` of the view is at `x * ratio + shift_x` in the grid of `level`, as
# `Render.locate` has it.
Place : { ratio : F64, shift_x : F64, shift_y : F64 }

grain : Levels.Level, Orbit.View -> F64
grain = |level, view| {
	finer = level.at.scale.e - view.scale.e
	level.at.scale.m.to_f64() / view.scale.m.to_f64() * FloatExp.from_parts({ m: 1, e: finer.max(-40).min(40) }).to_f64()
}

place : Orbit.View, Levels.Screen -> Place
place = |at, screen| {
	view = screen.view
	ratio = view.scale.m.to_f64() / at.scale.m.to_f64() * FloatExp.from_parts({ m: 1, e: (view.scale.e - at.scale.e).max(-40).min(40) }).to_f64()
	half = |n| n.div_trunc_by(2).to_f64()
	{
		ratio,
		shift_x: half(screen.width) * (1 - ratio) + Camera.pixels(view.center_re.minus(at.center_re), at.scale),
		shift_y: half(screen.height) * (1 - ratio) - Camera.pixels(view.center_im.minus(at.center_im), at.scale),
	}
}

# The surface pixels that the level fills: those whose nearest grid pixel is filled.
shown : Levels.Level, Levels.Screen -> List(Bounds)
shown = |level, screen| {
	p = place(level.at, screen)
	# A level more than `2^20` away is not there, as for `Render.locate`.
	if (level.at.scale.e - screen.view.scale.e).abs() > 20 {
		return []
	}
	to = |v, shift| ceiling((v.to_f64() - 0.5 - shift) / p.ratio)
	clipped(
		boxes_of(level.parts).map(|b| { x0: to(b.x0, p.shift_x), x1: to(b.x1, p.shift_x), y0: to(b.y0, p.shift_y), y1: to(b.y1, p.shift_y) }),
		screen_box(screen),
	)
}

# The grid pixels of a level at `at` that are nearest to the pixels of the view, also off the grid.
footprint : Orbit.View, Levels.Screen -> Bounds
footprint = |at, screen| {
	p = place(at, screen)
	low = |shift| nearest(shift)
	high = |n, shift| nearest((n.to_f64() - 1) * p.ratio + shift) + 1
	{ x0: low(p.shift_x), x1: high(screen.width, p.shift_x), y0: low(p.shift_y), y1: high(screen.height, p.shift_y) }
}

rank : F64 -> F64
rank = |g|
	if g > 1.000001 {
		10 + g.min(1.0e9)
	} else if g > 0.03 {
		1 - g
	} else {
		2.0e9 - g
	}

# The `j` of the levels that alone have a part of the view.
alone : Levels.Lattice, List(Levels.Level), Levels.Screen -> List(I64)
alone = |lat, levels, screen| {
	bare = |some| total(some.fold([screen_box(screen)], |left, level| minus(left, shown(level, screen))))
	all = bare(levels)
	levels.keep_if(|level| bare(levels.keep_if(|l| l.slot != level.slot)) > all).map(|level| Levels.number(lat, level))
}

# A slot that no level has, of `slots`, else the one to give up.
slot_for : Levels.Lattice, List(Levels.Level), Orbit.View, U32, List(I64) -> [None, Some(U32)]
slot_for = |lat, levels, view, slots, wanted| {
	used = levels.map(|l| l.slot)
	var $i = 0.U32
	while $i < slots {
		if !used.contains($i) {
			return Some($i)
		}
		$i = $i + 1
	}
	Levels.evict(levels.keep_if(|l| l.slot < slots), lat, view, wanted)
}

# The work that fills a part of level `j`, if any: what the view sees of it, now (`Seen`) or as it will
# be (`At`), or all of it (`Whole`).
work : Levels.Lattice, List(Levels.Level), Levels.Screen, Levels.Motion, Levels.Budget, { j : I64, part : [At(Levels.Screen), Seen, Whole] }, List(I64) -> Levels.Work
work = |lat, levels, screen, motion, budget, goal, wanted| {
	size = { height: screen.height, width: screen.width }
	grid = { x0: 0, x1: size.width.to_i64(), y0: 0, y1: size.height.to_i64() }
	mine = levels.keep_if(|l| Levels.number(lat, l) == goal.j)
	found = mine.keep_if(|l| l.slot < budget.slots).first()
	ideal = Levels.centre(lat, screen, goal.j, motion)
	near = |a| {
		off = apart(a, ideal)
		off.x.abs() <= (size.width // 2).max(1).to_i64() and off.y.abs() <= (size.height // 2).max(1).to_i64()
	}
	# The part that is wanted of the level when its grid is at `at`.
	wanted_of = |at|
		match goal.part {
			Seen => footprint(at, screen)
			At(then) => footprint(at, then)
			Whole => grid
		}
	# What the caller has elsewhere serves as it is.
	serves = |l| (goal.part != Whole or near(l.at)) and minus([wanted_of(l.at)], boxes_of(l.parts)).is_empty()
	if mine.any(|l| l.slot >= budget.slots and serves(l)) {
		return Nothing
	}
	(at, keep) =
		match found {
			Ok(old) => {
				stays =
					if goal.part == Whole {
						near(old.at)
					} else {
						seen = wanted_of(old.at)
						area(intersect(seen, grid)) == area(seen)
					}
				(if (stays) old.at else ideal, Some(old))
			}
			Err(_) => (ideal, None)
		}
	slot =
		match keep {
			Some(old) => Some(old.slot)
			None => slot_for(lat, levels, screen.view, budget.slots, wanted)
		}
	id = match slot {
		Some(s) => s
		None => return Nothing
	}
	# What the slot keeps, on the new grid.
	held = match keep {
		Some(old) => projected(old, at, size)
		None => []
	}
	into = { at, parts: rects(held), slot: id }
	region = [intersect(wanted_of(at), grid)]
	needed = minus(region, held)
	if needed.is_empty() {
		return Nothing
	}
	# A pixel that is inside up to the lower limit says nothing of the higher one, so a level has the lowest limit of what is in it.
	with_limit = |finer|
		at.limit.min(finer.at.limit).min(
			match keep {
				Some(old) if !held.is_empty() => old.at.limit
				_ => at.limit
			},
		)
	# The finer level that gives the most of it, or one as fine that the caller has elsewhere.
	best = levels.fold(
		{ from: no_level, gain: 0.I64 },
		|a, l|
			if l.at.scale.e <= at.scale.e and l.slot != id {
				gain = total(needed) - total(minus(needed, projected(l, at, size)))
				if (gain > a.gain) { from: l, gain } else a
			} else {
				a
			},
	)
	given = if (best.gain > 0) union(held, projected(best.from, at, size)) else held
	missed = minus(region, given)
	# On a zoom out what a finer level has goes in with the tile: one layer, not two.
	if best.gain > 0 and (motion.octaves <= 0 or missed.is_empty()) {
		parts = rects(given)
		return Copy({ from: best.from, into: { ..into, at: { ..at, limit: with_limit(best.from) }, parts }, keep })
	}
	most = (size.width.to_i64() * size.height.to_i64() // budget.tiles.max(1).to_i64()).max(1)
	view = footprint(at, screen)
	p = place(at, screen)
	pointer = {
		x: nearest((size.width // 2).to_f64() * p.ratio + p.shift_x + motion.x * p.ratio),
		y: nearest((size.height // 2).to_f64() * p.ratio + p.shift_y - motion.y * p.ratio),
	}
	# Squared, as whole numbers.
	gap = |a0, a1, b0, b1| (b0 - a1).max(a0 - b1).max(0)
	score = |b| {
		to_point = {
			dx = gap(b.x0, b.x1, pointer.x, pointer.x)
			dy = gap(b.y0, b.y1, pointer.y, pointer.y)
			dx * dx + dy * dy
		}
		to_view = {
			dx = gap(b.x0, b.x1, view.x0, view.x1)
			dy = gap(b.y0, b.y1, view.y0, view.y1)
			dx * dx + dy * dy
		}
		# On a zoom in the view covers all of a finer level, so the pointer alone decides there.
		(to_view, to_point)
	}
	# Strips around what is there are one tile when that is small, as a tile has a cost of its own.
	around = hull(missed)
	pixels = size.width.to_i64() * size.height.to_i64()
	# On a zoom out the strips are one tile when the pixels between them take less time than their layers, about 1 ns a pixel of the surface each.
	worth = if (motion.octaves > 0) ((missed.len().to_i64_wrap() - 1).to_f64() * pixels.to_f64() * pixels.to_f64() * 0.00000075 / budget.octave_ms.max(1)).min(pixels.to_f64()).floor_to_i64_try() ?? 0 else pixels // 16 - total(missed)
	# What is new of a coarse level is a few strips of some pixels each, and the view waits as long for each of them as for all: up to a
	# 24th of the surface is one tile.
	small = if (motion.octaves > 0 and p.ratio < 0.26) pixels // 24 else 0
	tiles = if (area(around) <= (total(missed) + worth).max(total(missed) * 5 // 4).max(small).min(most)) [around] else missed.fold([], |out, b| out.concat(split(b, most)))
	tile = tiles.fold(
		{ box: { x0: 0, x1: 0, y0: 0, y1: 0 }, first: 0.I64, second: 0.I64 },
		|a, b| {
			(first, second) = score(b)
			if (area(a.box) == 0 or first < a.first or (first == a.first and second < a.second)) { box: b, first, second } else a
		},
	)
	from = if (best.gain > 0) Some(best.from) else None
	limit = if (best.gain > 0) with_limit(best.from) else at.limit
	Tile({ from, into: { ..into, at: { ..at, limit }, parts: rects(union(given, [tile.box])) }, keep, rect: to_rect(tile.box) })
}

# The box around all of `boxes`.
hull : List(Bounds) -> Bounds
hull = |boxes|
	match boxes.first() {
		Ok(one) => boxes.fold(one, |a, b| { x0: a.x0.min(b.x0), x1: a.x1.max(b.x1), y0: a.y0.min(b.y0), y1: a.y1.max(b.y1) })
		Err(_) => { x0: 0, x1: 0, y0: 0, y1: 0 }
	}

# `box` in equal parts of at most `most` pixels, cut across its longer side.
split : Bounds, I64 -> List(Bounds)
split = |box, most| {
	(w, h) = (box.x1 - box.x0, box.y1 - box.y0)
	wide = w >= h
	long = if (wide) w else h
	across = if (wide) h else w
	# The most of the long side that one part may have.
	each = (most // across.max(1)).max(1)
	count = (long + each - 1) // each
	var $out = []
	var $i = 0.I64
	while $i < count {
		(low, high) = (long * $i // count, long * ($i + 1) // count)
		$out = $out.append(if (wide) { ..box, x0: box.x0 + low, x1: box.x0 + high } else { ..box, y0: box.y0 + low, y1: box.y0 + high })
		$i = $i + 1
	}
	$out
}

# A surface of 64 by 48 pixels: 3072 pixels.
test_width : U32
test_width = 64

test_height : U32
test_height = 48

test_screen : Camera.View -> Levels.Screen
test_screen = |v| {
	pixel = Camera.step(v, test_height)
	{ height: test_height, view: { center_im: v.im, center_re: v.re, limit: Camera.limit(pixel), scale: pixel }, width: test_width }
}

test_view : F64 -> Camera.View
test_view = |span| { im: Camera.number(0.13182590420533, 6), re: Camera.number(-0.743643887037151, 6), span: FloatExp.from_f64(span) }

test_budget : Levels.Budget
test_budget = { ms: 500, octave_ms: 100, slots: 6, tiles: 4, wait: 100 }

# The work that `next` gives, done as soon as it is given: the levels after it, the pixels
# solved, and whether it came to an end with no tile of more than a quarter of the surface.
Run : { done : Bool, levels : List(Levels.Level), solved : I64 }

settle : Levels.Lattice, List(Levels.Level), Levels.Screen, Levels.Motion, Levels.Budget -> Run
settle = |lat, levels, screen, motion, budget| {
	var $levels = levels
	var $solved = 0
	for _ in 0.U32..<64 {
		match Levels.next(lat, $levels, screen, motion, budget) {
			Nothing => return { done: Bool.True, levels: $levels, solved: $solved }
			Copy({ into, .. }) => {
				$levels = Levels.put($levels, into)
			}
			Tile({ into, rect: r, .. }) => {
				pixels = r.width.to_i64() * r.height.to_i64()
				if pixels > 768 {
					return { done: Bool.False, levels: $levels, solved: $solved }
				}
				$solved = $solved + pixels
				$levels = Levels.put($levels, into)
			}
		}
	}
	{ done: Bool.False, levels: $levels, solved: $solved }
}

# Whether every third pixel of the view (and each edge) is in a filled part of one of the
# layers with a grain of at most 2, found point by point, not with the boxes of the planner.
whole_view : List(Levels.Level), Levels.Screen -> Bool
whole_view = |levels, screen| within(levels, screen, 2)

within : List(Levels.Level), Levels.Screen, F64 -> Bool
within = |levels, screen, most| {
	view = screen.view
	layers = Levels.order(levels, screen)
		.keep_if(|l| grain(l, view) <= most * 1.000001)
		.map(
			|l| {
				parts: l.parts,
				ratio: view.scale.to_f64() / l.at.scale.to_f64(),
				x: Camera.pixels(view.center_re.minus(l.at.center_re), l.at.scale),
				y: 0 - Camera.pixels(view.center_im.minus(l.at.center_im), l.at.scale),
			},
		)
	columns = List.repeat({}, 22).map_with_index(|_, i| (i * 3).to_u32_wrap().min(test_width - 1))
	lines = List.repeat({}, 17).map_with_index(|_, i| (i * 3).to_u32_wrap().min(test_height - 1))
	columns.all(
		|sx| lines.all(
			|sy| layers.any(
				|l| {
					x = nearest((sx.to_f64() - 32) * l.ratio + l.x + 32)
					y = nearest((sy.to_f64() - 24) * l.ratio + l.y + 24)
					boxes_of(l.parts).any(|b| x >= b.x0 and x < b.x1 and y >= b.y0 and y < b.y1)
				},
			),
		),
	)
}

# Whether the centers of each two levels differ by a whole number of steps of the finer one,
# to the last bit, and their steps by a power of 2.
on_lattice : List(Levels.Level) -> Bool
on_lattice = |levels|
	levels.all(
		|a| levels.all(
			|b|
				if a.at.scale.e > b.at.scale.e {
					Bool.True
				} else {
					m = exact(a.at.scale.m.to_f64(), 0, 8)
					whole_steps = |d| {
						n = d.with_precision(8).times_pow2(0 - a.at.scale.e.to_i64()).div_by(m).plus(exact(0.5, 0, 8)).floor()
						n.times(m).times_pow2(a.at.scale.e.to_i64()) == d
					}
					a.at.scale.m == b.at.scale.m and whole_steps(b.at.center_re.minus(a.at.center_re)) and whole_steps(b.at.center_im.minus(a.at.center_im))
				},
		),
	)

Glide : { bare : U32, levels : List(Levels.Level), solved : List(I64), view : Camera.View }

# `frames` frames of a glide of `octaves` a second about `pointer(frame)`, 8 frames for an
# octave, each with all the work it asks for. `bare`: the frames that had a hole in the view.
# `solved`: the pixels solved in each frame.
glide : Levels.Lattice, List(Levels.Level), Camera.View, F64, (U32 -> { x : F64, y : F64 }), U32 -> Glide
glide = |lat, levels, start, octaves, pointer, frames| {
	factor = (2.0.F64).pow(if (octaves < 0) -0.125 else 0.125)
	var $view = start
	var $levels = levels
	var $solved = []
	var $bare = 0.U32
	for frame in 0.U32..<frames {
		at = pointer(frame)
		$view = Camera.zoom($view, test_height, factor, at)
		screen = test_screen($view)
		run = settle(lat, $levels, screen, { octaves, x: at.x, y: at.y }, test_budget)
		$levels = run.levels
		$solved = $solved.append(run.solved)
		if !run.done or !whole_view($levels, screen) {
			$bare = $bare + 1
		}
	}
	{ bare: $bare, levels: $levels, solved: $solved, view: $view }
}

# The levels of a view at rest.
rest : Camera.View -> { lat : Levels.Lattice, levels : List(Levels.Level) }
rest = |v| {
	screen = test_screen(v)
	lat = Levels.lattice(screen.view)
	{ lat, levels: settle(lat, [], screen, { octaves: 0, x: 0, y: 0 }, test_budget).levels }
}

# The pixels solved from `from` to before `to`, for each octave of 8 frames, in thousandths of
# the surface.
per_octave : List(I64), U64, U64 -> I64
per_octave = |solved, from, to|
	solved.sublist({ start: from, len: to - from }).fold(0, |a, n| a + n) * 8000 // ((to - from).to_i64_wrap() * 3072)

middle : U32 -> { x : F64, y : F64 }
middle = |_| { x: 0, y: 0 }

fixed : U32 -> { x : F64, y : F64 }
fixed = |_| { x: 10, y: -7 }

moving : U32 -> { x : F64, y : F64 }
moving = |frame| { x: frame.to_f64() - 20, y: frame.to_f64() * 0.5 - 10 }

# At rest the first piece is a coarse cover: the 17 by 13 pixels that the view has 4 levels up.
# Then the view itself, in quarters, and no hole.
expect {
	screen = test_screen(test_view(1.0e-6))
	lat = Levels.lattice(screen.view)
	still = { octaves: 0, x: 0, y: 0 }
	match Levels.next(lat, [], screen, still, test_budget) {
		Tile({ into, rect: r, .. }) => Levels.number(lat, into) == 2 and r.width <= 18 and r.height <= 14 and Levels.covers([into], screen, 16) and !Levels.covers([into], screen, 2)
		_ => Bool.False
	}
}

expect {
	screen = test_screen(test_view(1.0e-6))
	base = rest(test_view(1.0e-6))
	first = base.levels.keep_if(|l| Levels.number(base.lat, l) == 0)
	whole_view(base.levels, screen) and Levels.covers(base.levels, screen, 1) and first.map(|l| total(boxes_of(l.parts))) == [3072]
}

# A glide out: no hole, at most 0.8 of the surface solved for an octave, and every level on the
# lattice of each other.
expect {
	base = rest(test_view(1.0e-6))
	out = glide(base.lat, base.levels, test_view(1.0e-6), 1, fixed, 48)
	out.bare == 0 and per_octave(out.solved, 16, 40) <= 800 and per_octave(out.solved, 16, 40) >= 700 and on_lattice(out.levels) and out.levels.len() <= 6
}

# A glide in: at most 1.05.
expect {
	base = rest(test_view(1.0e-6))
	into = glide(base.lat, base.levels, test_view(1.0e-6), -1, fixed, 48)
	into.bare == 0 and per_octave(into.solved, 16, 40) <= 1050 and per_octave(into.solved, 16, 40) >= 900 and on_lattice(into.levels)
}

# With a pointer that moves, both ways.
expect {
	base = rest(test_view(1.0e-6))
	out = glide(base.lat, base.levels, test_view(1.0e-6), 1, moving, 40)
	slower = glide(base.lat, base.levels, test_view(1.0e-6), 1, mid, 40)
	out.bare + slower.bare == 0 and per_octave(out.solved, 16, 40) <= 800 and per_octave(slower.solved, 16, 40) <= 800 and on_lattice(out.levels)
}

expect {
	base = rest(test_view(1.0e-6))
	into = glide(base.lat, base.levels, test_view(1.0e-6), -1, moving, 40)
	slower = glide(base.lat, base.levels, test_view(1.0e-6), -1, mid, 40)
	into.bare + slower.bare == 0 and per_octave(into.solved, 16, 40) <= 1050 and per_octave(slower.solved, 16, 40) <= 1050 and on_lattice(into.levels)
}

# 6 octaves at 8 octaves a second, `most` the coarsest grain in the view: whether that held, and
# the pixels of an octave in thousandths of the surface.
hurried : Levels.Budget, F64, F64 -> { good : Bool, octave : I64 }
hurried = |budget, octaves, most| {
	base = rest(test_view(1.0e-6))
	factor = (2.0.F64).pow(if (octaves < 0) -0.125 else 0.125)
	var $view = test_view(1.0e-6)
	var $levels = base.levels
	var $solved = 0
	var $good = Bool.True
	for frame in 0.U32..<64 {
		$view = Camera.zoom($view, test_height, factor, { x: 10, y: -7 })
		screen = test_screen($view)
		run = settle(base.lat, $levels, screen, { octaves, x: 10, y: -7 }, budget)
		$levels = run.levels
		$good = $good and run.done and within($levels, screen, most)
		if frame >= 16 {
			$solved = $solved + run.solved
		}
	}
	{ good: $good and on_lattice($levels), octave: $solved * 1000 // (6 * 3072) }
}

# On a GPU with little time a zoom out about a point near a corner waits with slivers until they are worth a layer, or the view is half the
# way to them: a layer or a tile about 15 times an octave, where drawing each at once takes 30 to 45.
expect {
	layers = |per_step, octaves, octave_ms| {
		base = rest(test_view(1.0e-6))
		at = { x: -30, y: 20 }
		budget = Levels.pressed({ clock: octave_ms, gpu: octave_ms, wait: 100 }, 5)
		var $view = test_view(1.0e-6)
		var $levels = base.levels.keep_if(|l| l.slot < 5)
		var $gone = 0.F64
		var $count = 0.I64
		while $gone < 4 {
			$gone = $gone + per_step
			$view = Camera.zoom($view, test_height, (2.0.F64).pow(per_step), at)
			var $more = Bool.True
			# A planner that never ends gives too many.
			while $more and $count <= 1000 {
				match Levels.next(base.lat, $levels, test_screen($view), { octaves, x: at.x, y: at.y }, budget) {
					Nothing => {
						$more = Bool.False
					}
					Copy({ into, .. }) => {
						$levels = Levels.put($levels, into)
						$count = $count + 1
					}
					Tile({ into, .. }) => {
						$levels = Levels.put($levels, into)
						$count = $count + 1
					}
				}
			}
		}
		$count
	}
	layers(0.0625, 3.75, 300) <= 70 and layers(0.1333, 8, 100) <= 70
}

# At a speed for which a zoom in leaves pixels out: no more than 0.6 of the
# surface an octave.
expect {
	into = hurried(test_budget, -8, 4)
	into.good and into.octave <= 600
}

# A zoom out that ends has drawn no more than the view came to and half an octave: from a view at
# rest 1.6 octaves out, at one octave a second, less than 1.3 surfaces.
expect {
	base = rest(test_view(1.0e-6))
	out = glide(base.lat, base.levels, test_view(1.0e-6), 1, middle, 13)
	out.bare == 0 and out.solved.fold(0, |x, n| x + n) * 10 < 3072 * 13
}

# At the end of a glide out the level that it rests on is drawn, though the view is covered by a
# coarser one; not when it ends between two levels.
expect {
	base = rest(test_view(1.0e-6))
	coarser = settle(base.lat, base.levels, test_screen(test_view(1.0e-6)), { octaves: 0, x: 0, y: 0 }, test_budget).levels
	view = |left| test_screen(Camera.zoom(test_view(1.0e-6), test_height, (2.0.F64).pow(2 - left), { x: 5, y: 3 }))
	at_end = |end, left| Levels.landing(base.lat, test_screen(Camera.zoom(test_view(1.0e-6), test_height, (2.0.F64).pow(end - left), { x: 5, y: 3 })), { octaves: left / 0.17, x: 5, y: 3 })
	motion = { octaves: 0.05 / 0.17, x: 5, y: 3 }
	# Up to grain 4 at first.
	held = settle(base.lat, coarser, view(0.6), { octaves: 6, x: 5, y: 3 }, test_budget).levels
	done = settle(base.lat, held, view(0.05), motion, test_budget)
	whole = done.levels.keep_if(|l| Levels.number(base.lat, l) == 2 and total(boxes_of(l.parts)) >= 3000)
	done.solved > 0 and whole.len() == 1 and at_end(2, 0.05) != None and at_end(1.5, 0.05) == None and at_end(2, 0.3) == None
}

# The new parts are the coarser the less time there is: 1 octave for a quarter of the pixels, and so on, at most 3.
expect [1.0.F64, 5, 5.1, 20, 21, 80, 81, 1000].map(|octaves| Levels.dulled({ octaves, x: 0, y: 0 }, test_budget)) == [0, 0, 1, 1, 2, 2, 3, 3]

# One notch of the wheel, half an octave to go at first, is no fast zoom; two are.
expect [0.5.F64, 1, -1].map(|left| Levels.dulled({ octaves: left / 0.17, x: 0, y: 0 }, test_budget)) == [0, 1, 0]

# A fast zoom out has no pixel with a grain above 4, and none above 8 where the GPU is slow for that too.
expect {
	(fast, slow_gpu) = (hurried(test_budget, 8, 4), hurried({ ..test_budget, octave_ms: 400 }, 8, 8))
	fast.good and slow_gpu.good
}

# A GPU that has the time for a fast zoom draws all of its pixels: none with a grain above 2.
expect {
	quick = { ..test_budget, octave_ms: 30 }
	run = hurried(quick, 8, 2)
	Levels.dulled({ octaves: 8, x: 0, y: 0 }, quick) == 0 and run.good and run.octave <= 800
}

# The way back solves nothing: about the middle, from rest.
expect {
	base = rest(test_view(1.0e-6))
	out = glide(base.lat, base.levels, test_view(1.0e-6), 1, middle, 24)
	back = glide(base.lat, out.levels, out.view, -1, middle, 12)
	out.solved.fold(0, |x, n| x + n) > 3072 and back.bare == 0 and back.solved.fold(0, |x, n| x + n) == 0
}

# Off the middle, the first way back completes the levels of the rest view; the trips after
# that solve nothing.
expect {
	base = rest(test_view(1.0e-6))
	out = glide(base.lat, base.levels, test_view(1.0e-6), 1, fixed, 24)
	back = glide(base.lat, out.levels, out.view, -1, fixed, 12)
	again = glide(base.lat, back.levels, back.view, 1, fixed, 12)
	once_more = glide(base.lat, again.levels, again.view, -1, fixed, 12)
	again.bare + once_more.bare == 0 and again.solved.concat(once_more.solved).fold(0, |x, n| x + n) == 0
}

# Pans by parts of a pixel and zooms by any factor, also deep and past the levels: each level
# stays on the lattice of the others, and the view whole.
expect {
	moves = [(13.0.F64, 5.0.F64, 0.7.F64), (-40, 0.5, 1), (0, 90, 1), (7.25, -3, 0.3), (1000, -1000, 1), (-2, 1, 2.6), (3, 3, 0.01), (0.5, 0.5, 1), (-60, -45, 1.4), (5000000, 1, 1), (3, 2, 1.0e-25), (9, 4, 1), (0, 0, 1.0e25)]
	ran = |span| {
		base = rest(test_view(span))
		moves.fold(
			{ good: Bool.True, levels: base.levels, view: test_view(span) },
			|s, (dx, dy, factor)| {
				view = Camera.zoom(Camera.pan(s.view, test_height, dx, dy), test_height, factor, { x: 11, y: 3 })
				screen = test_screen(view)
				run = settle(base.lat, s.levels, screen, { octaves: 0, x: 0, y: 0 }, test_budget)
				{ good: s.good and run.done and on_lattice(run.levels) and whole_view(run.levels, screen) and run.levels.len() <= 6, levels: run.levels, view }
			},
		).good
	}
	ran(1.0e-6) and ran(1.0e-30)
}

# A pan by 5 right and 3 down: the level moves on its lattice and only the two strips are new.
expect {
	view = test_view(1.0e-6)
	base = rest(view)
	screen = test_screen(Camera.pan(view, test_height, 40, 30))
	# With the level 2 octaves out, which covers the new view.
	levels = settle(base.lat, base.levels, test_screen(Camera.zoom(view, test_height, 2, { x: 0, y: 0 })), { octaves: 1, x: 0, y: 0 }, test_budget).levels
	match Levels.next(base.lat, levels, screen, { octaves: 0, x: 0, y: 0 }, test_budget) {
		Tile({ into, keep: Some(old), rect: r, .. }) =>
			Levels.number(base.lat, into) == 0
				and old.slot == into.slot
				and Levels.missing({ ..into, parts: rects(projected(old, into.at, { height: test_height, width: test_width })) }, [], screen).len() == 2
				and r.width.to_i64() * r.height.to_i64() <= 768
		_ => Bool.False
	}
}

# A level whose limit was raised at rest takes the limit of the finer one that is copied into it, and a new level of a render that of the render.
expect {
	view = test_view(1.0e-6)
	screen = test_screen(view)
	lat = Levels.lattice(screen.view)
	still = { octaves: 0, x: 0, y: 0 }
	whole = |j, limit, parts, slot| { at: { ..Levels.centre(lat, screen, j, still), limit }, parts, slot }
	all = [{ height: test_height, width: test_width, x: 0, y: 0 }]
	corner = [{ height: 8, width: 8, x: 0, y: 0 }]
	copied = Levels.exact_work(lat, [whole(0, 20000, corner, 0), whole(-1, 700, all, 1)], screen, 6)
	raised = Levels.exact_work(lat, [], { ..screen, view: { ..screen.view, limit: 20000 } }, 6)
	match (copied, raised) {
		(Copy({ into: a, .. }), Tile({ into: b, .. })) => a.at.limit == 700 and b.at.limit == 20000
		_ => Bool.False
	}
}

# On a zoom in, the first tile of the finer level is the one at the pointer, here near the top
# right corner; with the zoom out the other way it would be nearest the view.
expect {
	view = test_view(1.0e-6)
	base = rest(view)
	match Levels.next(base.lat, base.levels, test_screen(view), { octaves: -1, x: 24, y: 16 }, test_budget) {
		Tile({ into, rect: r, .. }) => Levels.number(base.lat, into) == -1 and r.x == 48
		_ => Bool.False
	}
}

# Of two holes the one nearer the view is drawn first, though the pointer is at the other.
expect {
	base = rest(test_view(1.0e-6))
	screen = test_screen(Camera.zoom(test_view(1.0e-6), test_height, 1.4, { x: 0, y: 0 }))
	still = { octaves: 0, x: 0, y: 0 }
	part = |x, y, width, height| { height, width, x, y }
	near = { at: Levels.centre(base.lat, screen, 1, still), parts: [part(0, 0, 64, 48)], slot: 0 }
	# All but a corner at the top left and a piece right of the view.
	holed = {
		at: Levels.centre(base.lat, screen, 2, still),
		parts: [part(16, 0, 48, 12), part(0, 12, 48, 36), part(48, 12, 16, 6), part(48, 30, 16, 18)],
		slot: 1,
	}
	match Levels.next(base.lat, [near, holed], screen, { octaves: 0, x: -30, y: 22 }, test_budget) {
		Tile({ rect: r, .. }) => r == part(48, 18, 16, 12)
		_ => Bool.False
	}
}

# A finer level a pixel to the right has the points of the coarser one from column 17 on, not
# column 16, which is left of it.
expect {
	base = rest(test_view(1.0e-6))
	screen = test_screen(test_view(1.0e-6))
	still = { octaves: 0, x: 0, y: 0 }
	middle_at = Levels.centre(base.lat, screen, 0, still)
	moved = middle_at.center_re.plus(exact(middle_at.scale.m.to_f64(), middle_at.scale.e, 8))
	fine = { at: { ..middle_at, center_re: moved }, parts: [{ height: test_height, width: test_width, x: 0, y: 0 }], slot: 0 }
	coarse = { at: Levels.centre(base.lat, screen, 1, still), parts: [], slot: 1 }
	left = boxes_of(Levels.missing(coarse, [fine], screen))
	left.any(|b| b.x0 <= 16 and b.x1 == 17 and b.y0 <= 24 and b.y1 > 24) and total(left) == 2304
}

# The ring around a finer level is 4 rectangles, three quarters of the grid.
expect {
	base = rest(test_view(1.0e-6))
	screen = test_screen(test_view(1.0e-6))
	fine = base.levels.keep_if(|l| Levels.number(base.lat, l) == 0)
	ring = { at: Levels.centre(base.lat, screen, 1, { octaves: 0, x: 0, y: 0 }), parts: [], slot: 5 }
	left = Levels.missing(ring, fine, screen)
	left.len() == 4 and total(boxes_of(left)) == 2304
}

# The farthest level that nothing wants gives up its slot.
expect {
	base = rest(test_view(1.0e-6))
	screen = test_screen(test_view(1.0e-6))
	level = |j, slot| { at: Levels.centre(base.lat, screen, j, { octaves: 0, x: 0, y: 0 }), parts: [], slot }
	held = [level(3, 0), level(-5, 1), level(1, 2)]
	Levels.evict(held, base.lat, screen.view, []) == Some(1) and Levels.evict(held, base.lat, screen.view, [-5]) == Some(0) and Levels.evict(held, base.lat, screen.view, [-5, 1, 3]) == None
}

# With more levels than a frame reads, those give way that nothing is seen of, not one that alone has a part of the view.
expect {
	base = rest(test_view(1.0e-6))
	screen = test_screen(Camera.zoom(test_view(1.0e-6), test_height, 6, { x: 0, y: 0 }))
	level = |j, slot, rect| { at: Levels.centre(base.lat, screen, j, { octaves: 0, x: 0, y: 0 }), parts: [rect], slot }
	whole = { height: test_height, width: test_width, x: 0, y: 0 }
	left = { ..whole, width: test_width // 2 }
	right = { ..left, x: test_width // 2 }
	held = [level(2, 0, whole), level(1, 1, whole), level(0, 2, whole), level(3, 3, { ..left, height: 30 }), level(4, 4, left), level(5, 5, right)]
	numbers = |list| list.map(|l| Levels.number(base.lat, l))
	bare = |list| total(list.fold([screen_box(screen)], |rest_of, l| minus(rest_of, shown(l, screen))))
	five = Levels.order(held, screen)
	four = Levels.order_in(held, screen, 4)
	bare(held) == 0 and bare(five) == 0 and five.len() == 5 and bare(four) == 0 and numbers(four) == [2, 3, 4, 5]
}

# The finer ones first, the nearest of them before the others, then the coarser ones.
expect {
	base = rest(test_view(1.0e-6))
	view = Camera.zoom(test_view(1.0e-6), test_height, 1.5, { x: 0, y: 0 })
	screen = test_screen(view)
	all = settle(base.lat, [], test_screen(test_view(1.0e-6)), { octaves: 0, x: 0, y: 0 }, test_budget).levels
	level = |j, slot| {
		at = Levels.centre(base.lat, screen, j, { octaves: 0, x: 0, y: 0 })
		{ at, parts: [{ height: test_height, width: test_width, x: 0, y: 0 }], slot }
	}
	held = [level(-3, 0), level(4, 1), level(2, 2), level(-1, 3), level(0, 4), level(1, 5)]
	!all.is_empty() and Levels.order(held, screen).map(|l| Levels.number(base.lat, l)) == [0, -1, -3, 1, 2]
}

# The view that a lattice is made of is on it, also with a center that has bits below 1/256 of a
# pixel; and so are its zooms by 2, as deep as they go.
expect {
	view = { ..test_view(1.0e-6), re: Camera.number(-0.743643887037151, 3) }
	lat = Levels.lattice(test_screen(view).view)
	[1.0.F64, 0.5, 2, 0.0009765625].all(|factor| Levels.aligned(lat, test_screen(Camera.zoom(view, test_height, factor, { x: 0, y: 0 })).view))
}

# A finished picture on the lattice is a level: whole, in the slot of the one of its step. One
# half a pixel off, or with another step, is none.
expect {
	base = rest(test_view(1.0e-6))
	view = Camera.pan(test_view(1.0e-6), test_height, 3, -2)
	as_level = |v| Levels.picture(base.lat, base.levels, test_screen(v), 6)
	mine = base.levels.keep_if(|l| Levels.number(base.lat, l) == 0).map(|l| l.slot)
	at_rest = test_screen(view).view
	on = { ..at_rest, center_im: Levels.centre(base.lat, test_screen(view), 0, { octaves: 0, x: 0, y: 0 }).center_im, center_re: Levels.centre(base.lat, test_screen(view), 0, { octaves: 0, x: 0, y: 0 }).center_re }
	good = match Levels.picture(base.lat, base.levels, { ..test_screen(view), view: on }, 6) {
		Some(l) => mine == [l.slot] and total(boxes_of(l.parts)) == 3072 and l.at.center_re == on.center_re
		None => Bool.False
	}
	good and as_level(Camera.pan(view, test_height, 0.5, 0)) == None and as_level(Camera.zoom(view, test_height, 1.4, { x: 0, y: 0 })) == None
}

# A picture that the caller has elsewhere is a level that is there: a slot without its level is
# not filled again, no work goes into it, and a view that moved off it copies what it has.
expect {
	view = test_view(1.0e-6)
	base = rest(view)
	mine = base.levels.keep_if(|l| Levels.number(base.lat, l) == 0).map(|l| { ..l, slot: 99 })
	others = base.levels.keep_if(|l| Levels.number(base.lat, l) != 0)
	still = { octaves: 0, x: 0, y: 0 }
	moved = test_screen(Camera.pan(view, test_height, 8, 0))
	copied = match Levels.next(base.lat, others.concat(mine), moved, still, test_budget) {
		Copy({ from, into, .. }) => from.slot == 99 and into.slot < 6
		_ => Bool.False
	}
	mine.len() == 1 and Levels.next(base.lat, others.concat(mine), test_screen(view), still, test_budget) == Nothing
		and Levels.next(base.lat, others, test_screen(view), still, test_budget) != Nothing and copied
}

# The cover around one finer level is one copy and one tile, not a tile for each side.
expect {
	view = test_view(1.0e-6)
	lat = Levels.lattice(test_screen(view).view)
	fine = { at: test_screen(view).view, parts: [{ height: test_height, width: test_width, x: 0, y: 0 }], slot: 0 }
	out = test_screen(Camera.zoom(view, test_height, 4, { x: 0, y: 0 }))
	match Levels.cover(lat, [fine], out, 6) {
		Copy({ into, .. }) =>
			match Levels.cover(lat, [fine, into], out, 6) {
				Tile({ into: whole, .. }) => Levels.cover(lat, [fine, whole], out, 6) == Nothing
				_ => Bool.False
			}
		_ => Bool.False
	}
}

# A level of the whole set is no reason to keep the lattice for a view 10 octaves deeper in it.
expect {
	view = test_view(1.0e-6)
	base = rest(view)
	seen = |v| Levels.touches(base.levels, test_screen(v))
	seen(Camera.zoom(view, test_height, 1.4, { x: 0, y: 0 })) and seen(Camera.pan(view, test_height, 30, 0)) and !seen(Camera.zoom(view, test_height, 0.0009765625, { x: 0, y: 0 })) and !seen(Camera.pan(view, test_height, 4000, 0))
}

# When every slot is taken, the farthest level in a slot gives way, not a picture that is elsewhere
# and farther.
expect {
	view = test_view(1.0e-6)
	lat = Levels.lattice(test_screen(view).view)
	at = |j, slot| { at: Levels.centre(lat, test_screen(view), j, { octaves: 0, x: 0, y: 0 }), parts: [], slot }
	full_slots = [at(1, 0), at(2, 1), at(3, 2), at(4, 3), at(-9, 99)]
	match Levels.picture(lat, full_slots, test_screen(view), 4) {
		Some(l) => l.slot == 3
		None => Bool.False
	}
}

# A level gives points to one 4 octaves out, and none to one 5 out, where the kernel would not
# find them exactly.
expect {
	view = test_view(1.0e-6)
	screen = test_screen(view)
	lat = Levels.lattice(screen.view)
	at = |j| { at: Levels.centre(lat, screen, j, { octaves: 0, x: 0, y: 0 }), parts: [], slot: 1 }
	fine = { at: screen.view, parts: [{ height: test_height, width: test_width, x: 0, y: 0 }], slot: 0 }
	Levels.missing(at(4), [fine], screen).len() == 4 and Levels.missing(at(5), [fine], screen).len() == 1
}

# A cover takes one small tile and then nothing.
expect {
	screen = test_screen(test_view(1.0e-6))
	lat = Levels.lattice(screen.view)
	match Levels.cover(lat, [], screen, 6) {
		Tile({ into, rect: r, .. }) => r.width <= 18 and Levels.cover(lat, [into], screen, 6) == Nothing
		_ => Bool.False
	}
}

mid : U32 -> { x : F64, y : F64 }
mid = |frame| { x: frame.to_f64() * 0.5 - 10, y: frame.to_f64() * 0.25 - 5 }

# One notch from rest: the first piece is for the view that the glide ends on, not for that of now. It is coarse and small, and
# shows the picture there with pixels half as large as those there were; the pieces after it are finer, and the last
# makes the end whole. So something sharper comes at once, and the view at the end of the glide is done before it.
expect {
	view = test_view(1.0e-6)
	screen = test_screen(view)
	lat = Levels.lattice(screen.view)
	# Only a picture 3 octaves out is there, as at the end of a long scroll.
	wide = { at: Levels.centre(lat, screen, 3, { octaves: 0, x: 0, y: 0 }), parts: [{ height: test_height, width: test_width, x: 0, y: 0 }], slot: 0 }
	motion = { octaves: -0.5 / 0.17, x: 12, y: 5 }
	then = Levels.bound(lat, screen, motion)
	drawn = |levels, out| match Levels.next(lat, levels, screen, motion, { ..test_budget, ms: 100000 }) {
		Tile({ into, rect: r, .. }) if out.len() < 20 => drawn(Levels.put(levels, into), out.append({ j: Levels.number(lat, into), levels: Levels.put(levels, into), pixels: r.width * r.height }))
		Copy({ into, .. }) if out.len() < 20 => drawn(Levels.put(levels, into), out)
		_ => out
	}
	steps = drawn([wide], [])
	js = steps.map(|p| p.j)
	match (steps.first(), steps.last()) {
		(Ok(first), Ok(last)) => first.j == 2 and first.pixels <= 3072 // 8 and Levels.covers(first.levels, then, 8) and js.contains(1) and js.contains(0) and last.j == -1 and whole_view(last.levels, then) and steps.len() < 20
		_ => Bool.False
	}
}

# A finer step of a zoom in does not take the buffer of the coarser one that shows its end now: with 3 buffers, for the view of now, for the
# level out of it and for the coarse step, there is none left.
expect {
	screen = test_screen(test_view(1.0e-6))
	lat = Levels.lattice(screen.view)
	motion = { octaves: -5 / 0.17, x: 12, y: 5 }
	then = Levels.bound(lat, screen, motion)
	whole = |seen, j, slot| { at: Levels.centre(lat, seen, j, { octaves: 0, x: 0, y: 0 }), parts: [{ height: test_height, width: test_width, x: 0, y: 0 }], slot }
	coarse = Levels.covering(lat, then.view) + 2
	levels = [whole(screen, 0, 0), whole(screen, 1, 1), whole(then, coarse, 2)]
	Levels.covers(levels, then, 8) and !Levels.covers(levels, then, 2) and match Levels.next(lat, levels, screen, motion, { ..test_budget, ms: 100000, slots: 3 }) {
		Tile({ into, .. }) => into.slot != 2
		Copy({ into, .. }) => into.slot != 2
		Nothing => Bool.True
	}
}

# The end of a glide is where the view then is.
expect {
	screen = test_screen(test_view(1.0e-6))
	lat = Levels.lattice(screen.view)
	then = Levels.bound(lat, screen, { octaves: -1 / 0.17, x: 12, y: 5 })
	there = test_screen(Camera.zoom(test_view(1.0e-6), test_height, 0.5, { x: 12, y: 5 }))
	off = |a, b| Camera.pixels(a.minus(b), there.view.scale).abs() < 0.001
	(grain({ at: then.view, parts: [], slot: 0 }, there.view) - 1).abs() < 0.00001 and off(then.view.center_re, there.view.center_re) and off(then.view.center_im, there.view.center_im)
}

# While the wheel turns on, 8 octaves a second and 4 slots, on a GPU that does one tile of a quarter surface in 3 frames: what is new at the
# pointer comes on time, with no pixel there over 4 and none in the view over 16.
expect {
	base = rest(test_view(1.0e-6))
	budget = { ..test_budget, ms: 100000, slots: 4 }
	motion = { octaves: -8, x: 10, y: -7 }
	var $view = test_view(1.0e-6)
	var $levels = base.levels.keep_if(|l| l.slot < 4)
	var $time = 0
	var $good = Bool.True
	for frame in 0.U32..<64 {
		$view = Camera.zoom($view, test_height, (2.0.F64).pow(-0.125), { x: 10, y: -7 })
		screen = test_screen($view)
		# 256 pixels a frame.
		$time = ($time + 256).min(256)
		while $time > 0 {
			match Levels.next(base.lat, $levels, screen, motion, budget) {
				Nothing => {
					$time = 0
				}
				Copy({ into, .. }) => {
					$time = $time - 64
					$levels = Levels.put($levels, into)
				}
				Tile({ into, rect: r, .. }) => {
					$time = $time - r.width.to_i64() * r.height.to_i64()
					$levels = Levels.put($levels, into)
				}
			}
		}
		if frame >= 16 {
			pointer = [{ x0: 40, x1: 44, y0: 29, y1: 33 }]
			sharp = $levels.fold(pointer, |left, l| if (grain(l, screen.view) <= 4) minus(left, shown(l, screen)) else left)
			$good = $good and sharp.is_empty() and Levels.covers($levels, screen, 16) and $levels.len() <= 4
		}
	}
	$good
}

# A tile that is being drawn shows over coarser levels and beside finer ones, not over a finer one.
expect {
	screen = test_screen(test_view(1.0e-6))
	lat = Levels.lattice(screen.view)
	part = |j, slot, rect| { at: Levels.centre(lat, screen, j, { octaves: 0, x: 0, y: 0 }), parts: [rect], slot }
	left = { height: test_height, width: test_width // 2, x: 0, y: 0 }
	right = { ..left, x: test_width // 2 }
	Levels.finest_there([part(2, 0, left), part(1, 1, left)], screen, part(1, 2, left)) and !Levels.finest_there([part(0, 0, left)], screen, part(1, 2, left)) and Levels.finest_there([part(0, 0, right)], screen, part(0, 2, left)) and !Levels.finest_there([part(0, 0, right)], screen, part(1, 2, right))
}

# A zoom out of 2 seconds at `octaves` a second, on a GPU that solves `rate` pixels in each of 60 frames a second and takes a quarter
# of a frame for a layer: a level shows only when its tile is done, as the view moves on. After the first half second, `bare`: the frames with
# a pixel that no level has, and `sharp`: the pixels with a grain of 2 or less, in percent.
raced : I64, F64 -> { bare : I64, honest : Bool, sharp : I64 }
raced = |rate, octaves| {
	base = rest(test_view(1.0e-6))
	at = { x: 10, y: -7 }
	octave_ms = 2304 * 1000 / 60 / rate.to_f64()
	budget = Levels.pressed({ clock: octave_ms, gpu: octave_ms, wait: 100 }, 5)
	factor = (2.0.F64).pow(octaves / 60)
	var $view = test_view(1.0e-6)
	var $levels = base.levels.keep_if(|l| l.slot < 5)
	var $going = []
	var $time = 0
	var $bare = 0
	var $sharp = 0
	var $honest = Bool.True
	for frame in 0.U32..<120 {
		$view = Camera.zoom($view, test_height, factor, at)
		screen = test_screen($view)
		$time = ($time + rate).min(rate)
		while $time > 0 {
			match $going.first() {
				Ok({ cost, into }) => {
					if cost <= $time {
						$time = $time - cost
						$levels = Levels.put($levels, into)
						$going = []
					} else {
						$going = [{ cost: cost - $time, into }]
						$time = 0
					}
				}
				Err(_) =>
					match Levels.next(base.lat, $levels, screen, { octaves, x: at.x, y: at.y }, budget) {
						Nothing => {
							$time = 0
						}
						Copy({ into, .. }) => {
							$going = [{ cost: rate // 4, into }]
						}
						Tile({ from, into, keep, rect: r }) => {
							size = { height: test_height, width: test_width }
							given = [keep, from].fold(
								[],
								|have, one| match one {
									Some(l) => have.concat(projected(l, into.at, size))
									None => have
								},
							)
							$honest = $honest and minus(boxes_of(into.parts), given.concat(boxes_of([r]))).is_empty()
							$going = [{ cost: rate // 4 + r.width.to_i64() * r.height.to_i64(), into }]
						}
					}
			}
		}
		if frame >= 30 {
			$bare = $bare + (if (Levels.covers($levels, screen, 1.0e9)) 0 else 1)
			$sharp = $sharp + 3072 - total($levels.fold([screen_box(screen)], |left, l| if (grain(l, screen.view) <= 2) minus(left, shown(l, screen)) else left))
		}
	}
	{ bare: $bare, honest: $honest, sharp: $sharp * 100 // (90 * 3072) }
}
# At each speed, on a quick GPU, on one that solves 2 % of the surface in a frame, and on one that solves less than 1 %: no frame
# has a bare edge, so much of the view has a grain of 2 or less, and no level says that it has pixels that nothing has put into it.
expect {
	at_least = |rate, octaves, sharp| {
		run = raced(rate, octaves)
		run.honest and run.bare == 0 and run.sharp >= sharp
	}
	at_least(600, 1.25, 99) and at_least(600, 3.75, 94) and at_least(600, 8, 86) and at_least(64, 1.25, 83) and at_least(64, 3.75, 58) and at_least(64, 8, 14) and at_least(20, 1.25, 69) and at_least(20, 3.75, 11) and at_least(20, 8, 6)
}

# A zoom out of 2 seconds at `octaves` a second where each piece takes `wait` frames more until it shows, as on a busy machine, on a GPU that
# solves `rate` pixels in a frame. `bare`: the frames after the first 10 with a pixel that no level has. `lost`: the pieces that
# took a level away without which a part of the view was bare that had pixels before.
waited : { octaves : F64, rate : I64, slots : U32, wait : I64 } -> { bare : I64, lost : I64 }
waited = |{ octaves, rate, slots, wait }| {
	base = rest(test_view(1.0e-6))
	at = { x: 10, y: -7 }
	octave_ms = 2304 * 1000 / 60 / rate.to_f64()
	factor = (2.0.F64).pow(octaves / 60)
	bare_of = |levels, screen| total(levels.fold([screen_box(screen)], |left, l| minus(left, shown(l, screen))))
	var $view = test_view(1.0e-6)
	var $levels = base.levels.keep_if(|l| l.slot < slots)
	var $going = []
	var $took = 100.F64
	var $begun = 0.U32
	var $time = 0
	var $bare = 0
	var $lost = 0
	for frame in 0.U32..<120 {
		$view = Camera.zoom($view, test_height, factor, at)
		screen = test_screen($view)
		$time = rate
		while $time > 0 {
			match $going.first() {
				Ok({ cost, into }) if cost <= $time => {
					$time = $time - cost
					$took = $took * 0.7 + (frame - $begun + 1).to_f64() * 5
					after = Levels.put($levels, into)
					$lost = $lost + (if (bare_of(after, screen) > bare_of($levels, screen)) 1 else 0)
					$levels = after
					$going = []
				}
				Ok({ cost, into }) => {
					$going = [{ cost: cost - $time, into }]
					$time = 0
				}
				Err(_) => {
					$begun = frame
					cost = rate // 4 + rate * wait
					match Levels.next(base.lat, $levels, screen, { octaves, x: at.x, y: at.y }, Levels.pressed({ clock: octave_ms * 1.5, gpu: octave_ms, wait: $took }, slots)) {
						Nothing => {
							$time = 0
						}
						Copy({ into, .. }) => {
							$going = [{ cost, into }]
						}
						Tile({ into, rect: r, .. }) => {
							$going = [{ cost: cost + r.width.to_i64() * r.height.to_i64(), into }]
						}
					}
				}
			}
		}
		if frame >= 10 and bare_of($levels, screen) > 0 {
			$bare = $bare + 1
		}
	}
	{ bare: $bare, lost: $lost }
}

# On a busy machine no part of the view gets bare: the cover comes in one tile and not in strips that each wait, and no piece takes the buffer
# of the level that the view needs when it shows.
expect [
	{ octaves: 2.5, rate: 64, slots: 5, wait: 5 },
	{ octaves: 3.75, rate: 200, slots: 5, wait: 2 },
	{ octaves: 8, rate: 200, slots: 5, wait: 5 },
	{ octaves: 8, rate: 600, slots: 5, wait: 5 },
	{ octaves: 2.5, rate: 200, slots: 6, wait: 5 },
].map(waited).all(|run| run.bare == 0 and run.lost == 0)

# The longer a tile takes to show, the farther ahead it is drawn: with waits of 170 ms too, no part gets bare.
expect [{ octaves: 8, rate: 600, slots: 5, wait: 10 }, { octaves: 1.25, rate: 200, slots: 5, wait: 10 }, { octaves: 1.25, rate: 200, slots: 6, wait: 10 }].map(waited).all(|run| run.bare == 0 and run.lost == 0)
expect {
	lead = |octaves, wait| Levels.lead({ octaves, x: 0, y: 0 }, { ..test_budget, wait })
	(lead(1, 0) - 0.3).abs() < 0.001 and lead(1, 100) == lead(1, 0) and (lead(2, 400) - 1.1).abs() < 0.001 and lead(8, 5000) == 2.5
}
# The rows of a tile, when the level was there before; all of the grid when it was not, or has moved.
expect {
	screen = test_screen(test_view(1.0e-6))
	lat = Levels.lattice(screen.view)
	was = { at: screen.view, parts: [{ height: 20, width: test_width, x: 0, y: 0 }], slot: 1 }
	into = { ..was, parts: was.parts.append({ height: 9, width: 30, x: 8, y: 20 }) }
	moved = { ..was, at: Levels.centre(lat, test_screen(Camera.pan(test_view(1.0e-6), test_height, 5, 0)), 0, { octaves: 0, x: 0, y: 0 }) }
	Levels.changed(Some(was), into) == Some({ from: 20, rows: 9 }) and [None, Some({ ..was, slot: 2 }), Some(moved)].all(|old| Levels.changed(old, into) == None)
}
