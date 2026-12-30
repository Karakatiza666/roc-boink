import core.Ctx
import core.Frame
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# `Wake` of `Frame.Out` (tests/spec/specs/frame_wake.scm): the loop refreshes the view once in 100 s,
# so a task that waits for the loop in `Io.when!` sees turn 8 only when that turn gives `Wake`. The task
# then sends a text to the loop, as a handler does.
Wakes :: [].{
	Game : { turns : U64, goes : Bool, heard : Str, at_once : Bool }

	Model : { game : Wakes.Game, woke : U64 }

	init : {} -> Wakes.Model
	init = |_| { game: { turns: 0, goes: False, heard: "", at_once: False }, woke: 0 }

	game : Frame.Loop(Wakes.Model)
	game = Frame.loop(
		{ surface: "", at: "game", labels: ["turns", "heard"], ui_every_ns: 100_000_000_000 },
		Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }),
		|g, input| {
			turns = if (g.goes) g.turns + 1 else 0
			heard = input.mail.told(g.heard, |_, said| said)
			{ ..g, turns, heard, at_once: turns == 8 or heard != g.heard }
		},
		|g| { commands: [], changed: 3, run: if (!g.goes) Idle else if (g.at_once) Wake else Continue, on_arrival: Bool.False },
	)

	view : View(Wakes.Model)
	view =
		el(
			"column",
			[],
			[
				el("button", [attr("id", "go"), on_click_with(go!)], [text("go")]),
				el("label", [attr("id", "woke")], [text_of(|m| "woke at ${m.woke.to_str()}")]),
				el("label", [attr("id", "heard")], [Html.scope("game", text_of(|m| "heard ${m.game.heard}."))]),
			],
		)
}

go! : Wakes.Model, Ctx(Wakes.Model) => Wakes.Model
go! = |m, ctx| {
	ctx.run!(
		|io| {
			turns = io.when!(|now| if (now.game.turns >= 8) Ok(now.game.turns) else Err(Early))?
			io.write!(|now| { ..now, woke: turns })
			Frame.tell!(ctx, "from the task")
			Ok({})
		},
	)
	{ ..m, game: { ..m.game, goes: True } }
}
