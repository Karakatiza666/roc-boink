import Io
import GpuDevice

## Compute on the GPU: pipelines from WGSL kernels, and dispatches, over `Io.op!` kinds 121 and
## 125 (docs/design/gpu-worker-design.md 5.3, 6.4, 6.5). Make the handle with `Gpu.on(device)`.
## It also forwards the buffer functions of `GpuDevice`, so `Gpu(s)` alone satisfies the compute
## alias of a package. A kernel is hand-written WGSL text; a translator package can make one too.
Gpu(s) :: { device : GpuDevice(s) }.{

	## A compute kernel, ready for the GPU. `contract`: 1 (WGSL, one bind group, a dispatch of
	## 1 to 3 dimensions). `source`: the WGSL text. `entry`: its `@compute` function.
	## `workgroup`: N of its `@workgroup_size(N)` (a workgroup of one dimension).
	Kernel : {
		contract : U32,
		source : Str,
		entry : Str,
		workgroup : U32,
		bindings : List(Gpu.Binding),
	}

	## One binding of group 0, in binding order. `stride`: bytes per item; 0 for a `Surface`.
	Binding : {
		slot : U32,
		access : [Read, ReadWrite, Surface],
		stride : U32,
	}

	## A compiled compute pipeline. It belongs to the device.
	Pipeline := { id : U64 }

	## One resource for a binding of a dispatch, in binding order.
	Bind : [Buf(GpuDevice.Buffer), Tex(GpuDevice.Texture), Surf(GpuDevice.Surface)]

	## The compute handle of a device.
	on : GpuDevice(s) -> Gpu(s)
	on = |device| { device: device }

	## Compile once. The host caches pipelines by source, entry, workgroup and bindings. `Invalid`
	## with the message of the WGSL compiler, or when the bindings do not match the source.
	pipeline! : Gpu(s), Gpu.Kernel => Try(Gpu.Pipeline, GpuDevice.Error)
	pipeline! = |g, k| {
		a = g.device.op!(121, k.contract.to_u64(), k.source, layout_bytes(k))?
		Ok({ id: a.num })
	}

	## Run `items` invocations in one dimension (`global_invocation_id.x` from 0 to `items - 1`,
	## rounded up to whole workgroups). Waits until the GPU has finished. The limit is 65535
	## workgroups: for more, use `dispatch_grid!`.
	dispatch! : Gpu(s), Gpu.Pipeline, List(Gpu.Bind), U32 => Try({}, GpuDevice.Error)
	dispatch! = |g, p, binds, items| {
		_ = g.device.op!(125, p.id, "${ids_text(binds)}\t${items.to_str()}", [])?
		Ok({})
	}

	## Run a grid of `x` by `y` by `z` invocations (`global_invocation_id` up to `(x - 1, y - 1,
	## z - 1)`; `x` rounded up to whole workgroups, so the kernel checks its bounds). Waits until the GPU has
	## finished. A surface of 3840 by 2160 pixels is one grid of `{ x: 3840, y: 2160, z: 1 }`.
	dispatch_grid! : Gpu(s), Gpu.Pipeline, List(Gpu.Bind), { x : U32, y : U32, z : U32 } => Try({}, GpuDevice.Error)
	dispatch_grid! = |g, p, binds, n| {
		_ = g.device.op!(125, p.id, "${ids_text(binds)}\t${n.x.to_str()} ${n.y.to_str()} ${n.z.to_str()}", [])?
		Ok({})
	}

	## `GpuDevice.upload!` on the device of the handle.
	upload! : Gpu(s), { usage : List(GpuDevice.Usage), owner : GpuDevice.Owner }, List(U8) => Try(GpuDevice.Buffer, GpuDevice.Error)
	upload! = |g, o, bytes| g.device.upload!(o, bytes)

	## `GpuDevice.buffer!` on the device of the handle.
	buffer! : Gpu(s), { size : U64, usage : List(GpuDevice.Usage), owner : GpuDevice.Owner } => Try(GpuDevice.Buffer, GpuDevice.Error)
	buffer! = |g, o| g.device.buffer!(o)

	## `GpuDevice.write!` on the device of the handle.
	write! : Gpu(s), GpuDevice.Buffer, U64, List(U8) => Try({}, GpuDevice.Error)
	write! = |g, b, offset, bytes| g.device.write!(b, offset, bytes)

	## `GpuDevice.read!` on the device of the handle.
	read! : Gpu(s), GpuDevice.Buffer, U64, U64 => Try(List(U8), GpuDevice.Error)
	read! = |g, b, offset, len| g.device.read!(b, offset, len)

	## `GpuDevice.free!` on the device of the handle.
	free! : Gpu(s), U64 => {}
	free! = |g, handle| g.device.free!(handle)

	## `GpuDevice.frame!` on the device of the handle.
	frame! : Gpu(s), GpuDevice.Surface => Try({}, GpuDevice.Error)
	frame! = |g, sf| g.device.frame!(sf)
}

# Kind 125 `text` before the tab: the handles of the binds, "ID,ID,...".
ids_text : List(Gpu.Bind) -> Str
ids_text = |binds| Str.join_with(binds.map(|b| bind_id(b).to_str()), ",")

bind_id : Gpu.Bind -> U64
bind_id = |b|
	match b {
		Buf(x) => x.id
		Tex(x) => x.id
		Surf(x) => x.id
	}

# Kind 121 `body`: "ENTRY\nWORKGROUP\n" then a line "SLOT ACCESS STRIDE" per binding
# (ACCESS r, rw or s), UTF-8.
layout_bytes : Gpu.Kernel -> List(U8)
layout_bytes = |k| {
	lines = k.bindings.map(
		|b| {
			acc = match b.access {
				Read => "r"
				ReadWrite => "rw"
				Surface => "s"
			}
			"${b.slot.to_str()} ${acc} ${b.stride.to_str()}\n"
		},
	)
	"${k.entry}\n${k.workgroup.to_str()}\n${Str.join_with(lines, "")}".to_utf8()
}

expect {
	k = { contract: 1, source: "", entry: "main", workgroup: 64, bindings: [{ slot: 0, access: Read, stride: 4 }, { slot: 1, access: Surface, stride: 0 }] }
	layout_bytes(k) == "main\n64\n0 r 4\n1 s 0\n".to_utf8()
}
