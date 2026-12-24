app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# The shared GPU spec list (docs/design/gpu-worker-design.md 9.1, the GPU part) on one app, for
# tests/spec/specs/gpu_*.scm. Each button runs one group and writes one line into the log:
#   #kinds    open, upload and read, write, a doubling kernel, a grid dispatch, a stride mismatch,
#             a bad WGSL source, a stale handle, kinds 132 and 133
#   #hold     a task under key "hold" makes a `Task` buffer, keeps it in the model, and sleeps;
#   #stop     cancels "hold"; #probe reads the kept buffer from another task: `Invalid` (freed)
#   #long     a dispatch of a long kernel under key "long"; #stop-long cancels it; #after runs
#             a doubling kernel after it (the device still works)
#   #surface  the surface of `<canvas data-gpu="pic">` twice (one id), its size, one frame
#   #textures a Depth32 Target and Sampled texture, round trips of R8 layers, a volume and
#             generated mips (a kernel reads them back), the `Indirect` usage, `Invalid` for a
#             wrong field, `Unsupported` for bytes in a depth format, an R8 storage texture,
#             generated mips of R32Float and 2 samples, and every kind of 138 to 149 that no
#             stage 1 host has (136 and 137 have the groups below)
#   #commands command lists (`Gpu.submit!`, kind 136): list order, the dispatch forms, windows,
#             the usage rule, the write order, copies, clears, reads, all or nothing, the long
#             form, an indirect draw; `Gpu.limits!` (137)
#   #atomics  atomic and workgroup kernels in command lists: a histogram, a workgroup scan, an
#             append, a histogram in a window, atomicLoad, atomicMax, atomicCompareExchangeWeak
Model : { log : List(Str), kept : List(GpuDevice.Buffer) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { log: [], kept: [] }

note! : Io(Model), Str => {}
note! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

# A group: its line, or the error as a line.
group! : Io(Model), (Io(Model) => Try(Str, GpuDevice.Error)) => Try({}, [Canceled])
group! = |io, f!|
	match f!(io) {
		Ok(line) => {
			note!(io, line)
			Ok({})
		}
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			note!(io, GpuDevice.message(e))
			Ok({})
		}
	}

u32s : List(U32) -> List(U8)
u32s = |ws| ws.fold([], |acc, w| acc.concat([w.to_u8_wrap(), w.shr_zf_wrap(8).to_u8_wrap(), w.shr_zf_wrap(16).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]))

words : List(U8) -> Str
words = |bytes| {
	var $out = []
	var $i = 0
	while $i + 4 <= bytes.len() {
		byte = |k| (bytes.get($i + k) ?? 0).to_u32().shl_wrap(8 * k.to_u8_wrap())
		w = byte(0).bitwise_or(byte(1)).bitwise_or(byte(2)).bitwise_or(byte(3))
		$out = $out.append(w.to_str())
		$i = $i + 4
	}
	Str.join_with($out, ",")
}

lines : List(Str) -> Str
lines = |ls| Str.join_with(ls, "\n")

doubler : Gpu.Kernel
doubler = {
	contract: 1,
	source: lines([
		"@group(0) @binding(0) var<storage, read_write> v : array<u32>;",
		"@compute @workgroup_size(64)",
		"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
		"  if (id.x < arrayLength(&v)) { v[id.x] = v[id.x] * 2u; }",
		"}",
	]),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: ReadWrite, stride: 4 }],
}

# v[z * 12 + y * 3 + x] = 100 z + 10 y + x, on a grid of 3 by 4 by 2.
cells : Gpu.Kernel
cells = {
	contract: 1,
	source: lines([
		"@group(0) @binding(0) var<storage, read_write> v : array<u32>;",
		"@compute @workgroup_size(64)",
		"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
		"  if (id.x < 3u && id.y < 4u && id.z < 2u) { v[id.z * 12u + id.y * 3u + id.x] = 100u * id.z + 10u * id.y + id.x; }",
		"}",
	]),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: ReadWrite, stride: 4 }],
}

# A loop of `n` steps per item (binding 1: [n]), long enough to cancel during it.
spin : Gpu.Kernel
spin = {
	contract: 1,
	source: lines([
		"@group(0) @binding(0) var<storage, read_write> v : array<u32>;",
		"@group(0) @binding(1) var<storage, read> n : array<u32>;",
		"@compute @workgroup_size(64)",
		"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
		"  if (id.x >= arrayLength(&v)) { return; }",
		"  var x = v[id.x];",
		"  for (var i = 0u; i < n[0]; i = i + 1u) { x = x * 1664525u + 1013904223u; }",
		"  v[id.x] = x;",
		"}",
	]),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: ReadWrite, stride: 4 }, { slot: 1, access: Read, stride: 4 }],
}

