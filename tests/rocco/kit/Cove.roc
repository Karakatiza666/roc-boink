import assets.Handle
import assets.Library
import assets.Look
import core.Encoder
import core.Frame
import cpu.Inline
import draw.Draw
import draw.Models
import draw.Pen
import game.Bodies
import game.Body
import game.Loop
import input.Actions
import input.Binding
import input.Bindings
import input.Mapper
import input.Rumble
import math.Camera
import phys.Phys
import phys.Sim
import rb.Game
import rb.Out
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoInput
import rocco.RoccoSound
import rocco.Show
import samples.Samples
import sound.Sound
import sound.Speakers
import stage.Quality
import stage.Stage
import text.Book

## A small 3D game: a player with a body takes coins, hears them, and sees the count. `spec` is
## the game on `Kit`, and `Bare` the same game with no `Kit`.
Cove :: [].{
	Act := [Move, Turn, Jump].{
		index : Act -> U64
		index = |a|
			match a {
				Move => 0
				Turn => 1
				Jump => 8
			}
	}

	Ev : [Took(F32)]

	Cue := [Coin({ x : F32, y : F32, z : F32 })].{
		index : Cue -> U64
		index = |_| 0

		sound : Cue -> Speakers.Say
		sound = |Coin(at)| Say(coin_sound, At3(at))

		rumble : Cue -> Rumble.Say
		rumble = |_| Shake({ pad: 0, low: 0.5, high: 0, ms: 80 })
	}

	W : { sim : Sim(Inline), players : Store(Player), coins : Store(Coin), near : { x : F32, z : F32 }, yaw : F32, loot : U64 }

	In : Actions(Cove.Act)

	spec : Kit.Spec(Cove.W, Cove.Act, Cove.Ev, Cove.Cue)
	spec = { canvas: "board", scenery, keys, game, start: |_| Cove.start(500), show, models: Kit.draw_models, packs: Kit.packs([Cove.cove_pack]), sounds: Speakers.take, rumble: Rumble.take, room: { models: 12000, voices: 64 } }

	## The pack `cove` of CovePacks.roc.
	cove_pack : Handle.Pack
	cove_pack = { id: 1, ids: 1195573042 }

	## The pack that the page asks for while the game runs.
	later_pack : Handle.Pack
	later_pack = { id: 2, ids: 2132899646 }

	## A world with `n` coins.
	start : U64 -> Cove.W
	start = |n| {
		(sim1, _) = (Sim.start(Phys.config(64), Inline.new([])) ?? crash "refused").add({ material: 0, layer: 1, mask: 1, report: False, bullet: False, at: { ..Phys.identity, y: -1 }, kind: Static, shape: Box({ hx: 500, hy: 1, hz: 500 }) })
		{
			sim: sim1,
			players: Store.with_capacity3(4).spawn3(Player.({ body: Body.new({ ..Phys.identity, y: 1 }) })).0,
			coins: coins_from(Store.with_capacity3(n + 64), 0, n),
			near: { x: 0, z: 0 },
			yaw: 0,
			loot: 0,
		}
	}

	Bare :: { game : Game.State(Cove.W, Cove.In, Cove.Ev, Cove.Cue), mapper : Mapper(Cove.Act), speakers : Speakers, rumble : Rumble, stage : Stage, models : Models, enc : Encoder, devices : List(U8), events : List(Phys.Event) }.{
		new : Cove.W, Stage.Parts, U32 -> Cove.Bare
		new = |w, parts, port| {
			game: Game.start(game, w),
			mapper: Mapper.new({}),
			speakers: Speakers.new({ voices: 64 }).on_port(port),
			rumble: Rumble.none,
			stage: Stage.new((scenery.quality)(0).config()).install(parts),
			models: Models.new(12000),
			enc: Encoder.new({}),
			devices: List.with_capacity(256),
			events: List.with_capacity(1024),
		}

		turn : Cove.Bare, Show.Art, Library, Frame.Input -> Cove.Bare
		turn = |b, art, library, i| {
			{ game: g0, mapper, speakers, rumble, stage, models, enc, devices, events } = b
			acts = RoccoInput.actions(mapper, keys, i)
			(g, x) = Game.step(game, g0, { now_ns: i.now_ns, first: acts.first, later: acts.later }, RoccoFrame.lend(enc.reset(), i, RoccoFrame.no_cells({}), events))
			alpha = Game.alpha(g)
			w = g.user
			s1 = stage.turn().begin(Deep(camera(w)), RoccoFrame.size(i)).light(sunlight)
			(speakers2, enc2) = speakers
				.begin(RoccoSound.clock(i, g, game.step_ns))
				.take(library, g.cues)
				.hear3(camera(w))
				.music(library, 0, Track(wind, { fade_ns: 1000000000, start: Now }))
				.finish(x.post)
			rumble2 = rumble.take(g.cues).step(i.gap_ns)
			devices2 = rumble2.write(devices.clear())
			enc3 = if (devices2.is_empty()) enc2 else enc2.post(0x8000_0002, Game.tick(g), devices2)
			m1 = models.begin(library, s1.eye_of()).batch(w.coins, alpha).batch(w.players, alpha)
			(m2, s2) = m1.draw(Draw.paint(s1, art.sprites(), Screen, w.loot, loot), art.models())
			{ game: Game.sent(g), mapper: acts.mapper, speakers: speakers2, rumble: rumble2, stage: s2.records(enc3.bytes()).finish(), models: m2, enc: enc3, devices: devices2, events: x.events }
		}

		commands : Cove.Bare -> List(U8)
		commands = |b| b.stage.commands()
	}
}

