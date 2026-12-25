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
import mandelbrot.Orbit
import mandelbrot.Render

## The model and the tasks of the explorer. Only `core` and `mandelbrot`: the web app and the
## Blitz app use it with the same page.
##
## While the view moves, `live!` draws every frame from what there is: the kept picture at its new
## place and the last sketch, a coarse picture of more than the view, the finer one on top. Beside
## it `fill!` draws the sketches in short pieces, in the time that the frames leave, so no frame
## waits for one and a new part may be empty for some frames. A wheel turn is a glide: the view
## goes there over some frames. A drag that is let go while it moves goes on for a while
## (inertia); a new input stops both. When the view rests, `render!` goes on from the kept picture: the
## pixels on the same points keep their state, and the reference orbit stays while it serves the
## view. Its passes are short, as a new gesture waits for the one that runs.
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

		## The surface, the pixel step, the view center and the limit of the picture.
		shot : Str,
	}

	Room : Render.Room(GpuDevice.Buffer)

	## The buffers of the sketches.
	Pad : Render.Pad(GpuDevice.Buffer)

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

		## The inertia of the last drag.
		fling : Camera.Fling,
		frame : Explorer.Frame,

		## The glide that is left: the zoom to go, in powers of 2 (above 0 is out).
		glide : F64,

		## A pixel of a sketch stands for `grain` by `grain` pixels of the surface, as the time of
		## the last one asks for.
		grain : U32,
		message : Str,

		## The changes of the view so far.
		moves : U64,

		## Not in a browser: the words for a GPU that is missing say so.
		native : Bool,

		## The reference orbits so far.
		orbits : U64,
		pad : [None, Some(Explorer.Pad)],

		## The work of the first piece of a sketch, in turns of a pixel in F32 (a turn of
		## `Math.perturb` counts as 3): about `share` ms on this GPU.
		piece : U32,

		## The picture without the light, glow and damping of the full look (`Render.Look`).
		plain : Bool,
		picture : [None, Some(Explorer.Picture)],
		reference : [None, Some(Camera.Reference)],

		## The newest buffers, big enough for the surface.
		room : [None, Some(Explorer.Room)],
		size : Explorer.Size,

		## The last sketch, in the buffers of `pad`.
		sketch : [None, Some(Explorer.Picture)],

		## The ms that a sketch may take in a frame, with its wait for the GPU: half of the frame,
		## or less when other programs keep the GPU busy.
		share : U64,

		## The frames so far that had time for a sketch.
		ticket : U64,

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
		fling: Camera.still,
		frame: { anchor: "", kept: "", limit: 0, method: "", ms: 0, orbit: "", orbit_ms: 0, passes: Render.no_times, shot: "" },
		glide: 0,
		grain: 8,
		message: "starting",
		moves: 0,
		native: Bool.False,
		orbits: 0,
		pad: None,
		piece: 20_000_000,
		plain: Bool.False,
		picture: None,
		reference: None,
		room: None,
		size: { height: 1, width: 1 },
		share: 3,
		sketch: None,
		ticket: 0,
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
	## about the pointer, and of the inertia.
	moved_on : Explorer.Model, F64 -> Explorer.Model
	moved_on = |m, ms| {
		next =
			if m.glide == 0 {
				m
			} else {
				step = Camera.glided(m.glide, ms.max(1))
				{ ..m, glide: step.left, view: Explorer.zoomed(m.view, m.size, (2.0.F64).pow(step.go), m.cursor) }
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

	## The grain of the finest sketch.
	finest : U32
	finest = 4

	## The width or height of a sketch for `n` pixels of the surface: a quarter more at each side.
	wide : U32 -> U32
	wide = |n| n + n // 2

	## What the view shows on the surface.
	area : Explorer.Model -> Orbit.View
	area = |m| {
		pixel = Camera.step(m.view, m.size.height)
		{ center_im: m.view.im, center_re: m.view.re, limit: Camera.limit(pixel), scale: pixel }
	}

	## A new sketch would show more of the view, or show it finer: neither picture has all of it
	## with pixels up to twice the grain.
	rough : Explorer.Model -> Bool
	rough = |m| {
		seen = Explorer.area(m)
		(width, height) = (m.size.width, m.size.height)
		good = |layer|
			match layer {
				Some(p) => {
					place = Render.locate(p, seen, width, height)
					Render.overlap(p, place, width, height) > 0.999 and Render.grain(place) < m.grain.to_f64() * 2
				}
				None => Bool.False
			}
		!good(m.picture) and !good(m.sketch)
	}

	## The next `piece` of `ms` after the one `last`, which came after `before`: at most 4 times
	## the work, as the clock is too coarse for a short one.
	next_piece : U64, { chunk : U32, took : U64 }, { chunk : U32, took : U64 } -> U32
	next_piece = |ms, before, last| Render.next_chunk(before, last, ms, 2_000_000).min(last.chunk * 4).min(200_000_000)

	## The next `grain` after a sketch that took `ms`: finer when there is time, coarser when it
	## is long on its way; 16 only for a slow GPU, as a short wait may be for the work of another program.
	regrained : U32, U64 -> U32
	regrained = |grain, ms|
		if ms > 10 {
			(grain * 2).min(if (ms > 30) 16 else grain.max(8))
		} else if ms < 4 {
			(grain // 2).max(Explorer.finest)
		} else {
			grain
		}

	## The render task, under `ctx.latest!("render", ...)`: a new view cancels it, with its job
	## and its GPU work. What it has drawn stays in `Model.picture`.
	render! : Io(Explorer.Model) => Try({}, [Canceled])
	render! = |io| told!(io, draw!(io))

	## The task of a gesture, under `ctx.first!("live", ...)`: the view as it is now, frame after
	## frame until it rests, then `render!`.
	live! : Io(Explorer.Model) => Try({}, [Canceled])
	live! = |io| told!(io, follow!(io))

	## The sketches for `live!`, under `ctx.first!("fill", ...)`. `render!` ends it.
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

draw! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), Job(Worker.Error)])
draw! = |io| {
	start = io.now!()
	device = GpuDevice.open!(io).map_err(gpu_error)?
	surface = device.surface!("fractal").map_err(gpu_error)?
	(width, height) = (surface.width, surface.height)
	# `watch!` makes the buffers: it is never canceled, so none is lost between here and the model.
	room = io.when!(
		|m| match m.room {
			Some(r) if r.capacity >= width * height => Ok(r)
			_ => Err({})
		},
	)?
	# This task shows the view from here on. No wait before the reads, so they are of one moment.
	io.cancel!("live")
	io.cancel!("fill")
	io.cancel!("orbit")
	# A render is of a view at rest: no motion is left over for the next gesture.
	io.write!(|m| { ..m, drawn: m.moves, fling: Camera.still, glide: 0, message: "drawing" })
	view = io.read!(|m| m.view)
	look = io.read!(Explorer.look)
	old = io.read!(|m| m.picture)
	gpu = Gpu.on(device)
	target = { surface, width, height }
	pixel = Camera.step(view, height)
	limit = Camera.limit(pixel)
	method = Camera.method(pixel)
	area = { center_im: view.im, center_re: view.re, limit, scale: pixel }
	# The new view at once, also before a long orbit job: what there is of it.
	show! = || {
		m = io.read!(|now| now)
		match Render.scene(m.picture, m.sketch, area, width, height) {
			Some(scene) => {
				params = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(scene, area, width, height, Explorer.look(m)))?
				Render.show!(gpu, target, scene, params)
			}
			None => Ok({})
		}
	}
	rough = io.read!(Explorer.rough)
	if rough {
		show!().map_err(gpu_error)?
	}
	found = reference!(io, view, surface, method)?
	(anchor, { orbit, plain, series, table }) =
		match found {
			Some(r) => ({ im: r.im, re: r.re }, { orbit: r.orbit, plain: r.plain, series: r.series, table: if (method == Bla) r.table else [] })
			None => (counted_from(old, view, pixel), { orbit: [], plain: [], series: [], table: [] })
		}
	if rough {
		pad = io.when!(
			|m| match m.pad {
				Some(r) if r.one.capacity >= sketch_pixels(width, height) => Ok(r)
				_ => Err({})
			},
		)?
		outline!(io, gpu, pad)?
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
	(picture, kept) =
		match old {
			Some(p) => {
				covered = Render.covered(p, Render.locate(p, area, width, height), width, height)
				# The same buffers while they are big enough.
				own = if (p.room.capacity == room.capacity) p.room else room
				next = { ..blank, room: own }
				seen = Render.scene(Some(p), io.read!(|m| m.sketch), area, width, height)
				moved = Render.move!(gpu, p, seen, next, look).map_err(gpu_error)?
				gone = if (p.room.capacity == room.capacity) [] else room_ids(p.room)
				io.write!(|m| { ..m, picture: Some(moved), trash: m.trash.concat(gone) })
				(moved, kept_text(Render.reuse(p, next), covered, Render.locate(p, area, width, height)))
			}
			None => {
				# The sketch under the new picture. There is no old one, so it has nothing to give.
				seen = Render.scene(None, io.read!(|m| m.sketch), area, width, height)
				moved = Render.move!(gpu, blank, seen, blank, look).map_err(gpu_error)?
				io.write!(|m| { ..m, picture: Some(moved) })
				(moved, "nothing kept")
			}
		}
	for id in io.read!(|m| m.trash) {
		gpu.free!(id)
	}
	name = match method {
		Direct => "F32"
		Perturb => "perturbation"
		Bla => "perturbation with the approximation table"
	}
	digits = view.re.precision() * 19
	shot = "${width.to_str()} ${height.to_str()} ${view.re.to_str_digits(digits)} ${view.im.to_str_digits(digits)} ${pixel.m.to_bits().to_str()} ${pixel.e.to_str()} ${limit.to_str()} ${if (method == Direct) "direct" else "perturb"}${if (look == Full) " full" else ""}"
	anchor_digits = anchor.re.precision() * 19
	anchor_text = "${anchor.re.to_str_digits(anchor_digits)} ${anchor.im.to_str_digits(anchor_digits)}"
	io.write!(|m| { ..m, trash: [], message: "drawing", frame: { ..m.frame, anchor: anchor_text, kept, limit, method: name, ms: 0, passes: Render.no_times, shot } })
	since! = || (io.now!() - start).to_u64_wrap()
	keep! = |p, times| {
		ms = since!()
		io.write!(|m| { ..m, frame: { ..m.frame, ms, passes: times }, picture: Some(p) })
	}
	done = Render.refine!(gpu, target, picture, { look, orbit, pace: Paced({ ms: 30, now!: || io.now!().to_u64_wrap(), show: 80 }), plain, series, table }, keep!).map_err(gpu_error)?
	ms = since!()
	io.write!(|m| { ..m, frame: { ..m.frame, ms, passes: done.times }, message: "done" })
	Ok({})
}

