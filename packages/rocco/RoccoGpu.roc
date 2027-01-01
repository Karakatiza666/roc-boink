import assets.Library
import core.Gpu
import core.GpuDevice
import core.Io
import core.Render
import draw.Models
import gpu.Gfx
import stage.Stage

## The GPU objects of the engine packages. Each package describes its objects as a `Gfx.Kit`, and
## `make!` makes them.
##
## ```roc
## screen = RoccoGpu.open!(io, "board")?
## { config, parts } = RoccoGpu.stage!(screen, Scenery.desktop.config())?
## stage = Stage.new(config).install(parts)
## ```
RoccoGpu :: [].{

	Screen(s) : { device : GpuDevice(s), render : Render(s), surface : GpuDevice.Surface }

	## Open the device and the canvas `<canvas data-gpu="NAME">`. It waits until the canvas has a
	## size.
	open! : Io(s), Str => Try(RoccoGpu.Screen(s), GpuDevice.Error)
	open! = |io, canvas| {
		device = GpuDevice.open!(io)?
		surface = device.target!(canvas)?
		Ok({ device, render: Render.on(device), surface })
	}

	## Make all objects of a kit. The surface owns the buffers and the textures.
	make! : RoccoGpu.Screen(s), Gfx.Kit => Try(Gfx.Made, GpuDevice.Error)
	make! = |screen, kit| {
		pipelines = if (kit.shapes.is_empty()) [] else screen.render.pipelines!(kit.shapes)?
		RoccoGpu.make_with!(screen, kit, pipelines)
	}

	## Make the objects of a kit whose pipelines exist, in the order of its shapes.
	make_with! : RoccoGpu.Screen(s), Gfx.Kit, List(Render.Pipeline) => Try(Gfx.Made, GpuDevice.Error)
	make_with! = |{ device, render, surface }, kit, pipelines| {
		var $buffers = []
		for b in kit.buffers {
			made = if (b.data.is_empty()) device.buffer!({ size: b.size, usage: b.usage, owner: Surface(surface) })? else device.upload!({ usage: b.usage, owner: Surface(surface) }, b.data)?
			$buffers = $buffers.append(made.id)
		}
		var $textures = []
		for t in kit.textures {
			made = match t.size {
				Follow(scale) => device.follow!(surface, { scale, format: t.format, usage: t.usage, samples: t.samples, mips: t.mips })?
				Fixed({ width, height }) => device.texture!({ width, height, format: t.format, usage: t.usage, dimension: if (t.layers > 0) D2Array else D2, layers: t.layers.max(1), mips: t.mips, samples: t.samples, owner: Surface(surface) }, t.data)?
			}
			$textures = $textures.append(made.id)
		}
		var $samplers = []
		for s in kit.samplers {
			made = device.sampler!({ filter: s.filter, wrap: s.wrap, compare: compare_of(s.compare), anisotropy: s.anisotropy, lod_min: s.?lod_min ?? 0 })?
			$samplers = $samplers.append(made.id)
		}
		parts = { buffers: $buffers, textures: $textures, samplers: $samplers }
		var $groups = []
		for g in kit.groups {
			pipeline = pipelines.get(g.shape) ? |_| Invalid("a group of a kit names shape ${g.shape.to_str()} of ${pipelines.len().to_str()}")
			made = render.bind_group!(pipeline, g.group, g.entries.map(|e| entry_of(parts, e)))?
			$groups = $groups.append(made.id)
		}
		Ok({ pipelines: pipelines.map(|p| p.id), buffers: parts.buffers, textures: parts.textures, samplers: parts.samplers, groups: $groups })
	}

	## The stage of a canvas for a game that runs its own loop: `picture` fitted to the device,
	## and the parts for `Stage.install` of `Stage.new(config)`.
	stage! : RoccoGpu.Screen(s), Stage.Config => Try({ config : Stage.Config, parts : Stage.Parts }, GpuDevice.Error)
	stage! = |screen, picture| {
		config = Stage.fit(picture, screen.render.caps!()?)
		made = RoccoGpu.make!(screen, Stage.kit(config))?
		Ok({ config, parts: Stage.parts(config, screen.surface.id, made) })
	}

	## The buffers and pipelines of `Models`, with the meshes of the built-in models in them.
	## `config` and `parts` are those of `stage!`, and `room` sizes the buffers.
	models! : RoccoGpu.Screen(s), Stage.Config, Stage.Parts, Library.Config => Try(Models.Handles, GpuDevice.Error)
	models! = |screen, config, parts, room| {
		pose = Gpu.on(screen.device).pipeline!(Models.pose_kernel)?
		handles = Models.handles(parts, RoccoGpu.make!(screen, Models.kit(config, room))?, pose.id)
		filled = Models.fill(Stage.new(config).install(parts).turn(), handles).finish()
		RoccoGpu.submit!(screen, filled.commands())?
		Ok(handles)
	}

	## The body of a load task for `ctx.run!`: a GPU error goes to the model through `note`.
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

	## Run a command list from a task. It waits until the GPU has finished.
	submit! : RoccoGpu.Screen(s), List(U8) => Try({}, GpuDevice.Error)
	submit! = |{ device, render: _, surface: _ }, commands| {
		_ = device.op!(136, 0, "", commands)?
		Ok({})
	}

	## A handle as a value of core, for calls that read the handle only.
	buffer_of : U64 -> GpuDevice.Buffer
	buffer_of = |id| { id, len: 0 }

	pipeline_of : U64 -> Render.Pipeline
	pipeline_of = |id| { id: id }

	texture_of : U64 -> GpuDevice.Texture
	texture_of = |id| { id, width: 0, height: 0, format: Rgba8 }
}