# Reads every texel of an R8 texture into `out`, level by level, then slice, row and column.
reader : Str, Str, Str -> Gpu.Kernel
reader = |ty, loops, load| {
	contract: 1,
	source: lines([
		"@group(0) @binding(0) var t : ${ty}<f32>;",
		"@group(0) @binding(1) var<storage, read_write> out : array<u32>;",
		"@compute @workgroup_size(1)",
		"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
		"  var n = 0u;",
		"  for (var l = 0u; l < u32(textureNumLevels(t)); l = l + 1u) {",
		"    let d = textureDimensions(t, l);",
		loops,
		"      out[n] = u32(round(${load}.r * 255.0));",
		"      n = n + 1u;",
		"    }}}",
		"  }",
		"}",
	]),
	entry: "main",
	workgroup: 1,
	bindings: [{ slot: 0, access: Surface, stride: 0 }, { slot: 1, access: ReadWrite, stride: 4 }],
}

layers_reader : Gpu.Kernel
layers_reader = reader("texture_2d_array", "    for (var k = 0u; k < u32(textureNumLayers(t)); k = k + 1u) { for (var y = 0u; y < d.y; y = y + 1u) { for (var x = 0u; x < d.x; x = x + 1u) {", "textureLoad(t, vec2u(x, y), k, l)")

volume_reader : Gpu.Kernel
volume_reader = reader("texture_3d", "    for (var z = 0u; z < d.z; z = z + 1u) { for (var y = 0u; y < d.y; y = y + 1u) { for (var x = 0u; x < d.x; x = x + 1u) {", "textureLoad(t, vec3u(x, y, z), l)")

plain_reader : Gpu.Kernel
plain_reader = reader("texture_2d", "    for (var k = 0u; k < 1u; k = k + 1u) { for (var y = 0u; y < d.y; y = y + 1u) { for (var x = 0u; x < d.x; x = x + 1u) {", "textureLoad(t, vec2u(x, y), l)")

# The texels of `t` as the kernel `k` reads them (`n` of them).
texels! : Gpu(Model), Gpu.Kernel, GpuDevice.Texture, U64 => Try(Str, GpuDevice.Error)
texels! = |gpu, k, t, n| {
	out = gpu.buffer!({ size: 4 * n, usage: [Storage], owner: Task })?
	p = gpu.pipeline!(k)?
	gpu.dispatch!(p, [Tex(t), Buf(out)], 1)?
	Ok(words(gpu.read!(out, 0, 4 * n)?))
}

# The name of an answer that is not a texture: its error, or "made".
answer_name : Try(GpuDevice.Texture, GpuDevice.Error) -> Str
answer_name = |r|
	match r {
		Ok(_) => "made"
		Err(Invalid(_)) => "invalid"
		Err(Unsupported(_)) => "unsupported"
		Err(e) => GpuDevice.message(e)
	}

