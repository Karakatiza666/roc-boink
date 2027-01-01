app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Controls
import core.Ctx
import core.Encoder
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# The ports of the host and the input block of a frame loop, with no GPU
# (tests/e2e/ports_web.mjs). Every turn posts one byte to the audio port, 0 on a vsync turn and 1
# on an arrival turn. A vsync turn also posts to the closed port 99, whose answer makes the
# arrival turn. The game keeps the controls of the first turn that has the key A down. `#show`
# writes what the game saw. tests/spec/specs/host_ports.scm reads `#other`, the mail that no
# closed port gave.
Game : {
	vsyncs : U64,
	arrivals : U64,
	refused : U64,
	other_mail : U64,
	kept : [Nothing, Kept({ controls : Controls, at : U64 })],
	a_down : Bool,
	audio : Str,
	list : List(U8),
}

Model : { game : Game, shown : Str, other : Str }

main = App.{ init!, view, game }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	game: { vsyncs: 0, arrivals: 0, refused: 0, other_mail: 0, kept: Nothing, a_down: Bool.False, audio: "", list: [] },
	shown: "",
	other: "",
}

game : Frame.Loop(Model)
game = Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)

audio_port : U32
audio_port = 0x80000001

closed_port : U32
closed_port = 99

step : Game, Frame.Input -> Game
step = |g, i| {
	a_down = i.controls.key_down(KeyA)
	kept = match g.kept {
		Nothing => if (a_down) Kept({ controls: i.controls, at: i.frame }) else Nothing
		Kept(_) => g.kept
	}
	mailed = i.mail.fold(g, |w, a| if (a.tag == closed_port and a.status == 12) { ..w, refused: w.refused + 1 } else { ..w, other_mail: w.other_mail + 1 })
	status = match i.audio.status {
		Off => "off"
		Locked => "locked"
		Running => "running"
	}
	audio = "${status} ${i.audio.epoch.to_str()} ${i.audio.clock_ns.to_str()} ${i.audio.latency_ns.to_str()}"
	e = Encoder.new({})
	match i.turn {
		Vsync => { ..mailed, kept, a_down, audio, vsyncs: g.vsyncs + 1, list: e.post(audio_port, 0, [0]).post(closed_port, 0, [0]).bytes() }
		Arrival(_) => { ..mailed, kept, a_down, audio, arrivals: g.arrivals + 1, list: e.post(audio_port, 0, [1]).bytes() }
	}
}

out : Game -> Frame.Out
out = |g| { commands: g.list, changed: 0, run: Continue, on_arrival: Bool.True }

yes : Bool -> Str
yes = |on| if (on) "yes" else "no"

line : Game -> Str
line = |g| {
	kept = match g.kept {
		Nothing => "none"
		Kept(k) => "${yes(k.controls.key_down(KeyA))} for ${(g.vsyncs - k.at).to_str()}"
	}
	"vsyncs ${g.vsyncs.to_str()} arrivals ${g.arrivals.to_str()} refused ${g.refused.to_str()} other ${g.other_mail.to_str()}; A ${yes(g.a_down)}; kept A ${kept}; audio ${g.audio}"
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("div", [attr("id", "keys"), attr("tabindex", "0")], [text("keys")]),
			el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: line(m.game), other: "other ${m.game.other_mail.to_str()}" })], [text("show")]),
			el("p", [attr("id", "shown")], [text_of(|m| m.shown)]),
			el("p", [attr("id", "other")], [text_of(|m| m.other)]),
		],
	)
