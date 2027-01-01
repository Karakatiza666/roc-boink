import assets.Handle
import assets.Library
import assets.Pack
import core.Audio
import core.Controls
import core.Ctx
import core.Encoder
import core.Frame
import core.GpuDevice
import core.Io
import core.Lens
import core.Render
import core.Saves
import debug.Debug
import devmode.DevMode
import draw.Draw
import draw.Models
import draw.Pen
import gpu.Gfx
import input.Actions
import input.Bindings
import input.Mapper
import input.Rumble
import input.Source
import phys.Phys
import rb.Cues
import rb.Game
import sound.Mix
import sound.Speakers
import stage.Mood
import stage.Quality
import stage.Stage
import stream.Cells
import stream.Zone
import terrain.HeightTable
import terrain.Terrain
import terrain.Water
import text.Book
import troops.Troops
import Extra
import Held
import RoccoAssets
import RoccoFrame
import RoccoGpu
import RoccoHeights
import RoccoInput
import RoccoLand
import stream.Grid as StreamGrid
import RoccoMade
import RoccoNet
import RoccoObjects
import RoccoSound
import RoccoText
import Show
import ShowArt

## The frame loop and the load task of a game. The game writes its world, its `Game.Spec`, its
## keys, and a function `show`. `Kit` does the rest.
##
## ```roc
## spec : Kit.Spec(W, Act, Ev, Cue)
## spec = { canvas: "board", scenery: Scenery.game, keys, game, start, show }
##
## Model : { kit : Kit(W, Act, Ev, Cue) }
##
## kit : Lens(Model, Kit(W, Act, Ev, Cue))
## kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })
##
## loop : Frame.Loop(Model)
## loop = Kit.loop(spec, "kit", kit)
##
## main = App.{ init!, view, game: loop }
##
## init! = |_, ctx| { kit: Kit.start!(ctx, spec, kit) }
## ```
##
## The game waits until its packs are loaded (`status`). The view reads the world at
## `kit.game.user`, under the labels `kit.game.user.NAME` of the stores and the HUD numbers.
##
## A game that needs another order writes its own turn from `step`, `show` and `quiet`, and gives
## it to `Frame.loop`. `turn` is the example. The fields are those of the engine packages, so
## such a turn can also work on one of them, or do without `Kit`.
Kit(w, a, ev, c) := {
	game : Game.State(w, Actions(a), ev, c),
	library : Library,
	art : Show.Art,
	enc : Encoder,
	devices : List(U8),
	events : List(Phys.Event),

	## Whether the load has ended. The simulation runs when it is `Ready`.
	status : Kit.Status,

	## The last problem of the device, a command list or a pack that a running game loads. "" for
	## none.
	fault : Str,

	## Whether the last mode that `mode` got is `Paused`. The view can read it to show a menu.
	paused : Bool,

	# Engine: what the last turn changed: nothing, `fault` or `paused` for the view, or the room of `net`
	# for the task that sends. Then the loads that run side by side, and whether the game asked for
	# storage that the browser keeps.
	told : [Nothing, View, Net],
	branches : List(RoccoAssets.Branch),
	kept : Bool,

	# Whether the spec has `packs`.
	loads : Bool,

	# Engine: the state of `debug`, `ground` and `troops`.
	extra : Extra,

	# Engine: what a turn takes out of its place, changes and puts back. As fields of the kit these are
	# 1.4 KB on wasm32 that each turn copies into the new model, also in a game that uses few of them.
	parts : Held(Kit.Parts(a)),

	# Engine: the `game` of the spec. A turn that reads the lists of a spec makes them again;
	# the lists of this box are not made again.
	rules : Box(Game.Spec(w, Actions(a), ev, c, RoccoFrame.Lent)),
}.{

	## Engine: the parts that a turn changes in place. A game that keeps one of them makes the next turn
	## copy its lists. So a game reads `pads_lost` and `installed`, which are safe to keep.
	Parts(a) : { bindings : Bindings(a), mapper : Mapper(a), speakers : Speakers, rumble : Rumble, stage : Stage, models : Models, cells : Cells, land_files : RoccoLand.State }

	## A gamepad of the player went away in the last frame: a time to pause, in `control`.
	pads_lost : Kit(w, a, ev, c) -> Bool
	pads_lost = |k| k.parts.get().mapper.pads_lost()

	## The keys in force: those of the spec with the changes of the player on top.
	## `Rebind.to_text(k.keys())` is only the changes, for a save. A game can keep the value, because
	## no turn changes it.
	keys : Kit(w, a, ev, c) -> Bindings(a)
	keys = |k| k.parts.get().bindings

	## `Mapper.listening` and `Mapper.heard`: the wait for the new key of `rebind`, which
	## `k.input(|m| m.listen(AnyDevice))` starts, and the key that came.
	listening : Kit(w, a, ev, c) -> Bool
	listening = |k| k.parts.get().mapper.listening()

	heard : Kit(w, a, ev, c) -> Source.Source
	heard = |k| k.parts.get().mapper.heard()

	## The GPU objects of the picture, once the kit is `Ready`. A load task of the game that makes its
	## own GPU objects, such as those of `particles`, needs them.
	installed : Kit(w, a, ev, c) -> Stage.Parts
	installed = |k| k.parts.get().stage.installed()

	## `Loading` has the loaded part of the packs, 0 to 1.
	Status := [Loading(F32), Ready, Failed(Str)].{
		is_eq : _
	}

	## An optional part of `Kit` is a field that holds the code of the part, such as
	## `sounds: Speakers.take`. The wasm of a game without the field does not have that code.
	##
	## | Field | Content |
	## | --- | --- |
	## | `canvas` | the name of the canvas: `<canvas data-gpu="NAME">` |
	## | `scenery` | write `Scenery.game`, the module that the plugin `scenery` makes of the files `scenery/*.toml`. `show` calls `s.scenery(Scenery.day)` after `eye`. The game starts with `[quality.desktop]`: the app of a phone calls `drawn(Scenery.phone)` on the kit. Without the field the picture is 2D on black |
	## | `veil` | write `Stage.veil_over(cells)`: a veil over the ground, in cells |
	## | `start` | the world at the start, with room in its stores |
	## | `open!` | the world, when it needs a task, such as a physics service. `start` then gives an empty one |
	## | `models` | write `Kit.draw_models`. A quality without `flat = true` needs this field: a 3D game without models writes `Kit.no_models` |
	## | `packs` | `Kit.packs` with the packs that the first scene needs, `Kit.packs([])` when packs only load later |
	## | `library` | the room for all packs, and the list of the packs that load later. The default takes 16 MB of the GPU: a game for phones gives what its packs need |
	## | `words`, `text_of` | the images and texts, and the text of a key. The default is `Book.tiny`, with keys as texts |
	## | `font_files` | write `Book.file_sheet` when a font of `words` is a `File` |
	## | `sounds` | write `Speakers.take`. It plays the cues, whose type has `sound : c -> Speakers.Say` |
	## | `mix` | the buses. The default is `Mix.standard`. Audio opens when the spec has `sounds` or `mix` |
	## | `rumble` | write `Rumble.take`. The cue type has `rumble : c -> Rumble.Say` |
	## | `control` | runs before the steps of each frame, also in a pause, for a change of `mode` or `input`: a key that pauses the game, or a context of the keys that is on in a menu. The steps of the frame have the new mode, and the actions from before it |
	## | `told` | runs before `control` for each text that the page sent with `Frame.tell!`: a button of the page that starts the game or changes the mode. With a write of the page into the kit instead, a tape of the game does not replay |
	## | `debug` | write `Kit.debug(tools, ink)`: the debug panel. Open it with `with_panel`, from `control` or a button of the page |
	## | `no_gpu` | write `Kit.run_without_gpu`. A game with no GPU then gets `Ready` all the same, for tests and servers |
	## | `contexts` | runs before the actions of each turn, also in a pause, to turn contexts of the keys on and off from the controls, such as the pointer lock: `\|m, c\| m.turn_on(look, Look, c.pointer_locked())` |
	## | `view` | what one player sees and does with no step: a camera, a selection, the gestures of the mouse or the fingers. It runs once in each frame, after the steps. `eye.frame` has the size, the controls and the time, and `eye.alpha` is where the picture is between the last two steps (`Store.fold_drawn3`). It writes into fields of the world that no save reads. A phase reads them only to take a command of the player |
	## | `passes` | GPU work of each frame: smoke, sparks, a cloth. It gets the world and the encoder of the frame, writes the passes that run before the picture, and gives both back: `\|w, pen, eye, cues\| (w1, pen1)`. It runs after `view`, once in each frame that draws. `show` then draws from the buffers. `cues` has what all steps of the frame told, so a frame with three steps has the smoke of each shot |
	## | `objects` | write `Kit.objects({ of, put, make! })`: the GPU objects that only this game draws with, such as marks or a small map (`RoccoObjects`). `Kit` makes them in the load, and gives them to each new world. Before that, and with no GPU, the world has those of `start`, such as `Marks.no_handles`, which draw nothing |
	## | `menu` | the actions that move the focus of the page: `\|out, acts\| Menu.write(out, acts, [(Up, Up), ..])` |
	## | `room` | instances of models and voices at once, before a list grows. The default is 4,096 and 64 |
	## | `stream` | the cells of a large world and its `Zone`. `from`: write `Kit.workers(lanes!)` for cells that workers make, where `lanes!` opens the workers and gives their ports, or `Kit.land(Vale.vale)` for a land that the plugin `assets` baked. For a map of a fixed size write `stream: Kit.made_land(..)` in place of the record. `seed`: of the world, for the workers. Another seed makes another world, and the old cells go at once. `looks`: write it in place of `seed` when the number changes only how the cells look, such as snow or a season. Each cell then stays in the picture until its new one is here. No step may read what differs. `ground`: write `Kit.ground` with the config of `Terrain`, and call `Show.terrain`. `water`: write `Kit.water`, and call `Show.water` after it |
	## | `heights` | write `Kit.heights(Vale.land, { of, put })`, with a `HeightTable` of `terrain` in the world: the heights of the whole land, for steps far from the loaded cells. `start` gives `HeightTable.none`. The game is `Ready` when all heights are there, and `Kit` gives them to each new world. The README of `terrain` has the memory for each size of land |
	## | `troops` | write `Kit.troops({ figures: 4096, fallen: 8192 })` for crowds of animated figures, and call `Show.troops` and `Show.fallen` |
	## | `net` | `RoccoNet.part` with the room of a match with other players. `Kit.online!` in `init!` then keeps its line to the relay |
	Spec(w, a, ev, c) : {
		canvas : Str,
		scenery ?: Quality.Game,
		veil ?: [NoVeil, Veil({} -> Stage.VeilPart)],
		keys : Bindings(a),
		game : Game.Spec(w, Actions(a), ev, c, RoccoFrame.Lent),
		start : {} -> w,
		show : w, Show -> Show,
		open! ?: Io({}) => Try(w, Str),
		models ?: Kit.ModelsPart(Kit(w, a, ev, c)),
		packs ?: Kit.Packs(w, a, ev, c),
		library ?: Library.Config,
		words ?: Book.Spec,
		text_of ?: Str -> Str,
		font_files ?: RoccoText.Metrics,
		sounds ?: Speakers, Library, Cues(c) -> Speakers,
		mix ?: Mix,
		rumble ?: Rumble, Cues(c) -> Rumble,
		control ?: Kit(w, a, ev, c), Actions(a) -> Kit(w, a, ev, c),
		told ?: Kit(w, a, ev, c), Str -> Kit(w, a, ev, c),
		debug ?: Kit.DebugPart(w, a, ev, c),
		no_gpu ?: Kit.NoGpuPart(Kit(w, a, ev, c)),
		menu ?: List(U8), Actions(a) -> List(U8),
		view ?: w, Actions(a), Kit.Eye -> w,
		passes ?: w, Encoder, Kit.Eye, Cues(c) -> (w, Encoder),
		objects ?: Kit.ObjectsPart(w, Kit(w, a, ev, c)),
		contexts ?: Mapper(a), Controls -> Mapper(a),
		room ?: { models : U64, voices : U64 },
		stream ?: Kit.CellStream(w, Kit(w, a, ev, c)),
		heights ?: Kit.HeightsPart(w, Kit(w, a, ev, c)),
		troops ?: Kit.TroopsPart(Kit(w, a, ev, c)),
		live ?: [Off, On(Kit.LivePart(w, a, ev, c))],
		net ?: RoccoNet.Part(w),
	}

	## The GPU objects of the game itself. Make it with `objects`.
	ObjectsPart(w, s) : {
		make! : RoccoGpu.Screen(s), Stage.Config, Stage.Parts => Try({}, Str),
		# The new world with the objects of the old one.
		keep : w, w -> w,
	}

	## `of` reads the objects from the world and `put` writes them. `make!` makes them, in the load.
	objects : { of : w -> made, put : w, made -> w, make! : RoccoObjects(Kit(w, a, ev, c)) => Try(made, Str) } -> Kit.ObjectsPart(w, Kit(w, a, ev, c))
	objects = |{ of, put, make! }| {
		make!: |screen, config, parts| {
			made = make!(RoccoObjects.new(screen, config, parts))?
			screen.device.host().write!(
				|k| {
					{ user, events, cues, engine } = k.game
					{ ..k, game: { user: put(user, made), events, cues, engine } }
				},
			)
			Ok({})
		},
		keep: |old, next| put(next, of(old)),
	}

	## The heights of a whole land in the world. Make it with `heights`.
	HeightsPart(w, s) : {
		start! : ({} -> Io(s)) => {},
		join! : ({} -> Io(s)) => Try({}, Str),
		# `Kit.idle`, with the packs and the heights in the part that is loaded. A pack writes the part without the
		# heights, and the turn of the same picture comes after that.
		idle : s, Frame.Input -> s,
		# The new world with the heights of the old one.
		keep : w, w -> w,
	}

	## `of` reads the table from the world and `put` writes it.
	heights : Handle.Land, { of : w -> HeightTable, put : w, HeightTable -> w } -> Kit.HeightsPart(w, Kit(w, a, ev, c))
	heights = |handle, { of, put }| {
		start!: |io_of| RoccoHeights.start!(io_of({}), handle, { table: |k| of(k.game.user), put: |k, table| with_user(k, |w| put(w, table)), branches: branches_of }),
		join!: |io_of| RoccoAssets.join!(io_of({}), branches_of, RoccoHeights.key),
		idle: |k0, i| {
			k = Kit.idle(k0, i)
			match k.status {
				Loading(old) => {
					(files, blocks) = (k.library.progress(0), of(k.game.user).loaded())
					part = done_part({ ..files, done: files.done + blocks.done, total: files.total + blocks.total })
					if (part == old) k else { ..k, status: Loading(part), told: View }
				}
				_ => k
			}
		},
		keep: |old, next| put(next, of(old)),
	}

	## A frame that is about to be drawn, for `view` and `passes`.
	Eye : { frame : Frame.Input, alpha : F32 }

	# A part that the spec leaves out costs a game nothing under these rules (tests/rocco/parts.py):
	# - The field holds the code itself, and the branch of its `match` starts with a call of it. The
	#   compiler knows that there is no such function and drops the branch. Work before the call stays.
	# - Its state is in `Extra.Parts`, not in a field of `Kit` or `Show`. A field there makes every game
	#   about 3 KB larger.
	# - No function of a part gets `io` of the load. The type of that `io` becomes another one, and the
	#   compiler makes the text code twice, 15 to 26 KB. `screen.device.host()` gives the same `io`, and a
	#   part that runs with no GPU gets a function for it: `|{}| io`.
	# - No function of a part goes into a `Box`: the compiler does not see that nothing makes it.

	## The code that makes the GPU objects of `Models` and draws them: `draw_models` or `no_models`.
	ModelsPart(s) : {
		on : Bool,
		built_in : Library -> Library,
		shapes : Stage.Config, Library.Config -> List(Gfx.Shape),
		make! : RoccoGpu.Screen(s), Stage.Config, Stage.Parts, Library.Config => Try(Models.Handles, Str),
		sheet_kit : RoccoAssets.SheetKit,
		draw : Models, Stage, Models.Handles -> (Models, Stage),
	}

	draw_models : Kit.ModelsPart(s)
	draw_models = {
		on: Bool.True,
		built_in: |library| library.builtin(Models.built_in({})),
		shapes: |config, room| Models.kit(config, room).shapes,
		make!: make_models!,
		sheet_kit: Models.sheet_kit,
		draw: Models.draw,
	}

	## For a picture in 3D that shows no models.
	no_models : Kit.ModelsPart(s)
	no_models = {
		on: Bool.False,
		built_in: |library| library,
		shapes: |_, _| [],
		make!: |_, _, _, _| Ok(no_handles),
		sheet_kit: RoccoAssets.no_sheets,
		draw: |all, stage, _| (all.skip(), stage),
	}

	## The packs of the first scene, and the code that loads packs. Make it with `packs`.
	Packs(w, a, ev, c) : {
		first : List(Handle.Pack),
		index! : Io(Kit(w, a, ev, c)) => Try(Pack.Index, Str),
		open! : Io(Kit(w, a, ev, c)), List(Handle.Pack) => Try({}, Str),
		load! : Io(Kit(w, a, ev, c)), List(Handle.Pack), RoccoAssets.To(Kit(w, a, ev, c)) => Try({}, Str),
	}

	## Engine: the load of a pack, or of large levels of its textures.
	Job : [Whole(Library.Job), Large(Library.Detail)]

	packs : List(Handle.Pack) -> Kit.Packs(w, a, ev, c)
	packs = |first| { first, index!: pack_index!, open!: open_packs!, load!: load_packs! }

	## A world in cells. Write the record, or make it with `made_land`.
	CellStream(w, s) : { cells : Cells.Config, zone : w -> Zone, seed ?: w -> U64, looks ?: w -> U64, from : Kit.CellSource(s), ground ?: Kit.GroundPart(s), water ?: Kit.WaterPart(s) }

	## Where the cells of a streamed world come from. Make it with `workers` or `land`.
	CellSource(s) : {
		is_open : Cells -> Bool,
		# The ports of the lanes, the cells that have content, and the task that loads cells.
		open! : Io({}), Cells.Config => Try(Kit.Opened(s), Str),
		# The answers of the load task go into the cache and the tiles.
		take : RoccoLand.State, Cells, Extra, Stage -> (RoccoLand.State, Cells, Stage),
	}

	Opened(s) : { cells : Cells.Config, load! : Io(s), RoccoLand.Desk(s) => {} }

	## Workers make the cells: `Kit.workers(|io| RoccoWorker.open_cells!(io, maker, 2))`.
	workers : (Io({}) => Try(List(U32), Str)) -> Kit.CellSource(s)
	workers = |lanes!| {
		is_open: |cells| !cells.lane_ports().is_empty(),
		open!: |io, cells| {
			lanes = lanes!(io)?
			Ok({ cells: { ..cells, lanes }, load!: |_, _| {} })
		},
		take: |state, cells, _, stage| (state, cells, stage),
	}

	## The cells of a land from its files, which load by distance. A file that fails to load is asked
	## again, and `Show.trouble` tells the player. `cells.edge` is that of the land, and `cells.radii`
	## has at most as many levels.
	land : Handle.Land -> Kit.CellSource(s)
	land = |handle| { is_open: |cells| cells.has_only(), open!: |io, cells| RoccoLand.open!(io, handle, cells), take: RoccoLand.take }

	## The ground of a map of a fixed size, from (0, 0) to (`width`, `depth`) in metres: `stream: Kit.made_land(..)`,
	## and `Show.terrain` in `show`. `height` gives the height at (x, z), and the steps of the game can call
	## the same function. `material` gives the number of an entry of `materials`, of 1 to 64. The turns make the
	## tiles, four in each and the coarse ones first, so there is no service in `App`. `Kit.workers` is for a world
	## with no border, or for a function that takes milliseconds for a tile. `water: Kit.water` is for lakes,
	## rivers or a sea (`Show.water`). `ground` is for another kind of
	## ground than `Kit.ground`, such as `Kit.painted_ground(|_, { level, .. }| map.picture({ look, level }))` for a map of `areas`.
	made_land : { width : F32, depth : F32, height : (F32, F32 -> F32), material : (F32, F32 -> U8), materials : List(Terrain.Material), ground ?: (Terrain.Config -> Kit.GroundPart(Kit(w, a, ev, c))), water ?: Kit.WaterPart(Kit(w, a, ev, c)) } -> Kit.CellStream(w, Kit(w, a, ev, c))
	made_land = |fixed| {
		{ width, depth, height, material, materials, .. } = fixed
		made = { width, depth, height, material }
		cells = RoccoMade.cells(made)
		conf = { edge: RoccoMade.edge, slots: cells.capacity, materials }
		zone = |_| RoccoMade.zone
		from = {
			is_open: |open| open.has_only(),
			open!: |_, of| Ok({ cells: { ..of, only: These(RoccoMade.keys(made, of.radii.len())) }, load!: |_, _| {} }),
			take: |state, open, extra, stage| RoccoMade.take(made, state, open, extra, stage),
		}
		soil = match fixed.?ground {
			Ok(other) => other(conf)
			Err(_) => Kit.ground(conf)
		}
		match fixed.?water {
			Ok(part) => { cells, zone, from, ground: soil, water: part }
			Err(_) => { cells, zone, from, ground: soil }
		}
	}

	## The terrain of a streamed world. Make it with `ground`.
	GroundPart(s) : {
		conf : Terrain.Config,
		# With no GPU objects it draws nothing: the ground before the load, and with no GPU.
		new : Terrain.Config -> Terrain,
		# The bytes of the paint, for `boink dev`.
		data : Stage.Config, Mood.Now -> List(U8),
		shapes : Stage.Config, Mood.Now, Terrain.Config -> List(Gfx.Shape),
		make! : RoccoGpu.Screen(s), Stage.Config, Mood.Now, Stage.Parts, Terrain.Config => Try({}, Str),
		take : Extra, Cells, Frame.Arrivals, Stage -> (Cells, Stage),
	}

	## The tiles of `terrain` in the cells of `stream`. `slots` of the config is at least the
	## `capacity` of the cells.
	ground : Terrain.Config -> Kit.GroundPart(Kit(w, a, ev, c))
	ground = |conf| {
		conf,
		new: Terrain.new,
		data: |_, _| [],
		shapes: |config, _, of| Terrain.kit(config, of).shapes,
		make!: |screen, config, _, parts, of| make_ground!(screen, config, parts, of),
		take: take_ground,
	}

	## The texels of a painted ground in the quality of the picture (`[quality.phone]`), for `Areas.Built.textured`.
	Detail : { level : U32, relief : U32, finest : F32 }

	## `ground` with colours from a paint function on the GPU (`Terrain.painted`): for the field
	## `ground` of `made_land`, or `Kit.painted_ground(paint)(config)` for a streamed world:
	## `Kit.painted_ground(|now, { level, .. }| map.picture({ look: |k| Scenery.ground(k).look(now), level }))`.
	## The picture calls `Show.painted_terrain` in place of `Show.terrain`, or it has no paint.
	## `Show.repaint_ground` writes a part of the data again. In `boink dev` there is room for a map that gets
	## three times as many points (`Live.areas`).
	## Let the function name a constant of a module, such as `Map.picture`. A release has several copies of a value that
	## the function captures: 2.5 MB for the map of 512 m of `examples/banners`.
	painted_ground : (Mood.Now, Kit.Detail -> { data : List(U8), source : Str, level : U32, rough : F32, ..o }) -> (Terrain.Config -> Kit.GroundPart(Kit(w, a, ev, c)))
	painted_ground = |paint|
		|conf| {
			layer = |config, now| {
				{ data, source, level, rough, .. } = paint(now, config.ground)
				{ data, source, level, rough }
			}
			{
				conf,
				new: Terrain.new,
				data: |config, now| layer(config, now).data,
				shapes: |config, now, of| Terrain.painted(Terrain.kit(config, of), layer(config, now)).shapes,
				make!: |screen, config, now, parts, of| {
					made = layer(config, now)
					make_painted!(screen, config, parts, of, { ..made, data: with_dev_room(made.data) })
				},
				take: take_ground,
			}
		}

	## `painted_ground` for areas with textures (`Areas.Built.textured`), with `look` and `soil` of `Scenery.ground`. The
	## picture calls `Show.textured_terrain` with the model of the ground in place of `Show.terrain`. The spec needs
	## `models: Kit.draw_models` and the pack of the model.
	textured_ground : (Mood.Now, Kit.Detail -> { data : List(U8), source : Str, level : U32, relief : U32, ..o }) -> (Terrain.Config -> Kit.GroundPart(Kit(w, a, ev, c)))
	textured_ground = |paint|
		|conf| {
			layer = |config, now| {
				{ data, source, level, relief, .. } = paint(now, config.ground)
				{ data, source, level, relief }
			}
			{
				conf,
				new: Terrain.new,
				data: |config, now| layer(config, now).data,
				shapes: |config, now, of| Terrain.textured(Terrain.kit(config, of), layer(config, now), Models.sheet_slots).shapes,
				make!: |screen, config, now, parts, of| {
					made = layer(config, now)
					make_textured!(screen, config, parts, of, { ..made, data: with_dev_room(made.data) })
				},
				take: take_ground,
			}
		}

	## The water of `terrain`, for the field `water` of a stream. `Show.water` gets the bodies.
	WaterPart(s) : { shapes : Stage.Config -> List(Gfx.Shape), make! : RoccoGpu.Screen(s), Stage.Config => Try({}, Str) }

	water : Kit.WaterPart(Kit(w, a, ev, c))
	water = { shapes: |config| Water.kit(config).shapes, make!: make_water! }

	## The crowds of the package `troops`. Make it with `troops`.
	TroopsPart(s) : {
		figures : U64,
		conf : Troops.Config,
		new : U64 -> Troops,
		shapes : Stage.Config, Troops.Config -> List(Gfx.Shape),
		make! : RoccoGpu.Screen(s), Stage.Config, Troops.Config => Try({}, Str),
		begin : Extra, F32 -> Extra,
		draw : Extra, Stage, Library, Show.Art -> (Extra, Stage),
	}

	## `figures`: the figures of a picture before the lists grow. `fallen`: the bodies that the field holds,
	## the number that `Fallen.new` gets. The packs are those of `packs`, and the spec needs `models: Kit.draw_models`.
	troops : { figures : U64, fallen : U32 } -> Kit.TroopsPart(Kit(w, a, ev, c))
	troops = |{ figures, fallen }| { figures, conf: { fallen }, new: Troops.new, shapes: |config, of| Troops.kit(config, of, no_handles).shapes, make!: make_troops!, begin: begin_troops, draw: draw_troops }

	## The debug panel of the package `debug`. Make it with `debug`.
	DebugPart(w, a, ev, c) : {
		tools : Debug.Spec(w),
		ink : Book.InkId,
		new : Game.Spec(w, Actions(a), ev, c, RoccoFrame.Lent) -> Debug.State,
		turn : Extra, Game.State(w, Actions(a), ev, c), Frame.Input -> (Extra, Game.State(w, Actions(a), ev, c)),
		paint : Extra, Debug.Spec(w), Book.InkId, Stage, Show.Art, Game.State(w, Actions(a), ev, c) -> Stage,
		groups : Extra -> U64,
	}

	## What the panel can see and change (`tools`), and an ink of the book in which every ASCII
	## character has a picture, such as the ink "tiny" of `Book.tiny`.
	debug : Debug.Spec(w), Book.InkId -> Kit.DebugPart(w, a, ev, c)
	debug = |tools, ink| { tools, ink, new: Debug.new, turn: debug_turn, paint: debug_paint, groups: |extra| Debug.drawn_groups(panel_of(extra)) }

	## How a game goes on after a change while `boink dev` runs. Make it with `Live.level` or
	## `Live.tables` of the package `live`. `save` and `load` take the game over a new build
	## (`Kit.keep`). `take` puts a new level or table into the game that runs: a file of `assets/`
	## that `data` names has it, and `take` gets that name. An empty file means that the value of
	## the build is the newest.
	LivePart(w, a, ev, c) : {
		data : List(Str),
		save : Game.State(w, Actions(a), ev, c) -> List(U8),
		load : Game.State(w, Actions(a), ev, c), List(U8) -> Try(Game.State(w, Actions(a), ev, c), Str),
		take : Game.State(w, Actions(a), ev, c), Str, List(U8) -> Try(Game.State(w, Actions(a), ev, c), Str),

		## The game with other heights in these cells of level 0, before the cache has them. `None`: it has no
		## `Live.land`.
		land : DevMode.Part([None, Land((Game.State(w, Actions(a), ev, c), Cells, List({ cell : StreamGrid.Cell, data : List(U8) }) -> Game.State(w, Actions(a), ev, c)))]),
	}

	## The field `keep` of `App`: `boink dev` builds a change, and the game goes on from where it
	## was. It needs `live` in the spec. The other parts of the model start as new. Give it a name
	## of its own with a type, as `loop`, and a release build has no byte of it:
	##
	##     keep : Ctx.Keep(Model)
	##     keep = Kit.keep(spec, kit)
	keep : Kit.Spec(w, a, ev, c), Lens(m, Kit(w, a, ev, c)) -> Ctx.Keep(m)
	keep = |spec, lens|
		# With this branch a release build has no code of `keep_of`.
		match DevMode.only(|{}| keep_of(spec, lens)) {
			On(made) => made
			Off => { save: |_| Err(""), load: |_, _| Err("") }
		}

	## The code for a game with no GPU. Such a game steps as with a GPU and draws nothing, so its
	## state is the same. It loads no models, packs, texts or audio, and `fault` says why.
	NoGpuPart(s) : { enter! : Io(s), Stage.Config, Str => {} }

	run_without_gpu : Kit.NoGpuPart(Kit(w, a, ev, c))
	run_without_gpu = { enter!: enter_without_gpu! }

	## The loop for the field `game` of `App`. `at` is the path of the `Kit` in the model.
	## Give the loop a name of its own with a type, as above: the compiler makes such a constant
	## once. A call inside `App.{ .. }` runs in each turn, with 7 more allocations.
	## Give it the spec of `start!`.
	loop : Kit.Spec(w, a, ev, c), Str, Lens(m, Kit(w, a, ev, c)) -> Frame.Loop(m)
	loop = |spec, at, lens| {
		# A constant that holds lists makes them again in each call, so the turn holds none.
		rest = without_lists(spec)
		turned = match DevMode.only(|{}| |k| Kit.checked(rest.?scenery.is_ok(), k)) {
			On(check) => |k, i| check(Kit.turn(rest, Kit.relanded(rest, k), i))
			Off => |k, i| Kit.turn(rest, k, i)
		}
		Frame.loop(RoccoFrame.spec(spec.canvas, at, spec.game), lens, turned, Kit.out)
	}

	## The kit for the model, in `init!`. It starts the load task.
	start! : Ctx(m), Kit.Spec(w, a, ev, c), Lens(m, Kit(w, a, ev, c)) => Kit(w, a, ev, c)
	start! = |ctx, spec, lens| {
		# A task with the lists of the model would share them, which the check host tells.
		rest = without_lists(spec)
		ctx.latest!(task_key, |io| Kit.load!(io.focus(lens), rest))
		Kit.new(spec)
	}

	## The kit with another quality than `[quality.desktop]`, such as `Kit.start!(ctx, spec, kit).drawn(Scenery.phone)`.
	drawn : Kit(w, a, ev, c), Quality -> Kit(w, a, ev, c)
	drawn = |k, quality| { ..k, art: k.art.with_quality(quality.index() + 1) }

	## Another quality while the game runs, for a menu of the player. The GPU objects are made again, so the game
	## stands still until `Ready`. The world stays.
	redraw! : Io(m), Kit.Spec(w, a, ev, c), Lens(m, Kit(w, a, ev, c)), Quality => {}
	redraw! = |io, spec, lens, quality| {
		io.write!(|m| lens.modify(m, |k| k.drawn(quality)))
		Kit.restart!(io, spec, lens)
	}

	## Load again, after `Failed` or a lost device. The world stays.
	restart! : Io(m), Kit.Spec(w, a, ev, c), Lens(m, Kit(w, a, ev, c)) => {}
	restart! = |io, spec, lens| {
		rest = without_lists(spec)
		io.latest!(task_key, |io2| again!(io2.focus(lens), rest))
	}

	## Keep the line of the room in `net` of the spec to a relay. Call it once in `init!`, after `start!`.
	## The line opens when the game enters a room, and a lost one opens again. `url`: the address of the
	## relay, read for each new line. `open!`: `|io, url| WebSocket.connect!(io, { url: url })` of the platform.
	online! : Ctx(m), Kit.Spec(w, a, ev, c), Lens(m, Kit(w, a, ev, c)), { url : m -> Str, open! : Io(m), Str => Try({ conn : conn, ..o }, e) } => {}
		where [
			conn.send! : conn, [Text(Str), Binary(List(U8))] => Try(conn, e),
			conn.receive_within! : conn, U64 => Try((conn, [Message([Text(Str), Binary(List(U8))]), TimedOut]), e),
			conn.close! : conn, U16, Str => Try(conn, e),
		]
	online! = |ctx, spec, lens, { url, open! }|
		match spec.?net {
			Ok({ line, .. }) => {
				room = |m| (line.room)(lens.read(m).game.user)
				over_room = |m, f| lens.modify(m, |k| { ..k, game: { ..k.game, user: (line.over_room)(k.game.user, f) } })
				ctx.latest!(
					online_key,
					|io| {
						io.when!(|m| if (lens.read(m).status == Ready) Ok({}) else Err(Loads))?
						RoccoNet.keep!(io, ctx, { room, over_room, url }, open!)
					},
				)
			}
			Err(MissingField) => {}
		}

	## Start a new game with this world. The clock starts at 0, and the cells of the old world
	## are dropped.
	play : Kit(w, a, ev, c), Kit.Spec(w, a, ev, c), w -> Kit(w, a, ev, c)
	play = |k, spec, w1| {
		{ ..k, game: Game.start(Box.unbox(k.rules), with_objects(spec, k.game.user, w1)), parts: k.parts.edit(|p| { ..p, cells: cells_for(spec, p.cells, w1) }) }
	}

	## Load a save: `read` makes the game from the one that runs, with `Reload.game` of the
	## package `game` or `Save.read_game` of `save`. After an error the old game goes on. The
	## cells of the old world are dropped.
	reload : Kit(w, a, ev, c), Kit.Spec(w, a, ev, c), (Game.State(w, Actions(a), ev, c) -> Try(Game.State(w, Actions(a), ev, c), err)) -> Try(Kit(w, a, ev, c), err)
	reload = |k, spec, read| {
		next = with_game(k, spec, read)?
		Ok({ ..next, parts: next.parts.edit(|p| { ..p, cells: cells_for(spec, p.cells, next.game.user) }) })
	}

	world : Kit(w, a, ev, c) -> w
	world = |k| k.game.user

	## Pause, slow motion and single steps.
	mode : Kit(w, a, ev, c), Game.Mode -> Kit(w, a, ev, c)
	mode = |k, m| { ..k, game: Game.set_mode(k.game, m), paused: m == Paused }

	## Change the settings of the input, such as `Mapper.turn_on` of a context.
	input : Kit(w, a, ev, c), (Mapper(a) -> Mapper(a)) -> Kit(w, a, ev, c)
	input = |k, f| { ..k, parts: k.parts.edit(|p| { ..p, mapper: f(p.mapper) }) }

	## Change the keys of the player, with `Rebind.rebind` for one key or `Rebind.from_text` for a
	## save. `play` and `reload` keep the change.
	rebind : Kit(w, a, ev, c), (Bindings(a) -> Bindings(a)) -> Kit(w, a, ev, c)
	rebind = |k, f| { ..k, parts: k.parts.edit(|p| { ..p, bindings: f(p.bindings) }) }

	## Change the debug panel, and the game with it: `k.with_panel(Debug.toggle)` opens or closes it,
	## `k.with_panel(|s, g| (s, Debug.nudge(s, tools, g, 1)))` changes the chosen number. Nothing changes in a
	## game with no `debug`.
	with_panel : Kit(w, a, ev, c), (Debug.State, Game.State(w, Actions(a), ev, c) -> (Debug.State, Game.State(w, Actions(a), ev, c))) -> Kit(w, a, ev, c)
	with_panel = |k, f| {
		(changed, game) = f(Kit.panel(k), k.game)
		if (k.extra.get().panels.is_empty()) k else { ..k, extra: k.extra.edit(|p| { ..p, panels: [changed] }), game }
	}

	## The debug panel, for a test or a button of the page. A closed one in a game with no `debug`.
	panel : Kit(w, a, ev, c) -> Debug.State
	panel = |k| panel_of(k.extra)

	## Load a pack while the game runs. The load task sees a write of a handler or a task, so do
	## not call it in a frame. The spec needs the field `packs`. `Library.release` with the same
	## owner gives the pack back. Owner 0 has the packs of the spec.
	want : Kit(w, a, ev, c), { owner : U32, pack : Handle.Pack, priority : U32 } -> Kit(w, a, ev, c)
	want = |k, w| if (k.loads) { ..k, library: k.library.want(w) } else { ..k, fault: no_packs }

	## Write a saved game. The first call asks the browser to keep the saves of the site, so call
	## it when the player saves.
	save! : Io(Kit(w, a, ev, c)), Str, List(U8) => Try({}, Saves.Error)
	save! = |io, name, bytes| {
		if !io.read!(|k| k.kept) {
			io.write!(|k| { ..k, kept: True })
			_ = io.durable_storage!()
		}
		Saves.write!(io, name, bytes)
	}

	## Make the texts again, for another language.
	words! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c), (Str -> Str) => Try({}, Str)
	words! = |io, spec, text_of| {
		(screen, config, parts) = open_stage!(io, spec)?
		sprites = book!(io, screen, config, parts, spec, text_of)?
		io.write!(|k| { ..k, parts: k.parts.edit(|p| { ..p, stage: p.stage.install(parts) }), art: k.art.with_sprites(sprites) })
		Ok({})
	}

	## A kit with no GPU objects. It draws nothing.
	new : Kit.Spec(w, a, ev, c) -> Kit(w, a, ev, c)
	new = |spec| {
		room = spec.?room ?? { models: 4096, voices: 64 }
		{
			game: Game.start(spec.game, (spec.start)({})),
			parts: Held.new({
				bindings: spec.keys,
				mapper: Mapper.new({}),
				speakers: Speakers.new({ voices: room.voices }),
				rumble: Rumble.none,
				stage: Stage.new(config_of(spec, 0, Built)),
				models: Models.new(room.models),
				cells: RoccoFrame.no_cells({}),
				land_files: RoccoLand.none,
			}),
			library: Library.new({ ..Library.defaults, sheets: 0 }),
			art: ShowArt.make(no_handles, Draw.no_handles),
			enc: Encoder.with_capacity(record_room),
			devices: List.with_capacity(256),
			events: List.with_capacity(1024),
			status: Loading(0),
			fault: "",
			paused: False,
			told: Nothing,
			branches: [],
			kept: False,
			loads: spec.?packs.is_ok(),
			rules: Box.box(spec.game),
			extra: Extra.new({
				panels: match spec.?debug {
					Ok(part) => [(part.new)(spec.game)]
					Err(MissingField) => []
				},
				grounds: match spec.?stream {
					Ok(s) =>
						match s.?ground {
							Ok(part) => [(part.new)(part.conf)]
							Err(MissingField) => []
						}
					Err(MissingField) => []
				},
				crowds: match spec.?troops {
					Ok(part) => [(part.new)(part.figures)]
					Err(MissingField) => []
				},
			}),
		}
	}

	## The load task: the GPU objects, the packs, the texts and the audio, then the packs that
	## the game loads while it runs. An error is in `status` or, for a later pack, in `fault`.
	load! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => Try({}, [Canceled])
	load! = |io, spec| {
		numbers = now_of!(io)
		match first_load!(io, spec) {
			Ok({}) => {
				# The first step sees the newest level.
				match spec.?live {
					Ok(On(part)) => DevMode.run!(|{}| take_data!(io, spec, part, part.data))
					_ => {}
				}
				change!(io, |l| { ..l, status: Ready })
				match DevMode.only(|{}| io) {
					On(host) => host.latest!(boxes_key, |task| tell_boxes!(task, []))
					Off => {}
				}
				match spec.?live {
					Ok(On(part)) => watch_level!(io, spec, part)
					_ => {}
				}
				# The task calls itself. A load in the function of another task is a second copy of its code in a release.
				match DevMode.only(|{}| io) {
					On(host) => {
						watch_rows!(host, spec)
						other_quality!(host, spec, numbers)?
						again!(host, spec)
					}
					Off => Ok({})
				}
			}
			Err(text) => {
				change!(io, |l| { ..l, status: Failed(text) })
				Ok({})
			}
		}
	}

	## Whether the spec has the code of each part that the game uses. The error names the line to
	## add, and `Failed` has it.
	complete : Kit.Spec(w, a, ev, c) -> Try({}, Str)
	complete = |spec| {
		is_flat = config_of(spec, 0, Built).picture == Flat
		if !is_flat and !spec.?models.is_ok() {
			Err("the picture is 3D: add `models: Kit.draw_models` to the spec, or `models: Kit.no_models` for a game that draws no models")
		} else if is_flat and has_models(spec) {
			Err(if (spec.?scenery.is_ok()) flat_text else with_reason(flat_text))
		} else if spec.?library.is_ok() and !spec.?packs.is_ok() {
			Err(no_packs)
		} else {
			Ok({})
		}
	}

	## One turn: `step`, then `show` or `quiet`. A game that is not `Ready` stands still.
	turn : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Frame.Input -> Kit(w, a, ev, c)
	turn = |spec, k, i|
		match (k.status, i.turn) {
			(Ready, Vsync) => Kit.show(spec, Kit.step(spec, k, i), i)
			(Ready, Arrival(_)) => Kit.quiet(Kit.step(spec, k, i))
			_ =>
				match spec.?heights {
					Ok(part) => (part.idle)(k, i)
					Err(MissingField) => Kit.idle(k, i)
				}
		}

	## A turn with no step and no picture.
	idle : Kit(w, a, ev, c), Frame.Input -> Kit(w, a, ev, c)
	idle = |k, i| {
		{ game, parts, library, art, enc, devices, events, status, fault, paused, told: _, branches, kept, loads, extra, rules } = k
		{ game, parts: parts.edit(|p| { ..p, stage: p.stage.turn().finish() }), library, art, enc, devices, events, status, fault: fault_of(fault, i.reports), paused, told: if (i.reports.is_empty()) Nothing else View, branches, kept, loads, extra, rules }
	}

	## The input, the arrivals and the fixed steps. What they post is in `enc`.
	step : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Frame.Input -> Kit(w, a, ev, c)
	step = |spec, k0, i| {
		before = k0.paused
		(online, asks) = netted(spec, k0, i)
		(k, acts) = acted(spec, page_told(spec, online, i), i)
		{ game: game0, parts, library, art, enc, devices, events, status, fault, paused, told: _, branches, kept, loads, extra: extra0, rules } = controlled(spec, k, acts.first)
		({ bindings, mapper, speakers, rumble, stage, models, cells, land_files }, place) = parts.take()
		(extra, game) = debugged(spec, extra0, game0, i)
		(land1, cells1, enc1, stage1) = streamed(spec, land_files, cells, enc.reset(), game.user, stage, extra, i)
		(game1, x) = Game.step(Box.unbox(rules), game, { now_ns: i.now_ns, first: acts.first, later: acts.later }, RoccoFrame.lend(enc1, i, cells1, events))
		(game2, enc2) = passed(spec, viewed(spec, game1, acts.first, i), x.post, i)
		{
			game: game2,
			parts: place.put({ bindings, mapper, speakers, rumble, stage: stage1, models, cells: x.cache.cells, land_files: land1 }),
			library,
			art,
			enc: enc2,
			devices: menu(spec, devices.clear(), acts.first),
			events: x.events,
			status,
			fault: fault_of(fault, i.reports),
			paused,
			# A text of the page changes what the view reads, also in a pause.
			told: if (asks) Net else if (!i.reports.is_empty() or paused != before or page_spoke(spec, i)) View else Nothing,
			branches,
			kept,
			loads,
			extra,
			rules,
		}
	}

	## The picture, the sound and the rumble of the frame.
	show : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Frame.Input -> Kit(w, a, ev, c)
	show = |spec, k, i| {
		{ game, parts, library, art, enc, devices, events, status, fault, paused, told, branches, kept, loads, extra, rules } = k
		({ bindings, mapper, speakers, rumble, stage, models, cells, land_files }, place) = parts.take()
		alpha = Game.alpha(game)
		hero = hero_of(spec)
		sounding = cued(spec, speakers.begin(RoccoSound.clock(i, game, Box.unbox(rules).step_ns)), library, game.cues)
		seen = (spec.show)(game.user, Show.make({ stage, models, speakers: sounding, library, art, cells, alpha, size: RoccoFrame.size(i), device: mapper.device(), groups: panel_groups(spec, extra), extra: timed(spec, extra, game, alpha, Box.unbox(rules).step_ns) })).parts()
		(extra1, stage0) = trooped(spec, seen.extra, seen.stage, seen.library, art)
		(models1, stage1) = modelled(spec, seen.models, panelled(spec, extra1, stage0, art, game), art.models())
		stage2 = models1.heads(shaded(spec, stage1, models1, extra1, seen.library, seen.cells), hero, seen.library, art.models())
		(speakers1, enc1) = seen.speakers.finish(enc)
		(rumble1, devices1) = shaken(spec, rumble, devices, game.cues, i.gap_ns)
		enc2 = posted(enc1, devices1, Game.tick(game))
		{
			game: Game.sent(game),
			parts: place.put({ bindings, mapper, speakers: speakers1, rumble: rumble1, stage: stage2.records(enc2.bytes()).finish().heads(hero), models: models1, cells: seen.cells, land_files }),
			library: seen.library,
			art,
			enc: enc2,
			devices: devices1,
			events,
			status,
			fault,
			paused,
			told,
			branches,
			kept,
			loads,
			extra: extra1,
			rules,
		}
	}

	## An arrival turn: the posts, and no picture.
	quiet : Kit(w, a, ev, c) -> Kit(w, a, ev, c)
	quiet = |k| {
		{ game, parts, library, art, enc, devices, events, status, fault, paused, told, branches, kept, loads, extra, rules } = k
		({ bindings, mapper, speakers, rumble, stage, models, cells, land_files }, place) = parts.take()
		{ game, parts: place.put({ bindings, mapper, speakers, rumble, stage: stage.records(enc.bytes()).finish(), models, cells, land_files }), library, art, enc, devices, events, status, fault, paused, told, branches, kept, loads, extra, rules }
	}

	## A model of the last picture that is a box, or a figure that is missing, because the game loads
	## no pack with it: its id, and the pack, or "" with no pack index. A pack that loads is no
	## mistake. In `boink dev` the kit puts it in `fault`.
	unasked : Kit(w, a, ev, c) -> Try({ id : U32, pack : Str }, [None])
	unasked = |k| {
		figure = k.extra.get().crowds.map(|c| c.absent()).find_first(|id| id != 0) ?? 0
		id = if (figure != 0) figure else k.parts.get().models.absent()
		if id < 65536 {
			Err(None)
		} else if k.library.is_indexed() {
			k.library.unwanted(id).map_ok(|pack| { id, pack }).map_err(|_| None)
		} else {
			Ok({ id, pack: "" })
		}
	}

	## The draws and lamps that the last picture left out, because it has too many. In `boink dev` the kit
	## tells it once in `fault`.
	dropped : Kit(w, a, ev, c) -> U32
	dropped = |k| k.parts.get().stage.stats().dropped

	## In `boink dev`, after each turn: a mistake that the last picture shows goes to `fault`, if that is empty. `is_lit`: the
	## spec has `scenery`. A turn does not wake the tasks, so for a model that is a box this wakes `tell_boxes!`.
	checked : Bool, Kit(w, a, ev, c) -> Kit(w, a, ev, c)
	checked = |is_lit, k|
		if k.status != Ready or k.fault != "" or k.told == Net {
			k
		} else {
			stage = k.parts.get().stage
			told = |fault| { ..k, fault, told: View }
			if !is_lit and stage.eye_of().deep {
				told(with_reason(""))
			} else if Kit.dropped(k) > 0 {
				told(lost_text(Kit.dropped(k)))
			} else if stage.wide_spots() > 0 {
				told(wide_text)
			} else if Kit.unasked(k).is_ok() {
				{ ..k, told: Net }
			} else {
				k
			}
		}

	## In `boink dev`, before each turn: the colliders and what else the game has from the heights of its land change in the
	## turn that changes the picture. `Kit.loop` calls it.
	relanded : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c) -> Kit(w, a, ev, c)
	relanded = |spec, k|
		match (k.status, land_of(spec)) {
			(Ready, Land(change)) => {
				{ cells, land_files, .. } = k.parts.get()
				match RoccoLand.fresh(land_files, cells) {
					[] => k
					fresh => { ..k, game: change(k.game, cells, fresh) }
				}
			}
			_ => k
		}

	## The output of a turn, for `Frame.loop`. When the room of `net` has something to send, the task of
	## `online!` runs now, and not at the next refresh of the view.
	out : Kit(w, a, ev, c) -> Frame.Out
	out = |k| {
		o = RoccoFrame.out(k.parts.get().stage.commands(), k.game)
		{
			..o,
			changed: if (k.told != Nothing or k.parts.get().land_files.asks) o.changed.bitwise_or(0x8000_0000_0000_0000) else o.changed,
			run: if (k.told == Net) Wake else o.run,
		}
	}
}

