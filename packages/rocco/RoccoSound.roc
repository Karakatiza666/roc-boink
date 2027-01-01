import core.Frame
import rb.Game
import sound.Speakers

## The clock of the sounds of a frame.
RoccoSound :: [].{

	## `step_ns`: that of the spec of the game.
	clock : Frame.Input, Game.State(w, i, ev, c), U64 -> Speakers.Clock
	clock = |i, game, step_ns| {
		now_ns: i.now_ns,
		audio_ns: i.audio.clock_ns,
		epoch: i.audio.epoch,
		running: i.audio.status == Running,
		tick: Game.tick(game),
		alpha: Game.alpha(game),
		step_ns,
	}
}
