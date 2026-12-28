import draw.Pen
import input.Actions
import input.Binding
import input.Bindings
import rb.Game
import rb.Out
import rb.Store
import rocco.Kit
import rocco.Show
import sound.Sound
import sound.Speakers
import stage.Stage
import text.Book

## A small 2D game on `Kit`: a ship fires at rocks, and the page and the canvas show the score.
Dots :: [].{
	Act := [Move, Fire].{
		index : Act -> U64
		index = |a|
			match a {
				Move => 0
				Fire => 8
			}
	}

	Ev : [Shoot(F32, F32), Hit(F32)]

	Cue := [Boom].{
		index : Cue -> U64
		index = |_| 0

		sound : Cue -> Speakers.Say
		sound = |_| Say(boom, Here)
	}

	W : { ships : Store(Ship), shots : Store(Shot), rocks : Store(Rock), front : { x : F32, y : F32 }, score : U64 }

	In : Actions(Dots.Act)

	spec : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	spec = { canvas: "board", picture: Stage.flat, keys, game, start: |_| Dots.start(640), show, sounds: Speakers.take }

	## A world with `n` rocks.
	start : U64 -> Dots.W
	start = |n| {
		ships: Store.with_capacity(4).spawn(Ship.({ x: 320, y: 340 })).0,
		shots: Store.with_capacity(256),
		rocks: rocks_from(Store.with_capacity(n + 64), 0, n),
		front: { x: 0, y: 0 },
		score: 0,
	}
}

rocks_from : Store(Rock), U64, U64 -> Store(Rock)
rocks_from = |all, i, n|
	if (i < n) rocks_from(all.spawn(Rock.({ x: (i % 64).to_f32() * 10 + 5, y: 100 - (i // 64).to_f32() * 10, hp: 1 })).0, i + 1, n) else all

keys : Bindings(Dots.Act)
keys = Bindings.new(
	[("move", Move), ("fire", Fire)],
	[
		{
			name: "fly",
			modal: False,
			bindings: [
				Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
				Binding.on(Fire, Key(Space)),
			],
		},
	],
)

game : Game.Spec(Dots.W, Dots.In, Dots.Ev, Dots.Cue, x)
game = {
	step_ns: 16666667,
	max_steps: 8,
	events: 1024,
	cues: { room: 256, window: 0 },
	stores: [Game.store("ships", ships), Game.store("shots", shots), Game.store("rocks", rocks)],
	phases: [
		Game.each_out("ships", ships, |_| {}, Ship.step),
		Game.each("shots", shots, Shot.step),
		Game.run("front", |g, _| g.edit(|w| { ..w, front: w.shots.fold({ x: 0, y: 1000 }, |a, _, s| if (s.y < a.y) { x: s.x, y: s.y } else a) })),
		Game.each_out("rocks", rocks, |w| w.front, Rock.step),
		Game.on("events", handle),
	],
	huds: [Game.hud("score", |w| w.score)],
	merge: Actions.merge,
}

handle : Game.World(Dots.W, Dots.Ev, Dots.Cue), Game.Ctx(Dots.In), Dots.Ev -> Game.World(Dots.W, Dots.Ev, Dots.Cue)
handle = |g, _, ev|
	match ev {
		Shoot(x, y) => g.spawn(shots, { x, y })
		Hit(x) => g.edit(|w| { ..w, score: w.score + 1 }).spawn(rocks, { x, y: 0, hp: 1 })
	}

show : Dots.W, Show -> Show
show = |w, s|
	s.eye(Field({ width: 640, height: 360 }))
		.sprites(2, w.rocks)
		.sprites(1, w.shots)
		.sprites(0, w.ships)
		.hud(w.score, |pen, n| pen.number({ value: n.to_i64_wrap(), decimals: 0, plus: False }, { ink, size: 16, unit: Px, colour: 0xFFFF_FFFF, align: Start }, { x: 10, y: 24, z: 0 }))

ink : Book.InkId
ink = Book.ink(Book.tiny, "tiny")

boom : Sound
boom = Sound.of({ id: 0x1_0000 }).vary(0.2)

ships : Game.Lens(Dots.W, Store(Ship), b, c)
ships = |w, b, f| {
	(a, c) = f(w.ships, b)
	({ ..w, ships: a }, c)
}

shots : Game.Lens(Dots.W, Store(Shot), b, c)
shots = |w, b, f| {
	(a, c) = f(w.shots, b)
	({ ..w, shots: a }, c)
}

rocks : Game.Lens(Dots.W, Store(Rock), b, c)
rocks = |w, b, f| {
	(a, c) = f(w.rocks, b)
	({ ..w, rocks: a }, c)
}

Ship := { x : F32, y : F32 }.{
	pose : Ship -> Store.Pose
	pose = |s| { x: s.x, y: s.y, angle: 0 }

	alive : Ship -> Bool
	alive = |_| True

	draw : Ship, Pen, Store.Pose -> Pen
	draw = |_, pen, at| pen.sprite({ image: Book.white, w: 16, h: 10, tint: 0xFFFF_FFFF }, at)

	step : Ship, Game.Ctx(Dots.In), {}, Out(Dots.Ev, Dots.Cue) -> (Ship, Out(Dots.Ev, Dots.Cue))
	step = |s, c, _, out| {
		x = (s.x + c.input.axis2(Move).x * 200 * c.dt).max(0).min(640)
		({ x, y: s.y }, if (c.input.down(Fire) and c.tick % 4 == 0) out.emit(Shoot(x, s.y)) else out)
	}
}

Shot := { x : F32, y : F32 }.{
	pose : Shot -> Store.Pose
	pose = |s| { x: s.x, y: s.y, angle: 0 }

	alive : Shot -> Bool
	alive = |s| s.y > 0

	draw : Shot, Pen, Store.Pose -> Pen
	draw = |_, pen, at| pen.sprite({ image: Book.white, w: 2, h: 8, tint: 0xFF00_FFFF }, at)

	step : Shot, Game.Ctx(Dots.In) -> Shot
	step = |s, c| { x: s.x, y: s.y - 400 * c.dt }
}

Rock := { x : F32, y : F32, hp : U32 }.{
	pose : Rock -> Store.Pose
	pose = |r| { x: r.x, y: r.y, angle: 0 }

	alive : Rock -> Bool
	alive = |r| r.hp > 0

	draw : Rock, Pen, Store.Pose -> Pen
	draw = |_, pen, at| pen.sprite({ image: Book.white, w: 8, h: 8, tint: 0xFFA0_A0A0 }, at)

	step : Rock, Game.Ctx(Dots.In), { x : F32, y : F32 }, Out(Dots.Ev, Dots.Cue) -> (Rock, Out(Dots.Ev, Dots.Cue))
	step = |r, _, front, out|
		if ((r.x - front.x).abs() < 6 and (r.y - front.y).abs() < 6) ({ ..r, hp: 0 }, out.emit(Hit(r.x)).cue(Boom)) else (r, out)
}
