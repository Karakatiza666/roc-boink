import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Render
import core.View
import html.Html exposing [attr, attr_of, el, on_click_with, text, text_of]

# The render spec app (tests/spec/specs/gpu_render.scm): `Render` over kinds 132 to 136 from a
# task, so each picture is a 4 by 4 texture that a kernel reads back (no canvas context).
#   #draw     depth and no depth, an indexed instanced draw with a sampler, a texture, a dynamic
#             uniform and a storage buffer, a scissor, a viewport, load `Keep`, blending, and
#             `WriteTexture`; the pixel words of each picture
#   #errors   what the host refuses: a bad shader, a bad group, the pass rules
#   #surface  the `Target` surface of `<canvas data-gpu="board">`, and the two modes of a name
#   #paint    a task's list draws a red triangle into that surface (tests/blitz/gpu_target);
#   #wider    a canvas of twice the width, which the surface takes at the next list
RenderPage :: [].{
	Model : { log : List(Str), wide : Bool }


	init! : Str, Ctx(Model) => Model
	init! = |_flags, _ctx| { log: [], wide: Bool.False }

	note! : Io(Model), Str => {}
	note! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

	group! : Io(Model), (Io(Model) => Try(Str, GpuDevice.Error)) => Try({}, [Canceled])
	group! = |io, f!|
		match f!(io) {
			Ok(line) => {
				note!(io, line)
				Ok({})
			}
			Err(Canceled) => Err(Canceled)
			Err(e) => {
				note!(io, GpuDevice.message(e))
				Ok({})
			}
		}

	u32s : List(U32) -> List(U8)
	u32s = |ws| ws.fold([], |acc, w| acc.concat([w.to_u8_wrap(), w.shr_zf_wrap(8).to_u8_wrap(), w.shr_zf_wrap(16).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]))

	f32s : List(F32) -> List(U8)
	f32s = |xs| u32s(xs.map(|x| x.to_bits()))

	lines : List(Str) -> Str
	lines = |ls| Str.join_with(ls, "\n")

	# Position (3 numbers) and a color.
	flat : Str
	flat = lines([
		"struct O { @builtin(position) p : vec4<f32>, @location(0) c : vec4<f32> };",
		"@vertex fn vs(@location(0) pos : vec3<f32>, @location(1) c : vec4<f32>) -> O { return O(vec4<f32>(pos, 1.0), c); }",
		"@fragment fn fs(i : O) -> @location(0) vec4<f32> { return i.c; }",
	])

	# A quad of two corners per instance shift (storage), tinted by a uniform, times a texel.
	tinted : Str
	tinted = lines([
		"@group(0) @binding(0) var<uniform> tint : vec4<f32>;",
		"@group(0) @binding(1) var tex : texture_2d<f32>;",
		"@group(0) @binding(2) var smp : sampler;",
		"@group(1) @binding(0) var<storage, read> shift : array<f32>;",
		"@vertex fn vs(@location(0) pos : vec2<f32>, @location(1) dy : f32, @builtin(instance_index) n : u32) -> @builtin(position) vec4<f32> {",
		"  return vec4<f32>(pos.x + shift[n], pos.y + dy, 0.5, 1.0);",
		"}",
		"@fragment fn fs() -> @location(0) vec4<f32> { return textureSample(tex, smp, vec2<f32>(0.5, 0.5)) * tint; }",
	])

	flat_shape : Bool -> Render.Shape
	flat_shape = |depth| {
		contract: 1,
		source: flat,
		vertex: "vs",
		fragment: "fs",
		buffers: [{ stride: 16, step: PerVertex, attributes: [{ location: 0, format: F32x3, offset: 0 }, { location: 1, format: U8x4Norm, offset: 12 }] }],
		groups: [],
		topology: Triangles,
		cull: None,
		depth: if (depth) Depth({ compare: Less, write: Bool.True }) else NoDepth,
		color_targets: [{ format: Rgba8, blend: Replace }],
	}

	tinted_shape : [Replace, Alpha, Premultiplied, Add] -> Render.Shape
	tinted_shape = |blend| {
		contract: 1,
		source: tinted,
		vertex: "vs",
		fragment: "fs",
		buffers: [
			{ stride: 8, step: PerVertex, attributes: [{ location: 0, format: F32x2, offset: 0 }] },
			{ stride: 4, step: PerInstance, attributes: [{ location: 1, format: F32, offset: 0 }] },
		],
		groups: [
			[
				{ binding: 0, stages: FragmentStage, kind: Uniform({ size: 16, dynamic: Bool.True }) },
				{ binding: 1, stages: FragmentStage, kind: Texture2d },
				{ binding: 2, stages: FragmentStage, kind: Sampler },
			],
			[{ binding: 0, stages: VertexStage, kind: Storage({ stride: 4 }) }],
		],
		topology: Triangles,
		cull: None,
		depth: NoDepth,
		color_targets: [{ format: Rgba8, blend }],
	}

	# Reads the 16 texels of `t` into `out`, as packed words.
	reader : Gpu.Kernel
	reader = {
		contract: 1,
		source: lines([
			"@group(0) @binding(0) var t : texture_2d<f32>;",
			"@group(0) @binding(1) var<storage, read_write> out : array<u32>;",
			"@compute @workgroup_size(16)",
			"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
			"  out[id.x] = pack4x8unorm(textureLoad(t, vec2<u32>(id.x % 4u, id.x / 4u), 0));",
			"}",
		]),
		entry: "main",
		workgroup: 16,
		bindings: [{ slot: 0, access: Surface, stride: 0 }, { slot: 1, access: ReadWrite, stride: 4 }],
	}

	# What every picture needs: the target, its reader and its output.
	Kit : { device : GpuDevice(Model), render : Render(Model), gpu : Gpu(Model), target : GpuDevice.Texture, out : GpuDevice.Buffer, read : Gpu.Pipeline }

	kit! : Io(Model) => Try(Kit, GpuDevice.Error)
	kit! = |io| {
		device = GpuDevice.open!(io)?
		gpu = Gpu.on(device)
		target = device.texture!({ width: 4, height: 4, format: Rgba8, usage: [Target, Sampled, CopyDst], owner: App }, [])?
		out = gpu.buffer!({ size: 64, usage: [Storage], owner: App })?
		read = gpu.pipeline!(reader)?
		Ok({ device, render: Render.on(device), gpu, target, out, read })
	}

	# Run `e`, then read the picture and give the words of `picks` as hex.
	shot! : Kit, Encoder, List(U64) => Try(Str, GpuDevice.Error)
	shot! = |k, e, picks| {
		list = e.dispatch(k.read, 1, 2).bind(k.target.id).bind(k.out.id).read_buffer(k.out, 0, 64, { tag: 1, stamp: 0 })
		answers = k.render.submit!(list)?
		at = answers.fold(0, |_, a| a.at)
		Ok(Str.join_with(picks.map(|i| hex(answers.u32_at(at + 4 * i))), ","))
	}

	hex : U32 -> Str
	hex = |w| {
		var $out = ""
		var $rest = w
		var $i = 0
		while $i < 8 {
			digit = ($rest % 16).to_u8_wrap()
			code = if (digit < 10) 48 + digit else 87 + digit
			$out = Str.concat(Str.from_utf8_lossy([code]), $out)
			$rest = $rest // 16
			$i = $i + 1
		}
		$out
	}

	black : Encoder.Load
	black = Clear({ r: 0, g: 0, b: 0, a: 1 })

	# Two triangles over the whole picture: red at z 0.2, then blue at z 0.8.
	two_triangles : List(U8)
	two_triangles = {
		corner = |x, y, z, color| f32s([x, y, z]).concat(u32s([color]))
		red = 0xFF0000FF
		blue = 0xFFFF0000
		[corner(-1, -1, 0.2, red), corner(3, -1, 0.2, red), corner(-1, 3, 0.2, red), corner(-1, -1, 0.8, blue), corner(3, -1, 0.8, blue), corner(-1, 3, 0.8, blue)].fold([], |acc, c| acc.concat(c))
	}

	depth_shots! : Kit => Try(Str, GpuDevice.Error)
	depth_shots! = |k| {
		vertices = k.device.upload!({ usage: [Vertex], owner: App }, two_triangles)?
		depth = k.device.texture!({ width: 4, height: 4, format: Depth32, usage: [Target], owner: App }, [])?
		with_depth = k.render.pipeline!(flat_shape(Bool.True))?
		without = k.render.pipeline!(flat_shape(Bool.False))?
		again = k.render.pipeline!(flat_shape(Bool.True))?
		on = shot!(k, Encoder.new({}).begin_pass(Image(k.target), black, Depth(depth, 1)).pipeline(with_depth).vertex_buffer(0, vertices, 0).draw({ vertices: 6 }).end_pass(), [5])?
		off = shot!(k, Encoder.new({}).begin_pass(Image(k.target), black, NoDepth).pipeline(without).vertex_buffer(0, vertices, 0).draw({ vertices: 6 }).end_pass(), [5])?
		Ok("depth ${on}; no depth ${off}; one pipeline ${if (with_depth.id == again.id) "yes" else "no"}")
	}

	Quad : { corners : GpuDevice.Buffer, lifts : GpuDevice.Buffer, indices : GpuDevice.Buffer }

	# The draw of the tinted quad with the dynamic offset `tint` and `instances` instances.
	quad : Encoder, Quad, Render.Pipeline, Render.BindGroup, Render.BindGroup, U32, U32 -> Encoder
	quad = |e, buf, p, set, move, tint, instances|
		e.pipeline(p)
		.bind_group(0, set, [tint])
		.bind_group(1, move, [])
		.vertex_buffer(0, buf.corners, 0)
		.vertex_buffer(1, buf.lifts, 0)
		.index_buffer(buf.indices, Index16, 0)
		.draw_indexed({ indices: 6, instances })

	# A 4 by 4 picture of the tinted quads. The quad covers x -1 to 0 and y -1 to 1.
	tinted_shots! : Kit => Try(Str, GpuDevice.Error)
	tinted_shots! = |k| {
		d = k.device
		corners = d.upload!({ usage: [Vertex], owner: App }, f32s([-1, -1, 0, -1, -1, 1, 0, 1]))?
		indices = d.upload!({ usage: [Index], owner: App }, u32s([0x0001_0000, 0x0001_0002, 0x0003_0002]))?
		lifts = d.upload!({ usage: [Vertex], owner: App }, f32s([0, 0]))?
		shifts = d.upload!({ usage: [Storage], owner: App }, f32s([0, 1]))?
		# The tints, at 256 bytes from each other: white, green with 128/255 of alpha, and green with
		# 127/255 for the blend, so that white under it keeps 128/255. A driver can round 127.5, the
		# byte of an alpha of 0.5, either way.
		at_256 = List.repeat(0, 240)
		green = |a| f32s([0, 1, 0, a])
		tints = d.upload!({ usage: [Uniform], owner: App }, f32s([1, 1, 1, 1]).concat(at_256).concat(green(128 / 255)).concat(at_256).concat(green(127 / 255)))?
		texel = d.texture!({ width: 1, height: 1, format: Rgba8, usage: [Sampled], owner: App }, [255, 255, 255, 255])?
		sampler = d.sampler!({ filter: Nearest, wrap: Clamp })?
		plain = k.render.pipeline!(tinted_shape(Replace))?
		alpha = k.render.pipeline!(tinted_shape(Alpha))?
		add = k.render.pipeline!(tinted_shape(Add))?
		set = k.render.bind_group!(plain, 0, [Buf(tints, 0, 16), Tex(texel), Samp(sampler)])?
		set_alpha = k.render.bind_group!(alpha, 0, [Buf(tints, 0, 16), Tex(texel), Samp(sampler)])?
		set_add = k.render.bind_group!(add, 0, [Buf(tints, 0, 16), Tex(texel), Samp(sampler)])?
		move = k.render.bind_group!(plain, 1, [Buf(shifts, 0, 0)])?
		move_alpha = k.render.bind_group!(alpha, 1, [Buf(shifts, 0, 0)])?
		move_add = k.render.bind_group!(add, 1, [Buf(shifts, 0, 0)])?
		buf = { corners, lifts, indices }
		pass = |load| Encoder.new({}).begin_pass(Image(k.target), load, NoDepth)
		quad1 = |e, p, s, m, tint, instances| quad(e, buf, p, s, m, tint, instances)
		# Pixel 4 (left), 6 (right) of row 1, and 14 (row 3). `add` draws on a half red clear.
		one = shot!(k, quad1(pass(black), plain, set, move, 0, 1).end_pass(), [4, 6])?
		two = shot!(k, quad1(pass(black), plain, set, move, 0, 2).end_pass(), [4, 6])?
		second = shot!(k, quad1(pass(black), plain, set, move, 256, 2).end_pass(), [4, 6])?
		kept = shot!(k, quad1(pass(Keep), plain, set, move, 0, 1).end_pass(), [4, 6])?
		scissored = shot!(k, quad1(pass(black).scissor({ x: 0, y: 0, width: 4, height: 2 }), plain, set, move, 0, 2).end_pass(), [4, 14])?
		viewport = shot!(k, quad1(pass(black).viewport({ x: 2, y: 0, width: 2, height: 4 }), plain, set, move, 0, 2).end_pass(), [4, 6])?
		blended = shot!(k, quad1(quad1(pass(black), plain, set, move, 0, 1), alpha, set_alpha, move_alpha, 512, 1).end_pass(), [4])?
		added = shot!(k, quad1(pass(Clear({ r: 0.5, g: 0, b: 0, a: 0 })), add, set_add, move_add, 256, 1).end_pass(), [4])?
		Ok("one ${one}; two ${two}; second tint ${second}; kept ${kept}; scissor ${scissored}; viewport ${viewport}; alpha ${blended}; add ${added}")
	}

	# A 2 by 2 block with 12 bytes a row, written at (1, 1).
	write_shot! : Kit => Try(Str, GpuDevice.Error)
	write_shot! = |k| {
		block = u32s([0x0101_0101, 0x0202_0202, 0x9999_9999, 0x0303_0303, 0x0404_0404])
		e = Encoder.new({}).begin_pass(Image(k.target), black, NoDepth).end_pass()
		line = shot!(k, e.write_texture(k.target, { x: 1, y: 1, width: 2, height: 2, bytes_per_row: 12 }, block), [0, 5, 6, 9, 10, 15])?
		Ok("write texture ${line}")
	}

	draw! : Io(Model) => Try(Str, GpuDevice.Error)
	draw! = |io| {
		k = kit!(io)?
		depth = depth_shots!(k)?
		tint = tinted_shots!(k)?
		wrote = write_shot!(k)?
		Ok("${depth}; ${tint}; ${wrote}")
	}

	# The first bad record of a list, or "ran".
	head! : Kit, Encoder => Str
	head! = |k, e|
		match k.render.submit!(e) {
			Ok(_) => "ran"
			Err(Invalid(t)) => "invalid ${t.split_on(":").first() ?? t}"
			Err(err) => GpuDevice.message(err)
		}

	answer : Try(a, GpuDevice.Error) -> Str
	answer = |r|
		match r {
			Ok(_) => "made"
			Err(Invalid(_)) => "invalid"
			Err(e) => GpuDevice.message(e)
		}

	errors! : Io(Model) => Try(Str, GpuDevice.Error)
	errors! = |io| {
		k = kit!(io)?
		shape = flat_shape(Bool.False)
		bad = answer(k.render.pipeline!({ ..shape, source: "fn vs( {" }))
		entry = answer(k.render.pipeline!({ ..shape, vertex: "missing" }))
		p = k.render.pipeline!(tinted_shape(Replace))?
		uniform = k.device.buffer!({ size: 16, usage: [Uniform], owner: App })?
		few = answer(k.render.bind_group!(p, 0, [Buf(uniform, 0, 0)]))
		wrong = answer(k.render.bind_group!(p, 1, [Tex(k.target)]))
		none = answer(k.render.bind_group!(p, 2, []))
		other = k.device.texture!({ width: 8, height: 8, format: Depth32, usage: [Target], owner: App }, [])?
		sampled = k.device.texture!({ width: 4, height: 4, format: Rgba8, usage: [Sampled], owner: App }, [])?
		start = Encoder.new({}).begin_pass(Image(k.target), black, NoDepth)
		size = head!(k, Encoder.new({}).begin_pass(Image(k.target), black, Depth(other, 1)).end_pass())
		outside = head!(k, Encoder.new({}).draw({ vertices: 3 }))
		nested = head!(k, start.begin_pass(Image(k.target), black, NoDepth))
		open = head!(k, start)
		compute = head!(k, start.dispatch(k.read, 1, 2).bind(k.target.id).bind(k.out.id).end_pass())
		target = head!(k, Encoder.new({}).begin_pass(Image(sampled), black, NoDepth).end_pass())
		offsets = head!(k, start.bind_group(0, { id: 99999 }, []).end_pass())
		short = head!(k, Encoder.new({}).write_texture(k.target, { x: 0, y: 0, width: 2, height: 2, bytes_per_row: 8 }, [0, 0, 0, 0, 0, 0, 0, 0]))
		past = head!(k, Encoder.new({}).write_texture(k.target, { x: 3, y: 0, width: 2, height: 1, bytes_per_row: 8 }, [0, 0, 0, 0, 0, 0, 0, 0]))
		Ok("shader ${bad}; entry ${entry}; few entries ${few}; wrong entry ${wrong}; no group ${none}; depth size ${size}; draw outside ${outside}; pass in pass ${nested}; open pass ${open}; compute in pass ${compute}; sampled target ${target}; stale group ${offsets}; short write ${short}; write past the edge ${past}")
	}

	surface! : Io(Model) => Try(Str, GpuDevice.Error)
	surface! = |io| {
		device = GpuDevice.open!(io)?
		a = device.target!("board")?
		b = device.target!("board")?
		same = if (a.id == b.id and a.mode == Target) "one target" else "two targets"
		size = if (a.width > 0 and a.height > 0) "sized" else "no size"
		storage = answer(device.surface!("board"))
		_ = device.surface!("pic")?
		taken = answer(device.target!("pic"))
		Ok("${same}; ${size}; storage of a target ${storage}; target of a storage ${taken}")
	}

	paint! : Io(Model) => Try(Str, GpuDevice.Error)
	paint! = |io| {
		device = GpuDevice.open!(io)?
		board = device.target!("board")?
		shape = flat_shape(Bool.False)
		render = Render.on(device)
		p = render.pipeline!({ ..shape, color_targets: [{ format: Screen, blend: Replace }] })?
		vertices = device.upload!({ usage: [Vertex], owner: App }, two_triangles)?
		_ = render.submit!(Encoder.new({}).begin_pass(Screen(board), black, NoDepth).pipeline(p).vertex_buffer(0, vertices, 0).draw({ vertices: 3 }).end_pass())?
		Ok("painted")
	}

	button : Str, (Model, Ctx(Model) => Model) -> View(Model)
	button = |id, f| el("button", [attr("id", id), on_click_with(f)], [text(id)])

	view : View(Model)
	view =
		el(
			"main",
			[],
			[
				button(
					"draw",
					|m, ctx| {
						ctx.run!(|io| group!(io, draw!))
						m
					},
				),
				button(
					"errors",
					|m, ctx| {
						ctx.run!(|io| group!(io, errors!))
						m
					},
				),
				button(
					"surface",
					|m, ctx| {
						ctx.run!(|io| group!(io, surface!))
						m
					},
				),
				button(
					"paint",
					|m, ctx| {
						ctx.run!(|io| group!(io, paint!))
						m
					},
				),
				button("wider", |m, _| { ..m, wide: Bool.True }),
				el("canvas", [attr("id", "board"), attr("data-gpu", "board"), attr_of("style", |m| if (m.wide) "width: 128px; height: 48px" else "width: 64px; height: 48px")], []),
				el("canvas", [attr("data-gpu", "pic"), attr("style", "width: 32px; height: 32px")], []),
				el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, " | "))]),
			],
		)
}