# The spec without the lists of its `game`, which a kit has in `rules`, and without `start`: the
# world can share a list with what `start` captures.
without_lists : Kit.Spec(w, a, ev, c) -> Kit.Spec(w, a, ev, c)
without_lists = |spec| { ..spec, start: |_| crash "the world is there before the load", game: { ..spec.game, stores: [], phases: [], huds: [] } }

# The picture of `drawn`, or of the start with `chosen` 0. A game with no `scenery` has a black picture in 2D.
config_of : Kit.Spec(w, a, ev, c), U64, Mood.Now -> Stage.Config
config_of = |spec, chosen, now|
	match spec.?scenery {
		Ok({ quality, parts, .. }) => {
			built = quality(row_of(chosen))
			drawn = match DevMode.only(|{}| now) {
				On(Changed(rows)) => built.with_rows(rows, parts)
				_ => built
			}
			config = drawn.config()
			match spec.?veil {
				Ok(veil) => { ..config, veil }
				Err(MissingField) => config
			}
		}
		Err(MissingField) => Stage.flat
	}

# No row has the number of 0, so `Quality.Game.quality` gives the first quality.
row_of : U64 -> U64
row_of = |chosen| chosen.minus_wrap(1)

config_now! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => Stage.Config
config_now! = |io, spec| config_of(spec, io.read!(|k| k.art.quality()), now_of!(io))

