import core.Codec
import core.Ctx
import core.Gpu
import core.GpuDevice
import core.Io
import core.Worker
import bigfloat.BigFloat
import floatexp.FloatExp
import mandelbrot.Bla
import mandelbrot.Camera
import mandelbrot.Levels
import mandelbrot.Lines
import mandelbrot.Orbit
import mandelbrot.Render
import mandelbrot.Rest
import mandelbrot.Sampler
import mandelbrot.Samples

## The model and the tasks of the explorer. Only `core` and `mandelbrot`: the web app and the
## Blitz app use it with the same page.
##
## While the view moves, `live!` draws every frame from what there is: the octave levels
## (`Levels`), grids of finished pixels at steps a power of 2 apart, and the kept picture. Beside it
## `fill!` draws the levels ahead of the motion, tile by tile in short pieces, in the time that the
## frames leave, so no frame waits for one and a new part may be coarse or empty for some frames. A
## level that is drawn stays while there is a slot for it, so the way back shows it again; only the
## levels past those are drawn then. A wheel
## turn is a glide: the view goes there over some frames, and ends on the pixels of a level where
## one has its step. A drag that is let go while it moves goes on for a while (inertia); a new
## input stops both. When the view rests, `render!` goes on from the kept picture and the level
## there: the pixels on the same points keep what is known of them, and the reference orbit stays
## while it serves the view. Its passes are short, as a new gesture waits for the one that runs.
## Then it goes on past the limit of the depth while that frees pixels (`Rest`), and draws the next
## level out, so that a zoom out starts with one. Last, `rest!` smooths the picture at the limit
## that it reached: more samples of each pixel that is not flat (`Sampler`), in pieces too.
Explorer :: [].{

	## What the last render did, for the status lines.
	Frame : {
		## The center of the reference orbit (or the point that the F32 kernel counts from).
		anchor : Str,

		## How much of the picture came from the one before.
		kept : Str,
		limit : U32,
		method : Str,
		ms : U64,
		orbit : Str,

		## The wait for the orbit job (0 for none), in ms.
		orbit_ms : U64,

		## The passes, and the ms that they took by kind.
		passes : Render.Times,

		## The samples of a pixel in the picture on the surface, and how many there will be: 1 of 1 is
		## the picture alone.
		samples : Sampler.Progress,

		## The surface, the pixel step, the view center and the limit of the picture.
		shot : Str,
	}

	Room : Render.Room(GpuDevice.Buffer)

	## The buffers of the levels, and of a tile of one.
	Slots : Render.Slots(GpuDevice.Buffer)

	## The prototype of `Lines`: the grid of now (None: the kept picture is where it starts), in one of two buffers of
	## `loom_room` pixels; `spare` is the other one. `cycle`: the ms from one grid to the next.
	Loom : { cycle : F64, grid : [None, Some(Lines.Grid(GpuDevice.Buffer))], other : GpuDevice.Buffer, spare : GpuDevice.Buffer }

	Tiles : Render.Tiles(GpuDevice.Buffer)

	## The buffers of the samples at rest.
	Sums : Sampler.Sums(GpuDevice.Buffer)

	## The lattice of the levels, and the `span` of a view with the step of its level 0.
	Lattice : { lattice : Levels.Lattice, span : FloatExp }

	## The picture that is drawn, with its GPU buffers: every pass puts its result here.
	Picture : Render.Picture(GpuDevice.Buffer)

	## The size of the surface in device pixels.
	Size : { height : U32, width : U32 }

	Model : {
		## The last pointer position, in heights right of and above the middle of the canvas.
		cursor : { x : F64, y : F64 },
		drag : [Idle, At(F64, F64)],

		## `moves` when the last render started: another count means that the view moved since.
		drawn : U64,

		## A frame has read which layers there are, and is not on its way to the GPU yet.
		drawing : Bool,

		## The layers that `fill!` has finished so far.
		filled : U64,

		## The layer under `picture` has all that the picture shows, so a frame needs no states.
		flat : Bool,

		## The inertia of the last drag.
		fling : Camera.Fling,
		frame : Explorer.Frame,

		## The glide that is left: the zoom to go, in powers of 2 (above 0 is out).
		glide : F64,

		lattice : [None, Some(Explorer.Lattice)],

		## The levels that are drawn, in the buffers of `slots`.
		levels : List(Levels.Level),

		## Rows and columns are used again (`Lines`) in place of the levels, while the view moves.
		lined : Bool,
		loom : [None, Some(Explorer.Loom)],
		message : Str,

		## The changes of the view so far.
		moves : U64,

		## Not in a browser: the words for a GPU that is missing say so.
		native : Bool,

		## The GPU ms that the levels of one octave take, as the last tiles tell.
		octave_ms : F64,

		## The reference orbits so far.
		orbits : U64,

		## The work of the first piece of a tile, in turns of a pixel in F32 (a turn of
		## `Math.perturb` counts as 3): about `share` ms on this GPU.
		piece : U32,

		## The picture without the light, glow and damping of the full look (`Render.Look`).
		plain : Bool,

		## `moves` when `fill!` had no more to draw.
		planned : U64,
		picture : [None, Some(Explorer.Picture)],
		reference : [None, Some(Camera.Reference)],

		## The newest buffers, big enough for the surface.
		room : [None, Some(Explorer.Room)],
		size : Explorer.Size,

		## The ms that a tile may take in a frame, with its wait for the GPU: half of the frame,
		## or less when other programs keep the GPU busy.
		share : U64,
		slots : [None, Some(Explorer.Slots)],
		sums : [None, Some(Explorer.Sums)],

		## The frames so far that had time for a tile.
		ticket : U64,
		tiles : [None, Some(Explorer.Tiles)],

		## The last samples of the drag, for its inertia (`Camera.released`).
		trail : List(Camera.Sample),

		## Handles that no picture uses any more: the next render frees them.
		trash : List(U64),

		view : Camera.View,
	}

	start : Explorer.Model
	start = {
		cursor: { x: 0, y: 0 },
		drag: Idle,
		drawn: 0,
		drawing: Bool.False,
		filled: 0,
		flat: Bool.False,
		fling: Camera.still,
		frame: { anchor: "", kept: "", limit: 0, method: "", ms: 0, orbit: "", orbit_ms: 0, passes: Render.no_times, samples: { shown: 1, wanted: 1 }, shot: "" },
		glide: 0,
		lattice: None,
		levels: [],
		lined: Bool.False,
		loom: None,
		message: "starting",
		moves: 0,
		native: Bool.False,
		octave_ms: 100,
		orbits: 0,
		piece: 20_000_000,
		plain: Bool.False,
		planned: 0,
		picture: None,
		reference: None,
		room: None,
		size: { height: 1, width: 1 },
		share: 3,
		slots: None,
		sums: None,
		ticket: 0,
		tiles: None,
		trail: [],
		trash: [],
		view: Camera.home,
	}

	## For `boink dev`: a new build starts at the same view. The rest of the model stays behind:
	## the picture and the reference orbit belong to the GPU device and the jobs of the old build.
	keep : Ctx.Keep(Explorer.Model)
	keep = {
		save: |m| Json.to_str_try(m.view).map_err(Str.inspect),
		load: |text, fresh| {
			view : Try(Camera.View, _)
			view = Json.parse(text)
			view.map_ok(|v| { ..fresh, view: v }).map_err(Str.inspect)
		},
	}

	## Where the time of the picture went, for the status lines: the orbit job, then the passes by
	## kind of work, each with its wait for the GPU, and the rest.
	timing : Explorer.Frame -> Str
	timing = |frame| {
		p = frame.passes
		known = frame.orbit_ms + p.step + p.count + p.show
		rest = if (frame.ms > known) frame.ms - known else 0
		"orbit ${frame.orbit_ms.to_str()} ms, iterate ${p.step.to_str()} ms (the last pass: ${p.chunk.to_str()} turns, ${p.left.to_str()} pixels left), count ${p.count.to_str()} ms, show ${p.show.to_str()} ms, other ${rest.to_str()} ms"
	}

	## What the surface shows, for a check of its pixels: the picture (`Frame.shot`), the center of its reference
	## orbit, and the samples when it has more than one.
	drawn : Explorer.Frame -> Str
	drawn = |frame| "${frame.shot} ${frame.anchor}${if (frame.samples.shown > 1) " x${frame.samples.shown.to_str()}" else ""}"

	## Whether the picture has all of its samples, in a word.
	resting : Explorer.Frame -> Str
	resting = |frame| if (frame.samples.shown == frame.samples.wanted) "still" else "smoothing"

	## A preset: a valley of the sea horses, where F32 is not enough.
	seahorse : Camera.View
	seahorse = { im: Camera.number(0.13182590420533, 3), re: Camera.number(-0.743643887037151, 3), span: FloatExp.from_f64(1.0e-6) }

	## A preset far below the range of F32: a branch tip at `i`, with the approximation table.
	deep : Camera.View
	deep = { im: Camera.number(1.0, 4), re: Camera.number(0.0, 4), span: FloatExp.from_f64(1.0e-30) }

	orbit_job : Worker.Job(Camera.Request, Camera.Answer)
	orbit_job = Worker.job("orbit", Codec.msgpack({}), Codec.bytes("application/octet-stream").map(Camera.unpack, Camera.pack), Camera.orbit_job)

	## Only the table of a reference whose orbit still serves (`Camera.retable`).
	table_job : Worker.Job(List(U8), List(U8))
	table_job = Worker.job("table", Codec.bytes("application/octet-stream"), Codec.bytes("application/octet-stream"), Bla.job)

	## The point of a pointer event in the canvas, as `Model.cursor`.
	anchor : { height : F64, width : F64, x : F64, y : F64 } -> { x : F64, y : F64 }
	anchor = |local| {
		h = local.height.max(1.0)
		{ x: (local.x - local.width * 0.5) / h, y: (h * 0.5 - local.y) / h }
	}

	## The view after a drag from `from` (CSS px in the canvas) to `local`: by whole pixels of the
	## surface, so that the pixels of the two pictures are the same points. `at`: where the drag
	## goes on from, `local` without the part of a pixel that is left.
	dragged : Camera.View, Explorer.Size, { x : F64, y : F64 }, { height : F64, width : F64, x : F64, y : F64 } -> [Moved({ at : { x : F64, y : F64 }, view : Camera.View }), Still]
	dragged = |view, size, from, local| {
		density = size.height.to_f64() / local.height.max(1.0)
		dx = rounded((local.x - from.x) * density)
		dy = rounded((local.y - from.y) * density)
		if dx == 0 and dy == 0 {
			Still
		} else {
			Moved({ at: { x: from.x + dx / density, y: from.y + dy / density }, view: Camera.pan(view, size.height, dx, dy) })
		}
	}

	## Zoom by `factor` about `at` (`Model.cursor`), a whole pixel of the surface.
	zoomed : Camera.View, Explorer.Size, F64, { x : F64, y : F64 } -> Camera.View
	zoomed = |view, size, factor, at| {
		h = size.height.to_f64()
		Camera.zoom(view, size.height, factor, { x: rounded(at.x * h), y: rounded(at.y * h) })
	}

	## A frame of the motion that goes on by itself, `ms` after the last one: a step of the glide
	## about the pointer, and of the inertia. A glide ends on the lattice where that has the step.
	moved_on : Explorer.Model, F64 -> Explorer.Model
	moved_on = |m, ms| {
		next =
			if m.glide == 0 {
				m
			} else {
				step = Camera.glided(m.glide, ms.max(1))
				{
					view = Explorer.zoomed(m.view, m.size, (2.0.F64).pow(step.go), m.cursor)
					{ ..m, glide: step.left, view: if (step.left == 0) Explorer.landed(m, view) else view }
				}
			}
		if !Camera.coasting(next.fling) {
			return { ..next, moves: m.moves + 1 }
		}
		step = Camera.coasted(next.fling, ms)
		view = if (step.dx == 0 and step.dy == 0) next.view else Camera.pan(next.view, next.size.height, step.dx, step.dy)
		{ ..next, fling: step.left, moves: m.moves + 1, view }
	}

	## How the picture of `m` is painted.
	look : Explorer.Model -> Render.Look
	look = |m| if (m.plain) Plain else Full

	## `view` on the pixels of the lattice, less than a pixel away, when its step is that of a
	## level up to the errors of a glide: the level is then the picture.
	landed : Explorer.Model, Camera.View -> Camera.View
	landed = |m, view|
		match m.lattice {
			None => view
			Some({ lattice, span }) => {
				ratio = view.span.div_by(span)
				close = if (ratio.m < 1.0001) Some(ratio.e) else if (ratio.m > 1.9999) Some(ratio.e + 1) else None
				match close {
					None => view
					Some(j) => {
						at = Levels.step(lattice, j.to_i64())
						seen = { center_im: view.im, center_re: view.re, limit: 0, scale: at }
						center = Levels.centre(lattice, { height: m.size.height, view: seen, width: m.size.width }, j.to_i64(), { octaves: 0, x: 0, y: 0 })
						prec = Camera.precision(view.span).max(view.re.precision())
						{ im: center.center_im.with_precision(prec), re: center.center_re.with_precision(prec), span: span.times_pow2(j) }
					}
				}
			}
		}

	## `area` for the colours: up to the limit of the last picture, which may be above that of the
	## depth (`Rest`), so that what it freed does not go black while the view moves.
	lit : Explorer.Model, Orbit.View -> Orbit.View
	lit = |m, seen| { ..seen, limit: seen.limit.max(m.frame.limit) }

	## What the view shows on the surface.
	area : Explorer.Model -> Orbit.View
	area = |m| {
		pixel = Camera.step(m.view, m.size.height)
		{ center_im: m.view.im, center_re: m.view.re, limit: Camera.limit(pixel), scale: pixel }
	}

	## The view on the surface, as the planner of the levels takes it.
	screen : Explorer.Model -> Levels.Screen
	screen = |m| { height: m.size.height, view: Explorer.area(m), width: m.size.width }

	## The zoom of now: `Camera.glided` goes a part `1 / 170` of what is left in a ms.
	motion : Explorer.Model -> Levels.Motion
	motion = |m| {
		h = m.size.height.to_f64()
		{ octaves: m.glide / 0.17, x: rounded(m.cursor.x * h), y: rounded(m.cursor.y * h) }
	}

	## The next work for the levels, with `share` ms of each frame of 60 a second.
	work : Explorer.Model -> Levels.Work
	work = |m|
		match (m.lattice, m.slots) {
			(Some({ lattice, .. }), Some(slots)) => Levels.next(lattice, Explorer.planned(m), Explorer.screen(m), Explorer.motion(m), { ms: m.share.to_f64() * 60, octave_ms: m.octave_ms, slots: slots.all.len().to_u32_wrap() })
			_ => Nothing
		}

	## The levels, with the kept picture as one more (`kept_slot`) when a frame can take it from
	## its layer and no level is that picture.
	shown : Explorer.Model -> List(Levels.Level)
	shown = |m|
		match m.picture {
			Some(p) if m.flat and p.width == m.size.width and p.height == m.size.height => {
				same = |l| l.at.scale == p.view.scale and l.at.center_re == p.view.center_re and l.at.center_im == p.view.center_im and l.parts == [{ height: p.height, width: p.width, x: 0, y: 0 }]
				if (m.levels.any(same)) m.levels else m.levels.append({ at: p.view, parts: [{ height: p.height, width: p.width, x: 0, y: 0 }], slot: Explorer.kept_slot })
			}
			_ => m.levels
		}

	## The levels for the planner: the kept picture counts when its pixels are on the lattice.
	planned : Explorer.Model -> List(Levels.Level)
	planned = |m| {
		all = Explorer.shown(m)
		match m.lattice {
			Some({ lattice, .. }) => all.keep_if(|l| l.slot != Explorer.kept_slot or Levels.aligned(lattice, l.at))
			None => m.levels
		}
	}

	kept_slot : U32
	kept_slot = 0xFFFF

	## The layers that a frame of the view of now colours from (`Levels.order`).
	layers : Explorer.Model -> List(Render.Layer(GpuDevice.Buffer))
	layers = |m| Levels.order(Explorer.shown(m), Explorer.screen(m)).fold([], |out, level| out.concat(layer_of(m, level)))

	## The next `piece` of `ms` after the one `last`, which came after `before`: at most 4 times
	## the work, as the clock is too coarse for a short one.
	next_piece : U64, { chunk : U32, took : U64 }, { chunk : U32, took : U64 } -> U32
	next_piece = |ms, before, last| {
		# 16 times this is still a `U32`.
		chunk = last.chunk.min(250_000_000)
		Render.next_chunk(before, { ..last, chunk }, ms, 2_000_000).min(chunk * 4)
	}

	## The turns of the next piece of a tile, of about `ms`, after one of `last.chunk` turns: at
	## most 4 times as many. When a piece took no longer than one before it with no more turns, its
	## time is the wait for the GPU, not the work: most pixels have finished.
	next_turns : U64, { chunk : U32, took : U64 }, { chunk : U32, took : U64 } -> U32
	next_turns = |ms, before, last| {
		waits = before.chunk > 0 and last.chunk >= before.chunk and last.took <= before.took and last.took <= ms
		if (waits) last.chunk * 4 else Render.next_chunk(before, last, ms, 8).min(last.chunk * 4)
	}

	## The most for the first piece of a tile: the pixels of another tile may all run on.
	most_first : U32
	most_first = 200_000_000

	## The render task, under `ctx.latest!("render", ...)`: a new view cancels it, with its job
	## and its GPU work. What it has drawn stays in `Model.picture`.
	render! : Io(Explorer.Model) => Try({}, [Canceled])
	render! = |io| told!(io, draw!(io))

	## The task of a gesture, under `ctx.first!("live", ...)`: the view as it is now, frame after
	## frame until it rests, then `render!`.
	live! : Io(Explorer.Model) => Try({}, [Canceled])
	live! = |io| told!(io, follow!(io))

	## The levels for `live!`, under `ctx.first!("fill", ...)`. `render!` ends it.
	fill! : Io(Explorer.Model) => Try({}, [Canceled])
	fill! = |io| told!(io, fill_in!(io))

	## `render!` when the glide and the inertia are over, unless the wheel turns again soon: a notch should not find
	## the GPU at work on the picture of the one before.
	settle! : Io(Explorer.Model) => Try({}, [Canceled])
	settle! = |io| {
		io.sleep!(100)?
		Explorer.render!(io)
	}

	## Buffers for the size of the canvas, and a render for each size.
	watch! : Io(Explorer.Model) => Try({}, [Canceled])
	watch! = |io| told!(io, watch_size!(io))
}

