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

	## A sampler. A host with no render path answers `Unsupported`.
	Sampler := { id : U64 }

	## The GPU picture of an element, in device pixels. `Storage`: a kernel writes it
	## (`Gpu.Bind` `Surf`), `frame!` shows it.
	Surface := { id : U64, width : U32, height : U32, mode : GpuDevice.Mode }

	## `Indirect`: the arguments of an indirect draw or dispatch.
	Usage : [Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]

	## `Transient` goes with `Target` alone, for a picture that no pass keeps: each pass clears it and drops it at its
	## end, such as the depth of a frame or its picture with 4 samples. The GPU of a phone holds it in its tiles, and it
	## takes no memory. A pass that keeps such a texture is an error.
	TextureUsage : [Sampled, StorageWrite, Target, CopySrc, CopyDst, Transient]

	## The depth formats `Depth32` and `Depth24Stencil8` take no initial data. The `Bc` and
	## `Astc` formats and `EacRg11` store blocks of 4x4 texels in 16 bytes. They need
	## `Render.Caps.bc` or `Render.Caps.astc`, and a size that is a multiple of 4. `EacRg11` has
	## two channels, as `Bc5`, on the devices with ASTC. `Rg11b10Float` can be a `Target` only with
	## `Render.Caps.rg11b10`. `Screen` is the format of the surface, as in `Render.Shape`. Only
	## `follow!` takes it.
	Format : [Rgba8, Rgba8Srgb, Rgba16Float, R32Float, Depth32, R8, Rg8, Rg16Float, Bgra8, Bgra8Srgb, Rgba32Float, Depth24Stencil8, Rg11b10Float, Bc5, Bc7, Bc7Srgb, Astc4x4, Astc4x4Srgb, EacRg11, Screen]
	Wrap : [Clamp, Repeat, Mirror]

	## `None`: a normal sampler. Else a comparison sampler with this function.
	Compare : [None, Less, LessEqual, Equal, GreaterEqual, Greater, NotEqual, Always, Never]
	Dimension : [D2, D2Array, Cube, D3]
	Mode : [Storage, Target]

	## Who frees a resource. `Task`: the end of the task scope that made it, also a
	## cancel. `Surface(s)`: the removal of the element of `s`. `App`: `free!`, or the device.
	Owner : [Task, App, Surface(GpuDevice.Surface)]

	## The one error of `GpuDevice`, `Gpu` and `Render`. `Invalid`: the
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

	## A texture. Empty bytes: no initial data. Else the levels in order (level 0 first; with
	## `generate_mips` level 0 only), in each level the slices (layers, cube faces +X, -X, +Y,
	## -Y, +Z, -Z, or z = 0 first), in each slice the rows top to bottom, tightly packed.
	## Defaults: `dimension` D2, `layers` 1, `depth` 1, `samples` 1, `mips` 1, `generate_mips`
	## False. `Invalid` for a wrong value (a 0 count, `layers` without D2Array or Cube, `depth`
	## without D3, too many mips, a byte length that does not match); `Unsupported` for a
	## format, usage or sample count that the host cannot make, and for bytes in a depth format.
	texture! : GpuDevice(s), { width : U32, height : U32, format : GpuDevice.Format, usage : List(GpuDevice.TextureUsage), dimension ?: GpuDevice.Dimension, layers ?: U32, depth ?: U32, samples ?: U8, mips ?: U32, generate_mips ?: Bool, owner : GpuDevice.Owner }, List(U8) => Try(GpuDevice.Texture, GpuDevice.Error)
	texture! = |d, o, bytes| {
		t = {
			width: o.width,
			height: o.height,
			format: o.format,
			dimension: o.?dimension ?? D2,
			layers: o.?layers ?? 1,
			depth: o.?depth ?? 1,
			samples: o.?samples ?? 1,
			mips: o.?mips ?? 1,
			generate: o.?generate_mips ?? Bool.False,
		}
		match texture_check(t, bytes.len()) {
			Err(why) => Err(Invalid(why))
			Ok({}) => {
				size = o.width.to_u64().shl_wrap(32).bitwise_or(o.height.to_u64())
				bits = o.usage.fold(0.U64, |acc, u| acc.bitwise_or(texture_usage_bit(u)))
				a = d.io.op!(131, size, texture_text(t, bits, owner_text(o.owner)), bytes)
				if (a.status == 200) Ok({ id: a.num, width: o.width, height: o.height, format: o.format }) else Err(error_of(a))
			}
		}
	}

	## A sampler. `filter` is for magnification, minification and the mip level. Defaults:
	## `wrap_u`, `wrap_v`, `wrap_w` the `wrap`, `compare` None, `anisotropy` 1, `lod_min` 0,
	## `lod_max` 32. `Invalid` for `anisotropy` 0, `anisotropy` above 1 with `Nearest`, a
	## `lod_min` below 0 or above `lod_max`. A host with no render path answers `Unsupported`.
	sampler! : GpuDevice(s), { filter : [Nearest, Linear], wrap : GpuDevice.Wrap, wrap_u ?: GpuDevice.Wrap, wrap_v ?: GpuDevice.Wrap, wrap_w ?: GpuDevice.Wrap, compare ?: GpuDevice.Compare, anisotropy ?: U8, lod_min ?: F32, lod_max ?: F32 } => Try(GpuDevice.Sampler, GpuDevice.Error)
	sampler! = |d, o| {
		sp = {
			filter: o.filter,
			wrap_u: o.?wrap_u ?? o.wrap,
			wrap_v: o.?wrap_v ?? o.wrap,
			wrap_w: o.?wrap_w ?? o.wrap,
			compare: o.?compare ?? None,
			anisotropy: o.?anisotropy ?? 1,
			lod_min: o.?lod_min ?? 0,
			lod_max: o.?lod_max ?? 32,
		}
		match sampler_check(sp) {
			Err(why) => Err(Invalid(why))
			Ok({}) => {
				a = d.io.op!(132, 0, "${sampler_text(sp)}\t${render_mark}", [])
				if (a.status == 200) Ok({ id: a.num }) else Err(error_of(a))
			}
		}
	}

	## The surface of the element named `name`, in `Target` mode: render passes (`Encoder`) draw
	## into its screen texture. A name is `Storage` or `Target`, not both (`Invalid`). A host
	## with no render path answers `Unsupported`.
	target! : GpuDevice(s), Str => Try(GpuDevice.Surface, GpuDevice.Error)
	target! = |d, name| surface_of(d.io.op!(133, 0, "${name}\t${render_mark}", []), Target)

	## The `Io` that opened the device, for the modules of core that upload to it.
	host : GpuDevice(s) -> Io(s)
	host = |d| d.io

	## A 2D texture whose size is `scale` times the size of the surface, rounded down, and at
	## least 1. The host makes it again before the first list after a resize. The handle and the
	## bind groups that name it stay valid, and its contents are lost. The size in the handle is
	## the one at this call. With the format `Screen` it takes the format of the surface, also
	## after a resize, so a pass can resolve it into the surface. A pipeline that draws into it
	## has a colour target `Screen`. The surface owns the texture, and `free!` can free it earlier.
	follow! : GpuDevice(s), GpuDevice.Surface, { scale : F32, format : GpuDevice.Format, usage : List(GpuDevice.TextureUsage), samples ?: U8, mips ?: U32 } => Try(GpuDevice.Texture, GpuDevice.Error)
	follow! = |d, sf, o| {
		bits = o.usage.fold(0.U64, |acc, u| acc.bitwise_or(texture_usage_bit(u)))
		t = { width: 0, height: 0, format: o.format, dimension: D2, layers: 1, depth: 1, samples: o.?samples ?? 1, mips: o.?mips ?? 1, generate: Bool.False }
		if o.scale > 0 {
			a = d.io.op!(131, 0, follow_text(t, bits, sf, o.scale), [])
			made = surface_of(a, Target)?
			Ok({ id: made.id, width: made.width, height: made.height, format: o.format })
		} else {
			Err(Invalid("scale ${o.scale.to_str()}"))
		}
	}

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

	## For the modules over the device (`Gpu`, `Render`): one GPU kind on the io of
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

