app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import TapeStep
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text_of]

# The loop of tape.roc in a window: tests/spec/tape_hosts.sh plays the tape of the browser on it.
Model : { game : TapeStep.World }

main = App.{ init!, view, game: Frame.loop({ surface: "board", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), TapeStep.step, TapeStep.out) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: TapeStep.init }

view : View(Model)
view =
	el(
		"window",
		[attr("title", "Tape"), attr("size", "300 200")],
		[
			el("canvas", [attr("data-gpu", "board"), attr("id", "board"), attr("css", "width: 200px; height: 100px")], []),
			el("label", [attr("id", "shown")], [text_of(|m| "turns ${m.game.turns.to_str()} taps ${m.game.taps.to_str()}")]),
		],
	)
