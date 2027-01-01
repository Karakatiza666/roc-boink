import areas.Area
import areas.Areas
import devmode.DevMode
import game.Reload
import input.Actions
import rb.Game
import rb.Store
import rocco.Kit
import msgpack.MsgPack
import phys.Sim
import save.Save
import scene.Level
import scene.Ref
import scene.Table
import scene.Thing
import stream.Cells
import stream.Grid
import terrain.Ground
import terrain.Terrain
# For the tests.
import phys.Phys
import phys_cpu.Inline
import stream.Lane
import stream.Zone

## A game that goes on after a change of its level, its tables or its code in `boink dev`.
##
##     live = Live.level({
##         data: "Yard.rows",
##         level: |w| w.level,
##         start: |level, old| { ..new_world({}), level, sim: level.add_plain(..).0 },
##         enter: place,
##         things: [Live.things(World.crates, |c| c.row, |c, row| { ..c, row })],
##         sections: |{}| [Save.store3("crates", 64, World.crates)],
##         rejoin: |{}| [],
##     })
##
## The world holds the level (`w.level`), and the game reads it only there. `Yard.built` stands at
## one place in the app, where the first world gets it. Then a changed value in `Yard.rocl` needs no
## build: the running game takes the new rows. An entity that stands for a thing keeps the row
## number of the thing. After a change:
##
## | Thing | In the game |
## | --- | --- |
## | `Plain`, such as a wall | is that of the new level (`start`) |
## | has the same place, name, kind, body and look as before | its entity goes on from its state |
## | one of these changed, or the thing is new | enters as at the start of the game (`enter`) |
## | is not in the level any more | its entity goes, with no event |
##
## The kind of the level needs three derived methods:
##
##     Kind := [Start, Crate({ hp : U32 })].{
##         is_eq : _
##         encoder_for : _
##         parser_for : _
##     }
##
## An entity that was gone before the change, such as a taken coin, stays gone.
##
## A table of a `.rocl` file (`scene.Table`), such as the costs of units, reaches the running game in
## the same way, and no entity starts again:
##
##     live = Live.tables({
##         tables: [Live.table("Rules.rows", |w| w.rules, |w, rules| Ok({ ..w, rules, sides: w.sides.map(..) }))],
##         sections: |{}| [Save.part("sides", |w| w.sides, |w, sides| Ok({ ..w, sides }))],
##         rejoin: |{}| [],
##     })
##
## A map of the package `areas` goes into the same list, with what the game makes from it:
##
##     Live.areas("Depot.rows", |w| w.map, |w, map, boxes| Ok({ ..w, map, grid: w.grid.relayer("ground", boxes, |at| map.at(at).number()).renew(), boxes, version: w.version + 1 }))
##
## The map keeps what `set` and `lay` changed on it. The new text of numbers alone reaches the game with no run of
## the Roc compiler.
##
## A game with a level has its tables and maps in the field `tables` of `Live.level`. The world holds each
## table, and `Rules.built` stands at one place in the app, outside of the `.rocl` files. Another
## `.rocl` file may read `Rules.built` to check its own rows, but it must keep no number of that
## table: its own value does not follow a live change.
Live :: [].{

	## The entities of a store that stand for things of the level. Make it with `things`.
	Things(w) :: { renew : w, List(Try(U64, [Gone])) -> w }

	## `row`: the number of the row of an entity, as `Level.Row` has it. `with_row`: the entity
	## with another number, because a level that gets or loses a thing numbers its rows again.
	things : Game.Lens(w, Store(e), List(Try(U64, [Gone])), {}), (e -> U64), (e, U64 -> e) -> Live.Things(w)
	things = |lens, row, with_row| {
		renew: |w, numbers| lens(
			w,
			numbers,
			|store, now| {
				left = store.drop_if(|e| new_number(now, row(e)).is_err())
				(left.each(now, |e, new| with_row(e, new_number(new, row(e)) ?? row(e))), {})
			},
		).0,
	}

	## `data`: the file with the rows, `Yard.rows` for `Yard.rocl`.
	##
	## `start`: a world with this level and its static bodies, and with no entity. A game that lets
	## its rows enter in steps counts them as done. The second argument is the world that the game
	## had. Only a physics world in a worker or on the GPU needs it (`Sim.backend_of`).
	##
	## `enter`: puts one thing into the game, the same function as at the start of the game.
	##
	## `sections`: what goes on, as in a save. The level is no part of it, and neither is the state
	## of a physics world: the entities get new bodies where they are. `rejoin`: as in
	## `Reload.game`, the joints between the entities that go on.
	Config(w, k, ev, c) : {
		data : Str,
		level : w -> Level.Built(k),
		start : Level.Built(k), w -> w,
		enter : Game.World(w, ev, c), Level.Row(k), Level.Built(k) -> Game.World(w, ev, c),
		things : List(Live.Things(w)),
		sections : {} -> List(Save.Section(w)),
		rejoin : {} -> List(Reload.Rejoin(w, ev, c)),
		tables ?: List(Live.Rows(w)),
		land ?: Live.Land(w),
	}

	## A table or a map of the world. Make it with `table` or `areas`.
	Rows(w) :: {
		data : List(Str),
		take : w, Str, List(U8) -> Try(w, Str),
		renew : w -> Try(w, Str),
	}

	## `data`: the file with the rows, `Rules.rows` for `Rules.rocl`. `get`: the table of the
	## world. `set`: the world with another table, with all that the game makes from it, such as
	## the numbers of each side. An error keeps the old table, and `Kit.fault` has the text.
	table : Str, (w -> Table.Built(r)), (w, Table.Built(r) -> Try(w, Str)) -> Live.Rows(w)
		where [
			r.MsgPack.Encodable([]),
			r.MsgPack.Parseable(MsgPack.Err),
		]
	table = |data, get, set| {
		data: [data],
		take: |world, _, bytes| {
			rows = Save.read([Save.part("rows", |x| x, |_, x| Ok(x))], [], bytes) ? why
			built = Table.Built.of_rows(rows) ? |Bad(text)| text
			set(world, built)
		},
		renew: |world| set(world, get(world)),
	}

	## `data`: the file of a value of a module of a plugin's `emit` (`plugin.Value`), such as `"Scenery.rows"`. `schema`: the
	## number of that module. `take`: the world with the new value from its bytes. An error, such as for a
	## wrong length, keeps the old value, and `Kit.fault` has the text.
	values : { data : Str, schema : U64, take : w, List(U8) -> Try(w, Str) } -> Live.Rows(w)
	values = |{ data, schema, take }| {
		data: [data],
		take: |world, _, bytes|
			match DevMode.value(schema, bytes) {
				Ok(own) => take(world, own)
				Err(Older) => Ok(world)
			},
		renew: |world| Ok(world),
	}

	## `data`: `Depot.rows` for `Depot.rocl`. `get`: the map of the world. `set`: the world with another map, and
	## the boxes in metres outside of which nothing changed (`Areas.Built.changed`), so the game makes only these
	## parts again of what it has from the map, such as the cells of a grid and the picture. After a new build it gets
	## the map of the world and one box with all of it. An error keeps the old map, and `Kit.fault` has the text.
	areas : Str, (w -> Areas.Built(k)), (w, Areas.Built(k), List(Live.Part) -> Try(w, Str)) -> Live.Rows(w)
		where [
			k.is_eq : k, k -> Bool,
			k.MsgPack.Encodable([]),
			k.MsgPack.Parseable(MsgPack.Err),
		]
	areas = |data, get, set| {
		shapes = "${data.drop_suffix(".rows")}.shapes"
		{
			data: [data, shapes],
			take: |world, name, bytes| {
				old = get(world)
				next = if name == shapes {
					old.reshaped(shapes_of(bytes)?) ? |Bad(text)| text
				} else {
					rows = Save.read([Save.part("rows", |r| r, |_, r| Ok(r))], { side: old.side(), below: old.base_kind(), areas: [] }, bytes) ? why
					old.renewed(Areas.of_rows(rows) ? |Bad(text)| text)
				}
				parts = old.changed(next)
				# The lines of the areas can be other ones.
				set(world, next, parts)
			},
			renew: |world| {
				map = get(world)
				set(world, map, [{ min: { x: 0, z: 0 }, max: { x: map.side(), z: map.side() } }])
			},
		}
	}

	## The land of `Kit.land` in a running game: after a change of its heights each cell gets its collider in the
	## turn that gives its picture, and the bodies on it move up or down with the ground.
	##
	##     land: Live.land({ ground: World.ground, sim: World.sim, changed: |w, boxes, height| { ..w, nav: w.nav.relayer("slope", boxes, |p| steep(height, p)) } })
	##
	## `changed`: the world with what else it has from the heights, such as the ways. `boxes`: around the samples
	## that differ. `height`: that of the new ground, `Pending` outside of the cells of the cache. Without
	## `changed` only the colliders follow.
	land : {
		ground : Game.Lens(w, Ground, Ground, Ground),
		sim : Game.Lens(w, Sim(b), Live.Relaying, Live.Relaid),
		changed ?: w, List(Live.Part), (F32, F32 -> Try(F32, [Pending, Empty])) -> w,
	} -> Live.Land(w)
	land = |{ ground, sim, .. } as config| Live.Land.{
		take: |w, cells, fresh| {
			(w1, held) = ground(w, Ground.new({}), |old, empty| (empty, old))
			(w2, { ground: laid, boxes: parts }) = sim(
				w1,
				{ ground: held, cells, fresh },
				|s, work| {
					done = Ground.relaid(s, work.ground, work.cells, work.fresh)
					(done.sim, { ground: done.ground, boxes: done.boxes })
				},
			)
			(w3, _) = ground(w2, laid, |_, new| (new, Ground.new({})))
			match config.?changed {
				Ok(f) if !parts.is_empty() => f(w3, parts, |x, z| new_height(cells, fresh, x, z))
				_ => w3
			}
		},
	}

	## Made by `land`, for the field `land` of `tables` and `level`.
	Land(w) :: { take : w, Cells, List(Live.Fresh) -> w }

	## Engine.
	Fresh : { cell : Grid.Cell, data : List(U8) }

	## Engine.
	Relaying : { ground : Ground, cells : Cells, fresh : List(Live.Fresh) }

	## Engine.
	Relaid : { ground : Ground, boxes : List(Live.Part) }

	## A part of the map, in metres.
	Part : { min : { x : F32, z : F32 }, max : { x : F32, z : F32 } }

	## For a game with no level: the field `live` of `Kit.Spec` with these tables.
	Tables(w, ev, c) : {
		tables : List(Live.Rows(w)),
		sections : {} -> List(Save.Section(w)),
		rejoin : {} -> List(Reload.Rejoin(w, ev, c)),
		land ?: Live.Land(w),
	}

	tables : Live.Tables(w, ev, c) -> [Off, On(Kit.LivePart(w, a, ev, c))]
		where [
			ev.MsgPack.Encodable([]),
			ev.MsgPack.Parseable(MsgPack.Err),
		]
	tables = |config| DevMode.only(|{}| tables_part(config))

	level : Live.Config(w, k, ev, c) -> [Off, On(Kit.LivePart(w, a, ev, c))]
		where [
			k.is_eq : k, k -> Bool,
			k.MsgPack.Encodable([]),
			k.MsgPack.Parseable(MsgPack.Err),
			ev.MsgPack.Encodable([]),
			ev.MsgPack.Parseable(MsgPack.Err),
		]
	level = |config| DevMode.only(|{}| part(config))
}

