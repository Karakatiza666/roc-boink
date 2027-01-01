import core.Encoder
import core.GpuDevice
import rbgpu.Rg
import fx.Particles
import Rec

## The cases of particles. The commands are the words of `core.Encoder`, which run.mjs
## decodes as the hosts do. The buffers are those of the same calls on the CPU executor.
ParticlesCases :: [].{}

spray : U32, F32, F32, U32 -> Particles.Burst
spray = |count, x, y, seed| {
	at: { x, y, z: 0 },
	toward: { x: 0.2, y: -1, z: 0 },
	spread: 1.2,
	speed: { min: 20, max: 90 },
	life: { min: 0.6, max: 3 },
	style: seed % 2,
	count,
	seed,
}

# The same calls on any pen.
drive = |fx0, pen0, steps, per_step| {
	var $fx = fx0
	var $pen = pen0
	var $i = 0.U32
	while $i < steps {
		(f1, p1) = $fx.emit($pen, spray(per_step, 50 + $i.to_f32(), 55, $i))
		x = 20 + 3 * $i.to_f32()
		f2 = f1.clear_mirrors().mirror_at({ x, y: 80, z: 0, r: 8, vx: 90, vy: 0, vz: 0 }).mirror_at({ x: 60, y: 40, z: 0, r: 12, vx: 0, vy: 0, vz: 0 })
		(f3, p2) = f2.step(p1, 0.0166667)
		$fx = f3
		$pen = p2
		$i = $i + 1
	}
	($fx, $pen)
}

case : Str, Particles.Config, U32, U32 -> Str
case = |name, cfg, steps, per_step| {
	spec = Particles.spec(cfg)
	graph = Particles.graph(cfg)
	sizes = Rg.layout(spec) ?? crash "layout"
	made = sizes.map_with_index(
		|len, i| {
			id = i + 1
			buf : GpuDevice.Buffer
			buf = { id, len }
			{ buf, id }
		},
	)
	store = Rg.from_buffers(spec, made) ?? crash "buffers"
	pipes = graph.kernels.map_with_index(
		|_, i| {
			p : Encoder.Pipeline
			p = { id: i + 1 }
			p
		},
	)
	compiled = Rg.compile(store, graph, Rg.default_limits, pipes) ?? crash "compile"
	(_, enc) = drive(Particles.from(cfg, store, compiled), Encoder.new({}), steps, per_step)
	cpu0 = Particles.on_cpu(cfg) ?? crash "on_cpu"
	(_, cpu) = drive(cpu0.fx, cpu0.cpu, steps, per_step)
	ids = made.map(|m| m.id)
	buffers = sizes.map_with_index(|len, i| "{\"id\":${(i + 1).to_str()},\"size\":${len.to_str()}}")
	frame = "{\"list\":\"${Rec.hex(enc.bytes())}\",\"expect\":${Rec.contents(cpu, ids)}}"
	Rec.case({ name: "particles ${name}", faults: cpu.faults().len(), kernels: graph.kernels, buffers, frames: [frame], extra: "" })
}

plain : Particles.Config
plain = {
	..Particles.config(256, [{ ..Particles.style, bounce: 0.5 }, { ..Particles.style, gravity: 0.5, drag: 0.4, bounce: 0.2 }]),
	space: Flat,
	gravity: { x: 5, y: 60, z: 0 },
	radius: 1,
	walls: Walls({ low: { x: 0, y: 0, z: -5 }, high: { x: 100, y: 100, z: 5 } }),
}

expect {
	dbg case("plain", plain, 1, 40)
	dbg case("plain ring wrap", plain, 30, 25)
	dbg case("contacts", { ..plain, contacts: Contacts({ stiffness: 0.2 }), radius: 2 }, 3, 60)
	dbg case("contacts 20 steps", { ..plain, capacity: 128, contacts: Contacts({ stiffness: 0.2 }), radius: 2 }, 20, 6)
	True
}
