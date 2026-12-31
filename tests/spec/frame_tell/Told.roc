import core.Cmd
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# Texts of the page in the input of a turn (tests/spec/specs/frame_tell.scm). The loop is `Idle`
# after each turn, so a turn runs only when the host wakes it for a text.
Told :: [].{
	Game : { turns : U64, heard : List(Str) }

	Model : { game : Told.Game }

	init : {} -> Told.Model
	init = |_| { game: { turns: 0, heard: [] } }

	game : Frame.Loop(Told.Model)
	game = Frame.loop(
		{ surface: "", at: "game", labels: ["heard"], ui_every_ns: 0 },
		Lens.new(|m| m.game, |m, f| { game: f(m.game) }),
		|g, input| { turns: g.turns + 1, heard: input.mail.told(g.heard, |all, said| all.append(said)) },
		|_| { commands: [], changed: 1, run: Idle, on_arrival: Bool.False },
	)

	view : View(Told.Model)
	view =
		el(
			"column",
			[],
			[
				el("button", [attr("id", "one"), on_click_with(tell(["left"]))], [text("one")]),
				el("button", [attr("id", "two"), on_click_with(tell(["", "é b"]))], [text("two")]),
				el("label", [attr("id", "heard")], [Html.scope("game", text_of(|m| "heard ${Str.join_with(m.game.heard, "|")}."))]),
			],
		)
}

# Sends each text to the game and leaves the model as it is.
tell : List(Str) -> (Told.Model, Ctx(Told.Model) => Told.Model)
tell = |texts| |m, ctx| {
	for said in texts {
		Frame.tell!(ctx, said)
	}
	m
}

# An effect of a component sends a text with a `Cmd`.
from_effect! : Cmd => {}
from_effect! = |c| Frame.tell!(c, "left")