part : Live.Config(w, k, ev, c) -> Kit.LivePart(w, a, ev, c)
	where [
		k.is_eq : k, k -> Bool,
		k.MsgPack.Encodable([]),
		k.MsgPack.Parseable(MsgPack.Err),
		ev.MsgPack.Encodable([]),
		ev.MsgPack.Parseable(MsgPack.Err),
	]
part = |config| {
	kept_rows = Save.part("live.rows", |w| (config.level)(w).rows(), |w, _| Ok(w))
	tables = config.?tables ?? []
	{
		data: tables.join_map(|t| t.data).prepend(config.data),
		save: |game| Save.write_game((config.sections)({}).append(kept_rows), game),
		# `game` is new, so it has the level and the tables of this build.
		load: |game, file| {
			old = Save.read([Save.part("live.rows", |r| r, |_, r| Ok(r))], [], file) ? why
			loaded = renewed(config, game, { old, built: (config.level)(game.user), file })?
			with_world(loaded, renew(tables, loaded.user))
		},
		take: |game, name, bytes| {
			if name != config.data {
				return taken_table(tables, game, name, bytes)
			}
			built = level_of(bytes)?
			# Before the first step nothing of the level is in the game.
			old = if (Game.tick(game) == 0) [] else (config.level)(game.user).rows()
			renewed(config, game, { old, built, file: Save.write_game((config.sections)({}), game) })
		},
		land: DevMode.part(|{}| land_part(config.?land)),
	}
}