# Sent with kinds 132 and 133: `boink build` (`render_mark` there) puts render.js in the web site
# of an app whose wasm holds it.
render_mark : Str
render_mark = "boink:core.Render"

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

# Kinds 128, 129, 133: 200 with `num` the surface and `text` "W\tH", and for kind 133 the format.
surface_of : Io.Answer, GpuDevice.Mode -> Try(GpuDevice.Surface, GpuDevice.Error)
surface_of = |a, mode|
	if a.status != 200 {
		Err(error_of(a))
	} else {
		parts = a.text.split_on("\t")
		w = U32.from_str(parts.first() ?? "") ?? 0
		h = U32.from_str(parts.get(1) ?? "") ?? 0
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
					Indirect => 64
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
		Transient => 32
	}

# Kinds 131 and 132 send each tag by its Roc name (6.5).
format_text : GpuDevice.Format -> Str
format_text = |f|
	match f {
		Rgba8 => "Rgba8"
		Rgba8Srgb => "Rgba8Srgb"
		Rgba16Float => "Rgba16Float"
		R32Float => "R32Float"
		Depth32 => "Depth32"
		R8 => "R8"
		Rg8 => "Rg8"
		Rg16Float => "Rg16Float"
		Bgra8 => "Bgra8"
		Bgra8Srgb => "Bgra8Srgb"
		Rgba32Float => "Rgba32Float"
		Depth24Stencil8 => "Depth24Stencil8"
		Rg11b10Float => "Rg11b10Float"
		Bc5 => "Bc5"
		Bc7 => "Bc7"
		Bc7Srgb => "Bc7Srgb"
		Astc4x4 => "Astc4x4"
		Astc4x4Srgb => "Astc4x4Srgb"
		EacRg11 => "EacRg11"
		Screen => "Screen"
	}