pad_ids : [None, Some(Explorer.Pad)] -> List(U64)
pad_ids = |pad|
	match pad {
		Some(p) => room_ids(p.one).concat(room_ids(p.two)).append(p.blank.id)
		None => []
	}

room_ids : Explorer.Room -> List(U64)
room_ids = |r| [r.next.id, r.now.id, r.spare.id, r.under.id]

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

# The pixels of the finest sketch of a surface, with its margin.
sketch_pixels : U32, U32 -> U32
sketch_pixels = |width, height| {
	size = Render.sketch_size(Explorer.wide(width), Explorer.wide(height), Explorer.finest)
	size.width * size.height
}

# What the step kernel reads for the sketches, and what it was made from.
Sources : { made : { deep : Bool, kind : [Direct, Perturb], orbits : U64, table : Bool }, sources : Render.Sources(GpuDevice.Buffer, Gpu.Pipeline) }

# A sketch to draw: the picture in the free room of the pad, and its orbit.
Plan : { bytes : Render.Bytes, picture : Explorer.Picture }

# The sketch of `width` by `height` pixels of the surface about the view of now, a pixel for
# `grain` by `grain` of them, when the kept
# orbit is good enough for one.
plan : Explorer.Model, Explorer.Pad, U32, { height : U32, width : U32 } -> [None, Some(Plan)]
plan = |m, pad, grain, area| {
	size = Render.sketch_size(area.width, area.height, grain)
	pixel = Camera.step(m.view, m.size.height)
	scale = pixel.times(FloatExp.from_f64(grain.to_f64()))
	method = Camera.method(scale)
	found =
		if method == Direct {
			Some({ anchor: { im: m.view.im, re: m.view.re }, limit: Camera.limit(pixel), orbit: [], plain: [], series: [], table: [] })
		} else {
			match m.reference {
				None => None
				Some(r) =>
					match Camera.serves(r, m.view, area.width, area.height) {
						Some(good) => Some({ anchor: { im: r.im, re: r.re }, limit: good.limit, orbit: r.orbit, plain: r.plain, series: r.series, table: if (method == Bla and good.table) r.table else [] })
						None => None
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
					height: size.height,
					kind: if (method == Direct) Direct else Perturb,
					offset: Camera.grid_offset(Camera.offset(use.anchor, m.view, scale), size.width, size.height),
					points: Orbit.count(use.orbit),
					room: match m.sketch {
						# Not the one on the screen.
						Some(p) if p.room.under.id == pad.one.under.id => pad.two
						_ => pad.one
					},
					view: { center_im: m.view.im, center_re: m.view.re, limit: use.limit, scale },
					width: size.width,
				},
			})
	}
}

