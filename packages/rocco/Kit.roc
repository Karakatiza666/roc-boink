import assets.Handle
import assets.Library
import assets.Pack
import core.Audio
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.Saves
import draw.Draw
import draw.Models
import input.Actions
import input.Bindings
import input.Mapper
import input.Rumble
import phys.Phys
import rb.Cues
import rb.Game
import sound.Mix
import sound.Speakers
import stage.Stage
import stream.Cells
import stream.Zone
import text.Book
import RoccoAssets
import RoccoFrame
import RoccoGpu
import RoccoInput
import RoccoSound
import RoccoText
import Show

## The frame loop and the load task of a game. The game writes its world, its `Game.Spec`, its
## keys, and a function `show`. `Kit` does the rest.
##
## ```roc
## spec : Kit.Spec(W, Act, Ev, Cue)
## spec = { canvas: "board", picture: Stage.flat, keys, game, start, show }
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
	mapper : Mapper(a),
	speakers : Speakers,
	rumble : Rumble,
	stage : Stage,
	models : Models,
	library : Library,
	art : Show.Art,
	cells : Cells,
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

	# Engine: whether the last turn changed `fault` or `paused`, the job of the load task, and whether the
	# game asked for storage that the browser keeps.
	told : Bool,
	job : List(Library.Job),
	kept : Bool,
}.{

	## `Loading` has the loaded part of the packs, 0 to 1.
	Status := [Loading(F32), Ready, Failed(Str)].{
		is_eq : _
	}

	## | Field | Content |
	## | --- | --- |
	## | `canvas` | the name of the canvas: `<canvas data-gpu="NAME">` |
	## | `picture` | `Stage.flat`, `Stage.solid` or `Stage.light_solid`, or one with other fields |
	## | `start` | the world at the start, with room in its stores |
	## | `open!` | the world, when it needs a task, such as a physics service. `start` then gives an empty one |
	## | `packs` | the packs that the first scene needs. `library` sets the room for all packs and lists the ones that load later |
	## | `words`, `text_of` | the images and texts, and the text of a key. The default is `Book.tiny`, with keys as texts |
	## | `font_files` | write `Book.file_sheet` when a font of `words` is a `File` |
	## | `sounds` | write `Speakers.take`. It plays the cues, whose type has `sound : c -> Speakers.Say` |
	## | `mix` | the buses. The default is `Mix.standard`. Audio opens when the spec has `sounds` or `mix` |
	## | `rumble` | write `Rumble.take`. The cue type has `rumble : c -> Rumble.Say` |
	## | `control` | runs before the steps of each frame, also in a pause, for a change of `mode` or `input`: a key that pauses the game, or a context of the keys that is on in a menu. The steps of the frame have the new mode, and the actions from before it |
	## | `menu` | the actions that move the focus of the page: `\|out, acts\| Menu.write(out, acts, [(Up, Up), ..])` |
	## | `room` | instances of models and voices at once, before a list grows. The default is 4,096 and 64 |
	## | `stream` | the cells of a large world, its `Zone`, and its seed. `lanes!` opens the workers and gives their ports |
	Spec(w, a, ev, c) : {
		canvas : Str,
		picture : Stage.Config,
		keys : Bindings(a),
		game : Game.Spec(w, Actions(a), ev, c, RoccoFrame.Lent),
		start : {} -> w,
		show : w, Show -> Show,
		open! ?: Io({}) => Try(w, Str),
		packs ?: List(Handle.Pack),
		library ?: Library.Config,
		words ?: Book.Spec,
		text_of ?: Str -> Str,
		font_files ?: RoccoText.Metrics,
		sounds ?: Speakers, Library, Cues(c) -> Speakers,
		mix ?: Mix,
		rumble ?: Rumble, Cues(c) -> Rumble,
		control ?: Kit(w, a, ev, c), Actions(a) -> Kit(w, a, ev, c),
		menu ?: List(U8), Actions(a) -> List(U8),
		room ?: { models : U64, voices : U64 },
		stream ?: { cells : Cells.Config, zone : w -> Zone, seed : w -> U64, lanes! : Io({}) => Try(List(U32), Str) },
	}

	## The loop for the field `game` of `App`. `at` is the path of the `Kit` in the model.
	## Give the loop a name of its own with a type, as above: the compiler makes such a constant
	## once. A call inside `App.{ .. }` runs in each turn, with 7 more allocations.
	loop : Kit.Spec(w, a, ev, c), Str, Lens(m, Kit(w, a, ev, c)) -> Frame.Loop(m)
	loop = |spec, at, lens| Frame.loop(RoccoFrame.spec(spec.canvas, at, spec.game), lens, |k, i| Kit.turn(spec, k, i), Kit.out)

	## The kit for the model, in `init!`. It starts the load task.
	start! : Ctx(m), Kit.Spec(w, a, ev, c), Lens(m, Kit(w, a, ev, c)) => Kit(w, a, ev, c)
	start! = |ctx, spec, lens| {
		ctx.latest!(task_key, |io| Kit.load!(io.focus(lens), spec))
		Kit.new(spec)
	}

	## Load again, after `Failed` or a lost device. The world stays.
	restart! : Io(m), Kit.Spec(w, a, ev, c), Lens(m, Kit(w, a, ev, c)) => {}
	restart! = |io, spec, lens| io.latest!(task_key, |io2| Kit.load!(io2.focus(lens), spec))

	## Start a new game with this world. The clock starts at 0, and the cells of the old world
	## are dropped.
	play : Kit(w, a, ev, c), Kit.Spec(w, a, ev, c), w -> Kit(w, a, ev, c)
	play = |k, spec, w1| { ..k, game: Game.start(spec.game, w1), cells: cells_for(spec, k.cells, w1) }

	## Load a save: `read` makes the game from the one that runs, with `Reload.game` of the
	## package `game` or `Save.read_game` of `save`. After an error the old game goes on. The
	## cells of the old world are dropped.
	reload : Kit(w, a, ev, c), Kit.Spec(w, a, ev, c), (Game.State(w, Actions(a), ev, c) -> Try(Game.State(w, Actions(a), ev, c), err)) -> Try(Kit(w, a, ev, c), err)
	reload = |k, spec, read| {
		game = read(k.game)?
		Ok({ ..k, game, cells: cells_for(spec, k.cells, game.user) })
	}

	world : Kit(w, a, ev, c) -> w
	world = |k| k.game.user

	## Pause, slow motion and single steps.
	mode : Kit(w, a, ev, c), Game.Mode -> Kit(w, a, ev, c)
	mode = |k, m| { ..k, game: Game.set_mode(k.game, m), paused: m == Paused }

	## Change the settings of the input, such as `Mapper.turn_on` of a context.
	input : Kit(w, a, ev, c), (Mapper(a) -> Mapper(a)) -> Kit(w, a, ev, c)
	input = |k, f| { ..k, mapper: f(k.mapper) }

	## Load a pack while the game runs. The load task sees a write of a handler or a task, so do
	## not call it in a frame. `Library.release` with the same owner gives the pack back. Owner 0
	## has the packs of the spec.
	want : Kit(w, a, ev, c), { owner : U32, pack : Handle.Pack, priority : U32 } -> Kit(w, a, ev, c)
	want = |k, w| { ..k, library: k.library.want(w) }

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
		sprites = book!(screen, config, parts, spec, text_of)?
		io.write!(|k| { ..k, stage: k.stage.install(parts), art: { ..k.art, sprites } })
		Ok({})
	}

	## A kit with no GPU objects. It draws nothing.
	new : Kit.Spec(w, a, ev, c) -> Kit(w, a, ev, c)
	new = |spec| {
		room = spec.?room ?? { models: 4096, voices: 64 }
		{
			game: Game.start(spec.game, (spec.start)({})),
			mapper: Mapper.new({}),
			speakers: Speakers.new({ voices: room.voices }),
			rumble: Rumble.none,
			stage: Stage.new(spec.picture),
			models: Models.new(room.models),
			library: Library.new({ ..Library.defaults, sheets: 0 }),
			art: { models: no_models, sprites: Draw.no_handles },
			cells: RoccoFrame.no_cells({}),
			enc: Encoder.new({}),
			devices: List.with_capacity(256),
			events: List.with_capacity(1024),
			status: Loading(0),
			fault: "",
			paused: False,
			told: False,
			job: [],
			kept: False,
		}
	}

	## The load task: the GPU objects, the packs, the texts and the audio, then the packs that
	## the game loads while it runs. An error is in `status` or, for a later pack, in `fault`.
	load! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => Try({}, [Canceled])
	load! = |io, spec|
		match first_load!(io, spec) {
			Ok(to) => {
				io.write!(|k| { ..k, status: Ready })
				later_loads!(io, to)
			}
			Err(text) => {
				io.write!(|k| { ..k, status: Failed(text) })
				Ok({})
			}
		}

	## One turn: `step`, then `show` or `quiet`. A game that is not `Ready` stands still.
	turn : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Frame.Input -> Kit(w, a, ev, c)
	turn = |spec, k, i|
		match (k.status, i.turn) {
			(Ready, Vsync) => Kit.show(spec, Kit.step(spec, k, i), i)
			(Ready, Arrival(_)) => Kit.quiet(Kit.step(spec, k, i))
			_ => Kit.idle(k, i)
		}

	## A turn with no step and no picture.
	idle : Kit(w, a, ev, c), Frame.Input -> Kit(w, a, ev, c)
	idle = |k, i| {
		{ game, mapper, speakers, rumble, stage, models, library, art, cells, enc, devices, events, status, fault, paused, told: _, job, kept } = k
		{ game, mapper, speakers, rumble, stage: stage.turn().finish(), models, library, art, cells, enc, devices, events, status, fault: fault_of(fault, i.reports), paused, told: !i.reports.is_empty(), job, kept }
	}

	## The input, the arrivals and the fixed steps. What they post is in `enc`.
	step : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Frame.Input -> Kit(w, a, ev, c)
	step = |spec, k, i| {
		acts = RoccoInput.actions(k.mapper, spec.keys, i)
		before = k.paused
		{ game, mapper, speakers, rumble, stage, models, library, art, cells, enc, devices, events, status, fault, paused, told: _, job, kept } = controlled(spec, { ..k, mapper: acts.mapper }, acts.first)
		(cells1, enc1) = streamed(spec, cells, enc.reset(), game.user, stage, i)
		(game1, x) = Game.step(spec.game, game, { now_ns: i.now_ns, first: acts.first, later: acts.later }, RoccoFrame.lend(enc1, i, cells1, events))
		{
			game: game1,
			mapper,
			speakers,
			rumble,
			stage: stage.turn(),
			models,
			library,
			art,
			cells: x.cache,
			enc: x.post,
			devices: menu(spec, devices.clear(), acts.first),
			events: x.events,
			status,
			fault: fault_of(fault, i.reports),
			paused,
			told: !i.reports.is_empty() or paused != before,
			job,
			kept,
		}
	}

	## The picture, the sound and the rumble of the frame.
	show : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Frame.Input -> Kit(w, a, ev, c)
	show = |spec, k, i| {
		{ game, mapper, speakers, rumble, stage, models, library, art, cells, enc, devices, events, status, fault, paused, told, job, kept } = k
		alpha = Game.alpha(game)
		heard = cued(spec, speakers.begin(RoccoSound.clock(i, game, spec.game.step_ns)), library, game.cues)
		seen = (spec.show)(game.user, Show.make({ stage, models, speakers: heard, library, art, cells, alpha, size: RoccoFrame.size(i), device: mapper.device() })).parts()
		(speakers1, enc1) = seen.speakers.finish(enc)
		(rumble1, devices1) = shaken(spec, rumble, devices, game.cues, i.gap_ns)
		enc2 = posted(enc1, devices1, Game.tick(game))
		{
			game: Game.sent(game),
			mapper,
			speakers: speakers1,
			rumble: rumble1,
			stage: seen.stage.records(enc2.bytes()).finish(),
			models: seen.models,
			library: seen.library,
			art: seen.art,
			cells: seen.cells,
			enc: enc2,
			devices: devices1,
			events,
			status,
			fault,
			paused,
			told,
			job,
			kept,
		}
	}

	## An arrival turn: the posts, and no picture.
	quiet : Kit(w, a, ev, c) -> Kit(w, a, ev, c)
	quiet = |k| {
		{ game, mapper, speakers, rumble, stage, models, library, art, cells, enc, devices, events, status, fault, paused, told, job, kept } = k
		{ game, mapper, speakers, rumble, stage: stage.records(enc.bytes()).finish(), models, library, art, cells, enc, devices, events, status, fault, paused, told, job, kept }
	}

	## The output of a turn, for `Frame.loop`.
	out : Kit(w, a, ev, c) -> Frame.Out
	out = |k| {
		o = RoccoFrame.out(k.stage.commands(), k.game)
		{ ..o, changed: if (k.told) o.changed.bitwise_or(0x8000_0000_0000_0000) else o.changed }
	}
}