land_part : Try(Live.Land(w), [MissingField]) -> [None, Land((Game.State(w, i, ev, c), Cells, List(Live.Fresh) -> Game.State(w, i, ev, c)))]
land_part = |part_|
	match part_ {
		Ok({ take }) => Land(|game, cells, fresh| Game.between(game, |g| g.edit(|w| take(w, cells, fresh))))
		Err(MissingField) => None
	}

# The height of the new ground: a fresh cell before that of the cache.
new_height : Cells, List(Live.Fresh), F32, F32 -> Try(F32, [Pending, Empty])
new_height = |cells, fresh, x, z| {
	edge = cells.edge()
	cell = Grid.cell_at(edge, 0, { x, y: 0, z })
	match fresh.find_first(|f| f.cell == cell) {
		Ok({ data, .. }) => if (data.is_empty()) Err(Empty) else Ok(Terrain.height_of_data(data, edge, cell, x, z))
		Err(_) => Terrain.height_at(cells, edge, x, z)
	}
}

# A level from its file: a file of `save` with all rows, or one for each item of the level, as
# `BoinkPlugin.Items` says.
level_of : List(U8) -> Try(Level.Built(k), Str)
	where [
		k.MsgPack.Encodable([]),
		k.MsgPack.Parseable(MsgPack.Err),
	]
level_of = |bytes| {
	built = if bytes.starts_with(items_head) {
		at = items_head.len()
		Level.of_parts(level_parts(bytes, at + 4, u32_at(bytes, at)?, [])?)
	} else {
		Level.of_rows(read_rows(bytes)?)
	}
	built.map_err(|Bad(text)| text)
}

items_head : List(U8)
items_head = "BITM1".to_utf8()

read_rows : List(U8) -> Try(List(Level.Row(k)), Str)
	where [
		k.MsgPack.Encodable([]),
		k.MsgPack.Parseable(MsgPack.Err),
	]
read_rows = |file| {
	rows = Save.read([Save.part("rows", |r| r, |_, r| Ok(r))], [], file) ? why
	Ok(rows)
}

# `count` parts from `at` to the end of the file.
level_parts : List(U8), U64, U32, List(Level.Part(k)) -> Try(List(Level.Part(k)), Str)
	where [
		k.MsgPack.Encodable([]),
		k.MsgPack.Parseable(MsgPack.Err),
	]
level_parts = |bytes, at, count, parts|
	if count == 0 {
		if (at == bytes.len()) Ok(parts) else Err("the file of the level is longer than its items")
	} else {
		line = u32_at(bytes, at)?
		len = u32_at(bytes, at + 4)?.to_u64()
		rows = read_rows(bytes.sublist({ start: at + 8, len }))?
		level_parts(bytes, at + 8 + len, count - 1, parts.append({ line, rows }))
	}

u32_at : List(U8), U64 -> Try(U32, Str)
u32_at = |bytes, at|
	match bytes.sublist({ start: at, len: 4 }) {
		[a, b, c, d] => Ok(a.to_u32() + b.to_u32() * 0x100 + c.to_u32() * 0x1_0000 + d.to_u32() * 0x100_0000)
		_ => Err("the file of the level is cut")
	}

tables_part : Live.Tables(w, ev, c) -> Kit.LivePart(w, a, ev, c)
	where [
		ev.MsgPack.Encodable([]),
		ev.MsgPack.Parseable(MsgPack.Err),
	]
tables_part = |config| {
	data: config.tables.join_map(|t| t.data),
	save: |game| Save.write_game((config.sections)({}), game),
	# `game` is new, so it has the tables of this build. The sections bring what goes on.
	load: |game, file| {
		loaded = Reload.game(
			game,
			{
				fresh: |{}| game.user,
				read: |base| Save.read_game((config.sections)({}), base, file),
				rejoin: (config.rejoin)({}),
			},
		) ? why
		with_world(loaded, renew(config.tables, loaded.user))
	},
	take: |game, name, bytes| taken_table(config.tables, game, name, bytes),
	land: DevMode.part(|{}| land_part(config.?land)),
}