# The numbers that `boink dev` has now.
now_of! : Io(Kit(w, a, ev, c)) => Mood.Now
now_of! = |io|
	match DevMode.only(|{}| io) {
		On(host) => host.read!(|k| k.art.now())
		Off => Built
	}

flat_text : Str
flat_text = "a picture in 2D draws no models"

# In `boink dev` the reason goes behind `fault`. A release has no byte of it.
with_reason : Str -> Str
with_reason = |fault|
	match DevMode.only(|{}| (if (fault == "") "" else "${fault}: ").concat("this game draws in 3D and has no scenery: add `scenery: Scenery.game` to the spec, and the plugin `scenery` to Build.roc")) {
		On(text) => text
		Off => fault
	}

hero_of : Kit.Spec(w, a, ev, c) -> [NoHero, Hero({} -> Stage.HeroPart)]
hero_of = |spec|
	match spec.?scenery {
		Ok({ parts, .. }) => (parts.hero)({ from: 1 })
		Err(MissingField) => NoHero
	}

# In `boink dev`: the running game gets the numbers of a changed file.
watch_rows! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => {}
watch_rows! = |io, spec|
	match spec.?scenery {
		Ok({ live, .. }) => {
			{ rows, file, schema } = live({})
			DevMode.watch_value!(
				io,
				{ file, schema },
				|own, bytes| {
					old = rows_in(own.read!(|k| k.art.now()), rows)
					match Mood.taken(rows, bytes) {
						Ok(new) => {
							change!(own, |l| { ..l, art: l.art.with_rows(new) })
							renewed!(own, spec, old, new)
						}
						Err(why) => change!(own, |l| { ..l, fault: why })
					}
				},
			)
		}
		Err(MissingField) => {}
	}

