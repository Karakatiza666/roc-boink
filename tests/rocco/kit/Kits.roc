import assets.Library
import assets.Pack
import core.Encoder
import core.Frame
import core.Lens
import debug.Debug
import debug.Setting
import draw.Draw
import draw.Models
import input.Rebind
import math.Camera
import samples.Samples
import text.Book
import rb.Game
import rocco.Extra
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoLand
import rocco.RoccoMade
import rocco.RoccoSound
import rocco.Show
import sound.Speakers
import stage.Stage
import stream.Cells
import stream.Land
import terrain.HeightTable
import terrain.Terrain
import Cove
import CovePacks
import Dots
import Fake

## The tests of `Kit` with no host.
Kits :: [].{

	## The first moment of a test, in nanoseconds.
	begin_ns : U64
	begin_ns = 1000000000
}

Coves : Kit(Cove.W, Cove.Act, Cove.Ev, Cove.Cue)

DotsKit : Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)

# The input of turn `n`, with KeyD held.
input : U64 -> Frame.Input
input = |n| Frame.decode(Fake.raw({ now_ns: Kits.begin_ns + n * 16666667, held: True, arrival: 0 }))

# The input of turn `n`, with Space held.
fire : U64 -> Frame.Input
fire = |n| {
	fixed = Fake.fixed({ now_ns: Kits.begin_ns + n * 16666667, held: False, arrival: 0 })
	{ byte, bit } = { byte: 56 + 58 // 8, bit: (1.U8).shl_wrap(2) }
	Frame.decode({ fixed: fixed.set(byte, bit) ?? [], events: [], readbacks: [], mail: [1, 0, 0, 0] })
}

score : Game.Lens(Dots.W, F32, F32, F32)
score = |w, b, f| {
	(a, c) = f(w.score.to_f32(), b)
	({ ..w, score: a.to_u64_wrap() }, c)
}

# The input of turn `n`, with a press of Space.
press : U64 -> Frame.Input
press = |n| {
	fixed = Fake.fixed({ now_ns: Kits.begin_ns + n * 16666667, held: False, arrival: 0 })
	# The key 58 in the words 0 to 7, the keys that are down, and 8 to 15, those that were pressed.
	both_words = [56.U64, 88].fold(fixed, |all, at| all.set(at + 58 // 8, 4) ?? [])
	Frame.decode({ fixed: both_words, events: [], readbacks: [], mail: [1, 0, 0, 0] })
}

# The game with `Kit` and the one without it give the same bytes in each of 60 turns.
expect {
	art = Fake.art({})
	library = Fake.library({})
	(kit, same) = both(60, art, library, Fake.ready(Cove.spec, Cove.start(500)), Cove.Bare.new(Cove.start(500), Fake.parts, Fake.port), 0)
	w = Kit.world(kit)
	same == 60 and w.loot > 0 and w.near.x > 1
}

both : U64, Show.Art, Library, Coves, Cove.Bare, U64 -> (Coves, U64)
both = |n, art, library, kit, bare, same| {
	if n == 0 {
		return (kit, same)
	}
	kit1 = Kit.turn(Cove.spec, kit, input(100 - n))
	bare1 = bare.turn(art, library, input(100 - n))
	equal = Kit.out(kit1).commands == bare1.commands() and bare1.commands().len() > 500 * 32
	both(n - 1, art, library, kit1, bare1, same + (if (equal) 1 else 0))
}

dots_after : U64, DotsKit -> DotsKit
dots_after = |n, kit| if (n == 0) kit else dots_after(n - 1, Kit.turn(Dots.spec, kit, input(100 - n)))

# The kit steps, draws and gives the bits of the labels.
expect {
	k = dots_after(60, Fake.ready(Dots.spec, Dots.start(640)))
	w = Kit.world(k)
	Kit.out(k).run == Continue and !Kit.out(k).on_arrival and Game.tick(k.game) >= 58 and w.rocks.len() == 640 and w.ships.fold(0, |_, _, s| s.x) > 400 and Kit.out(k).commands.len() > 640 * 32
}

# A game that is not `Ready` stands still and draws nothing.
expect {
	loading : DotsKit
	loading = { ..Fake.ready(Dots.spec, Dots.start(64)), status: Loading(0.5) }
	failed : DotsKit
	failed = { ..Fake.ready(Dots.spec, Dots.start(64)), status: Failed("x") }
	[loading, failed].all(
		|k| {
			after = dots_after(5, k)
			Game.tick(after.game) == 0 and Kit.out(after).commands.len() <= 4
		},
	)
}

# A game whose step waits, as for a physics world that has no answer yet.
held_spec : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
held_spec = {
	canvas: "board",
	keys: Dots.spec.keys,
	game: { ..Dots.spec.game, phases: Dots.spec.game.phases.append(Game.custom({ name: "waits", turn: |w, x| (w, x), ready: |w, x, _| (w, x, False), run: |g, x, _| (g, x) })) },
	start: Dots.spec.start,
	show: Dots.spec.show,
}

# However a turn ends, the parts are back: the stage has its GPU objects, and the next turn runs.
expect {
	k0 = dots_after(3, Fake.ready(Dots.spec, Dots.start(64)))
	arrival = Frame.decode(Fake.raw({ now_ns: Kits.begin_ns + 100 * 16666667, held: True, arrival: 7 }))
	lost = { ..input(100), reports: [DeviceLost("gone")] }
	refused = [97, 98, 99].fold(Fake.ready(held_spec, Dots.start(64)), |k, n| Kit.turn(held_spec, k, input(n)))
	ends : List(DotsKit)
	ends = [
		refused,
		Kit.turn(Dots.spec, { ..k0, status: Loading(0.5) }, input(100)),
		Kit.turn(Dots.spec, { ..k0, status: Failed("x") }, input(100)),
		Kit.turn(Dots.spec, k0, arrival),
		Kit.turn(Dots.spec, k0, lost),
		Kit.turn(Dots.spec, Kit.mode(k0, Paused), input(100)),
		match Kit.reload(k0, Dots.spec, |_| Err(Broken)) {
			Ok(k) => k
			Err(Broken) => k0
		},
	]
	Game.held(refused.game) and Game.tick(refused.game) == 0 and Kit.out(refused).commands.len() > 64 * 32 and ends.all(|k| Kit.installed(k) == Fake.parts and Kit.installed(Kit.turn(Dots.spec, { ..k, status: Ready }, input(101))) == Fake.parts)
}

# An arrival turn posts and draws nothing.
expect {
	k0 = dots_after(5, Fake.ready(Dots.spec, Dots.start(640)))
	arrival = Frame.decode(Fake.raw({ now_ns: Kits.begin_ns + 100 * 16666667, held: True, arrival: 7 }))
	Kit.out(Kit.turn(Dots.spec, k0, arrival)).commands.len() < 100
}

# A report of the frame is in `fault`, and only its turn sets the bit with no label.
expect {
	k0 = Fake.ready(Dots.spec, Dots.start(64))
	i = input(1)
	k1 = Kit.turn(Dots.spec, k0, { ..i, reports: [DeviceLost("gone")] })
	k2 = Kit.turn(Dots.spec, k1, input(2))
	bit = |k| Kit.out(k).changed.shr_zf_wrap(63)
	k1.fault == "the GPU device was lost: gone" and k2.fault == k1.fault and bit(k1) == 1 and bit(k2) == 0 and bit(Kit.idle(k1, input(3))) == 0
}

# `play` starts a new clock with the new world.
expect {
	k0 = dots_after(5, Fake.ready(Dots.spec, Dots.start(64)))
	k1 = Kit.play(k0, Dots.spec, Dots.start(10))
	Game.tick(k0.game) > 0 and Game.tick(k1.game) == 0 and Kit.world(k1).rocks.len() == 10
}

# A new world has the objects of the old one, here the score.
expect {
	owner : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	owner = {
		canvas: "board",
		keys: Dots.spec.keys,
		game: Dots.spec.game,
		start: Dots.spec.start,
		show: Dots.spec.show,
		objects: Kit.objects({ of: |w| w.score, put: |w, points| { ..w, score: points }, make!: |_| Ok(77) }),
	}
	ready = Fake.ready(owner, Dots.start(64))
	k0 = { ..ready, game: { ..ready.game, user: { ..ready.game.user, score: 77 } } }
	read = match Kit.reload(k0, owner, |game| if (game.user.score < 1000) Ok({ ..game, user: Dots.start(10) }) else Err(Broken)) {
		Ok(k) => (Kit.world(k).score, Kit.world(k).rocks.len())
		Err(Broken) => (0, 0)
	}
	Kit.world(Kit.play(k0, owner, Dots.start(10))).score == 77 and read == (77, 10) and Kit.world(Kit.play(k0, Dots.spec, Dots.start(10))).score == 0
}

# A new world and a save have the heights of the land of the old world. Here the table of the land is the score.
expect {
	owner : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	owner = {
		canvas: "board",
		keys: Dots.spec.keys,
		game: Dots.spec.game,
		start: Dots.spec.start,
		show: Dots.spec.show,
		heights: { ..Kit.heights({ path: "a.land", edge: 32, levels: 1 }, { of: |_| HeightTable.none, put: |w, _| w }), keep: |old, next| { ..next, score: old.score } },
	}
	ready = Fake.ready(owner, Dots.start(64))
	k0 = { ..ready, game: { ..ready.game, user: { ..ready.game.user, score: 77 } } }
	read = Kit.reload(k0, owner, |game| if (game.user.score < 1000) Ok({ ..game, user: Dots.start(10) }) else Err(Broken)).map_ok(|k| Kit.world(k).score)
	Kit.world(Kit.play(k0, owner, Dots.start(10))).score == 77 and read == Ok(77)
}

# While the heights load, the status has their part. This land has two blocks, and the game has no pack.
expect {
	bytes = [0x444E_414C, 1, F32.to_bits(32), 1, 0, 0, 8, 4, 1, 0, 60, 60, 0, 0].fold([], |out, n| n.to_u64().append_le_bytes_to(out, 4) ?? [])
	table = HeightTable.new(Land.read("a.land", bytes) ?? crash "the index of the test").with_block(1, [1])
	part = Kit.heights({ path: "a.land", edge: 32, levels: 1 }, { of: |_| table, put: |w, _| w })
	ready = Fake.ready(Dots.spec, Dots.start(64))
	after = |status| {
		k = (part.idle)({ ..ready, status }, input(0))
		(k.status, k.told)
	}
	packs = ready.library.progress(0)
	part_done = (packs.done + 6000).to_f32() / (packs.total + 12000).to_f32()
	after(Loading(0)) == (Loading(part_done), View) and after(Loading(part_done)).1 == Nothing and after(Ready) == (Ready, Nothing)
}

# `passes` gets the cues of all steps of a frame, each one once: a hit gives 1 point and one cue, and
# each cue gives 1,000 here. A frame of 50 ms has more than one step.
expect {
	burning : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	burning = {
		canvas: "board",
		keys: Dots.spec.keys,
		game: Dots.spec.game,
		start: Dots.spec.start,
		show: Dots.spec.show,
		passes: |w, pen, _, cues| ({ ..w, score: cues.fold(w.score, |n, _| n + 1000) }, pen),
	}
	end = List.repeat({}, 40).map_with_index(|_, n| n).fold(Fake.ready(burning, Dots.start(640)), |k, n| Kit.turn(burning, k, fire(3 * n)))
	points = Kit.world(end).score
	Game.tick(end.game) > 80 and points > 1000 and points // 1000 == points % 1000
}

# The shots after 8 turns with Space held.
shots_of : DotsKit -> U64
shots_of = |k| Kit.world([1, 2, 3, 4, 5, 6, 7, 8].fold(k, |acc, n| Kit.turn(Dots.spec, acc, fire(n)))).shots.len()

# `rebind` changes the keys of the next turn. `play` and `reload` keep them, and the text of
# `Rebind.to_text` gives them to a new kit.
expect {
	k0 = Fake.ready(Dots.spec, Dots.start(64))
	moved = Kit.rebind(k0, |b| Rebind.rebind(b, "fly", Fire, 0, Key(KeyF)))
	text = Rebind.to_text(Kit.keys(moved))
	back = Kit.rebind(k0, |b| Rebind.from_text(b, text))
	standard = Kit.rebind(moved, |b| Rebind.from_text(b, ""))
	played = Kit.play(moved, Dots.spec, Dots.start(64))
	reloaded = match Kit.reload(moved, Dots.spec, |game| if (game.user.score < 1000) Ok(game) else Err(Broken)) {
		Ok(k) => shots_of(k)
		Err(Broken) => 1000
	}
	text == "fly\tfire\t0\tSpace\tKeyF\n" and shots_of(k0) > 0 and shots_of(standard) == shots_of(k0) and [shots_of(moved), shots_of(back), shots_of(played), reloaded] == [0, 0, 0, 0] and Rebind.to_text(Kit.keys(k0)) == ""
}

# A listen hears the next key, and that turn has no action of it.
expect {
	waits = Kit.input(Fake.ready(Dots.spec, Dots.start(64)), |m| m.listen(AnyDevice))
	after = Kit.turn(Dots.spec, waits, press(1))
	Kit.listening(waits) and Kit.heard(waits) == Unbound and !Kit.listening(after) and Kit.heard(after) == Key(Space) and Kit.world(after).shots.len() == 0
}

# `reload` takes the game that `read` makes. After an error the game goes on.
expect {
	k0 = dots_after(5, Fake.ready(Dots.spec, Dots.start(64)))
	saved = |game| if (game.user.score < 1000) Ok(Game.load(game, { user: Dots.start(10), events: game.events }, 40)) else Err(Broken)
	loaded = match Kit.reload(k0, Dots.spec, saved) {
		Ok(k) => (Game.tick(k.game), Kit.world(k).rocks.len(), Kit.out(k).commands == Kit.out(k0).commands)
		Err(Broken) => (0, 0, False)
	}
	loaded == (40, 10, True) and Kit.reload(k0, Dots.spec, |_| Err(Broken)).is_err()
}

# The size of the canvas, and the clock of the sounds.
expect RoccoFrame.size(input(1)) == { width: 1280, height: 720, scale: 1 }

expect {
	k = dots_after(5, Fake.ready(Dots.spec, Dots.start(64)))
	RoccoSound.clock(input(9), k.game, 20) == { now_ns: Kits.begin_ns + 9 * 16666667, audio_ns: 0, epoch: 0, running: True, tick: Game.tick(k.game), alpha: Game.alpha(k.game), step_ns: 20 }
}

# The bit of the score, the fourth label, is set in the turn of a hit.
expect {
	told : U64, DotsKit -> Bool
	told = |n, k| {
		k1 = Kit.turn(Dots.spec, k, fire(100 - n))
		is_hit = Kit.world(k1).score != Kit.world(k).score
		n > 0 and (if (is_hit) Kit.out(k1).changed.bitwise_and(8) == 8 else told(n - 1, k1))
	}
	told(90, Fake.ready(Dots.spec, Dots.start(640)))
}

# A text of the page is told, so that the view reads the game again, also in a pause.
expect {
	heard : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	heard = { canvas: "board", keys: Dots.spec.keys, game: Dots.spec.game, start: Dots.spec.start, show: Dots.spec.show, told: |k, _| k }
	mail = Frame.Arrivals.empty({}).answer({ tag: 0x8000_0003, stamp: 0, bytes: "ar".to_utf8() }).bytes()
	text = Frame.decode({ fixed: Fake.fixed({ now_ns: Kits.begin_ns + 16666667, held: False, arrival: 0 }), events: [], readbacks: [], mail })
	quiet = Kit.turn(heard, Kit.mode(Fake.ready(heard, Dots.start(64)), Paused), input(0))
	Kit.out(quiet).changed.bitwise_and(0x8000_0000_0000_0000) == 0 and Kit.out(Kit.turn(heard, quiet, text)).changed.bitwise_and(0x8000_0000_0000_0000) != 0
}

# The game hears its hits: with no `sounds`, the lists of commands are other ones.
expect {
	silent : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	silent = { canvas: "board", keys: Dots.spec.keys, game: Dots.spec.game, start: Dots.spec.start, show: Dots.spec.show }
	hit : U64, DotsKit, DotsKit -> Bool
	hit = |n, a, b| n > 0 and (Kit.out(a).commands != Kit.out(b).commands or hit(n - 1, Kit.turn(Dots.spec, a, fire(100 - n)), Kit.turn(silent, b, fire(100 - n))))
	hit(90, Fake.ready(Dots.spec, Dots.start(640)), Fake.ready(silent, Dots.start(640)))
}

# `Show` draws a store between the last two steps, and hears from the middle of the field.
expect {
	k = dots_after(5, Fake.ready(Dots.spec, Dots.start(64)))
	size = { width: 640, height: 360, scale: 1 }
	{ library, art, .. } = k
	{ stage, models, cells, .. } = k.parts.get()
	speakers = Speakers.new({ voices: 4 }).on_port(Fake.port).begin(RoccoSound.clock(input(9), k.game, 20))
	field = Field({ width: 640, height: 360 })
	seen = Show.make({ stage: stage.turn(), models, speakers, library, art, cells, alpha: 0.25, size, device: KeyboardMouse, groups: 0, extra: Extra.none }).eye(field).sprites(1, k.game.user.ships).parts()
	drawn = Draw.batch(stage.turn().begin(field, size), art.sprites(), Blend(1), k.game.user.ships, 0.25).finish()
	(_, heard) = seen.speakers.finish(Encoder.new({}))
	(_, own) = speakers.hear_picture({ x: 320, y: 180, width: 640 }).finish(Encoder.new({}))
	seen.stage.finish().commands() == drawn.commands() and heard.bytes() == own.bytes() and own.bytes().len() > 4
}

# `Show.sky` writes the bytes of a loaded panorama, and nothing before its pack is loaded.
expect {
	k = Fake.ready(Dots.spec, Dots.start(1))
	{ models, cells, speakers, .. } = k.parts.get()
	stage = Stage.new({ ..Samples.direct, shine: Stage.sky_map }).install({ ..Fake.parts, map: { texture: 40, numbers: 41 } }).turn()
	entry = { name: "sky", ids: 7, needs: [], files: [{ variant: Any, path: "sky.pack", size: 174224 }], blocks: [], sheets: [], models: [], images: [], sounds: [], fonts: [], clips: [], data: [{ file: 0, at: 0, len: 174224, size: 174224, codec: Raw }] }
	pack = { id: 1, ids: 7 }
	panorama = List.repeat(7.U8, 174224)
	library = match Library.new({ ..Library.defaults, packs: [pack] }).indexed(Pack.write_index({ packs: [entry] }) ?? []) {
		Ok(l) => l.want({ owner: 0, pack, priority: 1 })
		Err(_) => crash "the index of the pack"
	}
	loaded = match library.next() {
		Ok(job) => library.begin(job).finish(job, Ok({ clips: [], data: job.keep.map(|_| panorama), textures: [] }))
		Err(Nothing) => library
	}
	shown = |l| Show.make({ stage, models, speakers, library: l, art: k.art, cells, alpha: 0, size: { width: 640, height: 360, scale: 1 }, device: KeyboardMouse, groups: 0, extra: Extra.none }).sky({ id: 65536 }).parts().stage.finish().commands()
	shown(library) == stage.finish().commands() and shown(loaded) == stage.sky(panorama).finish().commands() and shown(loaded) != shown(library)
}

# `remake_ground` asks the tiles of the box again, and the next turn makes them with the new heights. The same
# number in the next frame asks none.
expect {
	k = Fake.ready(Dots.spec, Dots.start(64))
	{ library, art, .. } = k
	{ stage, models, .. } = k.parts.get()
	speakers = Speakers.new({ voices: 4 })
	land = { width: 32, depth: 32, height: |_, _| 2, material: |_, _| 0 }
	conf = RoccoMade.cells(land)
	empty = Cells.new({ ..conf, only: These(RoccoMade.keys(land, conf.radii.len())) }) ?? crash "the cells"
	turn = |cells, extra| RoccoMade.take(land, RoccoLand.none, cells.look({ x: 9, y: 0, z: 9 }, RoccoMade.zone, 1), extra, stage.turn()).1
	extra0 = Extra.new({ grounds: [Terrain.new({ edge: 32, slots: 0, materials: [{ colour: 0, rough: 1 }] })], crowds: [], panels: [] })
	change = |cells, extra| Show.make({ stage: stage.turn(), models, speakers, library, art, cells, alpha: 0, size: { width: 9, height: 9, scale: 1 }, device: KeyboardMouse, groups: 0, extra }).remake_ground(1, [{ min: { x: 4, z: 4 }, max: { x: 5, z: 5 } }], |_, _| 7)
	shown = change(turn(empty, extra0), extra0)
	parts = shown.parts()
	made = turn(parts.cells, parts.extra)
	shown.height_at(9, 9) == Ok(2) and parts.cells.has_next() and Terrain.height_at(made, 32, 9, 9) == Ok(7) and !change(made, parts.extra).parts().cells.has_next()
}

# A pause stops the steps and not the picture.
expect {
	k0 = Kit.mode(dots_after(5, Fake.ready(Dots.spec, Dots.start(64))), Paused)
	k1 = dots_after(5, k0)
	Game.tick(k1.game) == Game.tick(k0.game) and Kit.out(k1).commands.len() > 640
}

# The panel: `control` opens it with a press. Then the frame has its lines after the draws of the game,
# a group is on for `show`, and a knob changes the world. With no press the commands are those of a
# game with no `debug`.
expect {
	tools : Debug.Spec(Dots.W)
	tools = { probes: [Debug.number("score", |w| w.score.to_f32())], knobs: [Debug.knob(Setting.new("score", 0, 20), score)], groups: ["colliders"] }
	base : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	base = {
		canvas: "board",
		keys: Dots.spec.keys,
		game: Dots.spec.game,
		start: Dots.spec.start,
		show: |w, s| if (s.debugs(0)) s.eye(Field({ width: 100, height: 100 })) else (Dots.spec.show)(w, s),
		control: |k, acts| if (acts.pressed(Fire)) k.with_panel(Debug.toggle) else k,
	}
	panel : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	panel = {
		canvas: base.canvas,
		keys: base.keys,
		game: base.game,
		start: base.start,
		show: base.show,
		control: |k, acts| if (acts.pressed(Fire)) k.with_panel(Debug.toggle) else k,
		debug: Kit.debug(tools, Book.ink(Book.tiny, "tiny")),
	}
	play = |spec| {
		k1 = Kit.turn(spec, Kit.turn(spec, Fake.ready(spec, Dots.start(64)), input(1)), input(2))
		k2 = Kit.turn(spec, k1, press(3))
		k3 = Kit.turn(spec, k2.with_panel(|s, g| (Debug.toggle_group(s, 0), Debug.nudge(s, tools, g, 1))), input(4))
		(k1, k2, k3)
	}
	(p1, p2, p3) = play(base)
	(d1, d2, d3) = play(panel)
	size = |k| Kit.out(k).commands.len()
	Kit.out(d1).commands == Kit.out(p1).commands
		and size(d2) > size(p2) + 1000
		and Debug.is_open(Kit.panel(d2))
		and d3.world().score > d2.world().score
		and !Debug.is_open(Kit.panel(p3))
		and p3.world().score == p2.world().score
		and size(d3) < size(d2)
}

# `control` runs in a pause too, so the key that pauses the game also starts it again. The turn of
# a change sets the bit with no label, for a view that shows a menu.
expect {
	spec : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	spec = {
		canvas: "board",
		keys: Dots.spec.keys,
		game: Dots.spec.game,
		start: Dots.spec.start,
		show: Dots.spec.show,
		control: |k, acts| if (acts.pressed(Fire)) k.mode(if (k.paused) Run else Paused) else k,
	}
	turn = |k, i| {
		k1 = Kit.turn(spec, k, i)
		(k1, (Game.tick(k1.game), k1.paused, Kit.out(k1).changed.shr_zf_wrap(63)))
	}
	(k1, before) = turn(Kit.turn(spec, Fake.ready(spec, Dots.start(64)), input(1)), input(2))
	(k2, pressed) = turn(k1, press(3))
	(k3, waiting) = turn(k2, input(4))
	(k4, again) = turn(k3, press(5))
	(_, after) = turn(k4, input(6))
	[before, pressed, waiting, again, after] == [(1, False, 0), (1, True, 1), (1, True, 0), (2, False, 1), (3, False, 0)]
}

# The kit keeps the row of the quality of `drawn`.
expect {
	files = Samples.game([])
	k = Kit.new({ ..Dots.spec, scenery: files })
	(k.art.quality(), k.drawn((files.quality)(0)).art.quality()) == (0, 1)
}

# A picture and a lamp get the numbers of the build, until `boink dev` has others.
expect {
	k = Kit.new(Dots.spec)
	k.art.now() == Built and k.art.with_rows({ numbers: [1], sets: [2] }).with_models(k.art.models()).with_sprites(k.art.sprites()).now() == Changed({ numbers: [1], sets: [2] })
}

# A spec that lacks the code of a part names the line to add, before the load asks for the GPU.
expect {
	lacks : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue) -> Str
	lacks = |spec|
		match Kit.complete(spec) {
			Ok({}) => ""
			Err(why) => why
		}
	flat : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	flat = { canvas: "board", keys: Dots.spec.keys, game: Dots.spec.game, start: Dots.spec.start, show: Dots.spec.show }
	deep = { ..flat, scenery: Samples.game([]) }
	lacks(flat) == ""
		and lacks(deep).contains("`models: Kit.draw_models`")
		and lacks({ ..deep, models: Kit.draw_models }) == ""
		and lacks({ ..deep, models: Kit.no_models }) == ""
		and lacks({ ..flat, models: Kit.no_models }) == ""
		and lacks({ ..flat, models: Kit.draw_models }).starts_with("a picture in 2D draws no models")
		and lacks({ ..flat, scenery: Samples.game([("flat", 1)]), models: Kit.draw_models }) == "a picture in 2D draws no models"
		and lacks({ ..flat, library: Library.defaults }).contains("`packs: Kit.packs([])`")
		and lacks({ ..flat, library: Library.defaults, packs: Kit.packs([]) }) == ""
}

# `unasked` names the pack of a drawn model that nothing loads, but not one that is loaded or that the game wants.
expect {
	turned = |library| Kit.unasked(Kit.turn(Cove.spec, { ..Fake.ready(Cove.spec, Cove.start(500)), library }, input(1)))
	bare = Library.new({ ..Library.defaults, packs: [Cove.cove_pack] }).builtin(Models.built_in({}))
	idle = match bare.indexed(CovePacks.index ?? []) {
		Ok(l) => l
		Err(_) => crash "the index of the packs"
	}
	wanted = idle.want({ owner: 0, pack: Cove.cove_pack, priority: 1 })
	named = |r|
		match r {
			Ok(m) => (m.id.shr_zf_wrap(16), m.pack)
			Err(None) => (0, "nothing")
		}
	[Fake.library({}), wanted, idle, bare].map(|l| named(turned(l))) == [(0, "nothing"), (0, "nothing"), (1, "cove"), (1, "")]
}

# `dropped` counts the lamps after the first 256 of a picture.
expect {
	ready = Fake.ready(Cove.spec, Cove.start(500))
	lit = |n| {
		eye = Deep(Camera.look_at({ x: 0, y: 0, z: 0 }, { x: 0, y: 0, z: 1 }))
		lamp = Point({ at: { x: 0, y: 0, z: 5 }, range: 1, colour: { x: 1, y: 1, z: 1 } })
		parts = ready.parts.edit(
			|p| {
				begun = p.stage.turn().begin(eye, { width: 640, height: 480, scale: 1 })
				{ ..p, stage: List.repeat({}, n).fold(begun, |s, _| s.light(lamp)).finish() }
			},
		)
		Kit.dropped({ ..ready, parts })
	}
	lit(256) == 0 and lit(258) == 2
}

# `boink dev` looks at each turn: a picture that leaves lamps out, a spot too wide for its shadow, a picture
# in 3D of a game with no `scenery`, and a box, for which only the task wakes. The view learns of a new fault, and a fault stays.
expect {
	with_shadows = { ..Samples.hdr, spots: Stage.spot_shadows({ size: 64 }) }
	ready = Fake.ready(Cove.spec, Cove.start(500))
	eye = Deep(Camera.look_at({ x: 0, y: 0, z: 0 }, { x: 0, y: 0, z: 1 }))
	point = Point({ at: { x: 0, y: 0, z: 5 }, range: 1, colour: { x: 1, y: 1, z: 1 } })
	spot = |outer| Spot({ at: { x: 0, y: 0, z: 5 }, range: 1, colour: { x: 1, y: 1, z: 1 }, toward: { x: 0, y: -1, z: 0 }, inner: 0.3, outer, casts: Bool.True })
	lit = |k, picture, lamps| { ..k, parts: k.parts.edit(|p| { ..p, stage: lamps.fold(Stage.new(picture).install(Stage.no_parts).turn().begin(eye, { width: 640, height: 480, scale: 1 }), |s, l| s.light(l)).finish() }) }
	seen = |k| {
		told = Kit.checked(True, k)
		(told.fault.split_on(" ").take_first(4), told.told)
	}
	right = lit(ready, with_shadows, [spot(1.3)])
	wide = lit(ready, with_shadows, [spot(1.5)])
	drawn = |library| Kit.checked(True, Kit.turn(Cove.spec, { ..ready, library }, input(1))).told
	bare = Library.new({ ..Library.defaults, packs: [Cove.cove_pack] }).builtin(Models.built_in({}))
	seen(right) == ([""], Nothing)
		and seen(lit(ready, with_shadows, List.repeat(point, 257))) == (["a", "picture", "left", "out"], View)
		and seen(wide) == (["a", "`Spot`", "with", "`casts`"], View)
		and Kit.checked(False, right).told == View and Kit.checked(False, Kit.turn(Dots.spec, Fake.ready(Dots.spec, Dots.start(64)), input(1))).told == Nothing
		and seen({ ..wide, fault: "old" }) == (["old"], Nothing) and seen({ ..wide, status: Loading(0) }) == ([""], Nothing)
		and drawn(Fake.library({})) == Nothing and drawn(bare) == Net
}

# A game with no `packs` cannot load one, and says so.
expect {
	dots = Kit.new(Dots.spec).want({ owner: 1, pack: Cove.later_pack, priority: 1 })
	cove = Kit.new(Cove.spec).want({ owner: 1, pack: Cove.later_pack, priority: 1 })
	dots.fault.contains("`packs: Kit.packs([])`") and cove.fault == ""
}

# The loop has the paths of the stores and of the numbers of the HUD.
expect {
	Model : { kit : DotsKit }
	lens : Lens(Model, DotsKit)
	lens = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })
	loop : Frame.Loop(Model)
	loop = Kit.loop(Dots.spec, "kit", lens)
	s = Frame.spec_of(loop)
	s.surface == "board" and s.at == "kit" and s.labels == ["game.user.ships", "game.user.shots", "game.user.rocks", "game.user.score"]
}