# The lines `LINE KIND ROUND SOFT HEIGHTS NUMBERS` of `rocl.Forms`.
shapes_of : List(U8) -> Try(List(Areas.Reshape), Str)
shapes_of = |bytes|
	Str.from_utf8_lossy(bytes).split_on("\n").map_try(
		|text|
			match text.split_on(" ") {
				[line, kind, round, soft, heights, .. as words] =>
					match (U32.from_str(line), F32.from_str(round), F32.from_str(soft), words.map_try(F32.from_str)) {
						(Ok(at), Ok(r), Ok(s), Ok(numbers)) => Ok({ line: at, form: form_of(kind, numbers)?, round: r, soft: s, does: if (heights == "-") [] else heights.split_on(",").map_try(does_of)? })
						_ => Err("no numbers in `${text}`")
					}
				_ => Err("no area in `${text}`")
			},
	)

# `level:2.1:5`, `flat:-0.7:4`, `cut:2:3` or `raise:2:3`.
does_of : Str -> Try(Areas.Does, Str)
does_of = |text|
	match text.split_on(":") {
		[call, size, over] =>
			match (call, F32.from_str(size), F32.from_str(over)) {
				("level", Ok(at), Ok(bank)) => Ok(Level({ at, bank }))
				("flat", Ok(by), Ok(bank)) => Ok(Flat({ by, bank }))
				("cut", Ok(depth), Ok(bank)) => Ok(Up({ height: 0 - depth, bank }))
				("raise", Ok(height), Ok(bank)) => Ok(Up({ height, bank }))
				_ => Err("no height `${text}`")
			}
		_ => Err("no height `${text}`")
	}

form_of : Str, List(F32) -> Try(Area.Form, Str)
form_of = |kind, numbers| {
	points = |list| list.chunks_of(2).map(|p| (p.get(0) ?? 0, p.get(1) ?? 0))
	match (kind, numbers) {
		("outline", _) => Ok(Outline(points(numbers)))
		("line", [width, .. as rest]) => Ok(Line(points(rest), width))
		("circle", [x, z, radius]) => Ok(Circle(x, z, radius))
		("hill", [x, z, radius, high]) => Ok(Hill(x, z, radius, high))
		_ => Err("no form `${kind}`")
	}
}

# The game with the table of the file `name` from `bytes`. No entity starts again.
taken_table : List(Live.Rows(w)), Game.State(w, i, ev, c), Str, List(U8) -> Try(Game.State(w, i, ev, c), Str)
taken_table = |tables, game, name, bytes|
	match tables.find_first(|t| t.data.contains(name)) {
		Ok(t) => with_world(game, (t.take)(game.user, name, bytes))
		Err(_) => Err("no table of `live` has the file ${name}")
	}

# What the game makes from its tables, made again.
renew : List(Live.Rows(w)), w -> Try(w, Str)
renew = |tables, world| tables.fold(
	Ok(world),
	|done, t| match done {
		Ok(w) => (t.renew)(w)
		Err(text) => Err(text)
	},
)

with_world : Game.State(w, i, ev, c), Try(w, Str) -> Try(Game.State(w, i, ev, c), Str)
with_world = |game, world| {
	next = world?
	Ok(Game.between(game, |g| g.edit(|_| next)))
}

# The game with the level `built` and the entities of `file`, whose level had the rows `old`.
renewed : Live.Config(w, k, ev, c), Game.State(w, Actions(a), ev, c), { old : List(Level.Row(k)), built : Level.Built(k), file : List(U8) } -> Try(Game.State(w, Actions(a), ev, c), Str)
	where [
		k.is_eq : k, k -> Bool,
		k.MsgPack.Encodable([]),
		k.MsgPack.Parseable(MsgPack.Err),
		ev.MsgPack.Encodable([]),
		ev.MsgPack.Parseable(MsgPack.Err),
	]
renewed = |config, running, { old, built, file }| {
	{ numbers, entering } = matched(old, built.rows())
	loaded = Reload.game(
		running,
		{
			fresh: |{}| (config.start)(built, running.user),
			read: |base| Save.read_game((config.sections)({}), base, file).map_ok(|s| Game.between(s, |g| g.edit(|w| config.things.fold(w, |acc, t| (t.renew)(acc, numbers))))),
			rejoin: (config.rejoin)({}),
		},
	) ? why
	Ok(Game.between(loaded, |g| entering.fold(g, |acc, first| built.enter(acc, { first, count: 1 }, config.enter).0)))
}

why : Save.Error -> Str
why = |e|
	match e {
		NotASave => "it is no save file"
		Damaged(text) => text
	}

new_number : List(Try(U64, [Gone])), U64 -> Try(U64, [Gone])
new_number = |numbers, row| numbers.get(row) ?? Err(Gone)

# `numbers`: the new number of each old row that has the same content in the new level. `entering`:
# the new rows of things with a kind that no old row matches.
matched : List(Level.Row(k)), List(Level.Row(k)) -> { numbers : List(Try(U64, [Gone])), entering : List(U64) }
	where [k.is_eq : k, k -> Bool]
matched = |old_rows, new_rows| {
	old = old_rows.map(content)
	done = new_rows.fold(
		{ numbers: List.repeat(Err(Gone), old.len()), entering: [], next: 0 },
		|{ numbers, entering, next }, row|
			match same(old, numbers, content(row), next, old.len()) {
				Ok(at) => { numbers: numbers.set(at, Ok(row.number)) ?? [], entering, next: at + 1 }
				Err(None) => {
					is_plain = match row.kind {
						Plain => True
						Kind(_) => False
					}
					{ numbers, entering: if (is_plain) entering else entering.append(row.number), next }
				}
			},
	)
	{ numbers: done.numbers, entering: done.entering }
}