# In `boink dev`: wait for numbers that change the quality of a game that was loaded with `old`.
other_quality! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c), Mood.Now => Try({}, [Canceled])
other_quality! = |io, spec, old|
	match spec.?scenery {
		Ok({ quality, live, .. }) => {
			{ rows, .. } = live({})
			chosen = quality(row_of(io.read!(|k| k.art.quality())))
			io.when!(
				|k|
					match k.art.now() {
						Changed(new) => if (chosen.is_same(rows_in(old, rows), new)) Err(Same) else Ok({})
						Built => Err(Same)
					},
			)
		}
		Err(MissingField) => Err(Canceled)
	}

rows_in : Mood.Now, Mood.Rows -> Mood.Rows
rows_in = |now, rows|
	match now {
		Built => rows
		Changed(changed) => changed
	}

# Load after an earlier load, whose surface goes with all that it owns. Its tasks end first. `picture!` makes the new
# library. When the load fails before that, the next `again!` frees the same handles, which does nothing.
again! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => Try({}, [Canceled])
again! = |io, spec| {
	io.cancel!(jobs_key)
	DevMode.run!(|{}| io.cancel!(reload_key))
	{ library, parts, .. } = loaded!(io)
	{ clips, textures } = library.held()
	match GpuDevice.open!(io) {
		Ok(device) => {
			surface = parts.get().stage.surface()
			RoccoAssets.free!(device, if (surface == 0) textures else textures.append(surface))
		}
		Err(_) => {}
	}
	match audio!(io, spec) {
		Ok(sound) => RoccoAssets.free_clips!(sound, clips)
		Err(_) => {}
	}
	Kit.load!(io, spec)
}

