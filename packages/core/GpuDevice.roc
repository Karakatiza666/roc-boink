import Io

## The GPU device of the app: buffers, textures, samplers and surfaces over `Io.op!` kinds 120
## and 122 to 133 (docs/design/gpu-worker-design.md 6.4 and 6.5). One device per app: the host
## makes it at the first `open!`, and `open!` gives every caller the same one. Every wait is a
## cancellation point (`Canceled`). A host with no GPU path answers `Unsupported`; a host with a
## GPU path but no adapter, `NoGpu`. Call it only from tasks, which run on the UI thread.
## `Gpu.on(device)` gives the compute handle (pipelines and dispatches).
GpuDevice(s) :: { io : Io(s), id : U64 }.{

	## A buffer on the device; `len` in bytes.
	Buffer := { id : U64, len : U64 }

	## A texture on the device.
	Texture := { id : U64, width : U32, height : U32, format : GpuDevice.Format }

	## A sampler (stage 2: `sampler!` answers `Unsupported` until then).
	Sampler := { id : U64 }

	## The GPU picture of an element, in device pixels. `Storage`: a kernel writes it
	## (`Gpu.Bind` `Surf`), `frame!` shows it.
	Surface := { id : U64, width : U32, height : U32, mode : GpuDevice.Mode }

	Usage : [Storage, Uniform, Vertex, Index, CopySrc, CopyDst]
	TextureUsage : [Sampled, StorageWrite, Target, CopySrc, CopyDst]
	Format : [Rgba8, Rgba8Srgb, Rgba16Float, R32Float, Depth32]
	Mode : [Storage, Target]

	## Who frees a resource. `Task`: the end of the task scope that made it, also a
	## cancel. `Surface(s)`: the removal of the element of `s`. `App`: `free!`, or the device.
	Owner : [Task, App, Surface(GpuDevice.Surface)]

	## The one error of `GpuDevice`, `Gpu` and (stage 2) `Render`. `Invalid`: the
	## WGSL compiler's message, a stride or size mismatch, a stale handle.
	Error : [Unsupported(Str), NoGpu, Invalid(Str), OutOfMemory, Lost(Str), Canceled]

	## The device of this app. One per app; the host makes it at the first call.
	open! : Io(s) => Try(GpuDevice(s), GpuDevice.Error)
	open! = |io| {
		# The text is the mark that `boink build` finds in the wasm: then the site gets gpu.js.
		a = io.op!(120, 0, open_mark, [])
		if (a.status == 200) Ok({ io, id: a.num }) else Err(error_of(a))
	}

	## A new buffer with these bytes.
	upload! : GpuDevice(s), { usage : List(GpuDevice.Usage), owner : GpuDevice.Owner }, List(U8) => Try(GpuDevice.Buffer, GpuDevice.Error)
	upload! = |d, o, bytes| {
		a = d.io.op!(122, usage_bits(o.usage), owner_text(o.owner), bytes)
		if (a.status == 200) Ok({ id: a.num, len: bytes.len() }) else Err(error_of(a))
	}

	## A new buffer of `size` zero bytes.
	buffer! : GpuDevice(s), { size : U64, usage : List(GpuDevice.Usage), owner : GpuDevice.Owner } => Try(GpuDevice.Buffer, GpuDevice.Error)
	buffer! = |d, o| {
		a = d.io.op!(123, o.size, "${usage_bits(o.usage).to_str()}\t${owner_text(o.owner)}", [])
		if (a.status == 200) Ok({ id: a.num, len: o.size }) else Err(error_of(a))
	}

	## Write `bytes` into the buffer at `offset`.
	write! : GpuDevice(s), GpuDevice.Buffer, U64, List(U8) => Try({}, GpuDevice.Error)
	write! = |d, b, offset, bytes| done_of(d.io.op!(124, b.id, offset.to_str(), bytes))

	## `len` bytes of the buffer from `offset`; waits for the GPU.
	read! : GpuDevice(s), GpuDevice.Buffer, U64, U64 => Try(List(U8), GpuDevice.Error)
	read! = |d, b, offset, len| {
		a = d.io.op!(126, b.id, "${offset.to_str()}\t${len.to_str()}", [])
		if (a.status == 200) Ok(a.body) else Err(error_of(a))
	}

	## Free any handle: a buffer, texture, sampler or pipeline id. A later use answers `Invalid`.
	free! : GpuDevice(s), U64 => {}
	free! = |d, handle| {
		_ = d.io.op!(127, handle, "", [])
		{}
	}

	## The surface of the element named `name`, in `Storage` mode. Waits until it is laid out.
	surface! : GpuDevice(s), Str => Try(GpuDevice.Surface, GpuDevice.Error)
	surface! = |d, name| surface_of(d.io.op!(128, 0, name, []), Storage)

	## Wait until the surface's size changes; the new surface.
	resized! : GpuDevice(s), GpuDevice.Surface => Try(GpuDevice.Surface, GpuDevice.Error)
	resized! = |d, sf| surface_of(d.io.op!(129, sf.id, "${sf.width.to_str()}\t${sf.height.to_str()}", []), sf.mode)

	## Present a `Storage` surface and wait for the next frame of the display.
	frame! : GpuDevice(s), GpuDevice.Surface => Try({}, GpuDevice.Error)
	frame! = |d, sf| done_of(d.io.op!(130, sf.id, "", []))

	## Empty bytes: uninitialized. Else the first level, tightly packed rows.
	texture! : GpuDevice(s), { width : U32, height : U32, format : GpuDevice.Format, usage : List(GpuDevice.TextureUsage), mips : Bool, owner : GpuDevice.Owner }, List(U8) => Try(GpuDevice.Texture, GpuDevice.Error)
	texture! = |d, o, bytes| {
		size = o.width.to_u64().shl_wrap(32).bitwise_or(o.height.to_u64())
		bits = o.usage.fold(0.U64, |acc, u| acc.bitwise_or(texture_usage_bit(u)))
		text = "${format_text(o.format)}\t${bits.to_str()}\t${if (o.mips) "1" else "0"}\t${owner_text(o.owner)}"
		a = d.io.op!(131, size, text, bytes)
		if (a.status == 200) Ok({ id: a.num, width: o.width, height: o.height, format: o.format }) else Err(error_of(a))
	}

	## A sampler. Stage 2: a stage 1 host answers `Unsupported`.
	sampler! : GpuDevice(s), { filter : [Nearest, Linear], wrap : [Clamp, Repeat, Mirror] } => Try(GpuDevice.Sampler, GpuDevice.Error)
	sampler! = |d, o| {
		f = match o.filter {
			Nearest => "nearest"
			Linear => "linear"
		}
		w = match o.wrap {
			Clamp => "clamp"
			Repeat => "repeat"
			Mirror => "mirror"
		}
		a = d.io.op!(132, 0, "${f}\t${w}", [])
		if (a.status == 200) Ok({ id: a.num }) else Err(error_of(a))
	}

	## The surface of the element named `name`, in `Target` mode: draws go to the screen
	## texture. Stage 2: a stage 1 host answers `Unsupported`.
	target! : GpuDevice(s), Str => Try(GpuDevice.Surface, GpuDevice.Error)
	target! = |d, name| surface_of(d.io.op!(133, 0, name, []), Target)

	## The error as one line of text, for a status line of the app.
	message : GpuDevice.Error -> Str
	message = |e|
		match e {
			Unsupported(t) => "unsupported: ${t}"
			NoGpu => "no GPU"
			Invalid(t) => "invalid: ${t}"
			OutOfMemory => "out of GPU memory"
			Lost(t) => "device lost: ${t}"
			Canceled => "canceled"
		}

	## For the modules over the device (`Gpu`; `Render` in stage 2): one GPU kind on the io of
	## the device. The answer on status 200, else its error (6.3).
	op! : GpuDevice(s), U32, U64, Str, List(U8) => Try(Io.Answer, GpuDevice.Error)
	op! = |d, kind, num, text, body| {
		a = d.io.op!(kind, num, text, body)
		if (a.status == 200) Ok(a) else Err(error_of(a))
	}
}