# What of a row makes it another thing. The number and the line also change when another thing does.
Content(k) : { kind : [Plain, Kind(k)], rest : List(U8) }

content : Level.Row(k) -> Content(k)
content = |{ at, name, kind, body, look, .. }| { kind, rest: MsgPack.encode({ at, name, body, look }) }

# The first old row from `at` on, and around the end, that is as `row` and that no new row has. Most
# rows are in the same order, so the search starts after the last match.
same : List(Content(k)), List(Try(U64, [Gone])), Content(k), U64, U64 -> Try(U64, [None])
	where [k.is_eq : k, k -> Bool]
same = |old, numbers, row, at, left|
	if left == 0 {
		Err(None)
	} else {
		i = if (at >= old.len()) 0 else at
		match (old.get(i), numbers.get(i)) {
			(Ok(was), Ok(Err(Gone))) if was.rest == row.rest and same_kind(was.kind, row.kind) => Ok(i)
			_ => same(old, numbers, row, i + 1, left - 1)
		}
	}

same_kind : [Plain, Kind(k)], [Plain, Kind(k)] -> Bool
	where [k.is_eq : k, k -> Bool]
same_kind = |a, b|
	match (a, b) {
		(Plain, Plain) => True
		(Kind(x), Kind(y)) => x == y
		_ => False
	}

# ------------------------------------------------------------ tests

# A world of crates, a player that is one value, and a number that no section names.
Chest := { at : Store.Pose3, hp : U32, row : U64 }.{
	encoder_for : _
	parser_for : _

	pose3 : Chest -> Store.Pose3
	pose3 = |b| b.at
}

TestKind := [Start, Crate({ hp : U32 }), Guard({ to : Ref })].{
	is_eq : _
	encoder_for : _
	parser_for : _
}

TestWorld : { boxes : Store(Chest), player : F32, loot : U64, starts : U64, level : Level.Built(TestKind) }

TestEvent : [NoEvent]

TestKey := [NoKey].{
	index : TestKey -> U64
	index = |_| 0
}

TestState : Game.State(TestWorld, Actions(TestKey), TestEvent, [NoCue])

boxes : Game.Lens(TestWorld, Store(Chest), b, c)
boxes = |w, b, f| {
	(a, c) = f(w.boxes, b)
	({ ..w, boxes: a }, c)
}

test_enter : Game.World(TestWorld, TestEvent, [NoCue]), Level.Row(TestKind), Level.Built(TestKind) -> Game.World(TestWorld, TestEvent, [NoCue])
test_enter = |g, row, _|
	match row.kind {
		Kind(Start) => g.edit(|w| { ..w, player: row.at.x })
		Kind(Crate({ hp })) => g.spawn3(boxes, { at: row.at, hp, row: row.number })
		_ => g
	}

test_config : {} -> Live.Config(TestWorld, TestKind, TestEvent, [NoCue])
test_config = |{}| {
	data: "Yard.rows",
	level: |w| w.level,
	start: |built, old| { boxes: Store.with_capacity3(4), player: 0, loot: 0, starts: old.starts + 1, level: built },
	enter: test_enter,
	things: [Live.things(boxes, |b| b.row, |b, row| { ..b, row })],
	sections: |{}| [Save.store3("boxes", 4, boxes), Save.part("player", |w| w.player, |w, player| Ok({ ..w, player })), Save.part("loot", |w| w.loot, |w, loot| Ok({ ..w, loot }))],
	rejoin: |{}| [],
}

wall : F32 -> Thing(TestKind)
wall = |x| Thing.wall(1, 1, 1).at(x, 0, 0)

crate : F32, U32 -> Thing(TestKind)
crate = |x, health| Thing.spawn(TestKind.Crate({ hp: health })).at(x, 0, 0)

start_at : F32 -> Thing(TestKind)
start_at = |x| Thing.spawn(TestKind.Start).at(x, 0, 0)

test_level : List(Thing(TestKind)) -> Level.Built(TestKind)
test_level = |list| Level.new({}).things(list).build()

rows_file : Level.Built(TestKind) -> List(U8)
rows_file = |built| Save.write([Save.part("rows", |r| r, |_, r| Ok(r))], built.rows())

# A game of this level after some play: each box is 10 to the right and has lost 1 hp.
played : List(Thing(TestKind)) -> TestState
played = |list| {
	built = test_level(list)
	rules = { step_ns: 1, max_steps: 1, events: 4, cues: { room: 1, window: 0 }, stores: [], phases: [], huds: [], merge: |a, _| a }
	new = Game.start(rules, { boxes: Store.with_capacity3(4), player: 0, loot: 0, starts: 1, level: built })
	first_step = Game.load(new, Game.kept(new), 1)
	Game.between(
		first_step,
		|g| built.enter_all(g, test_enter).edit(|w| { ..w, player: w.player + 100, loot: 7, boxes: w.boxes.each({}, |b, _| { ..b, at: { ..b.at, x: b.at.x + 10 }, hp: b.hp - 1 }) }),
	)
}

# The boxes as (x, hp, row), the player, the loot, and how many worlds were made.
seen : Try(TestState, Str) -> Try({ boxes : List((F32, U32, U64)), player : F32, loot : U64, starts : U64, sum : F32 }, Str)
seen = |done| done.map_ok(|{ user: w, .. }| { boxes: w.boxes.fold([], |l, _, b| l.append((b.at.x, b.hp, b.row))), player: w.player, loot: w.loot, starts: w.starts, sum: w.level.rows().fold(0, |sum, row| sum + row.at.x) })