# Paint the ground again when these numbers give it another look.
renewed! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c), Mood.Rows, Mood.Rows => {}
renewed! = |io, spec, old, rows|
	match spec.?stream {
		Ok(s) =>
			match s.?ground {
				Ok(part) => {
					config = config_now!(io, spec)
					bytes = (part.data)(config, Changed(rows))
					if bytes != (part.data)(config, Changed(old)) {
						write! = |{}| {
							device = GpuDevice.open!(io)?
							{ stage, .. } = loaded!(io).parts.get()
							ground = io.read!(|k| k.extra.get().grounds.first()).map_err(|_| Canceled)?
							# After another version, `Show.repaint_ground_in` of the game writes all again.
							(other, s1) = ground.repaint_in(stage.turn(), 0xFFFF_FFFF_FFFF_FFFF, [], 0, [])
							(painted, s2) = other.repaint(s1, 0, bytes)
							_ = device.op!(136, 0, "", s2.finish().commands())?
							io.write!(|k| { ..k, extra: k.extra.edit(|p| { ..p, grounds: [painted] }) })
							Ok({})
						}
						match write!({}) {
							Ok({}) | Err(Canceled) => {}
							Err(e) => change!(io, |l| { ..l, fault: GpuDevice.message(e) })
						}
					}
				}
				Err(MissingField) => {}
			}
		Err(MissingField) => {}
	}

task_key : Str
task_key = "rocco.Kit"

online_key : Str
online_key = "rocco.net"

no_handles : Models.Handles
no_handles = { vertices: 0, skinned: 0, indices: 0, materials: 0, joints: 0, keys: 0, poses: 0, pose: 0, posed: 0, sampler: 0, blank: 0, records: 0, kinds: [], skinned_kinds: [], heads: { still: 0, skinned: 0 }, plain: 0, sheets: [] }

# ------------------------------------------------------------ the parts of a turn

# The game that `read` makes, in the same land: its cells stay.
with_game : Kit(w, a, ev, c), Kit.Spec(w, a, ev, c), (Game.State(w, Actions(a), ev, c) -> Try(Game.State(w, Actions(a), ev, c), err)) -> Try(Kit(w, a, ev, c), err)
with_game = |k, spec, read| {
	{ user, events, cues, engine } = read(k.game)?
	Ok({ ..k, game: { user: with_objects(spec, k.game.user, user), events, cues, engine } })
}

cells_for : Kit.Spec(w, a, ev, c), Cells, w -> Cells
cells_for = |spec, cells, world|
	match spec.?stream {
		Ok(_) => cells.restart(seed_of(spec, world))
		Err(MissingField) => cells
	}

seed_of : Kit.Spec(w, a, ev, c), w -> U64
seed_of = |spec, world|
	match spec.?stream {
		Ok(s) =>
			match s.?seed {
				Ok(seed) => seed(world)
				Err(MissingField) =>
					match s.?looks {
						Ok(looks) => looks(world)
						Err(MissingField) => 0
					}
			}
		Err(MissingField) => 0
	}

land_of : Kit.Spec(w, a, ev, c) -> [None, Land((Game.State(w, Actions(a), ev, c), Cells, List({ cell : StreamGrid.Cell, data : List(U8) }) -> Game.State(w, Actions(a), ev, c)))]
land_of = |spec|
	match spec.?live {
		Ok(On(part)) =>
			match DevMode.of_part(part.land) {
				On(land) => land
				Off => None
			}
		_ => None
	}

# The arrivals and the jobs of the cells. `stage` starts its turn here, because the vertices of the
# tiles that arrived go into it.
streamed : Kit.Spec(w, a, ev, c), RoccoLand.State, Cells, Encoder, w, Stage, Extra, Frame.Input -> (RoccoLand.State, Cells, Encoder, Stage)
streamed = |spec, land, cells, enc, world, stage, extra, i|
	match spec.?stream {
		Ok(s) => {
			eye = stage.eye_of().eye
			looked = without_lost(cells, i.reports).look(eye, (s.zone)(world), i.now_ns)
			(taken, stage1) = match s.?ground {
				Ok(part) => (part.take)(extra, looked, i.mail, stage.turn())
				Err(MissingField) => looked.take(i.mail, stage.turn(), |same, _, _| same)
			}
			(land1, filled, stage2) = (s.from.take)(land, taken, extra, stage1)
			kept = match s.?looks {
				Ok(looks) => filled.renew(looks(world))
				Err(MissingField) => filled
			}
			(asked, enc1) = kept.ask(enc, seed_of(spec, world))
			(land1, asked, enc1, stage2)
		}
		Err(MissingField) => (land, cells, enc, stage.turn())
	}

without_lost : Cells, List(Frame.Report) -> Cells
without_lost = |cells, reports|
	reports.fold(
		cells,
		|kept, r|
			match r {
				ServiceLost(port, _) => kept.lost(port)
				_ => kept
			},
	)

cued : Kit.Spec(w, a, ev, c), Speakers, Library, Cues(c) -> Speakers
cued = |spec, speakers, library, cues|
	match spec.?sounds {
		Ok(take) => take(speakers, library, cues)
		Err(MissingField) => speakers
	}

shaken : Kit.Spec(w, a, ev, c), Rumble, List(U8), Cues(c), U64 -> (Rumble, List(U8))
shaken = |spec, rumble, devices, cues, gap_ns|
	match spec.?rumble {
		Ok(take) => {
			rumble1 = take(rumble, cues).step(gap_ns)
			devices1 = rumble1.write(devices)
			(rumble1, devices1)
		}
		Err(MissingField) => (rumble, devices)
	}

modelled : Kit.Spec(w, a, ev, c), Models, Stage, Models.Handles -> (Models, Stage)
modelled = |spec, models, stage, handles|
	match spec.?models {
		Ok(part) => (part.draw)(models, stage, handles)
		Err(MissingField) => (models.skip(), stage)
	}

contexts : Kit.Spec(w, a, ev, c), Mapper(a), Frame.Input -> Mapper(a)
contexts = |spec, mapper, i|
	match spec.?contexts {
		Ok(f) => f(mapper, i.controls)
		Err(MissingField) => mapper
	}

# The actions of the turn. The mapper goes back into the kit, because `control` can change it.
acted : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Frame.Input -> (Kit(w, a, ev, c), { first : Actions(a), later : Actions(a) })
acted = |spec, k, i| {
	({ bindings, mapper, speakers, rumble, stage, models, cells, land_files }, place) = k.parts.take()
	acts = RoccoInput.actions(contexts(spec, mapper, i), bindings, i)
	({ ..k, parts: place.put({ bindings, mapper: acts.mapper, speakers, rumble, stage, models, cells, land_files }) }, { first: acts.first, later: acts.later })
}

page_told : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Frame.Input -> Kit(w, a, ev, c)
page_told = |spec, k, i|
	match spec.?told {
		Ok(f) =>
		# Two calls, so that a game without `net` has no code of it.
			match spec.?net {
				Ok(part) => i.mail.told(k, |k1, text| if ((part.is_own)(text)) k1 else f(k1, text))
				Err(MissingField) => i.mail.told(k, f)
			}
		Err(MissingField) => k
	}

# Gives the messages of the relay to the room, and sets the speed of the game to that of the match. True when the
# task of `online!` has to look at the room now: it has something to send, or its line ended.
netted : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Frame.Input -> (Kit(w, a, ev, c), Bool)
netted = |spec, k, i|
	match spec.?net {
		Ok(part) => {
			{ world, any, drive } = (part.turn)(part.line, k.game.user, i)
			game = { ..k.game, user: world }
			driven = if (k.paused) game else Game.set_mode(game, mode_of(drive))
			({ ..k, game: driven }, any or (part.asks)(part.line, world))
		}
		Err(MissingField) => (k, False)
	}

mode_of : RoccoNet.Drive -> Game.Mode
mode_of = |drive|
	match drive {
		Speed(100) => Run
		Speed(percent) => Slow(percent)
		Skip(steps) => Steps(steps)
	}

# Whether the page told the game something. The texts of `online!` are not for the game.
page_spoke : Kit.Spec(w, a, ev, c), Frame.Input -> Bool
page_spoke = |spec, i|
	spec.?told.is_ok() and (
		match spec.?net {
			Ok(part) => i.mail.told(False, |any, text| any or !(part.is_own)(text))
			Err(MissingField) => i.mail.told(False, |_, _| True)
		}
	)

controlled : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Actions(a) -> Kit(w, a, ev, c)
controlled = |spec, k, acts|
	match spec.?control {
		Ok(f) => f(k, acts)
		Err(MissingField) => k
	}

panel_of : Extra -> Debug.State
panel_of = |extra| extra.get().panels.first() ?? Debug.none

debugged : Kit.Spec(w, a, ev, c), Extra, Game.State(w, Actions(a), ev, c), Frame.Input -> (Extra, Game.State(w, Actions(a), ev, c))
debugged = |spec, extra, game, i|
	match spec.?debug {
		Ok(part) => (part.turn)(extra, game, i)
		Err(MissingField) => (extra, game)
	}

# The counters of the turn before come in a report of a check host.
debug_turn : Extra, Game.State(w, i, ev, c), Frame.Input -> (Extra, Game.State(w, i, ev, c))
debug_turn = |extra, game, i| {
	stats = i.reports.fold(
		NoStats,
		|old, r|
			match r {
				FrameStats({ allocs, bytes, largest, cpu_ns, .. }) => Stats({ allocs, bytes, largest, cpu_ns })
				_ => old
			},
	)
	({ grounds, crowds, panels }, place) = extra.take()
	before = panels.first() ?? Debug.none
	# Cleared first, so that the state has one owner and the list keeps its room.
	room = panels.clear()
	(panel, game1) = Debug.turn(before, game, { gap_ns: i.gap_ns, stats })
	(place.put({ grounds, crowds, panels: room.append(panel) }), game1)
}

# The panel lies over all that the game draws. No use of `spec.game` here: the compiler would make
# its lists again for `show`.
panelled : Kit.Spec(w, a, ev, c), Extra, Stage, Show.Art, Game.State(w, Actions(a), ev, c) -> Stage
panelled = |spec, extra, stage, art, game|
	match spec.?debug {
		Ok(part) => (part.paint)(extra, part.tools, part.ink, stage, art, game)
		Err(MissingField) => stage
	}

debug_paint : Extra, Debug.Spec(w), Book.InkId, Stage, Show.Art, Game.State(w, i, ev, c) -> Stage
debug_paint = |extra, tools, ink, stage, art, game| {
	panel = panel_of(extra)
	if (Debug.is_open(panel)) Draw.paint(stage, art.sprites(), Screen, { lines: Debug.lines(panel, tools, game), ink }, Debug.paint) else stage
}

panel_groups : Kit.Spec(w, a, ev, c), Extra -> U64
panel_groups = |spec, extra|
	match spec.?debug {
		Ok(part) => (part.groups)(extra)
		Err(MissingField) => 0
	}

menu : Kit.Spec(w, a, ev, c), List(U8), Actions(a) -> List(U8)
menu = |spec, devices, acts|
	match spec.?menu {
		Ok(write) => write(devices, acts)
		Err(MissingField) => devices
	}

# The state after the function `view` of the spec, on a turn that draws.
viewed : Kit.Spec(w, a, ev, c), Game.State(w, Actions(a), ev, c), Actions(a), Frame.Input -> Game.State(w, Actions(a), ev, c)
viewed = |spec, state, acts, i|
	match (spec.?view, i.turn) {
		(Ok(see), Vsync) => {
			# Apart from the record, so that `see` changes the lists of the world in place.
			alpha = Game.alpha(state)
			{ user, events, cues, engine } = state
			{ user: see(user, acts, { frame: i, alpha }), events, cues, engine }
		}
		_ => state
	}

# The GPU work of `passes`, on a turn that draws.
passed : Kit.Spec(w, a, ev, c), Game.State(w, Actions(a), ev, c), Encoder, Frame.Input -> (Game.State(w, Actions(a), ev, c), Encoder)
passed = |spec, state, enc, i|
	match (spec.?passes, i.turn) {
		(Ok(work), Vsync) => {
			alpha = Game.alpha(state)
			{ user, events, cues, engine } = state
			(user1, enc1) = work(user, enc, { frame: i, alpha }, cues)
			({ user: user1, events, cues, engine }, enc1)
		}
		_ => (state, enc)
	}

# The records for the gamepads and the focus. The port is that of `core.Controls`.
posted : Encoder, List(U8), U64 -> Encoder
posted = |enc, devices, tick| if (devices.is_empty()) enc else enc.post(0x8000_0002, tick, devices)