rounded : F64 -> F64
rounded = |x| ((x + 0.5).floor_to_i64_try() ?? 0).to_f64()

say! : Io(Explorer.Model), Str => {}
say! = |io, message| io.write!(|m| { ..m, message })

# The end of a task, with its error in the status line.
told! : Io(Explorer.Model), Try({}, [Canceled, Gpu(GpuDevice.Error), Job(Worker.Error)]) => Try({}, [Canceled])
told! = |io, result|
	match result {
		Ok({}) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(Gpu(e)) => {
			say!(io, gpu_message(e, io.read!(|m| m.native)))
			Ok({})
		}
		Err(Job(e)) => {
			say!(io, "the orbit job failed: ${Worker.message(e)}")
			Ok({})
		}
	}

gpu_message : GpuDevice.Error, Bool -> Str
gpu_message = |e, native|
	match e {
		NoGpu => if (native) "This machine has no GPU adapter, so there is no picture." else "This browser has WebGPU but no GPU adapter, so there is no picture."
		Unsupported(why) => if (native) "This app cannot draw on the GPU here (${why})." else "This browser cannot draw on the GPU (${why}). Try a browser with WebGPU."
		other => "The GPU failed: ${GpuDevice.message(other)}"
	}

gpu_error : GpuDevice.Error -> [Canceled, Gpu(GpuDevice.Error), ..e]
gpu_error = |e|
	match e {
		Canceled => Canceled
		other => Gpu(other)
	}

