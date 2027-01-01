import Io
import GpuDevice
import Encoder
import Frame
import Facts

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
	## items of `stride` bytes. `Texture2d` and `Texture2dArray`: a sampled texture of float
	## texels. `TextureDepth` and `CompareSampler`: a depth texture and the sampler that compares
	## with it.
	Slot : { binding : U32, stages : Render.Stages, kind : [Uniform({ size : U32, dynamic : Bool }), Storage({ stride : U32 }), Texture2d, Texture2dArray, TextureDepth, Sampler, CompareSampler] }

	## One field of a vertex: `location` of the WGSL input, at `offset` bytes.
	Attribute : { location : U32, format : [F32, F32x2, F32x3, F32x4, U32, U8x4, U8x4Norm, U16x2, U16x2Norm, I16x2Norm, I16x4Norm], offset : U32 }

	## One vertex buffer slot.
	VertexBuffer : { stride : U32, step : [PerVertex, PerInstance], attributes : List(Render.Attribute) }

	## A render pipeline. `contract`: 1 (WGSL, this shape). `source`: one WGSL module with the
	## `@vertex` entry `vertex` and the `@fragment` entry `fragment`. `buffers` in slot order,
	## `groups` in group order. `Screen`: the format of the target surface. The depth texture
	## of a pipeline with `Depth` is `Depth32`. A `fragment` "" with no `color_targets` writes
	## depth only. `samples` is the number of samples of the targets, 1 when absent. `bias` moves
	## the depth of each triangle, by `constant` units and by `slope` times its slope.
	Shape : {
		contract : U32,
		source : Str,
		vertex : Str,
		fragment : Str,
		buffers : List(Render.VertexBuffer),
		groups : List(List(Render.Slot)),
		topology : [Triangles, TriangleStrip, Lines, Points],
		cull : [None, Back, Front],
		depth : [NoDepth, Depth({ compare : [Less, LessEqual, Greater, GreaterEqual, Always], write : Bool })],
		color_targets : List({ format : [Screen, Rgba8, Rgba8Srgb, Rgba16Float, Rg11b10Float], blend : [Replace, Alpha, Premultiplied, Add] }),
		samples ?: U8,
		bias ?: { constant : I32, slope : F32 },
	}

	## One entry of a bind group, in the slot order of the group. `Buf(buffer, offset, size)`:
	## `size` bytes from `offset`; a size of 0 means to the end.
	Entry : [Buf(GpuDevice.Buffer, U64, U64), Tex(GpuDevice.Texture), Samp(GpuDevice.Sampler)]

	## The render handle of a device.
	on : GpuDevice(s) -> Render(s)
	on = |device| { device: device }

	## `pipelines!` with one shape.
	pipeline! : Render(s), Render.Shape => Try(Render.Pipeline, GpuDevice.Error)
	pipeline! = |r, shape| {
		made = r.pipelines!([shape])?
		Ok(made.first() ?? { id: 0 })
	}

	## Compile every shape, on the web at the same time, and give the pipelines in the same order.
	## The host caches pipelines by their shape. `Invalid` with the message of the WGSL compiler,
	## or when a shape does not match its source. Then no pipeline is given.
	pipelines! : Render(s), List(Render.Shape) => Try(List(Render.Pipeline), GpuDevice.Error)
	pipelines! = |r, shapes| {
		shapes_check(shapes)?
		if shapes.is_empty() {
			return Ok([])
		}
		# The text is the mark that `boink build` finds: then the site gets render.js.
		a = r.device.op!(134, shapes.len(), "boink:core.Render", shapes_bytes(shapes))?
		ids_of(a.body, shapes.len())
	}

	## What the device can do. `bc` and `astc` are the families of compressed textures, and
	## `EacRg11` belongs to `astc`. `rg11b10` means that `Rg11b10Float` can be a `Target`,
	## `timestamps` that `Encoder.time_sections` gives times. `texture_2d` is the largest side of a
	## 2D texture and `layers` the most layers.
	Caps : { bc : Bool, astc : Bool, rg11b10 : Bool, timestamps : Bool, texture_2d : U32, layers : U32 }

	## The capabilities of the device. A host without kind 137 gives the WebGPU defaults.
	caps! : Render(s) => Try(Render.Caps, GpuDevice.Error)
	caps! = |r|
		match r.device.op!(137, 0, "", []) {
			Ok(a) => Ok(caps_of(a.text))
			Err(Unsupported(_)) => Ok(caps_of(""))
			Err(e) => Err(e)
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

# The answer of kind 137: lines `NAME VALUE`. The defaults are the limits that WebGPU guarantees.
caps_of : Str -> Render.Caps
caps_of = |text| {
	f = Facts.parse(text)
	limit = |name, default| {
		v = f.named(name)
		if (v == 0) default else v.to_u32_wrap()
	}
	{
		bc: f.named("bc") != 0,
		astc: f.named("astc") != 0,
		rg11b10: f.named("rg11b10") != 0,
		timestamps: f.named("timestamps") != 0,
		texture_2d: limit("texture_2d", 8192),
		layers: limit("layers", 256),
	}
}

# Kind 134 does not carry the contract, so a wrong one ends here.
shapes_check : List(Render.Shape) -> Try({}, GpuDevice.Error)
shapes_check = |shapes|
	match shapes.find_first(|s| s.contract != 1) {
		Ok(s) => Err(Invalid("shape contract ${s.contract.to_str()}: not 1"))
		Err(_) => Ok({})
	}

# Kind 134 `body`: for each shape the byte length of its WGSL (U32), the byte length of its text
# (U32), then the WGSL and the text, with no padding. `num` is the number of shapes.
shapes_bytes : List(Render.Shape) -> List(U8)
shapes_bytes = |shapes|
	shapes.fold(
		[],
		|b, s| {
			source = s.source.to_utf8()
			shape = shape_text(s).to_utf8()
			with_u32(with_u32(b, source.len()), shape.len()).concat(source).concat(shape)
		},
	)

with_u32 : List(U8), U64 -> List(U8)
with_u32 = |b, n| n.append_le_bytes_to(b, 4) ?? []

# The answer of kind 134: `body` has one U32 handle for each shape.
ids_of : List(U8), U64 -> Try(List(Render.Pipeline), GpuDevice.Error)
ids_of = |body, count|
	if body.len() != 4 * count {
		Err(Lost("${body.len().to_str()} bytes for ${count.to_str()} pipelines"))
	} else {
		var $out = []
		var $i = 0.U64
		while $i < count {
			$out = $out.append({ id: (U32.from_le_bytes(body, 4 * $i) ?? 0).to_u64() })
			$i = $i + 1
		}
		Ok($out)
	}

# The text of a shape: one line of tab-separated words for each field, in this order: "vertex E",
# "fragment E", "topology T", "cull C", "depth NoDepth" or "depth COMPARE WRITE", "samples N"
# unless N is 1, "bias CONSTANT SLOPE" unless both are 0, one "buffer STRIDE STEP
# LOCATION:FORMAT:OFFSET,..." for each vertex buffer, one "target FORMAT BLEND" for each target,
# then for each group "group" and one "slot BINDING STAGES KIND" for each slot (KIND "Uniform SIZE
# DYNAMIC", "Storage STRIDE", or one of the words "Texture2d", "Texture2dArray", "TextureDepth",
# "Sampler" and "CompareSampler"). Every other word is the name of the Roc tag.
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
	n = s.?samples ?? 1
	samples = if (n == 1) [] else ["samples\t${n.to_str()}"]
	Str.join_with(head.concat(samples).concat(bias_lines(s.?bias ?? { constant: 0, slope: 0 })).concat(buffers).concat(colors).concat(groups), "\n")
}