fault_of : Str, List(Frame.Report) -> Str
fault_of = |fault, reports|
	reports.fold(
		fault,
		|old, r|
			match r {
				CommandInvalid(at, text) => "the command list, record ${at.to_str()}: ${text}"
				PassInvalid(text) => "a render pass: ${text}"
				DeviceLost(text) => "the GPU device was lost: ${text}"
				Unsupported(text) => "not on this device: ${text}"
				ServiceLost(port, text) => "the service on port ${port.to_str()} was lost: ${text}"
				ServiceBehind(_, _) => old
				FrameStats(_) => old
			},
	)

# ------------------------------------------------------------ the load task

# What a load changes in the kit. The compiler makes a copy of a write for each function that
# `Io.write!` gets, and each copy has the way to the kit in the model and moves all of its fields. The
# load writes at many places, so all of them go through the one write of `change_box!`: it gives a
# function only this small record, and a box makes one type of all functions.
Load(a) : { library : Library, art : Show.Art, status : Kit.Status, fault : Str, branches : List(RoccoAssets.Branch), parts : Held(Kit.Parts(a)) }

change! : Io(Kit(w, a, ev, c)), (Load(a) -> Load(a)) => {}
change! = |io, f| change_box!(io, Box.box(f))

change_box! : Io(Kit(w, a, ev, c)), Box(Load(a) -> Load(a)) => {}
change_box! = |io, f|
	io.write!(
		|k| {
			# The record takes the lists out of the kit, so a change does not copy them.
			{ game, parts, library, art, enc, devices, events, status, fault, paused, told, branches, kept, loads, extra, rules } = k
			new = Box.unbox(f)({ library, art, status, fault, branches, parts })
			{ game, parts: new.parts, library: new.library, art: new.art, enc, devices, events, status: new.status, fault: new.fault, paused, told, branches: new.branches, kept, loads, extra, rules }
		},
	)

# The same part for a look at it. End its use before the next `change!`, which would copy its lists.
loaded! : Io(Kit(w, a, ev, c)) => Load(a)
loaded! = |io| io.read!(load_of)

load_of : Kit(w, a, ev, c) -> Load(a)
load_of = |k| { library: k.library, art: k.art, status: k.status, fault: k.fault, branches: k.branches, parts: k.parts }

open_stage! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => Try((RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config, Stage.Parts), Str)
open_stage! = |io, spec| {
	device = GpuDevice.open!(io) ? GpuDevice.message
	config = Stage.fit(config_now!(io, spec), Render.on(device).caps!() ? GpuDevice.message)
	# On Android `target!` waits for the window, so the pipelines and the sound start before that call.
	stage = Stage.kit(config)
	shapes = shapes_of(spec, config, now_of!(io), stage)
	for part in [EarlyPipelines, EarlyAudio] {
		io.latest!(
			if (part == EarlyAudio) "rocco.Kit.audio" else "rocco.Kit.pipelines",
			|own|
				match part {
					# Equal shapes share one pipeline, so the later `make!` of a kit gets this pipeline or its error.
					EarlyPipelines => {
						_ = Render.on(device).pipelines!(shapes)
						Ok({})
					}
					# The later `Audio.open!` waits for this call and gets its port. The call takes 50 ms on a Pixel 8 Pro.
					EarlyAudio => {
						_ = audio!(own, spec)
						Ok({})
					}
				},
		)
	}
	surface = device.target!(spec.canvas) ? GpuDevice.message
	screen = { device, render: Render.on(device), surface }
	made = RoccoGpu.make!(screen, stage) ? GpuDevice.message
	Ok((screen, config, Stage.parts(config, surface.id, made)))
}

# The render pipelines of the picture, the book and the parts that the spec has. The pipelines of `objects`
# are missing here, because its `make!` asks for them.
shapes_of : Kit.Spec(w, a, ev, c), Stage.Config, Mood.Now, Gfx.Kit -> List(Gfx.Shape)
shapes_of = |spec, config, now, stage| {
	var $all = stage.shapes.concat([Draw.shape(config, Blend(0)), Draw.shape(config, Over)])
	match spec.?models {
		Ok(part) => {
			$all = $all.concat((part.shapes)(config, room_of(spec)))
		}
		Err(MissingField) => {}
	}
	match spec.?troops {
		Ok(part) => {
			$all = $all.concat((part.shapes)(config, part.conf))
		}
		Err(MissingField) => {}
	}
	match spec.?stream {
		Ok(s) => {
			match s.?ground {
				Ok(part) => {
					$all = $all.concat((part.shapes)(config, now, part.conf))
				}
				Err(MissingField) => {}
			}
			match s.?water {
				Ok(part) => {
					$all = $all.concat((part.shapes)(config))
				}
				Err(MissingField) => {}
			}
		}
		Err(MissingField) => {}
	}
	$all
}

first_of : Kit.Spec(w, a, ev, c) -> List(Handle.Pack)
first_of = |spec|
	match spec.?packs {
		Ok(part) => part.first
		Err(MissingField) => []
	}

room_of : Kit.Spec(w, a, ev, c) -> Library.Config
room_of = |spec| spec.?library ?? { ..Library.defaults, packs: first_of(spec) }

# Everything that the first scene needs.
first_load! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => Try({}, Str)
first_load! = |io, spec| {
	change!(io, |l| { ..l, status: Loading(0), fault: "", branches: l.branches.drop_if(|b| b.left == 0 or [models_key, index_key, book_key, rest_key].contains(b.key)) })
	Kit.complete(spec)?
	match spec.?heights {
		Ok(part) => (part.start!)(|{}| io)
		Err(MissingField) => {}
	}
	match open_stage!(io, spec) {
		Ok(opened) => picture!(io, spec, opened)?
		Err(why) =>
			match spec.?no_gpu {
				Ok(part) => (part.enter!)(io, config_now!(io, spec), why)
				Err(MissingField) => return Err(why)
			}
	}
	stream!(io, spec)?
	match spec.?heights {
		Ok(part) => (part.join!)(|{}| io)?
		Err(MissingField) => {}
	}
	match spec.?open! {
		Ok(open!) =>
			if io.read!(|k| Game.tick(k.game)) == 0 {
				made = open!(io.effects())?
				io.write!(|k| Kit.play(k, spec, made))
			}
		Err(MissingField) => {}
	}
	Ok({})
}

enter_without_gpu! : Io(Kit(w, a, ev, c)), Stage.Config, Str => {}
enter_without_gpu! = |io, picture, why|
	# A stage with no parts of an earlier load draws nothing.
	change!(io, |l| { ..l, parts: l.parts.edit(|p| { ..p, stage: Stage.new(picture) }), fault: "no GPU: ${why}" })

# The GPU objects, the packs, the texts and the audio. What does not wait for another part of the load
# runs beside it.
picture! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c), (RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config, Stage.Parts) => Try({}, Str)
picture! = |io, spec, opened| {
	(screen, config, parts) = opened
	models = spec.?models ?? Kit.no_models
	variant = if (config.caps.bc) Bc else if (config.caps.astc) Astc else Plain
	# The task of an earlier load would put the packs of the new library into the old buffers.
	io.cancel!(jobs_key)
	DevMode.run!(|{}| io.cancel!(reload_key))
	change!(io, |l| { ..l, parts: l.parts.edit(|p| { ..p, stage: Stage.new(config).install(parts) }), library: Library.restart(l.library, { ..room_of(spec), variant }) |> models.built_in })
	for (key, part) in [(models_key, OfModels), (index_key, OfIndex), (book_key, OfBook), (rest_key, OfRest)] {
		RoccoAssets.branch!(
			io,
			branches_of,
			key,
			"rocco.Kit.${key}",
			|own|
				match part {
					OfModels => {
						made = (models.make!)(screen, config, parts, room_of(spec))?
						change!(own, |l| { ..l, art: l.art.with_models(made) })
						Ok({})
					}
					OfIndex =>
						match spec.?packs {
							Ok(code) => (code.open!)(own, code.first)
							Err(MissingField) => Ok({})
						}
					OfRest => {
						made_rest!(opened, spec)
					}
					OfBook => {
						sprites = book!(own, screen, config, parts, spec, spec.?text_of ?? |text| text)?
						change!(own, |l| { ..l, art: l.art.with_sprites(sprites) })
						Ok({})
					}
				},
		)
	}
	sound = audio!(io, spec)?
	port = match sound {
		Sound(audio) => audio.port()
		NoSound => 0
	}
	change!(io, |l| { ..l, parts: l.parts.edit(|p| { ..p, speakers: p.speakers.on_port(port) }) })
	RoccoAssets.join!(io, branches_of, models_key)?
	made_troops!(screen, config, spec)?
	match spec.?packs {
		Ok(part) => {
			RoccoAssets.join!(io, branches_of, index_key)?
			(part.load!)(io, part.first, { screen, config, sound, handles: loaded!(io).art.models(), sheet_kit: models.sheet_kit, branches: branches_of })?
		}
		Err(MissingField) => {}
	}
	RoccoAssets.join!(io, branches_of, rest_key)?
	RoccoAssets.join!(io, branches_of, book_key)
}

# The objects of the game, the ground and the water. The water needs the ground.
made_rest! : (RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config, Stage.Parts), Kit.Spec(w, a, ev, c) => Try({}, Str)
made_rest! = |(screen, config, parts), spec| {
	match spec.?objects {
		Ok(part) => (part.make!)(screen, config, parts)?
		Err(MissingField) => {}
	}
	match spec.?stream {
		Ok(s) => {
			match s.?ground {
				Ok(part) => (part.make!)(screen, config, now_of!(screen.device.host()), parts, part.conf)?
				Err(MissingField) => {}
			}
			match s.?water {
				Ok(part) => (part.make!)(screen, config)?
				Err(MissingField) => {}
			}
		}
		Err(MissingField) => {}
	}
	Ok({})
}

# The room for the records of a frame, in bytes. A frame with `max_steps` steps writes the most.
record_room : U64
record_room = 16384

# The new world with the objects and the heights of the old one.
with_objects : Kit.Spec(w, a, ev, c), w, w -> w
with_objects = |spec, old, new| {
	next = match spec.?objects {
		Ok(part) => (part.keep)(old, new)
		Err(MissingField) => new
	}
	match spec.?heights {
		Ok(part) => (part.keep)(old, next)
		Err(MissingField) => next
	}
}

with_user : Kit(w, a, ev, c), (w -> w) -> Kit(w, a, ev, c)
with_user = |k, f| {
	{ user, events, cues, engine } = k.game
	{ ..k, game: { user: f(user), events, cues, engine } }
}

branches_of : Lens(Kit(w, a, ev, c), List(RoccoAssets.Branch))
branches_of = Lens.new(|k| k.branches, |k, f| { ..k, branches: f(k.branches) })

# The branches of a load. A new load cancels those of the old one, and a canceled task writes nothing.
# The uploads of an old pack go on, because its job frees the textures only after them.
models_key : Str
models_key = "models"

index_key : Str
index_key = "index"

book_key : Str
book_key = "book"

rest_key : Str
rest_key = "rest"

has_models : Kit.Spec(w, a, ev, c) -> Bool
has_models = |spec|
	match spec.?models {
		Ok(part) => part.on
		Err(MissingField) => Bool.False
	}

no_packs : Str
no_packs = "the game loads packs: add `packs: Kit.packs([])` to the spec, with the packs of the first scene in the list"

make_models! : RoccoGpu.Screen(s), Stage.Config, Stage.Parts, Library.Config => Try(Models.Handles, Str)
make_models! = |screen, config, parts, room| Ok(RoccoGpu.models!(screen, config, parts, room) ? GpuDevice.message)

audio! : Io(s), Kit.Spec(w, a, ev, c) => Try([NoSound, Sound(Audio(s))], Str)
audio! = |io, spec| {
	wanted = spec.?sounds.is_ok() or spec.?mix.is_ok()
	if wanted {
		# A device with no audio plays the game in silence.
		match Audio.open!(io, (spec.?mix ?? Mix.standard).bytes()) {
			Ok(audio) => Ok(Sound(audio))
			Err(_) => Ok(NoSound)
		}
	} else {
		Ok(NoSound)
	}
}

# A second load keeps the workers and the load task of the first one.
stream! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => Try({}, Str)
stream! = |io, spec|
	match spec.?stream {
		Ok(s) => {
			if !io.read!(|k| (s.from.is_open)(k.parts.get().cells)) {
				opened = (s.from.open!)(io.effects(), s.cells)?
				cells = Cells.new(opened.cells) ? |Refused(why)| "the cells: ${Str.join_with(why, ", ")}"
				io.write!(|k| { ..k, parts: k.parts.edit(|p| { ..p, cells: cells.restart(seed_of(spec, k.game.user)) }) })
				(opened.load!)(io, land_desk({}))
				match DevMode.only(|{}| io) {
					On(host) => tell_land!(host, spec)
					Off => {}
				}
			} else {
				io.write!(|k| { ..k, parts: k.parts.edit(|p| { ..p, cells: p.cells.restart(seed_of(spec, k.game.user)) }) })
			}
			Ok({})
		}
		Err(MissingField) => Ok({})
	}

# In `boink dev`: say it one time when a land changes and the game has no `Live.land`. Then the picture is new, and the
# colliders are old.
tell_land! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => {}
tell_land! = |io, spec| {
	takes_land = match land_of(spec) {
		Land(_) => True
		None => False
	}
	DevMode.watch_assets!(
		io,
		land_key,
		|_| takes_land,
		|task, paths, is_done|
			if is_done or !paths.any(|path| path.ends_with(".land")) {
				is_done
			} else {
				task.eprint!(no_live_land)
				True
			},
	)
}

