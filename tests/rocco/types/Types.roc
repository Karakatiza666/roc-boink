import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import fx.Particles
import input.Mapper
import input.Source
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
	index = |_| 0
}

jump : List(Source.Context(Act))
jump = [{ name: "play", priority: 0, on: Bool.True, bindings: [Source.bind(Jump, Key(Space), Pressed)] }]

frame : Frame.Input
frame = Frame.decode({ fixed: [1, 0, 0, 0, 14, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], events: [], readbacks: [], mail: [] })

expect !Mapper.eval(Mapper.new({}), jump, frame.controls, frame.now_ns).first.pressed(Jump)

expect !RoccoInput.eval(Mapper.new({}), jump, frame).first.pressed(Jump)

# `Frame.Arrivals` as the mail of `Port.take`: only the answer of the port's own tag.
mail : Frame.Arrivals
mail = Frame.Arrivals.empty({}).answer({ tag: 5, stamp: 9, bytes: [1, 2, 3, 4] }).answer({ tag: 6, stamp: 9, bytes: [] })

expect {
	(_, got) = Port.take(Port.new(5), mail, [], |l, a, m| l.append((a.stamp, a.len, m.u32_at(a.at))))
	got == [(9, 4, 0x04030201)]
}

# `Encoder` as the pen of `Port.send`: a post to the port.
expect {
	(_, pen) = Port.send(Port.new(5), Encoder.new({}), 9, [1, 2, 3, 4])
	pen.bytes() == Encoder.new({}).post(5, 9, [1, 2, 3, 4]).bytes()
}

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
