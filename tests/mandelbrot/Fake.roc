import pf.Host
import mandelbrot.Cpu
import mandelbrot.Kernels

## A CPU fake of a GPU handle for `mandelbrot.Render`: its buffers and surfaces live in cell
## 0 of the host, and a dispatch runs the CPU twin of the kernel. It checks the bindings as a
## host does (count, access, stride).
Fake := { tag : {} }.{

	State : {
		buffers : List(List(U8)),
		surfaces : List(List(U8)),
		log : List(Str),
		dispatches : U64,
		frames : U64,
		reads : U64,
		# The step dispatches, and the dispatches left before `Canceled` (a cancel of the task).
		steps : U64,
		fuse : U64,
	}

	Buffer := { id : U64 }

	Surface := { id : U64, width : U32, height : U32 }

	empty : Fake.State
	empty = { buffers: [], surfaces: [], log: [], dispatches: 0, frames: 0, reads: 0, steps: 0, fuse: 1_000_000 }

	## A new fake device with one surface.
	start! : U32, U32 => (Fake, Fake.Surface)
	start! = |width, height| {
		zeros = List.repeat(0, width.to_u64() * height.to_u64() * 4)
		_ = Host.cell_take!(0)
		put!({ ..Fake.empty, surfaces: [zeros] })
		({ tag: {} }, { id: 0, width, height })
	}

	## Another surface on the same device.
	start_more! : U32, U32 => (Fake, Fake.Surface)
	start_more! = |width, height| {
		state = take!({})
		id = state.surfaces.len()
		put!({ ..state, surfaces: state.surfaces.append(List.repeat(0, width.to_u64() * height.to_u64() * 4)) })
		({ tag: {} }, { id, width, height })
	}

	## Cancel the task at the dispatch after the next `n`.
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

	upload! : Fake, { usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]), owner : [Task, App, Surface(Fake.Surface)] }, List(U8) => Try(Fake.Buffer, [Canceled, Invalid(Str)])
	upload! = |_, _, bytes| Ok(add!(bytes))

	buffer! : Fake, { size : U64, usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]), owner : [Task, App, Surface(Fake.Surface)] } => Try(Fake.Buffer, [Canceled, Invalid(Str)])
	buffer! = |_, options| Ok(add!(List.repeat(0, options.size)))

	## `write!` of a buffer from its start.
	put_bytes! : Fake.Buffer, List(U8) => {}
	put_bytes! = |buffer, bytes| {
		state = take!({})
		old = state.buffers.get(buffer.id) ?? []
		put!({ ..state, buffers: state.buffers.set(buffer.id, bytes.concat(old.drop_first(bytes.len()))) ?? state.buffers })
	}

	pipeline! : Fake, Kernels.Kernel => Try(Kernels.Kernel, [Canceled, Invalid(Str)])
	pipeline! = |_, kernel| {
		state = take!({})
		put!({ ..state, log: state.log.append(if (kernel.source == Kernels.direct.source) "direct" else if (kernel.source == Kernels.perturb.source or kernel.source == Kernels.shallow.source) "perturb" else "other") })
		Ok(kernel)
	}

	dispatch_grid! : Fake, Kernels.Kernel, List([Buf(Fake.Buffer), Tex({}), Surf(Fake.Surface)]), { x : U32, y : U32, z : U32 } => Try({}, [Canceled, Invalid(Str)])
	dispatch_grid! = |_, kernel, binds, n| {
		state = take!({})
		if state.fuse == 0 {
			put!(state)
			return Err(Canceled)
		}
		# The workgroups of each dimension, and the items as the kernel counts them.
		groups = (n.x + 63).div_trunc_by(64)
		if groups > 65535 or n.y > 65535 or n.z != 1 {
			put!(state)
			return Err(Invalid("more than 65535 workgroups in one dimension"))
		}
		items = groups.to_u64() * 64 * n.y.to_u64()
		if binds.len() != kernel.bindings.len() {
			put!(state)
			return Err(Invalid("binding count"))
		}
		var $inputs = []
		var $out_buffer = 0
		var $out_surface = 0
		var $out_len = 0
		var $to_surface = Bool.False
		var $slot = 0
		for bind in binds {
			binding = kernel.bindings.get($slot) ?? { slot: 0, access: Read, stride: 0 }
			match bind {
				Buf(b) => {
					bytes = state.buffers.get(b.id) ?? []
					if binding.access == Surface or bytes.len() % binding.stride.to_u64() != 0 {
						put!(state)
						return Err(Invalid("stride or access of binding ${$slot.to_str()}"))
					}
					if binding.access == ReadWrite {
						$out_buffer = b.id
						$out_len = bytes.len()
					} else {
						$inputs = $inputs.append(bytes)
					}
				}
				Surf(s) => {
					if binding.access != Surface {
						put!(state)
						return Err(Invalid("surface in a buffer binding"))
					}
					$out_surface = s.id
					$out_len = s.width.to_u64() * s.height.to_u64() * 4
					$to_surface = Bool.True
				}
				Tex(_) => {
					put!(state)
					return Err(Invalid("texture"))
				}
			}
			$slot = $slot + 1
		}
		out = Cpu.dispatch(kernel, $inputs, items, $out_len)
		new_state =
			if $to_surface {
				old = state.surfaces.get($out_surface) ?? []
				# The invocations past the grid keep the old pixels.
				pixels = out.concat(old.drop_first(out.len()))
				{ ..state, surfaces: state.surfaces.set($out_surface, pixels) ?? state.surfaces }
			} else {
				old = state.buffers.get($out_buffer) ?? []
				bytes = out.concat(old.drop_first(out.len()))
				{ ..state, buffers: state.buffers.set($out_buffer, bytes) ?? state.buffers }
			}
		stepped = if (kernel.source == Kernels.direct.source or kernel.source == Kernels.perturb.source or kernel.source == Kernels.shallow.source) 1 else 0
		put!({ ..new_state, dispatches: new_state.dispatches + 1, fuse: new_state.fuse - 1, steps: new_state.steps + stepped })
		Ok({})
	}

	read! : Fake, Fake.Buffer, U64, U64 => Try(List(U8), [Canceled, Invalid(Str)])
	read! = |_, buffer, offset, len| {
		state = take!({})
		bytes = (state.buffers.get(buffer.id) ?? []).sublist({ start: offset, len })
		put!({ ..state, reads: state.reads + 1 })
		Ok(bytes)
	}

	frame! : Fake, Fake.Surface => Try({}, [Canceled, Invalid(Str)])
	frame! = |_, _| {
		state = take!({})
		put!({ ..state, frames: state.frames + 1 })
		Ok({})
	}
}

take! : {} => Fake.State
take! = |{}| Box.unbox(Host.cell_take!(0))

put! : Fake.State => {}
put! = |state| Host.cell_put!(0, Box.box(state))

add! : List(U8) => Fake.Buffer
add! = |bytes| {
	state = take!({})
	id = state.buffers.len()
	put!({ ..state, buffers: state.buffers.append(bytes) })
	{ id: id }
}