# The sources of `p`: those of the last sketch while they serve.
sources_of! : Gpu(s), Plan, U64, [None, Some(Sources)] => Try(Sources, [Canceled, Gpu(GpuDevice.Error), ..e])
sources_of! = |gpu, p, orbits, last| {
	made = { deep: p.picture.view.scale.e < -60, kind: p.picture.kind, orbits, table: !p.bytes.table.is_empty() }
	match last {
		Some(k) if k.made == made => Ok(k)
		_ => Ok({ made, sources: Render.sources!(gpu, p.picture, p.bytes).map_err(gpu_error)? })
	}
}

# The sketch of a jump: all of it in one dispatch. It has no margin, so it can be finer.
outline! : Io(Explorer.Model), Gpu(s), Explorer.Pad => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
outline! = |io, gpu, pad| {
	m = io.read!(|now| now)
	match plan(m, pad, (m.grain * 2 + 2) // 3, m.size) {
		None => Ok({})
		Some(p) => {
			kept = sources_of!(gpu, p, m.orbits, None)?
			params = gpu.buffer!({ size: Render.sketch_params, usage: [Storage, CopyDst], owner: Task }).map_err(gpu_error)?
			gpu.write!(params, 0, Render.sketch_bytes(p.picture, kept.sources, p.picture.view.limit)).map_err(gpu_error)?
			start = io.now!()
			sketch = Render.sketch!(gpu, p.picture, pad, kept.sources, params, First).map_err(gpu_error)?
			took = (io.now!() - start).to_u64_wrap()
			io.write!(|n| { ..n, grain: Explorer.regrained(n.grain, took), sketch: Some(sketch) })
			Ok({})
		}
	}
}

