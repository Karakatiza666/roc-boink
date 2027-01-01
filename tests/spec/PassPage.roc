import core.Ctx
import core.Encoder
import core.Gpu
import core.GpuDevice
import core.Io
import core.Render
import core.View
import html.Html exposing [attr, attr_of, el, text_of]
import RenderPage

# The app of tests/spec/specs/gpu_pass.scm: the targets of a pass, the shapes of a pipeline, the
# writes and formats of textures, and textures that follow a surface. As in RenderPage.roc, a
# picture is a 4 by 4 texture that a kernel reads back as words, red in the low byte. No list draws
# into the canvas, because a headless browser can lose the device there. Each button clears the
# log and runs one group:
#   #targets  4 samples and their resolve, and the contents that a pass drops
#   #depth    keep, clear and drop of the depth apart from the colour, and a reversed depth test
#   #shadow   a pass with depth only, the depth bias, a compare sampler and a depth texture slot
#   #models   a pass with depth only whose fragment entry discards texels, and an instance buffer
#             with stride 0
#   #writes   `write_texture` to one level of one layer, and an array slot
#   #views    a pass draws into level 0 of layer 0, and a slot reads the depth of `Depth24Stencil8`
#   #arrays   an array of one layer in a kernel, in a slot and as a target, and a cube in a kernel
#   #blocks   the compressed formats that the device has, and `Unsupported` for the others
#   #layout   the packed vertex formats, an empty bind group between two others, premultiplied
#             blending
#   #formats  a target in sRGB, and `Rg11b10Float` and `Rgba16Float` with `Add` over a kept picture
#   #batch    several shapes in one `pipelines!`
#   #errors   wrong records, with the index of the record in the list
#   #sections the times of the sections of a list
#   #follow   textures that follow the surface `board`; #wider makes its canvas twice as wide
PassPage :: [].{
	Model : RenderPage.Model

	Kit : RenderPage.Kit

	red : U32
	red = 0xFF0000FF

	blue : U32
	blue = 0xFFFF0000

	# Red 200, so that half of the samples give 100 with no rounding.
	red200 : U32
	red200 = 0xFF0000C8

	yes_no : Bool -> Str
	yes_no = |b| if (b) "yes" else "no"

	# Two triangles from (x0, -1) to (x1, 1), with depth z0 on the left and z1 on the right.
	slope_rect : F32, F32, F32, F32, U32 -> List(U8)
	slope_rect = |x0, x1, z0, z1, color| {
		corner = |x, y, z| RenderPage.f32s([x, y, z]).concat(RenderPage.u32s([color]))
		[corner(x0, -1, z0), corner(x1, -1, z1), corner(x0, 1, z0), corner(x0, 1, z0), corner(x1, -1, z1), corner(x1, 1, z1)].fold([], |acc, c| acc.concat(c))
	}

	rect : F32, F32, F32, U32 -> List(U8)
	rect = |x0, x1, z, color| slope_rect(x0, x1, z, z, color)

	# The vertices of several rects, 6 for each.
	vertices! : Kit, List(List(U8)) => Try(GpuDevice.Buffer, GpuDevice.Error)
	vertices! = |k, rects| k.device.upload!({ usage: [Vertex], owner: App }, rects.fold([], |acc, r| acc.concat(r)))

	# Draw rect `n` of `buffer`.
	draw_rect : Encoder, Render.Pipeline, GpuDevice.Buffer, U32 -> Encoder
	draw_rect = |e, p, buffer, n| e.pipeline(p).vertex_buffer(0, buffer, 0).draw({ vertices: 6, first_vertex: 6 * n })

	target! : Kit, GpuDevice.Format, U8 => Try(GpuDevice.Texture, GpuDevice.Error)
	target! = |k, format, samples| k.device.texture!({ width: 4, height: 4, format, usage: if (samples == 1) [Target, Sampled] else [Target], samples, owner: App }, [])

	# A triangle over the whole picture, whose fragment entry has the lines `body`. `declared` are
	# the resources.
	full : List(Str), List(Str) -> Str
	full = |declared, body|
		RenderPage.lines(
			declared
				.concat(["@vertex fn vs(@builtin(vertex_index) i : u32) -> @builtin(position) vec4<f32> { return vec4<f32>(f32(i & 1u) * 4.0 - 1.0, f32(i >> 1u) * 4.0 - 1.0, 0.0, 1.0); }", "@fragment fn fs(@builtin(position) p : vec4<f32>) -> @location(0) vec4<f32> {"])
				.concat(body)
				.concat(["}"]),
		)

	full_shape : Str, List(List(Render.Slot)) -> Render.Shape
	full_shape = |source, groups| {
		contract: 1,
		source,
		vertex: "vs",
		fragment: "fs",
		buffers: [],
		groups,
		topology: Triangles,
		cull: None,
		depth: NoDepth,
		color_targets: [{ format: Rgba8, blend: Replace }],
	}

	depth_shape : [Less, LessEqual, Greater, GreaterEqual, Always] -> Render.Shape
	depth_shape = |compare| { ..RenderPage.flat_shape(Bool.True), depth: Depth({ compare, write: Bool.True }) }

	# The multisampled target is black but for a rect whose edge cuts the second column in half.
	targets! : Io(Model) => Try(Str, GpuDevice.Error)
	targets! = |io| {
		k = RenderPage.kit!(io)?
		many = target!(k, Rgba8, 4)?
		p = k.render.pipeline!({ ..RenderPage.flat_shape(Bool.False), samples: 4 })?
		flat = k.render.pipeline!(RenderPage.flat_shape(Bool.False))?
		half = vertices!(k, [rect(-1, -0.25, 0, red200)])?
		black = RenderPage.black
		once = draw_rect(Encoder.new({}).begin({ colour: Image(many), resolve: Image(k.target), load: black, drop: Colour }), p, half, 0).end_pass()
		resolved = RenderPage.shot!(k, once, [0, 1, 2, 13])?
		# A pass with no draw resolves what the pass before it kept.
		again : Encoder -> Encoder
		again = |e| e.begin({ colour: Image(many), resolve: Image(k.target), load: Keep }).end_pass()
		stored = draw_rect(Encoder.new({}).begin({ colour: Image(many), load: black }), p, half, 0).end_pass()
		kept = RenderPage.shot!(k, again(stored), [0, 1, 2])?
		lost = draw_rect(Encoder.new({}).begin({ colour: Image(many), load: black, drop: Colour }), p, half, 0).end_pass()
		dropped = RenderPage.shot!(k, again(lost), [0, 1, 2])?
		single = draw_rect(Encoder.new({}).begin({ colour: Image(k.target), load: black, drop: Colour }), flat, half, 0).end_pass()
		none = RenderPage.shot!(k, single, [0, 2])?
		Ok("resolved ${resolved}; kept ${kept}; dropped ${dropped}; dropped with 1 sample ${none}")
	}

	depth! : Io(Model) => Try(Str, GpuDevice.Error)
	depth! = |io| {
		k = RenderPage.kit!(io)?
		deep = target!(k, Depth32, 1)?
		less = k.render.pipeline!(depth_shape(Less))?
		reversed = k.render.pipeline!(depth_shape(GreaterEqual))?
		rects = vertices!(k, [rect(-1, 1, 0.8, red), rect(-1, 1, 0.2, red), rect(-1, 0, 0.8, red), rect(-1, 1, 0.1, blue)])?
		black = RenderPage.black
		paint = Clear({ r: 0, g: 0, b: 1, a: 1 })
		# A blue picture with the depth 0.5.
		first = Encoder.new({}).begin({ colour: Image(k.target), load: paint, depth: Depth(deep, 0.5) }).end_pass()
		first_dropped = Encoder.new({}).begin({ colour: Image(k.target), load: paint, depth: Depth(deep, 0.5), drop: DepthOnly }).end_pass()
		# The clear value 1 must have no effect with `keep_depth`.
		keep : Encoder -> Encoder
		keep = |e| e.begin({ colour: Image(k.target), load: black, depth: Depth(deep, 1), keep_depth: Bool.True })
		behind = RenderPage.shot!(k, draw_rect(keep(first), less, rects, 0).end_pass(), [5])?
		before = RenderPage.shot!(k, draw_rect(keep(first), less, rects, 1).end_pass(), [5])?
		cleared = RenderPage.shot!(k, draw_rect(first.begin({ colour: Image(k.target), load: Keep, depth: Depth(deep, 1) }), less, rects, 2).end_pass(), [4, 6])?
		# Dropped depth reads as 0, so nothing is in front of it.
		dropped = RenderPage.shot!(k, draw_rect(keep(first_dropped), less, rects, 1).end_pass(), [5])?
		# `drop` takes one of the two and keeps the other.
		first_faded = Encoder.new({}).begin({ colour: Image(k.target), load: paint, depth: Depth(deep, 0.5), drop: Colour }).end_pass()
		depth_left = RenderPage.shot!(k, draw_rect(keep(first_faded), less, rects, 1).end_pass(), [5])?
		colour_left = RenderPage.shot!(k, first_dropped, [5])?
		start = Encoder.new({}).begin({ colour: Image(k.target), load: black, depth: Depth(deep, 0) })
		far = RenderPage.shot!(k, draw_rect(draw_rect(start, reversed, rects, 1), reversed, rects, 3).end_pass(), [5])?
		Ok("kept depth hides ${behind}, shows ${before}; kept colour ${cleared}; dropped depth ${dropped}; the other stays ${depth_left},${colour_left}; reversed ${far}")
	}

	# The left half of the depth texture has the depth 0.2, the right half 1.
	shadow! : Io(Model) => Try(Str, GpuDevice.Error)
	shadow! = |io| {
		k = RenderPage.kit!(io)?
		deep = target!(k, Depth32, 1)?
		caster : Render.Shape
		caster = { ..depth_shape(LessEqual), fragment: "", color_targets: [] }
		plain = k.render.pipeline!(caster)?
		constant = k.render.pipeline!({ ..caster, bias: { constant: 2097152, slope: 0 } })?
		sloped = k.render.pipeline!({ ..caster, bias: { constant: 0, slope: 2 } })?
		source = full(
			["@group(0) @binding(0) var t : texture_depth_2d;", "@group(0) @binding(1) var s : sampler_comparison;"],
			["  return vec4<f32>(textureSampleCompareLevel(t, s, p.xy / 4.0, 0.5), textureLoad(t, vec2<i32>(p.xy), 0), 0.0, 1.0);"],
		)
		seen = k.render.pipeline!(full_shape(source, [[{ binding: 0, stages: FragmentStage, kind: TextureDepth }, { binding: 1, stages: FragmentStage, kind: CompareSampler }]]))?
		compare = k.device.sampler!({ filter: Nearest, wrap: Clamp, compare: LessEqual })?
		group = k.render.bind_group!(seen, 0, [Tex(deep), Samp(compare)])?
		# The second rect goes from depth 0 to 0.4, 0.1 for each column.
		rects = vertices!(k, [rect(-1, 0, 0.2, red), slope_rect(-1, 1, 0, 0.4, red)])?
		look : Render.Pipeline, U32 -> Encoder
		look = |p, n|
			draw_rect(Encoder.new({}).begin({ load: RenderPage.black, depth: Depth(deep, 1) }), p, rects, n)
				.end_pass()
				.begin_pass(Image(k.target), RenderPage.black, NoDepth)
				.pipeline(seen)
				.bind_group(0, group, [])
				.draw({ vertices: 3 })
				.end_pass()
		half = RenderPage.shot!(k, look(plain, 0), [4, 6])?
		# 2^21 units at the exponent of 0.2 are 1/32.
		moved = RenderPage.shot!(k, look(constant, 0), [4])?
		flat = RenderPage.shot!(k, look(plain, 1), [4])?
		steep = RenderPage.shot!(k, look(sloped, 1), [4])?
		Ok("shadow ${half}; constant bias ${moved}; slope ${flat} to ${steep}")
	}

	# The fragment entry `cut` has no colour target and discards the left half, so only the right half
	# writes the depth 0.2. Then two instances draw the two halves. Both take their colour from the
	# first word of the instance buffer, because its stride is 0.
	models! : Io(Model) => Try(Str, GpuDevice.Error)
	models! = |io| {
		k = RenderPage.kit!(io)?
		deep = target!(k, Depth32, 1)?
		cut_source = RenderPage.lines([
			"@vertex fn vs(@builtin(vertex_index) i : u32) -> @builtin(position) vec4<f32> { return vec4<f32>(f32(i & 1u) * 4.0 - 1.0, f32(i >> 1u) * 4.0 - 1.0, 0.2, 1.0); }",
			"@fragment fn cut(@builtin(position) p : vec4<f32>) { if (p.x < 2.0) { discard; } }",
		])
		cut = k.render.pipeline!({ ..full_shape(cut_source, []), fragment: "cut", color_targets: [], depth: Depth({ compare: Less, write: Bool.True }) })?
		source = full(["@group(0) @binding(0) var t : texture_depth_2d;"], ["  return vec4<f32>(textureLoad(t, vec2<i32>(p.xy), 0), 0.0, 0.0, 1.0);"])
		seen = k.render.pipeline!(full_shape(source, [[{ binding: 0, stages: FragmentStage, kind: TextureDepth }]]))?
		group = k.render.bind_group!(seen, 0, [Tex(deep)])?
		masked = Encoder.new({})
			.begin({ load: RenderPage.black, depth: Depth(deep, 1) })
			.pipeline(cut)
			.draw({ vertices: 3 })
			.end_pass()
			.begin_pass(Image(k.target), RenderPage.black, NoDepth)
			.pipeline(seen)
			.bind_group(0, group, [])
			.draw({ vertices: 3 })
			.end_pass()
		depths = RenderPage.shot!(k, masked, [0, 3])?
		half_source = RenderPage.lines([
			"struct O { @builtin(position) p : vec4<f32>, @location(0) @interpolate(flat) color : vec4<f32> };",
			"@vertex fn vs(@builtin(vertex_index) i : u32, @builtin(instance_index) n : u32, @location(0) color : vec4<f32>) -> O { return O(vec4<f32>(f32(i & 1u) + f32(n) - 1.0, f32(i >> 1u) * 2.0 - 1.0, 0.0, 1.0), color); }",
			"@fragment fn fs(i : O) -> @location(0) vec4<f32> { return i.color; }",
		])
		halves = k.render.pipeline!({ ..full_shape(half_source, []), topology: TriangleStrip, buffers: [{ stride: 0, step: PerInstance, attributes: [{ location: 0, format: U8x4Norm, offset: 0 }] }] })?
		colors = k.device.upload!({ usage: [Vertex], owner: App }, RenderPage.u32s([red, blue]))?
		same = Encoder.new({}).begin_pass(Image(k.target), RenderPage.black, NoDepth).pipeline(halves).vertex_buffer(0, colors, 0).draw({ vertices: 4, instances: 2 }).end_pass()
		instances = RenderPage.shot!(k, same, [0, 3])?
		Ok("alpha test ${depths}; stride 0 ${instances}")
	}

	# Pixel column 0 is texel (1, 0) of layer 2 and level 1, column 3 the texel beside it. Columns 1
	# and 2 are the same place in layer 1 and in level 0.
	writes! : Io(Model) => Try(Str, GpuDevice.Error)
	writes! = |io| {
		k = RenderPage.kit!(io)?
		pages = k.device.texture!({ width: 8, height: 8, format: Rgba8, usage: [Sampled, CopyDst], dimension: D2Array, layers: 3, mips: 2, owner: App }, [])?
		source = full(
			["@group(0) @binding(0) var t : texture_2d_array<f32>;"],
			[
				"  let x = u32(p.x);",
				"  let at = select(vec2<u32>(1u, 0u), vec2<u32>(2u, 0u), x == 3u);",
				"  return textureLoad(t, at, select(2u, 1u, x == 1u), select(1u, 0u, x == 2u));",
			],
		)
		p = k.render.pipeline!(full_shape(source, [[{ binding: 0, stages: FragmentStage, kind: Texture2dArray }]]))?
		group = k.render.bind_group!(p, 0, [Tex(pages)])?
		look : Encoder, Encoder.Load, U32 -> Encoder
		look = |e, load, y| e.begin_pass(Image(k.target), load, NoDepth).scissor({ x: 0, y, width: 4, height: 2 }).pipeline(p).bind_group(0, group, []).draw({ vertices: 3 }).end_pass()
		write : Encoder, List(U32) -> Encoder
		write = |e, words| e.write_texture(pages, { x: 1, y: 0, width: 2, height: 1, bytes_per_row: 8, level: 1, layer: 2 }, RenderPage.u32s(words))
		one = RenderPage.shot!(k, look(write(Encoder.new({}), [0x04030201, 0x08070605]), RenderPage.black, 0), [0, 1, 2, 3])?
		# A write between two passes: the first pass sees the old texels.
		both = look(write(look(Encoder.new({}), RenderPage.black, 0), [0x14131211, 0x18171615]), Keep, 2)
		two = RenderPage.shot!(k, both, [0, 3, 8, 9, 10, 11])?
		Ok("write ${one}; between passes ${two}")
	}

	# Columns 0 to 2 are level 0 of layer 0, level 0 of layer 1 and level 1 of layer 0. Column 3 is a
	# depth of 0.2 in red.
	views! : Io(Model) => Try(Str, GpuDevice.Error)
	views! = |io| {
		k = RenderPage.kit!(io)?
		pages = k.device.texture!({ width: 4, height: 4, format: Rgba8, usage: [Target, Sampled], dimension: D2Array, layers: 2, mips: 2, owner: App }, [])?
		deep = target!(k, Depth24Stencil8, 1)?
		source = full(
			["@group(0) @binding(0) var t : texture_2d_array<f32>;", "@group(0) @binding(1) var d : texture_depth_2d;"],
			[
				"  let x = u32(p.x);",
				"  let page = textureLoad(t, vec2<u32>(1u, 0u), select(0u, 1u, x == 1u), select(0u, 1u, x == 2u));",
				"  return select(page, vec4<f32>(textureLoad(d, vec2<u32>(1u, 0u), 0), 0.0, 0.0, 1.0), x == 3u);",
			],
		)
		p = k.render.pipeline!(full_shape(source, [[{ binding: 0, stages: FragmentStage, kind: Texture2dArray }, { binding: 1, stages: FragmentStage, kind: TextureDepth }]]))?
		group = k.render.bind_group!(p, 0, [Tex(pages), Tex(deep)])?
		list = Encoder.new({})
			.begin({ colour: Image(pages), load: Clear({ r: 1, g: 0, b: 0, a: 1 }), depth: Depth(deep, 0.2) })
			.end_pass()
			.begin_pass(Image(k.target), RenderPage.black, NoDepth)
			.pipeline(p)
			.bind_group(0, group, [])
			.draw({ vertices: 3 })
			.end_pass()
		seen = RenderPage.shot!(k, list, [0, 1, 2, 3])?
		Ok("views ${seen}")
	}

	# Writes texel (1, 0) of the array `t`, its number of layers, and the width of a cube.
	array_reader : Gpu.Kernel
	array_reader = {
		contract: 1,
		source: RenderPage.lines([
			"@group(0) @binding(0) var t : texture_2d_array<f32>;",
			"@group(0) @binding(1) var c : texture_cube<f32>;",
			"@group(0) @binding(2) var<storage, read_write> o : array<u32>;",
			"@compute @workgroup_size(1) fn main() {",
			"  o[0] = pack4x8unorm(textureLoad(t, vec2<u32>(1u, 0u), 0, 0));",
			"  o[1] = textureNumLayers(t);",
			"  o[2] = textureDimensions(c).x;",
			"}",
		]),
		entry: "main",
		workgroup: 1,
		bindings: [{ slot: 0, access: Surface, stride: 0 }, { slot: 1, access: Surface, stride: 0 }, { slot: 2, access: ReadWrite, stride: 4 }],
	}

	# The array has one layer. A kernel and a slot take it as an array, before and after a pass that
	# draws into it. The numbers are its layers and the width of the cube.
	arrays! : Io(Model) => Try(Str, GpuDevice.Error)
	arrays! = |io| {
		k = RenderPage.kit!(io)?
		words = RenderPage.u32s(List.repeat(0xFF201000, 16))
		page = k.device.texture!({ width: 4, height: 4, format: Rgba8, usage: [Target, Sampled], dimension: D2Array, layers: 1, owner: App }, words)?
		cube = k.device.texture!({ width: 2, height: 2, format: Rgba8, usage: [Sampled], dimension: Cube, owner: App }, RenderPage.u32s(List.repeat(red, 24)))?
		out = k.gpu.buffer!({ size: 16, usage: [Storage], owner: App })?
		reader = k.gpu.pipeline!(array_reader)?
		read : Encoder -> Encoder
		read = |e| e.dispatch(reader, 1, 3).bind(page.id).bind(cube.id).bind(out.id).read_buffer(out, 0, 12, { tag: 1, stamp: 0 })
		paint : Encoder -> Encoder
		paint = |e| e.begin({ colour: Image(page), load: Clear({ r: 1, g: 0, b: 0, a: 1 }) }).end_pass()
		answers = k.render.submit!(read(paint(read(Encoder.new({})))))?
		kernel = answers.fold([], |acc, a| acc.append("${RenderPage.hex(answers.u32_at(a.at))} ${answers.u32_at(a.at + 4).to_str()} ${answers.u32_at(a.at + 8).to_str()}"))
		source = full(["@group(0) @binding(0) var t : texture_2d_array<f32>;", "@group(0) @binding(1) var s : sampler;"], ["  return textureSampleLevel(t, s, p.xy / 4.0, 0, 0.0);"])
		p = k.render.pipeline!(full_shape(source, [[{ binding: 0, stages: FragmentStage, kind: Texture2dArray }, { binding: 1, stages: FragmentStage, kind: Sampler }]]))?
		sampler = k.device.sampler!({ filter: Nearest, wrap: Clamp })?
		group = k.render.bind_group!(p, 0, [Tex(page), Samp(sampler)])?
		seen = RenderPage.shot!(k, paint(Encoder.new({})).begin_pass(Image(k.target), RenderPage.black, NoDepth).pipeline(p).bind_group(0, group, []).draw({ vertices: 3 }).end_pass(), [5])?
		Ok("array of 1 layer ${Str.join_with(kernel, " then ")}; sampled ${seen}")
	}

	# One block of 4 by 4 texels whose red is `v` (an even number) in each format.
	block : GpuDevice.Format, U8 -> List(U8)
	block = |format, v|
		match format {
			Bc5 => [v, 0, 0, 0, 0, 0, 0, 0, v, 0, 0, 0, 0, 0, 0, 0]
			# A block of one colour: a fixed head, then four numbers of 16 bits.
			Astc4x4 | Astc4x4Srgb => [0xFC, 0xFD, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, v, v, v, v, v, v, 0xFF, 0xFF]
			# Each of two channels: the value, no factor, and the place without a distance in table 13.
			EacRg11 => [v, 0x0D, 0x92, 0x49, 0x24, 0x92, 0x49, 0x24, v, 0x0D, 0x92, 0x49, 0x24, 0x92, 0x49, 0x24]
			_ => {
				# Mode 6: 7 bits for each end of red, green, blue and alpha, from bit 7.
				half = (v // 2).to_u64()
				bits = [half, half, half, half, half, half, 127, 127].fold({ word: 0x40.U64, at: 7.U8 }, |a, x| { word: a.word.bitwise_or(x.shl_wrap(a.at)), at: a.at + 7 })
				(bits.word.append_le_bytes_to([], 8) ?? []).concat(List.repeat(0, 8))
			}
		}

	# "ok" when the texels of each write are there, or when the device refuses the format as its
	# capabilities say.
	blocks_of! : Kit, GpuDevice.Format, Bool => Try(Str, GpuDevice.Error)
	blocks_of! = |k, format, can| {
		bytes = [10, 20, 30, 40, 50].fold([], |acc, v| acc.concat(block(format, v)))
		made = k.device.texture!({ width: 8, height: 8, format, usage: [Sampled, CopyDst], mips: 2, owner: App }, bytes)
		match made {
			Err(Unsupported(_)) => Ok(if (can) "refused" else "ok")
			Err(e) => Err(e)
			Ok(t) => if (can) block_shots!(k, format, t) else Ok("made without the capability")
		}
	}

	# Columns 0 to 3: three blocks of level 0, and level 1.
	block_shots! : Kit, GpuDevice.Format, GpuDevice.Texture => Try(Str, GpuDevice.Error)
	block_shots! = |k, format, t| {
		source = full(
			["@group(0) @binding(0) var t : texture_2d<f32>;"],
			["  let x = u32(p.x);", "  let c = textureLoad(t, vec2<u32>(4u * u32(x > 0u && x < 3u), 4u * u32(x == 2u)), u32(x == 3u));", "  return vec4<f32>(c.r, 0.0, 0.0, 1.0);"],
		)
		p = k.render.pipeline!(full_shape(source, [[{ binding: 0, stages: FragmentStage, kind: Texture2d }]]))?
		group = k.render.bind_group!(p, 0, [Tex(t)])?
		look : Encoder, Encoder.Load, U32 -> Encoder
		look = |e, load, y| e.begin_pass(Image(k.target), load, NoDepth).scissor({ x: 0, y, width: 4, height: 2 }).pipeline(p).bind_group(0, group, []).draw({ vertices: 3 }).end_pass()
		write : Encoder, U8 -> Encoder
		write = |e, v| e.write_texture(t, { x: 4, y: 4, width: 4, height: 4, bytes_per_row: 16 }, block(format, v))
		sent = RenderPage.shot!(k, look(Encoder.new({}), RenderPage.black, 0), [0, 1, 2, 3])?
		direct = RenderPage.shot!(k, look(write(Encoder.new({}), 60), RenderPage.black, 0), [1, 2])?
		later = RenderPage.shot!(k, look(write(look(Encoder.new({}), RenderPage.black, 0), 70), Keep, 2), [2, 10])?
		part = RenderPage.head!(k, Encoder.new({}).write_texture(t, { x: 2, y: 0, width: 4, height: 4, bytes_per_row: 16 }, block(format, 10)))
		got = "${sent}; ${direct}; ${later}; ${part}"
		# The blocks at (0, 0), (4, 0) and (4, 4), and level 1.
		Ok(if (got == "ff00000a,ff000014,ff000028,ff000032; ff000014,ff00003c; ff00003c,ff000046; invalid command 0") "ok" else got)
	}

	blocks! : Io(Model) => Try(Str, GpuDevice.Error)
	blocks! = |io| {
		k = RenderPage.kit!(io)?
		caps = k.render.caps!()?
		bc5 = blocks_of!(k, Bc5, caps.bc)?
		bc7 = blocks_of!(k, Bc7, caps.bc)?
		astc = blocks_of!(k, Astc4x4, caps.astc)?
		eac = blocks_of!(k, EacRg11, caps.astc)?
		# The sRGB forms are only made.
		srgb! = |format, can| {
			made = k.device.texture!({ width: 4, height: 4, format, usage: [Sampled], owner: App }, block(format, 10))
			if (made.is_ok() == can) "ok" else "wrong"
		}
		bc7_srgb = srgb!(Bc7Srgb, caps.bc)
		astc_srgb = srgb!(Astc4x4Srgb, caps.astc)
		limits = if (caps.texture_2d >= 8192 and caps.layers >= 256) "ok" else "low"
		Ok("bc5 ${bc5}; bc7 ${bc7}, ${bc7_srgb}; astc ${astc}, ${astc_srgb}; eac ${eac}; limits ${limits}")
	}

	# Each column shows the numbers of other attributes, and column 3 the sum of groups 0 and 2.
	layout_wgsl : Str
	layout_wgsl = RenderPage.lines([
		"@group(0) @binding(0) var<uniform> a : vec4<f32>;",
		"@group(2) @binding(0) var<uniform> b : vec4<f32>;",
		"struct O { @builtin(position) p : vec4<f32>, @location(0) @interpolate(flat) bytes : vec4<u32>, @location(1) @interpolate(flat) shorts : vec2<u32>, @location(2) un : vec2<f32>, @location(3) sn : vec2<f32> };",
		"@vertex fn vs(@location(0) pos : vec4<f32>, @location(1) bytes : vec4<u32>, @location(2) shorts : vec2<u32>, @location(3) un : vec2<f32>, @location(4) sn : vec2<f32>) -> O { return O(pos, bytes, shorts, un, sn); }",
		"@fragment fn fs(i : O) -> @location(0) vec4<f32> {",
		"  let x = u32(i.p.x);",
		"  if (x == 0u) { return vec4<f32>(i.bytes) / 255.0; }",
		"  if (x == 1u) { return vec4<f32>(f32(i.shorts.x) - 290.0, f32(i.shorts.y), 0.0, 255.0) / 255.0; }",
		"  if (x == 2u) { return vec4<f32>(i.un, -i.sn); }",
		"  return a + b;",
		"}",
	])

	layout_shape : [Replace, Alpha, Premultiplied, Add] -> Render.Shape
	layout_shape = |blend| {
		uniform = { binding: 0, stages: FragmentStage, kind: Uniform({ size: 16, dynamic: Bool.False }) }
		{
			contract: 1,
			source: layout_wgsl,
			vertex: "vs",
			fragment: "fs",
			buffers: [{ stride: 24, step: PerVertex, attributes: [{ location: 0, format: I16x4Norm, offset: 0 }, { location: 1, format: U8x4, offset: 8 }, { location: 2, format: U16x2, offset: 12 }, { location: 3, format: U16x2Norm, offset: 16 }, { location: 4, format: I16x2Norm, offset: 20 }] }],
			groups: [[uniform], [], [uniform]],
			topology: TriangleStrip,
			cull: None,
			depth: NoDepth,
			color_targets: [{ format: Rgba8, blend }],
		}
	}

	layout! : Io(Model) => Try(Str, GpuDevice.Error)
	layout! = |io| {
		k = RenderPage.kit!(io)?
		# x and y are -32767 or 32767, w is 32767. The other fields: 1 2 3 4, 300 5, 65535 13107
		# (1 and 0.2) and -32767 -6553 (-1 and -0.2).
		corner = |x, y| RenderPage.u32s([x + 65536 * y, 0x7FFF0000, 0x04030201, 0x0005012C, 0x3333FFFF, 0xE6678001])
		low = 0x8001
		high = 0x7FFF
		strip = k.device.upload!({ usage: [Vertex], owner: App }, [corner(low, low), corner(high, low), corner(low, high), corner(high, high)].fold([], |acc, c| acc.concat(c)))?
		first = k.device.upload!({ usage: [Uniform], owner: App }, RenderPage.f32s([0.2, 0, 0, 0.1]))?
		third = k.device.upload!({ usage: [Uniform], owner: App }, RenderPage.f32s([0, 0.4, 0, 0.1]))?
		look! : [Replace, Alpha, Premultiplied, Add], Encoder.Load => Try(Str, GpuDevice.Error)
		look! = |blend, load| {
			p = k.render.pipeline!(layout_shape(blend))?
			a = k.render.bind_group!(p, 0, [Buf(first, 0, 0)])?
			b = k.render.bind_group!(p, 2, [Buf(third, 0, 0)])?
			# The list sets no group 1.
			RenderPage.shot!(k, Encoder.new({}).begin_pass(Image(k.target), load, NoDepth).pipeline(p).bind_group(0, a, []).bind_group(2, b, []).vertex_buffer(0, strip, 0).draw({ vertices: 4 }).end_pass(), [4, 5, 6, 7])
		}
		plain = look!(Replace, RenderPage.black)?
		# Over red 200: column 3 has the alpha 0.2, so red 160 stays and 51 is added.
		over = look!(Premultiplied, Clear({ r: 200 / 255, g: 0, b: 0, a: 1 }))?
		Ok("columns ${plain}; premultiplied ${over}")
	}

	# Texture `from` times `scale`, over the picture.
	copy_shot! : Kit, Encoder, GpuDevice.Texture, Str => Try(Str, GpuDevice.Error)
	copy_shot! = |k, e, from, scale| {
		source = full(["@group(0) @binding(0) var t : texture_2d<f32>;"], ["  return vec4<f32>(textureLoad(t, vec2<u32>(p.xy), 0).rgb * ${scale}, 1.0);"])
		p = k.render.pipeline!(full_shape(source, [[{ binding: 0, stages: FragmentStage, kind: Texture2d }]]))?
		group = k.render.bind_group!(p, 0, [Tex(from)])?
		RenderPage.shot!(k, e.begin_pass(Image(k.target), RenderPage.black, NoDepth).pipeline(p).bind_group(0, group, []).draw({ vertices: 3 }).end_pass(), [5])
	}

	# A pipeline that fills its target of `format` with `color`.
	filler! : Kit, [Screen, Rgba8, Rgba8Srgb, Rgba16Float, Rg11b10Float], [Replace, Alpha, Premultiplied, Add], U8, Str => Try(Render.Pipeline, GpuDevice.Error)
	filler! = |k, format, blend, samples, color| k.render.pipeline!({ ..full_shape(full([], ["  return vec4<f32>(${color}, 1.0);"]), []), color_targets: [{ format, blend }], samples })

	# (1, 0.25, 0), and (0.25, 0.25, 4) added in a second pass that keeps the first.
	sum! : Kit, GpuDevice.Texture, [Screen, Rgba8, Rgba8Srgb, Rgba16Float, Rg11b10Float] => Try(Str, GpuDevice.Error)
	sum! = |k, into, format| {
		add = filler!(k, format, Add, 1, "0.25, 0.25, 4.0")?
		base = Encoder.new({}).begin_pass(Image(into), Clear({ r: 1, g: 0.25, b: 0, a: 1 }), NoDepth).end_pass()
		copy_shot!(k, base.begin({ colour: Image(into), load: Keep }).pipeline(add).draw({ vertices: 3 }).end_pass(), into, "0.25")
	}

	# "ok", or the pictures: a resolve of 4 samples and a sum.
	rg11b10! : Kit => Try(Str, GpuDevice.Error)
	rg11b10! = |k| {
		one = target!(k, Rg11b10Float, 1)?
		many = target!(k, Rg11b10Float, 4)?
		bright = filler!(k, Rg11b10Float, Replace, 4, "1.25, 0.5, 4.0")?
		resolved = copy_shot!(k, Encoder.new({}).begin({ colour: Image(many), resolve: Image(one), load: RenderPage.black }).pipeline(bright).draw({ vertices: 3 }).end_pass(), one, "0.25")?
		sum = sum!(k, one, Rg11b10Float)?
		Ok(if (resolved == "ffff2050" and sum == "ffff2050") "ok" else "resolved ${resolved}, sum ${sum}")
	}

	formats! : Io(Model) => Try(Str, GpuDevice.Error)
	formats! = |io| {
		k = RenderPage.kit!(io)?
		caps = k.render.caps!()?
		# 0.00212 is about half a step of 8 bits, but 7 steps in sRGB. A device can have a slope of
		# 12.6 and not 12.92 for the dark part of sRGB. The factor gives 10 with both.
		srgb = target!(k, Rgba8Srgb, 1)?
		dark = filler!(k, Rgba8Srgb, Replace, 1, "0.00212, 0.0, 0.0")?
		seen = copy_shot!(k, Encoder.new({}).begin_pass(Image(srgb), RenderPage.black, NoDepth).pipeline(dark).draw({ vertices: 3 }).end_pass(), srgb, "18.46")?
		half = target!(k, Rgba16Float, 1)?
		sum = sum!(k, half, Rgba16Float)?
		small =
			if caps.rg11b10 {
				rg11b10!(k)?
			} else {
				match target!(k, Rg11b10Float, 1) {
					Err(Unsupported(_)) => "ok"
					Err(e) => GpuDevice.message(e)
					Ok(_) => "made without the capability"
				}
			}
		Ok("srgb ${seen}; rgba16 sum ${sum}; rg11b10 ${small}")
	}

	batch! : Io(Model) => Try(Str, GpuDevice.Error)
	batch! = |io| {
		k = RenderPage.kit!(io)?
		a = RenderPage.flat_shape(Bool.False)
		b = { ..a, fragment: "swapped", source: "${RenderPage.flat}\n@fragment fn swapped(i : O) -> @location(0) vec4<f32> { return i.c.bgra; }" }
		c = { ..a, cull: Back }
		made = k.render.pipelines!([a, b, a, c])?
		id = |i| (made.get(i) ?? { id: 0 }).id
		alone = k.render.pipeline!(b)?
		ids = "${made.len().to_str()} made, equal shapes ${yes_no(id(0) == id(2) and id(1) == alone.id)}, other shapes ${yes_no(id(0) == id(1) or id(0) == id(3))}"
		rects = vertices!(k, [rect(-1, 1, 0, red)])?
		shot! = |i| RenderPage.shot!(k, draw_rect(Encoder.new({}).begin_pass(Image(k.target), RenderPage.black, NoDepth), { id: id(i) }, rects, 0).end_pass(), [5])
		first = shot!(0)?
		second = shot!(1)?
		bad = RenderPage.answer(k.render.pipelines!([a, { ..a, source: "fn vs( {" }, c]))
		none = k.render.pipelines!([])?
		Ok("${ids}; draws ${first},${second}; one bad ${bad}; none ${none.len().to_str()}")
	}

	# Each list has a mark before the wrong record, so its index is 1.
	errors! : Io(Model) => Try(Str, GpuDevice.Error)
	errors! = |io| {
		k = RenderPage.kit!(io)?
		d = k.device
		many = target!(k, Rgba8, 4)?
		half = target!(k, Rgba16Float, 1)?
		deep = target!(k, Depth32, 1)?
		big = d.texture!({ width: 8, height: 8, format: Rgba8, usage: [Target], owner: App }, [])?
		no_target = d.texture!({ width: 4, height: 4, format: Depth32, usage: [Sampled], owner: App }, [])?
		pages = d.texture!({ width: 8, height: 8, format: Rgba8, usage: [Sampled, CopyDst], dimension: D2Array, layers: 3, mips: 2, owner: App }, [])?
		black = RenderPage.black
		start = Encoder.new({}).mark("x")
		bad! = |name, e| "${name} ${RenderPage.head!(k, e)}"
		# A `BeginPass` of `length` words with `flags`.
		raw : U32, U32 -> Encoder
		raw = |length, flags| {
			head = start.u32(0x0101 + 65536 * length).u32(k.target.id.to_u32_wrap()).u32(0).u32(flags).f32(0).f32(0).f32(0).f32(1).u32(0)
			(if (length == 10) head.f32(1) else head).end_pass()
		}
		write : U32, U32, U32 -> Encoder
		write = |x, level, layer| start.write_texture(pages, { x, y: 0, width: 2, height: 1, bytes_per_row: 8, level, layer }, RenderPage.u32s([0, 0]))
		lines = [
			bad!("no target", start.begin({ load: black }).end_pass()),
			bad!("resolve of nothing", start.begin({ resolve: Image(k.target), load: black, depth: Depth(deep, 1) }).end_pass()),
			bad!("resolve of 1 sample", start.begin({ colour: Image(half), resolve: Image(half), load: black }).end_pass()),
			bad!("resolve into 4 samples", start.begin({ colour: Image(many), resolve: Image(many), load: black }).end_pass()),
			bad!("resolve into another format", start.begin({ colour: Image(many), resolve: Image(half), load: black }).end_pass()),
			bad!("resolve into another size", start.begin({ colour: Image(many), resolve: Image(big), load: black }).end_pass()),
			bad!("stale resolve", start.begin({ colour: Image(many), resolve: Image({ ..big, id: 99999 }), load: black }).end_pass()),
			bad!("depth of 1 sample", start.begin({ colour: Image(many), load: black, depth: Depth(deep, 1) }).end_pass()),
			bad!("depth with no Target usage", start.begin({ load: black, depth: Depth(no_target, 1) }).end_pass()),
			bad!("depth as the colour", start.begin({ colour: Image(deep), load: black }).end_pass()),
			bad!("an unknown flag", raw(10, 16)),
			bad!("8 words", raw(9, 0)),
			bad!("all flags", raw(10, 15)),
			bad!("level 2 of 2", write(0, 2, 0)),
			bad!("layer 3 of 3", write(0, 0, 3)),
			bad!("past the edge of level 1", write(3, 1, 2)),
			bad!("the last texels", write(2, 1, 2)),
		]
		Ok(Str.join_with(lines, "; "))
	}

	# Two passes, a run of two dispatches, and one dispatch after a mark: 4 sections.
	sections! : Io(Model) => Try(Str, GpuDevice.Error)
	sections! = |io| {
		k = RenderPage.kit!(io)?
		caps = k.render.caps!()?
		pass : Encoder -> Encoder
		pass = |e| e.begin_pass(Image(k.target), RenderPage.black, NoDepth).end_pass()
		run : Encoder -> Encoder
		run = |e| e.dispatch(k.read, 16, 2).bind(k.target.id).bind(k.out.id)
		list : Encoder -> Encoder
		list = |e| run(run(run(pass(pass(e)))).mark("next"))
		timed = k.render.submit!(list(Encoder.new({}).time_sections({ tag: 9, stamp: 5 })).read_buffer(k.out, 0, 4, { tag: 1, stamp: 6 }))?
		want = if (caps.timestamps) 32 else 0
		found = timed.fold(
			{ times: "missing", reads: 0.U32 },
			|acc, a|
				if a.tag == 9 {
					{ ..acc, times: if (a.status == 200 and a.stamp == 5 and a.len == want) "ok" else "status ${a.status.to_str()}, ${a.len.to_str()} bytes for ${want.to_str()}" }
				} else {
					{ ..acc, reads: acc.reads + 1 }
				},
		)
		# A pass with nothing to do, then one with a long loop for each texel.
		busy = k.render.pipeline!(full_shape(full([], ["  var x = p.x;", "  for (var i = 0u; i < 200000u; i++) { x = fract(x * 1.7 + p.y); }", "  return vec4<f32>(x);"]), []))?
		work = pass(Encoder.new({}).time_sections({ tag: 9, stamp: 0 })).begin_pass(Image(k.target), RenderPage.black, NoDepth).pipeline(busy).draw({ vertices: 3 }).end_pass()
		spent = k.render.submit!(work)?
		# The low words of the two times.
		longer = spent.fold(Bool.False, |_, a| a.len == 16 and spent.u32_at(a.at + 8) > spent.u32_at(a.at))
		untimed = k.render.submit!(list(Encoder.new({})))?
		answers = untimed.fold(0.U32, |n, _| n + 1)
		Ok("times ${found.times}; reads ${found.reads.to_str()}; not asked ${answers.to_str()}; more work takes longer ${if (longer or !caps.timestamps) "yes" else "no"}")
	}

	# Red and green are the size of the texture in the bind group, blue is the green of its texel.
	follow_wgsl : Str
	follow_wgsl = full(
		["@group(0) @binding(0) var t : texture_2d<f32>;"],
		["  let d = vec2<f32>(textureDimensions(t));", "  return vec4<f32>(d / 255.0, textureLoad(t, vec2<u32>(0u, 0u), 0).g, 1.0);"],
	)

	# Writes the size of `t`, its first texel and the last texel of its first row.
	size_reader : Gpu.Kernel
	size_reader = {
		contract: 1,
		source: RenderPage.lines([
			"@group(0) @binding(0) var t : texture_2d<f32>;",
			"@group(0) @binding(1) var<storage, read_write> out : array<u32>;",
			"@compute @workgroup_size(1)",
			"fn main() {",
			"  let d = textureDimensions(t);",
			"  out[0] = d.x;",
			"  out[1] = d.y;",
			"  out[2] = pack4x8unorm(textureLoad(t, vec2<u32>(0u, 0u), 0));",
			"  out[3] = pack4x8unorm(textureLoad(t, vec2<u32>(d.x - 1u, 0u), 0));",
			"}",
		]),
		entry: "main",
		workgroup: 1,
		bindings: [{ slot: 0, access: Surface, stride: 0 }, { slot: 1, access: ReadWrite, stride: 4 }],
	}

	# The handles and the bind group are made once, before the resize.
	follow! : Io(Model) => Try(Str, GpuDevice.Error)
	follow! = |io| {
		k = RenderPage.kit!(io)?
		d = k.device
		board = d.target!("board")?
		half = d.follow!(board, { scale: 0.5, format: Rgba8, usage: [Target, Sampled] })?
		shown = d.follow!(board, { scale: 1, format: Screen, usage: [Target, Sampled] })?
		many = d.follow!(board, { scale: 1, format: Screen, usage: [Target], samples: 4 })?
		deep = d.follow!(board, { scale: 1, format: Depth32, usage: [Target], samples: 4 })?
		tiny = d.follow!(board, { scale: 0.001, format: Rgba8, usage: [Target] })?
		size = |t| "${t.width.to_str()}x${t.height.to_str()}"
		RenderPage.note!(io, "handles ${size(half)} ${size(shown)} ${size(many)} ${size(deep)} ${size(tiny)}")
		left = vertices!(k, [rect(-1, 0, 0.5, red)])?
		p = k.render.pipeline!({ ..depth_shape(Less), color_targets: [{ format: Screen, blend: Replace }], samples: 4 })?
		look = k.render.pipeline!(full_shape(follow_wgsl, [[{ binding: 0, stages: FragmentStage, kind: Texture2d }]]))?
		group = k.render.bind_group!(look, 0, [Tex(half)])?
		reader = k.gpu.pipeline!(size_reader)?
		out = k.gpu.buffer!({ size: 16, usage: [Storage], owner: App })?
		see : Encoder -> Encoder
		see = |e| e.begin_pass(Image(k.target), RenderPage.black, NoDepth).pipeline(look).bind_group(0, group, []).draw({ vertices: 3 }).end_pass()
		draw : Encoder -> Encoder
		draw = |e|
			draw_rect(e.begin({ colour: Image(many), resolve: Image(shown), load: RenderPage.black, depth: Depth(deep, 1), drop: Both }), p, left, 0)
				.end_pass()
				.begin_pass(Image(half), Clear({ r: 0, g: 1, b: 0, a: 1 }), NoDepth)
				.end_pass()
		picture! = |{}| {
			fresh = RenderPage.shot!(k, see(Encoder.new({})), [5])?
			drawn = RenderPage.shot!(k, see(draw(Encoder.new({}))), [5])?
			a = k.render.submit!(Encoder.new({}).dispatch(reader, 1, 2).bind(shown.id).bind(out.id).read_buffer(out, 0, 16, { tag: 1, stamp: 0 }))?
			at = a.fold(0, |_, r| r.at)
			word = |i| a.u32_at(at + 4 * i)
			Ok("group ${fresh} then ${drawn}; resolved ${word(0).to_str()}x${word(1).to_str()} ${RenderPage.hex(word(2))},${RenderPage.hex(word(3))}")
		}
		first = picture!({})?
		RenderPage.note!(io, first)
		wider = d.resized!(board)?
		second = picture!({})?
		d.free!(half.id)
		freed = RenderPage.head!(k, Encoder.new({}).begin_pass(Image(half), RenderPage.black, NoDepth).end_pass())
		stale = RenderPage.answer(d.follow!({ ..board, id: 99999 }, { scale: 1, format: Rgba8, usage: [Target] }))
		Ok("now ${wider.width.to_str()}x${wider.height.to_str()}; ${second}; freed ${freed}; no surface ${stale}")
	}

	# A button that clears the log and runs `f!`.
	run_button : Str, (Io(Model) => Try(Str, GpuDevice.Error)) -> View(Model)
	run_button = |id, f!|
		RenderPage.button(
			id,
			|m, ctx| {
				ctx.run!(|io| RenderPage.group!(io, f!))
				{ ..m, log: [] }
			},
		)

	buttons : List(View(Model))
	buttons = [
		run_button("targets", targets!),
		run_button("depth", depth!),
		run_button("shadow", shadow!),
		run_button("models", models!),
		run_button("writes", writes!),
		run_button("views", views!),
		run_button("arrays", arrays!),
		run_button("blocks", blocks!),
		run_button("layout", layout!),
		run_button("formats", formats!),
		run_button("batch", batch!),
		run_button("errors", errors!),
		run_button("sections", sections!),
		run_button("follow", follow!),
		RenderPage.button("wider", |m, _| { ..m, wide: Bool.True }),
	]

	log : Model -> Str
	log = |m| Str.join_with(m.log, " | ")

	view : View(Model)
	view =
		el(
			"main",
			[],
			buttons.concat([
				el("canvas", [attr("data-gpu", "board"), attr_of("style", |m| if (m.wide) "width: 128px; height: 48px" else "width: 64px; height: 48px")], []),
				el("p", [attr("id", "log")], [text_of(log)]),
			]),
		)
}
