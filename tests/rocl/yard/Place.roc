import Scenery
import Yard
import input.Actions
import input.Bindings
import math.Camera
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show

## The level Yard.rocl with a camera that stands still.
Place :: [].{
	Act := [NoAct].{
		index : Act -> U64
		index = |_| 0
	}

	Ev : [NoEvent]

	Cue := [NoCue].{
		index : Cue -> U64
		index = |_| 0
	}

	W : { steps : U64 }

	spec : Kit.Spec(Place.W, Place.Act, Place.Ev, Place.Cue)
	spec = { canvas: "yard", scenery: Scenery.game, keys: Bindings.new([], []), game, start: |_| { steps: 0 }, show, models: Kit.draw_models }

	status : Kit(w, a, ev, c) -> Str
	status = |k|
		match k.status {
			Loading(_) => "loading"
			Ready => if (k.fault != "") k.fault else "ready"
			Failed(why) => "failed: ${why}"
		}
}

game : Game.Spec(Place.W, Actions(Place.Act), Place.Ev, Place.Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 4,
	cues: { room: 4, window: 0 },
	stores: [],
	phases: [Game.run("count", |g, _| g.edit(|w| { steps: w.steps + 1 }))],
	huds: [],
	merge: Actions.merge,
}

show : Place.W, Show -> Show
show = |_, s|
	s.eye(Deep(Camera.look_at({ x: -6, y: 11, z: -20 }, { x: 0, y: 0, z: 0 })))
		.scenery(Scenery.day)
		.level(Yard.built)
