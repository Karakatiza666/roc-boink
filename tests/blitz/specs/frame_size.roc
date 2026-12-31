app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text_of]

# tests/blitz/specs/frame_size.scm: a frame loop that answers `Idle` at each turn, on a canvas
# half as wide as the window. It uses no GPU. The label shows its turns and the size of the last.
Game : { turns : U64, width : U32, height : U32 }

Model : { game : Game }

main = App.{ init!, view, game: Frame.loop({ surface: "pic", at: "game", labels: ["all"], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: { turns: 0, width: 0, height: 0 } }

step : Game, Frame.Input -> Game
step = |g, input| { turns: g.turns + 1, width: input.surface.width, height: input.surface.height }

out : Game -> Frame.Out
out = |_| { commands: [], changed: 1, run: Idle, on_arrival: Bool.False }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("canvas", [attr("data-gpu", "pic"), attr("style", "display: block; width: 50vw; height: 40px")], []),
			el("p", [attr("id", "shown")], [Html.scope("game", text_of(|m| "turns ${m.game.turns.to_str()} size ${m.game.width.to_str()}x${m.game.height.to_str()}"))]),
		],
	)
