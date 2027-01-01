app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Controls
import core.Ctx
import core.Facts
import core.Frame
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# Devices and facts in the browser (tests/spec/specs/device_web.mjs). The game writes what core
# decodes of the input block; `#show` puts it on the page, `#read` asks for the facts and the key
# labels. Five buttons count their presses, for the menu focus of `Controls.port`.
Game : { pad : Str, touches : Str }

Model : { game : Game, shown : Str, host : Str, presses : Str }

main = App.{ init!, view, game }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: { pad: "", touches: "" }, shown: "", host: "", presses: "" }

game : Frame.Loop(Model)
game = Frame.loop({ surface: "pad", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)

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

step : Game, Frame.Input -> Game
step = |g, i| {
	c = i.controls
	if (i.turn != Vsync) {
		g
	} else {
		ids = c.fold_touches("", |s, t| if (t.began) "${s}${t.id.to_str()} " else s)
		{ pad: "${pad_text(c, 0)}; ${pad_text(c, 1)}; focused ${yes(c.focused())}", touches: if (ids == "") g.touches else ids }
	}
}

out : Game -> Frame.Out
out = |_| { commands: [], changed: 0, run: Continue, on_arrival: Bool.False }

read! : Io(Model) => Try({}, [Canceled])
read! = |io| {
	f = Facts.read!(io)
	labels = Controls.labels!(io)
	line = "cores ${yes(f.number(Cores) > 0)} pads ${yes(f.can(Pads))} touch-first ${yes(f.can(TouchFirst))} pointer-lock ${yes(f.can(PointerLock))} key-labels ${yes(f.can(KeyLabels))}|${labels}"
	io.write!(|m| { ..m, host: line })
	Ok({})
}

entry : Str -> View(Model)
entry = |id| el("button", [attr("id", id), on_click_with(|m, _| { ..m, presses: Str.concat(m.presses, id) })], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "pad"), attr("tabindex", "0"), attr("style", "position:absolute; left:100px; top:100px; width:640px; height:360px; display:block")], []),
			el("div", [attr("id", "virtual"), attr("data-control", "3"), attr("style", "position:absolute; left:0; top:480px; width:40px; height:40px")], [text("3")]),
			el("div", [attr("id", "other"), attr("data-control", "5"), attr("style", "position:absolute; left:60px; top:480px; width:40px; height:40px")], [text("5")]),
			el("div", [attr("style", "position:absolute; left:760px; top:0")], [
				el("div", [], [entry("b1"), entry("b2")]),
				el("div", [], [entry("b3"), entry("b4"), entry("b5")]),
				el("input", [attr("id", "field"), attr("aria-label", "field")], []),
			]),
			el("div", [attr("style", "position:absolute; left:0; top:540px")], [
				el("p", [attr("id", "pads")], [text_of(|m| m.shown)]),
				el("p", [attr("id", "host")], [text_of(|m| m.host)]),
				el("p", [attr("id", "presses")], [text_of(|m| m.presses)]),
			]),
			el("span", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: "${m.game.pad} [${m.game.touches}]" })], [text("show")]),
			el("span", [attr("id", "read"), on_click_with(|m, ctx| {
				ctx.run!(read!)
				m
			})], [text("read")]),
		],
	)
