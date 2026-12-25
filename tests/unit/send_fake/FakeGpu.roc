import pf.Host
import core.Encoder
import core.Frame
import core.Gpu

## A CPU fake of a GPU handle with `submit!`, `send!` and `wait!`: it reads the records of a
## list with `Encoder.fold`, runs a list at `send!` and keeps what it gave by ticket. Its
## state is in cell 0 of the host. Its one "kernel" adds 1 to each byte of the first bound
## buffer.
FakeGpu := { tag : {} }.{

	State : { buffers : List(List(U8)), sent : List({ id : U64, done : Gpu.Done }), tickets : U64 }

	## A device with these buffers; their handles are 0, 1, and so on.
	start! : List(List(U8)) => FakeGpu
	start! = |buffers| {
		put!({ buffers, sent: [], tickets: 0 })
		{ tag: {} }
	}

	submit! : FakeGpu, Encoder => Try(Frame.Arrivals, [Invalid(Str)])
	submit! = |_, encoder| {
		state = take!({})
		ran = run(state.buffers, encoder)
		put!({ ..state, buffers: ran.buffers })
		Ok(ran.arrivals)
	}

	send! : FakeGpu, Encoder, { ahead : U32 } => Try(Gpu.Sent, [Invalid(Str)])
	send! = |_, encoder, _| {
		state = take!({})
		ran = run(state.buffers, encoder)
		id = state.tickets + 1
		done = { arrivals: ran.arrivals, busy_ns: 1000000, exact: Bool.False }
		put!({ buffers: ran.buffers, sent: state.sent.append({ id, done }), tickets: id })
		Ok({ id: id })
	}

	wait! : FakeGpu, Gpu.Sent => Try(Gpu.Done, [Invalid(Str)])
	wait! = |_, ticket| {
		state = take!({})
		found = state.sent.keep_if(|s| s.id == ticket.id)
		put!({ ..state, sent: state.sent.drop_if(|s| s.id == ticket.id) })
		match found.first() {
			Ok(s) => Ok(s.done)
			Err(_) => Err(Invalid("unknown ticket ${ticket.id.to_str()}"))
		}
	}
}

take! : {} => FakeGpu.State
take! = |{}| Box.unbox(Host.cell_take!(Host.Slot.Slot(0)))

put! : FakeGpu.State => {}
put! = |state| Host.cell_put!(0, Box.box(state))

run : List(List(U8)), Encoder -> { buffers : List(List(U8)), arrivals : Frame.Arrivals }
run = |buffers, encoder|
	encoder.fold(
		{ buffers, arrivals: Frame.Arrivals.empty({}) },
		|acc, record|
			match record {
				WriteBuffer(w) => { ..acc, buffers: change(acc.buffers, w.buffer, |old| old.take_first(w.offset).concat(w.data).concat(old.drop_first(w.offset + w.data.len()))) }
				Dispatch(d) =>
					match d.binds.first() {
						Ok(id) => { ..acc, buffers: change(acc.buffers, id, |old| old.map(|x| x.plus_wrap(1))) }
						Err(_) => acc
					}
				ReadBuffer(r) => {
					bytes = (acc.buffers.get(r.buffer) ?? []).sublist({ start: r.offset, len: r.count.to_u64() })
					{ ..acc, arrivals: acc.arrivals.answer({ tag: r.tag, stamp: r.stamp, bytes }) }
				}
				_ => acc
			},
	)

change : List(List(U8)), U64, (List(U8) -> List(U8)) -> List(List(U8))
change = |buffers, id, f| buffers.set(id, f(buffers.get(id) ?? [])) ?? buffers
