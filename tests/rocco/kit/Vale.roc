import input.Actions
import input.Bindings
import math.Camera
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoMade
import rocco.Show
import samples.Samples
import stream.Cells
import stream.Grid
import stream.Lane
import stream.Zone
import terrain.Terrain

## A picture of a land from files: `Kit.land` without a host. The world has `n` cells, and those near
## the origin are loaded.
Vale :: [].{
	Act := [Look].{
		index : Act -> U64
		index = |_| 0
	}

	Ev : [Land(Zone.Change)]

	Cue := [Quiet].{
		index : Cue -> U64
		index = |_| 0
	}

	W : { zone : Zone, spots : List(Zone.Spot), side : I32 }

	spec : Kit.Spec(Vale.W, Vale.Act, Vale.Ev, Vale.Cue)
	spec = {
		canvas: "vale",
		scenery: Samples.game([]),
		keys: Bindings.new([("look", Look)], []),
		game,
		start: |_| Vale.start(1000),
		show,
		models: Kit.no_models,
		stream: { cells: conf, zone: |w| w.zone, from: Kit.land({ path: "vale/x.land", edge: 32, levels: 2 }), ground: Kit.ground(ground) },
	}

	start : U64 -> Vale.W
	start = |n| {
		zone: Zone.new({ edge: 32, radius: 40, keep: 16, delay: 1, per_step: 32, window: 16 }),
		spots: List.with_capacity(1).append({ x: 0, z: 0 }),
		side: if (n > 5000) 100 else 32,
	}

	## The same world on a fixed land of 512 m from two functions.
	made : Kit.Spec(Vale.W, Vale.Act, Vale.Ev, Vale.Cue)
	made = { ..Vale.spec, stream: Kit.made_land({ width: 512, depth: 512, height: |x, _| x / 100, material: |_, _| 0, materials: ground.materials }) }

	## The kit after the load task of the land.
	loaded : Kit(Vale.W, Vale.Act, Vale.Ev, Vale.Cue), Vale.W -> Kit(Vale.W, Vale.Act, Vale.Ev, Vale.Cue)
	loaded = |k, w| filled_kit(k, w, { ..conf, only: These(keys(w.side, 0, 0, [])) }, ground)

	## The kit of `made` when each tile is there.
	made_all : Kit(Vale.W, Vale.Act, Vale.Ev, Vale.Cue), Vale.W -> Kit(Vale.W, Vale.Act, Vale.Ev, Vale.Cue)
	made_all = |k, w| {
		land = { width: 512, depth: 512, height: |x, _| x / 100, material: |_, _| 0 }
		cells = RoccoMade.cells(land)
		filled_kit(k, w, { ..cells, only: These(RoccoMade.keys(land, cells.radii.len())) }, { ..ground, slots: cells.capacity })
	}
}

# The kit with all cells of `config` and with its terrain on the GPU.
filled_kit : Kit(Vale.W, Vale.Act, Vale.Ev, Vale.Cue), Vale.W, Cells.Config, Terrain.Config -> Kit(Vale.W, Vale.Act, Vale.Ev, Vale.Cue)
filled_kit = |k, w, config, terrain| {
	cells = match Cells.new(config) {
		Ok(c) => filled(c.restart(0).look({ x: 0, y: 0, z: 0 }, w.zone, 0))
		Err(Refused(_)) => crash "the cells of the vale"
	}
	gpu = { pipelines: [101, 102], buffers: [201, 202, 203], textures: [], samplers: [], groups: [301, 302] }
	{ ..k, extra: k.extra.edit(|e| { ..e, grounds: [Terrain.new(terrain).install(gpu, k.installed())] }), parts: k.parts.edit(|p| { ..p, cells }) }
}

conf : Cells.Config
conf = { dims: Flat, edge: 32, radii: [96], keep: 1, capacity: 64, in_flight: 16, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All }

ground : Terrain.Config
ground = { edge: 32, slots: 64, materials: [{ colour: 0xFF36_7650, rough: 0.95 }] }

keys : I32, I32, I32, List(U64) -> List(U64)
keys = |side, x, z, list|
	if z == side {
		list
	} else if x == side {
		keys(side, 0, z + 1, list)
	} else {
		keys(side, x + 1, z, list.append(Grid.key({ level: 0, x: x - side // 2, y: 0, z: z - side // 2 })))
	}

filled : Cells -> Cells
filled = |cells|
	match cells.next() {
		(after, Want({ cell, stamp, .. })) => filled(after.deliver(stamp, Lane.new(Terrain.scratch, flat).step(Lane.write_job([], { cell, seed: 0 })).1))
		(after, Nothing) => after
	}

flat : Lane.Maker(Terrain.Scratch)
flat = Terrain.tile({ edge: 32, height: |_, _, _| 0, material: |_, _, _, _| 0 })

game : Game.Spec(Vale.W, Actions(Vale.Act), Vale.Ev, Vale.Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 64,
	cues: { room: 4, window: 0 },
	stores: [],
	phases: [
		Zone.phase(
			"cells",
			|w, b, f| {
				(zone, c) = f(w.zone, b)
				({ ..w, zone }, c)
			},
			|w| w.zone,
			|w| w.spots,
			RoccoFrame.here,
			|change| Land(change),
		),
	],
	huds: [],
	merge: Actions.merge,
}

# The height of the ground carries the camera, and the ends of the world have none.
show : Vale.W, Show -> Show
show = |_, s| {
	height = match (s.height_at(1, 1), s.height_at(1000000, 0)) {
		(Ok(h), Err(Empty)) => h
		_ => crash "the ground of the vale"
	}
	s.eye(Deep(Camera.look_at({ x: 0, y: height + 9, z: -9 }, { x: 0, y: 0, z: 0 }))).terrain()
}
