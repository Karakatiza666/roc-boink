import core.GpuDevice
import core.Io
import core.Render
import draw.Draw
import draw.Solid
import draw.Sprites

## The GPU objects of a game's scene, made in a load task, and the resizes of its surface.
##
## ```roc
## scene! = |io| {
##     screen = RoccoGpu.open!(io, "board")?
##     made = RoccoGpu.solid!(screen, { limits: [16, 256], clear: { r: 0, g: 0, b: 0, a: 1 } })?
##     io.write!(|m| { ..m, solid: m.solid.ready(made.scene), size: screen.size })
##     RoccoGpu.follow_solid!(io, screen, made.scene, |m, t| { ..m, solid: m.solid.retarget(t.target, t.depth), size: t.size })
## }
##
## init! = |_, ctx| {
##     ctx.run!(|io| RoccoGpu.run!(io, scene!, |m, message| { ..m, note: message }))
##     ...
## }
## ```
RoccoGpu :: [].{

	## The device, the render handle and the surface of a canvas, and the size of the surface.
	Screen(s) : { device : GpuDevice(s), render : Render(s), surface : GpuDevice.Surface, size : RoccoGpu.Size }

	## The size of a surface in device pixels.
	Size : { width : U32, height : U32 }

	## A new target after a resize, with its depth texture for a 3D scene (0 for a 2D one).
	Target : { target : U64, depth : U64, size : RoccoGpu.Size }

	## Open the device and draw into the canvas `<canvas data-gpu="NAME">`.
	open! : Io(s), Str => Try(RoccoGpu.Screen(s), GpuDevice.Error)
	open! = |io, canvas| {
		device = GpuDevice.open!(io)?
		render = Render.on(device)
		surface = device.target!(canvas)?
		Ok({ device, render, surface, size: RoccoGpu.size_of(surface) })
	}

	## The size of a surface.
	size_of : GpuDevice.Surface -> RoccoGpu.Size
	size_of = |sf| { width: sf.width, height: sf.height }

	## The GPU objects of `draw.Solid` on the screen: the built-in meshes, the camera and
	## instance buffers for batches of `limits`, the pipeline of `Solid.shape`, its bind group 0
	## and a depth texture. `scene` goes to `Solid.ready`; `camera` is the camera buffer, for the
	## bind groups of the app's own pipelines (`Solid.list_shape`). The app owns every object.
	solid! : RoccoGpu.Screen(s), { limits : List(U32), clear : { r : F32, g : F32, b : F32, a : F32 } } => Try({ scene : Solid.Scene, camera : GpuDevice.Buffer }, GpuDevice.Error)
	solid! = |screen, o| {
		{ device, render, surface, size: _ } = screen
		meshes = Solid.meshes({})
		vertices = device.upload!({ usage: [Vertex], owner: App }, meshes.vertices)?
		indices = device.upload!({ usage: [Index], owner: App }, meshes.indices)?
		camera = device.buffer!({ size: Solid.camera_bytes, usage: [Uniform], owner: App })?
		instances = device.buffer!({ size: Solid.instance_bytes(o.limits), usage: [Vertex], owner: App })?
		pipeline = render.pipeline!(Solid.shape(Screen))?
		group = render.bind_group!(pipeline, 0, [Buf(camera, 0, 0)])?
		depth = RoccoGpu.depth!(device, surface)?
		scene = {
			target: surface.id,
			depth: depth.id,
			pipeline: pipeline.id,
			group: group.id,
			camera: camera.id,
			instances: instances.id,
			vertices: vertices.id,
			indices: indices.id,
			clear: o.clear,
		}
		Ok({ scene, camera })
	}

	## A depth texture of the size of the surface.
	depth! : GpuDevice(s), GpuDevice.Surface => Try(GpuDevice.Texture, GpuDevice.Error)
	depth! = |device, sf| device.texture!({ width: sf.width, height: sf.height, format: Depth32, usage: [Target], owner: App }, [])

	## The GPU objects of `draw.Draw` with the pipeline of `Sprites.shape`: the atlas texture
	## (`Sprites.atlas`, `cells` cells in a row), a sampler, the view and instance buffers for
	## batches of `limits`, and bind group 0. The result goes to `Draw.ready`.
	sprites! : RoccoGpu.Screen(s), { limits : List(U32), cells : U32, atlas : { width : U32, height : U32, bytes : List(U8) }, clear : { r : F32, g : F32, b : F32, a : F32 } } => Try(Draw.Scene, GpuDevice.Error)
	sprites! = |screen, o| {
		{ device, render, surface, size: _ } = screen
		texture = device.texture!({ width: o.atlas.width, height: o.atlas.height, format: Rgba8, usage: [Sampled], owner: App }, o.atlas.bytes)?
		sampler = device.sampler!({ filter: Linear, wrap: Clamp })?
		view = device.buffer!({ size: Sprites.view_bytes, usage: [Uniform], owner: App })?
		instances = device.buffer!({ size: Draw.instance_bytes(o.limits), usage: [Storage], owner: App })?
		pipeline = render.pipeline!(Sprites.shape(Screen))?
		group = render.bind_group!(pipeline, 0, [Buf(view, 0, 0), Buf(instances, 0, 0), Tex(texture), Samp(sampler)])?
		Ok({ target: surface.id, pipeline: pipeline.id, group: group.id, view: view.id, instances: instances.id, cells: o.cells, clear: o.clear })
	}

	## Wait for each resize of the surface and give the model the new target. It returns only
	## with an error (`Canceled` when the task ends), so it is the last step of a load task.
	follow! : Io(s), RoccoGpu.Screen(s), (s, RoccoGpu.Target -> s) => Try({}, GpuDevice.Error)
	follow! = |io, screen, put| {
		var $surface = screen.surface
		while Bool.True {
			$surface = screen.device.resized!($surface)?
			next = { target: $surface.id, depth: 0, size: RoccoGpu.size_of($surface) }
			io.write!(|m| put(m, next))
		}
	}

	## `follow!` of a 3D scene: a new depth texture at each resize. The depth texture of the
	## size before is freed at the next resize, so no list of a frame names a freed texture.
	follow_solid! : Io(s), RoccoGpu.Screen(s), Solid.Scene, (s, RoccoGpu.Target -> s) => Try({}, GpuDevice.Error)
	follow_solid! = |io, screen, scene, put| {
		var $surface = screen.surface
		var $depth = scene.depth
		var $old = 0.U64
		while Bool.True {
			$surface = screen.device.resized!($surface)?
			if $old != 0 {
				screen.device.free!($old)
			}
			$old = $depth
			made = RoccoGpu.depth!(screen.device, $surface)?
			$depth = made.id
			next = { target: $surface.id, depth: made.id, size: RoccoGpu.size_of($surface) }
			io.write!(|m| put(m, next))
		}
	}

	## Run the load task `body!` and give its GPU error to the model as one line (`note`).
	## A canceled task stays canceled.
	run! : Io(s), (Io(s) => Try({}, GpuDevice.Error)), (s, Str -> s) => Try({}, [Canceled])
	run! = |io, body!, note|
		match body!(io) {
			Ok({}) => Ok({})
			Err(Canceled) => Err(Canceled)
			Err(e) => {
				io.write!(|m| note(m, GpuDevice.message(e)))
				Ok({})
			}
		}
}

expect RoccoGpu.size_of({ id: 3, width: 640, height: 480, mode: Target }) == { width: 640, height: 480 }