# The layer of a level (none when there is no buffer of it).
layer_of : Explorer.Model, Levels.Level -> List(Render.Layer(GpuDevice.Buffer))
layer_of = |m, level| {
	(height, width) = (m.size.height, m.size.width)
	if level.slot == Explorer.kept_slot {
		return match m.picture {
			Some(p) => [Render.beneath(p)]
			None => []
		}
	}
	match m.slots {
		Some(slots) =>
			match slots.all.get(level.slot.to_u64()) {
				Ok(words) => [{ height, view: level.at, width, words }]
				Err(_) => []
			}
		None => []
	}
}

# Everything that the kept picture shows goes into the layer under it, unless it is there: after a
# render that was canceled, one short dispatch.
flatten! : Io(Explorer.Model), Gpu(s) => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
flatten! = |io, gpu| {
	m = io.read!(|now| now)
	match (m.picture, m.slots) {
		(Some(p), Some(slots)) if !m.flat => {
			done = Render.flat!(gpu, p, slots.spare).map_err(gpu_error)?
			io.write!(|n| { ..n, flat: Bool.True, picture: Some(done.picture), slots: Some({ ..slots, spare: done.spare }) })
			Ok({})
		}
		_ => Ok({})
	}
}

draw! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), Job(Worker.Error)])
draw! = |io| {
	start = io.now!()
	device = GpuDevice.open!(io).map_err(gpu_error)?
	surface = device.surface!("fractal").map_err(gpu_error)?
	(width, height) = (surface.width, surface.height)
	# `watch!` makes the buffers: it is never canceled, so none is lost between here and the model.
	room = io.when!(
		|m| match m.room {
			Some(r) if r.capacity >= width * height and m.size == { height, width } => Ok(r)
			_ => Err({})
		},
	)?
	# This task shows the view from here on. No wait before the reads, so they are of one moment.
	io.cancel!("live")
	io.cancel!("fill")
	io.cancel!("orbit")
	# A render is of a view at rest: no motion is left over for the next gesture. A view that shares
	# nothing with the levels starts a new lattice.
	io.write!(
		|m| {
			view = Explorer.area(m)
			stays = m.lattice != None and Levels.touches(m.levels, Explorer.screen(m))
			(lattice, levels) = if (stays) (m.lattice, m.levels) else (Some({ lattice: Levels.lattice(view), span: m.view.span }), [])
			loom = if (stays) m.loom else unwoven(m.loom)
			{ ..m, drawn: m.moves, drawing: Bool.False, fling: Camera.still, glide: 0, lattice, levels, loom, message: "drawing" }
		},
	)
	view = io.read!(|m| m.view)
	look = io.read!(Explorer.look)
	gpu = Gpu.on(device)
	target = { surface, width, height }
	pixel = Camera.step(view, height)
	base = Camera.limit(pixel)
	method = Camera.method(pixel)
	flatten!(io, gpu)?
	old = io.read!(|m| m.picture)
	limit = Rest.start(base, pixel, seen_of(io.read!(|m| m), old, { center_im: view.im, center_re: view.re, limit: base, scale: pixel }))
	area = { center_im: view.im, center_re: view.re, limit, scale: pixel }
	# The new view at once, also before a long orbit job: what there is of it.
	show! = || {
		m = io.read!(|now| now)
		layers = Explorer.layers(m)
		if layers.is_empty() {
			return Ok({})
		}
		scene = { layers, main: None }
		params = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(scene, Explorer.lit(m, area), width, height, Explorer.look(m)))?
		Render.show!(gpu, target, scene, params)
	}
	# What the rows and columns show, as a layer in the buffer that no frame reads.
	cloth = io.read!(
		|m| match (woven(m), m.loom) {
			(Some(grid), Some(loom)) => Some({ grid, layers: Explorer.layers(m).take_first(5), spare: loom.spare })
			_ => None
		},
	)
	under = match cloth {
		Some({ grid, layers, spare: free }) => [Lines.lay!(gpu, grid, layers, area, { height, width }, free).map_err(gpu_error)?]
		None => []
	}
	good = match cloth {
		Some({ grid, .. }) => Lines.covers(grid, area, width, height, 4)
		None => Bool.False
	}
	rough = !good and io.read!(|m| !Levels.covers(Explorer.shown(m), Explorer.screen(m), 4))
	if rough {
		show!().map_err(gpu_error)?
	}
	found = match reference!(io, view, surface, method)? {
		Some(r) => Some(long_enough!(io, view, surface, method, r, limit)?)
		None => None
	}
	anchor = match found {
		Some(r) => { im: r.im, re: r.re }
		None => counted_from(old, view, pixel)
	}
	{ orbit, plain, series, table } = bytes_of(found, method)
	painter = painter!(gpu)?
	if rough {
		# A coarse cover first, all of it before the picture.
		cover = |m|
			match (m.lattice, m.slots) {
				(Some(l), Some(slots)) if !Levels.covers(Explorer.shown(m), Explorer.screen(m), 16) => Levels.cover(l.lattice, Explorer.planned(m), Explorer.screen(m), slots.all.len().to_u32_wrap())
				_ => Nothing
			}
		_ = levels!(io, gpu, painter, None, cover, || Ok({}))?
		show!().map_err(gpu_error)?
	}
	blank = {
		anchor,
		block: 1,
		height,
		kind: if (method == Direct) Direct else Perturb,
		offset: Camera.grid_offset(Camera.offset(anchor, view, pixel), width, height),
		points: Orbit.count(orbit),
		room,
		view: area,
		width,
	}
	known = io.read!(|now| now)
	seen = { layers: under.concat(Explorer.layers(known)).take_first(5), main: None }
	# The level with the pixels of this view, else the one a step out, which has a quarter of them.
	level = level_for(known, area)
	spare = match known.slots {
		Some(slots) => slots.spare
		None => return Ok({})
	}
	(from, first) = match old {
		Some(p) => (p, Bool.False)
		None => (blank, Bool.True)
	}
	# The same buffers while they are big enough.
	own = if (from.room.capacity == room.capacity) from.room else room
	next = { ..blank, room: own }
	moved = Render.move!(gpu, from, seen, level, next, spare).map_err(gpu_error)?
	gone = if (from.room.capacity == room.capacity) [] else room_ids(from.room)
	io.write!(|n| { ..n, flat: Bool.False, picture: Some(moved.picture), slots: with_spare(n.slots, moved.spare), trash: n.trash.concat(gone) })
	picture = moved.picture
	part = |grid| {
		place = Render.locate(grid, area, width, height)
		(Render.covered(grid, place, width, height), place)
	}
	kept = {
		reuse = if (first) 0 else Render.reuse(from, next)
		(covered, place) = part(from)
		by_picture = if (reuse == 0) 0 else covered * place.ratio.min(1) * place.ratio.min(1)
		match level {
			Some(l) => {
				(more, at) = part(l)
				if (at.aligned and more * at.ratio.min(1) * at.ratio.min(1) > by_picture) kept_text(1, more, at) else kept_text(reuse, covered, place)
			}
			None => kept_text(reuse, covered, place)
		}
	}
	for id in io.read!(|n| n.trash) {
		gpu.free!(id)
	}
	name = match method {
		Direct => "F32"
		Perturb => "perturbation"
		Bla => "perturbation with the approximation table"
	}
	digits = view.re.precision() * 19
	shot_of = |at| "${width.to_str()} ${height.to_str()} ${view.re.to_str_digits(digits)} ${view.im.to_str_digits(digits)} ${pixel.m.to_bits().to_str()} ${pixel.e.to_str()} ${at.to_str()} ${if (method == Direct) "direct" else "perturb"}${if (look == Full) " full" else ""}"
	shot = shot_of(limit)
	anchor_digits = anchor.re.precision() * 19
	anchor_text = "${anchor.re.to_str_digits(anchor_digits)} ${anchor.im.to_str_digits(anchor_digits)}"
	io.write!(|m| { ..m, trash: [], message: "drawing", frame: { ..m.frame, anchor: anchor_text, kept, limit, method: name, ms: 0, passes: Render.no_times, samples: { shown: 1, wanted: if (look == Full) Samples.most else 1 }, shot } })
	since! = || (io.now!() - start).to_u64_wrap()
	keep! = |p, times| {
		ms = since!()
		io.write!(|m| { ..m, frame: { ..m.frame, ms, passes: times }, picture: Some(p) })
	}
	done = Render.refine!(gpu, target, picture, { look, orbit, pace: Paced({ ms: 30, now!: || io.now!().to_u64_wrap(), show: 80 }), plain, series, table }, keep!).map_err(gpu_error)?
	io.write!(|n| { ..n, picture: Some(done.picture) })
	# Past the limit of the depth, while that frees pixels. A round takes a longer orbit where the
	# one there ends before its limit.
	spare_now = match io.read!(|n| n.slots) {
		Some(slots) => slots.spare
		None => return Ok({})
	}
	bytes! = |wanted|
		match found {
			None => Ok(bytes_of(None, method))
			Some(first_orbit) => {
				have = match io.read!(|n| n.reference) {
					Some(r) => r
					None => first_orbit
				}
				Ok(bytes_of(Some(long_enough!(io, view, surface, method, have, wanted)?), method))
			}
		}
	raised! = |p, free, times| {
		ms = since!()
		io.write!(|m| { ..m, flat: Bool.False, picture: Some(p), slots: with_spare(m.slots, free), frame: { ..m.frame, limit: p.view.limit, ms, passes: times, shot: shot_of(p.view.limit) } })
	}
	deep = Rest.deepen!(gpu, target, done.picture, spare_now, { base, look, pace: Paced({ ms: 30, now!: || io.now!().to_u64_wrap(), show: 80 }), times: done.times }, bytes!, raised!).map_err(rest_error)?
	flatten!(io, gpu)?
	# The picture is a level, when its pixels are on the lattice.
	n = io.read!(|now| now)
	match (n.lattice, n.slots, n.picture) {
		(Some({ lattice, .. }), Some(slots), Some(p)) =>
			match Levels.picture(lattice, n.levels, Explorer.screen(n), slots.all.len().to_u32_wrap()) {
				Some(whole) => {
					# (`p`, not `deep.picture`: the layer under that one is the spare buffer now.)
					_ = Render.lay!(gpu, Render.alone(p), p.view, { height, width }, slots.spare).map_err(gpu_error)?
					# A level of the limit that the rounds reached.
					level_of = { ..whole, at: p.view }
					io.write!(|now| { ..now, filled: now.filled + 1, levels: Levels.put(now.levels, level_of), slots: Some(Render.swapped(slots, whole.slot)) })
				}
				None => {}
			}
		_ => {}
	}
	ms = since!()
	# The next gesture starts from the picture.
	io.write!(|now| { ..now, frame: { ..now.frame, ms, passes: deep.times }, loom: unwoven(now.loom), message: "done" })
	# The GPU has time now: the levels that the next gesture needs first.
	sources = if (io.read!(|now| now.lined)) None else levels!(io, gpu, painter, None, Explorer.work, || Ok({}))?
	if look == Full {
		# With the orbit of the limit that the rounds reached.
		bytes = bytes!(deep.picture.view.limit).map_err(rest_error)?
		rest!(io, gpu, target, painter, bytes, sources)?
	}
	Ok({})
}