coins_from : Store(Coin), U64, U64 -> Store(Coin)
coins_from = |all, i, n|
	if (i < n) coins_from(all.spawn3(Coin.({ x: (i % 100).to_f32() * 2 - 100, z: (i // 100).to_f32() * 2, taken: False })).0, i + 1, n) else all

keys : Bindings(Cove.Act)
keys = Bindings.new(
	[("move", Move), ("turn", Turn), ("jump", Jump)],
	[
		{
			name: "walk",
			modal: False,
			bindings: [
				Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
				Binding.on(Move, Stick(Left)).dead_zone(0.2, 1),
				Binding.on(Turn, MouseDelta).scale(0.002),
				Binding.on(Jump, Key(Space)),
			],
		},
	],
)

game : Game.Spec(Cove.W, Cove.In, Cove.Ev, Cove.Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 8,
	events: 1024,
	cues: { room: 1024, window: 0 },
	stores: [Game.store3("players", players), Game.store3("coins", coins)],
	phases: [
		Loop.contacts("contacts", sim, |g, _, _| g),
		Bodies.follow("follow", players, sim),
		Game.each("walk", players, Player.step),
		Game.run("near", |g, c| g.edit(|w| { ..w, near: w.players.fold(w.near, |_, _, p| { x: p.body.at.x, z: p.body.at.z }), yaw: w.yaw - c.input.motion2(Turn).x })),
		Game.each_out("coins", coins, |w| w.near, Coin.step),
		Game.on("events", handle),
		Bodies.drive("drive", players, sim),
		Loop.seal("seal", sim),
	],
	huds: [Game.hud("loot", |w| w.loot)],
	merge: Actions.merge,
}

handle : Game.World(Cove.W, Cove.Ev, Cove.Cue), Game.Ctx(Cove.In), Cove.Ev -> Game.World(Cove.W, Cove.Ev, Cove.Cue)
handle = |g, _, ev|
	match ev {
		Took(x) => g.edit(|w| { ..w, loot: w.loot + 5 }).spawn3(coins, { x: x + 300, z: 300, taken: False })
	}

show : Cove.W, Show -> Show
show = |w, s|
	s.eye(Deep(camera(w)))
		.light(sunlight)
		.models(w.coins)
		.models(w.players)
		.music(wind)
		.hud(w.loot, loot)

scenery : Quality.Game
scenery = Samples.game([("frame_bytes", 2097152)])

coin_model : Handle.Model
coin_model = { id: 0x1_0000 }

coin_sound : Sound
coin_sound = Sound.of({ id: 0x1_0000 }).vary(0.1).far(40)

wind : Sound
wind = Sound.of({ id: 0x1_0001 }).on(Music).loop()

players : Game.Lens(Cove.W, Store(Player), b, c)
players = |w, b, f| {
	(a, c) = f(w.players, b)
	({ ..w, players: a }, c)
}

coins : Game.Lens(Cove.W, Store(Coin), b, c)
coins = |w, b, f| {
	(a, c) = f(w.coins, b)
	({ ..w, coins: a }, c)
}

sim : Game.Lens(Cove.W, Sim(Inline), b, c)
sim = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

Player := { body : Body }.{
	body : Player -> Body
	body = |p| p.body

	with_body : Player, Body -> Player
	with_body = |_, b| { body: b }

	spec : Player -> Phys.Spec
	spec = |p| { material: 0, layer: 1, mask: 1, report: True, bullet: False, kind: Kinematic, shape: Capsule({ r: 0.4, half: 0.5 }), at: p.body.at }

	pose3 : Player -> Store.Pose3
	pose3 = |p| p.body.at

	alive : Player -> Bool
	alive = |_| True

	look : Player -> Look
	look = |_| Look.capsule(0.4, 0.5, 0xFF33_66FF)

	step : Player, Game.Ctx(Cove.In) -> Player
	step = |p, c| {
		move = c.input.axis2(Move)
		at = p.body.at
		{ body: p.body.do(Place({ ..at, x: at.x + move.x * 5 * c.dt, z: at.z + move.y * 5 * c.dt })) }
	}
}

Coin := { x : F32, z : F32, taken : Bool }.{
	pose3 : Coin -> Store.Pose3
	pose3 = |c| { x: c.x, y: 0.5, z: c.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	alive : Coin -> Bool
	alive = |c| !c.taken

	look : Coin -> Look
	look = |_| Look.model(coin_model).scale(0.5)

	step : Coin, Game.Ctx(Cove.In), { x : F32, z : F32 }, Out(Cove.Ev, Cove.Cue) -> (Coin, Out(Cove.Ev, Cove.Cue))
	step = |coin, _, p, out| {
		dx = coin.x - p.x
		dz = coin.z - p.z
		if (dx * dx + dz * dz < 0.64) ({ ..coin, taken: True }, out.emit(Took(coin.x)).cue(Coin({ x: coin.x, y: 0.5, z: coin.z }))) else (coin, out)
	}
}

camera : Cove.W -> Camera.Camera
camera = |w| Camera.look_at({ x: w.near.x, y: 6, z: w.near.z - 10 }, { x: w.near.x, y: 1, z: w.near.z })

sunlight : Stage.Light
sunlight = Sun({ toward: { x: 0.3, y: 1, z: 0.2 }, colour: { x: 3, y: 3, z: 3 }, casts: True })

loot : Pen, U64 -> Pen
loot = |pen, n| pen.number({ value: n.to_i64_wrap(), decimals: 0, plus: False }, { ink, size: 16, unit: Px, colour: 0xFFFF_FFFF, align: Start }, { x: 10, y: 24, z: 0 })

ink : Book.InkId
ink = Book.ink(Book.tiny, "tiny")
