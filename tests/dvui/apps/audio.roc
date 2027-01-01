app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Asset
import core.Audio
import core.Ctx
import core.Frame
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# tests/dvui/specs/audio.scm: core Audio on libboink_media. A button decodes a file and plays it,
# and `#show` writes the status of the mixer that the last frame got.
Game : { audio : Str, clock_ns : U64, moved : Bool }

Model : { game : Game, clips : List(Audio.Clip), log : Str }

main = App.{ init!, view, game: Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: { audio: "", clock_ns: 0, moved: Bool.False }, clips: [], log: "" }

step : Game, Frame.Input -> Game
step = |g, i| {
	a = i.audio
	status = match a.status {
		Off => "off"
		Locked => "locked"
		Running => "running"
	}
	{ audio: status, clock_ns: a.clock_ns, moved: g.moved or (g.clock_ns > 0 and a.clock_ns > g.clock_ns) }
}

out : Game -> Frame.Out
out = |_g| { commands: [], changed: 0, run: Continue, on_arrival: Bool.False }

# Bus 0 with a gain of 1.
buses : {} -> List(U8)
buses = |{}| [1.U32, 0x0008_0010, 0, F32.to_bits(1), 0, 0xFFFF_FFFF, 0, 0, 0].fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [])

play! : Str, Audio.Mode -> (Io(Model) => Try(Str, Asset.Error))
play! = |name, mode| |io| {
	audio = Audio.open!(io, buses({}))?
	f = Asset.open!(io, name)?
	clip = audio.load!(Asset.whole(f), mode)?
	Asset.close!(io, f)
	io.write!(|m| { ..m, clips: m.clips.append(clip) })
	audio.play!(clip, { pan: 0, gain: 1 })
	Ok("${name} ${clip.ns.to_str()} ${clip.channels.to_str()}")
}

free! : Io(Model) => Try(Str, Asset.Error)
free! = |io| {
	audio = Audio.open!(io, buses({}))?
	clips = io.read!(|m| m.clips)
	for clip in clips {
		audio.free!(clip)
	}
	io.write!(|m| { ..m, clips: [] })
	Ok("freed ${clips.len().to_str()}")
}

button : Str, (Io(Model) => Try(Str, Asset.Error)) -> View(Model)
button = |id, task!|
	el(
		"button",
		[
			attr("id", id),
			on_click_with(
				|m, ctx| {
					ctx.run!(
						|io| {
							line = match task!(io) {
								Ok(done) => done
								Err(e) => Asset.message(e)
							}
							io.write!(|now| { ..now, log: line })
							Ok({})
						},
					)
					{ ..m, log: "" }
				},
			),
		],
		[text(id)],
	)

view : View(Model)
view =
	el(
		"column",
		[],
		[
			button("ogg", play!("tone.ogg", Auto)),
			button("mp3", play!("tone.mp3", Decode)),
			button("free", free!),
			el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, log: "${m.game.audio} ${if (m.game.moved) "moving" else "still"}" })], [text("show")]),
			el("label", [attr("id", "log")], [text_of(|m| m.log)]),
		],
	)
