import core.Encoder
import core.Gpu
import core.GpuDevice
import draw.Canvas
import draw.Draw
import draw.Gizmo
import draw.Marks
import draw.Streams
import gpu.Gfx
import particles.Particles
import stage.Stage
import RoccoGpu

## What `make!` of `Kit.objects` gets: it makes the GPU objects that the game draws with and that no other
## field of the spec makes. An error names the part, and `Kit.status` has it in `Failed`.
##
## ```roc
## make!: |gpu| {
## 	marks = gpu.marks!()?
## 	map = gpu.canvas!({ width: 128, height: 128 })?
## 	Ok({ marks, map })
## },
## ```
RoccoObjects(s) :: {
	screen : RoccoGpu.Screen(s),
	config : Stage.Config,
	parts : Stage.Parts,
}.{

	## `config` is the picture of the spec, fitted to the device.
	new : RoccoGpu.Screen(s), Stage.Config, Stage.Parts -> RoccoObjects(s)
	new = |screen, config, parts| { screen, config, parts }

	## The marks on the ground, for `Marks.draw`. `Marks.picture` draws nothing with them.
	marks! : RoccoObjects(s) => Try(Marks.Handles, Str)
	marks! = |{ screen, config, parts }| Ok(Marks.handles(parts, named("the marks", RoccoGpu.make!(screen, Marks.kit(config)))?, Draw.no_handles))

	## A picture that the game writes, such as a small map, for `Canvas.write` and `Canvas.draw`.
	canvas! : RoccoObjects(s), Canvas.Size => Try(Canvas.Handles, Str)
	canvas! = |{ screen, config, parts }, size| Ok(Canvas.handles(parts, named("the canvas", RoccoGpu.make!(screen, Canvas.kit(config, size)))?, size))

	## The pipelines of `Streams`, for bodies and meshes that are in buffers of the GPU.
	streams! : RoccoObjects(s) => Try(Streams.Handles, Str)
	streams! = |{ screen, config, parts: _ }| Ok(Streams.handles(named("the streams", RoccoGpu.make!(screen, Streams.kit(config)))?))

	## The pipeline of lines, for `Gizmo.draw`.
	gizmo! : RoccoObjects(s) => Try(Gizmo.Handles, Str)
	gizmo! = |{ screen, config, parts }| Ok(Gizmo.handles(parts, named("the lines", RoccoGpu.make!(screen, Gizmo.kit(config)))?))

	## A population of particles. `passes` of the spec emits and steps `fx`, and `show` draws it with `art`.
	particles! : RoccoObjects(s), Particles.Config => Try({ fx : Particles(GpuDevice.Buffer, Encoder.Pipeline), art : Particles.Handles }, Str)
	particles! = |{ screen, config, parts }, conf| {
		fx = match Particles.new!(screen.device, Gpu.on(screen.device), conf, |b| b.id) {
			Ok(made) => made
			Err(Failed(e)) => return named("the particles", Err(e))
			Err(Refused(_)) => return Err("the particles: the config is wrong")
		}
		Ok({ fx, art: Particles.handles(parts, named("the particles", RoccoGpu.make!(screen, Particles.kit(config, conf, fx.ids())))?) })
	}

	## The objects of any other kit. `kit` gets the config of the picture.
	make! : RoccoObjects(s), (Stage.Config -> Gfx.Kit) => Try(Gfx.Made, Str)
	make! = |{ screen, config, parts: _ }, kit| named("a kit", RoccoGpu.make!(screen, kit(config)))

	## A new buffer with these bytes.
	upload! : RoccoObjects(s), List(GpuDevice.Usage), List(U8) => Try(GpuDevice.Buffer, Str)
	upload! = |{ screen, config: _, parts: _ }, usage, bytes| named("a buffer", screen.device.upload!({ usage, owner: Surface(screen.surface) }, bytes))

	## The parts of the picture, for the `handles` function of a package.
	installed : RoccoObjects(s) -> Stage.Parts
	installed = |{ screen: _, config: _, parts }| parts
}

named : Str, Try(a, GpuDevice.Error) -> Try(a, Str)
named = |part, made| made.map_err(|e| "${part}: ${GpuDevice.message(e)}")

expect named("the marks", Err(NoGpu)) == Err("the marks: ${GpuDevice.message(NoGpu)}") and named("the marks", Ok(3.U64)) == Ok(3)
