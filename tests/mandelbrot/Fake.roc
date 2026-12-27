import pf.Host
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import mandelbrot.Cpu
import mandelbrot.Kernels

## A CPU fake of a GPU handle for `mandelbrot.Render`, with the buffer, pipeline and surface
## types of `core`: its buffers and surfaces live in cell 0 of the host, a list runs at
## `send!` (its records from `Encoder.fold`), and a dispatch runs the CPU twin of the kernel.
## It checks the bindings as a host does (count, access, stride). The handle of a buffer or a
## surface is its index in `objects`; the handle of a pipeline is its index in `pipelines`.
Fake := { tag : {} }.{

	State : {
		objects : List(List(U8)),
		# The handles of the surfaces, in the order of their start.
		screens : List({ id : U64, width : U32, height : U32 }),
		pipelines : List(Kernels.Kernel),
		sent : List({ id : U64, done : Gpu.Done }),
		tickets : U64,
		log : List(Str),
		dispatches : U64,
		frames : U64,
		reads : U64,
		lists : U64,
		# The step dispatches, and the dispatches left before `Canceled` (a cancel of the task).
		steps : U64,
		fuse : U64,
	}

	empty : Fake.State
	empty = { objects: [], screens: [], pipelines: [], sent: [], tickets: 0, log: [], dispatches: 0, frames: 0, reads: 0, lists: 0, steps: 0, fuse: 1_000_000 }

	## The GPU time that a step dispatch takes.
	step_ns : U64
	step_ns = 100_000_000

	## A new fake device with one surface.
	start! : U32, U32 => (Fake, GpuDevice.Surface)
	start! = |width, height| {
		_ = Host.cell_take!(Host.Slot.Slot(0))
		put!(Fake.empty)
		Fake.start_more!(width, height)
	}

	## Another surface on the same device.
	start_more! : U32, U32 => (Fake, GpuDevice.Surface)
	start_more! = |width, height| {
		buffer = add!(List.repeat(0, width.to_u64() * height.to_u64() * 4))
		state = take!({})
		put!({ ..state, screens: state.screens.append({ id: buffer.id, width, height }) })
		({ tag: {} }, { id: buffer.id, width, height, mode: Storage })
	}

	## The pixels of surface `n`, in the order of their start.
	surface : Fake.State, U64 -> List(U8)
	surface = |state, n|
		match state.screens.get(n) {
			Ok(s) => state.objects.get(s.id) ?? []
			Err(_) => []
		}

	## The pixels of every surface.
	surfaces : Fake.State -> List(List(U8))
	surfaces = |state| state.screens.map(|s| state.objects.get(s.id) ?? [])

	## Cancel the task at the list that holds the dispatch after the next `n`: it does not run.
	cancel_after! : U64 => {}
	cancel_after! = |n| {
		state = take!({})
		put!({ ..state, fuse: n })
	}

	state! : {} => Fake.State
	state! = |{}| {
		state = take!({})
		put!(state)
		state
	}

	upload! : Fake, { usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]), owner : [Task, App, Surface(GpuDevice.Surface)] }, List(U8) => Try(GpuDevice.Buffer, [Canceled, Invalid(Str)])
	upload! = |_, _, bytes| Ok(add!(bytes))

	buffer! : Fake, { size : U64, usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]), owner : [Task, App, Surface(GpuDevice.Surface)] } => Try(GpuDevice.Buffer, [Canceled, Invalid(Str)])
	buffer! = |_, options| Ok(add!(List.repeat(0, options.size)))

	## `write!` of a buffer from its start.
	put_bytes! : GpuDevice.Buffer, List(U8) => {}
	put_bytes! = |buffer, bytes| {
		state = take!({})
		old = state.objects.get(buffer.id) ?? []
		put!({ ..state, objects: state.objects.set(buffer.id, bytes.concat(old.drop_first(bytes.len()))) ?? state.objects })
	}

	pipeline! : Fake, Kernels.Kernel => Try(Encoder.Pipeline, [Canceled, Invalid(Str)])
	pipeline! = |_, kernel| {
		state = take!({})
		id = state.pipelines.len()
		put!({ ..state, pipelines: state.pipelines.append(kernel), log: state.log.append(if (kernel.source == Kernels.direct.source) "direct" else if (kernel.source == Kernels.perturb.source or kernel.source == Kernels.shallow.source) "perturb" else "other") })
		Ok({ id: id })
	}

	submit! : Fake, Encoder => Try(Frame.Arrivals, [Canceled, Invalid(Str)])
	submit! = |_, encoder| Ok(run!(encoder)?.arrivals)

	send! : Fake, Encoder, { ahead : U32 } => Try(Gpu.Sent, [Canceled, Invalid(Str)])
	send! = |_, encoder, _| {
		done = run!(encoder)?
		state = take!({})
		id = state.tickets + 1
		put!({ ..state, tickets: id, sent: state.sent.append({ id, done }) })
		Ok({ id: id })
	}

	wait! : Fake, Gpu.Sent => Try(Gpu.Done, [Canceled, Invalid(Str)])
	wait! = |_, ticket| {
		state = take!({})
		found = state.sent.keep_if(|s| s.id == ticket.id)
		put!({ ..state, sent: state.sent.drop_if(|s| s.id == ticket.id) })
		match found.first() {
			Ok(s) => Ok(s.done)
			Err(_) => Err(Invalid("unknown ticket ${ticket.id.to_str()}"))
		}
	}

	read! : Fake, GpuDevice.Buffer, U64, U64 => Try(List(U8), [Canceled, Invalid(Str)])
	read! = |_, buffer, offset, len| {
		state = take!({})
		bytes = (state.objects.get(buffer.id) ?? []).sublist({ start: offset, len })
		put!({ ..state, reads: state.reads + 1 })
		Ok(bytes)
	}

	frame! : Fake, GpuDevice.Surface => Try({}, [Canceled, Invalid(Str)])
	frame! = |_, _| {
		state = take!({})
		put!({ ..state, frames: state.frames + 1 })
		Ok({})
	}
}