# Bytes per texel, or per block for a compressed format. 0 for a format with no initial data.
texel_bytes : GpuDevice.Format -> U64
texel_bytes = |f|
	match f {
		R8 => 1
		Rg8 => 2
		Rgba8 | Rgba8Srgb | Bgra8 | Bgra8Srgb | Rg16Float | R32Float => 4
		Rgba16Float => 8
		Rgba32Float => 16
		Rg11b10Float => 4
		Bc5 | Bc7 | Bc7Srgb | Astc4x4 | Astc4x4Srgb | EacRg11 => 16
		Depth32 | Depth24Stencil8 | Screen => 0
	}

# Texels on one side of a block. 1 for a format without blocks.
block_side : GpuDevice.Format -> U64
block_side = |f|
	match f {
		Bc5 | Bc7 | Bc7Srgb | Astc4x4 | Astc4x4Srgb | EacRg11 => 4
		_ => 1
	}

dimension_text : GpuDevice.Dimension -> Str
dimension_text = |m|
	match m {
		D2 => "D2"
		D2Array => "D2Array"
		Cube => "Cube"
		D3 => "D3"
	}

# The fields of kind 131, the defaults filled in.
TextureSpec : { width : U32, height : U32, format : GpuDevice.Format, dimension : GpuDevice.Dimension, layers : U32, depth : U32, samples : U8, mips : U32, generate : Bool }

# Size `n` at level `i`: max(1, n >> i).
at_level : U32, U32 -> U64
at_level = |n, i| {
	m = if (i >= 32) 0 else n.shr_zf_wrap(i.to_u8_wrap())
	if (m == 0) 1 else m.to_u64()
}

# The number of levels of the full chain of the largest size (the depth counts for D3 only).
full_mips : TextureSpec -> U32
full_mips = |t| {
	wh = if (t.width > t.height) t.width else t.height
	big = if (t.dimension == D3 and t.depth > wh) t.depth else wh
	var $n = 1.U32
	var $s = big
	while $s > 1 {
		$s = $s.shr_zf_wrap(1)
		$n = $n + 1
	}
	$n
}