land_key : Str
land_key = "rocco.Kit.land"

no_live_land : Str
no_live_land = "boink dev: the picture has the new heights of the land, but the bodies stand on the old ones. Add `land` to `Live.tables` or `Live.level` in the field `live` of the spec: land: Live.land({ ground: World.ground, sim: World.sim }), with the lenses of your ground and physics world. The README of `terrain` shows it."

# How the load task of a land reads and writes the kit.
land_desk : {} -> RoccoLand.Desk(Kit(w, a, ev, c))
land_desk = |{}| {
	cells: |k| k.parts.get().cells,
	state: |k| k.parts.get().land_files,
	edit: |k, f| {
		..k,
		parts: k.parts.edit(
			|p| {
				(cells, land_files) = f(p.cells, p.land_files)
				{ ..p, cells, land_files }
			},
		),
	},
}

# The time of a picture, for the clips of the figures: the steps are at whole multiples of `step_ns`, and the
# picture is `alpha` steps behind the step before the last one.
timed : Kit.Spec(w, a, ev, c), Extra, Game.State(w, Actions(a), ev, c), F32, U64 -> Extra
timed = |spec, extra, game, alpha, step_ns|
	match spec.?troops {
		Ok(part) => {
			steps = Game.tick(game).to_f64() - 1 + alpha.to_f64()
			now = (steps * step_ns.to_f64() / 1000000000).to_f32_wrap()
			(part.begin)(extra, now)
		}
		Err(MissingField) => extra
	}

begin_troops : Extra, F32 -> Extra
begin_troops = |extra, now| extra.edit(|p| { ..p, crowds: p.crowds.map(|c| c.begin(now)) })

# The shadows of spots, after all draws.
shaded : Kit.Spec(w, a, ev, c), Stage, Models, Extra, Library, Cells -> Stage
shaded = |spec, stage, models, extra, library, cells|
	match spots_of(spec) {
		Spots(part) => {
			{ grounds, crowds, panels: _ } = extra.get()
			stage.shade(Spots(part), [models.casters()].concat(grounds.map(|g| g.casters(cells))).concat(crowds.map(|t| t.casters(library))))
		}
		NoSpots => stage
	}

spots_of : Kit.Spec(w, a, ev, c) -> [NoSpots, Spots({} -> Stage.SpotPart)]
spots_of = |spec|
	match spec.?scenery {
		Ok({ parts, .. }) => (parts.spots)({ size: 0 })
		Err(MissingField) => NoSpots
	}

trooped : Kit.Spec(w, a, ev, c), Extra, Stage, Library, Show.Art -> (Extra, Stage)
trooped = |spec, extra, stage, library, art|
	match spec.?troops {
		Ok(part) => (part.draw)(extra, stage, library, art)
		Err(MissingField) => (extra, stage)
	}

draw_troops : Extra, Stage, Library, Show.Art -> (Extra, Stage)
draw_troops = |extra, stage, library, art| {
	({ grounds, crowds, panels }, place) = extra.take()
	match crowds.replace(0, Troops.none) {
		Ok({ list, prev }) => {
			(drawn, s1) = prev.draw(stage, library, art.models())
			(place.put({ grounds, crowds: list.set(0, drawn) ?? [], panels }), s1)
		}
		Err(_) => (place.put({ grounds, crowds: [], panels }), stage)
	}
}

made_troops! : RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config, Kit.Spec(w, a, ev, c) => Try({}, Str)
made_troops! = |screen, config, spec|
	match spec.?troops {
		Ok(part) => (part.make!)(screen, config, part.conf)
		Err(MissingField) => Ok({})
	}

# The pipelines of the crowds. They read the keys of the models.
make_troops! : RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config, Troops.Config => Try({}, Str)
make_troops! = |screen, config, conf| {
	io = screen.device.host()
	made = RoccoGpu.make!(screen, Troops.kit(config, conf, loaded!(io).art.models())) ? GpuDevice.message
	io.write!(|k| { ..k, extra: k.extra.edit(|p| { ..p, crowds: p.crowds.map(|c| c.install(made)) }) })
	Ok({})
}

make_water! : RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config => Try({}, Str)
make_water! = |screen, config| {
	io = screen.device.host()
	made = RoccoGpu.make!(screen, Water.kit(config)) ? GpuDevice.message
	io.write!(|k| { ..k, extra: k.extra.edit(|p| { ..p, grounds: p.grounds.map(|ground| Water.install(ground, made)) }) })
	Ok({})
}

make_ground! : RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config, Stage.Parts, Terrain.Config => Try({}, Str)
make_ground! = |screen, config, parts, conf| {
	io = screen.device.host()
	made = RoccoGpu.make!(screen, Terrain.kit(config, conf)) ? GpuDevice.message
	ground = Terrain.new(conf).install(made, parts)
	io.write!(|k| { ..k, extra: k.extra.edit(|p| { ..p, grounds: [ground] }) })
	Ok({})
}

with_dev_room : List(U8) -> List(U8)
with_dev_room = |data|
	match DevMode.only(|{}| List.repeat(0, 2 * data.len() + 65536)) {
		On(room) => data.concat(room)
		Off => data
	}

make_painted! : RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config, Stage.Parts, Terrain.Config, { data : List(U8), source : Str, level : U32, rough : F32 } => Try({}, Str)
make_painted! = |screen, config, parts, conf, layer| {
	io = screen.device.host()
	made = RoccoGpu.make!(screen, Terrain.painted(Terrain.kit(config, conf), layer)) ? GpuDevice.message
	ground = Terrain.new(conf).install_painted(made, parts, layer)
	io.write!(|k| { ..k, extra: k.extra.edit(|p| { ..p, grounds: [ground] }) })
	Ok({})
}

make_textured! : RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config, Stage.Parts, Terrain.Config, { data : List(U8), source : Str, level : U32, relief : U32 } => Try({}, Str)
make_textured! = |screen, config, parts, conf, layer| {
	io = screen.device.host()
	made = RoccoGpu.make!(screen, Terrain.textured(Terrain.kit(config, conf), layer, Models.sheet_slots)) ? GpuDevice.message
	ground = Terrain.new(conf).install_textured(made, parts, layer)
	io.write!(|k| { ..k, extra: k.extra.edit(|p| { ..p, grounds: [ground] }) })
	Ok({})
}

take_ground : Extra, Cells, Frame.Arrivals, Stage -> (Cells, Stage)
take_ground = |extra, cells, mail, stage|
	match extra.get().grounds.first() {
		Ok(terrain) => cells.take(mail, stage, |s, piece, m| terrain.upload(s, piece, m))
		Err(_) => cells.take(mail, stage, |same, _, _| same)
	}

book! : Io(Kit(w, a, ev, c)), RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config, Stage.Parts, Kit.Spec(w, a, ev, c), (Str -> Str) => Try(Draw.Handles, Str)
book! = |io, screen, config, parts, spec, text_of| {
	words = spec.?words ?? Book.tiny
	index = if words.images.any(is_packed) {
		match spec.?packs {
			Ok(part) => (part.index!)(io)?
			Err(MissingField) => return Err(no_packs)
		}
	} else {
		Book.no_packs
	}
	RoccoText.make!(screen, config, parts, words, text_of, index, spec.?font_files ?? RoccoText.no_files)
}

pack_index! : Io(Kit(w, a, ev, c)) => Try(Pack.Index, Str)
pack_index! = |io| {
	bytes = RoccoAssets.file!(io, index_path)?
	Pack.read_index(bytes).map_err(|BadIndex(why)| "${index_path}: ${why}")
}

is_packed : Book.Art -> Bool
is_packed = |art|
	match art.from {
		Packed(_) => True
		_ => False
	}

index_path : Str
index_path = "packs.index"

index_problem : [Stale(Str), BadIndex(Str)] -> Str
index_problem = |e|
	match e {
		Stale(why) => "${index_path} is of another bake than the app: ${why}"
		BadIndex(why) => "${index_path}: ${why}"
	}

# Read the index, and want the packs of the first scene.
open_packs! : Io(Kit(w, a, ev, c)), List(Handle.Pack) => Try({}, Str)
open_packs! = |io, first| {
	if first.is_empty() {
		return Ok({})
	}
	bytes = RoccoAssets.file!(io, index_path)?
	library = loaded!(io).library.indexed(bytes) ? index_problem
	change!(io, |l| { ..l, library: first.fold(library, |all, pack| all.want({ owner: 0, pack, priority: 1 })) })
	Ok({})
}

load_packs! : Io(Kit(w, a, ev, c)), List(Handle.Pack), RoccoAssets.To(Kit(w, a, ev, c)) => Try({}, Str)
load_packs! = |io, first, to| {
	# A new load of the game stops this task of the old one.
	io.latest!(jobs_key, |own| take_jobs!(own, to))
	DevMode.watch_assets!(io, reload_key, index_bytes!, |own, paths, old| reload!(own, to, paths, old))
	if first.is_empty() {
		return Ok({})
	}
	io.when!(|k| first_packs(k.library, k.branches, first)) ?? Err("canceled")
}

# The end of the load of owner 0. Without it a pack failed, or one that a pack needs is missing.
first_packs : Library, List(RoccoAssets.Branch), List(Handle.Pack) -> Try(Try({}, Str), [Waits])
first_packs = |library, branches, wanted|
	if library.ready(0) {
		Ok(Ok({}))
	} else if RoccoAssets.running(branches, pack_key) > 0 or library.next().is_ok() {
		Err(Waits)
	} else {
		match branches.find_first(|b| b.key == pack_key) {
			Ok({ result: Err(why), .. }) => Ok(Err(why))
			_ => Ok(Err(problem_in(library, wanted)))
		}
	}

# The index that the library has, for `reload!`.
index_bytes! : Io(Kit(w, a, ev, c)) => List(U8)
index_bytes! = |io| RoccoAssets.file!(io, index_path) ?? []

# In `boink dev`, for changed files: take the new index when its packs fit the game, else keep
# the old packs and tell why in `fault`. It gives the index that the library has.
reload! : Io(Kit(w, a, ev, c)), RoccoAssets.To(Kit(w, a, ev, c)), List(Str), List(U8) => List(U8)
reload! = |io, to, paths, old| {
	if !paths.contains(index_path) or !io.read!(|k| k.library.is_indexed()) {
		return old
	}
	taken = match RoccoAssets.file!(io, index_path) {
		Ok(bytes) => match RoccoAssets.fits(old, bytes) {
			Ok({}) => change_packs!(io, to, bytes).map_ok(|_| bytes)
			Err(why) => Err(why)
		}
		Err(why) => Err(why)
	}
	match taken {
		Ok(bytes) => {
			change!(
				io,
				|l|
					match l.library.indexed(bytes) {
						Ok(library) => { ..l, library, fault: "" }
						Err(e) => { ..l, fault: kept_packs(index_problem(e)) }
					},
			)
			bytes
		}
		Err(why) => {
			change!(io, |l| { ..l, fault: kept_packs(why) })
			old
		}
	}
}

# Load the changed packs of the index `bytes` beside the old ones, which the game draws until then.
# `take_jobs!` loads those for which `Library.next_change` has no room or other rows.
change_packs! : Io(Kit(w, a, ev, c)), RoccoAssets.To(Kit(w, a, ev, c)), List(U8) => Try({}, Str)
change_packs! = |io, to, bytes| {
	# No other task and no turn runs between the read and the write.
	change = match io.read!(|k| k.library.next_change(bytes)) {
		Ok(found) => found
		Err(Nothing) => return Ok({})
	}
	end! = |result| change!(io, |l| { ..l, library: l.library.end_change(change, result) })
	change!(io, |l| { ..l, library: l.library.begin_change(change) })
	match RoccoAssets.run!(to, io, change.job) {
		Ok({ loaded, groups }) => {
			end!(Ok(loaded))
			show!(io, to, change.job.pack, change.job.ticket, groups, NoEnd)
			change_packs!(io, to, bytes)
		}
		Err(text) => {
			end!(Err(text))
			Err(text)
		}
	}
}

# In `boink dev`: each pack whose models the game draws and does not load is once in `fault`, after
# another fault is gone. Only numbers leave a read: a part of the model in a task makes the next
# write copy it.
tell_boxes! : Io(Kit(w, a, ev, c)), List(U32) => Try({}, [Canceled])
tell_boxes! = |io, told| {
	fresh = |k|
		match Kit.unasked(k) {
			Ok({ id, .. }) if k.fault == "" and !told.contains(id.shr_zf_wrap(16)) => Ok(id)
			_ => Err(None)
		}
	_ = io.when!(fresh)?
	# A game can ask for a pack some frames after it draws the model.
	io.sleep!(500)?
	match io.read!(fresh) {
		Ok(id) => {
			names = (RoccoAssets.file!(io, "packs.names") ?? []) |> Str.from_utf8_lossy
			change!(io, |l| { ..l, fault: if (l.library.is_indexed()) box_text(id, l.library.unwanted(id) ?? "", names) else no_packs })
			tell_boxes!(io, told.append(id.shr_zf_wrap(16)))
		}
		Err(None) => tell_boxes!(io, told)
	}
}

box_text : U32, Str, Str -> Str
box_text = |id, pack, names| {
	start = "${id.to_str()} "
	model = match names.split_on("\n").find_first(|line| line.starts_with(start)) {
		Ok(line) => "the model `${line.drop_prefix(start)}`"
		Err(_) => "model ${id.bitwise_and(0xFFFF).to_str()} of the pack `${pack}`"
	}
	"${model} has no picture, because nothing loads the pack `${pack}`: add its `pack` to `Kit.packs` in the spec, or call `Kit.want`"
}