textures! : Io(Model) => Try(Str, GpuDevice.Error)
textures! = |io| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	depth = answer_name(device.texture!({ width: 4, height: 4, format: Depth32, usage: [Target, Sampled], owner: Task }, []))
	layered = device.texture!({ width: 2, height: 2, format: R8, usage: [Sampled], dimension: D2Array, layers: 2, mips: 2, owner: Task }, [10, 20, 30, 40, 50, 60, 70, 80, 90, 100])?
	layers = texels!(gpu, layers_reader, layered, 10)?
	cube = device.texture!({ width: 2, height: 2, format: Rg8, usage: [Sampled], dimension: Cube, owner: Task }, List.repeat(7, 48))?
	cube_ok = if (cube.width == 2) "cube made" else "cube not made"
	box = device.texture!({ width: 2, height: 2, format: R8, usage: [Sampled], dimension: D3, depth: 2, mips: 2, owner: Task }, [1, 2, 3, 4, 5, 6, 7, 8, 9])?
	volume = texels!(gpu, volume_reader, box, 9)?
	made = device.texture!({ width: 2, height: 2, format: R8, usage: [Sampled], mips: 2, generate_mips: Bool.True, owner: Task }, [0, 100, 200, 100])?
	generated = texels!(gpu, plain_reader, made, 5)?
	indirect = device.buffer!({ size: 16, usage: [Indirect, Storage], owner: Task })
	indirect_ok = if (indirect.is_ok()) "indirect made" else "indirect not made"
	wrong = answer_name(device.texture!({ width: 2, height: 2, format: R8, usage: [Sampled], layers: 2, owner: Task }, []))
	depth_bytes = answer_name(device.texture!({ width: 1, height: 1, format: Depth32, usage: [Sampled], owner: Task }, [0, 0, 0, 0]))
	storage = answer_name(device.texture!({ width: 2, height: 2, format: R8, usage: [StorageWrite], owner: Task }, []))
	float_mips = answer_name(device.texture!({ width: 2, height: 2, format: R32Float, usage: [Sampled], mips: 2, generate_mips: Bool.True, owner: Task }, List.repeat(0, 16)))
	samples = answer_name(device.texture!({ width: 2, height: 2, format: Rgba8, usage: [Target], samples: 2, owner: Task }, []))
	sampler =
		match device.sampler!({ filter: Nearest, wrap: Repeat, anisotropy: 4 }) {
			Err(Invalid(_)) => "sampler invalid"
			_ => "sampler not invalid"
		}
	var $missing = []
	# 136 and 137 (`Gpu.submit!`, `Gpu.limits!`) have their own specs (gpu_commands.scm).
	for k in [138, 139, 143, 144, 145, 146, 147, 148, 149] {
		match device.op!(k, 0, "", []) {
			Err(Unsupported(_)) => {}
			_ => {
				$missing = $missing.append(k.to_str())
			}
		}
	}
	missing = $missing
	others = if (missing.is_empty()) "138 to 149 unsupported" else "answered: ${Str.join_with(missing, ",")}"
	Ok("depth target ${depth}; layers ${layers}; ${cube_ok}; volume ${volume}; generated ${generated}; ${indirect_ok}; layers on D2 ${wrong}; depth bytes ${depth_bytes}; r8 storage ${storage}; R32Float mips ${float_mips}; 2 samples ${samples}; ${sampler}; ${others}")
}

kinds! : Io(Model) => Try(Str, GpuDevice.Error)
kinds! = |io| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	b = gpu.upload!({ usage: [Storage], owner: App }, u32s([1, 2, 3, 4]))?
	gpu.write!(b, 8, u32s([30]))?
	round = words(gpu.read!(b, 0, 16)?)
	p = gpu.pipeline!(doubler)?
	gpu.dispatch!(p, [Buf(b)], 4)?
	doubled = words(gpu.read!(b, 0, 16)?)
	g = gpu.buffer!({ size: 96, usage: [Storage], owner: App })?
	pc = gpu.pipeline!(cells)?
	gpu.dispatch_grid!(pc, [Buf(g)], { x: 3, y: 4, z: 2 })?
	grid = gpu.read!(g, 0, 96)?
	grid_ok = if (words(grid) == "0,1,2,10,11,12,20,21,22,30,31,32,100,101,102,110,111,112,120,121,122,130,131,132") "grid ok" else "grid ${words(grid)}"
	odd = gpu.upload!({ usage: [Storage], owner: App }, [1, 2, 3, 4, 5, 6])?
	stride =
		match gpu.dispatch!(p, [Buf(odd)], 1) {
			Err(Invalid(_)) => "stride invalid"
			_ => "stride not invalid"
		}
	bad =
		match gpu.pipeline!({ ..doubler, source: "fn main( {" }) {
			Err(Invalid(_)) => "source invalid"
			_ => "source not invalid"
		}
	gpu.free!(b.id)
	stale =
		match gpu.read!(b, 0, 4) {
			Err(Invalid(_)) => "stale invalid"
			_ => "stale not invalid"
		}
	sampler =
		match device.sampler!({ filter: Nearest, wrap: Clamp }) {
			Ok(_) => "132 made"
			Err(Unsupported(_)) => "132 unsupported"
			Err(_) => "132 failed"
		}
	target =
		match device.target!("pic") {
			Ok(_) => "133 made"
			Err(Unsupported(_)) => "133 unsupported"
			Err(_) => "133 failed"
		}
	Ok("read ${round}; doubled ${doubled}; ${grid_ok}; ${stride}; ${bad}; ${stale}; ${sampler}; ${target}")
}

