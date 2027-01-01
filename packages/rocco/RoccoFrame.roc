import core.Encoder
import core.Frame
import core.Lens
import game.Loop
import phys.Phys
import rb.Game
import stage.Stage
import stream.Cells
import stream.Grid

## What a frame of Boink and a step of the engine share.
RoccoFrame :: [].{

	## What a frame lends to the phases of a game: `x` of `Game.Spec`. Its `cache` has the cells of
	## a streamed world, which a phase reads with `here`, and the answers of `read_buffer`, which
	## a physics world on the GPU takes with `Link.turn` and `Link.seal`.
	Lent : Loop.Lent(Encoder, Frame.Arrivals, { cells : Cells, readbacks : Frame.Arrivals })

	## `events`: those of the last turn, so that no turn makes a new list.
	lend : Encoder, Frame.Input, Cells, List(Phys.Event) -> RoccoFrame.Lent
	lend = |enc, i, cells, events| Loop.lend(enc, i.mail, i.turn, { cells, readbacks: i.readbacks }, events)

	## Whether the bytes of a cell have arrived, for `Zone.phase`.
	here : RoccoFrame.Lent, Grid.Cell -> Bool
	here = |x, cell| x.cache.cells.here(cell)

	## The answers of `read_buffer` of this turn.
	readbacks : RoccoFrame.Lent -> Frame.Arrivals
	readbacks = |x| x.cache.readbacks

	## The cells of a game that streams nothing.
	no_cells : {} -> Cells
	no_cells = |{}| cells_of(Cells.new({ dims: Flat, edge: 1, radii: [], keep: 1, capacity: 1, in_flight: 1, data_bytes: 0, solid_bytes: 0, lanes: [], only: All }))

	size : Frame.Input -> Stage.Size
	size = |i| { width: i.surface.width, height: i.surface.height, scale: i.surface.scale }

	## The loop of a game on the canvas `<canvas data-gpu="NAME">`. `at` is the path of the model
	## part that holds the `Game.State` in a field `game`.
	spec : Str, Str, Game.Spec(w, i, ev, c, x) -> Frame.Spec
	spec = |canvas, at, game| { surface: canvas, at, labels: Game.labels(game).map(|l| "game.${l}"), ui_every_ns: RoccoFrame.ui_every_ns }

	## The shortest time between two refreshes of the view that frames cause: 100 ms.
	ui_every_ns : U64
	ui_every_ns = 100000000

	## The engine lens `lens` as a lens of Boink, for a template or a control of a page. With the
	## lens `at_volume` of a `.rocl` file:
	##
	##     volume = RoccoFrame.lens(Settings.at_volume)
	##     louder = volume.modify(state, |v| v + 0.1)
	lens : Game.Lens(w, a, (a -> a), a) -> Lens(w, a)
	lens = |path| Lens.new(
		|w| path(w, |a| a, |a, _| (a, a)).1,
		|w, change| path(w, change, |a, f| (f(a), a)).0,
	)

	## The output of a turn. A held step asks for a turn as soon as an answer arrives.
	out : List(U8), Game.State(w, i, ev, c) -> Frame.Out
	out = |commands, game| { commands, changed: Game.changed(game), run: Continue, on_arrival: Game.held(game) }
}

# The lens of the path `arm.luff`, in the form that the reader of `.rocl` files writes.
at_luff : { slew : F32, arm : { luff : F32 } }, b, (F32, b -> (F32, c)) -> ({ slew : F32, arm : { luff : F32 } }, c)
at_luff = |s, b, f| {
	(a, c) = f(s.arm.luff, b)
	({ ..s, arm: { ..s.arm, luff: a } }, c)
}

expect {
	luff = RoccoFrame.lens(at_luff)
	state = { slew: 1, arm: { luff: 2 } }
	changed = luff.modify(state, |x| x + 3)
	luff.read(state) == 2 and changed.arm.luff == 5 and changed.slew == 1
}

cells_of : Try(Cells, [Refused(List(Str))]) -> Cells
cells_of = |made|
	match made {
		Ok(cells) => cells
		Err(Refused(why)) => crash Str.join_with(why, ", ")
	}