# The byte length of the upload (6.4): the levels sent, each slice of each level, tight rows.
upload_len : TextureSpec -> U64
upload_len = |t| {
	px = texel_bytes(t.format)
	side = block_side(t.format)
	blocks = |texels| (texels + side - 1) // side
	levels = if (t.generate) 1 else t.mips
	var $sum = 0.U64
	var $i = 0.U32
	while $i < levels {
		slices =
			match t.dimension {
				D2 => 1
				D2Array => t.layers.to_u64()
				Cube => 6 * t.layers.to_u64()
				D3 => at_level(t.depth, $i)
			}
		$sum = $sum + blocks(at_level(t.width, $i)) * blocks(at_level(t.height, $i)) * slices * px
		$i = $i + 1
	}
	$sum
}

# The wrong values of kind 131 (status 9 before the host). A depth format with bytes, a format
# and usage pair or a sample count that the device cannot make are for the host (status 3).
texture_check : TextureSpec, U64 -> Try({}, Str)
texture_check = |t, len|
	if t.format == Screen {
		Err("the format Screen is only for follow!")
	} else if t.width == 0 or t.height == 0 {
		Err("a ${t.width.to_str()}x${t.height.to_str()} texture")
	} else if t.layers == 0 or t.depth == 0 or t.samples == 0 or t.mips == 0 {
		Err("a texture count of 0 (layers, depth, samples or mips)")
	} else if t.layers != 1 and t.dimension != D2Array and t.dimension != Cube {
		Err("layers ${t.layers.to_str()} need D2Array or Cube")
	} else if t.depth != 1 and t.dimension != D3 {
		Err("depth ${t.depth.to_str()} needs D3")
	} else if t.dimension == Cube and t.width != t.height {
		Err("a Cube texture needs width = height")
	} else if t.samples > 1 and (t.dimension != D2 or t.mips != 1 or len > 0) {
		Err("samples ${t.samples.to_str()} need D2, one mip level and no initial data")
	} else if t.mips > full_mips(t) {
		Err("${t.mips.to_str()} mips, the full chain is ${full_mips(t).to_str()}")
	} else if block_side(t.format) > 1 and (t.width % 4 != 0 or t.height % 4 != 0) {
		Err("a ${t.width.to_str()}x${t.height.to_str()} texture of blocks of 4x4")
	} else if t.generate and block_side(t.format) > 1 {
		Err("generate_mips cannot make levels of ${format_text(t.format)}")
	} else if t.generate and len == 0 {
		Err("generate_mips needs the bytes of level 0")
	} else if len > 0 and texel_bytes(t.format) > 0 and len != upload_len(t) {
		Err("${len.to_str()} bytes for a ${format_text(t.format)} texture of ${upload_len(t).to_str()} bytes")
	} else {
		Ok({})
	}

# Kind 131 `text`: "FORMAT\tUSAGE\tMIPS\tOWNER\tDIMENSION\tLAYERS\tDEPTH\tSAMPLES\tGENERATE".
texture_text : TextureSpec, U64, Str -> Str
texture_text = |t, bits, owner|
	Str.join_with([format_text(t.format), bits.to_str(), t.mips.to_str(), owner, dimension_text(t.dimension), t.layers.to_str(), t.depth.to_str(), t.samples.to_str(), if (t.generate) "1" else "0"], "\t")

# Kind 131 `text` of `follow!`: the nine fields of `texture_text` and "SURFACE SCALE", with `num`
# 0 and an empty `body`. The answer has the size in `text`, "W\tH".
follow_text : TextureSpec, U64, GpuDevice.Surface, F32 -> Str
follow_text = |t, bits, sf, scale| "${texture_text(t, bits, owner_text(Surface(sf)))}\t${sf.id.to_str()} ${scale.to_str()}"

