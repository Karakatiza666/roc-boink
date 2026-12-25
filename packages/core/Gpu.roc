import Io
import GpuDevice
import Encoder
import Frame

## Compute on the GPU: pipelines from WGSL kernels, dispatches, command lists (`Encoder`) and
## the limits, over `Io.op!` kinds 121, 125, 136, 137 and 138 (docs/design/gpu-worker-design.md 5.3,
## 6.4, 6.5). Make the handle with `Gpu.on(device)`.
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
	Pipeline : Encoder.Pipeline

	## What the device can do (kind 137). Sizes are bytes. `indirect`: the host has the indirect
	## ops. `timestamps`: the device has GPU timestamps, so `wait!` gives the GPU's own time.
	Limits : {
		storage_buffers : U32,
		storage_binding : U64,
		buffer : U64,
		storage_offset : U32,
		workgroups : U32,
		invocations : U32,
		workgroup_bytes : U32,
		readback_bytes : U64,
		readback_records : U32,
		indirect : Bool,
		timestamps : Bool,
	}

	## A command list that `send!` sent. It belongs to the task that sent it, until `wait!` or
	## the end of that task.
	Sent := { id : U64 }

	## What a sent list gave (`wait!`). `arrivals`: the answers of its `read_buffer` records, in
	## the order of the list. `busy_ns`: the time that the GPU spent on the list. `exact`: True
	## when that time is from GPU timestamps; False when the host took it from the clock, from
	## the later of the send and the end of the list before it, to the end of this list.
	Done : { arrivals : Frame.Arrivals, busy_ns : U64, exact : Bool }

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
	## workgroups: for more, use `dispatch_grid!`. For several dispatches in a row use `submit!`
	## with an `Encoder`: one wait for all of them.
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

	## Run one command list from a task: kind 136. Waits until the GPU has finished and every
	## `read_buffer` of the list is mapped; the answer holds them, in the order of the list.
	submit! : Gpu(s), Encoder => Try(Frame.Arrivals, GpuDevice.Error)
	submit! = |g, encoder| {
		a = g.device.op!(136, 0, "", encoder.bytes())?
		Ok(Frame.Arrivals.from_bytes(a.body))
	}

	## Send one command list from a task and go on without waiting for the GPU: kind 136. Get the
	## `read_buffer` answers and the time with `wait!`. `submit!` is `send!` and `wait!` in turn.
	##
	## `ahead` (1 to 4; a smaller or larger number counts as 1 or 4): when that many lists of
	## this task are not finished, `send!` waits for the oldest one first. That wait is a
	## cancellation point, and a canceled `send!` sends nothing. A list that was sent runs to its
	## end.
	##
	## Lists run in the order of the calls, so a later `send!`, `write!`, `read!`, `dispatch!` or
	## `frame!` sees their results. A bad record or a stale handle is the error of `send!`, and
	## nothing of the list runs. An error that only the GPU library finds (a bind group that does
	## not fit the shader, out of memory) is the error of `wait!`.
	##
	## A host that cannot send answers `Unsupported`. It can have run the list by then, so do not
	## run the list again with `submit!`.
	send! : Gpu(s), Encoder, { ahead : U32 } => Try(Gpu.Sent, GpuDevice.Error)
	send! = |g, encoder, o| {
		a = g.device.op!(136, ahead_num(o.ahead), "", encoder.bytes())?
		sent_of(a.num)
	}

	## Wait until the GPU has finished a sent list: kind 138. Lists can be waited for in any
	## order. A second `wait!` of the same list is `Invalid`. A task keeps at most 64 finished
	## lists that it has not waited for: past that the oldest one with no read is dropped, and
	## `wait!` on it is `Invalid`.
	##
	## Before you give the GPU more work because of `busy_ns`, add it up over several lists, and
	## count a time below 1 ms as 1 ms: with more than one list in flight, a short list can seem
	## to take almost no time. With `exact` False the time also holds the work of other programs.
	wait! : Gpu(s), Gpu.Sent => Try(Gpu.Done, GpuDevice.Error)
	wait! = |g, sent| {
		a = g.device.op!(138, sent.id, "", [])?
		Ok(done_of(a.text, a.body))
	}

	## The limits of the device: kind 137. A host without it gives the WebGPU defaults.
	limits! : Gpu(s) => Try(Gpu.Limits, GpuDevice.Error)
	limits! = |g|
		match g.device.op!(137, 0, "", []) {
			Ok(a) => Ok(limits_of(a.text))
			Err(Unsupported(_)) => Ok(limits_of(""))
			Err(e) => Err(e)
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

# Kind 136 `num` of a `send!`: 1 to 4 (0 is `submit!`).
ahead_num : U32 -> U64
ahead_num = |n| if (n < 1) 1 else if (n > 4) 4 else n.to_u64()

# The answer of a `send!`: `num` is the ticket, from 1. A host that does not know `num` runs the
# list as `submit!` and answers 0.
sent_of : U64 -> Try(Gpu.Sent, GpuDevice.Error)
sent_of = |num|
	if (num == 0) {
		Err(Unsupported("Gpu.send!: this host ran the list as submit! and gave no ticket"))
	} else {
		Ok({ id: num })
	}

# Kind 138: `text` "BUSY_NS\tEXACT" (EXACT 1 or 0), `body` the answers of the reads.
done_of : Str, List(U8) -> Gpu.Done
done_of = |text, body| {
	(busy_ns, exact) = match text.split_first("\t") {
		Ok({ before, after }) => (U64.from_str(before) ?? 0, after == "1")
		Err(_) => (0, Bool.False)
	}
	{ arrivals: Frame.Arrivals.from_bytes(body), busy_ns, exact }
}

# Kind 137 `text`: a line "NAME VALUE" per limit. A line that is missing keeps the WebGPU
# default; an unknown name is skipped.
limits_of : Str -> Gpu.Limits
limits_of = |text| {
	start : Gpu.Limits
	start = {
		storage_buffers: 8,
		storage_binding: 134217728,
		buffer: 268435456,
		storage_offset: 256,
		workgroups: 65535,
		invocations: 256,
		workgroup_bytes: 16384,
		readback_bytes: 4194304,
		readback_records: 256,
		indirect: Bool.False,
		timestamps: Bool.False,
	}
	text.split_on("\n").fold(
		start,
		|l, line|
			match line.split_first(" ") {
				Ok({ before, after }) => limit(l, before, U64.from_str(after))
				Err(_) => l
			},
	)
}

limit : Gpu.Limits, Str, Try(U64, e) -> Gpu.Limits
limit = |l, name, value|
	match value {
		Err(_) => l
		Ok(n) =>
			match name {
				"storage_buffers" => { ..l, storage_buffers: n.to_u32_wrap() }
				"storage_binding" => { ..l, storage_binding: n }
				"buffer" => { ..l, buffer: n }
				"storage_offset" => { ..l, storage_offset: n.to_u32_wrap() }
				"workgroups" => { ..l, workgroups: n.to_u32_wrap() }
				"invocations" => { ..l, invocations: n.to_u32_wrap() }
				"workgroup_bytes" => { ..l, workgroup_bytes: n.to_u32_wrap() }
				"readback_bytes" => { ..l, readback_bytes: n }
				"readback_records" => { ..l, readback_records: n.to_u32_wrap() }
				"indirect" => { ..l, indirect: n == 1 }
				"timestamps" => { ..l, timestamps: n == 1 }
				_ => l
			}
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

expect {
	l = limits_of("")
	l.storage_buffers == 8 and l.storage_binding == 134217728 and l.buffer == 268435456 and l.storage_offset == 256 and l.workgroups == 65535 and l.invocations == 256 and l.workgroup_bytes == 16384 and l.readback_bytes == 4194304 and l.readback_records == 256 and !l.indirect and !l.timestamps
}

expect {
	l = limits_of("storage_buffers 4\nstorage_binding 1\nbuffer 8589934592\nstorage_offset 2\nworkgroups 3\ninvocations 5\nworkgroup_bytes 6\nreadback_bytes 7\nreadback_records 9\nindirect 1\ntimestamps 1\n")
	l.storage_buffers == 4 and l.storage_binding == 1 and l.buffer == 8589934592 and l.storage_offset == 2 and l.workgroups == 3 and l.invocations == 5 and l.workgroup_bytes == 6 and l.readback_bytes == 7 and l.readback_records == 9 and l.indirect and l.timestamps
}

expect {
	l = limits_of("storage_buffers x\nnew_limit 3\nindirect 0")
	l.storage_buffers == 8 and !l.indirect
}

expect ahead_num(0) == 1 and ahead_num(1) == 1 and ahead_num(2) == 2 and ahead_num(4) == 4 and ahead_num(5) == 4 and ahead_num(9) == 4

expect
	match sent_of(7) {
		Ok(s) => s.id == 7
		Err(_) => Bool.False
	}

expect
	match sent_of(0) {
		Err(Unsupported(_)) => Bool.True
		_ => Bool.False
	}

expect {
	body = Frame.Arrivals.empty({}).answer({ tag: 3, stamp: 4, bytes: [9] })
	d = done_of("1500\t1", body.bytes())
	d.busy_ns == 1500 and d.exact and d.arrivals.fold([], |acc, a| acc.append(a.tag)) == [3]
}

expect {
	d = done_of("20\t0", [])
	d.busy_ns == 20 and !d.exact
}

expect {
	d = done_of("", [])
	d.busy_ns == 0 and !d.exact
}
