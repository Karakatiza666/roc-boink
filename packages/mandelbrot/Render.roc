import bigfloat.BigFloat
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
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
## The GPU work goes as command lists (`core.Encoder`): a pass is one list, its count and its
## colours are a second one, and `refine!` sends the next pass before it waits for the one before
## (`send!`, `wait!`). It sizes the passes by the GPU time that `wait!` gives.
##
## An app that pans and zooms keeps the `Picture` instead: `room!` makes its buffers, `refine!`
## draws it and gives it back after each pass, and `move!` makes the picture of a new view from
## it: each pixel on the same point of the plane goes on from its state.
##
## Beside the picture there are layers: grids of field words alone, 4 bytes a pixel, so many
## of them fit (`slots!`). `show!` puts a `Scene`, a picture and up to five layers, into the
## surface as any view sees it, with no iteration, and `lay!` puts one into a layer. While a view
## moves, the layers are the octave levels of `Levels`: a tile of one is solved in bands
## of rows with no states (`band_list`).
Render :: [].{

	## The buffers of a picture of at most `capacity` pixels: its states, `now`, the buffer
	## that the next pass writes, and the layer under them (what a pixel with no outcome
	## shows). Only `next` and the spare layer (`Slots`) are written, so a task that is canceled in a
	## dispatch leaves the picture whole.
	Room(b) : { capacity : U32, next : b, now : b, under : b }

	## Buffers of layers of at most `capacity` pixels. Only `spare` and `tile` are written: the layer in `spare`
	## then takes the place of an older one, whose buffer is the next spare one. `tile`: the part of a level that is
	## being solved (`band_list`).
	Slots(b) : { all : List(b), capacity : U32, spare : b, tile : b }

	## Two buffers of states of at most `capacity` pixels, for the tiles of the levels.
	Tiles(b) : { capacity : U32, next : b, now : b }

	## A grid of field words: pixel `(width // 2, height // 2)` is the center of `view`.
	Layer(b) : { height : U32, view : Orbit.View, width : U32, words : b }

	## What a frame shows: of `main`, then of the first of the `layers` (at most five) that
	## has something at a pixel.
	Scene(b) : { layers : List(Render.Layer(b)), main : [None, Some(Render.Picture(b))] }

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

	## The methods a GPU handle needs, as `core.Gpu` has them. Its buffers and surfaces are
	## those of `core.GpuDevice`.
	g.Compute(e) :
		where [
			g.upload! : g, { usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]), owner : [Task, App, Surface(GpuDevice.Surface)] }, List(U8) => Try(GpuDevice.Buffer, [Canceled, Invalid(Str), ..e]),
			g.buffer! : g, { size : U64, usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]), owner : [Task, App, Surface(GpuDevice.Surface)] } => Try(GpuDevice.Buffer, [Canceled, Invalid(Str), ..e]),
			g.pipeline! : g, Kernels.Kernel => Try(Encoder.Pipeline, [Canceled, Invalid(Str), ..e]),
			g.submit! : g, Encoder => Try(Frame.Arrivals, [Canceled, Invalid(Str), ..e]),
			g.send! : g, Encoder, { ahead : U32 } => Try(Gpu.Sent, [Canceled, Invalid(Str), ..e]),
			g.wait! : g, Gpu.Sent => Try(Gpu.Done, [Canceled, Invalid(Str), ..e]),
			g.read! : g, GpuDevice.Buffer, U64, U64 => Try(List(U8), [Canceled, Invalid(Str), ..e]),
			g.frame! : g, GpuDevice.Surface => Try({}, [Canceled, Invalid(Str), ..e]),
		]

	## The dispatch of `pipeline` over the grid `n` with the handles `ids` in binding order, at
	## the end of `list`.
	dispatched : Encoder, Encoder.Pipeline, List(U64), { x : U32, y : U32, z : U32 } -> Encoder
	dispatched = |list, pipeline, ids, n| ids.fold(list.dispatch_grid(pipeline, n, ids.len().to_u32_wrap()), |e, id| e.bind(id))

	## `dispatched` in a list of its own, waited for.
	run! : g, Encoder.Pipeline, List(U64), { x : U32, y : U32, z : U32 } => Try({}, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	run! = |gpu, pipeline, ids, n| {
		_ = gpu.submit!(Render.dispatched(Encoder.new({}), pipeline, ids, n))?
		Ok({})
	}

	## The GPU time of a sent list in microseconds, for the size of the next work. A time from
	## GPU timestamps (`exact`) is taken as it is; one from the clock counts as 1 ms at least,
	## as a short list can seem to take almost no time when another is in flight.
	took_us : Gpu.Done -> U64
	took_us = |done| (if (done.exact) done.busy_ns else done.busy_ns.max(1_000_000)) // 1000

	## The time of a pass of `chunk` turns for the size of the next one, from its `took` and the
	## `before` of the pass before it. Times from the clock may split unevenly between two lists
	## in flight, so two passes of the same turns count together when that gives a longer time.
	sized : Bool, { chunk : U32, took : U64 }, U32, U64 -> U64
	sized = |exact, before, chunk, took|
		if (!exact and before.chunk == chunk) took.max((before.took + took) // 2) else took

	## Draw `view` into the target, with the orbit bytes of `Orbit.reference(view)` (empty
	## for `Direct`); presents after each pass. `passes`: the number of step dispatches;
	## `state`: the buffer of the final states (one, or none for an empty target; it may be
	## longer than the grid). Buffers belong to the calling task.
	render! : g, Render.Target(GpuDevice.Surface), Orbit.View, List(U8), Render.Options => Try({ passes : U64, state : List(GpuDevice.Buffer) }, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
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

	## Buffers for pictures of up to `pixels` pixels: 52 bytes a pixel.
	room! : g, [Task, App, Surface(GpuDevice.Surface)], U32 => Try(Render.Room(GpuDevice.Buffer), [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	room! = |gpu, owner, pixels| {
		capacity = rounded(pixels)
		usage = [Storage, CopySrc]
		states = capacity.to_u64() * 24
		words = capacity.to_u64() * 4
		now = gpu.buffer!({ size: states, usage, owner })?
		next = gpu.buffer!({ size: states, usage, owner })?
		below = gpu.buffer!({ size: words, usage, owner })?
		Ok({ capacity, next, now, under: below })
	}

	## Buffers for `count` layers of up to `pixels` pixels, a spare one and one for a tile: 4 bytes a pixel each.
	slots! : g, [Task, App, Surface(GpuDevice.Surface)], U32, U32 => Try(Render.Slots(GpuDevice.Buffer), [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	slots! = |gpu, owner, pixels, count| {
		capacity = rounded(pixels)
		words = { size: capacity.to_u64() * 4, usage: [Storage, CopySrc, CopyDst], owner }
		var $all = []
		for _ in 0.U32..<count {
			$all = $all.append(gpu.buffer!(words)?)
		}
		spare = gpu.buffer!(words)?
		tile = gpu.buffer!(words)?
		Ok({ all: $all, capacity, spare, tile })
	}

	## How many layers fit beside a picture of `pixels` pixels: what 80 MB hold and two more, from
	## 4 to 6.
	slot_count : U32 -> U32
	slot_count = |pixels| (2 + (80_000_000.U32).div_trunc_by(pixels.max(1).min(20_000_000) * 4)).max(4).min(6)

	## Slot `at` holds the layer that is in the spare buffer.
	swapped : Render.Slots(b), U32 -> Render.Slots(b)
	swapped = |slots, at|
		match slots.all.get(at.to_u64()) {
			Ok(old) => { ..slots, all: slots.all.set(at.to_u64(), slots.spare) ?? slots.all, spare: old }
			Err(_) => slots
		}

	## Buffers for tiles of up to `pixels` pixels: 48 bytes a pixel.
	tiles! : g, [Task, App, Surface(GpuDevice.Surface)], U32 => Try(Render.Tiles(GpuDevice.Buffer), [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	tiles! = |gpu, owner, pixels| {
		capacity = rounded(pixels)
		states = { size: capacity.to_u64() * 24, usage: [Storage, CopySrc], owner }
		now = gpu.buffer!(states)?
		next = gpu.buffer!(states)?
		Ok({ capacity, next, now })
	}

	## The time of a `refine!` so far, in ms: `step` (the iterations) and `count` (the count of
	## the unfinished pixels), each the GPU time from `wait!`, and `show` (colours and present).
	## `chunk`: the turns of the last pass. `left`: the unfinished pixels at the last count.
	Times : { chunk : U32, count : U64, left : U32, passes : U64, show : U64, step : U64 }

	no_times : Render.Times
	no_times = { chunk: 0, count: 0, left: 0, passes: 0, show: 0, step: 0 }

	## How `refine!` cuts the work into passes. `Fixed`: that many turns each, with a present after
	## each one. `Paced`: passes of about `ms` ms of GPU time, from a first one that a slow GPU ends in time,
	## with `now!` the clock in ms, and a present every `show` ms, then at the end. `turns`: about how
	## many turns in F32 this GPU does in `ms`, over all pixels, for the first pass (0: not known).
	## A cancel does not stop the lists that were sent, at most two, so two times `ms` is how long
	## a drag may stall.
	Pace : [Fixed(U32), Paced({ ms : U64, now! : () => U64, show : U64, turns : U32 })]

	## What the step kernel of a picture reads besides its states: the pipeline (`whole`: of the kernel that needs no states), the orbit and
	## its table in buffers of the task, `bla`, the entries of the table (`Math.PerturbParams`), and the series of the orbit.
	## Good for each picture of the same kind, orbit and table whose pixel is `2^-60` or more
	## (`deep` is `False`), or of any size when `deep` is `True`.
	Sources(b, p) : { bla : U32, deep : Bool, orbit : [None, Shallow(b), Deep({ orbit : b, plain : b, table : b })], series : List(U8), step : p, whole : p }

	## The bytes of a reference orbit (`Orbit.bytes`, `Orbit.plain`), its series (`Series.bytes`) and its table; empty for `Direct`.
	Bytes : { orbit : List(U8), plain : List(U8), series : List(U8), table : List(U8) }

	sources! : g, Render.Picture(GpuDevice.Buffer), Render.Bytes => Try(Render.Sources(GpuDevice.Buffer, Encoder.Pipeline), [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	sources! = |gpu, picture, { orbit, plain, series, table }| {
		perturb = picture.kind == Perturb
		# In F32 alone where no value leaves its range.
		deep = perturb and !(table.is_empty() and picture.view.scale.e >= -60)
		step = gpu.pipeline!(if (deep) Kernels.perturb else if (perturb) Kernels.shallow else Kernels.direct)?
		whole_step = gpu.pipeline!(if (deep) Kernels.whole_perturb else if (perturb) Kernels.whole_shallow else Kernels.whole_direct)?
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
		Ok({ bla, deep, orbit: buffers, series: if (perturb and !deep) series else [], step, whole: whole_step })
	}

	step_binds : Render.Sources(GpuDevice.Buffer, Encoder.Pipeline), GpuDevice.Buffer, GpuDevice.Buffer, GpuDevice.Buffer -> List(U64)
	step_binds = |sources, params, from, to|
		match sources.orbit {
			Deep(d) => [d.orbit.id, params.id, d.plain.id, from.id, d.table.id, to.id]
			Shallow(plain) => [params.id, plain.id, from.id, to.id]
			None => [params.id, from.id, to.id]
		}

	## The parameters of the step kernel for `chunk` turns of `picture`: from nothing (`First`),
	## or on from its states (`Next`).
	step_bytes : Render.Picture(b), Render.Sources(b, p), U32, [First, Next] -> List(U8)
	step_bytes = |picture, sources, chunk, part| {
		started_bytes(picture, sources, chunk, if (part == First) 1 else 0)
	}

	## The size of a buffer for `step_bytes`: whole numbers of the parameters of each step
	## kernel (44 and 80 bytes), as a binding must be.
	step_params : U64
	step_params = 880

	## The view of the part `rect` of a grid of `size` pixels whose view is `outer`,
	## as a grid of its own on the same points.
	part_view : Orbit.View, { height : U32, width : U32 }, { height : U32, width : U32, x : U32, y : U32 } -> Orbit.View
	part_view = |outer, size, rect| {
		by = |n, center| center.plus(Camera.number(n.to_f64() * outer.scale.m.to_f64(), center.precision()).times_pow2(outer.scale.e.to_i64()))
		half = |n| n.div_trunc_by(2).to_i64()
		right = rect.x.to_i64() + half(rect.width) - half(size.width)
		down = rect.y.to_i64() + half(rect.height) - half(size.height)
		{ ..outer, center_im: by(0 - down, outer.center_im), center_re: by(right, outer.center_re) }
	}

	## Some turns of `picture` in one dispatch at the end of `list`, with no count and no present.
	## It is done after `limit` turns in all. `params`: a buffer with `step_bytes`. The caller sends
	## the list and sees to it that the work is short.
	piece_list : Encoder, Render.Picture(GpuDevice.Buffer), Render.Sources(GpuDevice.Buffer, Encoder.Pipeline), GpuDevice.Buffer -> { list : Encoder, picture : Render.Picture(GpuDevice.Buffer) }
	piece_list = |list, picture, sources, params| {
		room = picture.room
		{
			list: Render.dispatched(list, sources.step, Render.step_binds(sources, params, room.now, room.next), Render.grid(picture.width * picture.height)),
			picture: { ..picture, room: { ..room, next: room.now, now: room.next } },
		}
	}

	## The rows that a band of a grid `width` pixels wide is a whole number of: its words are a window of the
	## buffer, which starts at a multiple of 256 bytes.
	band_rows : U32 -> U32
	band_rows = |width| {
		var $rows = 64.U32
		var $width = width.max(1)
		while $rows > 1 and $width.bitwise_and(1) == 0 {
			$rows = $rows // 2
			$width = $width // 2
		}
		$rows
	}

	## `rows` rows of `picture` from row `from` on (a multiple of `band_rows`), each pixel from its first
	## iteration to its last, at the end of `list`: the field words go to their places in `to.words`. There are no states to read and to
	## write, which take longer than the iterations do in most views, so work that must be short is cut in bands and not in
	## turns. `to.params`: a buffer of `step_params` bytes that is free when the list runs.
	band_list : Encoder, Render.Picture(GpuDevice.Buffer), Render.Sources(GpuDevice.Buffer, Encoder.Pipeline), { params : GpuDevice.Buffer, words : GpuDevice.Buffer }, { from : U32, rows : U32 } -> Encoder
	band_list = |list, picture, sources, to, { from, rows }| {
		params = started_bytes({ ..picture, block: 1 }, sources, picture.view.limit + 1, picture.width * from)
		reads = match sources.orbit {
			Deep(d) => [d.orbit.id, to.params.id, d.plain.id, d.table.id]
			Shallow(plain) => [to.params.id, plain.id]
			None => [to.params.id]
		}
		n = Render.grid(picture.width * rows)
		row = picture.width.to_u64() * 4
		reads
			.fold(
				list.write_buffer(to.params, 0, params).dispatch_groups(sources.whole, { ..n, x: (n.x + 63).div_trunc_by(64) }, reads.len().to_u32_wrap() + 1),
				|e, id| e.bind_at(id, 0, 0),
			)
			.bind_at(to.words.id, from.to_u64() * row, rows.to_u64() * row)
	}

	## `piece_list` in a list of its own, waited for.
	piece! : g, Render.Picture(GpuDevice.Buffer), Render.Sources(GpuDevice.Buffer, Encoder.Pipeline), GpuDevice.Buffer => Try(Render.Picture(GpuDevice.Buffer), [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	piece! = |gpu, picture, sources, params| {
		made = Render.piece_list(Encoder.new({}), picture, sources, params)
		_ = gpu.submit!(made.list)?
		Ok(made.picture)
	}

	## Go on with `picture` until every pixel is done: `block` pixels first, then all of them.
	## After each pass is sent, and its count is there when it has one, `keep!` gets the picture
	## as it is now: keep that one to go on from it when the task is canceled. `orbit`, `plain`, `series`
	## and `table` are those of the anchor (empty for `Direct`). It returns when the GPU has ended
	## every list.
	refine! : g, Render.Target(GpuDevice.Surface), Render.Picture(GpuDevice.Buffer), { look : Render.Look, orbit : List(U8), pace : Render.Pace, plain : List(U8), series : List(U8), table : List(U8) }, (Render.Picture(GpuDevice.Buffer), Render.Times => {}) => Try({ picture : Render.Picture(GpuDevice.Buffer), times : Render.Times }, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	refine! = |gpu, target, picture, opts, keep!| {
		view = picture.view
		# The turns after which every pixel is done. A pass may take them all: then nothing is left to count.
		all = view.limit + 1
		perturb = picture.kind == Perturb
		sources = Render.sources!(gpu, picture, { orbit: opts.orbit, plain: opts.plain, series: opts.series, table: opts.table })?
		reduce = gpu.pipeline!(Kernels.reduce)?
		colour = gpu.pipeline!(Kernels.colour)?
		count = picture.width * picture.height
		show_params = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(Render.alone(picture), view, target.width, target.height, opts.look))?
		now! = || match opts.pace {
			Fixed(_) => 0
			Paced(p) => (p.now!)()
		}
		var $times = Render.no_times
		var $step_us = 0
		var $count_us = 0
		var $picture = picture
		var $shown = now!()
		for block in if (picture.block > 1) [picture.block, 1] else [1] {
			params_of! = |chunk| gpu.upload!({ usage: [Storage], owner: Task }, Render.step_bytes({ ..picture, block }, sources, chunk, Next))
			least = match opts.pace {
				Fixed(n) => n
				# The last pass of the blocks knows how fast this GPU is.
				Paced(_) => Render.first_chunk(count // (block * block), sources.deep).max($times.chunk // (picture.block * picture.block)).min(all)
			}
			first = match opts.pace {
				Fixed(n) => n
				Paced(p) => least.max(p.turns // (count // (block * block)).max(1) // (if (sources.deep) 3 else 1)).min(all)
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
			# The lists that were sent and not waited for, the oldest first.
			var $sent = []
			# Every pass does one iteration of each pixel at least, so the passes are bounded.
			var $left = all
			while $left > 0 {
				room = $picture.room
				start = now!()
				$picture = { ..$picture, room: { ..room, next: room.now, now: room.next } }
				$times = { ..$times, chunk: $chunk, passes: $times.passes + 1 }
				ran = $left.minus_wrap($chunk.min($left))
				# The iterations in a list of their own, so that its time sizes the next pass; the
				# count and the colours behind it, with no wait in between. Only the first pass is waited
				# for first when no count is sure to follow: nothing says how long it takes.
				stepping = gpu.send!(Render.dispatched(Encoder.new({}), sources.step, Render.step_binds(sources, $params, room.now, room.next), Render.grid(count)), { ahead: 2 })?
				first_alone = match opts.pace {
					Fixed(_) => Bool.False
					Paced(_) => $before.chunk == 0 and ran > 0 and sources.bla == 0
				}
				$sent = $sent.append({ chunk: $chunk, list: if (first_alone) Ended(gpu.wait!(stepping)?) else Going(stepping) })
				# A count costs about as much as a short pass, so `Paced` counts when it presents, and with a
				# table after the first pass, which is often the last. After `all` turns every
				# pixel is done. The picture is late when the pass ends too late for it, and a pass is
				# expected to take as long as the one before it.
				(due, paint) = match opts.pace {
					Fixed(_) => (Bool.True, Bool.True)
					Paced(p) => {
						ends = if (first_alone) now!() else start + $before.took // 1000
						late = ends - $shown >= p.show
						(ran == 0 or (sources.bla > 0 and $times.passes == 1) or late, late or (ran == 0 and block == 1))
					}
				}
				counting = due and ran > 0
				$left = ran
				if due and ran == 0 {
					$times = { ..$times, left: 0 }
				}
				var $seen = []
				if counting or paint {
					var $list = Encoder.new({})
					if counting {
						var $words = $picture.room.now
						for level in $levels {
							$list = Render.dispatched($list, reduce, [level.params.id, $words.id, level.out.id], Render.grid(level.sums))
							$words = level.out
						}
						$list = $list.read_buffer($words, 0, $len * 4, { tag: 1, stamp: 0 })
					}
					if paint {
						$list = Render.dispatched($list, colour, Render.scene_binds(Render.alone($picture), show_params, show_params).append(target.surface.id), Render.grid(target.width * target.height))
					}
					$seen = [gpu.send!($list, { ahead: 2 })?]
				}
				# Wait for all of them when the count is needed or no pass comes, and for the first
				# pass: with no time yet, the next one would be as short as it. Else the newest pass
				# stays on its way.
				waited = if (counting or ran == 0 or $before.chunk == 0) $sent.len() else $sent.len() - 1
				for one in $sent.take_first(waited) {
					done = match one.list {
						Ended(ended) => ended
						Going(list) => gpu.wait!(list)?
					}
					took = Render.took_us(done)
					$step_us = $step_us + done.busy_ns // 1000
					match opts.pace {
						Fixed(_) => {}
						Paced(p) => {
							last_pass = { chunk: one.chunk, took: Render.sized(done.exact, $before, one.chunk, took) }
							next = Render.next_chunk($before, last_pass, p.ms * 1000, least).min(all)
							$before = { chunk: one.chunk, took }
							if next != $chunk and $left > 0 {
								$chunk = next
								$params = params_of!(next)?
							}
						}
					}
				}
				for list in $seen {
					done = gpu.wait!(list)?
					if counting {
						$count_us = $count_us + done.busy_ns // 1000
						unfinished = Cpu.words_of(Render.read_bytes(done.arrivals)).fold(0.U32, |n, w| n.plus_wrap(w))
						$times = { ..$times, left: unfinished }
						$left = if (unfinished == 0) 0 else ran
					} else {
						$times = { ..$times, show: $times.show + done.busy_ns // 1_000_000 }
					}
				}
				$times = { ..$times, count: $count_us // 1000, step: $step_us // 1000 }
				$sent = $sent.drop_first(waited)
				keep!($picture, $times)
				if paint {
					before_present = now!()
					gpu.frame!(target.surface)?
					$shown = now!()
					$times = { ..$times, show: $times.show + ($shown - before_present) }
				}
				last = $left == 0 and block == 1
				if last and !paint {
					before_present = now!()
					Render.show!(gpu, target, Render.alone($picture), show_params)?
					$shown = now!()
					$times = { ..$times, show: $times.show + ($shown - before_present) }
				}
			}
		}
		Ok({ picture: $picture, times: $times })
	}

	## The bytes of the reads of a list, in order.
	read_bytes : Frame.Arrivals -> List(U8)
	read_bytes = |all| all.fold([], |acc, a| acc.concat(all.copy_into(a.at, a.len, List.repeat(0, a.len.to_u64()), 0)))

	## How many pixels of `picture` have left the disk (`done` 1). The last level of the count is a
	## sum that the CPU can take, as in `refine!`. One list, waited for.
	escaped! : g, Render.Picture(GpuDevice.Buffer) => Try(U32, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	escaped! = |gpu, picture| {
		reduce = gpu.pipeline!(Kernels.reduce)?
		var $list = Encoder.new({})
		var $words = picture.room.now
		var $len = picture.width * picture.height
		var $stride = if (picture.kind == Perturb) 6 else 4
		var $mode = 2
		while $mode == 2 or $len > 4096 {
			sums = ($len + 15).div_trunc_by(16)
			params = gpu.upload!({ usage: [Storage], owner: Task }, Cpu.reduce_params_bytes({ block: 1, len: $len, mode: $mode, stride: $stride, width: picture.width }))?
			out = gpu.buffer!({ size: sums.to_u64() * 4, usage: [Storage, CopySrc], owner: Task })?
			$list = Render.dispatched($list, reduce, [params.id, $words.id, out.id], Render.grid(sums))
			$words = out
			$len = sums
			$stride = 1
			$mode = 1
		}
		arrivals = gpu.submit!($list.read_buffer($words, 0, $len * 4, { tag: 1, stamp: 0 }))?
		Ok(Cpu.words_of(Render.read_bytes(arrivals)).fold(0.U32, |a, n| a.plus_wrap(n)))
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

	## The scene of a picture: its states, and the layer under them.
	alone : Render.Picture(b) -> Render.Scene(b)
	alone = |picture| { layers: [Render.beneath(picture)], main: Some(picture) }

	## The layer under a picture.
	beneath : Render.Picture(b) -> Render.Layer(b)
	beneath = |p| { height: p.height, view: p.view, width: p.width, words: p.room.under }

	## The size of a pixel of the picture at `place`, in pixels of the view; at least 1.
	grain : Render.Place -> F64
	grain = |place| if (place.ratio <= 0) 1.0e9 else (1 / place.ratio).max(1)

	## Colour the surface with a scene and present it: no iteration runs, and nothing waits for the GPU. `params`: a buffer
	## with `scene_bytes`, which says as what view. The scene has a picture or a layer.
	show! : g, Render.Target(GpuDevice.Surface), Render.Scene(GpuDevice.Buffer), GpuDevice.Buffer => Try({}, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	show! = |gpu, target, scene, params| {
		list = Render.paint_list!(gpu, Encoder.new({}), target, scene, params)?
		_ = gpu.send!(list, { ahead: 2 })?
		gpu.frame!(target.surface)
	}

	## The pipelines that a view may need, so that no picture waits for a compiler.
	warm! : g => Try({}, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	warm! = |gpu| {
		# (One by one: a list would hold a second copy of each source.)
		_ = gpu.pipeline!(Kernels.colour)?
		_ = gpu.pipeline!(Kernels.lay)?
		_ = gpu.pipeline!(Kernels.shallow)?
		_ = gpu.pipeline!(Kernels.perturb)?
		_ = gpu.pipeline!(Kernels.direct)?
		_ = gpu.pipeline!(Kernels.carry_perturb)?
		_ = gpu.pipeline!(Kernels.carry_direct)?
		_ = gpu.pipeline!(Kernels.reduce)?
		_ = gpu.pipeline!(Kernels.whole_shallow)?
		_ = gpu.pipeline!(Kernels.whole_perturb)?
		_ = gpu.pipeline!(Kernels.whole_direct)?
		Ok({})
	}

	## The dispatch that colours the surface with a scene, at the end of `list`.
	paint_list! : g, Encoder, Render.Target(GpuDevice.Surface), Render.Scene(GpuDevice.Buffer), GpuDevice.Buffer => Try(Encoder, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	paint_list! = |gpu, list, target, scene, params| {
		colour = gpu.pipeline!(Kernels.colour)?
		Ok(Render.dispatched(list, colour, Render.scene_binds(scene, params, params).append(target.surface.id), Render.grid(target.width * target.height)))
	}

	## `show!` without the present, waited for.
	paint! : g, Render.Target(GpuDevice.Surface), Render.Scene(GpuDevice.Buffer), GpuDevice.Buffer => Try({}, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	paint! = |gpu, target, scene, params| {
		list = Render.paint_list!(gpu, Encoder.new({}), target, scene, params)?
		_ = gpu.submit!(list)?
		Ok({})
	}

	## Put what a scene shows of `view`, drawn `width` by `height` pixels, into the buffer `out`, at
	## the end of `list`: the layer that it is then. The words are those of the nearest pixels. `out` is in no layer of the scene.
	lay_list! : g, Encoder, Render.Scene(GpuDevice.Buffer), Orbit.View, { height : U32, width : U32 }, GpuDevice.Buffer => Try({ layer : Render.Layer(GpuDevice.Buffer), list : Encoder }, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	lay_list! = |gpu, list, scene, view, { height, width }, out| {
		lay = gpu.pipeline!(Kernels.lay)?
		params = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(scene, view, width, height, Plain))?
		Ok({
			layer: { height, view, width, words: out },
			list: Render.dispatched(list, lay, Render.scene_binds(scene, params, params).append(out.id), Render.grid(width * height)),
		})
	}

	## `lay_list!` in a list of its own. It does not wait: a list that is sent later sees the layer.
	lay! : g, Render.Scene(GpuDevice.Buffer), Orbit.View, { height : U32, width : U32 }, GpuDevice.Buffer => Try(Render.Layer(GpuDevice.Buffer), [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	lay! = |gpu, scene, view, size, out| {
		made = Render.lay_list!(gpu, Encoder.new({}), scene, view, size, out)?
		_ = gpu.send!(made.list, { ahead: 2 })?
		Ok(made.layer)
	}

	## `lay!` for the rows `from` to before `from + rows` of the layer in `into` alone, which stays there: its other rows have
	## what `scene` shows of them already. They go through `out`, the spare buffer, as a buffer that is read is not written.
	lay_rows! : g, Render.Scene(GpuDevice.Buffer), Orbit.View, { height : U32, width : U32 }, { from : U32, rows : U32 }, { into : GpuDevice.Buffer, out : GpuDevice.Buffer } => Try({}, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	lay_rows! = |gpu, scene, view, size, { from, rows }, { into, out }| {
		part = Render.part_view(view, size, { height: rows, width: size.width, x: 0, y: from })
		made = Render.lay_list!(gpu, Encoder.new({}), scene, part, { height: rows, width: size.width }, out)?
		row = size.width.to_u64() * 4
		_ = gpu.send!(made.list.copy_buffer(out, 0, into, from.to_u64() * row, rows.to_u64() * row), { ahead: 2 })?
		Ok({})
	}

	# What `colour` and `lay` read. A grid that is not there has another one's buffer, or `filler`:
	# no pixel reads it.
	scene_binds : Render.Scene(GpuDevice.Buffer), GpuDevice.Buffer, GpuDevice.Buffer -> List(U64)
	scene_binds = |scene, params, filler| {
		any = match scene.layers.first() {
			Ok(l) => l.words
			Err(_) => filler
		}
		layer = |i| (scene.layers.get(i).map_ok(|l| l.words) ?? any).id
		words = match scene.main {
			Some(p) => p.room.now
			None => any
		}
		[layer(0), layer(1), layer(2), layer(3), layer(4), params.id, words.id]
	}

	## The picture `next` (its `room` new or that of `old`) with what is known of it, and the buffer
	## that is spare then. Each pixel of `next` on a point of `old` takes its state (`reuse`), and with
	## no finished one the outcome of the layer `level` on the same point; every pixel gets
	## under it what `seen` shows there. `old` stays whole until the caller lets go of it. One list, waited for.
	move! : g, Render.Picture(GpuDevice.Buffer), Render.Scene(GpuDevice.Buffer), [None, Some(Render.Layer(GpuDevice.Buffer))], Render.Picture(GpuDevice.Buffer), GpuDevice.Buffer => Try({ picture : Render.Picture(GpuDevice.Buffer), spare : GpuDevice.Buffer }, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	move! = |gpu, old, seen, level, next, spare| {
		carry = gpu.pipeline!(if (next.kind == Perturb) Kernels.carry_perturb else Kernels.carry_direct)?
		below = Render.lay_list!(gpu, Encoder.new({}), seen, next.view, { height: next.height, width: next.width }, spare)?
		place = |g| Render.locate(g, next.view, next.width, next.height)
		states = { ..Render.grid_params(old, place(old), next.width), limit: next.view.limit, reuse: Render.reuse(old, next) }
		(layer, words) =
			match level {
				Some(l) if place(l).aligned => ({ ..Render.layer_params(l, place(l), next.width), reuse: if (l.view.limit >= next.view.limit) 1 else 0 }, l.words)
				_ => (Cpu.no_grid(next.width), old.room.under)
			}
		params = gpu.upload!({ usage: [Storage], owner: Task }, Cpu.grid_params_bytes(states).concat(Cpu.grid_params_bytes(layer)))?
		_ = gpu.submit!(Render.dispatched(below.list, carry, [params.id, old.room.now.id, words.id, next.room.next.id], Render.grid(next.width * next.height)))?
		Ok({ picture: { ..next, room: { ..next.room, next: next.room.now, now: next.room.next, under: below.layer.words } }, spare: next.room.under })
	}

	## `picture` with all that it shows in the layer under it, and the buffer that is spare then.
	flat! : g, Render.Picture(GpuDevice.Buffer), GpuDevice.Buffer => Try({ picture : Render.Picture(GpuDevice.Buffer), spare : GpuDevice.Buffer }, [Canceled, Invalid(Str), ..e])
		where [g.Compute(e)]
	flat! = |gpu, picture, spare| {
		below = Render.lay!(gpu, Render.alone(picture), picture.view, { height: picture.height, width: picture.width }, spare)?
		Ok({ picture: { ..picture, room: { ..picture.room, under: below.words } }, spare: picture.room.under })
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

	## The place of `view`, drawn `width` by `height` pixels, in `picture` (or a layer). A view with nothing
	## in common, or of another scale by `2^20` and more, is `nowhere`.
	locate : { height : U32, view : Orbit.View, width : U32, .. }, Orbit.View, U32, U32 -> Render.Place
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
	covered : { height : U32, width : U32, .. }, Render.Place, U32, U32 -> F64
	covered = |picture, place, width, height|
		if (place.ratio < 0.0625 or place.ratio > 16) 0 else Render.overlap(picture, place, width, height)

	## `covered` at any scale.
	overlap : { height : U32, width : U32, .. }, Render.Place, U32, U32 -> F64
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

	## The bytes of the `params` of `show!` and `lay!`: a scene as `view` on a surface sees it, in the
	## colours of the limit of `view`.
	scene_bytes : Render.Scene(b), Orbit.View, U32, U32, Render.Look -> List(U8)
	scene_bytes = |scene, view, width, height, look| {
		as_view = |p| Cpu.grid_params_bytes({ ..p, limit: view.limit, look: if (look == Full) 1 else 0 })
		none = as_view(Cpu.no_grid(width))
		main = match scene.main {
			Some(p) => as_view(Render.grid_params(p, Render.locate(p, view, width, height), width))
			None => none
		}
		[0.U64, 1, 2, 3, 4].fold(
			main,
			|bytes, i| bytes.concat(
				match scene.layers.get(i) {
					Ok(l) => as_view(Render.layer_params(l, Render.locate(l, view, width, height), width))
					Err(_) => none
				},
			),
		)
	}

	## The size of a buffer for `scene_bytes`.
	scene_params : U64
	scene_params = 288

	layer_params : Render.Layer(b), Render.Place, U32 -> Math.GridParams
	layer_params = |layer, place, width| {
		block: 1,
		grid_height: layer.height,
		grid_width: layer.width,
		limit: layer.view.limit,
		look: 0,
		n_word: 0,
		ratio: place.ratio.to_f32_wrap(),
		reuse: 0,
		shift_x: place.shift_x.to_f32_wrap(),
		shift_y: place.shift_y.to_f32_wrap(),
		stride: 1,
		width,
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

# A whole number of states of both kernels.
rounded : U32 -> U32
rounded = |pixels| (pixels + 63).div_trunc_by(64) * 64

whole : F64 -> Bool
whole = |x| match x.floor_to_i64_try() {
	Ok(n) => n.to_f64() == x
	Err(_) => Bool.False
}

max_u64 : U64
max_u64 = Render.max_pixels.to_u64()

# The layers beside a picture: 6 at 1080p, fewer on a large surface.
expect [1920 * 1080, 3728 * 1512, 3840 * 2160, 7680 * 4320, 1].map(Render.slot_count) == [6, 5, 4, 4, 6]

# The layer in the spare buffer takes a slot, and the buffer of the old one is spare.
expect {
	slots = { all: ["a", "b", "c"], capacity: 64, spare: "d", tile: "e" }
	Render.swapped(slots, 1) == { ..slots, all: ["a", "d", "c"], spare: "b" } and Render.swapped(slots, 3) == slots
}

# `Render.step_bytes` with `fresh` as it is.
started_bytes : Render.Picture(b), Render.Sources(b, p), U32, U32 -> List(U8)
started_bytes = |picture, sources, chunk, fresh| {
	view = picture.view
	if picture.kind == Perturb {
		first = Series.start(sources.series, { limit: view.limit, reach: Camera.reach(view.scale, picture.width, picture.height, picture.offset), step: view.scale })
		Cpu.perturb_params_bytes({
			bla: sources.bla,
			block: picture.block,
			chunk,
			fresh,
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
			fresh,
			height: picture.height,
			limit: view.limit,
			off_x: picture.offset.x,
			off_y: picture.offset.y,
			step: view.scale.to_f64().to_f32_wrap(),
			width: picture.width,
		})
	}
}

# A window of a band starts at a multiple of 256 bytes.
expect [1864, 3728, 1920, 64, 3841, 1].map(Render.band_rows) == [8, 4, 1, 1, 64, 64] and [1864.U32, 3728, 3841].all(|w| (Render.band_rows(w) * w * 4).rem_by(256) == 0)

# A time from the clock counts as 1 ms at least; one from timestamps is as it is.
expect {
	arrivals = Frame.Arrivals.empty({})
	Render.took_us({ arrivals, busy_ns: 200, exact: Bool.False }) == 1000 and Render.took_us({ arrivals, busy_ns: 7_000_000, exact: Bool.False }) == 7000 and Render.took_us({ arrivals, busy_ns: 2000, exact: Bool.True }) == 2
}

# Two passes of the same turns count together when the second seems short.
expect Render.sized(Bool.False, { chunk: 5, took: 30 }, 5, 10) == 20 and Render.sized(Bool.False, { chunk: 5, took: 10 }, 5, 30) == 30 and Render.sized(Bool.False, { chunk: 4, took: 30 }, 5, 10) == 10 and Render.sized(Bool.True, { chunk: 5, took: 30 }, 5, 10) == 10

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
	room: { capacity: 1200, next: {}, now: {}, under: {} },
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

# The parts of a grid are grids on its points: pixel (0, 0) of the part is the pixel (x, y) of the
# grid, for even and odd sizes.
expect {
	grid = test_view(test_camera)
	at = |size, rect| {
		part = { height: rect.height, view: Render.part_view(grid, size, rect), width: rect.width }
		# The grid as the part sees it.
		Render.locate(part, grid, size.width, size.height) == { aligned: Bool.True, ratio: 1, shift_x: 0 - rect.x.to_f64(), shift_y: 0 - rect.y.to_f64() }
	}
	at({ height: 30, width: 40 }, { height: 30, width: 40, x: 0, y: 0 })
		and at({ height: 30, width: 40 }, { height: 7, width: 11, x: 29, y: 23 })
		and at({ height: 31, width: 41 }, { height: 8, width: 41, x: 0, y: 5 })
}

# A scene of nothing is 6 places that show nothing, in the look and the limit of the view.
expect {
	empty : Render.Scene({})
	empty = { layers: [], main: None }
	bytes = Render.scene_bytes(empty, test_view(test_camera), 40, 30, Full)
	head = Cpu.grid_params(bytes.take_first(48))
	bytes.len() == Render.scene_params and head.grid_width == 0 and head.look == 1 and head.limit == 100 and head.width == 40
}