task_key : Str
task_key = "rocco.Kit"

no_models : Models.Handles
no_models = { vertices: 0, skinned: 0, indices: 0, materials: 0, joints: 0, keys: 0, poses: 0, pose: 0, posed: 0, sampler: 0, blank: 0, records: 0, kinds: [], skinned_kinds: [], plain: 0, sheets: [] }

# ------------------------------------------------------------ the parts of a turn

cells_for : Kit.Spec(w, a, ev, c), Cells, w -> Cells
cells_for = |spec, cells, world|
	match spec.?stream {
		Ok(s) => cells.restart((s.seed)(world))
		Err(MissingField) => cells
	}

streamed : Kit.Spec(w, a, ev, c), Cells, Encoder, w, Stage, Frame.Input -> (Cells, Encoder)
streamed = |spec, cells, enc, world, stage, i|
	match spec.?stream {
		Ok(s) => {
			(cells1, _) = cells.look(stage.eye_of().eye, (s.zone)(world), i.now_ns).take(i.mail, {}, |acc, _, _| acc)
			cells1.ask(enc, (s.seed)(world))
		}
		Err(MissingField) => (cells, enc)
	}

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

controlled : Kit.Spec(w, a, ev, c), Kit(w, a, ev, c), Actions(a) -> Kit(w, a, ev, c)
controlled = |spec, k, acts|
	match spec.?control {
		Ok(f) => f(k, acts)
		Err(MissingField) => k
	}

