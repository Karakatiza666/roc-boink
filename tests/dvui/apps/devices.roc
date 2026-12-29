app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Controls
import core.Ctx
import core.Encoder
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# tests/dvui/window/devices.txt: gamepads, rumble and touches of the window host in core
# `Controls`, as tests/spec/specs/device_app.roc for the web.
Game : { pads : Str, touches : Str, shake : Bool, list : List(U8) }

Model : { game : Game, shown : Str }

main = App.{ init!, view, game: Frame.loop({ surface: "pad", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: { pads: "", touches: "", shake: Bool.False, list: [] }, shown: "" }

yes : Bool -> Str
yes = |on| if (on) "yes" else "no"

family : Controls.Family -> Str
family = |f|
	match f {
		Xbox => "xbox"
		PlayStation => "playstation"
		Nintendo => "nintendo"
		Steam => "steam"
		Other => "other"
	}

pad_text : Controls, U64 -> Str
pad_text = |c, i| {
	p = c.pad(i)
	"${yes(p.connected)} ${family(p.family)} ${p.generation.to_str()} ${yes(p.rumble)}"
}

# A rumble of gamepad 0: the low motor at a half, the high one full, for 200 ms.
rumble : {} -> List(U8)
rumble = |{}| {
	words = [1.U32, 0x0005_0001, 0, F32.to_bits(0.5), F32.to_bits(1), 200]
	Encoder.new({}).post(Controls.port, 0, words.fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [])).bytes()
}

step : Game, Frame.Input -> Game
step = |g, i| {
	c = i.controls
	if (i.turn != Vsync) {
		{ ..g, list: [] }
	} else {
		ids = c.fold_touches("", |s, t| if (t.began) "${s}${t.id.to_str()} " else s)
		{
			pads: "${pad_text(c, 0)}; ${pad_text(c, 1)}; ${pad_text(c, 2)}",
			touches: if (ids == "") g.touches else ids,
			shake: Bool.False,
			list: if (g.shake) rumble({}) else [],
		}
	}
}

out : Game -> Frame.Out
out = |g| { commands: g.list, changed: 0, run: Continue, on_arrival: Bool.False }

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
					el("canvas", [attr("id", "pad"), attr("data-gpu", "pad"), attr("width", "400"), attr("height", "200")], []),
					el("button", [attr("id", "shake"), on_click_with(|m, _| { ..m, game: { ..m.game, shake: Bool.True } })], [text("shake")]),
					el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: "${m.game.pads} [${m.game.touches}]" })], [text("show")]),
					el("label", [attr("id", "shown")], [text_of(|m| m.shown)]),
				],
			),
		],
	)
