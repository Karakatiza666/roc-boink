import assets.Handle
import core.Asset
import core.Io
import core.Lens
import devmode.DevMode
import stream.Land
import terrain.HeightTable
import RoccoAssets

## The load of the heights of a whole land into the `HeightTable` of the world, for `Kit.heights`. Some tasks run
## side by side, and each takes the next files of the land. The host decodes a block beside the frame loop.
RoccoHeights :: [].{

	## How the load reads and changes the model.
	Desk(s) : {
		table : s -> HeightTable,
		put : s, HeightTable -> s,
		branches : Lens(s, List(RoccoAssets.Branch)),
	}

	## The key of its branches.
	key : Str
	key = "heights"

	## Start the load beside this task. `RoccoAssets.join!` with `key` waits for it. Blocks of an earlier load stay.
	start! : Io(s), Handle.Land, RoccoHeights.Desk(s) => {}
	start! = |io, handle, desk| {
		# A canceled load leaves its branches.
		io.write!(|s| desk.branches.modify(s, |list| list.drop_if(|b| b.key == RoccoHeights.key)))
		RoccoAssets.branch!(
			io,
			desk.branches,
			RoccoHeights.key,
			"rocco.Kit.heights",
			|own| {
				land = index!(own, handle.path)?
				DevMode.run!(|{}| DevMode.watch_assets!(own, watch_key, |_| land, |t, paths, old| if (paths.contains(handle.path)) newer!(t, desk, handle.path, old) else old))
				own.write!(|s| if ((desk.table)(s).fits(land)) s else (desk.put)(s, HeightTable.new(land)))
				table = own.read!(desk.table)
				files = by_file(HeightTable.places(land).drop_if(|p| table.has(p.block)))
				for n in 0.U64..<readers {
					mine = files.map_with_index(|file, i| (file, i)).keep_if(|(_, i)| i % readers == n).map(|(file, _)| file)
					if !mine.is_empty() {
						RoccoAssets.branch!(own, desk.branches, RoccoHeights.key, "rocco.Kit.heights${n.to_str()}", |task| read_all!(task, desk, mine))
					}
				}
				Ok({})
			},
		)
	}
}

Spot : { block : U64, place : Land.Place }

# A browser opens about 6 connections to a host with HTTP/1.1.
readers : U64
readers = 6

watch_key : Str
watch_key = "rocco.RoccoHeights.watch"

read_all! : Io(s), RoccoHeights.Desk(s), List(List(Spot)) => Try({}, Str)
read_all! = |io, desk, files| {
	for spots in files {
		blocks = blocks_of!(io, spots)?
		io.write!(|s| with_blocks(s, desk, blocks))
	}
	Ok({})
}

# The blocks of one file. The error has its path.
blocks_of! : Io(s), List(Spot) => Try(List((U64, List(U8))), Str)
blocks_of! = |io, spots| {
	path = spots.first().map_ok(|s| s.place.path) ?? ""
	file = Asset.open!(io, path) ? |e| "${path}: ${Asset.message(e)}"
	var $result = Ok([])
	for { block, place: { at, len, size, .. } } in spots {
		match $result {
			Ok(list) => {
				$result = match Asset.bytes!(io, { file, at, len, size, codec: Packed }) {
					Ok(decoded) => HeightTable.read_block(decoded).map_ok(|bytes| list.append((block, bytes))).map_err(|Damaged| "${path}: this is no file of a land")
					Err(e) => Err("${path}: ${Asset.message(e)}")
				}
			}
			Err(_) => {}
		}
	}
	Asset.close!(io, file)
	$result
}

index! : Io(s), Str => Try(Land, Str)
index! = |io, path| Land.read(path, RoccoAssets.file!(io, path)?).map_err(|BadIndex| "${path}: this is no index of a land")

# In `boink dev`: read the blocks again that another bake changed, and put them into the world in one write.
newer! : Io(s), RoccoHeights.Desk(s), Str, Land => Land
newer! = |io, desk, path, old|
	match index!(io, path) {
		# A land of another size comes with a build.
		Ok(land) if HeightTable.new(old).fits(land) => {
			var $blocks = []
			for spots in by_file(changed(HeightTable.places(old), HeightTable.places(land))) {
				match blocks_of!(io, spots) {
					Ok(list) => {
						$blocks = $blocks.concat(list)
					}
					# The next bake took the file away, and its index comes.
					Err(_) => return old
				}
			}
			blocks = $blocks
			io.write!(|s| with_blocks(s, desk, blocks))
			land
		}
		_ => old
	}

with_blocks : s, RoccoHeights.Desk(s), List((U64, List(U8))) -> s
with_blocks = |s, desk, blocks| (desk.put)(s, blocks.fold((desk.table)(s), |table, (block, bytes)| table.with_block(block, bytes)))

# The blocks of `new` whose bytes are not those of `old`, for two lands of one size. The name of a file has the hash of
# its content.
changed : List(Spot), List(Spot) -> List(Spot)
changed = |old, new| new.map_with_index(|spot, i| (spot, old.get(i))).drop_if(|(spot, was)| was == Ok(spot)).map(|(spot, _)| spot)

# The spots of a file are side by side.
by_file : List(Spot) -> List(List(Spot))
by_file = |spots|
	spots.fold(
		[],
		|files, spot|
			match files.last() {
				Ok(file) if file.any(|s| s.place.path == spot.place.path) => files.drop_last(1).append(file.append(spot))
				_ => files.append([spot])
			},
	)

# The spots of each file are in one group, and only those with other bytes are read again.
expect {
	spot : U64, Str, U64 -> Spot
	spot = |block, path, at| { block, place: { path, at, len: 1, size: 1 } }
	old = [spot(0, "a", 0), spot(1, "a", 1), spot(2, "b", 0)]
	blocks = |files| files.map(|file| file.map(|s| s.block))
	blocks(by_file(old)) == [[0, 1], [2]] and blocks(by_file([])) == [] and changed(old, old) == []
		and changed(old, [spot(0, "a", 0), spot(1, "a", 2), spot(2, "c", 0)]).map(|s| s.block) == [1, 2]
}