menu : Kit.Spec(w, a, ev, c), List(U8), Actions(a) -> List(U8)
menu = |spec, devices, acts|
	match spec.?menu {
		Ok(write) => write(devices, acts)
		Err(MissingField) => devices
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

To(w, a, ev, c) : { to : RoccoAssets.To(Kit(w, a, ev, c)), sheets : RoccoAssets.Sheets }

open_stage! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => Try((RoccoGpu.Screen(Kit(w, a, ev, c)), Stage.Config, Stage.Parts), Str)
open_stage! = |io, spec| {
	screen = RoccoGpu.open!(io, spec.canvas) ? GpuDevice.message
	caps = screen.render.caps!() ? GpuDevice.message
	config = Stage.fit(spec.picture, caps)
	made = RoccoGpu.make!(screen, Stage.kit(config)) ? GpuDevice.message
	Ok((screen, config, Stage.parts(config, screen.surface.id, made)))
}

# Everything that the first scene needs.
first_load! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => Try(To(w, a, ev, c), Str)
first_load! = |io, spec| {
	io.write!(|k| { ..k, status: Loading(0), fault: "", job: [] })
	(screen, config, parts) = open_stage!(io, spec)?
	packs = spec.?packs ?? []
	room = spec.?library ?? { ..Library.defaults, packs }
	variant = if (config.caps.bc) Bc else if (config.caps.astc) Astc else Plain
	library = Library.new({ ..room, variant }).builtin(Models.built_in({}))
	handles = models!(screen, config, parts, room)?
	sound = audio!(io, spec)?
	port = match sound {
		Sound(audio) => audio.port()
		NoSound => 0
	}
	io.write!(|k| { ..k, stage: Stage.new(config).install(parts), art: { ..k.art, models: handles }, library, speakers: k.speakers.on_port(port) })
	to = { to: { screen, config, sound, handles }, sheets: [] }
	loaded = if packs.is_empty() {
		to
	} else {
		bytes = RoccoAssets.file!(io, index_path)?
		indexed = library.indexed(bytes) ? index_problem
		wanted = packs.fold(indexed, |l, pack| l.want({ owner: 0, pack, priority: 1 }))
		io.write!(|k| { ..k, library: wanted })
		packs!(io, packs, to)?
	}
	sprites = book!(screen, config, parts, spec, spec.?text_of ?? |key| key)?
	io.write!(|k| { ..k, art: { ..k.art, sprites } })
	stream!(io, spec)?
	match spec.?open! {
		Ok(open!) =>
			if io.read!(|k| Game.tick(k.game)) == 0 {
				made = open!(io.effects())?
				io.write!(|k| Kit.play(k, spec, made))
			}
		Err(MissingField) => {}
	}
	Ok(loaded)
}

models! : RoccoGpu.Screen(s), Stage.Config, Stage.Parts, Library.Config => Try(Models.Handles, Str)
models! = |screen, config, parts, room|
	match config.picture {
		Flat => Ok(no_models)
		_ => {
			pose = Gpu.on(screen.device).pipeline!(Models.pose_kernel) ? GpuDevice.message
			made = RoccoGpu.make!(screen, Models.kit(config, room)) ? GpuDevice.message
			handles = Models.handles(parts, made, pose.id)
			built_in = Models.fill(Stage.new(config).install(parts).turn(), handles).finish()
			RoccoGpu.submit!(screen, built_in.commands()) ? GpuDevice.message
			Ok(handles)
		}
	}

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

stream! : Io(Kit(w, a, ev, c)), Kit.Spec(w, a, ev, c) => Try({}, Str)
stream! = |io, spec|
	match spec.?stream {
		Ok(s) => {
			lanes = (s.lanes!)(io.effects())?
			cells = Cells.new({ ..s.cells, lanes }) ? |Refused(why)| "the cells: ${Str.join_with(why, ", ")}"
			io.write!(|k| { ..k, cells: cells.restart((s.seed)(k.game.user)) })
			Ok({})
		}
		Err(MissingField) => Ok({})
	}

book! : RoccoGpu.Screen(s), Stage.Config, Stage.Parts, Kit.Spec(w, a, ev, c), (Str -> Str) => Try(Draw.Handles, Str)
book! = |screen, config, parts, spec, text_of| {
	words = spec.?words ?? Book.tiny
	index = if words.images.any(is_packed) {
		bytes = RoccoAssets.file!(screen.device.host(), index_path)?
		Pack.read_index(bytes) ? |BadIndex(why)| "${index_path}: ${why}"
	} else {
		Book.no_packs
	}
	RoccoText.make!(screen, config, parts, words, text_of, index, spec.?font_files ?? RoccoText.no_files)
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

# Load until owner 0 has its packs.
packs! : Io(Kit(w, a, ev, c)), List(Handle.Pack), To(w, a, ev, c) => Try(To(w, a, ev, c), Str)
packs! = |io, wanted, t| {
	if io.read!(|k| k.library.ready(0)) {
		return Ok(t)
	}
	match take_job!(io) {
		Ok(job) => {
			(t1, result) = job!(io, t, job)
			result?
			io.write!(|k| { ..k, status: Loading(part(k.library.progress(0))) })
			packs!(io, wanted, t1)
		}
		Err(Nothing) => Err(io.read!(|k| problem_in(k.library, wanted)))
	}
}

# The loads of a game that runs.
later_loads! : Io(Kit(w, a, ev, c)), To(w, a, ev, c) => Try({}, [Canceled])
later_loads! = |io, t| {
	_ = io.when!(|k| k.library.next())?
	match take_job!(io) {
		Ok(job) => {
			(t1, result) = job!(io, t, job)
			match result {
				Ok({}) => {}
				Err(text) => io.write!(|k| { ..k, fault: text })
			}
			later_loads!(io, t1)
		}
		Err(Nothing) => later_loads!(io, t)
	}
}

# `next` and `begin` in one write, so that no other change of the library comes between them.
take_job! : Io(Kit(w, a, ev, c)) => Try(Library.Job, [Nothing])
take_job! = |io| {
	io.write!(
		|k|
			match k.library.next() {
				Ok(job) => { ..k, library: k.library.begin(job), job: [job] }
				Err(Nothing) => { ..k, job: [] }
			},
	)
	io.read!(|k| k.job).first().map_err(|_| Nothing)
}

job! : Io(Kit(w, a, ev, c)), To(w, a, ev, c), Library.Job => (To(w, a, ev, c), Try({}, Str))
job! = |io, { to, sheets }, job| {
	done = RoccoAssets.run!(to, sheets, job)
	io.write!(|k| { ..k, library: k.library.finish(job, done.loaded), art: { ..k.art, models: done.handles }, job: [] })
	({ to: { ..to, handles: done.handles }, sheets: done.sheets }, done.loaded.map_ok(|_| {}))
}

part : Library.Progress -> F32
part = |p| if (p.total == 0) 0 else p.done.to_f32() / p.total.to_f32()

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
expect part({ done: 1, total: 4, failed: 0 }) == 0.25 and part({ done: 0, total: 0, failed: 0 }) == 0
