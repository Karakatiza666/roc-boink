import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.Render
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# The G0 cube spike (docs/design/gpu-game-design.md 12.1): a textured cube that a frame loop
# turns, with a HUD in the page (tests/spec/specs/gpu_cube.scm and tests/e2e/cube_web.mjs).
#   #start    draws into `<canvas data-gpu="board">`, with a depth texture of its size
#   #picture  draws into a 32 by 32 texture and reads the pixel at its center back each frame,
#             for tests that must not use a canvas context
#   #pause and #resume write the model; the loop goes `Idle` when paused
#   #omit    makes the step leave the label of `frames` out of `changed` (the stale-hole check)
# The arrow keys are read from `Controls`, the spin runs in fixed steps of 1/120 s (`Frame.Clock`)
# and the draw interpolates between the last two steps.
# The HUD reads the game: each number is a hole of its own label, and `Frame.Out.changed` names
# what a turn wrote, so at most four times a second the view calls the holes of those labels.
CubePage :: [].{
	Scene : {
		vertices : GpuDevice.Buffer,
		indices : GpuDevice.Buffer,
		uniform : GpuDevice.Buffer,
		group : Render.BindGroup,
		pipeline : Render.Pipeline,
		target : Encoder.Target,
		depth : GpuDevice.Texture,
		width : U32,
		height : U32,
		reader : [NoReader, Reader(Gpu.Pipeline, GpuDevice.Texture, GpuDevice.Buffer)],
	}

	Game : {
		scene : [Waiting, Ready(Scene)],
		angle : F32,
		before : F32,
		shown : F32,
		clock : Frame.Clock,
		paused : Bool,
		frames : U64,
		# The frame that saw the last arrow key.
		key_frame : U64,
		center : U32,
		reads : U64,
		skipped : U64,
		invalid : U64,
		enc : Encoder,
		omit : Bool,
		changed : U64,
	}

	Model : { game : Game, note : Str }


	game : Frame.Loop(CubePage.Model)
	game = Frame.loop({ surface: "board", at: "game", labels: ["shown", "frames", "key_frame", "center", "reads", "skipped", "invalid"], ui_every_ns: 250000000 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)

	init! : Str, Ctx(Model) => Model
	init! = |_flags, _ctx| {
		game: { scene: Waiting, angle: 0, before: 0, shown: 0, clock: Frame.clock(8333333, 5), paused: Bool.False, frames: 0, key_frame: 0, center: 0, reads: 0, skipped: 0, invalid: 0, enc: Encoder.new({}), omit: Bool.False, changed: 0 },
		note: "",
	}

	# One frame: turn by the keys, spin in fixed steps, write the angle and draw. A paused game
	# does nothing.
	step : Game, Frame.Input -> Game
	step = |w0, i| {
		w = play(take(w0, i), i)
		{ ..w, changed: changes(w0, w) }
	}

	# The bit of each label whose number is not the one of `before`.
	changes : Game, Game -> U64
	changes = |before, w| {
		bit = |changed, n| if (changed) n else 0
		bit(w.shown.to_bits() != before.shown.to_bits(), 1) + bit(w.frames != before.frames and !w.omit, 2) + bit(w.key_frame != before.key_frame, 4) + bit(w.center != before.center, 8) + bit(w.reads != before.reads, 16) + bit(w.skipped != before.skipped, 32) + bit(w.invalid != before.invalid, 64)
	}

	play : Game, Frame.Input -> Game
	play = |w1, i| {
		match w1.scene {
			Waiting => w1
			Ready(s) =>
				if w1.paused {
					w1
				} else {
					# The picture mode turns by the keys only, so that its pixel is known.
					spin = match s.reader {
						NoReader => 0.005
						Reader(_, _, _) => 0
					}
					left = i.controls.key_pressed(ArrowLeft)
					right = i.controls.key_pressed(ArrowRight)
					turn = (if (right) 0.3 else 0) - (if (left) 0.3 else 0)
					tick = Frame.advance(w1.clock, i.now_ns)
					# Every fixed step adds `spin`, so the last two states differ by one step of it.
					turned = w1.angle + turn
					angle = turned + spin * tick.steps.to_f32()
					before = if (tick.steps == 0) w1.before + turn else angle - spin
					shown = before + (angle - before) * tick.alpha
					key_frame = if (left or right) i.frame else w1.key_frame
					w = { ..w1, angle, before, shown, clock: tick.clock, frames: w1.frames + 1, key_frame }
					draw(w, s, shown)
				}
		}
	}

	# The answers and reports of a turn.
	take : Game, Frame.Input -> Game
	take = |w, i| {
		got = i.readbacks.fold(w, |g, a| if (a.status == 200) { ..g, center: i.readbacks.u32_at(a.at), reads: g.reads + 1 } else g)
		i.reports.fold(
			got,
			|g, r|
				match r {
					PassInvalid(_) => { ..g, skipped: g.skipped + 1 }
					CommandInvalid(_, _) => { ..g, invalid: g.invalid + 1 }
					_ => g
				},
		)
	}

	# The command list: in the picture mode the read of the last picture comes first, so the host
	# ends a submission after it (R13).
	draw : Game, Scene, F32 -> Game
	draw = |w, s, angle| {
		aspect = s.width.to_f32() / s.height.to_f32()
		start = w.enc.reset()
		read = match s.reader {
			NoReader => start
			Reader(p, picture, result) => start.dispatch(p, 1, 2).bind(picture.id).bind(result.id).read_buffer(result, 0, 4, { tag: 1, stamp: w.frames })
		}
		enc = read
			.write_header(s.uniform, 0, 16)
			.f32(angle)
			.f32(aspect)
			.f32(0)
			.f32(0)
			.begin_pass(s.target, Clear({ r: 0, g: 0, b: 0, a: 1 }), Depth(s.depth, 1))
			.pipeline(s.pipeline)
			.bind_group(0, s.group, [])
			.vertex_buffer(0, s.vertices, 0)
			.index_buffer(s.indices, Index16, 0)
			.draw_indexed({ indices: 36 })
			.end_pass()
		{ ..w, enc }
	}

	out : Game -> Frame.Out
	out = |w| {
		# The list of the encoder itself, so that the next frame writes into the same memory.
		commands: match w.scene {
			Waiting => []
			Ready(_) => if (w.paused) [] else w.enc.bytes()
		},
		changed: w.changed,
		run: if (w.paused) Idle else Continue,
		on_arrival: Bool.False,
	}

	u32s : List(U32) -> List(U8)
	u32s = |ws| ws.fold([], |acc, w| acc.concat([w.to_u8_wrap(), w.shr_zf_wrap(8).to_u8_wrap(), w.shr_zf_wrap(16).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]))

	f32s : List(F32) -> List(U8)
	f32s = |xs| u32s(xs.map(|x| x.to_bits()))

	# The corners of the faces, each face in one color: the front (toward the eye) first, so a draw
	# with no depth test shows a later face at the center.
	corners : List(List(F32))
	corners = [
		[-1, -1, -1, 1, -1, -1, 1, 1, -1, -1, 1, -1],
		[1, -1, 1, -1, -1, 1, -1, 1, 1, 1, 1, 1],
		[-1, -1, 1, -1, -1, -1, -1, 1, -1, -1, 1, 1],
		[1, -1, -1, 1, -1, 1, 1, 1, 1, 1, 1, -1],
		[-1, 1, -1, 1, 1, -1, 1, 1, 1, -1, 1, 1],
		[-1, -1, 1, 1, -1, 1, 1, -1, -1, -1, -1, -1],
	]

	# Red, green, blue, yellow, magenta and cyan, as packed words.
	colors : List(U32)
	colors = [0xFF0000FF, 0xFF00FF00, 0xFFFF0000, 0xFF00FFFF, 0xFFFF00FF, 0xFFFFFF00]

	# Position (3 numbers), texture coordinates (2) and color (4 bytes), 24 bytes a vertex.
	vertex_bytes : List(U8)
	vertex_bytes = corners.map_with_index(
		|face, f| {
			color = colors.get(f) ?? 0
			uvs = [0, 1, 1, 1, 1, 0, 0, 0]
			[0.U64, 1, 2, 3].fold(
				[],
				|acc, v|
					acc
						.concat(f32s([at(face, 3 * v), at(face, 3 * v + 1), at(face, 3 * v + 2), at(uvs, 2 * v), at(uvs, 2 * v + 1)]))
						.concat(u32s([color])),
			)
		},
	).fold([], |acc, face| acc.concat(face))

	at : List(F32), U64 -> F32
	at = |l, i| l.get(i) ?? 0

	index_bytes : List(U8)
	index_bytes = [0.U32, 1, 2, 3, 4, 5].fold(
		[],
		|acc, f| {
			b = 4 * f
			# Two indices of 16 bits in one word: 0 1, 2 0, 2 3.
			acc.concat(u32s([b + 65536 * (b + 1), b + 2 + 65536 * b, b + 2 + 65536 * (b + 3)]))
		},
	)

	# 2 by 2 texels: white, gray, gray, white.
	checker : List(U8)
	checker = [255, 255, 255, 255, 120, 120, 120, 255, 120, 120, 120, 255, 255, 255, 255, 255]

	cube_wgsl : Str
	cube_wgsl = Str.join_with(
		[
			"struct U { angle : f32, aspect : f32 };",
			"struct O { @builtin(position) p : vec4<f32>, @location(0) uv : vec2<f32>, @location(1) c : vec4<f32> };",
			"@group(0) @binding(0) var<uniform> u : U;",
			"@group(0) @binding(1) var tex : texture_2d<f32>;",
			"@group(0) @binding(2) var smp : sampler;",
			"@vertex fn vs(@location(0) pos : vec3<f32>, @location(1) uv : vec2<f32>, @location(2) c : vec4<f32>) -> O {",
			"  let co = cos(u.angle);",
			"  let si = sin(u.angle);",
			"  let h = pos * 0.5;",
			"  let p = vec3<f32>(co * h.x + si * h.z, h.y, co * h.z - si * h.x);",
			"  let w = p.z + 2.0;",
			"  return O(vec4<f32>(p.x * 2.0 / u.aspect, p.y * 2.0, (w - 1.0) * 4.0 / 3.0, w), uv, c);",
			"}",
			"@fragment fn fs(i : O) -> @location(0) vec4<f32> { return textureSample(tex, smp, i.uv) * i.c; }",
		],
		"\n",
	)

	# Reads the pixel at the center of the picture into `out`.
	center_wgsl : Str
	center_wgsl = Str.join_with(
		[
			"@group(0) @binding(0) var t : texture_2d<f32>;",
			"@group(0) @binding(1) var<storage, read_write> out : array<u32>;",
			"@compute @workgroup_size(1)",
			"fn main() { out[0] = pack4x8unorm(textureLoad(t, vec2<u32>(15u, 15u), 0)); }",
		],
		"\n",
	)

	shape : [Screen, Rgba8, Rgba8Srgb, Rgba16Float, Rg11b10Float] -> Render.Shape
	shape = |format| {
		contract: 1,
		source: cube_wgsl,
		vertex: "vs",
		fragment: "fs",
		buffers: [{ stride: 24, step: PerVertex, attributes: [{ location: 0, format: F32x3, offset: 0 }, { location: 1, format: F32x2, offset: 12 }, { location: 2, format: U8x4Norm, offset: 20 }] }],
		groups: [
			[
				{ binding: 0, stages: VertexStage, kind: Uniform({ size: 16, dynamic: Bool.False }) },
				{ binding: 1, stages: FragmentStage, kind: Texture2d },
				{ binding: 2, stages: FragmentStage, kind: Sampler },
			],
		],
		topology: Triangles,
		cull: None,
		depth: Depth({ compare: Less, write: Bool.True }),
		color_targets: [{ format, blend: Replace }],
	}

	# Make everything for a target of `width` by `height` pixels.
	scene! : GpuDevice(Model), Encoder.Target, [Screen, Rgba8, Rgba8Srgb, Rgba16Float, Rg11b10Float], U32, U32, [NoReader, Reader(Gpu.Pipeline, GpuDevice.Texture, GpuDevice.Buffer)] => Try(Scene, GpuDevice.Error)
	scene! = |device, target, format, width, height, reader| {
		render = Render.on(device)
		vertices = device.upload!({ usage: [Vertex], owner: App }, vertex_bytes)?
		indices = device.upload!({ usage: [Index], owner: App }, index_bytes)?
		uniform = device.buffer!({ size: 16, usage: [Uniform], owner: App })?
		texel = device.texture!({ width: 2, height: 2, format: Rgba8, usage: [Sampled], owner: App }, checker)?
		sampler = device.sampler!({ filter: Nearest, wrap: Clamp })?
		pipeline = render.pipeline!(shape(format))?
		group = render.bind_group!(pipeline, 0, [Buf(uniform, 0, 0), Tex(texel), Samp(sampler)])?
		depth = device.texture!({ width, height, format: Depth32, usage: [Target], owner: App }, [])?
		Ok({ vertices, indices, uniform, group, pipeline, target, depth, width, height, reader })
	}

	ready! : Io(Model), Scene => {}
	ready! = |io, s| io.write!(|m| { ..m, game: { ..m.game, scene: Ready(s) } })

	failed! : Io(Model), GpuDevice.Error => {}
	failed! = |io, e| io.write!(|m| { ..m, note: GpuDevice.message(e) })

	# The canvas, then a new depth texture at each new size.
	canvas! : Io(Model) => Try({}, GpuDevice.Error)
	canvas! = |io| {
		device = GpuDevice.open!(io)?
		var $surface = device.target!("board")?
		var $scene = scene!(device, Screen($surface), Screen, $surface.width, $surface.height, NoReader)?
		ready!(io, $scene)
		while Bool.True {
			$surface = device.resized!($surface)?
			depth = device.texture!({ width: $surface.width, height: $surface.height, format: Depth32, usage: [Target], owner: App }, [])?
			device.free!($scene.depth.id)
			$scene = { ..$scene, target: Screen($surface), depth, width: $surface.width, height: $surface.height }
			ready!(io, $scene)
		}
	}

	picture! : Io(Model) => Try({}, GpuDevice.Error)
	picture! = |io| {
		device = GpuDevice.open!(io)?
		texture = device.texture!({ width: 32, height: 32, format: Rgba8, usage: [Target, Sampled], owner: App }, [])?
		result = device.buffer!({ size: 4, usage: [Storage], owner: App })?
		reader = Gpu.on(device).pipeline!({ contract: 1, source: center_wgsl, entry: "main", workgroup: 1, bindings: [{ slot: 0, access: Surface, stride: 0 }, { slot: 1, access: ReadWrite, stride: 4 }] })?
		s = scene!(device, Image(texture), Rgba8, 32, 32, Reader(reader, texture, result))?
		ready!(io, s)
		Ok({})
	}

	# Start the game with `make!`.
	run! : Io(Model), (Io(Model) => Try({}, GpuDevice.Error)) => Try({}, [Canceled])
	run! = |io, make!|
		match make!(io) {
			Ok({}) => Ok({})
			Err(Canceled) => Err(Canceled)
			Err(e) => {
				failed!(io, e)
				Ok({})
			}
		}

	# What the center of the picture shows: the front face is red (times a white or gray texel).
	pixel_text : Game -> Str
	pixel_text = |g| {
		red = g.center % 256
		others = g.center.shr_zf_wrap(8) % 65536
		if (g.reads == 0) "no picture" else if (red > 0 and others == 0) "center red" else "center other"
	}

	# A number of the HUD: a hole that reads the field at `label` alone.
	number : Str, (Model -> Str) -> View(Model)
	number = |label, f| Html.scope(label, text_of(f))

	button : Str, (Model, Ctx(Model) => Model) -> View(Model)
	button = |id, f| el("button", [attr("id", id), on_click_with(f)], [text(id)])

	view : View(Model)
	view =
		el(
			"main",
			[],
			[
				button(
					"start",
					|m, ctx| {
						ctx.run!(|io| run!(io, canvas!))
						m
					},
				),
				button(
					"picture",
					|m, ctx| {
						ctx.run!(|io| run!(io, picture!))
						m
					},
				),
				button("omit", |m, _| { ..m, game: { ..m.game, omit: Bool.True } }),
				button("pause", |m, _| { ..m, game: { ..m.game, paused: Bool.True } }),
				button("resume", |m, _| { ..m, game: { ..m.game, paused: Bool.False } }),
				el("div", [attr("id", "pad"), attr("tabindex", "0")], [text("turn with the arrows")]),
				el("canvas", [attr("data-gpu", "board"), attr("style", "width: 50vw; height: 120px; display: block")], []),
				el(
					"p",
					[attr("id", "hud")],
					[
						number("game.frames", |m| "frames ${m.game.frames.to_str()} "),
						number("game.shown", |m| "angle ${m.game.shown.to_str()} "),
						number("game.key_frame", |m| "key ${m.game.key_frame.to_str()} "),
						number("game.center", |m| "center ${m.game.center.to_str()} "),
						number("game.reads", |m| "reads ${m.game.reads.to_str()} "),
						number("game.skipped", |m| "skipped ${m.game.skipped.to_str()} "),
						number("game.invalid", |m| "invalid ${m.game.invalid.to_str()}"),
					],
				),
				el("p", [attr("id", "seen")], [Html.scope("game.center game.reads", text_of(|m| pixel_text(m.game)))]),
				el("p", [attr("id", "state")], [Html.scope("game.paused", text_of(|m| if (m.game.paused) "paused" else "running"))]),
				el("p", [attr("id", "note")], [Html.scope("note", text_of(|m| m.note))]),
			],
		)
}