hold! : Io(Model) => Try({}, [Canceled])
hold! = |io| {
	r =
		match GpuDevice.open!(io) {
			Ok(device) =>
				match device.buffer!({ size: 16, usage: [Storage], owner: Task }) {
					Ok(b) => {
						io.write!(|m| { ..m, kept: [b], log: m.log.append("holding") })
						Ok({})
					}
					Err(e) => Err(e)
				}
			Err(e) => Err(e)
		}
	match r {
		Ok({}) => io.sleep!(600000)
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			note!(io, GpuDevice.message(e))
			Ok({})
		}
	}
}

probe! : Io(Model) => Try(Str, GpuDevice.Error)
probe! = |io| {
	device = GpuDevice.open!(io)?
	kept = io.read!(|m| m.kept)
	match kept.first() {
		Ok(b) =>
			match device.read!(b, 0, 4) {
				Err(Invalid(_)) => Ok("the task buffer is freed")
				Err(e) => Err(e)
				Ok(_) => Ok("the task buffer is still there")
			}
		Err(_) => Ok("no kept buffer")
	}
}

long! : Io(Model) => Try({}, [Canceled])
long! = |io| {
	note!(io, "long started")
	group!(
		io,
		|t| {
			device = GpuDevice.open!(t)?
			gpu = Gpu.on(device)
			v = gpu.buffer!({ size: 4 * 65536, usage: [Storage], owner: Task })?
			n = gpu.upload!({ usage: [Storage], owner: Task }, u32s([20000]))?
			p = gpu.pipeline!(spin)?
			gpu.dispatch!(p, [Buf(v), Buf(n)], 65536)?
			gpu.dispatch!(p, [Buf(v), Buf(n)], 65536)?
			Ok("long ended")
		},
	)
}

after! : Io(Model) => Try(Str, GpuDevice.Error)
after! = |io| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	b = gpu.upload!({ usage: [Storage], owner: Task }, u32s([5, 6]))?
	p = gpu.pipeline!(doubler)?
	gpu.dispatch!(p, [Buf(b)], 2)?
	Ok("after the cancel: ${words(gpu.read!(b, 0, 8)?)}")
}

surface! : Io(Model) => Try(Str, GpuDevice.Error)
surface! = |io| {
	device = GpuDevice.open!(io)?
	a = device.surface!("pic")?
	b = device.surface!("pic")?
	same = if (a.id == b.id) "one surface" else "two surfaces"
	device.frame!(a)?
	Ok("${same}; ${a.width.to_str()}x${a.height.to_str()}; framed")
}

# ------------------------------------------------------------ command lists (kind 136) and atomics

kernel : List(Str), U32, List(Gpu.Binding) -> Gpu.Kernel
kernel = |src, wg, bindings| { contract: 1, source: lines(src), entry: "main", workgroup: wg, bindings }

rw4 : U32 -> Gpu.Binding
rw4 = |slot| { slot, access: ReadWrite, stride: 4 }

r4 : U32 -> Gpu.Binding
r4 = |slot| { slot, access: Read, stride: 4 }

# v[i] = v[i] + 1.
adder : Gpu.Kernel
adder = kernel(["@group(0) @binding(0) var<storage, read_write> v : array<u32>;", "@compute @workgroup_size(64)", "fn main(@builtin(global_invocation_id) id : vec3<u32>) {", "  if (id.x < arrayLength(&v)) { v[id.x] = v[id.x] + 1u; }", "}"], 64, [rw4(0)])

# o[0] = p[0].
copy0 : Gpu.Kernel
copy0 = kernel(["@group(0) @binding(0) var<storage, read> p : array<u32>;", "@group(0) @binding(1) var<storage, read_write> o : array<u32>;", "@compute @workgroup_size(1)", "fn main() { o[0] = p[0]; }"], 1, [r4(0), rw4(1)])

# o[0] = p[0].x, with items of 8 bytes in binding 0.
copy2 : Gpu.Kernel
copy2 = kernel(["@group(0) @binding(0) var<storage, read> p : array<vec2<u32>>;", "@group(0) @binding(1) var<storage, read_write> o : array<u32>;", "@compute @workgroup_size(1)", "fn main() { o[0] = p[0].x; }"], 1, [{ slot: 0, access: Read, stride: 8 }, rw4(1)])

