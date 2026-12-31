import Field
import Land
import areas.Areas
import areas.Heights
import debug.Survey
import devmode.DevMode
import game.Overhead
import input.Actions
import input.Bindings
import live.Live
import math.Camera
import navgrid.Grid
import navmesh.Ground
import navmesh.Mesh
import navmesh.Ways
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import scene.Ref
import save.Save
import stage.Stage
import terrain.Water
import text.Book

## A walker on the map of Field.rocl, which the game takes while it runs, for tests/live/field.mjs.
Walk :: [].{
	Act := [NoAct].{
		index : Act -> U64
		index = |_| 0
	}

	W : {
		map : Areas.Built(Land),
		grid : Grid,
		ground : Ground,
		# The bytes of the picture of the ground, the boxes in which it changed last and how often it changed.
		picture : Areas.Layer,
		boxes : List(Live.Part),
		version : U64,
		# The heights that the areas give the ground, the boxes in which they changed last and how often they changed.
		heights : Heights,
		risen : List(Live.Part),
		rises : U64,
		waters : List(Water.Body),
		# Whether the map came in this frame, and what is still of an old one. See `caught_up`.
		is_new : Bool,
		has_old_heights : Bool,
		unpainted : List(Live.Part),
		cells : { areas : List(Live.Part), water : List(Live.Part), renews : Bool },
		mesh : [Fits, Old, Making(Ground.Work(Land))],
		spot : Ground.Spot,
		at : Ground.Point,
		east : Bool,
		steps : U64,
		survey : Survey,
	}

	spec : Kit.Spec(Walk.W, Walk.Act, {}, [Nothing])
	spec = {
		canvas: "field",
		picture: { ..Stage.solid, clear: { r: 0.5, g: 0.7, b: 0.9, a: 1 } },
		keys: Bindings.new([], []),
		game,
		start: |_| start,
		show,
		models: Kit.no_models,
		words: Book.tiny,
		view,
		no_gpu: Kit.run_without_gpu,
		stream: Kit.made_land({
			width: 512,
			depth: 512,
			height: |x, z| start.heights.at(flat, x, z),
			material: |_, _| 0,
			materials: [{ colour: 0xFF30_6050, rough: 0.9 }],
			ground: Kit.painted_ground(start.picture),
			water: Kit.water,
		}),
		live: Live.tables({
			tables: [Live.areas("Field.rows", |w| w.map, taken)],
			sections: |{}| [Save.part("steps", |w| w.steps, |w, steps| Ok({ ..w, steps }))],
			rejoin: |{}| [],
		}),
	}

	## The state of the kit and what the parts of the game know of the map. `rest` is `yes` when no part of the map and no
	## tile of the heights is still of an old one. The tiles of the picture come in the next 16 frames at most
	## (`Terrain.paint_budget`). `fine` is the number of tiles of the finest level in the picture.
	status : Kit(Walk.W, Walk.Act, {}, [Nothing]) -> Str
	status = |k| {
		state =
			match k.status {
				Loading(_) => "loading"
				Ready => "ready"
				Failed(why) => "failed: ${why}"
			}
		w = Kit.world(k)
		point = |x, z| {
			spot = w.ground.spot(Ground.nowhere, { x, z })
			"${Land.pace(w.map.at({ x, z })).to_str()}/${((w.grid.pace({ x, z }, 0) * 100).round_to_i64_try() ?? 0).to_str()}/${w.ground.percent(spot, 0).to_str()}"
		}
		"${state} fault=${k.fault} steps=${w.steps.to_str()} x=${((w.at.x * 10).round_to_i64_try() ?? 0).to_str()} middle=${point(256, 256)} west=${point(220, 256)} house=${point(300, 256)} pond=${bed(w, 332, 220)} bank=${bed(w, 303, 220)} rest=${if (rests(k)) "yes" else "no"} fine=${fine_tiles(k).to_str()} said=${Str.join_with(w.survey.said(), " | ")}"
	}
}

fine_tiles : Kit(Walk.W, Walk.Act, {}, [Nothing]) -> U64
fine_tiles = |k| k.parts.get().cells.fold_shown(0, |n, cell, _| if (cell.level == 0) n + 1 else n)

rests : Kit(Walk.W, Walk.Act, {}, [Nothing]) -> Bool
rests = |k| {
	w = Kit.world(k)
	fits = match w.mesh {
		Fits => True
		_ => False
	}
	fits and !w.is_new and !w.has_old_heights and w.unpainted.is_empty() and w.cells.areas.is_empty() and w.cells.water.is_empty() and !w.cells.renews and !k.parts.get().cells.has_next()
}

flat : F32, F32 -> F32
flat = |_, _| 0