bias_lines : { constant : I32, slope : F32 } -> List(Str)
bias_lines = |b| if (b.constant == 0 and b.slope.to_bits().shl_wrap(1) == 0) [] else ["bias\t${b.constant.to_str()}\t${b.slope.to_str()}"]

depth_text : [NoDepth, Depth({ compare : [Less, LessEqual, Greater, GreaterEqual, Always], write : Bool })] -> Str
depth_text = |d|
	match d {
		NoDepth => "depth\tNoDepth"
		Depth(x) => {
			compare = match x.compare {
				Less => "Less"
				LessEqual => "LessEqual"
				Greater => "Greater"
				GreaterEqual => "GreaterEqual"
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

vertex_format_text : [F32, F32x2, F32x3, F32x4, U32, U8x4, U8x4Norm, U16x2, U16x2Norm, I16x2Norm, I16x4Norm] -> Str
vertex_format_text = |f|
	match f {
		F32 => "F32"
		F32x2 => "F32x2"
		F32x3 => "F32x3"
		F32x4 => "F32x4"
		U32 => "U32"
		U8x4Norm => "U8x4Norm"
		U8x4 => "U8x4"
		U16x2 => "U16x2"
		U16x2Norm => "U16x2Norm"
		I16x2Norm => "I16x2Norm"
		I16x4Norm => "I16x4Norm"
	}

target_format_text : [Screen, Rgba8, Rgba8Srgb, Rgba16Float, Rg11b10Float] -> Str
target_format_text = |f|
	match f {
		Screen => "Screen"
		Rgba8 => "Rgba8"
		Rgba8Srgb => "Rgba8Srgb"
		Rg11b10Float => "Rg11b10Float"
		Rgba16Float => "Rgba16Float"
	}

blend_text : [Replace, Alpha, Premultiplied, Add] -> Str
blend_text = |b|
	match b {
		Replace => "Replace"
		Alpha => "Alpha"
		Premultiplied => "Premultiplied"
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
		Texture2dArray => "Texture2dArray"
		TextureDepth => "TextureDepth"
		CompareSampler => "CompareSampler"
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

# A shape with nothing past the head.
short : Render.Shape
short = { ..sample, groups: [], buffers: [], color_targets: [] }

short_text : Str
short_text = "vertex\tvs\nfragment\tfs\ntopology\tTriangles\ncull\tBack\ndepth\tLess\t1"

expect shape_text(short) == short_text

# The samples and the bias come after the depth, and their defaults give no line.
expect shape_text({ ..short, samples: 4, bias: { constant: -2, slope: 1.5 } }) == "${short_text}\nsamples\t4\nbias\t-2\t1.5"

expect shape_text({ ..short, samples: 1, bias: { constant: 0, slope: 0 } }) == short_text

expect shape_text({ ..short, bias: { constant: 0, slope: -0.0 } }) == short_text

expect bias_lines({ constant: 3, slope: 0 }) == ["bias\t3\t0"]

expect bias_lines({ constant: 0, slope: 2 }) == ["bias\t0\t2"]

# A depth-only pipeline has an empty fragment entry and no target line.
expect shape_text({ ..short, fragment: "", depth: Depth({ compare: GreaterEqual, write: Bool.True }) }) == "vertex\tvs\nfragment\t\ntopology\tTriangles\ncull\tBack\ndepth\tGreaterEqual\t1"

expect [F32, F32x2, F32x3, F32x4, U32, U8x4, U8x4Norm, U16x2, U16x2Norm, I16x2Norm, I16x4Norm].map(vertex_format_text) == ["F32", "F32x2", "F32x3", "F32x4", "U32", "U8x4", "U8x4Norm", "U16x2", "U16x2Norm", "I16x2Norm", "I16x4Norm"]

expect [Screen, Rgba8, Rgba8Srgb, Rgba16Float, Rg11b10Float].map(target_format_text) == ["Screen", "Rgba8", "Rgba8Srgb", "Rgba16Float", "Rg11b10Float"]

expect [Replace, Alpha, Premultiplied, Add].map(blend_text) == ["Replace", "Alpha", "Premultiplied", "Add"]

expect [Texture2dArray, TextureDepth, CompareSampler].map(|kind| slot_text({ binding: 3, stages: FragmentStage, kind })) == ["slot\t3\tFragment\tTexture2dArray", "slot\t3\tFragment\tTextureDepth", "slot\t3\tFragment\tCompareSampler"]

# Two shapes: the lengths 2 and 5 of the sources, and of the texts.
expect {
	n = short_text.to_utf8().len().to_u8_wrap()
	shapes_bytes([{ ..short, source: "ab" }, { ..short, source: "cdefg" }]) == [2, 0, 0, 0, n, 0, 0, 0].concat("ab${short_text}".to_utf8()).concat([5, 0, 0, 0, n, 0, 0, 0]).concat("cdefg${short_text}".to_utf8())
}

expect shapes_bytes([]) == []

expect shapes_check([short, { ..short, contract: 2 }]) == Err(Invalid("shape contract 2: not 1"))

expect shapes_check([short]) == Ok({})

expect ids_of([7, 0, 0, 0, 0, 1, 0, 0], 2).map_ok(|ps| ps.map(|p| p.id)) == Ok([7, 256])

expect ids_of([], 0).is_ok()

expect ids_of([7, 0, 0, 0], 2).is_err()

expect caps_of("") == { bc: Bool.False, astc: Bool.False, rg11b10: Bool.False, timestamps: Bool.False, texture_2d: 8192, layers: 256 }

expect caps_of("bc 1\nastc 0\nrg11b10 1\nstorage_buffers 8\ntimestamps 1\ntexture_2d 16384\nlayers 2048") == { bc: Bool.True, astc: Bool.False, rg11b10: Bool.True, timestamps: Bool.True, texture_2d: 16384, layers: 2048 }

buffer_sample : GpuDevice.Buffer
buffer_sample = { id: 7, len: 1024 }

expect entries_text([Buf(buffer_sample, 256, 64), Tex({ id: 8, width: 1, height: 1, format: Rgba8 }), Samp({ id: 9 })]) == "Buf\t7\t256\t64\nTex\t8\nSamp\t9"

expect entries_text([]) == ""
