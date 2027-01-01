import assets.Handle
import core.Asset
import core.Io
import devmode.DevMode
import stage.Stage
import stream.Cells
import stream.Grid
import stream.Land
import stream.Lane
import stream.Zone
import Extra

## The cells of a land, from the files that the plugin `assets` baked. One task takes the cells
## that the cache wants and starts a task for each file. The host decodes a cell beside the frame
## loop, and the next turn takes the answers.
RoccoLand :: [].{

	## The answer for a cell, until a turn takes it.
	Answer : { stamp : U64, slot : U32, bytes : List(U8) }

	## The answers for the next turn, the files that are open, what the last write gave to
	## `load_wanted!`, and whether the last turn has cells for it. A turn that changes nothing on the
	## page wakes no task, so `Kit.out` reads `asks`.
	State : { asks : Bool, answers : List(RoccoLand.Answer), open : List(RoccoLand.OpenFile), wants : List(RoccoLand.Wanted), closing : List(Asset.File), uses : U64 }

	## `opener`: the stamp of the cell whose task opens the file. It names this entry, because a file that
	## fails to open can have a new entry before each task that waits for the old one has looked.
	## `used`: the number of its last use.
	OpenFile : { path : Str, opener : U64, file : [Opening, Open(Asset.File)], users : U32, used : U64 }

	Wanted : { place : Land.Place, slot : U32, stamp : U64 }

	## How the load task reads and changes its part of the model.
	Desk(s) : {
		cells : s -> Cells,
		state : s -> RoccoLand.State,
		edit : s, (Cells, RoccoLand.State -> (Cells, RoccoLand.State)) -> s,
	}

	none : RoccoLand.State
	none = { asks: False, answers: [], open: [], wants: [], closing: [], uses: 0 }

	## The config of the cache for this land, and its load task.
	open! : Io({}), Handle.Land, Cells.Config => Try({ cells : Cells.Config, load! : Io(s), RoccoLand.Desk(s) => {} }, Str)
	open! = |io, handle, cells| {
		if cells.edge != handle.edge {
			return Err("${handle.path}: `cells.edge` is ${cells.edge.to_str()}, but the cells of the land have ${handle.edge.to_str()}")
		}
		if cells.radii.len() > handle.levels.to_u64() {
			return Err("${handle.path}: `cells.radii` has ${cells.radii.len().to_str()} levels, but the land has ${handle.levels.to_str()}")
		}
		file = Asset.open!(io, handle.path) ? |e| "${handle.path}: ${Asset.message(e)}"
		read = Asset.bytes!(io, Asset.whole(file))
		Asset.close!(io, file)
		bytes = read ? |e| "${handle.path}: ${Asset.message(e)}"
		land = Land.read(handle.path, bytes) ? |BadIndex| "${handle.path}: this is no index of a land"
		load! = |s_io, desk| match DevMode.only(|{}| handle.path) {
			On(path) => {
				DevMode.watch_assets!(s_io, watch_key, |_| land, |t, paths, old| if (paths.contains(path)) newer!(t, desk, path, old) else old)
				s_io.run!(|t| load_newest!(t, desk, path, land))
			}
			Off => s_io.run!(|t| load_wanted!(t, desk, land))
		}
		Ok({ cells: { ..cells, only: These(land.keys()), lanes: [] }, load! })
	}

	## Engine, in `boink dev`: the `data` sections that `take` gives to the cache in this turn.
	fresh : RoccoLand.State, Cells -> List({ cell : Grid.Cell, data : List(U8) })
	fresh = |state, cells| state.answers.fold(
		[],
		|list, { stamp, bytes, .. }|
			match Lane.sections(bytes.len(), 0, bytes, Lane.word_at) {
				Ok({ cell, data, .. }) if cells.waits_on(stamp, 0) and cell.level == 0 => list.append({ cell, data: bytes.sublist({ start: data.at, len: data.len.to_u64() }) })
				_ => list
			},
	)

	## Give the answers to the cache, and their vertices to the tiles. The cache has seen the time of
	## this turn, so a cell that failed can be due again.
	take : RoccoLand.State, Cells, Extra, Stage -> (RoccoLand.State, Cells, Stage)
	take = |state, cells0, extra, stage0| {
		if state.answers.is_empty() {
			return ({ ..state, asks: cells0.has_next() }, cells0, stage0)
		}
		(cells1, stage1) = state.answers.fold(
			(cells0, stage0),
			|(cells, stage), { stamp, slot, bytes }|
				# After a restart, the slot belongs to another cell.
				if cells.waits_on(stamp, 0) {
					uploaded = match extra.get().grounds.first() {
						Ok(terrain) => terrain.upload_answer(stage, slot, bytes)
						Err(_) => stage
					}
					(cells.deliver(stamp, bytes), uploaded)
				} else {
					(cells, stage)
				},
		)
		({ ..state, asks: cells1.has_next(), answers: [] }, cells1, stage1)
	}
}

