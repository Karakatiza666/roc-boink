import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# The labeled refresh of the frame loop (tests/spec/specs/frame_write.scm and
# frame_write_stale.scm), with no GPU and no surface. The loop counts its turns; `slow` changes
# at every fourth turn and `items` gets one item at every tenth. `changed` names what a turn
# wrote; at most one refresh in 100 ms shows it. The loop starts `Idle`; #start counts again from
# zero and goes `Idle` at turn 10, #go goes on. #omit leaves the label of `slow` out, #silent
# every label (the stale holes a check host reports).
Frames :: [].{
	Game : { turns : U64, slow : U64, items : List(U64), mode : U8, stop_at : U64, changed : U64 }

	Model : { game : Frames.Game, menu : U64 }

	init : {} -> Frames.Model
	init = |_| { game: { turns: 0, slow: 0, items: [], mode: 0, stop_at: 0, changed: 0 }, menu: 0 }

	game : Frame.Loop(Frames.Model)
	game = Frame.loop(
		{ surface: "", at: "game", labels: ["turns", "slow", "items"], ui_every_ns: 100000000 },
		Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }),
		step,
		out,
	)

	view : View(Frames.Model)
	view =
		el(
			"column",
			[],
			[
				el("button", [attr("id", "menu"), on_click_with(|m, _| { ..m, menu: m.menu + 1 }).writes("menu")], [text("menu")]),
				el("button", [attr("id", "start"), on_click_with(|m, _| { ..m, game: { turns: 0, slow: 0, items: [], mode: 0, stop_at: 10, changed: 0 } })], [text("start")]),
				el("button", [attr("id", "go"), on_click_with(|m, _| { ..m, game: { ..m.game, stop_at: 100000 } })], [text("go")]),
				el("button", [attr("id", "omit"), on_click_with(|m, _| { ..m, game: { ..m.game, mode: 1 } })], [text("omit")]),
				el("button", [attr("id", "silent"), on_click_with(|m, _| { ..m, game: { ..m.game, mode: 2 } })], [text("silent")]),
				el("label", [attr("id", "turns")], [Html.scope("game.turns", text_of(|m| "turns ${m.game.turns.to_str()}"))]),
				el("label", [attr("id", "slow")], [Html.scope("game.slow", text_of(|m| "slow ${m.game.slow.to_str()}"))]),
				el("label", [attr("id", "count")], [Html.scope("menu", text_of(|m| "menu ${m.menu.to_str()}"))]),
				el(
					"column",
					[],
					[Html.scope("game.items", Html.each(Lens.new(|m| m.game.items, |m, f| { ..m, game: { ..m.game, items: f(m.game.items) } }), |n| n.to_str(), el("label", [attr("class", "item")], [text_of(|n| n.to_str())])))],
				),
			],
		)
}

step : Frames.Game, Frame.Input -> Frames.Game
step = |g, _input| {
	turns = g.turns + 1
	slow = turns // 4
	grew = turns % 10 == 0
	slow_bit = if (slow != g.slow and g.mode != 1) 2 else 0
	items_bit = if (grew) 4 else 0
	changed = if (g.mode == 2) 0 else 1 + slow_bit + items_bit
	{ ..g, turns, slow, items: if (grew) g.items.append(turns) else g.items, changed }
}

out : Frames.Game -> Frame.Out
out = |g| { commands: [], changed: g.changed, run: if (g.turns >= g.stop_at) Idle else Continue, on_arrival: Bool.False }