# The depth of the water at a point in cm, and the percent of the pace there in the grid, 0 for no way.
bed : Walk.W, F32, F32 -> Str
bed = |w, x, z| {
	pace = if (w.grid.cost({ x, z }) == 255) 0 else w.grid.pace({ x, z }, 0) * 100
	"${((depth(w.waters, w.heights, x, z) * 100).round_to_i64_try() ?? 0).to_str()}/${(pace.round_to_i64_try() ?? 0).to_str()}"
}

depth : List(Water.Body), Heights, F32, F32 -> F32
depth = |waters, heights, x, z| Water.depth_at(waters, x, z, heights.at(flat, x, z))

# A walker goes through water of less than 1 m, slowly.
wet : List(Water.Body), Heights -> (Grid.Point -> U32)
wet = |waters, heights| |p| {
	deep = depth(waters, heights, p.x, p.z)
	if (deep <= 0) 0 else if (deep < 1) 1 else 2
}

# Still water around the area `pond`, wherever the author moves it.
waters_of : Areas.Built(Land) -> List(Water.Body)
waters_of = |map|
	match map.find(Ref.of("pond")) {
		Ok(number) => map.place(number).map_ok(|at| [{ level: Land.level, area: Water.around(at, 1), look: { ..Water.lake, foam: 0, wave: 0 } }]) ?? []
		Err(_) => []
	}

start : Walk.W
start = started(Field.built)

started : Areas.Built(Land) -> Walk.W
started = |map| {
	map,
	grid: Grid.square({ width: 256, height: 256, cell: 2, x: 0, z: 0 })
		.layer("areas", Land.all.map(|k| [if (k == Water) 100 else Land.pace(k)]), |p| map.at(p).index())
		.layer("water", [[100], [40], [0]], wet(waters_of(map), map.heights())),
	# A house of 8 m beside the wood.
	ground: ground_of(map).build({ corners: [{ x: 296, z: 252 }, { x: 304, z: 252 }, { x: 304, z: 260 }, { x: 296, z: 260 }], kind: 0 }).0,
	picture: map.picture({ look: Land.look }),
	boxes: [],
	version: 0,
	heights: map.heights(),
	risen: [],
	rises: 0,
	waters: waters_of(map),
	is_new: False,
	has_old_heights: False,
	unpainted: [],
	cells: { areas: [], water: [], renews: False },
	mesh: Fits,
	spot: Ground.nowhere,
	at: { x: 150, z: 298 },
	east: True,
	steps: 0,
	survey: Survey.new({}),
}

ground_of : Areas.Built(Land) -> Ground
ground_of = |map| Ground.new(Mesh.new(map.outlines(0.1), fine), walkers)

fine : { side : F32, least : F32 }
fine = { side: 20, least: 2.5 }

walkers : { radii : List(F32), paces : (Land -> List(U32)), houses : List(List(U32)) }
walkers = { radii: [0.3], paces: |k| [Land.pace(k)], houses: [[0]] }

# The world on another map. All that takes longer comes in the next frames (`caught_up`).
taken : Walk.W, Areas.Built(Land), List(Live.Part) -> Try(Walk.W, Str)
taken = |w, map, boxes| {
	next = { ..w, map, is_new: True, has_old_heights: True }
	# With other heights only, the picture and the triangles stay.
	Ok(if (boxes.is_empty()) next else { ..next, unpainted: w.unpainted.concat(boxes), cells: { ..w.cells, areas: w.cells.areas.concat(boxes) }, mesh: Old })
}

# One part of the work after another map, in each frame, so that no frame is long: the picture, the heights,
# the cells in the boxes, their costs, and then the triangles in many parts. The walker goes on the old ones until then. A
# newer map begins the triangles again.
caught_up : Walk.W -> Walk.W
caught_up = |w|
	if w.is_new {
		{ ..w, is_new: False }
	} else if !w.unpainted.is_empty() {
		{ ..w, picture: w.map.picture({ look: Land.look }), boxes: w.unpainted, unpainted: [], version: w.version + 1 }
	} else if w.has_old_heights {
		heights = w.map.heights()
		risen = w.heights.changed(heights)
		next = { ..w, has_old_heights: False, heights, waters: waters_of(w.map), cells: { ..w.cells, water: w.cells.water.concat(risen) } }
		if (risen.is_empty()) next else { ..next, risen, rises: w.rises + 1 }
	} else if !w.cells.areas.is_empty() or !w.cells.water.is_empty() {
		grid = w.grid.relayer("areas", w.cells.areas, |p| w.map.at(p).index()).relayer("water", w.cells.water, wet(w.waters, w.heights))
		{ ..w, grid, cells: { areas: [], water: [], renews: True } }
	} else if w.cells.renews {
		{ ..w, grid: w.grid.renew(), cells: { ..w.cells, renews: False } }
	} else {
		match w.mesh {
			Fits => w
			Old => { ..w, mesh: Making(Ground.begin(w.map.outlines(0.1), fine, walkers)) }
			Making(work) =>
				match Ground.go(work, w.ground, |g| g, 2000) {
					Making(next) => { ..w, mesh: Making(next) }
					Made(ground) => { ..w, mesh: Fits, ground, spot: Ground.nowhere }
				}
		}
	}