# Open files that no task uses. A walk needs the files around it again and again.
most_unused : U64
most_unused = 24

load_wanted! : Io(s), RoccoLand.Desk(s), Land => Try({}, [Canceled])
load_wanted! = |io, desk, land| {
	_ = io.when!(|s| if ((desk.cells)(s).has_next()) Ok({}) else Err(NoWork))?
	start_wanted!(io, desk, land)
	load_wanted!(io, desk, land)
}

# In `boink dev`: `load_wanted!` with the index of now.
load_newest! : Io(s), RoccoLand.Desk(s), Str, Land => Try({}, [Canceled])
load_newest! = |io, desk, path, last| {
	_ = io.when!(|s| if ((desk.cells)(s).has_next()) Ok({}) else Err(NoWork))?
	land = index!(io, path) ?? last
	start_wanted!(io, desk, land)
	# An index that came between the read and the write: these cells are asked once more.
	if index!(io, path).map_ok(|now| land.changed(now) != Ok([])) ?? False {
		{ wants, .. } = io.read!(desk.state)
		for { stamp, .. } in wants {
			failed!(io, desk, stamp)
		}
	}
	load_newest!(io, desk, path, land)
}

watch_key : Str
watch_key = "rocco.RoccoLand.watch"

index! : Io(s), Str => Try(Land, [BadIndex])
index! = |io, path| {
	file = Asset.open!(io, path).map_err(|_| BadIndex)?
	bytes = Asset.bytes!(io, Asset.whole(file))
	Asset.close!(io, file)
	Land.read(path, bytes.map_err(|_| BadIndex)?)
}

# In `boink dev`: ask the cells again that another bake changed. Each keeps its bytes until the new ones are here.
newer! : Io(s), RoccoLand.Desk(s), Str, Land => Land
newer! = |io, desk, path, old|
	match index!(io, path) {
		Ok(land) =>
			match old.changed(land) {
				Ok([]) => land
				Ok(boxes) => {
					io.write!(|s| (desk.edit)(s, |cells, state| (cells.renew_in(boxes, 0), state)))
					land
				}
				# A land of another size comes with a build, because the cache has other cells.
				Err(OtherSize) => old
			}
		Err(BadIndex) => old
	}

# Start a task for each file of the cells that the cache wants.
start_wanted! : Io(s), RoccoLand.Desk(s), Land => {}
start_wanted! = |io, desk, land| {
	io.write!(|s| taken(s, desk, land))
	{ wants, closing, .. } = io.read!(desk.state)
	for file in closing {
		Asset.close!(io, file)
	}
	for group in by_file(wants) {
		io.run!(|t| load_group!(t, desk, group))
	}
}

# All cells that the cache wants, and the files that are open too long.
taken : s, RoccoLand.Desk(s), Land -> s
taken = |s, desk, land|
	(desk.edit)(
		s,
		|cells, state| {
			(kept, closing) = without_old(state.open)
			(asked, wants) = all_wants(cells, land, [])
			(asked, { ..state, open: kept, wants, closing })
		},
	)

all_wants : Cells, Land, List(RoccoLand.Wanted) -> (Cells, List(RoccoLand.Wanted))
all_wants = |cells, land, list|
	match cells.next() {
		(after, Want({ cell, slot, stamp })) =>
			match land.place(cell) {
				Ok(place) => all_wants(after, land, list.append({ place, slot, stamp }))
				Err(NoLand) => all_wants(after.failed(stamp, Missing), land, list)
			}
		(after, Nothing) => (after, list)
	}

by_file : List(RoccoLand.Wanted) -> List(List(RoccoLand.Wanted))
by_file = |wants|
	match wants.first() {
		Ok(one) => {
			(same, others) = (wants.keep_if(|w| w.place.path == one.place.path), wants.drop_if(|w| w.place.path == one.place.path))
			[same].concat(by_file(others))
		}
		Err(_) => []
	}

# The files to keep, and those to close: the damaged ones, and the least used of the others. A damaged
# file is closed before the next try, because the open files of one path share their bytes.
without_old : List(RoccoLand.OpenFile) -> (List(RoccoLand.OpenFile), List(Asset.File))
without_old = |all| {
	is_damaged = |f| f.path == "" and f.users == 0
	damaged = all.keep_if(is_damaged).fold(
		[],
		|files, f| match f.file {
			Open(file) => files.append(file)
			Opening => files
		},
	)
	(kept, old) = without_oldest(all.drop_if(is_damaged))
	(kept, damaged.concat(old))
}