expect box_text(131073, "houses", "65536 Foot.drummer\n131073 Houses.hall") == "the model `Houses.hall` has no picture, because nothing loads the pack `houses`: add its `pack` to `Kit.packs` in the spec, or call `Kit.want`"
expect box_text(131073, "houses", "1310730 Houses.hall").starts_with("model 1 of the pack `houses` has")

lost_text : U32 -> Str
lost_text = |count| "a picture left out ${count.to_str()} draws or lamps: it can have ${Stage.most_lamps.to_str()} lamps, and all draws and lamps must fit into `frame_bytes` of its `Stage.Config`"

expect lost_text(3).starts_with("a picture left out 3 draws or lamps: it can have 256 lamps, ")

wide_text : Str
wide_text = "a `Spot` with `casts` has no shadow, because its `outer` is more than 80 degrees (1.396): make it narrower, or use two spots"

boxes_key : Str
boxes_key = "rocco.Kit.boxes"

kept_packs : Str -> Str
kept_packs = |why| "the new assets do not fit, the old ones stay: ${why}"

reload_key : Str
reload_key = "rocco.Kit.reload"

# In `boink dev`: take the values of the files `part.data` after each change. A value that does not
# fit leaves the game as it is, and `fault` tells why.
watch_level! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c), Kit.LivePart(w, a, ev, c) => {}
watch_level! = |io, spec, part|
	DevMode.watch_assets!(
		io,
		level_key,
		|_| {},
		|own, paths, _| take_data!(own, spec, part, part.data.keep_if(|name| paths.contains(name))),
	)

take_data! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c), Kit.LivePart(w, a, ev, c), List(Str) => {}
take_data! = |io, spec, part, names|
	for name in names {
		match RoccoAssets.file!(io, name) {
			Ok([]) => {}
			Ok(bytes) =>
				io.write!(
					|k|
						# The land stays in the picture. A map with other heights asks for its tiles with `Show.remake_ground`.
						match with_game(k, spec, |game| (part.take)(game, name, bytes)) {
							Ok(next) => if (k.fault.starts_with(old_value(name))) { ..next, fault: "" } else next
							Err(why) => { ..k, fault: "${old_value(name)}${why}" }
						},
				)
			Err(why) => io.write!(|k| { ..k, fault: why })
		}
	}

# All files of a module, such as Field.rows and Field.shapes, have one text.
old_value : Str -> Str
old_value = |name| "the new ${name.split_on(".").first() ?? name} does not fit, the old one stays: "

level_key : Str
level_key = "rocco.Kit.level"

keep_of : Kit.Spec(w, a, ev, c), Lens(m, Kit(w, a, ev, c)) -> Ctx.Keep(m)
keep_of = |spec, lens| {
	rest = without_lists(spec)
	{
		save: |m| {
			k = lens.read(m)
			match rest.?live {
				Ok(On(part)) if Game.tick(k.game) > 0 => Ok(hex((part.save)(k.game)))
				Ok(On(_)) => Err("the game has not started")
				_ => Err(no_live)
			}
		},
		load: |text, fresh|
			match (rest.?live, rest.?open!) {
				(Ok(On(_)), Ok(_)) => Err("`open!` makes the world of this game, so it starts again")
				(Ok(On(part)), _) => {
					bytes = of_hex(text) ? |_| "the text is damaged"
					k = Kit.reload(lens.read(fresh), rest, |game| (part.load)(game, bytes))?
					Ok(lens.put(fresh, k))
				}
				_ => Err(no_live)
			},
	}
}

no_live : Str
no_live = "the spec of the Kit has no `live`"

hex : List(U8) -> Str
hex = |bytes| {
	digits = "0123456789abcdef".to_utf8()
	digit = |n| digits.get(n.to_u64()) ?? '0'
	Str.from_utf8_lossy(bytes.fold(List.with_capacity(2 * bytes.len()), |out, b| out.append(digit(b // 16)).append(digit(b % 16))))
}

of_hex : Str -> Try(List(U8), [NotHex])
of_hex = |text| {
	digits = text.to_utf8()
	value = |at|
		match digits.get(at) {
			Ok(b) if b >= '0' and b <= '9' => Ok(b - '0')
			Ok(b) if b >= 'a' and b <= 'f' => Ok(b - 'a' + 10)
			_ => Err(NotHex)
		}
	bytes_from : List(U8), U64 -> Try(List(U8), [NotHex])
	bytes_from = |out, at| if (at >= digits.len()) Ok(out) else bytes_from(out.append(value(at)? * 16 + value(at + 1)?), at + 2)
	bytes_from(List.with_capacity(digits.len() // 2), 0)
}

expect of_hex(hex([0, 9, 10, 255])) == Ok([0, 9, 10, 255]) and hex([0, 171]) == "00ab"
expect of_hex("abc") == Err(NotHex) and of_hex("0G") == Err(NotHex)

jobs_key : Str
jobs_key = "rocco.Kit.jobs"

# The branch of the packs that load.
pack_key : Str
pack_key = "packs"

most_packs : U64
most_packs = 4

# How many textures, with their maps, get their large levels at the same time.
most_large : U64
most_large = 4

# Start each load that the library wants, in a task of its own. Only this task takes jobs.
take_jobs! : Io(Kit(w, a, ev, c)), RoccoAssets.To(Kit(w, a, ev, c)) => Try({}, [Canceled])
take_jobs! = |io, to| {
	# No other task and no turn runs between the end of the wait and the write.
	job = io.when!(next_job)?
	change!(
		io,
		|l|
			match job {
				Whole(whole) => { ..l, library: l.library.begin(whole), branches: RoccoAssets.started(l.branches, pack_key) }
				Large(large) => { ..l, library: l.library.begin_detail(large) }
			},
	)
	io.run!(
		|own|
			match job {
				Whole(whole) => {
					load_pack!(own, to, whole)
					Ok({})
				}
				Large(large) => load_large!(own, to, large)
			},
	)
	take_jobs!(io, to)
}

# Packs come first. The large levels wait until the game runs.
next_job : Kit(w, a, ev, c) -> Try(Kit.Job, [Nothing])
next_job = |k| {
	pack = if (RoccoAssets.running(k.branches, pack_key) < most_packs) k.library.next() else Err(Nothing)
	match pack {
		Ok(job) => Ok(Whole(job))
		Err(Nothing) => if (k.status == Ready) k.library.next_detail(most_large).map_ok(|job| Large(job)) else Err(Nothing)
	}
}

load_pack! : Io(Kit(w, a, ev, c)), RoccoAssets.To(Kit(w, a, ev, c)), Library.Job => {}
load_pack! = |io, to, job|
	match RoccoAssets.run!(to, io, job) {
		Ok({ loaded, groups }) => show!(io, to, job.pack, job.ticket, groups, Pack(job, Ok(loaded)))
		Err(text) => show!(io, to, job.pack, job.ticket, RoccoAssets.no_groups, Pack(job, Err(text)))
	}

# Draw with `groups` from the next turn on, if the pack still holds their textures. In the same write
# a job ends: that of the pack, or that of its large levels.
show! : Io(Kit(w, a, ev, c)), RoccoAssets.To(Kit(w, a, ev, c)), U32, U64, RoccoAssets.Groups, [Pack(Library.Job, Try(Library.Loaded, Str)), Levels(Library.Detail), NoEnd] => {}
show! = |io, to, pack, ticket, groups, end| {
	before = groups_at(loaded!(io).art.models(), groups)
	change!(io, |l| shown(l, pack, ticket, groups, end))
	is_shown = groups_at(loaded!(io).art.models(), groups) == groups.made.groups
	RoccoAssets.free!(to.screen.device, if (is_shown) before else groups.made.groups)
}

shown : Load(a), U32, U64, RoccoAssets.Groups, [Pack(Library.Job, Try(Library.Loaded, Str)), Levels(Library.Detail), NoEnd] -> Load(a)
shown = |l, pack, ticket, groups, end| {
	(library, fault, branches) = match end {
		Pack(job, result) => {
			ended = RoccoAssets.ended(l.branches, pack_key, result.map_ok(|_| {}))
			(l.library.finish(job, result), fault_in(result, l), ended)
		}
		Levels(job) => (l.library.finish_detail(job, Loaded), l.fault, l.branches)
		NoEnd => (l.library, l.fault, l.branches)
	}
	status = match l.status {
		Loading(_) => Loading(done_part(library.progress(0)))
		other => other
	}
	art = if (library.holds(pack, ticket)) l.art.with_models(Models.with_sheets(l.art.models(), groups.sheets, groups.made)) else l.art
	{ ..l, library, fault, status, art, branches }
}

# A pack that fails before the game is ready ends the load, and the reason is in `status`.
fault_in : Try(Library.Loaded, Str), Load(a) -> Str
fault_in = |result, l|
	match result {
		Err(text) => if (l.status == Ready) text else l.fault
		Ok(_) => l.fault
	}

# The groups that the models have now for the sheets of `groups`.
groups_at : Models.Handles, RoccoAssets.Groups -> List(U64)
groups_at = |handles, groups| groups.sheets.map(|s| Models.sheet_group(handles, s.sheet.slot)).keep_if(|id| id != 0)

# Load the large levels of a set of maps. After a problem the small levels stay, and a later try
# comes after a pause that gets longer.
load_large! : Io(Kit(w, a, ev, c)), RoccoAssets.To(Kit(w, a, ev, c)), Library.Detail => Try({}, [Canceled])
load_large! = |io, to, job| {
	done = match RoccoAssets.run_detail!(to, io, job) {
		Ok({}) => sharpen!(io, to, job, blur_steps - 1)
		Err(text) => Err(text)
	}
	match done {
		Ok({}) => {
			if job.tries > 0 {
				change!(io, |l| { ..l, fault: solved(l.fault, job.files) })
			}
			Ok({})
		}
		Err(text) => {
			change!(
				io,
				|l| {
					# Another job can have freed the textures while this one loaded.
					fault = if (l.library.holds(job.pack, job.ticket)) text else l.fault
					{ ..l, library: l.library.finish_detail(job, Failed), fault }
				},
			)
			io.sleep!(pause_ms(job.tries))?
			change!(io, |l| { ..l, library: l.library.retry_detail(job) })
			Ok({})
		}
	}
}

# The fault without the problem of an earlier try, which starts with the path of its file.
solved : Str, List(Str) -> Str
solved = |fault, files| if (files.any(|path| fault.starts_with("${path}: "))) "" else fault

pause_ms : U32 -> U64
pause_ms = |tries| [1.U64, 2, 4, 8, 16, 32].get(tries.to_u64()).ok_or(60) * 1000

# The frames in which the large levels come in.
blur_steps : U32
blur_steps = 8

# Show the large levels, a little more in each frame, so that no texture jumps.
sharpen! : Io(Kit(w, a, ev, c)), RoccoAssets.To(Kit(w, a, ev, c)), Library.Detail, U32 => Try({}, Str)
sharpen! = |io, to, job, step|
	if !loaded!(io).library.holds(job.pack, job.ticket) {
		Ok({})
	} else {
		groups = RoccoAssets.groups!(to, job.sheets, step.to_f32() / blur_steps.to_f32())?
		show!(io, to, job.pack, job.ticket, groups, if (step == 0) Levels(job) else NoEnd)
		if step == 0 {
			Ok({})
		} else {
			_ = io.sleep!(frame_ms)
			sharpen!(io, to, job, step - 1)
		}
	}

frame_ms : U64
frame_ms = 16

done_part : Library.Progress -> F32
done_part = |p| if (p.total == 0) 0 else p.done.to_f32() / p.total.to_f32()

# Why no job is left although a pack is missing.
problem_in : Library, List(Handle.Pack) -> Str
problem_in = |library, wanted|
	wanted.fold(
		"a pack that another one needs is missing",
		|found, pack|
			match library.state(pack) {
				Failed(why) => "pack ${pack.id.to_str()}: ${why}"
				_ => found
			},
	)

expect fault_of("a", []) == "a"
expect fault_of("a", [FrameStats({ allocs: 1, bytes: 1, commands_moved: False, largest: 1, cpu_ns: 1 })]) == "a"
expect fault_of("a", [DeviceLost("gone")]) == "the GPU device was lost: gone"
expect solved("a.tex: gone", ["b.tex", "a.tex"]) == "" and solved("a.tex: gone", ["b.tex"]) == "a.tex: gone"
expect [0, 1, 5, 6, 99].map(pause_ms) == [1000, 2000, 32000, 60000, 60000]
expect done_part({ done: 1, total: 4, failed: 0 }) == 0.25 and done_part({ done: 0, total: 0, failed: 0 }) == 0

# `made_land` takes another ground in place of `ground`.
expect {
	land : Kit.CellStream(U8, Kit(U8, U8, U8, U8))
	land = Kit.made_land({ width: 32, depth: 32, height: |_, _| 0, material: |_, _| 0, materials: [], ground: |conf| Kit.ground({ ..conf, slots: 7 }) })
	plain : Kit.CellStream(U8, Kit(U8, U8, U8, U8))
	plain = Kit.made_land({ width: 32, depth: 32, height: |_, _| 0, material: |_, _| 0, materials: [] })
	slots = |stream| stream.?ground.map_ok(|g| g.conf.slots) ?? 0
	slots(land) == 7 and slots(plain) == plain.cells.capacity
}
