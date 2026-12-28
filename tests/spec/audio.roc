app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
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

# core Audio in a browser (tests/spec/specs/audio_web.mjs, which has the files). A button loads one
# file and plays it for as long as the test needs. `#loop` posts from the frame loop. `#show` writes
# the state of the mixer that the game got in its last frame.
Game : { audio : Str, clip : U32, posted : U32, list : List(U8) }

Model : { game : Game, clips : List(Audio.Clip), log : Str }

main = App.{ init!, view, game }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: { audio: "", clip: 0, posted: 0, list: [] }, clips: [], log: "" }

game : Frame.Loop(Model)
game = Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)

port : U32
port = 0x80000001

# The loop of `clip` sounds again after each new epoch, as the package `sound` does it.
step : Game, Frame.Input -> Game
step = |g, i| {
	a = i.audio
	status = match a.status {
		Off => "off"
		Locked => "locked"
		Running => "running"
	}
	audio = "${status} ${a.epoch.to_str()} ${a.clock_ns.to_str()} ${a.latency_ns.to_str()}"
	if g.clip != 0 and a.epoch != g.posted {
		{ ..g, audio, posted: a.epoch, list: Encoder.new({}).post(port, 0, looped(g.clip)).bytes() }
	} else {
		{ ..g, audio, list: [] }
	}
}

out : Game -> Frame.Out
out = |g| { commands: g.list, changed: 0, run: Continue, on_arrival: Bool.False }

# A loop of a clip as voice 7, on the left side.
looped : U32 -> List(U8)
looped = |clip| le([1, 0x0014_0001, 7, clip, 0, 3, 0, 0, 0, F32.to_bits(1), F32.to_bits(1), 0, 0, 0, 0, 0, 128, F32.to_bits(-1), 0, 0, 0])

stop_7 : List(U8)
stop_7 = le([1, 0x0005_0003, 7, 0, 0, 20])

le : List(U32) -> List(U8)
le = |ws| ws.fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [])

# Bus 0, which goes on in a hidden page with `hidden` 1, and a bus 1 with a gain of 0.5.
buses : U32 -> List(U8)
buses = |hidden| {
	bus = |gain| [0x0008_0010, 0, F32.to_bits(gain), hidden, 0xFFFF_FFFF, 0, 0, 0]
	le([1].concat(bus(1)).concat(bus(0.5)))
}

load! : Io(Model), Str, Audio.Mode => Try(Audio.Clip, Asset.Error)
load! = |io, name, mode| {
	audio = Audio.open!(io, buses(0))?
	f = Asset.open!(io, name)?
	clip = audio.load!(Asset.whole(f), mode)?
	Asset.close!(io, f)
	io.write!(|m| { ..m, clips: m.clips.append(clip) })
	Ok(clip)
}

play! : Str, Audio.Mode, F32 -> (Io(Model) => Try(Str, Asset.Error))
play! = |name, mode, pan| |io| {
	clip = load!(io, name, mode)?
	Audio.open!(io, buses(0))?.play!(clip, { pan, gain: 1 })
	Ok("${name} ${clip.ns.to_str()} ${clip.channels.to_str()}")
}

loop! : Str -> (Io(Model) => Try(Str, Asset.Error))
loop! = |name| |io| {
	clip = load!(io, name, Auto)?
	io.write!(|m| { ..m, game: { ..m.game, clip: clip.id, posted: 0xFFFF_FFFF } })
	Ok("loop ${clip.ns.to_str()} ${clip.channels.to_str()}")
}

end! : Io(Model) => Try(Str, Asset.Error)
end! = |io| {
	Audio.open!(io, buses(0))?.send!(stop_7)
	io.write!(|m| { ..m, game: { ..m.game, clip: 0 } })
	Ok("ended")
}

free! : Io(Model) => Try(Str, Asset.Error)
free! = |io| {
	audio = Audio.open!(io, buses(0))?
	clips = io.read!(|m| m.clips)
	for clip in clips {
		audio.free!(clip)
	}
	io.write!(|m| { ..m, clips: [], game: { ..m.game, clip: 0 } })
	Ok("freed ${clips.len().to_str()}")
}

other! : Io(Model) => Try(Str, Asset.Error)
other! = |io| {
	_ = Audio.open!(io, buses(1))?
	Ok("opened with other buses")
}

wrong! : Io(Model) => Try(Str, Asset.Error)
wrong! = |io| {
	_ = Audio.open!(io, [1, 2, 3])?
	Ok("opened with wrong buses")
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
		"main",
		[],
		[
			button("wrong", wrong!),
			button("ogg", play!("tone.ogg", Auto, 0)),
			button("mp3", play!("tone.mp3", Decode, 0)),
			button("wav", play!("tone.wav", Decode, 1)),
			button("streamed", play!("tone.wav", Stream, 0)),
			button("long", loop!("long.ogg")),
			button("music", play!("long.ogg", Auto, 1)),
			button("loop", loop!("tone.wav")),
			button("end", end!),
			button("free", free!),
			button("other", other!),
			button("cut", play!("cut.ogg", Auto, 0)),
			button("cutmp3", play!("cut.mp3", Auto, 0)),
			button("cutwav", play!("cut.wav", Auto, 0)),
			button("text", play!("text.txt", Auto, 0)),
			button("huge", play!("huge.wav", Decode, 0)),
			button("large", play!("large.wav", Decode, 0)),
			el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, log: m.game.audio })], [text("show")]),
			el("p", [attr("id", "log")], [text_of(|m| m.log)]),
		],
	)
