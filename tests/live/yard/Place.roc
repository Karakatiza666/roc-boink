import Shed
import Yard
import assets.Look
import cpu.Inline
import game.Bodies
import game.Body
import input.Actions
import input.Bindings
import live.Live
import math.Camera
import phys.Phys
import phys.Sim
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import save.Save
import scene.Level
import stage.Stage

## Crates that fall on the level Yard.rocl, for tests/live/live.mjs.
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

	W : { level : Level.Built(Yard.Kind), entered : Bool, sim : Sim(Inline), crates : Store(Crate), steps : U64 }

	spec : Kit.Spec(Place.W, Place.Act, Place.Ev, Place.Cue)
	spec = {
		canvas: "yard",
		picture: { ..Stage.solid, clear: { r: 0.5, g: 0.7, b: 0.9, a: 1 } },
		keys: Bindings.new([], []),
		game,
		start: |_| { ..world(Yard.built), entered: False },
		show,
		models: Kit.draw_models,
		no_gpu: Kit.run_without_gpu,
		live: Live.level({
			data: "Yard.rows",
			level: |w| w.level,
			start: |level, _| world(level),
			enter,
			things: [Live.things(crates, |c| c.row, |c, row| { ..c, row })],
			sections: |{}| [Save.store3("crates", 8, crates), Save.part("steps", |w| w.steps, |w, steps| Ok({ ..w, steps }))],
			rejoin: |{}| [],
		}),
	}

	## The state of the kit, the steps, and the place of each crate.
	status : Kit(Place.W, Place.Act, Place.Ev, Place.Cue) -> Str
	status = |k| {
		state =
			match k.status {
				Loading(_) => "loading"
				Ready => "ready"
				Failed(why) => "failed: ${why}"
			}
		w = Kit.world(k)
		tenth = |x| (x * 10).round_to_i64_try() ?? 0
		places = w.crates.fold([], |l, _, c| l.append("${tenth(c.body.at.x).to_str()},${tenth(c.body.at.y).to_str()}"))
		"${state} fault=${k.fault} steps=${w.steps.to_str()} crates=${Str.join_with(places, " ")}"
	}
}

Crate := { body : Body, spec : Phys.Spec, look : Look, row : U64 }.{
	encoder_for : _
	parser_for : _

	body : Crate -> Body
	body = |c| c.body

	with_body : Crate, Body -> Crate
	with_body = |c, b| { ..c, body: b }

	spec : Crate -> Phys.Spec
	spec = |c| c.spec

	pose3 : Crate -> Store.Pose3
	pose3 = |c| c.body.at

	alive : Crate -> Bool
	alive = |_| True

	look : Crate -> Look
	look = |c| c.look
}

# A world with the walls of the level and no crate.
world : Level.Built(Yard.Kind) -> Place.W
world = |level| {
	sim = Sim.start({ ..Phys.config(32), keep: 1 }, Inline.new([])) ?? crash "the CPU world refuses the config"
	{ level, entered: True, sim: level.add_plain(sim).0, crates: Store.with_capacity3(8), steps: 0 }
}

sim_of : Game.Lens(Place.W, Sim(Inline), b, c)
sim_of = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

crates : Game.Lens(Place.W, Store(Crate), b, c)
crates = |w, b, f| {
	(a, c) = f(w.crates, b)
	({ ..w, crates: a }, c)
}

game : Game.Spec(Place.W, Actions(Place.Act), Place.Ev, Place.Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 4,
	cues: { room: 4, window: 0 },
	stores: [Game.store3("crates", crates)],
	phases: Bodies.phases(
		sim_of,
		|g, _, _| g,
		[Bodies.pair("crates", crates, sim_of)],
		[
			Game.run("enter", |g, _| if (g.read(|w| w.entered)) g else g.read(|w| w.level).enter_all(g, enter).edit(|w| { ..w, entered: True })),
			Game.run("count", |g, _| g.edit(|w| { ..w, steps: w.steps + 1 })),
		],
	),
	huds: [Game.hud("steps", |w| w.steps // 6)],
	merge: Actions.merge,
}

enter : Game.World(Place.W, Place.Ev, Place.Cue), Level.Row(Yard.Kind), Level.Built(Yard.Kind) -> Game.World(Place.W, Place.Ev, Place.Cue)
enter = |g, row, _|
	match (row.kind, row.body, row.look) {
		(Kind(Crate), Body(spec), Show(look)) => g.spawn3(crates, { body: Body.new(row.at), spec, look, row: row.number })
		_ => g
	}

show : Place.W, Show -> Show
show = |w, s|
	s.eye(Deep(Camera.look_at({ x: -6, y: 11, z: -20 }, { x: 0, y: 0, z: 0 })))
		.light(Sun({ toward: { x: 0.5, y: 0.8, z: -0.45 }, colour: { x: 2.6, y: 2.4, z: 2.1 }, casts: True }))
		.light(Ambient({ up: { x: 0.45, y: 0.55, z: 0.7 }, down: { x: 0.2, y: 0.18, z: 0.15 } }))
		.level(w.level)
		.level(Shed.built)
		.models(w.crates)
