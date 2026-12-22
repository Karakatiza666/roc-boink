import Io
import GpuDevice

## Compute on the GPU (docs/design/gpu-worker-design.md 5.3, 6.4): pipelines from WGSL
## kernels and dispatches, over `Io.op!` kinds 121 and 125. Make the handle with
## `Gpu.on(device)`. It also forwards the buffer functions of `GpuDevice`, so `Gpu(s)` alone
## satisfies a package's compute alias.
Gpu(s) :: { device : GpuDevice(s) }.{

	## A compute kernel, ready for the GPU.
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

	## Compile once. The host caches pipelines by a hash of the source and entry.
	pipeline! : Gpu(s), Gpu.Kernel => Try(Gpu.Pipeline, GpuDevice.Error)
	pipeline! = |g, k| {
		a = GpuDevice.io_of(g.device).op!(121, k.contract.to_u64(), k.source, layout_bytes(k))
		if (a.status == 200) Ok({ id: a.num }) else Err(GpuDevice.error_of(a))
	}

	## Run `items` invocations. Waits until the GPU has finished.
	dispatch! : Gpu(s), Gpu.Pipeline, List(Gpu.Bind), U32 => Try({}, GpuDevice.Error)
	dispatch! = |g, p, binds, items| {
		ids = Str.join_with(binds.map(|b| bind_id(b).to_str()), ",")
		a = GpuDevice.io_of(g.device).op!(125, p.id, "${ids}\t${items.to_str()}", [])
		if (a.status == 200) Ok({}) else Err(GpuDevice.error_of(a))
	}

	upload! : Gpu(s), { usage : List(GpuDevice.Usage), owner : GpuDevice.Owner }, List(U8) => Try(GpuDevice.Buffer, GpuDevice.Error)
	upload! = |g, o, bytes| g.device.upload!(o, bytes)

	buffer! : Gpu(s), { size : U64, usage : List(GpuDevice.Usage), owner : GpuDevice.Owner } => Try(GpuDevice.Buffer, GpuDevice.Error)
	buffer! = |g, o| g.device.buffer!(o)

	write! : Gpu(s), GpuDevice.Buffer, U64, List(U8) => Try({}, GpuDevice.Error)
	write! = |g, b, offset, bytes| g.device.write!(b, offset, bytes)

	read! : Gpu(s), GpuDevice.Buffer, U64, U64 => Try(List(U8), GpuDevice.Error)
	read! = |g, b, offset, len| g.device.read!(b, offset, len)

	free! : Gpu(s), U64 => {}
	free! = |g, handle| g.device.free!(handle)

	frame! : Gpu(s), GpuDevice.Surface => Try({}, GpuDevice.Error)
	frame! = |g, sf| g.device.frame!(sf)
}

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
