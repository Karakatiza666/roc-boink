import Io
import GpuDevice
import Encoder
import Frame

## Drawing on the GPU: render pipelines from WGSL text, bind groups and command lists
## (`Encoder`), over `Io.op!` kinds 134 to 136 (docs/design/gpu-game-design.md 5). Make the
## handle with `Render.on(device)`. A host with no render path answers `Unsupported`.
Render(s) :: { device : GpuDevice(s) }.{

	## A compiled render pipeline. It belongs to the device.
	Pipeline : Encoder.RenderPipeline

	## The resources of one group of a pipeline. It belongs to the device.
	BindGroup : Encoder.BindGroup

	## The stages of one `Slot`.
	Stages : [VertexStage, FragmentStage, BothStages]

	## One resource of a group. `Uniform`: `size` bytes of a uniform buffer; with `dynamic` the
	## offset comes from `bind_group` of the list. `Storage`: a read-only storage buffer of
	## items of `stride` bytes. `Texture2d`: a sampled texture of float texels.
	Slot : { binding : U32, stages : Render.Stages, kind : [Uniform({ size : U32, dynamic : Bool }), Storage({ stride : U32 }), Texture2d, Sampler] }

	## One field of a vertex: `location` of the WGSL input, at `offset` bytes.
	Attribute : { location : U32, format : [F32, F32x2, F32x3, F32x4, U32, U8x4Norm], offset : U32 }

	## One vertex buffer slot.
	VertexBuffer : { stride : U32, step : [PerVertex, PerInstance], attributes : List(Render.Attribute) }

	## A render pipeline. `contract`: 1 (WGSL, this shape). `source`: one WGSL module with the
	## `@vertex` entry `vertex` and the `@fragment` entry `fragment`. `buffers` in slot order,
	## `groups` in group order. `Screen`: the format of the target surface. The depth texture
	## of a pipeline with `Depth` is `Depth32`.
	Shape : {
		contract : U32,
		source : Str,
		vertex : Str,
		fragment : Str,
		buffers : List(Render.VertexBuffer),
		groups : List(List(Render.Slot)),
		topology : [Triangles, TriangleStrip, Lines, Points],
		cull : [None, Back, Front],
		depth : [NoDepth, Depth({ compare : [Less, LessEqual, Greater, Always], write : Bool })],
		color_targets : List({ format : [Screen, Rgba8, Rgba16Float], blend : [Replace, Alpha, Add] }),
	}

	## One entry of a bind group, in the slot order of the group. `Buf(buffer, offset, size)`:
	## `size` bytes from `offset`; a size of 0 means to the end.
	Entry : [Buf(GpuDevice.Buffer, U64, U64), Tex(GpuDevice.Texture), Samp(GpuDevice.Sampler)]

	## The render handle of a device.
	on : GpuDevice(s) -> Render(s)
	on = |device| { device: device }

	## Compile once. The host caches pipelines by their shape. `Invalid` with the message of the
	## WGSL compiler, or when the shape does not match the source.
	pipeline! : Render(s), Render.Shape => Try(Render.Pipeline, GpuDevice.Error)
	pipeline! = |r, shape| {
		# The first line is the mark that `boink build` finds: then the site gets render.js.
		a = r.device.op!(134, shape.contract.to_u64(), shape.source, "boink:core.Render\n".to_utf8().concat(shape_bytes(shape)))?
		Ok({ id: a.num })
	}

	## The group `group` of `pipeline`, with one entry for each slot, in order. `Invalid` when
	## the entries do not fit the slots. It lives until `GpuDevice.free!`.
	bind_group! : Render(s), Render.Pipeline, U32, List(Render.Entry) => Try(Render.BindGroup, GpuDevice.Error)
	bind_group! = |r, pipeline, group, entries| {
		a = r.device.op!(135, pipeline.id, group.to_str(), entries_bytes(entries))?
		Ok({ id: a.num })
	}

	## Run one command list from a task: kind 136, for a still picture, a loading screen or a
	## test. Waits until the GPU has finished and every `read_buffer` of the list is mapped.
	submit! : Render(s), Encoder => Try(Frame.Arrivals, GpuDevice.Error)
	submit! = |r, encoder| {
		a = r.device.op!(136, 0, "", encoder.bytes())?
		Ok(Frame.Arrivals.from_bytes(a.body))
	}
}