# The fields of kind 132, the defaults filled in.
SamplerSpec : { filter : [Nearest, Linear], wrap_u : GpuDevice.Wrap, wrap_v : GpuDevice.Wrap, wrap_w : GpuDevice.Wrap, compare : GpuDevice.Compare, anisotropy : U8, lod_min : F32, lod_max : F32 }

wrap_text : GpuDevice.Wrap -> Str
wrap_text = |w|
	match w {
		Clamp => "Clamp"
		Repeat => "Repeat"
		Mirror => "Mirror"
	}

compare_text : GpuDevice.Compare -> Str
compare_text = |c|
	match c {
		None => "None"
		Less => "Less"
		LessEqual => "LessEqual"
		Equal => "Equal"
		GreaterEqual => "GreaterEqual"
		Greater => "Greater"
		NotEqual => "NotEqual"
		Always => "Always"
		Never => "Never"
	}

# The wrong values of kind 132 (status 9 before the host).
sampler_check : SamplerSpec -> Try({}, Str)
sampler_check = |sp|
	if sp.anisotropy == 0 {
		Err("anisotropy 0")
	} else if sp.anisotropy > 1 and sp.filter == Nearest {
		Err("anisotropy ${sp.anisotropy.to_str()} needs filter Linear")
	} else if sp.lod_min < 0 or sp.lod_min > sp.lod_max {
		Err("lod_min ${sp.lod_min.to_str()} and lod_max ${sp.lod_max.to_str()}")
	} else {
		Ok({})
	}

