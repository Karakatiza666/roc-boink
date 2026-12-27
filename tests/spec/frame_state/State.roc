import core.Encoder
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

## The state list spec (tests/spec/specs/frame_state.scm, perf-010 T5 and T6): a frame loop whose
## world keeps a list of 1000 numbers and sets one in place at each turn. Its command list has the
## contract word only (no GPU) and is kept in the world. After #hold the step also keeps a second
## holder of the list, so each turn copies its 8000 bytes: one large request, a new data pointer
## and two holders at the end of the turn. #show writes the turns into the page.
State :: [].{
	Game : { items : List(U64), alias : List(U64), turns : U64, hold : Bool, list : Encoder }

	Model : { game : State.Game, shown : Str }

	init : {} -> State.Model
	init = |_| { game: { items: List.repeat(0, 1000), alias: [], turns: 0, hold: Bool.False, list: Encoder.new({}) }, shown: "" }

	game : Frame.Loop(State.Model)
	game = Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)

	view : View(State.Model)
	view =
		el(
			"column",
			[],
			[
				el("button", [attr("id", "hold"), on_click_with(|m, _| { ..m, game: { ..m.game, hold: Bool.True } })], [text("hold")]),
				el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: if (m.game.turns > 0) "turned" else "no turn" })], [text("show")]),
				el("label", [attr("id", "shown")], [text_of(|m| m.shown)]),
			],
		)
}

step : State.Game, Frame.Input -> State.Game
step = |g, _input| {
	{ items, alias, turns, hold, list } = g
	i = turns % items.len()
	next = items.set(i, turns) ?? []
	{ items: next, alias: if (hold) next else alias, turns: turns + 1, hold, list: list.reset() }
}

out : State.Game -> Frame.Out
out = |g| { commands: g.list.bytes(), changed: 0, run: Continue, on_arrival: Bool.False }
