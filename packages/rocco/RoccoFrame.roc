import core.Encoder
import core.Frame
import rb.Game

## The frame loop of a game on `core.Frame`: the spec of `Frame.loop`, the labels of a game's
## spec, and the output of a turn.
##
## ```roc
## frame_spec = RoccoFrame.spec("board", "play", RoccoFrame.game_labels(spec))
## out = |play| RoccoFrame.out(play.draw.commands(), Game.changed(play.game), Bool.False)
## ```
RoccoFrame :: [].{

	## The shortest time between two refreshes of the view that `spec` sets: 250 ms.
	ui_every_ns : U64
	ui_every_ns = 250000000

	## The `Frame.Spec` of a loop on the surface `surface` over the model part `at`, with the
	## view refreshed at most each `ui_every_ns`.
	spec : Str, Str, List(Str) -> Frame.Spec
	spec = |surface, at, labels| { surface, at, labels, ui_every_ns: 250000000 }

	## The labels of a part that holds the `Game.State` in a field `game`.
	game_labels : Game.Spec(w, i) -> List(Str)
	game_labels = |s| Game.labels(s).map(|l| "game.${l}")

	## The labels of a part that holds the physics loop (`game.Loop.State`) in a field `loop`.
	loop_labels : Game.Spec(w, i) -> List(Str)
	loop_labels = |s| Game.labels(s).map(|l| "loop.game.${l}")

	## The output of a turn: the command list, the bits of the labels that changed, and whether
	## an `Arrival` turn is wanted (`Loop.State.held`; `False` for a loop with no service and no
	## read). The loop always goes on.
	out : List(U8), U64, Bool -> Frame.Out
	out = |list, changed, on_arrival| { commands: list, changed, run: Continue, on_arrival }

	## Copy the commands of a draw value (`Solid`, `Draw`) into the frame's own command list,
	## after what is already in it. The contract word of the value's list is left out.
	commands : Encoder, d -> Encoder where [d.commands : d -> List(U8)]
	commands = |enc, d| enc.padded(d.commands().drop_first(4))
}

# A draw value of `n` bytes: the contract word, then `n` bytes.
Draws := { bytes : List(U8) }.{
	commands : Draws -> List(U8)
	commands = |d| d.bytes
}

expect RoccoFrame.spec("board", "play", ["a"]) == { surface: "board", at: "play", labels: ["a"], ui_every_ns: 250000000 }

expect RoccoFrame.ui_every_ns == RoccoFrame.spec("", "", []).ui_every_ns

expect RoccoFrame.out([1, 2], 5, Bool.False) == { commands: [1, 2], changed: 5, run: Continue, on_arrival: Bool.False }

expect RoccoFrame.out([], 0, Bool.True).on_arrival

expect RoccoFrame.commands(Encoder.new({}), Draws.{ bytes: [1, 0, 0, 0, 9, 8, 7, 6] }).bytes() == [1, 0, 0, 0, 9, 8, 7, 6]

# Two values after each other: each loses its own contract word.
expect {
	d = Draws.{ bytes: [1, 0, 0, 0, 5, 0, 0, 0] }
	RoccoFrame.commands(RoccoFrame.commands(Encoder.new({}), d), d).bytes() == [1, 0, 0, 0, 5, 0, 0, 0, 5, 0, 0, 0]
}

labelled : Game.Spec({ n : U64 }, {})
labelled = {
	step_ns: 1,
	max_steps: 1,
	stores: [],
	systems: [],
	huds: [Game.hud("n", |w| w.n)],
	react: |w, _| w,
	merge: |_, _| {},
}

expect RoccoFrame.game_labels(labelled) == ["game.user.n"]

expect RoccoFrame.loop_labels(labelled) == ["loop.game.user.n"]
