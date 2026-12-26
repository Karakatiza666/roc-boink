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
import mandelbrot.Check
import mandelbrot.Levels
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
## one has its step. On the way in the levels are drawn for the view at its end, coarse first, so the
## picture gets sharper from the first frames on and not only when the view rests. A drag that is let go while it moves goes on for a while (inertia); a new
## input stops both. When the view rests, `render!` goes on from the kept picture and the level
## there: the pixels on the same points keep what is known of them, and the reference orbit stays
## while it serves the view. Its passes are short, as a new gesture waits for those that are on their way.
## Then it goes on past the limit of the depth while that frees pixels (`Rest`), and draws the next
## level out, so that a zoom out starts with one. Last, `rest!` smooths the picture at the limit
## that it reached: more samples of each pixel that is not flat (`Sampler`), in pieces too. At the
## end three rows of it are solved again with no table and no series (`Check`): where they are
## wrong, the orbit does without those, and the view is drawn anew.
Explorer :: [].{

	## What the last render did, for the status lines.
	Frame : {
		## The center of the reference orbit (or the point that the F32 kernel counts from).
		anchor : Str,

		## What the check of the resting picture found (`Check`), empty before it and for a picture
		## that skips nothing.
		checked : Str,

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
		## When the last frame began, the ms from one to the next, and how many ms into the next one a piece may run: what
		## that has beside its colours.
		began : { at : F64, period : U64, spare : U64 },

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

		## The ms from a short dispatch to its answer: the way there and back, which is no work of the GPU.
		lag : U64,

		lattice : [None, Some(Explorer.Lattice)],

		## The ms of the shortest colours on this surface.
		least : U64,

		## The levels that are drawn, in the buffers of `slots`.
		levels : List(Levels.Level),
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

		## The tile that is being drawn, and its place in its level: a frame shows its finished pixels.
		partial : [None, Some({ level : Levels.Level, picture : Explorer.Picture })],

		## A piece of `fill!` is on its way to the GPU and back.
		piecing : Bool,

		## `moves` when `fill!` had no more to draw.
		planned : U64,
		picture : [None, Some(Explorer.Picture)],
		reference : [None, Some(Camera.Reference)],

		## The newest buffers, big enough for the surface.
		room : [None, Some(Explorer.Room)],
		size : Explorer.Size,

		## The ms that a tile may take in a frame: half of the frame, or a quarter when the colours take long.
		share : U64,
		slots : [None, Some(Explorer.Slots)],
		sums : [None, Some(Explorer.Sums)],

		## The last `ticket` that `fill!` has used.
		taken : U64,

		## The frames so far that had time for a tile.
		ticket : U64,
		tiles : [None, Some(Explorer.Tiles)],

		## The last samples of the drag, for its inertia (`Camera.released`).
		trail : List(Camera.Sample),

		## Handles that no picture uses any more: the next render frees them.
		trash : List(U64),

		## The center of a reference orbit whose table and series a check found wrong: with it,
		## every iteration runs.
		unsound : [None, Some({ im : BigFloat, re : BigFloat })],

		view : Camera.View,

		## How much longer than `least` the last colours with no piece before them took: the wait for a busy CPU, or
		## for other programs on the GPU. A piece waits as long, and that is no work of it either.
		wait : U64,

		## Every pixel of `picture` has been finished once, up to the limit of its depth at least. Before that the layer
		## under it has coarse pixels of other levels, which a frame may show, but which are not its own.
		whole : Bool,
	}

	start : Explorer.Model
	start = {
		began: { at: 0, period: 17, spare: 0 },
		cursor: { x: 0, y: 0 },
		drag: Idle,
		drawn: 0,
		drawing: Bool.False,
		filled: 0,
		flat: Bool.False,
		fling: Camera.still,
		frame: { anchor: "", checked: "", kept: "", limit: 0, method: "", ms: 0, orbit: "", orbit_ms: 0, passes: Render.no_times, samples: { shown: 1, wanted: 1 }, shot: "" },
		glide: 0,
		lag: 0,
		lattice: None,
		least: 1000,
		levels: [],
		message: "starting",
		moves: 0,
		native: Bool.False,
		octave_ms: 100,
		orbits: 0,
		piece: 20_000_000,
		partial: None,
		piecing: Bool.False,
		plain: Bool.False,
		planned: 0,
		picture: None,
		reference: None,
		room: None,
		size: { height: 1, width: 1 },
		share: 4,
		slots: None,
		sums: None,
		taken: 0,
		ticket: 0,
		tiles: None,
		trail: [],
		trash: [],
		unsound: None,
		view: Camera.home,
		wait: 0,
		whole: Bool.False,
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

	## Where the time of the picture went, for the status lines: the orbit job, then the GPU time
	## of the passes by kind of work, the presents, and the rest.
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

	## The next work for the levels, with `share` ms of each frame of 60 a second. A zoom in has no such bound: its work
	## goes from coarse to fine, so a slow GPU gets less far, and a GPU with nothing to do would only make the view wait.
	work : Explorer.Model -> Levels.Work
	work = |m| {
		speed = Explorer.motion(m)
		match (m.lattice, m.slots) {
			(Some({ lattice, .. }), Some(slots)) => Levels.next(lattice, Explorer.planned(m), Explorer.screen(m), speed, { ms: if (speed.octaves < 0) 1.0e9 else m.share.to_f64() * 60, octave_ms: m.octave_ms, slots: slots.all.len().to_u32_wrap() })
			_ => Nothing
		}
	}

	## The view that the glide ends on, for which a zoom in draws.
	ahead : Explorer.Model -> Camera.View
	ahead = |m| if (m.glide < 0) Explorer.zoomed(m.view, m.size, (2.0.F64).pow(m.glide), m.cursor) else m.view

	## Whether a frame that took `paint` ms for its colours leaves the levels their time: also on a large surface, whose
	## colours take 5 to 10 ms on a GPU that does nothing else. Else other programs have the GPU, or the CPU.
	quiet : U64 -> Bool
	quiet = |paint| paint <= 13

	## The least time that a piece gets in each frame, in ms, however late the frame is: with less, or only in some
	## frames, a busy machine would show no finer pixel until the view rests.
	least_piece : U64
	least_piece = 4

	## The work in a piece whose answer came after `passed` ms: without the way there and back (`Model.lag`) and the wait
	## of now (`Model.wait`), of which at most half is believed, as too much makes the next piece far too long. A piece
	## that is measured with its wait gets shorter and shorter on a busy machine, and its tile never ends.
	worked : U64, U64, U64 -> U64
	worked = |passed, lag, wait| {
		took = passed.minus_wrap(lag.min(passed))
		took - wait.min(took // 2)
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

	## The levels for the planner: the kept picture counts when its pixels are on the lattice, and all its own
	## (`Model.whole`): what the planner copies from it into a level is taken as finished pixels later (`Render.move!`).
	planned : Explorer.Model -> List(Levels.Level)
	planned = |m| {
		all = Explorer.shown(m)
		match m.lattice {
			Some({ lattice, .. }) => all.keep_if(|l| l.slot != Explorer.kept_slot or (m.whole and Levels.aligned(lattice, l.at)))
			None => m.levels
		}
	}

	kept_slot : U32
	kept_slot = 0xFFFF

	## The layers that a frame of the view of now colours from (`Levels.order`).
	layers : Explorer.Model -> List(Render.Layer(GpuDevice.Buffer))
	layers = |m| Levels.order(Explorer.shown(m), Explorer.screen(m)).fold([], |out, level| out.concat(layer_of(m, level)))

	## What a frame shows: those layers, and over them the finished pixels of the tile that is being drawn. Not where a
	## finer level is, as the tile would hide that.
	scene : Explorer.Model -> Render.Scene(GpuDevice.Buffer)
	scene = |m| {
		layers: Explorer.layers(m),
		main: match m.partial {
			Some(t) if Levels.finest_there(Explorer.shown(m), Explorer.screen(m), t.level) => Some(t.picture)
			_ => None
		},
	}

	## The next `piece` of `ms` after the one `last`, which came after `before`: at most 4 times
	## the work, as the clock is too coarse for a short one.
	next_piece : U64, { chunk : U32, took : U64 }, { chunk : U32, took : U64 } -> U32
	next_piece = |ms, before, last| {
		# 16 times this is still a `U32`.
		chunk = last.chunk.min(250_000_000)
		Render.next_chunk(before, { ..last, chunk }, ms, 2_000_000).min(chunk * 4)
	}

	## The turns of the next piece of a tile, of about `ms`, after one of `last.chunk` turns. The clock
	## counts whole ms, so a piece of `took` may have taken one more: `ms` times as many turns at most, and no more
	## than the pixels that are left can take in time. A piece that took too long: as `Render.next_chunk`.
	next_turns : U64, { chunk : U32, took : U64 }, { chunk : U32, took : U64 } -> U32
	next_turns = |ms, before, last|
		if last.took > ms {
			Render.next_chunk(before, last, ms, 8)
		} else {
			(last.chunk.to_u64() * ms // (last.took + 1)).min(4_000_000_000).to_u32_wrap().max(8)
		}

	## Of two pieces of a tile the one with the most turns a ms. `took` is all of the time to the answer but `Model.lag`, so it is never
	## less than the work was, and the turns of a tile only get cheaper as its pixels finish: the pieces after it can be as long.
	## Without this one late answer makes the next piece short, and a short one is mostly the fixed cost of a
	## dispatch (2 ms on a large tile), so it looks slow too: the pieces stay at a few turns, and the tile never ends.
	fastest : { chunk : U32, took : U64 }, { chunk : U32, took : U64 } -> { chunk : U32, took : U64 }
	fastest = |best, done| if (done.chunk.to_u64() * (best.took + 1) >= best.chunk.to_u64() * (done.took + 1)) done else best

	## `Model.piece` after a tile whose first piece says `first`: one late answer takes at most half of it.
	steady_piece : U32, U32 -> U32
	steady_piece = |was, first| first.max(was // 2).min(Explorer.most_first)

	## The ms of a piece that `Model.piece` and the turns of a tile stand for: about half a frame.
	slice : U64
	slice = 8

	## The ms that a piece can have at `now` and be done before the next frame, at most `Model.share`.
	left : Explorer.Model, F64 -> U64
	left = |m, now| {
		gone = (now - m.began.at).max(0).min(1000).to_u64_wrap() + m.lag
		all = m.began.period + m.began.spare
		all.minus_wrap(gone.min(all)).min(m.share)
	}

	## `Model.lag` after a `lay` of `took` ms: a step towards it, up to 2 ms. The rest is the work of the `lay`
	## and the wait for others. Too much here makes a piece of 7 ms look like one of 1, and the next one far too long.
	next_lag : U64, U64 -> U64
	next_lag = |lag, took| if (took > lag) (lag + 1).min(2) else if (took < lag) lag - 1 else lag

	## The most for the first piece of a tile: the pixels of another tile may all run on.
	most_first : U32
	most_first = 500_000_000

	## The render task, under `ctx.latest!("render", ...)`: a new view cancels it, with its job
	## and its GPU work. What it has drawn stays in `Model.picture`.
	render! : Io(Explorer.Model) => Try({}, [Canceled])
	render! = |io| told!(io, draw!(io))

	## The task of a gesture, under `ctx.first!("live", ...)`: the view as it is now, frame after
	## frame until it rests, then `render!`.
	live! : Io(Explorer.Model) => Try({}, [Canceled])
	live! = |io| told!(io, follow!(io))

	## What is in the surface goes to the canvas, under `ctx.first!("present", ...)`.
	present! : Io(Explorer.Model) => Try({}, [Canceled])
	present! = |io| told!(io, present_now!(io))

	## The levels for `live!`, under `ctx.first!("fill", ...)`. `render!` ends it.
	fill! : Io(Explorer.Model) => Try({}, [Canceled])
	fill! = |io| told!(io, fill_in!(io))

	## `render!` when the glide and the inertia are over, unless the wheel turns again soon: a notch should not find
	## the GPU at work on the picture of the one before. A view that is still coarse does not wait for that.
	settle! : Io(Explorer.Model) => Try({}, [Canceled])
	settle! = |io| {
		if io.read!(|m| Levels.covers(Explorer.shown(m), Explorer.screen(m), 2)) {
			io.sleep!(100)?
		}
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
			{ ..m, drawn: m.moves, drawing: Bool.False, fling: Camera.still, glide: 0, lattice, levels, message: "drawing" }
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
		scene = Explorer.scene(m)
		if scene.layers.is_empty() {
			return Ok({})
		}
		params = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(scene, Explorer.lit(m, area), width, height, Explorer.look(m)))?
		Render.paint!(gpu, target, scene, params)?
		# The rest does not wait for the frame.
		io.first!("present", Explorer.present!)
		Ok({})
	}
	rough = io.read!(|m| !Levels.covers(Explorer.shown(m), Explorer.screen(m), 4))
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
	used = trusted(io.read!(|m| m), bytes_of(found, method), anchor)
	{ orbit, plain, series, table } = used
	painter = painter!(gpu)?
	if rough {
		# A coarse cover first, all of it before the picture.
		cover = |m|
			match (m.lattice, m.slots) {
				(Some(l), Some(slots)) if !Levels.covers(Explorer.shown(m), Explorer.screen(m), 16) => Levels.cover(l.lattice, Explorer.planned(m), Explorer.screen(m), slots.all.len().to_u32_wrap())
				_ => Nothing
			}
		_ = levels!(io, gpu, painter, None, cover, || Ok(Explorer.slice))?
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
	seen = Explorer.scene(known)
	# The level with the pixels of this view, else the one a step out, which has a quarter of them.
	level = level_for(known, area)
	spare = match known.slots {
		Some(slots) => slots.spare
		None => return Ok({})
	}
	(from, first) = match old {
		Some(p) => (p, Bool.False)
		# Named as the other kernel, so that no state goes over (`Render.reuse`): after a failed
		# check the room still holds the states of the wrong picture.
		None => ({ ..blank, kind: if (method == Direct) Perturb else Direct }, Bool.True)
	}
	# The same buffers while they are big enough.
	own = if (from.room.capacity == room.capacity) from.room else room
	next = { ..blank, room: own }
	moved = Render.move!(gpu, from, seen, level, next, spare).map_err(gpu_error)?
	gone = if (from.room.capacity == room.capacity) [] else room_ids(from.room)
	io.write!(|n| { ..n, flat: Bool.False, partial: None, picture: Some(moved.picture), slots: with_spare(n.slots, moved.spare), trash: n.trash.concat(gone), whole: Bool.False })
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
	# What a check found wrong for this orbit is not used.
	said = if (method != Direct and distrusted(io.read!(|m| m), anchor)) "perturbation, no skips: a check found them wrong" else name
	digits = view.re.precision() * 19
	shot_of = |at| "${width.to_str()} ${height.to_str()} ${view.re.to_str_digits(digits)} ${view.im.to_str_digits(digits)} ${pixel.m.to_bits().to_str()} ${pixel.e.to_str()} ${at.to_str()} ${if (method == Direct) "direct" else "perturb"}${if (look == Full) " full" else ""}"
	shot = shot_of(limit)
	anchor_digits = anchor.re.precision() * 19
	anchor_text = "${anchor.re.to_str_digits(anchor_digits)} ${anchor.im.to_str_digits(anchor_digits)}"
	io.write!(|m| { ..m, trash: [], message: "drawing", frame: { ..m.frame, anchor: anchor_text, checked: "", kept, limit, method: said, ms: 0, passes: Render.no_times, samples: { shown: 1, wanted: if (look == Full) Samples.most else 1 }, shot } })
	since! = || (io.now!() - start).to_u64_wrap()
	# `Model.piece` is for `Explorer.slice` ms, less than a third of a pass.
	turns = io.read!(|m| m.piece).min(Explorer.most_first) * 3
	keep! = |p, times| {
		ms = since!()
		io.write!(|m| { ..m, frame: { ..m.frame, ms, passes: times }, picture: Some(p) })
	}
	# Two passes can be on their way, so a drag may wait for both. Not shorter: at 3784 by 1512
	# the states alone take more than 10 ms to read and write.
	done = Render.refine!(gpu, target, picture, { look, orbit, pace: Paced({ ms: 30, now!: || io.now!().to_u64_wrap(), show: 80, turns }), plain, series, table }, keep!).map_err(gpu_error)?
	# (A round after this resumes only pixels that are inside up to the limit of now.)
	io.write!(|n| { ..n, picture: Some(done.picture), whole: Bool.True })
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
				longer = long_enough!(io, view, surface, method, have, wanted)?
				Ok(trusted(io.read!(|n| n), bytes_of(Some(longer), method), anchor))
			}
		}
	raised! = |p, free, times| {
		ms = since!()
		io.write!(|m| { ..m, flat: Bool.False, picture: Some(p), slots: with_spare(m.slots, free), frame: { ..m.frame, limit: p.view.limit, ms, passes: times, shot: shot_of(p.view.limit) } })
	}
	deep = Rest.deepen!(gpu, target, done.picture, spare_now, { base, look, pace: Paced({ ms: 30, now!: || io.now!().to_u64_wrap(), show: 80, turns }), times: done.times }, bytes!, raised!).map_err(rest_error)?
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
	# With no skips a sample takes as long as the picture. After a long one there is none, and the
	# page says so now, not after the levels.
	alone = method != Direct and distrusted(n, anchor) and Samples.hopeless(deep.times.step, 1, 1)
	io.write!(
		|now| {
			samples = if (alone) { shown: 1, wanted: 1 } else now.frame.samples
			{ ..now, frame: { ..now.frame, ms, passes: deep.times, samples }, message: "done" }
		},
	)
	# The GPU has time now: the pipelines of other views, and the levels that the next gesture needs first.
	Render.warm!(gpu).map_err(gpu_error)?
	sources = levels!(io, gpu, painter, None, Explorer.work, || Ok(Explorer.slice))?
	# With the orbit of the limit that the rounds reached.
	bytes = bytes!(deep.picture.view.limit).map_err(rest_error)?
	if look == Full {
		if !alone {
			rest!(io, gpu, target, painter, bytes, sources)?
		}
	}
	if checked!(io, gpu, painter, bytes)? {
		# Without the skips now, so this one has no check.
		return draw!(io)
	}
	Ok({})
}

# Check the resting picture against three of its rows solved with nothing skipped (`Check`).
# `True` when it is wrong: then the model has no picture and no levels, and the orbit of the
# picture is `unsound`.
checked! : Io(Explorer.Model), Gpu(s), Painter, Render.Bytes => Try(Bool, [Canceled, Gpu(GpuDevice.Error), ..e])
checked! = |io, gpu, painter, bytes| {
	m = io.read!(|now| now)
	match (m.picture, m.tiles) {
		(Some(picture), Some(tiles)) if Check.skips(picture, bytes) => {
			place! = |params| {
				gpu.write!(painter.params, 0, params)?
				Ok(painter.params)
			}
			# As for a tile of a level; a row has no table.
			turns = m.piece // (picture.width * (if (picture.view.scale.e < -60) 3 else 1)).max(1)
			tally = Check.run!(gpu, picture, bytes, tiles, { ms: 8, now!: || io.now!().to_u64_wrap(), turns }, place!).map_err(gpu_error)?
			wrong = Check.wrong(tally)
			checked = "${tally.bad.to_str()} of ${tally.seen.to_str()} steady pixels differ"
			io.write!(
				|n| {
					told = { ..n, frame: { ..n.frame, checked } }
					if wrong {
						# The levels have outcomes of the same skips. The next picture takes the buffers of
						# this one: `Model.room` is the record from before its layers went round, and its
						# `under` is another layer's buffer now.
						room = match n.room {
							Some(r) if r.capacity == picture.room.capacity => Some(picture.room)
							other => other
						}
						{ ..told, flat: Bool.False, levels: [], picture: None, room, unsound: Some(picture.anchor) }
					} else {
						told
					}
				},
			)
			Ok(wrong)
		}
		_ => Ok(Bool.False)
	}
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

# `bytes` of the reference at `at`, without the table and the series when a check found them
# wrong for it.
trusted : Explorer.Model, Render.Bytes, { im : BigFloat, re : BigFloat } -> Render.Bytes
trusted = |m, bytes, at|
	if (distrusted(m, at)) { ..bytes, series: [], table: [] } else bytes

distrusted : Explorer.Model, { im : BigFloat, re : BigFloat } -> Bool
distrusted = |m, at|
	match m.unsound {
		Some(u) => u.im == at.im and u.re == at.re
		None => Bool.False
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
Sources : { made : { deep : Bool, kind : [Direct, Perturb], orbits : U64, series : Bool, table : Bool }, sources : Render.Sources(GpuDevice.Buffer, Gpu.Pipeline) }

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
						Some(good) if good.limit >= view.limit and (method != Bla or good.table or distrusted(m, { im: r.im, re: r.re })) => {
							use = trusted(m, bytes_of(Some(r), method), { im: r.im, re: r.re })
							Some({ anchor: { im: r.im, re: r.re }, orbit: use.orbit, plain: use.plain, series: use.series, table: use.table })
						}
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
	made = { deep: p.picture.view.scale.e < -60, kind: p.picture.kind, orbits, series: !p.bytes.series.is_empty(), table: !p.bytes.table.is_empty() }
	match last {
		Some(k) if k.made == made => Ok(k)
		_ => Ok({ made, sources: Render.sources!(gpu, p.picture, p.bytes).map_err(gpu_error)? })
	}
}

# What a task draws levels with: the parameters of its tiles.
Painter : { params : GpuDevice.Buffer }

painter! : Gpu(s) => Try(Painter, [Canceled, Gpu(GpuDevice.Error), ..e])
painter! = |gpu| Ok({ params: gpu.buffer!({ size: Render.step_params, usage: [Storage, CopyDst], owner: Task }).map_err(gpu_error)? })

# Draw levels as long as `next` has work that can be done now. `time!`: waits until the GPU has
# time for a piece, and says how many ms. The levels in the model change when a layer is whole; the
# buffer of the one before is the spare then, which is not written while `Model.drawing`, as that
# frame may read it.
levels! : Io(Explorer.Model), Gpu(s), Painter, [None, Some(Sources)], (Explorer.Model -> Levels.Work), (() => Try(U64, [Canceled])) => Try([None, Some(Sources)], [Canceled, Gpu(GpuDevice.Error), ..e])
levels! = |io, gpu, painter, last, next, time!| {
	var $sources = last
	var $going = Bool.True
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
									match tile!(io, gpu, painter, p.picture, { ..into, parts: [rect] }, use.sources, time!)? {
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
						_ = time!()?
						io.when!(|n| if (n.drawing) Err({}) else Ok({}))?
						start = io.now!()
						_ = Render.lay!(gpu, scene, into.at, { height: m.size.height, width: m.size.width }, slots.spare).map_err(gpu_error)?
						passed = (io.now!() - start).to_u64_wrap()
						io.write!(|n| { ..n, filled: n.filled + 1, lag: Explorer.next_lag(n.lag, passed), levels: Levels.put(n.levels, into), partial: None, slots: Some(Render.swapped(slots, into.slot)) })
					}
				}
		}
	}
	Ok($sources)
}

# All turns of a tile, each piece of the ms that `time!` gives. `None` when the view is far away
# before the end. A frame shows what is finished of it after each piece (`Model.partial`): a piece reads the states that
# a frame may read too, and writes the others.
tile! : Io(Explorer.Model), Gpu(s), Painter, Explorer.Picture, Levels.Level, Render.Sources(GpuDevice.Buffer, Gpu.Pipeline), (() => Try(U64, [Canceled])) => Try([None, Some(Explorer.Picture)], [Canceled, Gpu(GpuDevice.Error), ..e])
tile! = |io, gpu, painter, picture, level, sources, time!| {
	# The first piece writes over the states of the tile before.
	io.write!(|m| { ..m, partial: None })
	pixels = picture.width * picture.height
	cost = pixels * (if (sources.deep) 3 else 1)
	var $picture = picture
	var $part = First
	var $left = picture.view.limit
	var $spent = 0
	# The turns of a piece of `Explorer.slice` ms.
	var $turns = (io.read!(|m| m.piece) // cost.max(1)).max(8)
	var $before = { chunk: 0, took: 0 }
	var $best = { chunk: 0, took: 0 }
	while $left > 0 {
		ms = time!()?
		if !io.read!(|m| useful(m, picture.view.scale) and !late(m, picture.view.scale)) {
			io.write!(|m| { ..m, partial: None })
			return Ok(None)
		}
		turns = ($turns.to_u64() * ms // Explorer.slice).to_u32_wrap().max(8).min($left)
		gpu.write!(painter.params, 0, Render.step_bytes($picture, sources, turns, $part)).map_err(gpu_error)?
		start = io.now!()
		io.write!(|m| { ..m, piecing: Bool.True })
		$picture = Render.piece!(gpu, $picture, sources, painter.params).map_err(gpu_error)?
		done_now = $picture
		io.write!(|m| { ..m, partial: Some({ level, picture: done_now }), piecing: Bool.False })
		passed = (io.now!() - start).to_u64_wrap()
		took = io.read!(|m| Explorer.worked(passed, m.lag, m.wait))
		$best = Explorer.fastest($best, { chunk: turns, took: io.read!(|m| passed.minus_wrap(m.lag.min(passed))) })
		$left = $left - turns
		$spent = $spent + passed
		done = { chunk: turns, took }
		if $part == First {
			# The later pieces cost less, as pixels finish: they say nothing of the next tile.
			first = Explorer.next_piece(Explorer.slice, { chunk: 0, took: 0 }, { chunk: turns.times_wrap(cost), took })
			io.write!(|m| { ..m, piece: Explorer.steady_piece(m.piece, first) })
		}
		$part = Next
		$turns = Explorer.next_turns(Explorer.slice, $before, done).max(Explorer.next_turns(Explorer.slice, { chunk: 0, took: 0 }, $best))
		$before = done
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
	Ok(Some($picture))
}

# A level with this step is near the view of now.
useful : Explorer.Model, FloatExp -> Bool
useful = |m, scale| (scale.e - Camera.step(m.view, m.size.height).e).abs() <= 6

# A zoom in went on while a level with this step was drawn, and has nothing yet of where it goes now: a coarser tile
# of that is due first.
late : Explorer.Model, FloatExp -> Bool
late = |m, scale|
	m.glide < 0 and match Explorer.work(m) {
		Tile({ into, .. }) => into.at.scale.e > scale.e
		_ => Bool.False
	}

# The levels of a moving view, beside `follow!`, which never waits for more than the piece that runs. After each
# `Model.ticket`, which `follow!` gives when a frame is on its way, the pieces have the time up to the
# next frame.
fill_in! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
fill_in! = |io| {
	device = GpuDevice.open!(io).map_err(gpu_error)?
	gpu = Gpu.on(device)
	painter = painter!(gpu)?
	next! = || {
		ticket = io.when!(|m| if (m.ticket != m.taken) Ok(m.ticket) else Err({}))?
		io.write!(|m| { ..m, taken: ticket })
		Ok(Explorer.left(io.read!(|m| m), io.now!().to_f64()).max(Explorer.least_piece))
	}
	time! = || {
		m = io.read!(|now| now)
		left = Explorer.left(m, io.now!().to_f64())
		# Not behind the colours of a frame: their end is known only when the piece ends too.
		if (left >= 2 and !m.drawing) Ok(left) else next!()
	}
	var $sources = None
	while Bool.True {
		_ = next!()?
		$sources = levels!(io, gpu, painter, $sources, Explorer.work, time!)?
	}
}

present_now! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
present_now! = |io| {
	device = GpuDevice.open!(io).map_err(gpu_error)?
	surface = device.surface!("fractal").map_err(gpu_error)?
	Gpu.on(device).frame!(surface).map_err(gpu_error)
}

# A new reference for the view that the glide ends on, while the levels go on with the old one.
extend! : Io(Explorer.Model) => Try({}, [Canceled])
extend! = |io| {
	m = io.read!(|now| now)
	view = Explorer.ahead(m)
	table = Camera.method(Camera.step(view, m.size.height)) == Bla
	# One that a zoom in soon leaves (`lacks`) does not give its center.
	kept = match m.reference {
		Some(r) if beside(m, r) => Some(r)
		_ => None
	}
	match asked!(io, view, m.size.width, m.size.height, table, kept) {
		Ok(made) => {
			io.write!(|n| { ..n, orbits: n.orbits + 1, planned: 0, reference: Some(made) })
			Ok({})
		}
		Err(Canceled) => Err(Canceled)
		# `render!` asks again and says what is wrong.
		Err(_) => Ok({})
	}
}

# Whether the center of `r` serves a zoom in 2 octaves past the end of the glide too.
beside : Explorer.Model, Camera.Reference -> Bool
beside = |m, r| {
	view = if (m.glide < 0) Explorer.zoomed(Explorer.ahead(m), m.size, 0.25, m.cursor) else m.view
	Camera.near(Camera.offset(r, view, Camera.step(view, m.size.height)))
}

# Whether the levels need another reference than the one there is, now or soon: a zoom in draws where it ends, so what that
# needs must be there before the view is.
lacks : Explorer.Model -> Bool
lacks = |m| {
	(height, width) = (m.size.height, m.size.width)
	view = Explorer.ahead(m)
	pixel = Camera.step(view, height)
	# 2 octaves past the end, for the kernel.
	if Camera.method(if (m.glide < 0) pixel.times_pow2(-2) else pixel) == Direct {
		return Bool.False
	}
	match m.reference {
		None => Bool.True
		Some(r) => Camera.wants(r, view, width, height, Camera.method(pixel) == Bla) or (m.glide < 0 and (short(r, Camera.limit(pixel) + 200) or !beside(m, r)))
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
	say!(io, "moving")
	# (The task that a canceled piece belonged to is gone.)
	io.write!(|m| { ..m, drawing: Bool.False, partial: None, piecing: Bool.False })
	flatten!(io, gpu)?
	io.first!("fill", Explorer.fill!)
	var $seen = 0
	var $filled = 0
	var $share = 8
	# The ms of the last colours, with the wait for the piece before them.
	var $paint = 10.U64
	var $time = io.now!() - 16
	while Bool.True {
		time = io.now!()
		between = (time - $time).to_u64_wrap()
		if io.read!(|m| m.glide != 0 or Camera.coasting(m.fling)) {
			ms = (time - $time).to_f64().min(50)
			io.write!(|m| Explorer.moved_on(m, ms))
		}
		$time = time
		period = between.max(8).min(17)
		spare = period.minus_wrap(($paint + 5).min(period)).min(6)
		io.write!(|m| { ..m, began: { at: time.to_f64(), period, spare } })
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
			if lacks(m) {
				io.first!("orbit", extend!)
			}
			scene = Explorer.scene(m)
			io.write!(|n| { ..n, drawing: !scene.layers.is_empty() })
			# With no layer there is nothing of this view yet.
			if !scene.layers.is_empty() {
				gpu.write!(params, 0, Render.scene_bytes(scene, Explorer.lit(m, area), width, height, Explorer.look(m))).map_err(gpu_error)?
				alone = !io.read!(|n| n.piecing)
				start = io.now!()
				Render.paint!(gpu, target, scene, params).map_err(gpu_error)?
				$paint = (io.now!() - start).to_u64_wrap()
				paint = $paint
				io.write!(
					|n| {
						least = n.least.min(paint)
						{ ..n, drawing: Bool.False, least, wait: if (alone) paint - least else n.wait }
					},
				)
				# A long one: other programs have the GPU or the CPU, so the levels get less of each frame.
				$share = if (Explorer.quiet($paint)) Explorer.slice else Explorer.least_piece
			}
			if busy {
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
			io.write!(|m| { ..m, partial: None, room: Some(room), slots: Some(slots), sums: Some(sums), tiles: Some(tiles), trash: m.trash.concat(unused(m)).concat(slot_ids(m)) })
		} else if io.read!(|m| !strips_fit(m, surface)) {
			# Fewer pixels, but longer rows.
			(tiles, sums) = strips!(device, surface)?
			io.cancel!("live")
			io.cancel!("fill")
			io.write!(|m| { ..m, partial: None, sums: Some(sums), tiles: Some(tiles), trash: m.trash.concat(sample_ids(m)) })
		}
		# A level is a grid of the size of the surface.
		size = { height: surface.height, width: surface.width }
		io.cancel!("live")
		io.cancel!("fill")
		io.write!(|m| if (m.size == size) m else { ..m, lattice: None, least: 1000, levels: [], size, wait: 0 })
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

# The wait that is taken off a piece is never more than 2 ms.
expect Explorer.next_lag(0, 9) == 1 and Explorer.next_lag(2, 9) == 2 and Explorer.next_lag(2, 1) == 1 and Explorer.next_lag(1, 1) == 1

# A short piece says little, so the next one is 4 times as long at most; a long one is cut.
expect Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 20_000_000, took: 0 }) == 80_000_000 and Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 80_000_000, took: 24 }) == 20_000_000 and Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 150_000_000, took: 1 }) == 600_000_000 and Explorer.next_piece(6, { chunk: 0, took: 0 }, { chunk: 4_294_967_295, took: 0 }) == 1_000_000_000

# A piece of 1 ms may have taken 2, so the next one of 8 ms has 4 times its turns; a long one is cut, and one
# that filled its time does not grow, whatever the one before it took.
expect Explorer.next_turns(8, { chunk: 0, took: 0 }, { chunk: 100, took: 1 }) == 400 and Explorer.next_turns(4, { chunk: 100, took: 2 }, { chunk: 400, took: 8 }) == 200
expect Explorer.next_turns(3, { chunk: 100, took: 3 }, { chunk: 100, took: 3 }) == 75 and Explorer.next_turns(3, { chunk: 100, took: 5 }, { chunk: 100, took: 5 }) == 60
expect Explorer.next_turns(8, { chunk: 100, took: 0 }, { chunk: 800, took: 0 }) == 6400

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

# The colours of a large surface alone do not take the time of the levels away; those of a busy GPU do.
expect Explorer.quiet(6) and Explorer.quiet(9) and Explorer.quiet(11) and !Explorer.quiet(20)

# A model in the middle of a zoom in: `glide` still to go, with a reference that was made for `at`.
zooming : Camera.View, Camera.View, F64 -> Explorer.Model
zooming = |view, at, glide| {
	size = { height: 1512, width: 3728 }
	request = Camera.request(at, size.width, size.height, Bool.False, None)
	made = Camera.made(request, { orbit: List.repeat(0, 12 * (request.limit.to_u64() + 1)), plain: [], series: [], table: [] })
	{ ..Explorer.start, cursor: { x: 0.3, y: 0.1 }, glide, reference: Some(made), size, view }
}

# The orbit is asked for before the view needs it: at the end of the glide, its digits, its length and its center.
expect {
	view = Explorer.seahorse
	still = zooming(view, view, 0)
	near = zooming(view, view, -0.5)
	deeper = |octaves| { ..near, view: Explorer.zoomed(view, near.size, (2.0.F64).pow(0 - octaves), near.cursor) }
	!lacks(still) and !lacks(near) and lacks({ ..deeper(4), glide: -3 }) and !lacks({ ..deeper(1), glide: 0 })
		and lacks({ ..near, reference: None }) and !lacks({ ..near, reference: None, view: Camera.home })
}

# A machine that is busy adds a wait to each answer: a piece of 6 ms that is back after 18, where the colours take 14 ms more than they
# need, does not make the next one shorter; one that worked for all of that time does.
expect Explorer.next_turns(8, { chunk: 0, took: 0 }, { chunk: 100, took: Explorer.worked(18, 2, 14) }) >= 80 and Explorer.next_turns(8, { chunk: 0, took: 0 }, { chunk: 100, took: Explorer.worked(18, 2, 0) }) <= 50
	and Explorer.worked(1, 2, 5) == 0 and Explorer.worked(20, 0, 100) == 10

# One late answer does not make the pieces of a tile short: with 2 ms for each dispatch and 1 for 100 turns, and every other answer 20 ms
# late, a tile of 5000 turns takes at most 24 pieces.
expect {
	var $turns = 100
	var $left = 5000
	var $pieces = 0
	var $before = { chunk: 0, took: 0 }
	var $best = { chunk: 0, took: 0 }
	while $left > 0 and $pieces < 100 {
		turns = $turns.min($left)
		extra = if ($pieces % 2 == 0) 20 else 0
		done = { chunk: turns, took: 2 + turns.to_u64() // 100 + extra }
		$best = Explorer.fastest($best, done)
		$turns = Explorer.next_turns(Explorer.slice, $before, done).max(Explorer.next_turns(Explorer.slice, { chunk: 0, took: 0 }, $best))
		$before = done
		$left = $left - turns
		$pieces = $pieces + 1
	}
	$pieces <= 24
}
expect Explorer.fastest({ chunk: 100, took: 3 }, { chunk: 100, took: 14 }) == { chunk: 100, took: 3 } and Explorer.fastest({ chunk: 0, took: 0 }, { chunk: 100, took: 14 }).took == 14
expect Explorer.steady_piece(80_000_000, 1_000_000) == 40_000_000 and Explorer.steady_piece(80_000_000, 90_000_000) == 90_000_000