compare_of : [NoCompare, LessEqual, GreaterEqual] -> GpuDevice.Compare
compare_of = |c|
	match c {
		NoCompare => None
		LessEqual => LessEqual
		GreaterEqual => GreaterEqual
	}

entry_of : { buffers : List(U64), textures : List(U64), samplers : List(U64) }, Gfx.Entry -> Render.Entry
entry_of = |made, e| {
	at = |list, i| list.get(i) ?? 0
	match e {
		Buf(i) => Buf(RoccoGpu.buffer_of(at(made.buffers, i)), 0, 0)
		BufPart(i, offset, size) => Buf(RoccoGpu.buffer_of(at(made.buffers, i)), offset, size)
		Tex(i) => Tex(RoccoGpu.texture_of(at(made.textures, i)))
		Samp(i) => Samp({ id: at(made.samplers, i) })
		OldBuf(id) => Buf(RoccoGpu.buffer_of(id), 0, 0)
		OldBufPart(id, offset, size) => Buf(RoccoGpu.buffer_of(id), offset, size)
		OldTex(id) => Tex(RoccoGpu.texture_of(id))
		OldSamp(id) => Samp({ id: id })
	}
}

words : Render.Entry -> (Str, U64, U64, U64)
words = |e|
	match e {
		Buf(b, offset, size) => ("buf", b.id, offset, size)
		Tex(t) => ("tex", t.id, 0, 0)
		Samp(s) => ("samp", s.id, 0, 0)
	}

expect {
	made = { buffers: [7, 8], textures: [9], samplers: [5] }
	[Buf(1), BufPart(1, 256, 16), Tex(0), Samp(0), OldBuf(3), OldBufPart(3, 4, 8), OldTex(2), OldSamp(6)].map(|e| words(entry_of(made, e)))
		== [("buf", 8, 0, 0), ("buf", 8, 256, 16), ("tex", 9, 0, 0), ("samp", 5, 0, 0), ("buf", 3, 0, 0), ("buf", 3, 4, 8), ("tex", 2, 0, 0), ("samp", 6, 0, 0)]
}