# More samples of the finished picture, as part of the render: a new view cancels it, and waits for
# one piece at most. The picture and the levels stay as they are, so the first frame of the next gesture has
# one sample again.
rest! : Io(Explorer.Model), Gpu(s), Render.Target(GpuDevice.Surface), Painter, Render.Bytes, [None, Some(Sources)] => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
rest! = |io, gpu, target, painter, bytes, last| {
	m = io.read!(|now| now)
	match (m.picture, m.tiles, m.sums) {
		(Some(picture), Some(tiles), Some(sums)) => {
			use = sources_of!(gpu, { bytes, picture }, m.orbits, last)?
			place! = |params| {
				gpu.write!(painter.params, 0, params)?
				Ok(painter.params)
			}
			# As for a tile of a level (`Model.piece` is for `share` ms).
			turns = m.piece // (Samples.tile_pixels(picture) * (if (use.sources.deep) 3 else 1)).max(1)
			progress! = |samples| io.write!(|n| { ..n, frame: { ..n.frame, samples } })
			Sampler.run!(gpu, target, picture, use.sources, { sums, tiles }, { ms: 8, now!: || io.now!().to_u64_wrap(), turns }, place!, progress!).map_err(gpu_error)
		}
		_ => Ok({})
	}
}

# The level that has pixels of `area`: the one of the same step, else the next one out.
level_for : Explorer.Model, Orbit.View -> [None, Some(Render.Layer(GpuDevice.Buffer))]
level_for = |m, area| {
	of = |finer| m.levels.keep_if(|l| l.at.scale.m == area.scale.m and l.at.scale.e == area.scale.e + finer)
	match of(0).concat(of(1)).first() {
		Ok(l) =>
			match layer_of(m, l).first() {
				Ok(layer) => Some(layer)
				Err(_) => None
			}
		Err(_) => None
	}
}

with_spare : [None, Some(Explorer.Slots)], GpuDevice.Buffer -> [None, Some(Explorer.Slots)]
with_spare = |slots, spare|
	match slots {
		Some(all) => Some({ ..all, spare })
		None => None
	}

slot_ids : Explorer.Model -> List(U64)
slot_ids = |m| {
	slots = match m.slots {
		Some(s) => s.all.append(s.spare).map(|b| b.id)
		None => []
	}
	slots.concat(sample_ids(m))
}

# The buffers of the tiles and of the samples.
sample_ids : Explorer.Model -> List(U64)
sample_ids = |m| {
	tiles = match m.tiles {
		Some(t) => [t.next.id, t.now.id]
		None => []
	}
	match m.sums {
		Some(s) => tiles.concat(s.all.append(s.spare).map(|b| b.id))
		None => tiles
	}
}