# Kind 132 `text`: "FILTER\tWRAP_U\tWRAP_V\tWRAP_W\tCOMPARE\tANISOTROPY\tLOD_MIN\tLOD_MAX".
sampler_text : SamplerSpec -> Str
sampler_text = |sp| {
	f =
		match sp.filter {
			Nearest => "Nearest"
			Linear => "Linear"
		}
	Str.join_with([f, wrap_text(sp.wrap_u), wrap_text(sp.wrap_v), wrap_text(sp.wrap_w), compare_text(sp.compare), sp.anisotropy.to_str(), sp.lod_min.to_str(), sp.lod_max.to_str()], "\t")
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

expect usage_bits([Indirect]) == 64

# Kind 131 checks (status 9 before the host).
tex : TextureSpec
tex = { width: 4, height: 2, format: Rgba8, dimension: D2, layers: 1, depth: 1, samples: 1, mips: 1, generate: Bool.False }

expect texture_check(tex, 32) == Ok({})

expect texture_check(tex, 0) == Ok({})

expect texture_check({ ..tex, width: 0 }, 0) == Err("a 0x2 texture")

expect texture_check({ ..tex, height: 0 }, 0) == Err("a 4x0 texture")

expect texture_check({ ..tex, layers: 0, dimension: D2Array }, 0).is_err()

expect texture_check({ ..tex, depth: 0, dimension: D3 }, 0).is_err()

expect texture_check({ ..tex, samples: 0 }, 0).is_err()

expect texture_check({ ..tex, mips: 0 }, 0).is_err()

expect texture_check({ ..tex, layers: 2 }, 0) == Err("layers 2 need D2Array or Cube")

expect texture_check({ ..tex, layers: 2, dimension: D2Array }, 64) == Ok({})

expect texture_check({ ..tex, depth: 3 }, 0) == Err("depth 3 needs D3")

expect texture_check({ ..tex, width: 2, dimension: Cube }, 6 * 16) == Ok({})

expect texture_check({ ..tex, dimension: Cube }, 0) == Err("a Cube texture needs width = height")

expect texture_check({ ..tex, samples: 4 }, 0) == Ok({})

expect texture_check({ ..tex, samples: 4, mips: 2 }, 0).is_err()

expect texture_check({ ..tex, samples: 4, dimension: D2Array }, 0).is_err()

expect texture_check({ ..tex, samples: 4 }, 32).is_err()

expect texture_check({ ..tex, mips: 3 }, 0) == Ok({})

expect texture_check({ ..tex, mips: 4 }, 0) == Err("4 mips, the full chain is 3")

expect texture_check({ ..tex, width: 2, height: 2, depth: 8, dimension: D3, mips: 4 }, 0) == Ok({})

expect texture_check({ ..tex, generate: Bool.True, mips: 3 }, 0) == Err("generate_mips needs the bytes of level 0")

expect texture_check({ ..tex, generate: Bool.True, mips: 3 }, 32) == Ok({})

expect texture_check(tex, 31) == Err("31 bytes for a Rgba8 texture of 32 bytes")

# A depth format with bytes is the host's (status 3).
expect texture_check({ ..tex, format: Depth32 }, 32) == Ok({})

# The byte layout: levels 4x2, 2x1, 1x1 of Rgba8 = 32 + 8 + 4.
expect upload_len({ ..tex, mips: 3 }) == 44

expect upload_len({ ..tex, format: R8, dimension: D2Array, layers: 3, mips: 2 }) == 3 * 8 + 3 * 2

expect upload_len({ ..tex, format: Rg8, width: 2, height: 2, dimension: Cube, layers: 1 }) == 6 * 8

# D3: the depth halves with the level, the layers do not.
expect upload_len({ ..tex, format: R8, width: 2, height: 2, depth: 4, dimension: D3, mips: 3 }) == 16 + 2 + 1

expect upload_len({ ..tex, format: Rgba32Float, mips: 3, generate: Bool.True }) == 128

expect texture_text({ ..tex, mips: 3, generate: Bool.True }, 9, "app") == "Rgba8\t9\t3\tapp\tD2\t1\t1\t1\t1"

expect follow_text({ ..tex, format: Depth32, samples: 4 }, 4, { id: 6, width: 9, height: 9, mode: Target }, 0.5) == "Depth32\t4\t1\tsurface 6\tD2\t1\t1\t4\t0\t6 0.5"

expect follow_text({ ..tex, format: Screen, samples: 4 }, 4, { id: 6, width: 9, height: 9, mode: Target }, 1) == "Screen\t4\t1\tsurface 6\tD2\t1\t1\t4\t0\t6 1"

expect texture_check({ ..tex, format: Screen }, 0) == Err("the format Screen is only for follow!")

# A level smaller than a block takes a whole block: 8x4, 4x2, 2x1.
expect upload_len({ ..tex, format: Bc7, width: 8, height: 4, mips: 3 }) == 32 + 16 + 16

expect texture_check({ ..tex, format: Astc4x4, height: 4 }, 16) == Ok({})

expect texture_check({ ..tex, format: EacRg11, height: 4 }, 16) == Ok({})

expect texture_check({ ..tex, format: Bc5 }, 0) == Err("a 4x2 texture of blocks of 4x4")

expect texture_check({ ..tex, format: Bc7Srgb, height: 4, generate: Bool.True }, 16).is_err()

expect texture_check({ ..tex, format: Rg11b10Float }, 32) == Ok({})

expect full_mips({ ..tex, width: 1, height: 1 }) == 1

# Kind 132 checks (status 9 before the host).
smp : SamplerSpec
smp = { filter: Linear, wrap_u: Clamp, wrap_v: Repeat, wrap_w: Mirror, compare: None, anisotropy: 1, lod_min: 0, lod_max: 32 }

expect sampler_check(smp) == Ok({})

expect sampler_check({ ..smp, anisotropy: 0 }) == Err("anisotropy 0")

expect sampler_check({ ..smp, anisotropy: 8 }) == Ok({})

expect sampler_check({ ..smp, anisotropy: 8, filter: Nearest }) == Err("anisotropy 8 needs filter Linear")

expect sampler_check({ ..smp, lod_min: 4, lod_max: 2 }).is_err()

expect sampler_check({ ..smp, lod_min: -1 }).is_err()

expect sampler_check({ ..smp, lod_min: 2, lod_max: 2 }) == Ok({})

expect sampler_text({ ..smp, compare: LessEqual }) == "Linear\tClamp\tRepeat\tMirror\tLessEqual\t1\t0\t32"
