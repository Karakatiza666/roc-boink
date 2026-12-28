import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io

# The atomics group of tests/spec/gpu.roc (#atomics), shared with tests/spec/gpu_atomics_dvui.roc:
# atomic and workgroup kernels in command lists.
AtomicsGroup :: [].{
	lines : List(Str) -> Str
	lines = |ls| Str.join_with(ls, "\n")

	u32s : List(U32) -> List(U8)
	u32s = |ws| ws.fold([], |acc, w| acc.concat([w.to_u8_wrap(), w.shr_zf_wrap(8).to_u8_wrap(), w.shr_zf_wrap(16).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]))

	words : List(U8) -> Str
	words = |bytes| {
		var $out = []
		var $i = 0
		while $i + 4 <= bytes.len() {
			at = $i
			byte = |k| (bytes.get(at + k) ?? 0).to_u32().shl_wrap(8 * k.to_u8_wrap())
			w = byte(0).bitwise_or(byte(1)).bitwise_or(byte(2)).bitwise_or(byte(3))
			$out = $out.append(w.to_str())
			$i = $i + 4
		}
		Str.join_with($out, ",")
	}

	kernel : List(Str), U32, List(Gpu.Binding) -> Gpu.Kernel
	kernel = |src, wg, bindings| { contract: 1, source: lines(src), entry: "main", workgroup: wg, bindings }

	rw4 : U32 -> Gpu.Binding
	rw4 = |slot| { slot, access: ReadWrite, stride: 4 }

	r4 : U32 -> Gpu.Binding
	r4 = |slot| { slot, access: Read, stride: 4 }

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
	values! : Gpu(model), Encoder => Try(Str, GpuDevice.Error)
	values! = |gpu, e| {
		a = gpu.submit!(e)?
		Ok(Str.join_with(a.fold([], |acc, r| acc.append(words(bytes_of(a, r)))), ","))
	}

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

	atomics! : Io(model) => Try(Str, GpuDevice.Error)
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
}