without_oldest : List(RoccoLand.OpenFile) -> (List(RoccoLand.OpenFile), List(Asset.File))
without_oldest = |open| {
	unused = open.keep_if(|f| f.users == 0)
	if unused.len() <= most_unused {
		return (open, [])
	}
	oldest = unused.fold(
		unused.first(),
		|least, f| match least {
			Ok(l) if l.used <= f.used => least
			_ => Ok(f)
		},
	)
	match oldest {
		Ok({ file: Open(file), used, .. }) => {
			(kept, closing) = without_oldest(open.drop_if(|f| f.used == used))
			(kept, closing.append(file))
		}
		_ => (open, [])
	}
}

# Cells of one file.
load_group! : Io(s), RoccoLand.Desk(s), List(RoccoLand.Wanted) => Try({}, [Canceled])
load_group! = |io, desk, group| {
	{ place: { path, .. }, stamp, .. } = group.first() ?? crash "RoccoLand: a group has a cell"
	match shared_file!(io, desk, path, stamp)? {
		Ok({ file, opener }) => {
			for { place: { at, len, size, .. }, slot, stamp: own } in group {
				match Asset.bytes!(io, { file, at, len, size, codec: Packed }) {
					Ok(bytes) => io.write!(|s| (desk.edit)(s, |cells, state| (cells, { ..state, answers: state.answers.append({ stamp: own, slot, bytes }) })))
					Err(_) => {
						# The file can be damaged on its way. The next try opens it again.
						io.write!(|s| changed(s, desk, opener, |f| { ..f, path: "" }))
						failed!(io, desk, own)
					}
				}
			}
			io.write!(|s| released(s, desk, opener))
		}
		Err(NoFile) =>
			for { stamp: own, .. } in group {
				failed!(io, desk, own)
			}
	}
	Ok({})
}

failed! : Io(s), RoccoLand.Desk(s), U64 => {}
failed! = |io, desk, stamp| io.write!(|s| (desk.edit)(s, |cells, state| (cells.failed(stamp, Retry), state)))

# The file, which one task opens for all that want it at the same time.
shared_file! : Io(s), RoccoLand.Desk(s), Str, U64 => Try(Try({ file : Asset.File, opener : U64 }, [NoFile]), [Canceled])
shared_file! = |io, desk, path, stamp| {
	io.write!(|s| wanted(s, desk, path, stamp))
	opener = io.read!(|s| (desk.state)(s).open.find_first(|f| f.path == path).map_ok(|f| f.opener) ?? 0)
	if opener == stamp {
		match Asset.open!(io, path) {
			Ok(file) => {
				io.write!(|s| changed(s, desk, opener, |f| { ..f, file: Open(file) }))
				Ok(Ok({ file, opener }))
			}
			Err(_) => {
				io.write!(|s| with_open(s, desk, |open| open.drop_if(|f| f.opener == opener)))
				Ok(Err(NoFile))
			}
		}
	} else {
		io.when!(
			|s|
				match (desk.state)(s).open.find_first(|f| f.opener == opener) {
					Ok({ file: Open(file), .. }) => Ok(Ok({ file, opener }))
					Ok(_) => Err(Wait)
					Err(_) => Ok(Err(NoFile))
				},
		)
	}
}

with_open : s, RoccoLand.Desk(s), (List(RoccoLand.OpenFile) -> List(RoccoLand.OpenFile)) -> s
with_open = |s, desk, f| (desk.edit)(s, |cells, state| (cells, { ..state, open: f(state.open) }))

wanted : s, RoccoLand.Desk(s), Str, U64 -> s
wanted = |s, desk, path, stamp|
	with_open(
		s,
		desk,
		|open|
			if open.any(|f| f.path == path) {
				open.map(|f| if (f.path == path) { ..f, users: f.users + 1 } else f)
			} else {
				open.append({ path, opener: stamp, file: Opening, users: 1, used: 0 })
			},
	)

changed : s, RoccoLand.Desk(s), U64, (RoccoLand.OpenFile -> RoccoLand.OpenFile) -> s
changed = |s, desk, opener, f| with_open(s, desk, |open| open.map(|o| if (o.opener == opener) f(o) else o))

released : s, RoccoLand.Desk(s), U64 -> s
released = |s, desk, opener|
	(desk.edit)(
		s,
		|cells, state| {
			uses = state.uses + 1
			(cells, { ..state, uses, open: state.open.map(|f| if (f.opener == opener) { ..f, users: f.users - 1, used: uses } else f) })
		},
	)

# `without_old` closes the files with the oldest use, and never one that a task has.
expect {
	open : U64, U32 -> RoccoLand.OpenFile
	open = |id, users| { path: id.to_str(), opener: 0, file: Open({ id, len: 1 }), users, used: 100 - id }
	files = List.repeat({}, most_unused + 3).map_with_index(|_, i| open(i, if (i == most_unused + 2) 1 else 0))
	(kept, closing) = without_old(files)
	closing.map(|f| f.id) == [most_unused, most_unused + 1] and kept.len() == most_unused + 1 and without_old(kept).1.is_empty()
}

