import bigfloat.BigFloat
import floatexp.FloatExp
import Bla
import Camera
import Cpu
import Kernels
import Math
import Orbit
import Series

## The render loop, generic over a GPU handle: `core.Gpu` on a device, or any value with the
## same methods (the CPU fake of the tests). `render!` draws one view: the first pixel of each
## block, then all of them; each pass runs the step kernel for `chunk` iterations of every
## pixel, writes the colours into the surface, presents, and counts the unfinished pixels with
## `Math.reduce`.
##
## An app that pans and zooms keeps the `Picture` instead: `room!` makes its buffers, `refine!`
## draws it and gives it back after each pass, `show!` puts it into the surface as another view
## sees it with no iteration, and `move!` makes the picture of a new view from it: each pixel
## on the same point of the plane goes on from its state.
Render :: [].{

	## The buffers of a picture of at most `capacity` pixels: the states and the picture under
	## them (what a pixel with no outcome shows, `Math.lay`), each with the buffer that the next
	## dispatch writes. Only `next` and `spare` are written, so a task that is canceled in a
	## dispatch leaves the picture whole.
	Room(b) : { capacity : U32, next : b, now : b, spare : b, under : b }

	## A picture and how far it is. `anchor`: the center of its reference orbit (`Perturb`), or
	## the point that the F32 kernel counts from. `offset`: the view center minus the anchor, in
	## pixels (`x` right, `y` up; `Camera.grid_offset`). `points`: the length of the orbit.
	## `block`: above 1, the first pixels of the blocks are drawn first, and stand for them.
	Picture(b) : {
		anchor : { im : BigFloat, re : BigFloat },
		block : U32,
		height : U32,
		kind : [Direct, Perturb],
		offset : { x : F32, y : F32 },
		points : U64,
		room : Render.Room(b),
		view : Orbit.View,
		width : U32,
	}

	## Where a new view is in a picture: its pixel `x` is at `x * ratio + shift_x`, `y`
	## likewise. `aligned`: the pixels of the two grids meet exactly, so states can go over.
	Place : { aligned : Bool, ratio : F64, shift_x : F64, shift_y : F64 }

	## How the colour kernel paints (`Math.GridParams.look`): `Full` with the neighbours of each
	## pixel (`Paint.lit`), `Plain` each pixel on its own.
	Look : [Full, Plain]

	## `method`: `Direct` iterates in F32, `Perturb` uses the reference orbit, `Auto` takes
	## `Perturb` when a pixel is smaller than `2^-16`. `chunk`: iterations of a pixel in one
	## pass (a pass must not run long enough to reset the GPU). `coarse`: the first grid has
	## one pixel for a `coarse` by `coarse` block (1: no coarse grid). `table`: the bilinear
	## approximation table of the orbit (`Bla.table`), or empty: then every iteration runs.
	## With a table, `chunk` counts turns, and one turn may take many iterations. `offset`: the
	## view center minus the center of the orbit, in pixels of the surface (`x` right, `y` up),
	## when the orbit is of another view (`Camera.offset`). `series`: the series of the orbit (`Series.bytes`), or empty: then
	## `Math.shallow` runs every iteration.
	Options : { chunk : U32, coarse : U32, look : Render.Look, method : [Auto, Direct, Perturb], offset : { x : F32, y : F32 }, series : List(U8), table : List(U8) }

	options : Render.Options
	options = { chunk: 200, coarse: 4, look: Full, method: Auto, offset: { x: 0, y: 0 }, series: [], table: [] }

	## A surface and its size in device pixels.
	Target(sf) : { height : U32, surface : sf, width : U32 }

	## The most pixels of a surface: a grid of 4096 by 65535 invocations. A device may have a
	## lower limit for the size of a buffer (the states are 24 bytes a pixel), which its host
	## reports.
	max_pixels : U32
	max_pixels = 4096 * 65535

	## The grid of `items` invocations: rows of 4096 (64 workgroups), so that a kernel counts
	## its index as in a 1-D dispatch.
	grid : U32 -> { x : U32, y : U32, z : U32 }
	grid = |items| { x: items.min(4096), y: (items + 4095).div_trunc_by(4096), z: 1 }

	## The methods a GPU handle needs, as `core.Gpu` has them. `b` is the buffer type, `p`
	## the pipeline type, `sf` the surface, `t` a texture (unused).
	g.Compute(p, b, sf, t, e) :
		where [
			g.upload! : g, { usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]), owner : [Task, App, Surface(sf)] }, List(U8) => Try(b, [Canceled, Invalid(Str), ..e]),
			g.buffer! : g, { size : U64, usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]), owner : [Task, App, Surface(sf)] } => Try(b, [Canceled, Invalid(Str), ..e]),
			g.pipeline! : g, Kernels.Kernel => Try(p, [Canceled, Invalid(Str), ..e]),
			g.dispatch_grid! : g, p, List([Buf(b), Tex(t), Surf(sf)]), { x : U32, y : U32, z : U32 } => Try({}, [Canceled, Invalid(Str), ..e]),
			g.read! : g, b, U64, U64 => Try(List(U8), [Canceled, Invalid(Str), ..e]),
			g.frame! : g, sf => Try({}, [Canceled, Invalid(Str), ..e]),
		]

	## Draw `view` into the target, with the orbit bytes of `Orbit.reference(view)` (empty
	## for `Direct`); presents after each pass. `passes`: the number of step dispatches;
	## `state`: the buffer of the final states (one, or none for an empty target; it may be
	## longer than the grid). Buffers belong to the calling task.
	render! : g, Render.Target(sf), Orbit.View, List(U8), Render.Options => Try({ passes : U64, state : List(b) }, [Canceled, Invalid(Str), ..e])
		where [g.Compute(p, b, sf, t, e)]
	render! = |gpu, target, view, orbit, opts| {
		pixels = target.width.to_u64() * target.height.to_u64()
		if pixels == 0 {
			return Ok({ passes: 0, state: [] })
		}
		if pixels > max_u64 {
			return Err(Invalid("mandelbrot: a surface of more than ${Render.max_pixels.to_str()} pixels"))
		}
		perturb = match opts.method {
			Direct => Bool.False
			Perturb => Bool.True
			Auto => view.scale.e < -16
		}
		room = Render.room!(gpu, Task, pixels.to_u32_wrap())?
		picture = {
			anchor: { im: view.center_im, re: view.center_re },
			block: opts.coarse.max(1),
			height: target.height,
			kind: if (perturb) Perturb else Direct,
			offset: opts.offset,
			points: Orbit.count(orbit),
			room,
			view,
			width: target.width,
		}
		done = Render.refine!(gpu, target, picture, { look: opts.look, orbit, pace: Fixed(opts.chunk.max(1)), plain: if (perturb) Orbit.plain(orbit) else [], series: opts.series, table: opts.table }, |_, _| {})?
		Ok({ passes: done.times.passes, state: [done.picture.room.now] })
	}

	## Buffers for pictures of up to `pixels` pixels: 56 bytes a pixel.
	room! : g, [Task, App, Surface(sf)], U32 => Try(Render.Room(b), [Canceled, Invalid(Str), ..e])
		where [g.Compute(p, b, sf, t, e)]
	room! = |gpu, owner, pixels| {
		# A whole number of states of both kernels.
		capacity = (pixels + 63).div_trunc_by(64) * 64
		usage = [Storage, CopySrc]
		states = capacity.to_u64() * 24
		words = capacity.to_u64() * 4
		now = gpu.buffer!({ size: states, usage, owner })?
		next = gpu.buffer!({ size: states, usage, owner })?
		under = gpu.buffer!({ size: words, usage, owner })?
		spare = gpu.buffer!({ size: words, usage, owner })?
		Ok({ capacity, next, now, spare, under })
	}

	## The time of a `refine!` so far, in ms: `step` (the iterations), `count` (the count of the
	## unfinished pixels) and `show` (colours and present), each with its wait for the GPU.
	## `chunk`: the turns of the last pass. `left`: the unfinished pixels at the last count.
	Times : { chunk : U32, count : U64, left : U32, passes : U64, show : U64, step : U64 }

	no_times : Render.Times
	no_times = { chunk: 0, count: 0, left: 0, passes: 0, show: 0, step: 0 }

	## How `refine!` cuts the work into passes. `Fixed`: that many turns each, with a present after
	## each one. `Paced`: passes of about `ms` ms, from a first one that a slow GPU ends in time,
	## with `now!` the clock in ms, and a present every `show` ms, then at the end.
	## A cancel waits for the pass that runs, so `ms` is also how long a drag may stall.
	Pace : [Fixed(U32), Paced({ ms : U64, now! : () => U64, show : U64 })]

	## What the step kernel of a picture reads besides its states: the pipeline, the orbit and
	## its table in buffers of the task, `bla`, the entries of the table (`Math.PerturbParams`), and the series of the orbit.
	## Good for each picture of the same kind, orbit and table whose pixel is `2^-60` or more
	## (`deep` is `False`), or of any size when `deep` is `True`.
	Sources(b, p) : { bla : U32, deep : Bool, orbit : [None, Shallow(b), Deep({ orbit : b, plain : b, table : b })], series : List(U8), step : p }

	## The bytes of a reference orbit (`Orbit.bytes`, `Orbit.plain`), its series (`Series.bytes`) and its table; empty for `Direct`.
	Bytes : { orbit : List(U8), plain : List(U8), series : List(U8), table : List(U8) }

	sources! : g, Render.Picture(b), Render.Bytes => Try(Render.Sources(b, p), [Canceled, Invalid(Str), ..e])
		where [g.Compute(p, b, sf, t, e)]
	sources! = |gpu, picture, { orbit, plain, series, table }| {
		perturb = picture.kind == Perturb
		# In F32 alone where no value leaves its range.
		deep = perturb and !(table.is_empty() and picture.view.scale.e >= -60)
		step = gpu.pipeline!(if (deep) Kernels.perturb else if (perturb) Kernels.shallow else Kernels.direct)?
		starts = Bla.starts(Orbit.count(orbit))
		bla = if (perturb and !table.is_empty()) starts.to_u32_wrap() else 0
		if bla > 0 and table.len() != Bla.stored(starts) * 32 {
			return Err(Invalid("mandelbrot: the table is not the table of this orbit"))
		}
		upload! = |bytes| gpu.upload!({ usage: [Storage], owner: Task }, bytes)
		buffers =
			if deep {
				# A binding cannot be empty.
				Deep({ orbit: upload!(orbit)?, plain: upload!(plain)?, table: upload!(if (bla > 0) table else List.repeat(0, 32))? })
			} else if perturb {
				Shallow(upload!(plain)?)
			} else {
				None
			}
		Ok({ bla, deep, orbit: buffers, series: if (perturb and !deep) series else [], step })
	}

	step_binds : Render.Sources(b, p), b, b, b -> List([Buf(b), Tex(t), Surf(sf)])
	step_binds = |sources, params, from, to|
		match sources.orbit {
			Deep(d) => [Buf(d.orbit), Buf(params), Buf(d.plain), Buf(from), Buf(d.table), Buf(to)]
			Shallow(plain) => [Buf(params), Buf(plain), Buf(from), Buf(to)]
			None => [Buf(params), Buf(from), Buf(to)]
		}

	# The parameters of the step kernel for `chunk` turns of `picture`.
	step_bytes : Render.Picture(b), Render.Sources(b, p), U32 -> List(U8)
	step_bytes = |picture, sources, chunk| {
		view = picture.view
		if picture.kind == Perturb {
			first = Series.start(sources.series, { limit: view.limit, reach: Camera.reach(view.scale, picture.width, picture.height, picture.offset), step: view.scale })
			Cpu.perturb_params_bytes({
				bla: sources.bla,
				block: picture.block,
				chunk,
				height: picture.height,
				limit: view.limit,
				off_x: picture.offset.x,
				off_y: picture.offset.y,
				orbit_len: picture.points.to_u32_wrap(),
				s1i: first.s1i,
				s1r: first.s1r,
				s2i: first.s2i,
				s2r: first.s2r,
				s3i: first.s3i,
				s3r: first.s3r,
				shrink: first.shrink,
				skip: first.skip,
				step_e: view.scale.e,
				step_m: view.scale.m,
				width: picture.width,
			})
		} else {
			Cpu.direct_params_bytes({
				block: picture.block,
				chunk,
				ci: picture.anchor.im.to_f64().to_f32_wrap(),
				cr: picture.anchor.re.to_f64().to_f32_wrap(),
				height: picture.height,
				limit: view.limit,
				off_x: picture.offset.x,
				off_y: picture.offset.y,
				step: view.scale.to_f64().to_f32_wrap(),
				width: picture.width,
			})
		}
	}

	## The buffers of sketches of at most `capacity` pixels: `blank`, states that no dispatch
	## writes, and two rooms, one for the sketch on the screen and one for the next.
	Pad(b) : { blank : b, one : Render.Room(b), two : Render.Room(b) }

	pad! : g, [Task, App, Surface(sf)], U32 => Try(Render.Pad(b), [Canceled, Invalid(Str), ..e])
		where [g.Compute(p, b, sf, t, e)]
	pad! = |gpu, owner, pixels| {
		one = Render.room!(gpu, owner, pixels)?
		two = Render.room!(gpu, owner, pixels)?
		blank = gpu.buffer!({ size: one.capacity.to_u64() * 24, usage: [Storage, CopySrc], owner })?
		Ok({ blank, one, two })
	}

	## The size of the grid that has a pixel for `side` by `side` pixels of a surface, and one
	## more: its middle pixel is on the middle of the surface, so half a pixel is missing at an end.
	sketch_size : U32, U32, U32 -> { height : U32, width : U32 }
	sketch_size = |width, height, side| {
		part = |n| (n + side - 1).div_trunc_by(side) + 1
		{ height: part(height), width: part(width) }
	}

	## The size of a buffer for `sketch_bytes`: whole numbers of the parameters of each step
	## kernel (40 and 76 bytes), as a binding must be.
	sketch_params : U64
	sketch_params = 760

	sketch_bytes : Render.Picture(b), Render.Sources(b, p), U32 -> List(U8)
	sketch_bytes = |picture, sources, turns| Render.step_bytes(picture, sources, turns)

	## Some turns of a coarse `picture` (`sketch_size`) in one dispatch, with no count and no
	## present: from nothing (`First`), or on from the turns before (`Next`). It is done after
	## `limit` turns in all. `picture.room` is a room of `pad`. `params`: a buffer with
	## `sketch_bytes`. The caller sees to it that the work is short.
	sketch! : g, Render.Picture(b), Render.Pad(b), Render.Sources(b, p), b, [First, Next] => Try(Render.Picture(b), [Canceled, Invalid(Str), ..e])
		where [g.Compute(p, b, sf, t, e)]
	sketch! = |gpu, picture, pad, sources, params, part| {
		room = picture.room
		from = if (part == First) pad.blank else room.now
		gpu.dispatch_grid!(sources.step, Render.step_binds(sources, params, from, room.next), Render.grid(picture.width * picture.height))?
		Ok({ ..picture, room: { ..room, next: room.now, now: room.next } })
	}

	## Go on with `picture` until every pixel is done: `block` pixels first, then all of them.
	## After each pass and its count `keep!` gets the picture as it is now: keep that one to
	## go on from it when the task is canceled. `orbit`, `plain`, `series` and `table` are those of the anchor (empty for `Direct`).
	refine! : g, Render.Target(sf), Render.Picture(b), { look : Render.Look, orbit : List(U8), pace : Render.Pace, plain : List(U8), series : List(U8), table : List(U8) }, (Render.Picture(b), Render.Times => {}) => Try({ picture : Render.Picture(b), times : Render.Times }, [Canceled, Invalid(Str), ..e])
		where [g.Compute(p, b, sf, t, e)]
	refine! = |gpu, target, picture, opts, keep!| {
		view = picture.view
		perturb = picture.kind == Perturb
		sources = Render.sources!(gpu, picture, { orbit: opts.orbit, plain: opts.plain, series: opts.series, table: opts.table })?
		reduce = gpu.pipeline!(Kernels.reduce)?
		count = picture.width * picture.height
		show_params = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes({ main: picture, rest: None }, view, target.width, target.height, opts.look))?
		now! = || match opts.pace {
			Fixed(_) => 0
			Paced(p) => (p.now!)()
		}
		var $times = Render.no_times
		var $picture = picture
		var $shown = now!()
		for block in if (picture.block > 1) [picture.block, 1] else [1] {
			params_of! = |chunk| gpu.upload!({ usage: [Storage], owner: Task }, Render.step_bytes({ ..picture, block }, sources, chunk))
			first = match opts.pace {
				Fixed(n) => n
				# The last pass of the blocks knows how fast this GPU is.
				Paced(_) => Render.first_chunk(count // (block * block), sources.deep).max($times.chunk // (picture.block * picture.block)).min(view.limit)
			}
			# The levels of the count: blocks of 16 until the CPU can take the sum. (Longer blocks need fewer
			# dispatches, but at 4K they cost twice the time.)
			var $levels = []
			var $len = count
			var $word_stride = if (perturb) 6 else 4
			var $mode = 0
			while $mode == 0 or $len > 4096 {
				sums = ($len + 15).div_trunc_by(16)
				params = gpu.upload!({ usage: [Storage], owner: Task }, Cpu.reduce_params_bytes({ block, len: $len, mode: $mode, stride: $word_stride, width: picture.width }))?
				out = gpu.buffer!({ size: sums.to_u64() * 4, usage: [Storage, CopySrc], owner: Task })?
				$levels = $levels.append({ out, params, sums })
				$len = sums
				$word_stride = 1
				$mode = 1
			}
			var $chunk = first.max(1)
			var $before = { chunk: 0, took: 0 }
			var $params = params_of!($chunk)?
			# Every pass does one iteration of each pixel at least, so the passes are bounded.
			var $left = view.limit + 1
			while $left > 0 {
				room = $picture.room
				start = now!()
				gpu.dispatch_grid!(sources.step, Render.step_binds(sources, $params, room.now, room.next), Render.grid(count))?
				stepped = now!()
				$picture = { ..$picture, room: { ..room, next: room.now, now: room.next } }
				$times = { ..$times, chunk: $chunk, passes: $times.passes + 1, step: $times.step + (stepped - start) }
				ran = $left.minus_wrap($chunk.min($left))
				# A count costs about as much as a pass, so `Paced` counts when it presents, and after
				# the first pass (with a table that one is often the last). After `limit` turns every
				# pixel is done.
				due = match opts.pace {
					Fixed(_) => Bool.True
					Paced(p) => ran == 0 or $times.passes == 1 or stepped - $shown >= p.show
				}
				$left = ran
				if due {
					unfinished =
						if ran == 0 {
							0
						} else {
							var $words = $picture.room.now
							for level in $levels {
								gpu.dispatch_grid!(reduce, [Buf(level.params), Buf($words), Buf(level.out)], Render.grid(level.sums))?
								$words = level.out
							}
							Cpu.words_of(gpu.read!($words, 0, $len.to_u64() * 4)?).fold(0.U32, |a, n| a.plus_wrap(n))
						}
					$times = { ..$times, count: $times.count + (now!() - stepped), left: unfinished }
					$left = if (unfinished == 0) 0 else ran
				}
				keep!($picture, $times)
				ready = now!()
				last = $left == 0 and block == 1
				show = match opts.pace {
					Fixed(_) => Bool.True
					Paced(p) => last or ready - $shown >= p.show
				}
				if show {
					Render.show!(gpu, target, { main: $picture, rest: None }, show_params)?
					$shown = now!()
					$times = { ..$times, show: $times.show + ($shown - ready) }
				}
				next = match opts.pace {
					Fixed(n) => n
					Paced(p) => Render.next_chunk($before, { chunk: $chunk, took: stepped - start }, p.ms, first).min(view.limit)
				}
				$before = { chunk: $chunk, took: stepped - start }
				if next != $chunk and $left > 0 {
					$chunk = next
					$params = params_of!(next)?
				}
			}
		}
		Ok({ picture: $picture, times: $times })
	}

	## The turns of the first paced pass over `pixels` pixels: 240 million turns in all in F32,
	## 5 ms on the GPU of a laptop and 0.6 s on a software one. `deep`: a third of that, as a turn
	## of `Math.perturb` costs more.
	first_chunk : U32, Bool -> U32
	first_chunk = |pixels, deep| {
		turns = if (deep) 80_000_000 else 240_000_000
		(turns // pixels.max(1)).max(16)
	}

	## The turns of the next pass, for passes of `ms`, after one of `last.chunk` turns that took
	## `last.took` ms and came after `before`: at most 16 times as many. A turn costs less in each
	## pass, as pixels finish. When a shorter pass took about as long as the one before it, the
	## time is not that of the turns (another program has the GPU, or the wait is long): more turns
	## then, as fewer only add passes. Never under `least`.
	next_chunk : { chunk : U32, took : U64 }, { chunk : U32, took : U64 }, U64, U32 -> U32
	next_chunk = |before, last, ms, least| {
		chunk = last.chunk
		took = last.took
		next =
			if took * 16 <= ms {
				chunk * 16
			} else if took * 4 >= ms * 3 and took * 4 <= ms * 5 {
				chunk
			} else if took > ms and before.chunk > chunk and took * 4 > before.took * 3 {
				chunk * 2
			} else {
				(chunk.to_u64() * ms // took).to_u32_wrap()
			}
		next.max(least)
	}

	## One or two pictures of parts of a view: `main` where it has something, else `rest`.
	Scene(b) : { main : Render.Picture(b), rest : [None, Some(Render.Picture(b))] }

	## What two pictures show of `view`, the one with the finer pixels first (`one` of equals).
	## `None` when no part of either is in the view.
	scene : [None, Some(Render.Picture(b))], [None, Some(Render.Picture(b))], Orbit.View, U32, U32 -> [None, Some(Render.Scene(b))]
	scene = |one, two, view, width, height| {
		seen = |layer|
			match layer {
				Some(p) => {
					place = Render.locate(p, view, width, height)
					if (Render.overlap(p, place, width, height) > 0) Some({ grain: Render.grain(place), p }) else None
				}
				None => None
			}
		match (seen(one), seen(two)) {
			(Some(a), Some(b)) => if (b.grain < a.grain) Some({ main: b.p, rest: Some(a.p) }) else Some({ main: a.p, rest: Some(b.p) })
			(Some(a), None) => Some({ main: a.p, rest: None })
			(None, Some(b)) => Some({ main: b.p, rest: None })
			(None, None) => None
		}
	}

	## The size of a pixel of the picture at `place`, in pixels of the view; at least 1.
	grain : Render.Place -> F64
	grain = |place| if (place.ratio <= 0) 1.0e9 else (1 / place.ratio).max(1)

	## Colour the surface with `scene` and present it: no iteration runs. `params`: a buffer
	## with `scene_bytes`, which says as what view.
	show! : g, Render.Target(sf), Render.Scene(b), b => Try({}, [Canceled, Invalid(Str), ..e])
		where [g.Compute(p, b, sf, t, e)]
	show! = |gpu, target, layers, params| {
		Render.paint!(gpu, target, layers, params)?
		gpu.frame!(target.surface)
	}

	## `show!` without the present.
	paint! : g, Render.Target(sf), Render.Scene(b), b => Try({}, [Canceled, Invalid(Str), ..e])
		where [g.Compute(p, b, sf, t, e)]
	paint! = |gpu, target, layers, params| {
		colour = gpu.pipeline!(Kernels.colour)?
		gpu.dispatch_grid!(colour, Render.scene_binds(layers, params).append(Surf(target.surface)), Render.grid(target.width * target.height))
	}

	scene_binds : Render.Scene(b), b -> List([Buf(b), Tex(t), Surf(sf)])
	scene_binds = |layers, params| {
		rest = match layers.rest {
			Some(p) => p
			None => layers.main
		}
		[Buf(params), Buf(rest.room.now), Buf(layers.main.room.under), Buf(layers.main.room.now)]
	}

	## The picture `next` (its `room` new or that of `old`) with what `old` knows of it. Each
	## pixel of `next` on a point of `old` takes its state (`reuse`); every pixel gets under it
	## what `seen` shows there, a scene of `next.view` with `old` in it. `old` stays whole until
	## the caller lets go of it.
	move! : g, Render.Picture(b), [None, Some(Render.Scene(b))], Render.Picture(b), Render.Look => Try(Render.Picture(b), [Canceled, Invalid(Str), ..e])
		where [g.Compute(p, b, sf, t, e)]
	move! = |gpu, old, seen, next, look| {
		lay = gpu.pipeline!(Kernels.lay)?
		carry = gpu.pipeline!(if (next.kind == Perturb) Kernels.carry_perturb else Kernels.carry_direct)?
		items = Render.grid(next.width * next.height)
		(layers, lay_bytes) =
			match seen {
				Some(s) => (s, Render.scene_bytes(s, next.view, next.width, next.height, look))
				None => {
					nothing = Cpu.grid_params_bytes(Cpu.no_grid(next.width))
					({ main: old, rest: None }, nothing.concat(nothing))
				}
			}
		lay_params = gpu.upload!({ usage: [Storage], owner: Task }, lay_bytes)?
		gpu.dispatch_grid!(lay, Render.scene_binds(layers, lay_params).append(Buf(next.room.spare)), items)?
		place = Render.locate(old, next.view, next.width, next.height)
		carry_bytes = Cpu.grid_params_bytes({ ..Render.grid_params(old, place, next.width), limit: next.view.limit, reuse: Render.reuse(old, next) })
		carry_params = gpu.upload!({ usage: [Storage], owner: Task }, carry_bytes)?
		gpu.dispatch_grid!(carry, [Buf(carry_params), Buf(old.room.now), Buf(next.room.next)], items)?
		Ok({ ..next, room: { ..next.room, next: next.room.now, now: next.room.next, spare: next.room.under, under: next.room.spare } })
	}

	## Which states go from `old` to `next` (`Math.GridParams.reuse`): all of them (2) with the
	## same anchor, the finished ones (1) with another, none (0) when the grids do not meet or
	## the kernel is another.
	reuse : Render.Picture(b), Render.Picture(b) -> U32
	reuse = |old, next|
		if old.kind != next.kind or !Render.locate(old, next.view, next.width, next.height).aligned {
			0
		} else if old.anchor.re == next.anchor.re and old.anchor.im == next.anchor.im and next.points >= old.points {
			2
		} else {
			1
		}

	## The place of the picture itself.
	here : Render.Place
	here = { aligned: Bool.True, ratio: 1, shift_x: 0, shift_y: 0 }

	## The place that shows nothing of a picture.
	nowhere : Render.Place
	nowhere = { aligned: Bool.False, ratio: 0, shift_x: -10, shift_y: -10 }

	## The place of `view`, drawn `width` by `height` pixels, in `picture`. A view with nothing
	## in common, or of another scale by `2^20` and more, is `nowhere`.
	locate : Render.Picture(b), Orbit.View, U32, U32 -> Render.Place
	locate = |picture, view, width, height| {
		old = picture.view
		finer = view.scale.e - old.scale.e
		if finer.abs() > 20 {
			return Render.nowhere
		}
		half = |n| n.div_trunc_by(2).to_f64()
		ratio = view.scale.m.to_f64() / old.scale.m.to_f64() * FloatExp.from_parts({ m: 1, e: finer }).to_f64()
		shift_x = half(picture.width) + Camera.pixels(view.center_re.minus(old.center_re), old.scale) - half(width) * ratio
		shift_y = half(picture.height) - Camera.pixels(view.center_im.minus(old.center_im), old.scale) - half(height) * ratio
		# Past this an `F32` has not the bits for a part of a pixel.
		if !(shift_x.abs() < 65536 and shift_y.abs() < 65536) {
			return Render.nowhere
		}
		# With these bits the kernel's `F32` places are exact, so it finds the pixels that meet.
		aligned = view.scale.m == old.scale.m and finer.abs() <= 4 and whole(shift_x * 128) and whole(shift_y * 128)
		{ aligned, ratio, shift_x, shift_y }
	}

	## The part of a `width` by `height` grid at `place` that `picture` covers, 0 to 1. A
	## picture of another scale by more than 16 counts as 0: the blocks of the new view say more
	## than its pixels do.
	covered : Render.Picture(b), Render.Place, U32, U32 -> F64
	covered = |picture, place, width, height|
		if (place.ratio < 0.0625 or place.ratio > 16) 0 else Render.overlap(picture, place, width, height)

	## `covered` at any scale.
	overlap : Render.Picture(b), Render.Place, U32, U32 -> F64
	overlap = |picture, place, width, height| {
		if place.ratio <= 0 {
			return 0
		}
		part = |old, new, shift| {
			low = ((0 - 0.5 - shift) / place.ratio).max(0)
			high = ((old.to_f64() - 0.5 - shift) / place.ratio).min(new.to_f64())
			(high - low).max(0) / new.to_f64()
		}
		part(picture.width, width, place.shift_x) * part(picture.height, height, place.shift_y)
	}

	## The bytes of the `params` of `show!`: `scene` as `view` on a surface sees it, in the
	## colours of the limit of `view`.
	scene_bytes : Render.Scene(b), Orbit.View, U32, U32, Render.Look -> List(U8)
	scene_bytes = |layers, view, width, height, look| {
		bytes = |p| Cpu.grid_params_bytes({ ..Render.grid_params(p, Render.locate(p, view, width, height), width), limit: view.limit, look: if (look == Full) 1 else 0 })
		bytes(layers.main).concat(
			match layers.rest {
				Some(p) => bytes(p)
				None => Cpu.grid_params_bytes(Cpu.no_grid(width))
			},
		)
	}

	grid_params : Render.Picture(b), Render.Place, U32 -> Math.GridParams
	grid_params = |picture, place, width| {
		block: picture.block,
		grid_height: picture.height,
		grid_width: picture.width,
		limit: picture.view.limit,
		look: 0,
		n_word: if (picture.kind == Perturb) 5 else 1,
		ratio: place.ratio.to_f32_wrap(),
		reuse: 0,
		shift_x: place.shift_x.to_f32_wrap(),
		shift_y: place.shift_y.to_f32_wrap(),
		stride: if (picture.kind == Perturb) 6 else 4,
		width,
	}
}

whole : F64 -> Bool
whole = |x| match x.floor_to_i64_try() {
	Ok(n) => n.to_f64() == x
	Err(_) => Bool.False
}

max_u64 : U64
max_u64 = Render.max_pixels.to_u64()

expect Render.sketch_size(1864, 757, 8) == { height: 96, width: 234 } and Render.sketch_size(3, 1, 8) == { height: 2, width: 2 }

expect Render.first_chunk(720_000, Bool.False) == 333 and Render.first_chunk(8_000_000, Bool.True) == 16

# Passes of 40 ms: grow by 16 at most, stay when near, shrink to fit, but not under the least.
expect [1, 10, 20, 35, 45, 400].map(|took| Render.next_chunk({ chunk: 0, took: 0 }, { chunk: 100, took }, 40, 16)) == [1600, 400, 200, 100, 100, 16]

# A GPU that is busy with other work: each pass waits 60 ms, whatever its turns. The passes get
# longer, not ever shorter.
expect {
	var $before = { chunk: 0, took: 0 }
	var $last = { chunk: 400, took: 60 }
	for _ in 0.U32..<20 {
		chunk = Render.next_chunk($before, $last, 12, 40)
		$before = $last
		$last = { chunk, took: 60 }
	}
	$last.chunk >= 80
}

expect Render.grid(1) == { x: 1, y: 1, z: 1 } and Render.grid(4097) == { x: 4096, y: 2, z: 1 } and Render.grid(3840 * 2160) == { x: 4096, y: 2025, z: 1 }

# The view math that `render!` uses.
expect FloatExp.from_f64(0.00001).e < -16 and FloatExp.from_f64(0.001).e >= -16

expect Math.below({ m: 1, e: 0 }, { m: 1, e: 1 }) and Math.below(FloatExp.zero, FloatExp.from_f32(1)) and !Math.below(FloatExp.from_f32(1), FloatExp.zero)

# A picture of 40 by 30 pixels, and the place of a view that moved from it.
test_picture : Camera.View -> Render.Picture({})
test_picture = |view| {
	anchor: { im: view.im, re: view.re },
	block: 1,
	height: 30,
	kind: Perturb,
	offset: { x: 0, y: 0 },
	points: 10,
	room: { capacity: 1200, next: {}, now: {}, spare: {}, under: {} },
	view: test_view(view),
	width: 40,
}

test_view : Camera.View -> Orbit.View
test_view = |view| { center_im: view.im, center_re: view.re, limit: 100, scale: Camera.step(view, 30) }

test_camera : Camera.View
test_camera = { ..Camera.home, span: FloatExp.from_f64(1.0e-6) }

# A drag by 5 right and 3 down: pixel (5, 3) is the old pixel (0, 0).
expect {
	place = Render.locate(test_picture(test_camera), test_view(Camera.pan(test_camera, 30, 5, 3)), 40, 30)
	place == { aligned: Bool.True, ratio: 1, shift_x: -5, shift_y: -3 } and Render.covered(test_picture(test_camera), place, 40, 30) > 0.7
}

# Zoom in and out by 2 at (6, 4): the pixel there stays, and the grids meet.
expect {
	at = |factor| Render.locate(test_picture(test_camera), test_view(Camera.zoom(test_camera, 30, factor, { x: 6, y: 4 })), 40, 30)
	(into, out) = (at(0.5), at(2.0))
	stays = |p| (p.shift_x + 26 * p.ratio, p.shift_y + 11 * p.ratio) == (26, 11)
	into.aligned and out.aligned and into.ratio == 0.5 and out.ratio == 2 and stays(into) and stays(out)
}

# Half a pixel, and a surface of another height, do not meet the old grid; a far view shares nothing.
expect {
	picture = test_picture(test_camera)
	half = Render.locate(picture, test_view(Camera.pan(test_camera, 30, 0.501, 0)), 40, 30)
	taller = Render.locate(picture, { ..picture.view, scale: Camera.step(test_camera, 37) }, 50, 37)
	far = Render.locate(picture, test_view(Camera.home), 40, 30)
	!half.aligned and !taller.aligned and taller.ratio < 1 and Render.covered(picture, taller, 50, 37) > 0.9 and Render.covered(picture, far, 40, 30) == 0
}

expect {
	old = test_picture(test_camera)
	next = { ..old, view: test_view(Camera.pan(test_camera, 30, 5, 3)) }
	other = { ..next, anchor: { im: next.view.center_im, re: next.view.center_re } }
	Render.reuse(old, next) == 2 and Render.reuse(old, other) == 1 and Render.reuse(old, { ..next, points: 9 }) == 1 and Render.reuse(old, { ..next, kind: Direct }) == 0
}

# A zoom in by 1024 has a place for the preview, but the new picture takes nothing from the old.
expect {
	place = Render.locate(test_picture(test_camera), test_view(Camera.zoom(test_camera, 30, 0.0009765625, { x: 6, y: 4 })), 40, 30)
	!place.aligned and place.ratio == 0.0009765625 and Render.covered(test_picture(test_camera), place, 40, 30) == 0
}

# Of two pictures of a view, the finer one is on top: a sketch of one pixel for 4 by 4 until the
# old picture is stretched by more. A picture of another place is not there.
expect {
	old = test_picture(test_camera)
	at = |factor| test_view(Camera.zoom(test_camera, 30, factor, { x: 0, y: 0 }))
	size = Render.sketch_size(40, 30, 4)
	sketch = |v| { ..old, height: size.height, view: { ..v, scale: v.scale.times_pow2(2) }, width: size.width }
	top = |v|
		match Render.scene(Some(old), Some(sketch(v)), v, 40, 30) {
			Some({ main, rest: Some(_) }) => main.width
			_ => 0
		}
	covers = Render.overlap(sketch(at(0.125)), Render.locate(sketch(at(0.125)), at(0.125), 40, 30), 40, 30)
	far = Render.scene(Some(old), None, test_view(Camera.pan(test_camera, 30, 400, 0)), 40, 30)
	top(at(0.5)) == 40 and top(at(2.0)) == 40 and top(at(0.125)) == size.width and covers > 0.99 and match far {
		None => Bool.True
		Some(_) => Bool.False
	}
}