# The text of kind 120: `boink build` (zig/boink/src/site.zig `gpu_mark`) puts gpu.js in a web
# site only when the wasm holds it. Longer than 11 bytes, so that it is not a small string.
open_mark : Str
open_mark = "boink:core.GpuDevice.open!"

# An answer as an error (the statuses of 6.3).
error_of : Io.Answer -> GpuDevice.Error
error_of = |a|
	match a.status {
		2 => Canceled
		3 => Unsupported(a.text)
		6 => NoGpu
		8 => OutOfMemory
		9 => Invalid(a.text)
		11 => Lost(a.text)
		n => Lost("status ${n.to_str()}: ${a.text}")
	}

done_of : Io.Answer -> Try({}, GpuDevice.Error)
done_of = |a| if (a.status == 200) Ok({}) else Err(error_of(a))

# Kinds 128, 129, 133: 200 with `num` the surface and `text` "W\tH".
surface_of : Io.Answer, GpuDevice.Mode -> Try(GpuDevice.Surface, GpuDevice.Error)
surface_of = |a, mode|
	if a.status != 200 {
		Err(error_of(a))
	} else {
		(w, h) = match a.text.split_first("\t") {
			Ok({ before, after }) => (U32.from_str(before) ?? 0, U32.from_str(after) ?? 0)
			Err(_) => (0, 0)
		}
		Ok({ id: a.num, width: w, height: h, mode })
	}

# Usage bits: the order of the `Usage` tags, low bit first (6.5).
usage_bits : List(GpuDevice.Usage) -> U64
usage_bits = |us|
	us.fold(
		0.U64,
		|acc, u|
			acc.bitwise_or(
				match u {
					Storage => 1
					Uniform => 2
					Vertex => 4
					Index => 8
					CopySrc => 16
					CopyDst => 32
				},
			),
	)

texture_usage_bit : GpuDevice.TextureUsage -> U64
texture_usage_bit = |u|
	match u {
		Sampled => 1
		StorageWrite => 2
		Target => 4
		CopySrc => 8
		CopyDst => 16
	}

format_text : GpuDevice.Format -> Str
format_text = |f|
	match f {
		Rgba8 => "rgba8unorm"
		Rgba8Srgb => "rgba8unorm-srgb"
		Rgba16Float => "rgba16float"
		R32Float => "r32float"
		Depth32 => "depth32float"
	}

# The owner on the wire: "task", "app" or "surface ID".
owner_text : GpuDevice.Owner -> Str
owner_text = |o|
	match o {
		Task => "task"
		App => "app"
		Surface(sf) => "surface ${sf.id.to_str()}"
	}

expect usage_bits([Storage, CopyDst]) == 33

expect owner_text(App) == "app"

expect {
	a = { status: 200, num: 4, text: "320\t200", body: [] }
	match surface_of(a, Storage) {
		Ok(sf) => sf.id == 4 and sf.width == 320 and sf.height == 200
		Err(_) => Bool.False
	}
}

expect error_of({ status: 9, num: 0, text: "stale handle 7", body: [] }) == Invalid("stale handle 7")

expect error_of({ status: 3, num: 0, text: "no WebGPU", body: [] }) == Unsupported("no WebGPU")
