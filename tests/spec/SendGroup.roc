import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io

# The groups of tests/spec/gpu_send_dvui.roc (tests/spec/specs/gpu_send_dvui.scm): `Gpu.send!`
# (kind 136 with `ahead`) and `Gpu.wait!` (kind 138) on the GPU service of the Zig hosts.
#   #send       20 sends with `ahead` 3; `read!` and `dispatch!` after a send; waits out of order;
#               a stale handle; an error that only the GPU library finds; a second wait
#   #leave      a task ends with two lists in flight, one on its `Task` buffers
#   #count      another task reads the counter that the second list adds 1 to
SendGroup :: [].{
	Model : { log : List(Str), kept : List(GpuDevice.Buffer) }

	note! : Io(Model), Str => {}
	note! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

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

	# v[i] = v[i] + 1.
	adder : Gpu.Kernel
	adder = kernel(["@group(0) @binding(0) var<storage, read_write> v : array<u32>;", "@compute @workgroup_size(64)", "fn main(@builtin(global_invocation_id) id : vec3<u32>) {", "  if (id.x < arrayLength(&v)) { v[id.x] = v[id.x] + 1u; }", "}"], 64, [rw4(0)])

	# v[i] = v[i] * 2.
	doubler : Gpu.Kernel
	doubler = kernel(["@group(0) @binding(0) var<storage, read_write> v : array<u32>;", "@compute @workgroup_size(64)", "fn main(@builtin(global_invocation_id) id : vec3<u32>) {", "  if (id.x < arrayLength(&v)) { v[id.x] = v[id.x] * 2u; }", "}"], 64, [rw4(0)])

	# A loop of n[0] steps per item: long enough to cancel a send that waits behind it.
	spin : Gpu.Kernel
	spin = kernel(["@group(0) @binding(0) var<storage, read_write> v : array<u32>;", "@group(0) @binding(1) var<storage, read> n : array<u32>;", "@compute @workgroup_size(64)", "fn main(@builtin(global_invocation_id) id : vec3<u32>) {", "  if (id.x >= arrayLength(&v)) { return; }", "  var x = v[id.x];", "  for (var i = 0u; i < n[0]; i = i + 1u) { x = x * 1664525u + 1013904223u; }", "  v[id.x] = x;", "}"], 64, [rw4(0), r4(1)])

	# The bytes of an answer.
	bytes_of : Frame.Arrivals, Frame.Arrival -> List(U8)
	bytes_of = |a, r| a.copy_into(r.at, r.len, List.repeat(0, r.len.to_u64()), 0)

	# The answers of a wait as "tag:words".
	tagged : Frame.Arrivals -> Str
	tagged = |a| Str.join_with(a.fold([], |acc, r| acc.append("${r.tag.to_str()}:${words(bytes_of(a, r))}")), " ")

	# The kind of an error and the command it names ("invalid command 0"), or "ok".
	head : Try(a, GpuDevice.Error) -> Str
	head = |t| {
		first = |x| x.split_on(": ").first() ?? x
		match t {
			Ok(_) => "ok"
			Err(Invalid(x)) => "invalid ${first(x)}"
			Err(Unsupported(x)) => "unsupported ${first(x)}"
			Err(other) => GpuDevice.message(other)
		}
	}

	# The kind of an error alone ("invalid"): the text is the GPU library's own.
	kind_of : Try(a, GpuDevice.Error) -> Str
	kind_of = |t|
		match t {
			Ok(_) => "ok"
			Err(Invalid(_)) => "invalid"
			Err(other) => GpuDevice.message(other)
		}

	# `n` sends of `e` with `ahead` 3.
	sends_of! : Gpu(Model), Encoder, U64 => Try({}, GpuDevice.Error)
	sends_of! = |gpu, e, n|
		if (n == 0) {
			Ok({})
		} else {
			_ = gpu.send!(e, { ahead: 3 })?
			sends_of!(gpu, e, n - 1)
		}

	# A list that writes `w` at byte 4 and reads it back with tag `tag`.
	tag_list : GpuDevice.Buffer, U32, U32 -> Encoder
	tag_list = |b, tag, w| Encoder.new({}).write_buffer(b, 4, u32s([w])).read_buffer(b, 4, 4, { tag, stamp: 0 })

	sends! : Io(Model) => Try(Str, GpuDevice.Error)
	sends! = |io| {
		device = GpuDevice.open!(io)?
		gpu = Gpu.on(device)
		task = { usage: [Storage], owner: Task }
		add1 = gpu.pipeline!(adder)?
		dbl = gpu.pipeline!(doubler)?
		# 20 sends that each add 1, `ahead` 3; the last one reads.
		c = gpu.upload!(task, u32s([0, 0]))?
		sends_of!(gpu, Encoder.new({}).dispatch(add1, 1, 1).bind(c.id), 19)?
		last = gpu.send!(Encoder.new({}).dispatch(add1, 1, 1).bind(c.id).read_buffer(c, 0, 4, { tag: 0, stamp: 0 }), { ahead: 3 })?
		sum = gpu.wait!(last)?
		# `read!` and `dispatch!` straight after a send see its result.
		b = gpu.upload!(task, u32s([0]))?
		s1 = gpu.send!(Encoder.new({}).write_buffer(b, 0, u32s([7])), { ahead: 2 })?
		r1 = gpu.read!(b, 0, 4)?
		s2 = gpu.send!(Encoder.new({}).dispatch(dbl, 1, 1).bind(b.id), { ahead: 2 })?
		gpu.dispatch!(dbl, [Buf(b)], 1)?
		r2 = gpu.read!(b, 0, 4)?
		_ = gpu.wait!(s1)?
		_ = gpu.wait!(s2)?
		# Waits out of order: 3, then 1, then 2.
		t = gpu.upload!(task, u32s([0, 0]))?
		t1 = gpu.send!(tag_list(t, 1, 10), { ahead: 4 })?
		t2 = gpu.send!(tag_list(t, 2, 11), { ahead: 4 })?
		t3 = gpu.send!(tag_list(t, 3, 12), { ahead: 4 })?
		w3 = gpu.wait!(t3)?
		w1 = gpu.wait!(t1)?
		w2 = gpu.wait!(t2)?
		# A stale handle: `send!` is `Invalid` with the command; the lists around it run.
		n = gpu.upload!(task, u32s([0]))?
		dead = gpu.upload!(task, u32s([0]))?
		gpu.free!(dead.id)
		a1 = gpu.send!(Encoder.new({}).dispatch(add1, 1, 1).bind(n.id), { ahead: 2 })?
		stale = head(gpu.send!(Encoder.new({}).dispatch(add1, 1, 1).bind(dead.id), { ahead: 2 }))
		a2 = gpu.send!(Encoder.new({}).dispatch(add1, 1, 1).bind(n.id).read_buffer(n, 0, 4, { tag: 0, stamp: 0 }), { ahead: 2 })?
		_ = gpu.wait!(a1)?
		around = gpu.wait!(a2)?
		# A uniform buffer for a storage binding: only the GPU library finds it, so `send!` is
		# `Ok` and `wait!` is `Invalid`.
		u = gpu.buffer!({ size: 16, usage: [Uniform], owner: Task })?
		lib = gpu.send!(Encoder.new({}).dispatch(dbl, 4, 1).bind(u.id), { ahead: 2 })
		lib_wait =
			match lib {
				Ok(sent) => kind_of(gpu.wait!(sent))
				Err(e) => "send ${kind_of(Err(e))}"
			}
		# A second wait of the same list.
		once = gpu.send!(Encoder.new({}).write_buffer(b, 0, u32s([1])), { ahead: 1 })?
		_ = gpu.wait!(once)?
		second = kind_of(gpu.wait!(once))
		Ok("sum ${tagged(sum.arrivals)}; exact ${if (sum.exact and sum.busy_ns > 0) "yes" else "no"}; in order ${words(r1)},${words(r2)}; out of order ${tagged(w3.arrivals)} ${tagged(w1.arrivals)} ${tagged(w2.arrivals)}; stale ${stale}, around ${tagged(around.arrivals)}; library ${lib_wait}; second wait ${second}")
	}

	# A task that ends with two lists in flight: a long one on its `Task` buffers, then one that
	# adds 1 to a counter in an `App` buffer (kept in the model). Both run to their end.
	leave! : Io(Model) => Try(Str, GpuDevice.Error)
	leave! = |io| {
		device = GpuDevice.open!(io)?
		gpu = Gpu.on(device)
		task = { usage: [Storage], owner: Task }
		counter = gpu.upload!({ usage: [Storage], owner: App }, u32s([0]))?
		io.write!(|m| { ..m, kept: [counter] })
		add1 = gpu.pipeline!(adder)?
		p = gpu.pipeline!(spin)?
		v = gpu.buffer!({ size: 4 * 65536, usage: [Storage], owner: Task })?
		k = gpu.upload!(task, u32s([20000]))?
		_ = gpu.send!(Encoder.new({}).dispatch(p, 65536, 2).bind(v.id).bind(k.id), { ahead: 2 })?
		_ = gpu.send!(Encoder.new({}).dispatch(add1, 1, 1).bind(counter.id), { ahead: 2 })?
		Ok("left")
	}

	count! : Io(Model) => Try(Str, GpuDevice.Error)
	count! = |io| {
		device = GpuDevice.open!(io)?
		kept = io.read!(|m| m.kept)
		match kept.first() {
			Ok(c) => Ok("count ${words(device.read!(c, 0, 4)?)}")
			Err(_) => Ok("no counter")
		}
	}
}
