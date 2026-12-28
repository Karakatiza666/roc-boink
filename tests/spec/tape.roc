app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import TapeStep
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# The tape spec app (tests/spec/specs/tape.scm): a frame loop with no GPU over tests/spec/TapeStep.roc.
# #show writes the state into the page.
Model : { game : TapeStep.World, shown : Str }

main = App.{ init!, view, game: Frame.loop({ surface: "board", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), TapeStep.step, TapeStep.out) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: TapeStep.init, shown: "" }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("id", "board"), attr("tabindex", "0"), attr("style", "width:200px;height:100px;display:block")], []),
			el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: "turns ${m.game.turns.to_str()} taps ${m.game.taps.to_str()}" })], [text("show")]),
			el("p", [attr("id", "shown")], [text_of(|m| m.shown)]),
		],
	)
