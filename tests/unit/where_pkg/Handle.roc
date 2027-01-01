import pf.Host
import double.Double

## A CPU fake of a GPU handle: its state is in cell 0 of the host. Its one "kernel" doubles
## the words of the first buffer.
Handle := { tag : {} }.{

	State : { buffers : List(List(U8)), log : List(Str) }

	Buffer := { id : U64 }

	Surface := { id : U64 }

	empty : Handle.State
	empty = { buffers: [], log: [] }

	on : {} -> Handle
	on = |{}| { tag: {} }

	surface : U64 -> Handle.Surface
	surface = |id| { id: id }

	log! : {} => List(Str)
	log! = |{}| {
		state = take!({})
		put!(state)
		state.log
	}

	upload! : Handle, { usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]), owner : [Task, App, Surface(Handle.Surface)] }, List(U8) => Try(Handle.Buffer, [Canceled])
	upload! = |_, options, bytes| {
		state = take!({})
		owner = match options.owner {
			Task => "task"
			App => "app"
			Surface(_) => "surface"
		}
		id = state.buffers.len()
		put!({ buffers: state.buffers.append(bytes), log: state.log.append("upload ${bytes.len().to_str()} ${owner}") })
		Ok({ id: id })
	}

	pipeline! : Handle, Double.Kernel => Try(Str, [Canceled])
	pipeline! = |_, kernel| {
		note!("pipeline ${kernel.source}")
		Ok(kernel.source)
	}

	dispatch! : Handle, Str, List([Buf(Handle.Buffer), Tex({}), Surf(Handle.Surface)]), U32 => Try({}, [Canceled])
	dispatch! = |_, pipeline, binds, items| {
		state = take!({})
		var $buffers = state.buffers
		var $surface = 0
		for bind in binds {
			match bind {
				Buf(b) => {
					old = $buffers.get(b.id) ?? []
					doubled = double_words(old)
					$buffers = $buffers.set(b.id, doubled) ?? $buffers
				}
				Surf(s) => {
					$surface = s.id
				}
				Tex(_) => {}
			}
		}
		put!({ buffers: $buffers, log: state.log.append("dispatch ${pipeline} ${items.to_str()} surface ${$surface.to_str()}") })
		Ok({})
	}

	read! : Handle, Handle.Buffer, U64, U64 => Try(List(U8), [Canceled])
	read! = |_, buffer, offset, len| {
		state = take!({})
		bytes = (state.buffers.get(buffer.id) ?? []).sublist({ start: offset, len })
		put!({ ..state, log: state.log.append("read ${len.to_str()}") })
		Ok(bytes)
	}

	frame! : Handle, Handle.Surface => Try({}, [Canceled])
	frame! = |_, shown| {
		note!("frame ${shown.id.to_str()}")
		Ok({})
	}
}

take! : {} => Handle.State
take! = |{}| Box.unbox(Host.cell_take!(Host.Slot.Slot(0)))

put! : Handle.State => {}
put! = |state| Host.cell_put!(0, Box.box(state))

note! : Str => {}
note! = |line| {
	state = take!({})
	put!({ ..state, log: state.log.append(line) })
}

double_words : List(U8) -> List(U8)
double_words = |bytes| {
	var $out = []
	var $i = 0
	while $i + 4 <= bytes.len() {
		at = $i
		byte = |k| (bytes.get(at + k) ?? 0).to_u32().shl_wrap(8 * k.to_u8_wrap())
		w = byte(0).bitwise_or(byte(1)).bitwise_or(byte(2)).bitwise_or(byte(3)).times_wrap(2)
		$out = $out.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap())
		$i = $i + 4
	}
	$out
}