# A damaged file is closed as soon as no task has it.
expect {
	open : U64, Str, U32 -> RoccoLand.OpenFile
	open = |id, path, users| { path, opener: id, file: Open({ id, len: 1 }), users, used: id }
	(kept, closing) = without_old([open(1, "", 0), open(2, "", 1), open(3, "a", 0)])
	kept.map(|f| f.opener) == [2, 3] and closing.map(|f| f.id) == [1]
}

# Cells of the same file are in one group.
expect {
	want : Str, U64 -> RoccoLand.Wanted
	want = |path, stamp| { place: { path, at: 0, len: 1, size: 1 }, slot: 0, stamp }
	by_file([want("a", 1), want("b", 2), want("a", 3)]).map(|group| group.map(|w| w.stamp)) == [[1, 3], [2]]
}

# A turn asks for the load task when a cell is new, and again when the wait after a failure is over.
expect {
	config : Cells.Config
	config = { dims: Flat, edge: 32, radii: [1], keep: 1, capacity: 64, in_flight: 16, data_bytes: 4, solid_bytes: 0, lanes: [], only: All }
	zone = Zone.new({ edge: 32, radius: 1, keep: 1, delay: 1, per_step: 1, window: 1 })
	asks : Cells, U64 -> Bool
	asks = |cells, now_ns| RoccoLand.take(RoccoLand.none, cells.look({ x: 16, y: 0, z: 16 }, zone, now_ns), Extra.none, Stage.new(Stage.flat)).0.asks
	match Cells.new(config) {
		Ok(cells) => {
			many = List.repeat({}, 16)
			loading = many.fold(cells.look({ x: 16, y: 0, z: 16 }, zone, 0), |c, _| c.next().0)
			late = many.map_with_index(|_, i| i + 1).fold(loading, |c, stamp| c.failed(stamp, Retry))
			[asks(cells, 0), asks(loading, 1), asks(late, 1), asks(late, 1_000_000_000)] == [True, False, False, True]
		}
		Err(_) => False
	}
}

# A task that ends late leaves the new entry of its path alone: only the users of an entry leave it.
expect {
	desk : RoccoLand.Desk((Cells, RoccoLand.State))
	desk = { cells: |s| s.0, state: |s| s.1, edit: |s, f| f(s.0, s.1) }
	match Cells.new({ dims: Flat, edge: 32, radii: [1], keep: 1, capacity: 64, in_flight: 1, data_bytes: 4, solid_bytes: 0, lanes: [], only: All }) {
		Ok(cells) => {
			first = wanted(wanted((cells, RoccoLand.none), desk, "a", 1), desk, "a", 2)
			again = wanted(with_open(first, desk, |open| open.drop_if(|f| f.opener == 1)), desk, "a", 3)
			users = |(_, state)| state.open.map(|f| (f.opener, f.users))
			[users(first), users(again), users(released(again, desk, 1)), users(released(again, desk, 3))] == [[(1, 2)], [(3, 1)], [(3, 1)], [(3, 0)]]
		}
		Err(_) => False
	}
}

# `fresh` has the heights of a cell only while the cache waits for that answer. When another index comes while a cell
# is on its way, the old answer is dropped, and the cell is asked again.
expect {
	config : Cells.Config
	config = { dims: Flat, edge: 32, radii: [1], keep: 1, capacity: 64, in_flight: 1, data_bytes: 8, solid_bytes: 0, lanes: [], only: All }
	zone = Zone.new({ edge: 32, radius: 1, keep: 1, delay: 1, per_step: 1, window: 1 })
	maker : Lane.Maker({})
	maker = |scratch, _, sink| (scratch, sink)
	match Cells.new(config) {
		Ok(cells) =>
			match cells.look({ x: 16, y: 0, z: 16 }, zone, 0).next() {
				(asked, Want({ cell, stamp, slot })) => {
					bytes = Lane.new({}, maker).step(Lane.write_job([], { cell, seed: 0 })).1
					state = { ..RoccoLand.none, answers: [{ stamp, slot, bytes }] }
					again = asked.renew_in([{ min: { x: -99, z: -99 }, max: { x: 99, z: 99 } }], 0)
					(_, late, _) = RoccoLand.take(state, again, Extra.none, Stage.new(Stage.flat))
					RoccoLand.fresh(state, asked) == [{ cell, data: [] }] and RoccoLand.fresh(state, again) == []
						and again.has_next() and late.has_next() and !asked.has_next()
				}
				_ => False
			}
		Err(_) => False
	}
}