# The sketches of a moving view, beside `follow!`, which never waits for them. A sketch is wider
# than the view, so that one is good for many frames, and is drawn in pieces: `Model.share` ms
# for each `Model.ticket`, which `follow!` gives when a frame is on its way and the GPU has time
# until the next one. It gets into the model when it is whole. `follow!` paints before it gives a
# ticket, so no piece writes into the sketch of a frame that is still to be painted.
fill_in! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
fill_in! = |io| {
	device = GpuDevice.open!(io).map_err(gpu_error)?
	gpu = Gpu.on(device)
	params = gpu.buffer!({ size: Render.sketch_params, usage: [Storage, CopyDst], owner: Task }).map_err(gpu_error)?
	ticket! = |last| io.when!(|m| if (m.ticket != last) Ok(m.ticket) else Err({}))
	var $ticket = io.read!(|m| m.ticket)
	var $sources = None
	var $first = { chunk: 0, took: 0 }
	while Bool.True {
		$ticket = ticket!($ticket)?
		m = io.read!(|now| now)
		found = match m.pad {
			Some(pad) if Explorer.rough(m) =>
				match plan(m, pad, m.grain, { height: Explorer.wide(m.size.height), width: Explorer.wide(m.size.width) }) {
					Some(p) => Some({ p, pad })
					None => None
				}
			_ => None
		}
		match found {
			None => {}
			Some({ p, pad }) => {
				kept = sources_of!(gpu, p, m.orbits, $sources)?
				$sources = Some(kept)
				cost = p.picture.width * p.picture.height * (if (kept.sources.deep) 3 else 1)
				var $picture = p.picture
				var $part = First
				var $left = p.picture.view.limit
				var $spent = 0
				var $slot = 0
				var $piece = io.read!(|n| n.piece)
				var $before = { chunk: 0, took: 0 }
				while $left > 0 {
					share = io.read!(|n| n.share)
					turns = ($piece // cost).max(8).min($left)
					gpu.write!(params, 0, Render.sketch_bytes($picture, kept.sources, turns)).map_err(gpu_error)?
					start = io.now!()
					$picture = Render.sketch!(gpu, $picture, pad, kept.sources, params, $part).map_err(gpu_error)?
					took = (io.now!() - start).to_u64_wrap()
					last = { chunk: $piece, took }
					if $part == First {
						# The later pieces cost less, as pixels finish: they say nothing of the next sketch.
						piece = Explorer.next_piece(share, $first, last)
						$first = last
						io.write!(|n| { ..n, piece })
					}
					$part = Next
					$left = $left - turns
					$spent = $spent + took
					$piece = Explorer.next_piece(share, $before, last)
					$before = last
					# A short piece leaves time for one more in this frame.
					$slot = $slot + took.max(1)
					if $left > 0 and $slot + took >= share {
						$ticket = ticket!($ticket)?
						$slot = 0
						if !io.read!(|n| near(n, $picture)) {
							# The view is far away by now.
							$left = 0
							$part = First
						}
					}
				}
				if $part == Next {
					(sketch, spent) = ($picture, $spent)
					io.write!(|n| { ..n, grain: Explorer.regrained(n.grain, spent), sketch: Some(sketch) })
				}
			}
		}
	}
}

# A picture shows a good part of the view of now.
near : Explorer.Model, Explorer.Picture -> Bool
near = |m, p| {
	area = Explorer.area(m)
	Render.overlap(p, Render.locate(p, area, m.size.width, m.size.height), m.size.width, m.size.height) > 0.4
}

# A new reference for the view of now, while the sketches go on with the old one.
extend! : Io(Explorer.Model) => Try({}, [Canceled])
extend! = |io| {
	m = io.read!(|now| now)
	table = Camera.method(Camera.step(m.view, m.size.height)) == Bla
	match asked!(io, m.view, m.size.width, m.size.height, table, m.reference) {
		Ok(made) => {
			io.write!(|n| { ..n, orbits: n.orbits + 1, reference: Some(made) })
			Ok({})
		}
		Err(Canceled) => Err(Canceled)
		# `render!` asks again and says what is wrong.
		Err(_) => Ok({})
	}
}

# One frame after the other, with the newest view: a step of the glide and of the inertia, one dispatch that shows
# the pictures there are, and a present. It waits for no other work: the coarse parts are those of
# `fill_in!`, and the render of the old view is canceled (`ctx.cancel!("render")`).
follow! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
follow! = |io| {
	device = GpuDevice.open!(io).map_err(gpu_error)?
	surface = device.surface!("fractal").map_err(gpu_error)?
	(width, height) = (surface.width, surface.height)
	gpu = Gpu.on(device)
	target = { surface, width, height }
	params = gpu.buffer!({ size: 96, usage: [Storage, CopyDst], owner: Task }).map_err(gpu_error)?
	say!(io, "moving")
	io.first!("fill", Explorer.fill!)
	var $seen = 0
	var $sketch = 0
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
		rough = Explorer.rough(m)
		if m.moves == $seen and m.drag == Idle {
			# No wait up to the end of the task, so no gesture comes in between.
			io.latest!("render", Explorer.settle!)
			return Ok({})
		}
		if m.moves == $seen and sketch_id(m) == $sketch and !rough {
			# The hand rests with the button down, and there is nothing to fill in.
			seen = $seen
			io.when!(|n| if (n.moves != seen or n.drag == Idle or n.glide != 0) Ok({}) else Err({}))?
			$time = io.now!() - 16
		} else {
			$seen = m.moves
			$sketch = sketch_id(m)
			area = Explorer.area(m)
			method = Camera.method(area.scale)
			if rough and method != Direct {
				wanted = match m.reference {
					Some(r) => Camera.wants(r, m.view, width, height, method == Bla)
					None => Bool.True
				}
				if wanted {
					io.first!("orbit", extend!)
				}
			}
			match Render.scene(m.picture, m.sketch, area, width, height) {
				Some(scene) => {
					gpu.write!(params, 0, Render.scene_bytes(scene, area, width, height, Explorer.look(m))).map_err(gpu_error)?
					start = io.now!()
					Render.paint!(gpu, target, scene, params).map_err(gpu_error)?
					# A long wait: the GPU is busy, so the sketch gets a part of the frames only.
					quiet = io.now!() - start <= 6
					$held = if (quiet) 3 else $held + 1
					$share = if (quiet) (between // 2).max(3).min(8) else 3
				}
				# Nothing of this view yet.
				None => {
					$held = 3
				}
			}
			if rough and $held >= 3 {
				$held = 0
				# The present goes to the GPU before the task that waits for this wakes up.
				share = $share
				io.write!(|n| { ..n, share, ticket: n.ticket + 1 })
			}
			gpu.frame!(surface).map_err(gpu_error)?
		}
	}
}

# Another number for each new sketch: they take turns in the rooms of the pad.
sketch_id : Explorer.Model -> U64
sketch_id = |m|
	match m.sketch {
		Some(p) => p.room.under.id
		None => 0
	}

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
			pad = Render.pad!(Gpu.on(device), Surface(surface), sketch_pixels(surface.width, surface.height)).map_err(gpu_error)?
			io.write!(|m| { ..m, room: Some(room), pad: Some(pad), sketch: None, trash: m.trash.concat(unused(m)).concat(pad_ids(m.pad)) })
		}
		io.write!(|m| { ..m, size: { height: surface.height, width: surface.width } })
		io.latest!("render", Explorer.render!)
		$surface = device.resized!(surface).map_err(gpu_error)?
	}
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

expect Explorer.regrained(8, 2) == 4 and Explorer.regrained(4, 2) == 4 and Explorer.regrained(8, 7) == 8 and Explorer.regrained(4, 20) == 8 and Explorer.regrained(8, 20) == 8 and Explorer.regrained(8, 40) == 16 and Explorer.regrained(16, 40) == 16

# A short piece says little, so the next one is 4 times as long at most; a long one is cut.
expect Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 20_000_000, took: 0 }) == 80_000_000 and Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 80_000_000, took: 24 }) == 20_000_000 and Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 150_000_000, took: 1 }) == 200_000_000

# With no picture there is all to fill in.
expect Explorer.rough({ ..Explorer.start, size: { height: 100, width: 200 } }) and Explorer.wide(100) == 150

# The view of a deep zoom survives `keep` with every bit.
expect {
	m = { ..Explorer.start, view: Explorer.deep }
	text = (Explorer.keep.save)(m) ?? ""
	match (Explorer.keep.load)(text, Explorer.start) {
		Ok(back) => back.view == Explorer.deep
		Err(_) => Bool.False
	}
}