# Kind 134 `body`: one line of tab-separated words for each field, in this order: "vertex E",
# "fragment E", "topology T", "cull C", "depth NoDepth" or "depth COMPARE WRITE", one "buffer
# STRIDE STEP LOCATION:FORMAT:OFFSET,..." for each vertex buffer, one "target FORMAT BLEND" for
# each target, then for each group "group" and one "slot BINDING STAGES KIND" for each slot
# (KIND "Uniform SIZE DYNAMIC", "Storage STRIDE", "Texture2d" or "Sampler").
shape_bytes : Render.Shape -> List(U8)
shape_bytes = |s| shape_text(s).to_utf8()

shape_text : Render.Shape -> Str
shape_text = |s| {
	head = [
		"vertex\t${s.vertex}",
		"fragment\t${s.fragment}",
		"topology\t${topology_text(s.topology)}",
		"cull\t${cull_text(s.cull)}",
		depth_text(s.depth),
	]
	buffers = s.buffers.map(buffer_text)
	colors = s.color_targets.map(|t| "target\t${target_format_text(t.format)}\t${blend_text(t.blend)}")
	groups = s.groups.fold([], |lines, slots| lines.append("group").concat(slots.map(slot_text)))
	Str.join_with(head.concat(buffers).concat(colors).concat(groups), "\n")
}

depth_text : [NoDepth, Depth({ compare : [Less, LessEqual, Greater, Always], write : Bool })] -> Str
depth_text = |d|
	match d {
		NoDepth => "depth\tNoDepth"
		Depth(x) => {
			compare = match x.compare {
				Less => "Less"
				LessEqual => "LessEqual"
				Greater => "Greater"
				Always => "Always"
			}
			"depth\t${compare}\t${flag(x.write)}"
		}
	}

flag : Bool -> Str
flag = |b| if (b) "1" else "0"

topology_text : [Triangles, TriangleStrip, Lines, Points] -> Str
topology_text = |t|
	match t {
		Triangles => "Triangles"
		TriangleStrip => "TriangleStrip"
		Lines => "Lines"
		Points => "Points"
	}

cull_text : [None, Back, Front] -> Str
cull_text = |c|
	match c {
		None => "None"
		Back => "Back"
		Front => "Front"
	}

buffer_text : Render.VertexBuffer -> Str
buffer_text = |b| {
	step = match b.step {
		PerVertex => "PerVertex"
		PerInstance => "PerInstance"
	}
	attributes = b.attributes.map(|a| "${a.location.to_str()}:${vertex_format_text(a.format)}:${a.offset.to_str()}")
	"buffer\t${b.stride.to_str()}\t${step}\t${Str.join_with(attributes, ",")}"
}

vertex_format_text : [F32, F32x2, F32x3, F32x4, U32, U8x4Norm] -> Str
vertex_format_text = |f|
	match f {
		F32 => "F32"
		F32x2 => "F32x2"
		F32x3 => "F32x3"
		F32x4 => "F32x4"
		U32 => "U32"
		U8x4Norm => "U8x4Norm"
	}

target_format_text : [Screen, Rgba8, Rgba16Float] -> Str
target_format_text = |f|
	match f {
		Screen => "Screen"
		Rgba8 => "Rgba8"
		Rgba16Float => "Rgba16Float"
	}

blend_text : [Replace, Alpha, Add] -> Str
blend_text = |b|
	match b {
		Replace => "Replace"
		Alpha => "Alpha"
		Add => "Add"
	}