room_ids : Explorer.Room -> List(U64)
room_ids = |r| [r.next.id, r.now.id, r.under.id]

# The words for `Render.reuse`: the part of the new pixels that are points of the old picture.
kept_text : U32, F64, Render.Place -> Str
kept_text = |reuse, covered, place| {
	share = if (place.ratio < 1) covered * place.ratio * place.ratio else covered
	percent = ((share * 100 + 0.5).floor_to_i64_try() ?? 0).to_str()
	if reuse == 2 {
		"${percent}% of the pixels go on"
	} else if reuse == 1 {
		"the finished ones of ${percent}% of the pixels stay"
	} else {
		"nothing kept"
	}
}

# The point that the F32 kernel counts from: that of the old picture while it is near, so that its
# pixels stay the same points to the last bit.
counted_from : [None, Some(Explorer.Picture)], Camera.View, FloatExp -> { im : BigFloat, re : BigFloat }
counted_from = |old, view, pixel|
	match old {
		Some(p) if p.kind == Direct and Camera.near(Camera.offset(p.anchor, view, pixel)) => p.anchor
		_ => { im: view.im, re: view.re }
	}

# The reference orbit of the view: the kept one while it serves (`Camera.fits`), else a new one
# from the worker, at the center of the kept one while that is near. None for the F32 kernel.
reference! : Io(Explorer.Model), Camera.View, GpuDevice.Surface, [Direct, Perturb, Bla] => Try([None, Some(Camera.Reference)], [Canceled, Job(Worker.Error), ..e])
reference! = |io, view, surface, method| {
	if method == Direct {
		io.write!(|m| { ..m, frame: { ..m.frame, orbit: "no orbit", orbit_ms: 0 } })
		return Ok(None)
	}
	table = method == Bla
	kept = io.read!(|m| m.reference)
	match kept {
		Some(r) if Camera.fits(r, view, surface.width, surface.height, table) => {
			io.write!(|m| { ..m, frame: { ..m.frame, orbit: "orbit reused", orbit_ms: 0 } })
			Ok(Some(r))
		}
		_ => {
			say!(io, "computing the reference orbit")
			start = io.now!()
			made = asked!(io, view, surface.width, surface.height, table, kept)?
			orbit_ms = (io.now!() - start).to_u64_wrap()
			same = match kept {
				Some(r) => r.re == made.re and r.im == made.im
				None => Bool.False
			}
			io.write!(|m| { ..m, orbits: m.orbits + 1, reference: Some(made), frame: { ..m.frame, orbit: if (same) "orbit extended" else "new orbit", orbit_ms } })
			Ok(Some(made))
		}
	}
}

# A new reference for `view` from the worker: the kept orbit with a new table where that will do
# (`Camera.retable`), else a new orbit (and table).
asked! : Io(Explorer.Model), Camera.View, U32, U32, Bool, [None, Some(Camera.Reference)] => Try(Camera.Reference, [Canceled, Job(Worker.Error), ..e])
asked! = |io, view, width, height, table, kept| {
	reused = match kept {
		Some(r) if table =>
			match Camera.retable(r, view, width, height) {
				Some(t) => Some({ reference: r, input: t.input, radius: t.radius })
				None => None
			}
		_ => None
	}
	match reused {
		Some({ reference, input, radius }) =>
			match Worker.ask!(io, {}, Explorer.table_job, input) {
				Ok(bytes) => Ok({ ..reference, radius, table: bytes })
				Err(Canceled) => Err(Canceled)
				Err(e) => Err(Job(e))
			}
		None => {
			request = Camera.request(view, width, height, table, kept)
			match Worker.ask!(io, {}, Explorer.orbit_job, request) {
				Ok(answer) => Ok(Camera.made(request, answer))
				Err(Canceled) => Err(Canceled)
				Err(e) => Err(Job(e))
			}
		}
	}
}

# The bytes of a reference for the step kernel; all empty with none (`Direct`).
bytes_of : [None, Some(Camera.Reference)], [Direct, Perturb, Bla] -> Render.Bytes
bytes_of = |found, method|
	match found {
		Some(r) => { orbit: r.orbit, plain: r.plain, series: r.series, table: if (method == Bla) r.table else [] }
		None => { orbit: [], plain: [], series: [], table: [] }
	}

# The views of the kept picture and of the levels that have a part of `area` (`Rest.start`).
seen_of : Explorer.Model, [None, Some(Explorer.Picture)], Orbit.View -> List(Orbit.View)
seen_of = |m, old, area| {
	(width, height) = (m.size.width, m.size.height)
	near = |grid| Render.overlap(grid, Render.locate(grid, area, width, height), width, height) > 0
	picture = match old {
		Some(p) if near({ height: p.height, view: p.view, width: p.width }) => [p.view]
		_ => []
	}
	picture.concat(m.levels.keep_if(|l| near({ height, view: l.at, width })).map(|l| l.at))
}

# The errors of `Rest.deepen!`, which the render has as those of the GPU and of its jobs.
rest_error : [Canceled, Invalid(Str), Job(Worker.Error), Lost(Str), NoGpu, OutOfMemory, Unsupported(Str)] -> [Canceled, Gpu(GpuDevice.Error), Job(Worker.Error), ..e]
rest_error = |e|
	match e {
		Canceled => Canceled
		Job(error) => Job(error)
		Invalid(why) => Gpu(Invalid(why))
		Lost(why) => Gpu(Lost(why))
		NoGpu => Gpu(NoGpu)
		OutOfMemory => Gpu(OutOfMemory)
		Unsupported(why) => Gpu(Unsupported(why))
	}

# `reference`, or when its orbit ends before `limit` and not because it left the disk, one at the
# same center with a longer one, from the worker.
long_enough! : Io(Explorer.Model), Camera.View, GpuDevice.Surface, [Direct, Perturb, Bla], Camera.Reference, U32 => Try(Camera.Reference, [Canceled, Job(Worker.Error), ..e])
long_enough! = |io, view, surface, method, reference, limit| {
	if reference.limit >= limit or Orbit.count(reference.orbit) <= reference.limit.to_u64() {
		return Ok(reference)
	}
	say!(io, "computing a longer reference orbit")
	start = io.now!()
	wanted = Camera.request(view, surface.width, surface.height, method == Bla, Some(reference))
	request = { ..wanted, limit: wanted.limit.max(limit) }
	made = match Worker.ask!(io, {}, Explorer.orbit_job, request) {
		Ok(answer) => Camera.made(request, answer)
		Err(Canceled) => return Err(Canceled)
		Err(e) => return Err(Job(e))
	}
	orbit_ms = (io.now!() - start).to_u64_wrap()
	io.write!(|m| { ..m, orbits: m.orbits + 1, reference: Some(made), message: "drawing", frame: { ..m.frame, orbit_ms: m.frame.orbit_ms + orbit_ms } })
	Ok(made)
}

# What the step kernel reads for the tiles, and what it was made from.
Sources : { made : { deep : Bool, kind : [Direct, Perturb], orbits : U64, table : Bool }, sources : Render.Sources(GpuDevice.Buffer, Gpu.Pipeline) }

# A tile to draw: a picture in the buffers of `Model.tiles`, and its orbit.
Plan : { bytes : Render.Bytes, picture : Explorer.Picture }

# The pixels of the part `rect` of the level `into`, when the kept orbit serves them to the full
# limit of the level: a tile is not drawn twice.
plan : Explorer.Model, Explorer.Tiles, Levels.Level, Levels.Rect -> [None, Some(Plan)]
plan = |m, tiles, into, rect| {
	scale = into.at.scale
	view = Render.part_view(into.at, { height: m.size.height, width: m.size.width }, rect)
	center = { im: view.center_im, re: view.center_re, span: scale.times(FloatExp.from_f64(rect.height.to_f64())) }
	method = Camera.method(scale)
	found =
		if method == Direct {
			Some({ anchor: point(m, center, scale), orbit: [], plain: [], series: [], table: [] })
		} else {
			match m.reference {
				None => None
				Some(r) =>
					match Camera.serves(r, center, rect.width, rect.height) {
						Some(good) if good.limit >= view.limit and (method != Bla or good.table) => Some({ anchor: { im: r.im, re: r.re }, orbit: r.orbit, plain: r.plain, series: r.series, table: if (method == Bla) r.table else [] })
						_ => None
					}
			}
		}
	match found {
		None => None
		Some(use) =>
			Some({
				bytes: { orbit: use.orbit, plain: use.plain, series: use.series, table: use.table },
				picture: {
					anchor: use.anchor,
					block: 1,
					height: rect.height,
					kind: if (method == Direct) Direct else Perturb,
					offset: Camera.grid_offset(Camera.offset(use.anchor, center, scale), rect.width, rect.height),
					points: Orbit.count(use.orbit),
					# Nothing reads the layer under a tile.
					room: { capacity: tiles.capacity, next: tiles.next, now: tiles.now, under: tiles.now },
					view,
					width: rect.width,
				},
			})
	}
}

