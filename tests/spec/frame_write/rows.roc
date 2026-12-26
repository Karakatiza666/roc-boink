app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lazy
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# tests/spec/specs/frame_write_scroll.scm: a frame loop beside a lazy list. A scroll of the list
# mounts rows with no refresh, the one update that leaves the writes of the frames pending.
Game : { turns : U64, stop_at : U64 }

Model : { game : Game, rows : List(U64) }

main = App.{ init!, view, game }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { game: { turns: 0, stop_at: 0 }, rows: (0.U64..<100).iter().collect() }

game : Frame.Loop(Model)
game = Frame.loop(
	{ surface: "", at: "game", labels: ["turns"], ui_every_ns: 100000000 },
	Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }),
	step,
	out,
)

step : Game, Frame.Input -> Game
step = |g, _input| { ..g, turns: g.turns + 1 }

out : Game -> Frame.Out
out = |g| { commands: [], changed: 1, run: if (g.turns >= g.stop_at) Idle else Continue, on_arrival: Bool.False }

css : Str
css =
	\\body { margin: 0; }
	\\.box { height: 168px; width: 300px; overflow-y: auto; }
	\\.row { height: 24px; box-sizing: border-box; }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "start"), on_click_with(|m, _| { ..m, game: { turns: 0, stop_at: 10 } })], [text("start")]),
			el("p", [attr("id", "turns")], [Html.scope("game.turns", text_of(|m| "turns ${m.game.turns.to_str()}"))]),
			el(
				"div",
				[attr("id", "box"), attr("class", "box")],
				[Html.scope("rows", Html.each_lazy(Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }), |n| n.to_str(), Lazy.{ initial: 7, overscan: 0 }, el("div", [attr("class", "row")], [text_of(|n| "row ${n.to_str()}")])))],
			),
		],
	)