take! : {} => Fake.State
take! = |{}| Box.unbox(Host.cell_take!(Host.Slot.Slot(0)))

put! : Fake.State => {}
put! = |state| Host.cell_put!(0, Box.box(state))

add! : List(U8) => GpuDevice.Buffer
add! = |bytes| {
	state = take!({})
	id = state.objects.len()
	put!({ ..state, objects: state.objects.append(bytes) })
	{ id: id, len: bytes.len() }
}

# Run a list, as a host does: all of it or nothing.
run! : Encoder => Try(Gpu.Done, [Canceled, Invalid(Str)])
run! = |encoder| {
	records = encoder.fold([], |acc, r| acc.append(r))
	state = take!({})
	dispatches = records.count_if(
		|r|
			match r {
				Dispatch(_) => Bool.True
				DispatchGroups(_) => Bool.True
				_ => Bool.False
			},
	)
	if state.fuse < dispatches {
		put!(state)
		return Err(Canceled)
	}
	var $state = { ..state, fuse: state.fuse - dispatches, lists: state.lists + 1 }
	var $arrivals = Frame.Arrivals.empty({})
	var $ns = 0
	for r in records {
		match r {
			Dispatch(_) | DispatchGroups(_) => {
				ran = match r {
					DispatchGroups(d) => dispatched($state, d.pipeline, d.binds, d.x * 64, d.y, d.z)
					Dispatch(d) => dispatched($state, d.pipeline, d.binds.map(|id| { id, offset: 0, size: 0 }), d.x, d.y, d.z)
					_ => Err("not a dispatch")
				}
				match ran {
					Ok(next) => {
						$ns = $ns + (next.steps - $state.steps) * Fake.step_ns
						$state = next
					}
					Err(e) => {
						put!($state)
						return Err(Invalid(e))
					}
				}
			}
			WriteBuffer(w) => {
				$state = put_at($state, w.buffer, w.offset, w.data)
			}
			CopyBuffer(c) => {
				$state = put_at($state, c.target, c.target_offset, ($state.objects.get(c.source) ?? []).sublist({ start: c.source_offset, len: c.count }))
			}
			ClearBuffer(c) => {
				$state = put_at($state, c.buffer, c.offset, List.repeat(0, c.count))
			}
			ReadBuffer(read) => {
				bytes = ($state.objects.get(read.buffer) ?? []).sublist({ start: read.offset, len: read.count.to_u64() })
				$arrivals = $arrivals.answer({ tag: read.tag, stamp: read.stamp, bytes })
				$state = { ..$state, reads: $state.reads + 1 }
			}
			_ => {}
		}
	}
	put!($state)
	Ok({ arrivals: $arrivals, busy_ns: $ns, exact: Bool.False })
}

# `bytes` in the buffer `id` from `offset` on.
put_at : Fake.State, U64, U64, List(U8) -> Fake.State
put_at = |state, id, offset, bytes| {
	old = state.objects.get(id) ?? []
	{ ..state, objects: state.objects.set(id, old.take_first(offset).concat(bytes).concat(old.drop_first(offset + bytes.len()))) ?? state.objects }
}

dispatched : Fake.State, U64, List(Encoder.Window), U32, U32, U32 -> Try(Fake.State, Str)
dispatched = |state, pipeline, binds, x, y, z| {
	kernel = match state.pipelines.get(pipeline) {
		Ok(k) => k
		Err(_) => return Err("no pipeline")
	}
	# The workgroups of each dimension, and the items as the kernel counts them.
	groups = (x + 63).div_trunc_by(64)
	if groups > 65535 or y > 65535 or z != 1 {
		return Err("more than 65535 workgroups in one dimension")
	}
	items = groups.to_u64() * 64 * y.to_u64()
	if binds.len() != kernel.bindings.len() {
		return Err("binding count")
	}
	var $inputs = []
	var $out = 0
	var $out_at = 0
	var $out_len = 0
	var $slot = 0
	for { id, offset, size } in binds {
		binding = kernel.bindings.get($slot) ?? { slot: 0, access: Read, stride: 0 }
		all = state.objects.get(id) ?? []
		if offset % 256 != 0 or offset + size > all.len() {
			return Err("the window of binding ${$slot.to_str()}")
		}
		bytes = all.drop_first(offset).take_first(if (size == 0) all.len() - offset else size)
		surface = state.screens.any(|s| s.id == id)
		if binding.access == Surface {
			if !surface {
				return Err("a buffer in a surface binding")
			}
			$out = id
			$out_len = bytes.len()
		} else {
			if surface or bytes.len() % binding.stride.to_u64() != 0 {
				return Err("stride or access of binding ${$slot.to_str()}")
			}
			if binding.access == ReadWrite {
				$out = id
				$out_at = offset
				$out_len = bytes.len()
			} else {
				$inputs = $inputs.append(bytes)
			}
		}
		$slot = $slot + 1
	}
	out = Cpu.dispatch(kernel, $inputs, items, $out_len)
	# The invocations past the grid keep the old words.
	next = put_at(state, $out, $out_at, out)
	stepped = if (kernel.source == Kernels.direct.source or kernel.source == Kernels.perturb.source or kernel.source == Kernels.shallow.source) 1 else 0
	Ok({ ..next, dispatches: state.dispatches + 1, steps: state.steps + stepped })
}
