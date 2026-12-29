app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Asset
import core.Audio
import core.Ctx
import core.Encoder
import core.Frame
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# tests/dvui/window/mixer.py: a task starts a looped tone, and a frame loop changes the mixer with
# posts to `Audio.port`. The test reads the mixed samples.
Game : { port : U32, next : List(U32), list : List(U8) }

Model : { game : Game, log : Str }

main = App.{ init!, view, game: Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: { port: 0, next: [], list: [] }, log: "" }

step : Game, Frame.Input -> Game
step = |g, i|
	if (i.turn != Vsync) {
		{ ..g, list: [] }
	} else if (g.next == []) {
		{ ..g, list: [] }
	} else {
		{ ..g, next: [], list: Encoder.new({}).post(g.port, 0, bytes([1.U32].concat(g.next))).bytes() }
	}

out : Game -> Frame.Out
out = |g| { commands: g.list, changed: 0, run: Continue, on_arrival: Bool.False }

bytes : List(U32) -> List(U8)
bytes = |words| words.fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [])

# Buses 0 and 1 with a gain of 1; bus 1 feeds bus 0.
buses : {} -> List(U8)
buses = |{}| {
	bus = [0x0008_0010, 0, F32.to_bits(1), 0, 0xFFFF_FFFF, 0, 0, 0]
	bytes([1.U32].concat(bus).concat(bus))
}

# Voice 1 on bus 1, looped, at a place straight ahead of the ear.
play : Audio.Clip -> List(U8)
play = |clip| {
	one = F32.to_bits(1)
	bytes([1, 0x0014_0001, 1, clip.id, 1, 1, 0, 0, 0, one, one, 0, 0, F32.to_bits(2), F32.to_bits(100), 0, 128, 0, 0, F32.to_bits(-1), 0])
}

start! : Io(Model) => Try({}, Asset.Error)
start! = |io| {
	audio = Audio.open!(io, buses({}))?
	f = Asset.open!(io, "tone.ogg")?
	clip = audio.load!(Asset.whole(f), Decode)?
	Asset.close!(io, f)
	audio.send!(play(clip))
	port = audio.port()
	io.write!(|m| { ..m, log: "playing", game: { ..m.game, port } })
	Ok({})
}

change : Str, List(U32) -> View(Model)
change = |id, words|
	el("button", [attr("id", id), on_click_with(|m, _| { ..m, game: { ..m.game, next: words } })], [text(id)])

view : View(Model)
view =
	el(
		"window",
		[],
		[
			el(
				"column",
				[],
				[
					el(
						"button",
						[
							attr("id", "play"),
							on_click_with(
								|m, ctx| {
									ctx.run!(
										|io| {
											match start!(io) {
												Ok({}) => {}
												Err(e) => io.write!(|now| { ..now, log: Asset.message(e) })
											}
											Ok({})
										},
									)
									m
								},
							),
						],
						[text("play")],
					),
					# The gain of bus 1 to a quarter.
					change("quiet", [0x0006_0004, 1, F32.to_bits(0.25), 0, 0, 0]),
					# The place of voice 1 to the right of the ear.
					change("right", [0x0008_0002, 1, 1, F32.to_bits(1), 0, 0, F32.to_bits(1), F32.to_bits(1)]),
					change("stop", [0x0005_0003, 1, 0, 0, 0]),
					el("label", [attr("id", "log")], [text_of(|m| m.log)]),
				],
			),
		],
	)