# The point that the F32 kernel counts from in a level: that of the kept picture, so that its
# pixels are the same points to the last bit, else that of the lattice, while they are near.
point : Explorer.Model, Camera.View, FloatExp -> { im : BigFloat, re : BigFloat }
point = |m, center, scale| {
	near = |at| Camera.near(Camera.offset(at, center, scale))
	base = match m.lattice {
		Some({ lattice, .. }) if near({ im: lattice.im, re: lattice.re }) => { im: lattice.im, re: lattice.re }
		_ => { im: center.im, re: center.re }
	}
	match m.picture {
		Some(p) if p.kind == Direct and near(p.anchor) => p.anchor
		_ => base
	}
}

# The sources of `p`: those of the last tile while they serve.
sources_of! : Gpu(s), Plan, U64, [None, Some(Sources)] => Try(Sources, [Canceled, Gpu(GpuDevice.Error), ..e])
sources_of! = |gpu, p, orbits, last| {
	made = { deep: p.picture.view.scale.e < -60, kind: p.picture.kind, orbits, table: !p.bytes.table.is_empty() }
	match last {
		Some(k) if k.made == made => Ok(k)
		_ => Ok({ made, sources: Render.sources!(gpu, p.picture, p.bytes).map_err(gpu_error)? })
	}
}

# What a task draws levels with: the parameters of its tiles.
Painter : { params : GpuDevice.Buffer }

painter! : Gpu(s) => Try(Painter, [Canceled, Gpu(GpuDevice.Error), ..e])
painter! = |gpu| Ok({ params: gpu.buffer!({ size: Render.step_params, usage: [Storage, CopyDst], owner: Task }).map_err(gpu_error)? })

# Draw levels as long as `next` has work that can be done now. `tick!`: waits until the GPU has
# time for the next `Model.share` ms. The levels in the model change when a layer is whole; the
# buffer of the one before is the spare then, which is not written while `Model.drawing`, as that
# frame may read it.
levels! : Io(Explorer.Model), Gpu(s), Painter, [None, Some(Sources)], (Explorer.Model -> Levels.Work), (() => Try({}, [Canceled])) => Try([None, Some(Sources)], [Canceled, Gpu(GpuDevice.Error), ..e])
levels! = |io, gpu, painter, last, next, tick!| {
	var $sources = last
	var $going = Bool.True
	# The time that this frame has given so far.
	var $slot = 0.U64
	while $going {
		m = io.read!(|now| now)
		work = next(m)
		kept = |keep| match keep {
			Some(level) => layer_of(m, level)
			None => []
		}
		# The layer that goes into the spare buffer, and the level that it is.
		laid =
			match work {
				Nothing => None
				Copy({ from, into, keep }) => Some({ into, scene: { layers: kept(keep).concat(layer_of(m, from)), main: None } })
				Tile({ into, keep, rect }) =>
					match m.tiles {
						None => None
						Some(tiles) =>
							match plan(m, tiles, into, rect) {
								None => None
								Some(p) => {
									use = sources_of!(gpu, p, m.orbits, $sources)?
									$sources = Some(use)
									drawn = tile!(io, gpu, painter, p.picture, use.sources, Whole, $slot, tick!)?
									$slot = drawn.slot
									match drawn.picture {
										None => None
										Some(picture) => Some({ into, scene: { layers: kept(keep), main: Some(picture) } })
									}
								}
							}
					}
			}
		match laid {
			# Nothing to do, or no orbit for it yet.
			None => {
				$going = Bool.False
				if work == Nothing {
					io.write!(|n| { ..n, planned: m.moves })
				}
			}
			Some({ into, scene }) =>
				match m.slots {
					None => {
						$going = Bool.False
					}
					Some(slots) => {
						start = io.now!()
						_ = Render.lay!(gpu, scene, into.at, { height: m.size.height, width: m.size.width }, slots.spare).map_err(gpu_error)?
						io.write!(|n| { ..n, filled: n.filled + 1, levels: Levels.put(n.levels, into), slots: Some(Render.swapped(slots, into.slot)) })
						$slot = $slot + (io.now!() - start).to_u64_wrap().max(1)
						if $slot >= io.read!(|n| n.share) {
							tick!()?
							$slot = 0
						}
						io.when!(|n| if (n.drawing) Err({}) else Ok({}))?
					}
				}
		}
	}
	Ok($sources)
}

# All turns of a tile in pieces of about `Model.share` ms, one or more in a tick. `None` when the view is far away
# before the end. `slot`: the ms of the tick that are gone.
tile! : Io(Explorer.Model), Gpu(s), Painter, Explorer.Picture, Render.Sources(GpuDevice.Buffer, Gpu.Pipeline), [Whole, Cells(GpuDevice.Buffer, U32)], U64, (() => Try({}, [Canceled])) => Try({ picture : [None, Some(Explorer.Picture)], slot : U64 }, [Canceled, Gpu(GpuDevice.Error), ..e])
tile! = |io, gpu, painter, picture, sources, what, slot, tick!| {
	pixels = match what {
		Whole => picture.width * picture.height
		Cells(_, count) => count
	}
	cost = pixels * (if (sources.deep) 3 else 1)
	var $picture = picture
	var $part = First
	var $left = picture.view.limit
	var $spent = 0
	var $slot = slot
	var $turns = (io.read!(|m| m.piece) // cost.max(1)).max(8)
	var $before = { chunk: 0, took: 0 }
	while $left > 0 {
		share = io.read!(|m| m.share)
		turns = $turns.min($left)
		gpu.write!(painter.params, 0, Render.step_bytes($picture, sources, turns, $part)).map_err(gpu_error)?
		start = io.now!()
		$picture = match what {
			Whole => Render.piece!(gpu, $picture, sources, painter.params).map_err(gpu_error)?
			Cells(cells, count) => Lines.piece!(gpu, $picture, sources, painter.params, cells, count).map_err(gpu_error)?
		}
		took = (io.now!() - start).to_u64_wrap()
		$left = $left - turns
		$spent = $spent + took
		done = { chunk: turns, took }
		if $part == First {
			# The later pieces cost less, as pixels finish: they say nothing of the next tile.
			first = Explorer.next_piece(share, { chunk: 0, took: 0 }, { chunk: turns.times_wrap(cost), took })
			io.write!(|m| { ..m, piece: first.min(Explorer.most_first) })
		}
		$part = Next
		$turns = Explorer.next_turns(share, $before, done)
		$before = done
		# A short piece leaves time for one more in this frame.
		$slot = $slot + took.max(1)
		if $left > 0 and $slot + took >= share {
			tick!()?
			$slot = 0
			if !io.read!(|m| useful(m, picture.view.scale)) {
				return Ok({ picture: None, slot: 0 })
			}
		}
	}
	spent = $spent
	surface = io.read!(|m| m.size.width * m.size.height)
	# The time of a strip is mostly the wait for the GPU, so it says nothing of an octave.
	if pixels >= surface // 16 {
		io.write!(
			|m| {
				octave = spent.to_f64() * 0.75 * surface.to_f64() / pixels.max(1).to_f64()
				{ ..m, octave_ms: m.octave_ms * 0.7 + octave * 0.3 }
			},
		)
	}
	Ok({ picture: Some($picture), slot: $slot })
}

# The most pixels of a grid of `Lines`: up to 1.2 lines for a pixel along each axis, and what the view needs next.
loom_room : Explorer.Size -> U32
loom_room = |size| size.width * size.height * 2

# The grid of now, when rows and columns are used again.
woven : Explorer.Model -> [None, Some(Lines.Grid(GpuDevice.Buffer))]
woven = |m|
	match m.loom {
		Some({ grid: Some(grid), .. }) if m.lined => Some(grid)
		_ => None
	}

unwoven : [None, Some(Explorer.Loom)] -> [None, Some(Explorer.Loom)]
unwoven = |loom|
	match loom {
		Some(l) => Some({ ..l, grid: None })
		None => None
	}

loom_ids : Explorer.Model -> List(U64)
loom_ids = |m|
	match m.loom {
		Some(l) => [l.other.id, l.spare.id]
		None => []
	}