taken : List(Thing(TestKind)), List(Thing(TestKind)) -> Try({ boxes : List((F32, U32, U64)), player : F32, loot : U64, starts : U64, sum : F32 }, Str)
taken = |old, new| seen((part(test_config({})).take)(played(old), "Yard.rows", rows_file(test_level(new))))

# A moved wall: all entities and the player go on.
expect taken([wall(0), start_at(1), crate(2, 9)], [wall(5), start_at(1), crate(2, 9)]) == Ok({ boxes: [(12, 8, 2)], player: 101, loot: 7, starts: 2, sum: 8 })

# A new wall before them: they have other row numbers.
expect taken([start_at(1), crate(2, 9), crate(3, 9)], [wall(0), start_at(1), crate(2, 9), crate(3, 9)]) == Ok({ boxes: [(12, 8, 2), (13, 8, 3)], player: 101, loot: 7, starts: 2, sum: 6 })

# The place or the kind of a crate changed: only this one starts again.
expect taken([start_at(1), crate(2, 9), crate(3, 9)], [start_at(1), crate(4, 9), crate(3, 9)]) == Ok({ boxes: [(13, 8, 2), (4, 9, 1)], player: 101, loot: 7, starts: 2, sum: 8 })
expect taken([start_at(1), crate(2, 9)], [start_at(1), crate(2, 5)]) == Ok({ boxes: [(2, 5, 1)], player: 101, loot: 7, starts: 2, sum: 3 })

# The start of the player moved.
expect taken([start_at(1), crate(2, 9)], [start_at(50), crate(2, 9)]) == Ok({ boxes: [(12, 8, 1)], player: 50, loot: 7, starts: 2, sum: 52 })

# A crate is gone, one is new, and two that are the same count apart.
expect taken([crate(2, 9), crate(3, 9)], [crate(3, 9)]) == Ok({ boxes: [(13, 8, 0)], player: 100, loot: 7, starts: 2, sum: 3 })
expect taken([crate(2, 9)], [crate(2, 9), crate(2, 9)]) == Ok({ boxes: [(12, 8, 0), (2, 9, 1)], player: 100, loot: 7, starts: 2, sum: 4 })
expect taken([crate(2, 9), crate(3, 9)], [crate(3, 9), crate(2, 9)]) == Ok({ boxes: [(12, 8, 1), (13, 8, 0)], player: 100, loot: 7, starts: 2, sum: 5 })

# Before the first step all things of the new level enter.
expect {
	new = Game.load(played([]), Game.kept(played([])), 0)
	seen((part(test_config({})).take)(Game.between(new, |g| g.edit(|w| { ..w, level: test_level([crate(2, 9)]) })), "Yard.rows", rows_file(test_level([crate(2, 9), crate(3, 9)])))) == Ok({ boxes: [(2, 9, 0), (3, 9, 1)], player: 100, loot: 7, starts: 2, sum: 5 })
}

# An entity that was gone stays gone.
expect {
	list = [crate(2, 9), crate(3, 9)]
	one_left = Game.between(played(list), |g| g.edit(|w| { ..w, boxes: w.boxes.drop_if(|b| b.row == 0) }))
	seen((part(test_config({})).take)(one_left, "Yard.rows", rows_file(test_level(list.append(wall(0)))))) == Ok({ boxes: [(13, 8, 1)], player: 100, loot: 7, starts: 2, sum: 5 })
}

# A ref in a kind has the row of its target, which is no change of the thing itself.
expect {
	lamp = Ref.of("lamp")
	guarded = |walls| Level.new({}).things(walls.concat([crate(2, 9).named(lamp), Thing.spawn(TestKind.Guard({ to: lamp }))])).build().resolve(
		|kind, ref| match kind {
			Guard({ to }) => Guard({ to: ref(to) })
			_ => kind
		},
	).rows()
	matched(guarded([]), guarded([wall(0)])) == { numbers: [Ok(1), Ok(2)], entering: [] }
}

# Over a build: the new game has the level of the build, and the file has the old rows.
expect {
	live = part(test_config({}))
	file = (live.save)(played([crate(2, 9), crate(3, 9)]))
	seen((live.load)(played([wall(0), crate(3, 9), crate(6, 9)]), file)) == Ok({ boxes: [(13, 8, 1), (6, 9, 2)], player: 100, loot: 7, starts: 2, sum: 9 })
}

# A file that does not fit changes nothing.
expect (part(test_config({})).load)(played([crate(2, 9)]), [1, 2, 3]).map_ok(|_| {}) == Err("it is no save file")
expect (part(test_config({})).take)(played([crate(2, 9)]), "Yard.rows", rows_file(test_level([])).drop_last(1)).map_ok(|_| {}).is_err()
expect {
	bad = Save.write([Save.part("rows", |r| r, |_, r| Ok(r))], test_level([crate(2, 9)]).rows().map(|r| { ..r, number: 4 }))
	(part(test_config({})).take)(played([crate(2, 9)]), "Yard.rows", bad).map_ok(|_| {}) == Err("row 0 has the number 4")
}

