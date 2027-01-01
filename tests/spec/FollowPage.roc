import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.Render
import core.View
import html.Html exposing [attr, attr_of, el, on_click_with, text, text_of]
import PassPage

# The app of tests/spec/specs/gpu_follow.scm: a frame loop that draws into textures that follow the
# surface `board`. Each frame clears 4 samples and a depth texture, resolves them into a texture of
# the format of the surface, and reads the size of that texture back with the size of
# `Frame.Input.surface` as the stamp. So the two are equal in each frame, also in the first one
# after a resize. No list draws into the canvas (PassPage.roc says why).
#   #start  makes the textures and starts to draw
#   #wider  makes the canvas twice as wide
#   #odd    in one frame, a pass resolves into a texture of half the size: the host skips it and reports it
FollowPage :: [].{
	Scene : { shown : GpuDevice.Texture, odd : GpuDevice.Texture, many : GpuDevice.Texture, deep : GpuDevice.Texture, out : GpuDevice.Buffer, reader : Gpu.Pipeline }

	# `sizes`: each new size that came back. `wrong`: the frames whose texture had another size.
	# `reports`: the skipped passes and the refused lists. `times`: the answers of `time_sections`.
	Game : { scene : [Waiting, Ready(Scene)], odd : Bool, enc : Encoder, sizes : List(U32), wrong : U64, reports : U64, times : U64 }

	Model : { game : Game, wide : Bool, note : Str }

	game : Frame.Loop(FollowPage.Model)
	game = Frame.loop({ surface: "board", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)

	init! : Str, Ctx(Model) => Model
	init! = |_flags, _ctx| { game: { scene: Waiting, odd: Bool.False, enc: Encoder.new({}), sizes: [], wrong: 0, reports: 0, times: 0 }, wide: Bool.False, note: "" }

	step : Game, Frame.Input -> Game
	step = |g0, i| {
		g = take(g0, i)
		match g.scene {
			Waiting => g
			Ready(s) => {
				enc = draw(g.enc.reset(), s, size_word(i.surface.width, i.surface.height))
				{ ..g, odd: Bool.False, enc: if (g.odd) mismatch(enc, s) else enc }
			}
		}
	}

	size_word : U32, U32 -> U32
	size_word = |width, height| width * 65536 + height

	take : Game, Frame.Input -> Game
	take = |g0, i| {
		g1 = i.readbacks.fold(
			g0,
			|g, a|
				if a.status != 200 {
					# A read is refused (12) while the GPU is behind.
					g
				} else if a.tag == 2 {
					{ ..g, times: g.times + 1 }
				} else {
					size = size_word(i.readbacks.u32_at(a.at), i.readbacks.u32_at(a.at + 4))
					if size.to_u64() != a.stamp {
						{ ..g, wrong: g.wrong + 1 }
					} else if g.sizes.last() == Ok(size) {
						g
					} else {
						{ ..g, sizes: g.sizes.append(size) }
					}
				},
		)
		i.reports.fold(
			g1,
			|g, r|
				match r {
					PassInvalid(_) | CommandInvalid(_, _) => { ..g, reports: g.reports + 1 }
					_ => g
				},
		)
	}

	draw : Encoder, Scene, U32 -> Encoder
	draw = |e, s, size|
		e
			.time_sections({ tag: 2, stamp: 0 })
			.begin({ colour: Image(s.many), resolve: Image(s.shown), load: Clear({ r: 0, g: 1, b: 0, a: 1 }), depth: Depth(s.deep, 1), drop: Both })
			.end_pass()
			.dispatch(s.reader, 1, 2)
			.bind(s.shown.id)
			.bind(s.out.id)
			.read_buffer(s.out, 0, 8, { tag: 1, stamp: size.to_u64() })

	mismatch : Encoder, Scene -> Encoder
	mismatch = |e, s|
		e.begin({ colour: Image(s.many), resolve: Image(s.odd), load: Clear({ r: 0, g: 0, b: 0, a: 1 }), depth: Depth(s.deep, 1), drop: Both }).end_pass()

	out : Game -> Frame.Out
	out = |g| {
		commands: match g.scene {
			Waiting => []
			Ready(_) => g.enc.bytes()
		},
		changed: (1.U64).shl_wrap(63),
		run: Continue,
		on_arrival: Bool.False,
	}

	scene! : Io(Model) => Try(Scene, GpuDevice.Error)
	scene! = |io| {
		d = GpuDevice.open!(io)?
		board = d.target!("board")?
		shown = d.follow!(board, { scale: 1, format: Screen, usage: [Target, Sampled] })?
		many = d.follow!(board, { scale: 1, format: Screen, usage: [Target, Transient], samples: 4 })?
		deep = d.follow!(board, { scale: 1, format: Depth32, usage: [Target, Transient], samples: 4 })?
		result = d.buffer!({ size: 16, usage: [Storage], owner: App })?
		reader = Gpu.on(d).pipeline!(PassPage.size_reader)?
		odd = d.follow!(board, { scale: 0.5, format: Screen, usage: [Target] })?
		Ok({ shown, odd, many, deep, out: result, reader })
	}

	start! : Io(Model) => Try({}, [Canceled])
	start! = |io|
		match scene!(io) {
			Ok(s) => {
				io.write!(|m| { ..m, game: { ..m.game, scene: Ready(s) } })
				Ok({})
			}
			Err(Canceled) => Err(Canceled)
			Err(e) => {
				io.write!(|m| { ..m, note: GpuDevice.message(e) })
				Ok({})
			}
		}

	button : Str, (Model, Ctx(Model) => Model) -> View(Model)
	button = |id, f| el("button", [attr("id", id), on_click_with(f)], [text(id)])

	buttons : List(View(Model))
	buttons = [
		button(
			"start",
			|m, ctx| {
				ctx.run!(start!)
				m
			},
		),
		button("wider", |m, _| { ..m, wide: Bool.True }),
		button("odd", |m, _| { ..m, game: { ..m.game, odd: Bool.True } }),
	]

	# The answers of times come in each frame, so only whether there are any is shown.
	seen : Model -> Str
	seen = |m| {
		g = m.game
		sizes = Str.join_with(g.sizes.map(|s| "${(s // 65536).to_str()}x${(s % 65536).to_str()}"), ", ")
		"${m.note}sizes ${sizes}; wrong ${g.wrong.to_str()}; reports ${g.reports.to_str()}; times ${if (g.times > 0) "yes" else "no"}"
	}

	view : View(Model)
	view =
		el(
			"main",
			[],
			buttons.concat([
				el("canvas", [attr("data-gpu", "board"), attr_of("style", |m| if (m.wide) "width: 128px; height: 48px" else "width: 64px; height: 48px")], []),
				el("p", [attr("id", "seen")], [text_of(seen)]),
			]),
		)
}