# The work for `Lines` as `levels!` is for the levels: the grid for the next view from the one there is, one after the
# other as long as the view needs any. The levels stay as they are, under the grid; with no grid to start
# from they are drawn (`Levels.next`).
lines! : Io(Explorer.Model), Gpu(s), Painter, [None, Some(Sources)], (() => Try({}, [Canceled])) => Try([None, Some(Sources)], [Canceled, Gpu(GpuDevice.Error), ..e])
lines! = |io, gpu, painter, last, tick!| {
	var $sources = last
	while Bool.True {
		m = io.read!(|now| now)
		start = io.now!()
		loom = match m.loom {
			Some(l) => l
			None => return levels!(io, gpu, painter, $sources, Explorer.work, tick!)
		}
		grid = match (loom.grid, m.picture) {
			(Some(g), _) => g
			(None, Some(p)) if m.flat => Lines.uniform(Render.beneath(p))
			_ => return levels!(io, gpu, painter, $sources, Explorer.work, tick!)
		}
		tiles = match m.tiles {
			Some(t) => t
			None => return Ok($sources)
		}
		then = |ms| if (m.glide == 0 and !Camera.coasting(m.fling)) m else Explorer.moved_on(m, ms)
		(first, second) = (Explorer.area(then(loom.cycle)), Explorer.area(then(loom.cycle * 2)))
		surface = m.size.width * m.size.height
		# What the GPU solves in the time of the next frames, as the last tiles tell.
		pace = 0.75 * surface.to_f64() / m.octave_ms.max(1)
		most = (pace * m.share.to_f64() * 4).max(surface.to_f64() / 40).min(tiles.capacity.to_f64())
		deep_state = Camera.method(first.scale) != Direct
		next = Lines.plan(
			grid,
			{
				first,
				grain: 1,
				height: m.size.height,
				last: second,
				most: (most.floor_to_i64_try() ?? 0).to_u32_wrap(),
				n_word: if (deep_state) 5 else 1,
				room: loom_room(m.size),
				stride: if (deep_state) 6 else 4,
				width: m.size.width,
			},
		)
		drawn = match next {
			None => None
			Some(p) =>
				match plan(m, tiles, { at: first, parts: [], slot: 0 }, { height: m.size.height, width: m.size.width, x: 0, y: 0 }) {
					None => None
					Some(whole) => Some({ cells: p, whole })
				}
		}
		match drawn {
			# The grid is good, or there is no orbit for more of it yet.
			None => {
				if next == None {
					io.write!(|n| { ..n, planned: m.moves })
				}
				return Ok($sources)
			}
			Some({ cells: p, whole }) => {
				use = sources_of!(gpu, whole, m.orbits, $sources)?
				$sources = Some(use)
				lined = Lines.step!(gpu, whole.picture, use.sources).map_err(gpu_error)?
				# The places are from the center of the view, not from a pixel of a picture.
				offset = Camera.offset(whole.picture.anchor, { im: first.center_im, re: first.center_re, span: m.view.span }, first.scale)
				cells = gpu.upload!({ usage: [Storage], owner: Task }, p.cells).map_err(gpu_error)?
				solved = tile!(io, gpu, painter, { ..whole.picture, offset }, lined, Cells(cells, p.pixels), 0, tick!)?
				match solved.picture {
					None => return Ok($sources)
					Some(picture) => {
						made = Lines.weave!(gpu, grid, p, first, picture, loom.spare).map_err(gpu_error)?
						# A frame that is on its way reads the old grid.
						io.when!(|n| if (n.drawing) Err({}) else Ok({}))?
						took = (io.now!() - start).to_f64()
						io.write!(|n| { ..n, filled: n.filled + 1, loom: Some({ cycle: (loom.cycle * 0.6 + took * 0.4).max(16).min(200), grid: Some(made), other: loom.spare, spare: loom.other }) })
						gpu.free!(cells.id)
					}
				}
				tick!()?
			}
		}
	}
}

# A level with this step is near the view of now.
useful : Explorer.Model, FloatExp -> Bool
useful = |m, scale| (scale.e - Camera.step(m.view, m.size.height).e).abs() <= 6

# The levels of a moving view, beside `follow!`, which never waits for them: `Model.share` ms
# for each `Model.ticket`, which `follow!` gives when a frame is on its way and the GPU has time
# until the next one.
fill_in! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
fill_in! = |io| {
	device = GpuDevice.open!(io).map_err(gpu_error)?
	gpu = Gpu.on(device)
	painter = painter!(gpu)?
	tick! = || {
		last = io.read!(|m| m.ticket)
		io.when!(|m| if (m.ticket != last) Ok({}) else Err({}))
	}
	var $sources = None
	while Bool.True {
		tick!()?
		$sources = if (io.read!(|m| m.lined)) lines!(io, gpu, painter, $sources, tick!)? else levels!(io, gpu, painter, $sources, Explorer.work, tick!)?
	}
}

# A new reference for the view of now, while the levels go on with the old one.
extend! : Io(Explorer.Model) => Try({}, [Canceled])
extend! = |io| {
	m = io.read!(|now| now)
	table = Camera.method(Camera.step(m.view, m.size.height)) == Bla
	match asked!(io, m.view, m.size.width, m.size.height, table, m.reference) {
		Ok(made) => {
			io.write!(|n| { ..n, orbits: n.orbits + 1, planned: 0, reference: Some(made) })
			Ok({})
		}
		Err(Canceled) => Err(Canceled)
		# `render!` asks again and says what is wrong.
		Err(_) => Ok({})
	}
}