# A level in items: `wall(0)` alone, then the boxes with a line that counts from that of the item.
item_file : List(U8)
item_file = {
	own = |list| rows_file(test_level(list))
	number = |n| [n.to_u8_wrap(), (n // 256).to_u8_wrap(), 0, 0]
	item = |line, file| [line, 0, 0, 0].concat(number(file.len())).concat(file)
	items_head.concat([2, 0, 0, 0]).concat(item(5, own([wall(0)]))).concat(item(9, own([crate(3, 9), crate(6, 9)])))
}

expect {
	live = part(test_config({}))
	take = |bytes| (live.take)(played([wall(0), crate(3, 9)]), "Yard.rows", bytes)
	whole = seen(take(rows_file(test_level([wall(0), crate(3, 9), crate(6, 9)]))))
	cut = |n| take(item_file.take_first(n)).is_err()
	seen(take(item_file)) == whole and whole.is_ok() and cut(3) and cut(5) and cut(9) and cut(40) and cut(item_file.len() - 1) and take(item_file.append(0)).is_err()
}

# A table of the file goes into the world, and what the game makes from it with it.
TestPrice := [Price(U32)].{
	encoder_for : _
	parser_for : _
}

Shop : { prices : Table.Built(TestPrice), total : U32, sold : U32 }

price_table : List(U32) -> Table.Built(TestPrice)
price_table = |list| Table.new({}).add(list.map(|n| Table.row(TestPrice.Price(n)))).build()

sum_prices : Shop, Table.Built(TestPrice) -> Try(Shop, Str)
sum_prices = |held, prices|
	if prices.len() == 0 {
		Err("no price")
	} else {
		total = prices.rows().fold(
			0,
			|sum, x| match x.value {
				Price(n) => sum + n
			},
		)
		Ok({ ..held, prices, total })
	}

shop_part : {} -> Kit.LivePart(Shop, a, TestEvent, [NoCue])
shop_part = |{}| tables_part({
	tables: [Live.table("Prices.rows", |w| w.prices, sum_prices)],
	sections: |{}| [Save.part("sold", |w| w.sold, |w, sold| Ok({ ..w, sold }))],
	rejoin: |{}| [],
})

shop : List(U32), U32 -> Game.State(Shop, Actions(TestKey), TestEvent, [NoCue])
shop = |list, sold| {
	rules = { step_ns: 1, max_steps: 1, events: 4, cues: { room: 1, window: 0 }, stores: [], phases: [], huds: [], merge: |a, _| a }
	prices = price_table(list)
	Game.start(rules, { prices, total: 0, sold })
}

price_file : List(U32) -> List(U8)
price_file = |list| Save.write([Save.part("rows", |r| r, |_, r| Ok(r))], price_table(list).rows())

shown : Try(Game.State(Shop, Actions(TestKey), TestEvent, [NoCue]), Str) -> Try((U32, U32), Str)
shown = |done| done.map_ok(|{ user, .. }| (user.total, user.sold))

expect shown((shop_part({}).take)(shop([1], 5), "Prices.rows", price_file([2, 3]))) == Ok((5, 5))

expect (shop_part({}).take)(shop([1], 5), "Other.rows", price_file([2])).map_ok(|_| {}).is_err()

# A table that the game refuses, and bytes that are no table.
expect (shop_part({}).take)(shop([1], 5), "Prices.rows", price_file([])).map_ok(|_| {}) == Err("no price")
expect (shop_part({}).take)(shop([1], 5), "Prices.rows", [1, 2]).map_ok(|_| {}).is_err()

# Over a build: the tables of the build, and the sections of the old game.
expect {
	file = (shop_part({}).save)(shop([1], 9))
	shown((shop_part({}).load)(shop([4, 4], 0), file)) == Ok((8, 9))
}

# ------------------------------------------------------------ a map of areas

Soil := [Grass, Mud].{
	is_eq : _
	encoder_for : _
	parser_for : _
}

FieldWorld : { map : Areas.Built(Soil), boxes : List(Live.Part) }

field_map : F32, F32 -> Areas(Soil)
field_map = |x, soft| Areas.new({ side: 64, below: Soil.Grass }).add([Areas.outline(Soil.Mud, [(x, 10), (x + 10, 10), (x + 10, 20), (x, 20)]).round(1).soft(soft).at_line(7), Areas.circle(Soil.Mud, 50, 50, 4).at_line(9)])

field_part : {} -> Kit.LivePart(FieldWorld, TestKey, TestEvent, [NoCue])
field_part = |_| tables_part({
	tables: [Live.areas("Field.rows", |w| w.map, |w, map, parts| if (map.at({ x: 63, z: 63 }) == Soil.Mud) Err("mud in the corner") else Ok({ ..w, map, boxes: parts }))],
	sections: |{}| [],
	rejoin: |{}| [],
})

# The kinds at points of the world after the bytes of a file, and the number of its changed boxes.
field_after : Str, List(U8) -> Try({ mud : List(Bool), boxes : U64 }, Str)
field_after = |name, bytes| {
	rules = { step_ns: 1, max_steps: 1, events: 4, cues: { room: 1, window: 0 }, stores: [], phases: [], huds: [], merge: |a, _| a }
	game : Game.State(FieldWorld, Actions(TestKey), TestEvent, [NoCue])
	game = Game.start(rules, { map: field_map(10, 0).build(), boxes: [] })
	next = (field_part({}).take)(game, name, bytes)?
	mud_at = |x, z| next.user.map.at({ x, z }) == Soil.Mud
	Ok({ mud: [mud_at(11, 15), mud_at(31, 15), mud_at(50, 50)], boxes: next.user.boxes.len() })
}

# Rows and the text of numbers give the same map, and one area tells its old and its new box.
expect {
	rows = Save.write([Save.part("rows", |r| r, |_, r| Ok(r))], field_map(30, 0).rows())
	text = |x| "7 outline 1 0 - ${x} 10 40 10 40 20 ${x} 20\n9 circle 0 0 - 50 50 4".to_utf8()
	field_after("Field.rows", rows) == Ok({ mud: [False, True, True], boxes: 2 })
		and field_after("Field.shapes", text("30")) == Ok({ mud: [False, True, True], boxes: 2 })
		and field_after("Field.shapes", text("3e1x")).is_err()
}

# A form that the map refuses, a line with no area, and a game that refuses the map.
expect
	field_after("Field.shapes", "7 outline 1 0 - 1 1 2 2".to_utf8()).is_err()
		and field_after("Field.shapes", "8 circle 0 0 - 1 1 1".to_utf8()) == Err("line 8 has no area")
		and field_after("Field.shapes", "7 circle 0 0 - 60 60 9".to_utf8()) == Err("mud in the corner")
		and field_part({}).data == ["Field.rows", "Field.shapes"]

# The heights of the text, and a wrong one.
expect {
	height = |heights| shapes_of("7 circle 0 0 ${heights} 20 20 5".to_utf8()).map_ok(|list| field_map(10, 0).build().reshaped(list).map_ok(|b| b.heights().at(|_, _| 1, 20, 20)) ?? 99)
	height("-") == Ok(1) and height("cut:2:3") == Ok(-1) and height("raise:2:3") == Ok(3) and height("level:4:3,raise:1:3").map_ok(|h| h > 4) == Ok(True)
		and height("cut:2").is_err() and height("dig:2:3").is_err() and height("cut:x:3").is_err()
}

# A hill with other numbers.
expect {
	map = Areas.new({ side: 64, below: Soil.Grass }).add([Areas.hill({ x: 20, z: 20, radius: 5, height: 1 }).at_line(7)]).build()
	shapes_of("7 hill 0 0 - 20 30 5 -3".to_utf8()).map_ok(|list| map.reshaped(list).map_ok(|b| b.heights().at(|_, _| 1, 20, 30)) ?? 99) == Ok(-2)
}

# `Live.land` calls `changed` with a box around the samples that differ and with the new heights there, those of the
# cache beside them, and `Pending` where no cell is. The same heights again call nothing. The other cells keep their
# colliders.
LandW : { zone : Zone, ground : Ground, sim : Sim(Inline), calls : List({ boxes : List(Live.Part), inside : Try(F32, [Pending, Empty]), beside : Try(F32, [Pending, Empty]), far : Try(F32, [Pending, Empty]) }) }

land_ground : Game.Lens(LandW, Ground, b, c)
land_ground = |w, b, f| {
	(a, c) = f(w.ground, b)
	({ ..w, ground: a }, c)
}

land_sim : Game.Lens(LandW, Sim(Inline), b, c)
land_sim = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

land_zone : Game.Lens(LandW, Zone, b, c)
land_zone = |w, b, f| {
	(a, c) = f(w.zone, b)
	({ ..w, zone: a }, c)
}

land_rules : Game.Spec(LandW, {}, Zone.Change, [Nothing], Cells)
land_rules = {
	step_ns: 16666667,
	max_steps: 1,
	events: 16,
	cues: { room: 1, window: 0 },
	stores: [],
	phases: [
		Zone.phase("cells", land_zone, |w| w.zone, |_| [{ x: 16, z: 16 }], |x, cell| x.here(cell), |change| change),
		Ground.phase("ground", land_ground, land_sim, |w| w.zone, |x| x),
		Game.on("events", |g, _, _| g),
	],
	huds: [],
	merge: |_, late| late,
}

flat_land : Lane.Maker(Terrain.Scratch)
flat_land = Terrain.tile({ edge: 32, height: |_, _, _| 2, material: |_, _, _, _| 0 })

land_cells : Cells, U64 -> Cells
land_cells = |cells, left|
	match cells.next() {
		(asked, Want({ cell, stamp, .. })) if left > 0 => land_cells(asked.deliver(stamp, Lane.new(Terrain.scratch, flat_land).step(Lane.write_job([], { cell, seed: 0 })).1), left - 1)
		_ => cells
	}

expect {
	config = { dims: Flat, edge: 32, radii: [40], keep: 1, capacity: 64, in_flight: 8, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All }
	zone = Zone.new({ edge: 32, radius: 40, keep: 1, delay: 1, per_step: 1, window: 1 })
	empty = Cells.new(config) ?? crash "the cache refuses the config"
	cells = land_cells(empty.look({ x: 16, y: 0, z: 16 }, zone, 0), 64)
	cell = { level: 0, x: 0, y: 0, z: 0 }
	old = cells.data(cell, [])
	# The sample at (10, 5) m is 3 m high.
	at = 4 * (5 * 33 + 10)
	raised = [0.U64, 1, 2, 3].fold(old, |d, k| d.set(at + k, (3.F32).to_bits().shr_zf_wrap(k.to_u8_wrap() * 8).to_u8_wrap()) ?? [])
	begun : LandW
	begun = { zone, ground: Ground.new({}), sim: Sim.start({ ..Phys.config(32), geometry_cap: 32 }, Inline.new([])) ?? crash "the CPU world refuses the config", calls: [] }
	start = List.repeat({}, 6).fold(Game.start(land_rules, begun), |state, _| Game.one(land_rules, state, {}, cells).0).user
	made : Live.Land(LandW)
	made = Live.land({
		ground: land_ground,
		sim: land_sim,
		changed: |w, parts, height| { ..w, calls: w.calls.append({ boxes: parts, inside: height(10, 5), beside: height(-1, 5), far: height(5000, 5) }) },
	})
	after = (made.take)(start, cells, [{ cell, data: raised }])
	after.calls == [{ boxes: [{ min: { x: 9, z: 4 }, max: { x: 11, z: 6 } }], inside: Ok(3), beside: Ok(2), far: Err(Pending) }]
		and (made.take)(start, cells, [{ cell, data: old }]).calls.is_empty()
		and start.ground.count() > 1 and after.ground.count() == start.ground.count() - 1
}
