import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import fx.Particles
import input.Binding
import input.Bindings
import input.Mapper
import phys.Phys
import phys.Sim
import rbgpu.Rg
import rocco.RoccoInput
import worker.Port

## Each value here is a Boink value given to a function of rocconstein that names only the
## methods it needs. A method that core renames or retypes fails this check.
Types :: [].{

	## `GpuDevice` as `Rg.GpuMaker`, the buffers of a store.
	store! : GpuDevice(s), Rg.Spec => Try(Rg.Store(GpuDevice.Buffer), [Refused(Rg.Problem), Failed(GpuDevice.Error)])
	store! = |device, spec| Rg.new!(device, spec, |b| b.id)

	## `Gpu` as `Rg.GpuCompiler`, the pipelines of a graph. `GpuDevice` compiles no compute
	## kernel: the compiler of an app is `Gpu.on(device)`.
	compile! : GpuDevice(s), Rg.Store(GpuDevice.Buffer), Rg.Graph => Try(Rg.Compiled(Gpu.Pipeline), [Refused(Rg.Problem), Failed(GpuDevice.Error)])
	compile! = |device, store, graph| Rg.compile!(Gpu.on(device), store, graph)

	## Both in the load task of a package: the particles.
	particles! : GpuDevice(s), Particles.Config => Try(Particles(GpuDevice.Buffer, Gpu.Pipeline), [Refused(Rg.Problem), Failed(GpuDevice.Error)])
	particles! = |device, config| Particles.new!(device, Gpu.on(device), config, |b| b.id)
}

# `Controls` as the controls of `Mapper.eval`, through `RoccoInput`.
Act := [Jump].{
	index : Act -> U64
	index = |_| 8
}

keys : Bindings(Act)
keys = Bindings.new([("jump", Jump)], [{ name: "play", modal: False, bindings: [Binding.on(Jump, Key(KeyD))] }])

# A frame with KeyD held and pressed, or an arrival turn with nothing. Byte 52 is the turn, and
# the keys that are down and pressed start at the bytes 56 and 88.
frame_of : U8, U8 -> Frame.Input
frame_of = |arrival, key| {
	fixed = List.repeat(0.U8, 148).map_with_index(|_, i| if (i == 0) 1 else if (i == 52) arrival else if (i == 56 or i == 88) key else 0)
	Frame.decode({ fixed, events: [], readbacks: [], mail: [] })
}

# A vsync turn has the press. An arrival turn after it has the key held and no press.
expect {
	first = RoccoInput.actions(Mapper.new({}), keys, frame_of(0, 8))
	second = RoccoInput.actions(first.mapper, keys, frame_of(7, 0))
	first.first.pressed(Jump) and second.first.down(Jump) and !second.first.pressed(Jump) and !second.later.pressed(Jump)
}

# `Encoder` as the pen of `Port.send`: a post to the port. `Frame.Arrivals` as the mail of
# `Port.take`: only the answer to this post, not one of another port or to another stamp.
batch : List(U8)
batch = [1, 2, 3, 4]

expect {
	(port, pen) = Port.send(Port.new(5), Encoder.new({}), 9, batch)
	stamp = stamp_of(pen.bytes())
	mail = Frame.Arrivals.empty({}).answer({ tag: 5, stamp, bytes: batch }).answer({ tag: 6, stamp, bytes: [] }).answer({ tag: 5, stamp: 9, bytes: [] })
	(_, got) = Port.take(port, mail, [], |l, a, m| l.append((a.stamp, a.len, m.u32_at(a.at))))
	pen.bytes() == Encoder.new({}).post(5, stamp, batch).bytes() and got == [(9, 4, 0x04030201)]
}

# The stamp of the first post: a U64 after the header of the list, the head of the record and the port.
stamp_of : List(U8) -> U64
stamp_of = |bytes| bytes.sublist({ start: 12, len: 8 }).fold_rev(0, |b, n| n.shl_wrap(8).bitwise_or(b.to_u64()))

# The same through `Sim`, as a game calls them: a turn takes the mail and seals into the frame's
# list.
expect {
	match Sim.start(Phys.config(8), Port.new(5)) {
		Ok(sim) => {
			(gated, _) = sim.turn(Vsync).take(Frame.Arrivals.empty({})).gate()
			(_, pen) = gated.seal(Encoder.new({}))
			pen.bytes().len() > Encoder.new({}).bytes().len()
		}
		Err(_) => Bool.False
	}
}

# A store with one read.
read_spec : Rg.Spec
read_spec = {
	capacity: 4,
	streams: [{ stride: 4, doubled: Bool.False }],
	params_windows: 0,
	events: [],
	reads: [Records({ role: Fixed(0), first: 0, count: 4 })],
	latency: Fixed(1),
	max_steps: 4,
	stall_frames: 60,
	tag: 7,
}

read_store : Try(Rg.Store(GpuDevice.Buffer), Rg.Problem)
read_store =
	match Rg.layout(read_spec) {
		Ok(sizes) =>
			Rg.from_buffers(
				read_spec,
				sizes.map_with_index(
					|len, i| {
						buf : GpuDevice.Buffer
						buf = { id: i + 1, len }
						{ buf, id: i + 1 }
					},
				),
			)
		Err(problem) => Err(problem)
	}

# `Frame.Arrivals` as the readbacks of a GPU store (`store.take`).
expect {
	match read_store {
		Ok(store) => store.turn(Vsync).take(Frame.Arrivals.empty({})).dropped_count() == 0
		Err(_) => Bool.False
	}
}
