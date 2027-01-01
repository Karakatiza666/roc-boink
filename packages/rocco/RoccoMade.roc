import stage.Stage
import stream.Cells
import stream.Grid
import stream.Lane
import stream.Zone
import terrain.Terrain
import Extra
import RoccoLand

## A land of a fixed size that two functions of the game describe: what `Kit.made_land` is made of. The
## turn itself makes the tiles, a few in each, so the app needs no worker service.
RoccoMade :: [].{

	## `width` and `depth` in metres, from the corner (0, 0).
	Land : { width : F32, depth : F32, height : (F32, F32 -> F32), material : (F32, F32 -> U8) }

	## The edge of a tile of level 0. A tile has 32 samples in a row, so a sample is a metre from the next.
	edge : F32
	edge = 32

	## The cache for all tiles of the land. The radii double until the last level reaches from one corner to
	## the other, so the whole land is in the picture from any place.
	cells : RoccoMade.Land -> Cells.Config
	cells = |{ width, depth, .. }| {
		radii = radii_to((width * width + depth * depth).sqrt(), [5 * RoccoMade.edge])
		{ dims: Flat, edge: RoccoMade.edge, radii, keep: 1, capacity: tiles_of_level * radii.len().to_u32_wrap(), in_flight: tiles_of_turn, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All }
	}

	## The keys of the cells that lie in the land, sorted.
	keys : RoccoMade.Land, U64 -> List(U64)
	keys = |{ width, depth, .. }, levels| {
		var $keys = []
		var $level = 0.U64
		while $level < levels {
			size = RoccoMade.edge * Grid.pow2($level.to_u32_wrap()).to_f32()
			(across, down) = (count(width, size), count(depth, size))
			var $i = 0.U32
			while $i < across * down {
				$keys = $keys.append(Grid.key({ x: ($i % across).to_i32_wrap(), y: 0, z: ($i // across).to_i32_wrap(), level: $level.to_u32_wrap() }))
				$i = $i + 1
			}
			$level = $level + 1
		}
		$keys
	}

	## No step reads a cell: the game has the function `height`.
	zone : Zone
	zone = Zone.new({ edge: RoccoMade.edge, radius: 1, keep: 0, delay: 1, per_step: 1, window: 1 })

	## The tiles of this turn, coarse ones first and near ones first.
	take : RoccoMade.Land, RoccoLand.State, Cells, Extra, Stage -> (RoccoLand.State, Cells, Stage)
	take = |land, state, cells0, extra, stage0| {
		(cells1, stage1) = made(land, cells0, extra, stage0, if (is_whole(cells0)) 1 else tiles_of_turn)
		(state, cells1, stage1)
	}
}

# At most this many tiles of one level are within its radius of 5 tiles, for any place of the camera
# (`Cells.new` tests it), with some room.
tiles_of_level : U32
tiles_of_level = 144

# The most tiles in a turn. A tile calls `height` 1,369 times and `material` 1,089 times: 0.3 ms of wasm on a
# desktop for the land of examples/banners.
tiles_of_turn : U32
tiles_of_turn = 4

# Whether the land is in the picture, so `next` gives only tiles with other heights. An old tile stays until its new one
# is there, so one in a turn is enough, and no frame gets long in the slow build of `boink dev`.
is_whole : Cells -> Bool
is_whole = |cells| {
	progress = cells.progress()
	progress.here == progress.wanted
}

radii_to : F32, List(F32) -> List(F32)
radii_to = |far, radii| {
	last = radii.last() ?? far
	if (last >= far or radii.len() >= 12) radii else radii_to(far, radii.append(2 * last))
}

count : F32, F32 -> U32
count = |length, size| ((length / size).ceiling_to_u32_try() ?? 1).max(1)

made : RoccoMade.Land, Cells, Extra, Stage, U32 -> (Cells, Stage)
made = |land, cells, extra, stage, left| {
	height = match extra.get().grounds.first() {
		Ok(terrain) => terrain.height_or(land.height)
		Err(_) => land.height
	}
	filled(land, height, cells, extra, stage, left)
}

filled : RoccoMade.Land, (F32, F32 -> F32), Cells, Extra, Stage, U32 -> (Cells, Stage)
filled = |land, height, cells, extra, stage, left|
	if left == 0 {
		(cells, stage)
	} else {
		match cells.next() {
			(asked, Want({ cell, slot, stamp })) => {
				tile = Terrain.tile({ edge: RoccoMade.edge, height: |_, i, k| height(i.to_f32(), k.to_f32()), material: |_, i, k, _| (land.material)(i.to_f32(), k.to_f32()) })
				(_, bytes) = Lane.new(Terrain.scratch, tile).step(Lane.write_job([], { cell, seed: 0 }))
				uploaded = match extra.get().grounds.first() {
					Ok(terrain) => terrain.upload_answer(stage, slot, bytes)
					Err(_) => stage
				}
				filled(land, height, asked.deliver(stamp, bytes), extra, uploaded, left - 1)
			}
			(same, Nothing) => (same, stage)
		}
	}

# ---- Tests

hill : RoccoMade.Land
hill = { width: 512, depth: 400, height: |x, z| x + 2 * z, material: |x, _| if (x > 100) 1 else 0 }

# The cache takes the config of a small, a long and a large land. 512 m by 400 m have 16 by 13 tiles, then 8
# by 7, 4 by 4 and 2 by 2.
expect {
	configs = [(20, 20), (512, 400), (3000, 40), (4096, 4096)].map(|(width, depth)| RoccoMade.cells({ ..hill, width, depth }))
	keys = RoccoMade.keys(hill, 4)
	sorted = keys.fold({ last: 0.U64, good: True }, |s, key| { last: key, good: s.good and key > s.last }).good
	configs.map(|c| c.radii.len()) == [1, 4, 6, 7] and configs.all(|c| Cells.new(c).is_ok()) and keys.len() == 16 * 13 + 8 * 7 + 4 * 4 + 2 * 2 and sorted
}

# Four tiles come in a turn until the whole land is here, and nothing is asked for past its border. A height
# is that of the function.
expect {
	conf = RoccoMade.cells(hill)
	(at, stage, zone) = ({ x: 200, y: 0, z: 200 }, Stage.new(Stage.flat).turn(), RoccoMade.zone)
	turn = |cells, n| RoccoMade.take(hill, RoccoLand.none, cells.look(at, zone, n * 16666667), Extra.none, stage).1
	match Cells.new({ ..conf, only: These(RoccoMade.keys(hill, conf.radii.len())) }) {
		Ok(empty) => {
			one = turn(empty, 1)
			full = List.repeat({}, 150).map_with_index(|_, n| n + 2).fold(one, turn)
			height = |x, z| Terrain.height_at(full, RoccoMade.edge, x, z)
			progress = full.progress()
			one.progress().here == 4 and progress.here == progress.wanted and progress.here > 100 and !full.has_next() and height(210, 190) == Ok(590) and height(-5, 190) == Err(Empty)
		}
		Err(_) => False
	}
}

# Another version of the ground: only the tiles at the box are made again, one in a turn, the others keep
# their heights, and the same version again does nothing. A missed version makes all tiles again.
expect {
	conf = RoccoMade.cells(hill)
	(at, stage, zone) = ({ x: 200, y: 0, z: 200 }, Stage.new(Stage.flat).turn(), RoccoMade.zone)
	turn = |(cells, extra), n| (RoccoMade.take(hill, RoccoLand.none, cells.look(at, zone, n * 16666667), extra, stage).1, extra)
	ground = Terrain.new({ edge: RoccoMade.edge, slots: 0, materials: [{ colour: 0, rough: 1 }] })
	remake = |(cells, extra), version| {
		(terrain, asked) = (extra.get().grounds.first() ?? ground).reground(cells, version, [{ min: { x: 200, z: 200 }, max: { x: 210, z: 210 } }], |_, _| version.to_f32())
		(asked, extra.edit(|p| { ..p, grounds: [terrain] }))
	}
	match Cells.new({ ..conf, only: These(RoccoMade.keys(hill, conf.radii.len())) }) {
		Ok(empty) => {
			turns = |start, most| List.repeat({}, most).map_with_index(|_, n| n + 1).fold(start, turn)
			height = |(cells, _), x, z| Terrain.height_at(cells, RoccoMade.edge, x, z)
			full = turns((empty, Extra.new({ grounds: [ground], crowds: [], panels: [] })), 150)
			asked = remake(full, 1)
			near = turns(asked, 6)
			far = turns(remake(near, 3), 150)
			height(full, 205, 205) == Ok(615) and height(asked, 205, 205) == Ok(615) and asked.0.has_next()
				and height(turns(asked, 1), 205, 205) == Ok(615) and height(near, 205, 205) == Ok(1) and height(near, 180, 205) == Ok(590) and !near.0.has_next() and !remake(near, 1).0.has_next()
				and height(far, 205, 205) == Ok(3) and height(far, 180, 205) == Ok(3)
		}
		Err(_) => False
	}
}