game : Game.Spec(Walk.W, Actions(Walk.Act), {}, [Nothing], RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 1,
	cues: { room: 1, window: 0 },
	stores: [],
	phases: [Game.run("walk", |g, c| g.edit(|w| walked(w, c.dt)))],
	huds: [Game.hud("steps", |w| w.steps // 6)],
	merge: Actions.merge,
}

over : Overhead
over = Overhead.new({ ..Overhead.config, far: 400, pitch: 1.4 }, { x: 256, z: 256 }, 160)

survey : Survey.Source(Walk.W)
survey = {
	layers: |w, at| w.ground.explain(w.ground.spot(Ground.nowhere, at), at, 0),
	pace: |w, at| w.ground.pace(w.ground.spot(Ground.nowhere, at), at, 0),
	name: |w, at, layer, kind| if (layer == "areas") (
		match w.map.at(at) {
			Meadow => "meadow"
			Road => "road"
			Wood => "wood"
			Water => "water"
		}
	) else kind.to_str(),
	faces: |w| w.ground.triangles(0).map(|t| { points: [t.a, t.b, t.c], percent: t.percent }),
	way: |w, from, to| Ways.path(w.ground, { from, goal: to, class: 0 }).map_ok(|p| p.points) ?? [],
}

walked : Walk.W, F32 -> Walk.W
walked = |w, dt| {
	spot = w.ground.spot(w.spot, w.at)
	far = 10 * dt * w.ground.pace(spot, w.at, 0) * (if (w.east) 1 else -1)
	next = w.ground.step(spot, w.at, { x: w.at.x + far, z: w.at.z }, 0)
	east = if (next.at.x > 350) False else if (next.at.x < 150) True else w.east
	{ ..w, spot: next.spot, at: next.at, east, steps: w.steps + 1 }
}

# The view of the author: the ground under the pointer, and a way between two clicks.
view : Walk.W, Actions(Walk.Act), Kit.Eye -> Walk.W
view = |old, _, eye| {
	w = caught_up(old)
	match DevMode.only(|{}| looked(w, eye)) {
		On(next) => next
		Off => w
	}
}

looked : Walk.W, Kit.Eye -> Walk.W
looked = |w, { frame, .. }| {
	size = { width: frame.surface.width, height: frame.surface.height, scale: frame.surface.scale }
	p = frame.controls.pointer()
	at = if (frame.controls.pointer_over()) (
		match over.ground({ x: p.x * size.scale, y: p.y * size.scale }, size, |_, _| 0) {
			Ground(on) => At({ x: on.x, z: on.z })
			Sky => Nowhere
		}
	) else Nowhere
	marked = match at {
		At(on) if frame.controls.button_pressed(Primary) => w.survey.mark(on)
		_ => w.survey
	}
	{ ..w, survey: marked.with_faces(True).look(survey, w, at, 40) }
}

show : Walk.W, Show -> Show
show = |w, s| {
	seen = s.eye(Deep(over.camera()))
		.light(Sun({ toward: { x: 0.3, y: 0.9, z: -0.2 }, colour: { x: 2.4, y: 2.4, z: 2.4 }, casts: False }))
		.light(Ambient({ up: { x: 0.5, y: 0.5, z: 0.5 }, down: { x: 0.2, y: 0.2, z: 0.2 } }))
	written = seen.repaint_ground_in(w.version, w.boxes, 0, w.picture.data)
	drawn = written.remake_ground(w.rises, w.risen, |x, z| w.heights.at(flat, x, z)).painted_terrain().water(w.waters, 0)
	match DevMode.only(|{}| author(drawn, w)) {
		On(next) => next
		Off => drawn
	}
}

author : Show, Walk.W -> Show
author = |s, w| {
	size = s.size()
	pixel = |p| match Camera.project(over.camera(), { x: p.x, y: 0, z: p.z }, { width: size.width.to_f32(), height: size.height.to_f32() }) {
		Screen(at) => Ok({ x: at.x / size.scale, y: at.y / size.scale })
		Behind => Err(Behind)
	}
	s.hud(w.survey, |pen, shown| shown.paint(pen, Book.ink(Book.tiny, "tiny"), pixel))
}