# a[0] = 5, c[0] = 6: two read_write bindings.
two_rw : Gpu.Kernel
two_rw = kernel(["@group(0) @binding(0) var<storage, read_write> a : array<u32>;", "@group(0) @binding(1) var<storage, read_write> c : array<u32>;", "@compute @workgroup_size(1)", "fn main() { a[0] = 5u; c[0] = 6u; }"], 1, [rw4(0), rw4(1)])

# bins[keys[i]] += 1, atomically.
histogram : Gpu.Kernel
histogram = kernel(["@group(0) @binding(0) var<storage, read> keys : array<u32>;", "@group(0) @binding(1) var<storage, read_write> bins : array<atomic<u32>>;", "@compute @workgroup_size(64)", "fn main(@builtin(global_invocation_id) id : vec3<u32>) {", "  if (id.x < arrayLength(&keys)) { atomicAdd(&bins[keys[id.x]], 1u); }", "}"], 64, [r4(0), rw4(1)])

# An exclusive scan of each workgroup of 256 items, in workgroup memory.
scan : Gpu.Kernel
scan = kernel(
	[
		"@group(0) @binding(0) var<storage, read> v : array<u32>;",
		"@group(0) @binding(1) var<storage, read_write> o : array<u32>;",
		"var<workgroup> s : array<u32, 256>;",
		"@compute @workgroup_size(256)",
		"fn main(@builtin(global_invocation_id) g : vec3<u32>, @builtin(local_invocation_id) l : vec3<u32>) {",
		"  s[l.x] = v[g.x];",
		"  workgroupBarrier();",
		"  var off = 1u;",
		"  loop {",
		"    if (off >= 256u) { break; }",
		"    var t = 0u;",
		"    if (l.x >= off) { t = s[l.x - off]; }",
		"    workgroupBarrier();",
		"    s[l.x] = s[l.x] + t;",
		"    workgroupBarrier();",
		"    off = off * 2u;",
		"  }",
		"  o[g.x] = s[l.x] - v[g.x];",
		"}",
	],
	256,
	[r4(0), rw4(1)],
)

# The even items, appended through an atomic counter.
append : Gpu.Kernel
append = kernel(["@group(0) @binding(0) var<storage, read> v : array<u32>;", "@group(0) @binding(1) var<storage, read_write> n : array<atomic<u32>>;", "@group(0) @binding(2) var<storage, read_write> o : array<u32>;", "@compute @workgroup_size(64)", "fn main(@builtin(global_invocation_id) id : vec3<u32>) {", "  if (id.x < arrayLength(&v) && v[id.x] % 2u == 0u) { o[atomicAdd(&n[0], 1u)] = v[id.x]; }", "}"], 64, [r4(0), rw4(1), rw4(2)])

# atomicStore, atomicMax and atomicLoad on a[0]; atomicCompareExchangeWeak on a[1].
atomic_ops : Gpu.Kernel
atomic_ops = kernel(
	[
		"@group(0) @binding(0) var<storage, read_write> a : array<atomic<u32>>;",
		"@group(0) @binding(1) var<storage, read_write> o : array<u32>;",
		"@compute @workgroup_size(1)",
		"fn main() {",
		"  atomicStore(&a[0], 5u);",
		"  atomicMax(&a[0], 9u);",
		"  o[0] = atomicLoad(&a[0]);",
		"  var ok = 0u;",
		"  for (var i = 0u; i < 64u; i = i + 1u) {",
		"    let r = atomicCompareExchangeWeak(&a[1], 0u, 7u);",
		"    if (r.exchanged) { ok = 1u; break; }",
		"  }",
		"  o[1] = ok;",
		"  o[2] = atomicLoad(&a[1]);",
		"}",
	],
	1,
	[rw4(0), rw4(1)],
)

# `n` words, `f(i)` each.
words_of : U64, (U64 -> U32) -> List(U32)
words_of = |n, f| {
	var $out = []
	var $i = 0
	while $i < n {
		$out = $out.append(f($i))
		$i = $i + 1
	}
	$out
}

# The bytes of an answer.
bytes_of : Frame.Arrivals, Frame.Arrival -> List(U8)
bytes_of = |a, r| a.copy_into(r.at, r.len, List.repeat(0, r.len.to_u64()), 0)

# The words of every answer of a list, joined by ",".
values! : Gpu(Model), Encoder => Try(Str, GpuDevice.Error)
values! = |gpu, e| {
	a = gpu.submit!(e)?
	Ok(Str.join_with(a.fold([], |acc, r| acc.append(words(bytes_of(a, r)))), ","))
}