slot_text : Render.Slot -> Str
slot_text = |s| {
	stages = match s.stages {
		VertexStage => "Vertex"
		FragmentStage => "Fragment"
		BothStages => "Both"
	}
	kind = match s.kind {
		Uniform(u) => "Uniform\t${u.size.to_str()}\t${flag(u.dynamic)}"
		Storage(x) => "Storage\t${x.stride.to_str()}"
		Texture2d => "Texture2d"
		Sampler => "Sampler"
	}
	"slot\t${s.binding.to_str()}\t${stages}\t${kind}"
}

# Kind 135 `body`: one line for each entry, "Buf ID OFFSET SIZE", "Tex ID" or "Samp ID".
entries_bytes : List(Render.Entry) -> List(U8)
entries_bytes = |entries| entries_text(entries).to_utf8()

entries_text : List(Render.Entry) -> Str
entries_text = |entries|
	Str.join_with(
		entries.map(
			|e|
				match e {
					Buf(b, offset, size) => "Buf\t${b.id.to_str()}\t${offset.to_str()}\t${size.to_str()}"
					Tex(t) => "Tex\t${t.id.to_str()}"
					Samp(s) => "Samp\t${s.id.to_str()}"
				},
		),
		"\n",
	)

# ------------------------------------------------------------ tests: the bodies of kinds 134, 135

sample : Render.Shape
sample = {
	contract: 1,
	source: "",
	vertex: "vs",
	fragment: "fs",
	buffers: [{ stride: 20, step: PerVertex, attributes: [{ location: 0, format: F32x3, offset: 0 }, { location: 1, format: F32x2, offset: 12 }] }, { stride: 4, step: PerInstance, attributes: [{ location: 2, format: U8x4Norm, offset: 0 }] }],
	groups: [[{ binding: 0, stages: VertexStage, kind: Uniform({ size: 64, dynamic: Bool.True }) }, { binding: 1, stages: FragmentStage, kind: Texture2d }, { binding: 2, stages: FragmentStage, kind: Sampler }], [{ binding: 0, stages: BothStages, kind: Storage({ stride: 16 }) }]],
	topology: Triangles,
	cull: Back,
	depth: Depth({ compare: Less, write: Bool.True }),
	color_targets: [{ format: Screen, blend: Alpha }, { format: Rgba16Float, blend: Replace }],
}

expect shape_text(sample) == "vertex\tvs\nfragment\tfs\ntopology\tTriangles\ncull\tBack\ndepth\tLess\t1\nbuffer\t20\tPerVertex\t0:F32x3:0,1:F32x2:12\nbuffer\t4\tPerInstance\t2:U8x4Norm:0\ntarget\tScreen\tAlpha\ntarget\tRgba16Float\tReplace\ngroup\nslot\t0\tVertex\tUniform\t64\t1\nslot\t1\tFragment\tTexture2d\nslot\t2\tFragment\tSampler\ngroup\nslot\t0\tBoth\tStorage\t16"

expect shape_text({ ..sample, buffers: [], groups: [], depth: NoDepth, color_targets: [], topology: Lines, cull: None }) == "vertex\tvs\nfragment\tfs\ntopology\tLines\ncull\tNone\ndepth\tNoDepth"

expect depth_text(Depth({ compare: Always, write: Bool.False })) == "depth\tAlways\t0"

expect shape_bytes({ ..sample, groups: [], buffers: [], color_targets: [] }) == "vertex\tvs\nfragment\tfs\ntopology\tTriangles\ncull\tBack\ndepth\tLess\t1".to_utf8()

buffer_sample : GpuDevice.Buffer
buffer_sample = { id: 7, len: 1024 }

expect entries_text([Buf(buffer_sample, 256, 64), Tex({ id: 8, width: 1, height: 1, format: Rgba8 }), Samp({ id: 9 })]) == "Buf\t7\t256\t64\nTex\t8\nSamp\t9"

expect entries_text([]) == ""
