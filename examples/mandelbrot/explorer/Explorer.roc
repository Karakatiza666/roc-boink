import core.Codec
import core.Ctx
import core.Encoder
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

	## A kernel that solves pixels: the F32 one, perturbation in F32, and that in floatexp, with the table or without.
	Solver : [F32, Plain, Table, Unaided]

	Model : {
		## The most turns that a band of pixels has: about `share` ms on this GPU if every pixel runs on. As the last bands of
		## `solver` say.
		band : U64,

		## The last pointer position, in heights right of and above the middle of the canvas.
		cursor : { x : F64, y : F64 },
		drag : [Idle, At(F64, F64)],

		## `moves` when the last render started: another count means that the view moved since.
		drawn : U64,

		## A frame has read which layers there are, and is not on its way to the GPU yet.
		drawing : Bool,

		## What the bands gave by the clock (`Explorer.flowed`): the ms and the pixels of the last ones, and when the last one ended.
		flow : { at : I64, ms : F64, pixels : F64 },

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
		message : Str,

		## The changes of the view so far.
		moves : U64,

		## Not in a browser: the words for a GPU that is missing say so.
		native : Bool,

		## The GPU ms that the levels of one octave take, as the last tiles tell.
		octave_ms : F64,

		## The reference orbits so far.
		orbits : U64,

		## The picture without the light, glow and damping of the full look (`Render.Look`).
		plain : Bool,

		## The tile that is being drawn, in `slots.tile`, and its place in its level: a frame shows its finished pixels.
		partial : [None, Some({ level : Levels.Level, words : Render.Layer(GpuDevice.Buffer) })],

		## `moves` when `fill!` had no more to draw.
		planned : U64,
		picture : [None, Some(Explorer.Picture)],

		## The kernel that `octave_ms` and `flow` are of.
		rated : Explorer.Solver,

		reference : [None, Some(Camera.Reference)],

		## The newest buffers, big enough for the surface.
		room : [None, Some(Explorer.Room)],
		size : Explorer.Size,

		## The ms of a band of pixels. Two of them are on their way at a time, and the colours of a frame wait for both.
		share : U64,
		slots : [None, Some(Explorer.Slots)],

		## The kernel that `band` is of.
		solver : Explorer.Solver,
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

		## The ms of the last tiles from their choice until their layer is sent (`tile`), and of the last bands from the sending until the
		## answer (`lag`): together about what a tile takes to show (`Levels.Budget`).
		wait : { lag : F64, tile : F64 },

		## Every pixel of `picture` has been finished once, up to the limit of its depth at least. Before that the layer
		## under it has coarse pixels of other levels, which a frame may show, but which are not its own.
		whole : Bool,
	}

	start : Explorer.Model
	start = {
		band: 100_000_000,
		cursor: { x: 0, y: 0 },
		drag: Idle,
		drawn: 0,
		drawing: Bool.False,
		filled: 0,
		flow: { at: 0, ms: 0, pixels: 0 },
		flat: Bool.False,
		fling: Camera.still,
		frame: { anchor: "", checked: "", kept: "", limit: 0, method: "", ms: 0, orbit: "", orbit_ms: 0, passes: Render.no_times, samples: { shown: 1, wanted: 1 }, shot: "" },
		glide: 0,
		lattice: None,
		levels: [],
		message: "starting",
		moves: 0,
		native: Bool.False,
		octave_ms: 100,
		orbits: 0,
		partial: None,
		plain: Bool.False,
		planned: 0,
		picture: None,
		rated: F32,
		reference: None,
		room: None,
		size: { height: 1, width: 1 },
		share: 4,
		slots: None,
		solver: F32,
		sums: None,
		taken: 0,
		ticket: 0,
		tiles: None,
		trail: [],
		trash: [],
		unsound: None,
		view: Camera.home,
		wait: { lag: 0, tile: 0 },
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

	## The next work for the levels, with two bands of `share` ms in each frame of 60 a second. A zoom in has no such bound: its work
	## goes from coarse to fine, so a slow GPU gets less far, and a GPU with nothing to do would only make the view wait.
	work : Explorer.Model -> Levels.Work
	work = |m| {
		speed = Explorer.motion(m)
		match (m.lattice, m.slots) {
			(Some({ lattice, .. }), Some(slots)) => {
				all = slots.all.len().to_u32_wrap()
				budget =
					if speed.octaves > 0 {
						Levels.pressed({ clock: Explorer.octave_of(m), gpu: m.octave_ms, wait: m.wait.tile + m.wait.lag }, all)
					} else {
						{ ms: if (speed.octaves < 0) 1.0e9 else m.share.to_f64() * 120, octave_ms: m.octave_ms, slots: all, tiles: Explorer.tiles_of(speed.octaves, Camera.step(m.view, m.size.height)), wait: 0 }
					}
				Levels.next(lattice, Explorer.planned(m), Explorer.screen(m), speed, budget)
			}
			_ => Nothing
		}
	}

	## The view that the glide ends on, for which a zoom in draws.
	ahead : Explorer.Model -> Camera.View
	ahead = |m| if (m.glide < 0) Explorer.zoomed(m.view, m.size, (2.0.F64).pow(m.glide), m.cursor) else m.view

	## The ms of a band beside a frame every `period` ms whose colours take `paint`: two bands and the colours fit in it, with
	## some of it left for the CPU. At least 2, however late the frame is: with less a busy machine would show no finer
	## pixel until the view rests.
	band_ms : U64, U64 -> U64
	band_ms = |period, paint| (period.minus_wrap((paint + 3).min(period)) // 2).max(2).min(5)

	## `Model.band` after a band of `turns` turns that took `us`, for bands of `ms`: at most 4 times as many, and
	## one late answer takes at most half.
	next_band : U64, { ms : U64, turns : U64, us : U64 } -> U64
	next_band = |was, { ms, turns, us }| (turns * 1000 * ms // us.max(1)).min(was * 4).max(was // 2).max(100_000).min(Explorer.most_band)

	## The kernel of `sources`.
	solver_of : Render.Sources(b, p) -> Explorer.Solver
	solver_of = |sources|
		match sources.orbit {
			None => F32
			Shallow(_) => Plain
			Deep(_) => if (sources.bla > 0) Table else Unaided
		}

	## `m` for bands of `solver`. A turn of one kernel takes up to 20 times as long as one of another, so what the bands of
	## another one said does not hold: its first band is at most `first_band`, and the next ones go by the time of that.
	paced : Explorer.Model, Explorer.Solver -> Explorer.Model
	paced = |m, solver| if (m.solver == solver) m else { ..m, band: m.band.min(Explorer.first_band), solver }

	## `m` after a band of `solver` that was sent at `sent`, ended at `now`, and took `us` of the GPU. One that was sent before the kernel
	## changed says nothing of the bands of now. The first one of another kernel gives `octave_ms` alone, and `flow` as many times as
	## slow or quick: what else the machine does goes on.
	timed : Explorer.Model, { now : I64, pixels : U64, sent : I64, solver : Explorer.Solver, turns : U64, us : U64 } -> Explorer.Model
	timed = |was, { now, pixels, sent, solver, turns, us }| {
		m = { ..was, wait: { ..was.wait, lag: Explorer.recent(was.wait.lag, now - sent) } }
		if m.solver != solver {
			return m
		}
		octave = us.max(1).to_f64() * 0.00075 * (m.size.width.to_u64() * m.size.height.to_u64()).to_f64() / pixels.max(1).to_f64()
		band = Explorer.next_band(m.band, { ms: m.share, turns, us })
		if m.rated == solver {
			{ ..m, band, flow: Explorer.flowed(m.flow, { now, pixels, sent }), octave_ms: m.octave_ms * 0.8 + octave * 0.2 }
		} else {
			{ ..m, band, flow: { ..m.flow, at: now, ms: m.flow.ms * octave / m.octave_ms.max(0.001) }, octave_ms: octave, rated: solver }
		}
	}

	## A mean of the last waits: `was` with one of `ms` more. One of more than 2 s is a pause of the page.
	recent : F64, I64 -> F64
	recent = |was, ms| was * 0.7 + ms.max(0).min(2000).to_f64() * 0.3

	## The most turns of the first band of a kernel: 1 to 3 ms with the table, the slowest a turn, on the GPU of a laptop.
	first_band : U64
	first_band = 25_000_000

	## The tiles of a level. A zoom in without the approximation table solves a level in the time of a frame or two, so it is one, and
	## costs one `lay`. Else a fast zoom may leave a tile before its end, and what it has done then is lost: quarters.
	tiles_of : F64, FloatExp -> U32
	tiles_of = |octaves, pixel| if (octaves < 0 and Camera.method(pixel) != Bla) 1 else 4

	## `Model.flow` after a band of `pixels` pixels that was sent at `sent` and ended at `now`: about the last 10 bands count. The
	## time is that of the clock since the band before, so it has the colours, the layers, and the waits for the GPU and the CPU.
	flowed : { at : I64, ms : F64, pixels : F64 }, { now : I64, pixels : U64, sent : I64 } -> { at : I64, ms : F64, pixels : F64 }
	flowed = |was, { now, pixels, sent }| { at: now, ms: was.ms * 0.9 + (now - was.at.max(sent)).max(0).to_f64(), pixels: was.pixels * 0.9 + pixels.to_f64() }

	## The ms by the clock in which the levels of one octave are drawn at stride 1 (`Levels.Budget`).
	octave_of : Explorer.Model -> F64
	octave_of = |m| if (m.flow.pixels < 1) m.octave_ms else m.flow.ms / m.flow.pixels * 0.75 * (m.size.width.to_u64() * m.size.height.to_u64()).to_f64()

	## The most turns of a band: a stop for pixels that left the disk at once, as the ones after them may not. The step from
	## one band to the next (`next_band`) holds back a long one before that.
	most_band : U64
	most_band = 8_000_000_000

	## Whether the lists on their way, of so many turns at most, are work enough for the GPU until one of them ends: more than one
	## band of `band` turns. Short ones may be three, as on a busy machine the answer comes long after the work.
	enough : List(U64), U64 -> Bool
	enough = |turns, band| turns.len() > 3 or (turns.len() > 1 and turns.sum() > band)

	## The rows of a band of a grid `width` pixels wide whose pixels take at most `turns` each: a multiple of `Render.band_rows`.
	rows_of : U64, U32, U64 -> U32
	rows_of = |band, width, turns| {
		step = Render.band_rows(width).to_u64()
		(band // (width.to_u64() * turns).max(1) // step * step).max(step).min(1_000_000).to_u32_wrap()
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

	## The layers that a frame of the view of now colours from (`Levels.order_in`), at most `most`.
	layers : Explorer.Model, U64 -> List(Render.Layer(GpuDevice.Buffer))
	layers = |m, most| Levels.order_in(Explorer.shown(m), Explorer.screen(m), most).fold([], |out, level| out.concat(layer_of(m, level)))

	## What a frame shows: those layers, and over them the finished pixels of the tile that is being drawn. Not where a
	## finer level is, as the tile would hide that.
	scene : Explorer.Model -> Render.Scene(GpuDevice.Buffer)
	scene = |m| {
		over = match m.partial {
			Some(t) if Levels.finest_there(Explorer.shown(m), Explorer.screen(m), t.level) => [t.words]
			_ => []
		}
		{ layers: over.concat(Explorer.layers(m, Levels.layers - over.len())), main: None }
	}

	## The ms of a band when no frame waits behind it. A new gesture may wait for two.
	slice : U64
	slice = 8

	## The turns of F32 that this GPU does in about 8 ms, for the first pass of a picture and the first piece of a
	## sample: as the bands say, so too many where their pixels left the disk early. The next pass goes by the time of the first.
	turns_of : Explorer.Model -> U32
	turns_of = |m| (m.band * 8 // m.share.max(1)).min(500_000_000).to_u32_wrap()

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
	# `first!` takes its key when the task begins, so this may come before that of a short gesture: the task then begins beside
	# the render, which has the buffers to itself (`Slots.tile`, `Slots.spare`). With no ticket left it waits for the next gesture.
	io.write!(|m| { ..m, taken: m.ticket })
	io.cancel!("fill")
	io.cancel!("orbit")
	# A render is of a view at rest: no motion is left over for the next gesture. A view that shares
	# nothing with the levels starts a new lattice.
	io.write!(
		|m| {
			view = Explorer.area(m)
			stays = m.lattice != None and Levels.touches(m.levels, Explorer.screen(m))
			(lattice, levels) = if (stays) (m.lattice, m.levels) else (Some({ lattice: Levels.lattice(view), span: m.view.span }), [])
			{ ..m, drawn: m.moves, drawing: Bool.False, fling: Camera.still, glide: 0, lattice, levels, message: "drawing", share: Explorer.slice }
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
	limit = Rest.most(base).max(Rest.start(base, pixel, seen_of(io.read!(|m| m), old, { center_im: view.im, center_re: view.re, limit: base, scale: pixel })))
	area = { center_im: view.im, center_re: view.re, limit, scale: pixel }
	# The new view at once, also before a long orbit job: what there is of it.
	show! = || {
		m = io.read!(|now| now)
		scene = Explorer.scene(m)
		if scene.layers.is_empty() {
			return Ok({})
		}
		params = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(scene, Explorer.lit(m, area), width, height, Explorer.look(m)))?
		_ = gpu.send!(Render.paint_list!(gpu, Encoder.new({}), target, scene, params)?, { ahead: 4 })?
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
		_ = levels!(io, gpu, painter, None, cover, || Ok({}))?
		show!().map_err(gpu_error)?
	}
	before = level_for(io.read!(|m| m), area)
	# In F32 the pixels of the view, each to its end at once and shown as they come: the passes, which read and write the states of
	# every pixel, have none left. With an orbit the passes draw them: with bands first, up to the limit of the depth, two of three
	# jumps were sharp sooner and one later.
	own_pixels = |m|
		match (m.lattice, m.slots) {
			(Some(l), Some(slots)) if method == Direct => Levels.exact_work(l.lattice, Explorer.planned(m), { ..Explorer.screen(m), view: area }, slots.all.len().to_u32_wrap())
			_ => Nothing
		}
	_ = levels!(io, gpu, painter, None, own_pixels, || show!().map_err(gpu_error))?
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
		match before {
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
	# Less than a third of a pass.
	turns = io.read!(Explorer.turns_of) * 3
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
	sources = levels!(io, gpu, painter, None, Explorer.work, || Ok({}))?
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
			# A row has no table.
			turns = Explorer.turns_of(m) // (picture.width * (if (picture.view.scale.e < -60) 3 else 1)).max(1)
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
			turns = Explorer.turns_of(m) // (Samples.tile_pixels(picture) * (if (use.sources.deep) 3 else 1)).max(1)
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
		Some(s) => s.all.concat([s.spare, s.tile]).map(|b| b.id)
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

# A tile to draw: a picture with its words in `slots.tile`, and its orbit.
Plan : { bytes : Render.Bytes, picture : Explorer.Picture }

# The pixels of the part `rect` of the level `into`, when the kept orbit serves them to the full
# limit of the level: a tile is not drawn twice.
plan : Explorer.Model, Explorer.Slots, Levels.Level, Levels.Rect -> [None, Some(Plan)]
plan = |m, slots, into, rect| {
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
					# No states: only the words of its pixels.
					room: { capacity: slots.capacity, next: slots.tile, now: slots.tile, under: slots.tile },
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

# A band of pixels that was sent and not waited for.
Band : { at : I64, pixels : U64, sent : Gpu.Sent, solver : Explorer.Solver, turns : U64 }

# Wait for a band, for the size of the next ones and the time of an octave.
ended! : Io(Explorer.Model), Gpu(s), Band => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
ended! = |io, gpu, band| {
	us = Render.took_us(gpu.wait!(band.sent).map_err(gpu_error)?)
	now = io.now!()
	io.write!(|m| Explorer.timed(m, { now, pixels: band.pixels, sent: band.at, solver: band.solver, turns: band.turns, us }))
	Ok({})
}

# Draw levels as long as `next` has work that can be done now. All of it goes to the GPU with no wait but for the band before the
# last one, so that the GPU has the next one when it ends one. The levels in the model change when the `lay` of a layer is sent: a list that is sent later sees it.
# The buffer of the layer before is the spare then, which is not written while `Model.drawing`, as that
# frame may read it. `show!`: called when there is more to see of a tile, at most every 25 ms.
levels! : Io(Explorer.Model), Gpu(s), Painter, [None, Some(Sources)], (Explorer.Model -> Levels.Work), (() => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])) => Try([None, Some(Sources)], [Canceled, Gpu(GpuDevice.Error), ..e])
levels! = |io, gpu, painter, last, next, show!| {
	var $sources = last
	var $going = Bool.True
	var $bands = []
	while $going {
		m = io.read!(|now| now)
		begun = io.now!()
		work = next(m)
		kept = |keep| match keep {
			Some(level) => layer_of(m, level)
			None => []
		}
		# The layer that goes into the spare buffer, and the level that it is.
		laid =
			match work {
				Nothing => None
				Copy({ from, into, keep }) => Some({ into, keep, scene: { layers: kept(keep).concat(layer_of(m, from)), main: None } })
				Tile({ from, into, keep, rect }) =>
					match m.slots {
						None => None
						Some(slots) =>
							match plan(m, slots, into, rect) {
								None => None
								Some(p) => {
									use = sources_of!(gpu, p, m.orbits, $sources)?
									$sources = Some(use)
									tile = tile!(io, gpu, painter, p.picture, { ..into, parts: [rect] }, use.sources, $bands, show!)?
									$bands = tile.bands
									if (tile.whole) Some({ into, keep, scene: { layers: [Render.beneath(p.picture)].concat(kept(keep)).concat(kept(from)), main: None } }) else None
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
			Some({ into, keep, scene }) =>
				match m.slots {
					None => {
						$going = Bool.False
					}
					Some(slots) => {
						io.when!(|n| if (n.drawing) Err({}) else Ok({}))?
						size = { height: m.size.height, width: m.size.width }
						# A level that only gets more in it stays in its buffer: its new rows are laid alone, where they are less than the whole.
						after = match (Levels.changed(keep, into), slots.all.get(into.slot.to_u64())) {
							(Some(band), Ok(buffer)) if band.rows * 8 < size.height * 7 => {
								Render.lay_rows!(gpu, scene, into.at, size, band, { into: buffer, out: slots.spare }).map_err(gpu_error)?
								slots
							}
							_ => {
								_ = Render.lay!(gpu, scene, into.at, size, slots.spare).map_err(gpu_error)?
								Render.swapped(slots, into.slot)
							}
						}
						took = io.now!() - begun
						io.write!(|n| { ..n, filled: n.filled + 1, levels: Levels.put(n.levels, into), partial: None, slots: Some(after), wait: { ..n.wait, tile: Explorer.recent(n.wait.tile, took) } })
					}
				}
		}
	}
	for band in $bands {
		ended!(io, gpu, band)?
	}
	Ok($sources)
}

# All pixels of a tile, in bands of `Model.share` ms from the row of the pointer outward. `whole` is `False` when the view is far away
# before the end. A frame shows each band from the moment that it is sent (`Model.partial`). `bands`: those
# that are on their way, before and after.
tile! : Io(Explorer.Model), Gpu(s), Painter, Explorer.Picture, Levels.Level, Render.Sources(GpuDevice.Buffer, Gpu.Pipeline), List(Band), (() => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])) => Try({ bands : List(Band), whole : Bool }, [Canceled, Gpu(GpuDevice.Error), ..e])
tile! = |io, gpu, painter, picture, level, sources, before, show!| {
	solver = Explorer.solver_of(sources)
	# The tile before is in its level. A frame that has read the model may still show it from here.
	io.write!(|m| { ..Explorer.paced(m, solver), partial: None })
	io.when!(|m| if (m.drawing) Err({}) else Ok({}))?
	(width, height) = (picture.width, picture.height)
	words = Render.beneath(picture)
	# A turn of `Math.perturb` takes as long as 3, and with the table it goes on by many iterations at once, by 16 at the least in the views measured.
	most = ((picture.view.limit.to_u64() + 1) * (if (sources.deep) 3 else 1) // (if (sources.bla > 0) 16 else 1)).max(1)
	step = Render.band_rows(width)
	middle = io.read!(|m| pointer_row(m, picture)) // step * step
	var $low = middle
	var $high = middle
	var $bands = before
	var $shown = 0
	while $low > 0 or $high < height {
		if !io.read!(|m| useful(m, picture.view.scale) and !late(m, picture.view.scale)) {
			io.write!(|m| { ..m, partial: None })
			return Ok({ bands: $bands, whole: Bool.False })
		}
		rows = Explorer.rows_of(io.read!(|m| m.band), width, most)
		# The side that is nearer to the pointer.
		down = $high < height and ($low == 0 or $high - middle <= middle - $low)
		band = if (down) { from: $high, rows: rows.min(height - $high) } else { from: $low.minus_wrap(rows.min($low)), rows: rows.min($low) }
		list = if ($low == $high) Encoder.new({}).clear_buffer(words.words, 0, width.to_u64() * height.to_u64() * 4) else Encoder.new({})
		sent = gpu.send!(Render.band_list(list, picture, sources, { params: painter.params, words: words.words }, band), { ahead: 4 }).map_err(gpu_error)?
		io.write!(|m| { ..m, partial: Some({ level, words }) })
		if down {
			$high = band.from + band.rows
		} else {
			$low = band.from
		}
		pixels = width.to_u64() * band.rows.to_u64()
		$bands = $bands.append({ at: io.now!(), pixels, sent, solver, turns: pixels * most })
		while Explorer.enough($bands.map(|b| b.turns), io.read!(|m| m.band)) {
			match $bands.first() {
				Ok(first) => ended!(io, gpu, first)?
				Err(_) => {}
			}
			$bands = $bands.drop_first(1)
		}
		now = io.now!()
		if now - $shown >= 25 {
			$shown = now
			show!()?
		}
	}
	Ok({ bands: $bands, whole: Bool.True })
}

# The row of `picture` that the pointer is on, or the nearest.
pointer_row : Explorer.Model, Explorer.Picture -> U32
pointer_row = |m, picture| {
	at = Render.locate(picture, Explorer.area(m), m.size.width, m.size.height)
	y = (m.size.height.to_f64() * (0.5 - m.cursor.y)) * at.ratio + at.shift_y
	if (at.ratio <= 0) 0 else (y.max(0).min((picture.height - 1).to_f64()).floor_to_i64_try() ?? 0).to_u32_wrap()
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

# The levels of a moving view, beside `follow!`, which never waits for more than two bands. When there is no more to draw it waits
# for the next `Model.ticket`, which `follow!` gives when a frame is on its way.
fill_in! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), ..e])
fill_in! = |io| {
	device = GpuDevice.open!(io).map_err(gpu_error)?
	gpu = Gpu.on(device)
	painter = painter!(gpu)?
	var $sources = None
	while Bool.True {
		ticket = io.when!(|m| if (m.ticket != m.taken) Ok(m.ticket) else Err({}))?
		io.write!(|m| { ..m, taken: ticket })
		$sources = levels!(io, gpu, painter, $sources, Explorer.work, || Ok({}))?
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
	# After a gesture that was over before this task began there may be a render already. This task ends with a new one.
	if io.read!(|m| m.drag == Idle and m.glide == 0 and !Camera.coasting(m.fling)) {
		io.cancel!("render")
	}
	device = GpuDevice.open!(io).map_err(gpu_error)?
	surface = device.surface!("fractal").map_err(gpu_error)?
	(width, height) = (surface.width, surface.height)
	gpu = Gpu.on(device)
	target = { surface, width, height }
	params = gpu.buffer!({ size: Render.scene_params, usage: [Storage, CopyDst], owner: Task }).map_err(gpu_error)?
	say!(io, "moving")
	# (The task that a canceled piece belonged to is gone.)
	io.write!(|m| { ..m, drawing: Bool.False, partial: None })
	flatten!(io, gpu)?
	io.first!("fill", Explorer.fill!)
	var $seen = 0
	var $filled = 0
	# The ms of the last colours, and the lists of colours that were not waited for, the oldest first.
	var $paint = 5.U64
	var $colours = []
	var $time = io.now!() - 16
	while Bool.True {
		time = io.now!()
		between = (time - $time).to_u64_wrap()
		if io.read!(|m| m.glide != 0 or Camera.coasting(m.fling)) {
			ms = (time - $time).to_f64().min(50)
			io.write!(|m| Explorer.moved_on(m, ms))
		}
		$time = time
		share = Explorer.band_ms(between.max(8).min(17), $paint)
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
				list = Render.paint_list!(gpu, Encoder.new({}), target, scene, params).map_err(gpu_error)?
				$colours = $colours.append(gpu.send!(list, { ahead: 2 }).map_err(gpu_error)?)
				io.write!(|n| { ..n, drawing: Bool.False })
			}
			if busy {
				# The present goes to the GPU before the task that waits for this wakes up.
				io.write!(|n| { ..n, share, ticket: n.ticket + 1 })
			}
			gpu.frame!(surface).map_err(gpu_error)?
			# The colours of this frame may still run, those of the one before may not: no more than one frame is on its way.
			while $colours.len() > 1 {
				match $colours.first() {
					Ok(first) => {
						$paint = Render.took_us(gpu.wait!(first).map_err(gpu_error)?) // 1000
					}
					Err(_) => {}
				}
				$colours = $colours.drop_first(1)
			}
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
		io.write!(|m| if (m.size == size) m else { ..m, lattice: None, levels: [], size })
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

# The colours and two bands fit in a frame, and a late one still gets 2 ms. A band has the turns of its time; one late answer
# takes at most half of them, and pixels that leave the disk at once at most 4 times as many.
expect Explorer.band_ms(17, 3) == 5 and Explorer.band_ms(17, 8) == 3 and Explorer.band_ms(17, 30) == 2
expect {
	next = |was, turns, us| Explorer.next_band(was, { ms: 4, turns, us })
	next(100_000_000, 100_000_000, 2000) == 200_000_000 and next(100_000_000, 100_000_000, 90_000) == 50_000_000 and next(100_000_000, 100_000_000, 10) == 400_000_000 and next(7_000_000_000, 7_000_000_000, 10) == Explorer.most_band
}

# The first band of another kernel is small, whatever the bands before took, also when one of those ends after it. Those of the same
# kernel go on as they were.
expect {
	quick = { ..Explorer.start, band: 4_000_000_000, solver: Plain }
	other = Explorer.paced(quick, Table)
	then = |solver| Explorer.timed(other, { now: 4, pixels: 1_000_000, sent: 0, solver, turns: 4_000_000_000, us: 4000 }).band
	other.band == Explorer.first_band and other.solver == Table and Explorer.paced({ ..quick, band: 200_000 }, Table).band == 200_000
		and Explorer.paced(quick, Plain).band == quick.band and then(Plain) == Explorer.first_band and then(Table) == 4 * Explorer.first_band
}

# The speeds after a change of the kernel are those of the new one from its first band on, and a band of the old one that ends late
# changes nothing. The machine goes on being as busy: what the clock says is as many times the time of the GPU as before.
expect {
	size = { height: 1000, width: 1000 }
	plain = { ..Explorer.start, flow: { at: 100, ms: 60, pixels: 1_000_000 }, octave_ms: 15, rated: Plain, size, solver: Plain }
	other = Explorer.paced(plain, Table)
	ended = |m, solver, us| Explorer.timed(m, { now: 130, pixels: 10_000, sent: 101, solver, turns: 1_000_000, us })
	old = ended(other, Plain, 200)
	# 8 times as slow a pixel: 1.6 ms for a hundredth of the surface.
	first = ended(old, Table, 1600)
	same = |a, b| (a - b).abs() < 0.001
	then = ended(first, Table, 1600)
	old.wait.lag > 8 and old.wait.lag < 9 and old.octave_ms == 15 and old.flow.ms == 60 and old.rated == Plain
		and same(first.octave_ms, 120) and same(Explorer.octave_of(first), Explorer.octave_of(plain) * 8) and first.rated == Table
		and same(then.octave_ms, 120) and then.flow.pixels > 900_000
}

# The table kernel gets a few rows first, where the F32 orbit before it had a tile in one band.
expect {
	(turns, width) = (500, 3728)
	rows = |m| Explorer.rows_of(m.band, width, turns)
	quick = { ..Explorer.start, band: 4_000_000_000, solver: Plain }
	rows(quick) > 1500 and rows(Explorer.paced(quick, Table)) <= 16
}
expect {
	tiles = |octaves, e| Explorer.tiles_of(octaves, { m: 1, e })
	tiles(-3, -20) == 1 and tiles(-3, -100) == 4 and tiles(3, -20) == 4 and tiles(0, -20) == 4
}
# The speed by the clock: a wait counts from the later of the end of the band before and the sending of this one. With no band yet it is that of the GPU.
expect {
	first = Explorer.flowed({ at: 0, ms: 0, pixels: 0 }, { now: 1000, pixels: 7500, sent: 990 })
	second = Explorer.flowed(first, { now: 1030, pixels: 7500, sent: 995 })
	model = { ..Explorer.start, size: { height: 100, width: 100 } }
	first.ms == 10 and second.ms == 39 and second.at == 1030 and Explorer.octave_of(model) == model.octave_ms and (Explorer.octave_of({ ..model, flow: first }) - 10).abs() < 0.001
}
expect Explorer.enough([90, 90], 100) and !Explorer.enough([200], 100) and !Explorer.enough([20, 20, 20], 100) and Explorer.enough([20, 20, 20, 20], 100)
expect Explorer.rows_of(1_000_000, 1864, 10) == 48 and Explorer.rows_of(1, 1864, 2000) == 8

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