# The answers of a list as "tag:stamp:words".
answers! : Gpu(Model), Encoder => Try(Str, GpuDevice.Error)
answers! = |gpu, e| {
	a = gpu.submit!(e)?
	Ok(Str.join_with(a.fold([], |acc, r| acc.append("${r.tag.to_str()}:${r.stamp.to_str()}:${words(bytes_of(a, r))}")), " "))
}

# The error of a list: its kind and the command it names ("invalid command 2"), or "ran". The
# text after the command is the host's own.
head! : Gpu(Model), Encoder => Str
head! = |gpu, e| {
	first = |t| t.split_on(": ").first() ?? t
	match gpu.submit!(e) {
		Ok(_) => "ran"
		Err(Invalid(t)) => "invalid ${first(t)}"
		Err(Unsupported(t)) => "unsupported ${first(t)}"
		Err(other) => GpuDevice.message(other)
	}
}

read4 : Encoder, GpuDevice.Buffer, U64 -> Encoder
read4 = |e, b, at| e.read_buffer(b, at, 4, { tag: 0, stamp: 0 })

commands! : Io(Model) => Try(Str, GpuDevice.Error)
commands! = |io| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	add1 = gpu.pipeline!(adder)?
	dbl = gpu.pipeline!(doubler)?
	pc = gpu.pipeline!(cells)?
	c0 = gpu.pipeline!(copy0)?
	c2 = gpu.pipeline!(copy2)?
	rw2 = gpu.pipeline!(two_rw)?
	new = Encoder.new({})
	task = { usage: [Storage], owner: Task }
	# List order: 100 dispatches, each adds 1.
	a = gpu.upload!(task, u32s([0]))?
	var $e = new
	var $i = 0
	while $i < 100 {
		$e = $e.dispatch(add1, 1, 1).bind(a.id)
		$i = $i + 1
	}
	order = values!(gpu, read4($e, a, 0))?
	# DispatchGrid: 3 by 4 by 2 invocations.
	g = gpu.buffer!({ size: 96, usage: [Storage], owner: Task })?
	grid = values!(gpu, new.dispatch_grid(pc, { x: 3, y: 4, z: 2 }, 1).bind(g.id).read_buffer(g, 0, 96, { tag: 0, stamp: 0 }))?
	grid_ok = if (grid == "0,1,2,10,11,12,20,21,22,30,31,32,100,101,102,110,111,112,120,121,122,130,131,132") "grid ok" else "grid ${grid}"
	# DispatchGroups: four windows of one buffer, read and written.
	p = gpu.upload!(task, u32s(words_of(256, |i| if (i % 64 == 0) (i // 64 + 1).to_u32_wrap() * 10 else 0)))?
	o = gpu.buffer!({ size: 1024, usage: [Storage], owner: Task })?
	one = { x: 1, y: 1, z: 1 }
	win = |e, k| e.dispatch_groups(c0, one, 2).bind_at(p.id, 256 * k, 4).bind_at(o.id, 256 * k, 4)
	windows = values!(gpu, read4(read4(read4(read4(win(win(win(win(new, 0), 1), 2), 3), o, 0), o, 256), o, 512), o, 768))?
	offset = head!(gpu, new.dispatch_groups(c0, one, 2).bind_at(p.id, 128, 4).bind_at(o.id, 0, 4))
	stride = head!(gpu, new.dispatch_groups(c2, one, 2).bind_at(p.id, 0, 12).bind_at(o.id, 0, 4))
	past = head!(gpu, new.dispatch_groups(c0, one, 2).bind_at(p.id, 768, 512).bind_at(o.id, 0, 4))
	o2 = gpu.buffer!({ size: 1024, usage: [Storage], owner: Task })?
	to_end = values!(gpu, read4(new.dispatch_groups(c0, one, 2).bind_at(p.id, 768, 0).bind_at(o2.id, 768, 0), o2, 768))?
	# The usage rule: r and rw of one buffer in a dispatch; two rw windows of one buffer.
	both = head!(gpu, new.dispatch_groups(c0, one, 2).bind_at(p.id, 0, 4).bind_at(p.id, 256, 4))
	q = gpu.buffer!({ size: 512, usage: [Storage], owner: Task })?
	two = values!(gpu, read4(read4(new.dispatch_groups(rw2, one, 2).bind_at(q.id, 0, 4).bind_at(q.id, 256, 4), q, 0), q, 256))?
	# WriteBuffer keeps its place: 1s, doubled, 5 into word 0, plus 1.
	w = gpu.buffer!({ size: 16, usage: [Storage], owner: Task })?
	writes = values!(gpu, new.write_buffer(w, 0, u32s([1, 1, 1, 1])).dispatch(dbl, 4, 1).bind(w.id).write_buffer(w, 0, u32s([5])).dispatch(add1, 4, 1).bind(w.id).read_buffer(w, 0, 16, { tag: 0, stamp: 0 }))?
	# CopyBuffer and ClearBuffer.
	c = gpu.upload!(task, u32s(words_of(16, |i| i.to_u32_wrap())))?
	cc = gpu.buffer!({ size: 64, usage: [Storage], owner: Task })?
	copied = values!(gpu, new.copy_buffer(c, 4, cc, 32, 16).read_buffer(cc, 32, 16, { tag: 0, stamp: 0 }))?
	overlap = head!(gpu, new.copy_buffer(c, 0, c, 32, 16))
	nines = u32s(List.repeat(9, 8))
	k1 = gpu.upload!(task, nines)?
	cleared = values!(gpu, new.clear_buffer(k1, 8, 16).read_buffer(k1, 0, 32, { tag: 0, stamp: 0 }))?
	k2 = gpu.upload!(task, nines)?
	to_end_clear = values!(gpu, new.clear_buffer(k2, 16, 0).read_buffer(k2, 0, 32, { tag: 0, stamp: 0 }))?
	# ReadBuffer sees its place in the list; tags and stamps come back.
	r = gpu.upload!(task, u32s([1, 2]))?
	reads = answers!(gpu, new.read_buffer(r, 0, 8, { tag: 5, stamp: 0x1_0000_0002 }).dispatch(dbl, 2, 1).bind(r.id).read_buffer(r, 0, 8, { tag: 6, stamp: 7 }))?
	# All or nothing: a stale handle in the last record; the write before it does not land.
	s = gpu.upload!(task, u32s([1]))?
	whole = head!(gpu, new.write_buffer(s, 0, u32s([7])).dispatch(dbl, 1, 1).bind(99999))
	kept = values!(gpu, read4(new, s, 0))?
	# The long form: one WriteBuffer of 300000 bytes.
	l = gpu.buffer!({ size: 300000, usage: [Storage], owner: Task })?
	long = values!(gpu, read4(read4(new.write_buffer(l, 0, u32s(List.repeat(3, 75000))), l, 0), l, 299996))?
	lim = gpu.limits!()?
	limits = if (lim.storage_offset == 256 and lim.storage_buffers >= 4 and lim.readback_records == 256 and lim.readback_bytes == 4194304 and lim.workgroups >= 65535) "limits ok" else "limits ${Str.inspect(lim)}"
	render = head!(gpu, new.u32(0x0001_010B))
	Ok("order ${order}; ${grid_ok}; windows ${windows}; offset ${offset}; stride ${stride}; past end ${past}; to the end ${to_end}; r and rw ${both}; two rw ${two}; write order ${writes}; copy ${copied}; one buffer ${overlap}; clear ${cleared}; clear to end ${to_end_clear}; reads ${reads}; all or nothing ${whole}, kept ${kept}; long form ${long}; ${limits}; render ${render}")
}

atomics! : Io(Model) => Try(Str, GpuDevice.Error)
atomics! = |io| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	new = Encoder.new({})
	task = { usage: [Storage], owner: Task }
	hist = gpu.pipeline!(histogram)?
	keys = gpu.upload!(task, u32s(words_of(4096, |i| (i % 16).to_u32_wrap())))?
	bins = gpu.buffer!({ size: 64, usage: [Storage], owner: Task })?
	counted = values!(gpu, new.dispatch(hist, 4096, 2).bind(keys.id).bind(bins.id).read_buffer(bins, 0, 64, { tag: 0, stamp: 0 }))?
	all256 = Str.join_with(List.repeat("256", 16), ",")
	a1 = if (counted == all256) "histogram ok" else "histogram ${counted}"
	sc = gpu.pipeline!(scan)?
	items = words_of(512, |i| (i % 7 + 1).to_u32_wrap())
	v = gpu.upload!(task, u32s(items))?
	out = gpu.buffer!({ size: 2048, usage: [Storage], owner: Task })?
	scanned = values!(gpu, new.dispatch(sc, 512, 2).bind(v.id).bind(out.id).read_buffer(out, 0, 2048, { tag: 0, stamp: 0 }))?
	var $sum = 0
	var $want = []
	for (i, x) in items.map_with_index(|x, i| (i, x)) {
		$sum = if (i % 256 == 0) 0 else $sum
		$want = $want.append($sum.to_str())
		$sum = $sum + x
	}
	a2 = if (scanned == Str.join_with($want, ",")) "scan ok" else "scan wrong"
	ap = gpu.pipeline!(append)?
	src = gpu.upload!(task, u32s(words_of(1000, |i| 3 * i.to_u32_wrap())))?
	n = gpu.buffer!({ size: 4, usage: [Storage], owner: Task })?
	got = gpu.buffer!({ size: 4000, usage: [Storage], owner: Task })?
	appended = gpu.submit!(new.dispatch(ap, 1000, 3).bind(src.id).bind(n.id).bind(got.id).read_buffer(n, 0, 4, { tag: 1, stamp: 0 }).read_buffer(got, 0, 4000, { tag: 2, stamp: 0 }))?
	count = appended.fold(0, |acc, r| if (r.tag == 1) appended.u32_at(r.at) else acc)
	total = appended.fold(
		0,
		|acc, r|
			if r.tag == 2 {
				words_of(count.to_u64(), |i| appended.u32_at(r.at + 4 * i)).fold(acc, |t, x| t + x.to_u64())
			} else {
				acc
			},
	)
	a3 = if (count == 500 and total == 748500) "append ok" else "append ${count.to_str()} ${total.to_str()}"
	wide = gpu.buffer!({ size: 512, usage: [Storage], owner: Task })?
	windowed = values!(gpu, new.dispatch_groups(hist, { x: 64, y: 1, z: 1 }, 2).bind_at(keys.id, 0, 0).bind_at(wide.id, 256, 64).read_buffer(wide, 0, 512, { tag: 0, stamp: 0 }))?
	want4 = Str.join_with(List.repeat("0", 64).concat(List.repeat("256", 16)).concat(List.repeat("0", 48)), ",")
	a4 = if (windowed == want4) "window ok" else "window wrong"
	ops = gpu.pipeline!(atomic_ops)?
	at = gpu.buffer!({ size: 8, usage: [Storage], owner: Task })?
	res = gpu.buffer!({ size: 12, usage: [Storage], owner: Task })?
	a5 = values!(gpu, new.dispatch(ops, 1, 2).bind(at.id).bind(res.id).read_buffer(res, 0, 12, { tag: 0, stamp: 0 }))?
	Ok("${a1}; ${a2}; ${a3}; ${a4}; ops ${a5}")
}

button : Str, (Model, Ctx(Model) => Model) -> View(Model)
button = |id, f| el("button", [attr("id", id), on_click_with(f)], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "pic"), attr("style", "display: block; width: 40px; height: 20px")], []),
			button(
				"kinds",
				|m, ctx| {
					ctx.run!(|io| group!(io, kinds!))
					m
				},
			),
			button(
				"hold",
				|m, ctx| {
					ctx.latest!("hold", hold!)
					m
				},
			),
			button(
				"stop",
				|m, ctx| {
					ctx.cancel!("hold")
					m
				},
			),
			button(
				"probe",
				|m, ctx| {
					ctx.run!(|io| group!(io, probe!))
					m
				},
			),
			button(
				"long",
				|m, ctx| {
					ctx.latest!("long", long!)
					m
				},
			),
			button(
				"stop-long",
				|m, ctx| {
					ctx.cancel!("long")
					{ ..m, log: m.log.append("long canceled") }
				},
			),
			button(
				"after",
				|m, ctx| {
					ctx.run!(|io| group!(io, after!))
					m
				},
			),
			button(
				"surface",
				|m, ctx| {
					ctx.run!(|io| group!(io, surface!))
					m
				},
			),
			button(
				"textures",
				|m, ctx| {
					ctx.run!(|io| group!(io, textures!))
					m
				},
			),
			button(
				"commands",
				|m, ctx| {
					ctx.run!(|io| group!(io, commands!))
					m
				},
			),
			button(
				"atomics",
				|m, ctx| {
					ctx.run!(|io| group!(io, atomics!))
					m
				},
			),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, " | "))]),
		],
	)
