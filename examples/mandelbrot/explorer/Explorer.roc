import core.Codec
import core.Gpu
import core.GpuDevice
import core.Io
import core.Worker
import floatexp.FloatExp
import mandelbrot.Camera
import mandelbrot.Render

## The model and the tasks of the explorer. Only `core` and `mandelbrot`: the web app and the
## Blitz app use it with the same page.
Explorer :: [].{

	## What the last render did, for the status lines.
	Frame : {
		limit : U32,
		method : Str,
		ms : U64,
		orbit : Str,
		passes : U64,

		## The surface, the pixel step, the view center and the limit of the picture.
		shot : Str,
	}

	Model : {
		## The last pointer position, in heights right of and above the middle of the canvas.
		cursor : { x : F64, y : F64 },
		drag : [Idle, At(F64, F64)],
		frame : Explorer.Frame,
		message : Str,

		## Not in a browser: the words for a GPU that is missing say so.
		native : Bool,
		reference : [None, Some(Camera.Reference)],
		view : Camera.View,
	}

	start : Explorer.Model
	start = {
		cursor: { x: 0, y: 0 },
		drag: Idle,
		frame: { limit: 0, method: "", ms: 0, orbit: "", passes: 0, shot: "" },
		message: "starting",
		native: Bool.False,
		reference: None,
		view: Camera.home,
	}

	## A preset: a valley of the sea horses, where F32 is not enough.
	seahorse : Camera.View
	seahorse = { im: Camera.number(0.13182590420533, 3), re: Camera.number(-0.743643887037151, 3), span: FloatExp.from_f64(1.0e-6) }

	## A preset far below the range of F32: a branch tip at `i`, with the approximation table.
	deep : Camera.View
	deep = { im: Camera.number(1.0, 4), re: Camera.number(0.0, 4), span: FloatExp.from_f64(1.0e-30) }

	orbit_job : Worker.Job(Camera.Request, Camera.Answer)
	orbit_job = Worker.job("orbit", Codec.msgpack({}), Codec.msgpack({}), Camera.orbit_job)

	## The point of a pointer event in the canvas, as `Model.cursor`.
	anchor : { height : F64, width : F64, x : F64, y : F64 } -> { x : F64, y : F64 }
	anchor = |local| {
		h = local.height.max(1.0)
		{ x: (local.x - local.width * 0.5) / h, y: (h * 0.5 - local.y) / h }
	}

	## The zoom factor of a wheel turn of `dy` px: one notch (100 px) halves or doubles.
	wheel_factor : F64 -> F64
	wheel_factor = |dy| if (dy < 0) 0.5 else if (dy > 0) 2.0 else 1.0

	## The render task, under `ctx.latest!("render", ...)`: a new view cancels it, with its
	## job, its GPU work and its buffers.
	render! : Io(Explorer.Model) => Try({}, [Canceled])
	render! = |io|
		match draw!(io) {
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

	## Draw again when the canvas has another size.
	watch! : Io(Explorer.Model) => Try({}, [Canceled])
	watch! = |io|
		match watch_size!(io) {
			Err(Canceled) => Err(Canceled)
			# No GPU: the render task has said why.
			_ => Ok({})
		}
}

# `core.Gpu`, counting the passes: `render!` presents after each one.
Counting(s) := { gpu : Gpu(s), io : Io(Explorer.Model), start : I64 }.{
	upload! : Counting(s), { usage : List(GpuDevice.Usage), owner : GpuDevice.Owner }, List(U8) => Try(GpuDevice.Buffer, GpuDevice.Error)
	upload! = |c, o, bytes| c.gpu.upload!(o, bytes)

	buffer! : Counting(s), { size : U64, usage : List(GpuDevice.Usage), owner : GpuDevice.Owner } => Try(GpuDevice.Buffer, GpuDevice.Error)
	buffer! = |c, o| c.gpu.buffer!(o)

	pipeline! : Counting(s), Gpu.Kernel => Try(Gpu.Pipeline, GpuDevice.Error)
	pipeline! = |c, k| c.gpu.pipeline!(k)

	dispatch_grid! : Counting(s), Gpu.Pipeline, List(Gpu.Bind), { x : U32, y : U32, z : U32 } => Try({}, GpuDevice.Error)
	dispatch_grid! = |c, p, binds, n| c.gpu.dispatch_grid!(p, binds, n)

	read! : Counting(s), GpuDevice.Buffer, U64, U64 => Try(List(U8), GpuDevice.Error)
	read! = |c, b, offset, len| c.gpu.read!(b, offset, len)

	frame! : Counting(s), GpuDevice.Surface => Try({}, GpuDevice.Error)
	frame! = |c, sf| {
		c.gpu.frame!(sf)?
		ms = (c.io.now!() - c.start).to_u64_wrap()
		c.io.write!(|m| { ..m, frame: { ..m.frame, ms, passes: m.frame.passes + 1 } })
		Ok({})
	}
}

say! : Io(Explorer.Model), Str => {}
say! = |io, message| io.write!(|m| { ..m, message })

gpu_message : GpuDevice.Error, Bool -> Str
gpu_message = |e, native|
	match e {
		NoGpu => if (native) "This machine has no GPU adapter, so there is no picture." else "This browser has WebGPU but no GPU adapter, so there is no picture."
		Unsupported(why) => if (native) "This app cannot draw on the GPU here (${why})." else "This browser cannot draw on the GPU (${why}). Try a browser with WebGPU."
		other => "The GPU failed: ${GpuDevice.message(other)}"
	}

draw! : Io(Explorer.Model) => Try({}, [Canceled, Gpu(GpuDevice.Error), Job(Worker.Error)])
draw! = |io| {
	start = io.now!()
	device = GpuDevice.open!(io).map_err(gpu_error)?
	surface = device.surface!("fractal").map_err(gpu_error)?
	view = io.read!(|m| m.view)
	pixel = Camera.step(view, surface.height)
	limit = Camera.limit(pixel)
	method = Camera.method(pixel)
	found = reference!(io, view, surface, method)?
	(orbit, table, offset) =
		match found {
			Some(r) => (r.orbit, if (method == Bla) r.table else [], Camera.offset(r, view, pixel))
			None => ([], [], { x: 0, y: 0 })
		}
	name = match method {
		Direct => "F32"
		Perturb => "perturbation"
		Bla => "perturbation with the approximation table"
	}
	digits = view.re.prec * 19
	shot = "${surface.width.to_str()} ${surface.height.to_str()} ${view.re.to_str(digits)} ${view.im.to_str(digits)} ${pixel.m.to_bits().to_str()} ${pixel.e.to_str()} ${limit.to_str()} ${if (method == Direct) "direct" else "perturb"}"
	io.write!(|m| { ..m, message: "drawing", frame: { ..m.frame, limit, method: name, ms: 0, passes: 0, shot } })
	gpu = Counting.({ gpu: Gpu.on(device), io, start })
	area = { center_im: view.im, center_re: view.re, limit, scale: pixel }
	kind = if (method == Direct) Direct else Perturb
	drawn = Render.render!(gpu, { surface, width: surface.width, height: surface.height }, area, orbit, { chunk: 200, coarse: 4, method: kind, offset, table })
	match drawn {
		Ok(_) => {
			say!(io, "done")
			Ok({})
		}
		Err(e) => Err(gpu_error(e))
	}
}

gpu_error : GpuDevice.Error -> [Canceled, Gpu(GpuDevice.Error), ..e]
gpu_error = |e|
	match e {
		Canceled => Canceled
		other => Gpu(other)
	}

# The reference orbit of the view: the kept one while it serves (`Camera.fits`), else a new one
# from the worker. None for the F32 kernel.
reference! : Io(Explorer.Model), Camera.View, GpuDevice.Surface, [Direct, Perturb, Bla] => Try([None, Some(Camera.Reference)], [Canceled, Job(Worker.Error), ..e])
reference! = |io, view, surface, method| {
	if method == Direct {
		io.write!(|m| { ..m, frame: { ..m.frame, orbit: "no orbit" } })
		return Ok(None)
	}
	table = method == Bla
	match io.read!(|m| m.reference) {
		Some(kept) if Camera.fits(kept, view, surface.width, surface.height, table) => {
			io.write!(|m| { ..m, frame: { ..m.frame, orbit: "orbit reused" } })
			Ok(Some(kept))
		}
		_ => {
			say!(io, "computing the reference orbit")
			request = Camera.request(view, surface.width, surface.height, table)
			answer =
				match Worker.ask!(io, {}, Explorer.orbit_job, request) {
					Ok(a) => a
					Err(Canceled) => return Err(Canceled)
					Err(e) => return Err(Job(e))
				}
			made = Camera.made(request, answer)
			io.write!(|m| { ..m, reference: Some(made), frame: { ..m.frame, orbit: "new orbit" } })
			Ok(Some(made))
		}
	}
}

watch_size! : Io(Explorer.Model) => Try({}, GpuDevice.Error)
watch_size! = |io| {
	device = GpuDevice.open!(io)?
	var $surface = device.surface!("fractal")?
	while Bool.True {
		$surface = device.resized!($surface)?
		io.latest!("render", Explorer.render!)
	}
}

expect Explorer.anchor({ height: 200, width: 300, x: 150, y: 100 }) == { x: 0, y: 0 } and Explorer.anchor({ height: 200, width: 300, x: 350, y: 0 }) == { x: 1, y: 0.5 }