# One frame after the other, with the newest view: a step of the glide and of the inertia, one dispatch that shows
# the layers there are, and a present. It waits for no other work: the levels are those of
# `fill_in!`, and the render of the old view is canceled (`ctx.cancel!("render")`).
follow! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
follow! = |io| {
	device = GpuDevice.open!(io).map_err(gpu_error)?
	surface = device.surface!("fractal").map_err(gpu_error)?
	(width, height) = (surface.width, surface.height)
	gpu = Gpu.on(device)
	target = { surface, width, height }
	params = gpu.buffer!({ size: Render.scene_params, usage: [Storage, CopyDst], owner: Task }).map_err(gpu_error)?
	looks = gpu.buffer!({ size: Lines.looks_size(width, height), usage: [Storage, CopyDst], owner: Task }).map_err(gpu_error)?
	say!(io, "moving")
	io.write!(|m| { ..m, drawing: Bool.False })
	flatten!(io, gpu)?
	io.first!("fill", Explorer.fill!)
	var $seen = 0
	var $filled = 0
	var $held = 0
	var $share = 3
	var $time = io.now!() - 16
	while Bool.True {
		time = io.now!()
		between = (time - $time).to_u64_wrap()
		if io.read!(|m| m.glide != 0 or Camera.coasting(m.fling)) {
			ms = (time - $time).to_f64().min(50)
			io.write!(|m| Explorer.moved_on(m, ms))
		}
		$time = time
		m = io.read!(|now| now)
		busy = m.planned != m.moves
		if m.moves == $seen and m.drag == Idle {
			# No wait up to the end of the task, so no gesture comes in between.
			io.latest!("render", Explorer.settle!)
			return Ok({})
		}
		if m.moves == $seen and m.filled == $filled and !busy {
			# The hand rests with the button down, and there is nothing to fill in.
			seen = $seen
			io.when!(|n| if (n.moves != seen or n.drag == Idle or n.glide != 0) Ok({}) else Err({}))?
			$time = io.now!() - 16
		} else {
			$seen = m.moves
			$filled = m.filled
			area = Explorer.area(m)
			method = Camera.method(area.scale)
			if method != Direct {
				wanted = match m.reference {
					# On the way in the finer levels take a longer orbit.
					Some(r) => Camera.wants(r, m.view, width, height, method == Bla) or (m.glide < 0 and short(r, area.limit + 150))
					None => Bool.True
				}
				if wanted {
					io.first!("orbit", extend!)
				}
			}
			layers = Explorer.layers(m)
			io.write!(|n| { ..n, drawing: !layers.is_empty() })
			if layers.is_empty() {
				# Nothing of this view yet.
				$held = 3
			} else {
				scene = { layers, main: None }
				gpu.write!(params, 0, Render.scene_bytes(scene, Explorer.lit(m, area), width, height, Explorer.look(m))).map_err(gpu_error)?
				start = io.now!()
				match woven(m) {
					Some(grid) => {
						gpu.write!(looks, 0, Lines.looks(grid, area, width, height)).map_err(gpu_error)?
						Lines.paint!(gpu, target, grid, layers, params, looks).map_err(gpu_error)?
					}
					None => Render.paint!(gpu, target, scene, params).map_err(gpu_error)?
				}
				io.write!(|n| { ..n, drawing: Bool.False })
				# A long wait: the GPU is busy, so the levels get a part of the frames only.
				quiet = io.now!() - start <= 6
				$held = if (quiet) 3 else $held + 1
				$share = if (quiet) (between // 2).max(3).min(8) else 3
			}
			if busy and $held >= 3 {
				$held = 0
				# The present goes to the GPU before the task that waits for this wakes up.
				share = $share
				io.write!(|n| { ..n, share, ticket: n.ticket + 1 })
			}
			gpu.frame!(surface).map_err(gpu_error)?
		}
	}
}

# The orbit ends before `limit`, and not because it left the disk.
short : Camera.Reference, U32 -> Bool
short = |r, limit| r.limit < limit.min(20000) and Orbit.count(r.orbit) > r.limit.to_u64()

watch_size! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
watch_size! = |io| {
	device = GpuDevice.open!(io).map_err(gpu_error)?
	var $surface = device.surface!("fractal").map_err(gpu_error)?
	while Bool.True {
		surface = $surface
		pixels = surface.width * surface.height
		have = match io.read!(|m| m.room) {
			Some(r) => r.capacity
			None => 0
		}
		if pixels > have {
			room = Render.room!(Gpu.on(device), Surface(surface), pixels).map_err(gpu_error)?
			slots = Render.slots!(Gpu.on(device), Surface(surface), pixels, Render.slot_count(pixels)).map_err(gpu_error)?
			(tiles, sums) = strips!(device, surface)?
			io.cancel!("live")
			io.cancel!("fill")
			grid! = || Gpu.on(device).buffer!({ size: loom_room({ height: surface.height, width: surface.width }).to_u64() * 4, usage: [Storage], owner: Surface(surface) }).map_err(gpu_error)
			loom = { cycle: 40, grid: None, other: grid!()?, spare: grid!()? }
			io.write!(|m| { ..m, loom: Some(loom), room: Some(room), slots: Some(slots), sums: Some(sums), tiles: Some(tiles), trash: m.trash.concat(unused(m)).concat(slot_ids(m)).concat(loom_ids(m)) })
		} else if io.read!(|m| !strips_fit(m, surface)) {
			# Fewer pixels, but longer rows.
			(tiles, sums) = strips!(device, surface)?
			io.cancel!("live")
			io.cancel!("fill")
			io.write!(|m| { ..m, sums: Some(sums), tiles: Some(tiles), trash: m.trash.concat(sample_ids(m)) })
		}
		# A level is a grid of the size of the surface.
		size = { height: surface.height, width: surface.width }
		io.cancel!("live")
		io.cancel!("fill")
		io.write!(|m| if (m.size == size) m else { ..m, lattice: None, levels: [], loom: unwoven(m.loom), size })
		io.latest!("render", Explorer.render!)
		$surface = device.resized!(surface).map_err(gpu_error)?
	}
}

# The buffers of a tile, for the levels and the samples, and of the samples. A tile of a level has a
# quarter of the pixels of the surface at most, which is less than that of a strip.
strips! : GpuDevice, GpuDevice.Surface => Try((Explorer.Tiles, Explorer.Sums), [Canceled, Gpu(GpuDevice.Error), ..e])
strips! = |device, surface| {
	tiles = Render.tiles!(Gpu.on(device), Surface(surface), Samples.tile_pixels(surface)).map_err(gpu_error)?
	sums = Sampler.sums!(Gpu.on(device), Surface(surface), Samples.strip_pixels(surface)).map_err(gpu_error)?
	Ok((tiles, sums))
}

strips_fit : Explorer.Model, GpuDevice.Surface -> Bool
strips_fit = |m, surface|
	match (m.tiles, m.sums) {
		(Some(tiles), Some(sums)) => Sampler.fits({ height: surface.height, width: surface.width }, tiles, sums)
		_ => Bool.False
	}

# The buffers of `Model.room` when no picture is in them.
unused : Explorer.Model -> List(U64)
unused = |m|
	match m.room {
		None => []
		Some(r) => {
			ids = room_ids(r)
			match m.picture {
				Some(p) if ids.contains(p.room.now.id) => []
				_ => ids
			}
		}
	}

expect Explorer.anchor({ height: 200, width: 300, x: 150, y: 100 }) == { x: 0, y: 0 } and Explorer.anchor({ height: 200, width: 300, x: 350, y: 0 }) == { x: 1, y: 0.5 }

# At 1.5 device pixels a CSS px, a drag of 1 px moves the view by 2 pixels and leaves a part.
expect {
	local = |x| { height: 100, width: 100, x, y: 0 }
	size = { height: 150, width: 150 }
	match Explorer.dragged(Camera.home, size, { x: 0, y: 0 }, local(1)) {
		Moved({ at, view }) => (at.x - 4.0 / 3.0).abs() < 1.0e-9 and at.y == 0 and view.re == Camera.pan(Camera.home, 150, 2, 0).re
		Still => Bool.False
	}
}

expect Explorer.dragged(Camera.home, { height: 100, width: 100 }, { x: 5, y: 5 }, { height: 100, width: 100, x: 5.4, y: 4.7 }) == Still

# A frame of motion counts as a move; the inertia pans the view by whole pixels as a drag does,
# and a glide of a notch zooms by the square root of 2 in under a second of 60 frames.
expect {
	base = { ..Explorer.start, size: { height: 100, width: 200 } }
	flung = Explorer.moved_on({ ..base, fling: { rx: 0, ry: 0, vx: 1, vy: 0 } }, 16)
	var $m = { ..base, glide: -0.5 }
	var $frames = 0
	while $m.glide != 0 and $frames < 100 {
		$m = Explorer.moved_on($m, 16)
		$frames = $frames + 1
	}
	flung.moves == 1 and flung.view == Camera.pan(Camera.home, 100, 15, 0) and Camera.coasting(flung.fling)
		and (($m.view.span.to_f64() / Camera.home.span.to_f64()) - 0.7071067811865).abs() < 1.0e-5 and $frames > 30 and $frames < 60
}

# A short piece says little, so the next one is 4 times as long at most; a long one is cut.
expect Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 20_000_000, took: 0 }) == 80_000_000 and Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 80_000_000, took: 24 }) == 20_000_000 and Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 150_000_000, took: 1 }) == 600_000_000 and Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 4_294_967_295, took: 0 }) == 1_000_000_000

# A short piece is followed by one of 4 times the turns, a long one by a shorter one; and one that
# took as long as a smaller one before it says that the GPU waits, not works.
expect Explorer.next_turns(8, { chunk: 0, took: 0 }, { chunk: 100, took: 1 }) == 400 and Explorer.next_turns(4, { chunk: 100, took: 2 }, { chunk: 400, took: 8 }) == 200
expect Explorer.next_turns(3, { chunk: 100, took: 3 }, { chunk: 100, took: 3 }) == 400 and Explorer.next_turns(3, { chunk: 100, took: 5 }, { chunk: 100, took: 5 }) == 60

# A glide of two notches ends on the lattice, on the pixels of the level 1 step out; one notch ends
# between the steps, where the view is left as it is.
expect {
	size = { height: 100, width: 200 }
	base = { ..Explorer.start, cursor: { x: 0.31, y: 0.17 }, size }
	area = Explorer.area(base)
	lattice = Levels.lattice(area)
	run = |glide| {
		var $m = { ..base, glide, lattice: Some({ lattice, span: base.view.span }) }
		var $frames = 0
		while $m.glide != 0 and $frames < 200 {
			$m = Explorer.moved_on($m, 13)
			$frames = $frames + 1
		}
		$m
	}
	(two, one) = (run(1), run(0.5))
	free = Explorer.zoomed(base.view, size, 2, base.cursor)
	near = Camera.offset(free, two.view, Camera.step(free, 100))
	Levels.aligned(lattice, Explorer.area(two)) and two.view.span == base.view.span.times_pow2(1) and near.x.abs() < 1.5 and near.y.abs() < 1.5
		and !Levels.aligned(lattice, Explorer.area(one)) and run(-1).view.span == base.view.span.times_pow2(-1)
}

# The view of a deep zoom survives `keep` with every bit.
expect {
	m = { ..Explorer.start, view: Explorer.deep }
	text = (Explorer.keep.save)(m) ?? ""
	match (Explorer.keep.load)(text, Explorer.start) {
		Ok(back) => back.view == Explorer.deep
		Err(_) => Bool.False
	}
}
