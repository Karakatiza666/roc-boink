import Yard
import input.Actions
import input.Bindings
import math.Camera
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import stage.Stage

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
	spec = { canvas: "yard", picture: { ..Stage.solid, clear: { r: 0.5, g: 0.7, b: 0.9, a: 1 } }, keys: Bindings.new([], []), game, start: |_| { steps: 0 }, show, models: Kit.draw_models }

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
		.light(Sun({ toward: { x: 0.5, y: 0.8, z: -0.45 }, colour: { x: 2.6, y: 2.4, z: 2.1 }, casts: True }))
		.light(Ambient({ up: { x: 0.45, y: 0.55, z: 0.7 }, down: { x: 0.2, y: 0.18, z: 0.15 } }))
		.level(Yard.built)
