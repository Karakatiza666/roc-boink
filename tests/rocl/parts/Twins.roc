import Buses
import DotsKeys
import Round
import Walls
import input.Binding
import input.Bindings
import input.Touch
import scene.Do
import sound.Mix

## The files of this folder against the same parts in Roc.
Twins :: [].{}

# The input map of examples/dots in rocconstein.
keys : Bindings(DotsKeys.Act)
keys = Bindings.new(
	[("move", Move), ("fire", Fire), ("start", Start), ("pause", Pause), ("up", Up), ("down", Down), ("press", Press)],
	[
		{
			name: "play",
			modal: False,
			bindings: [
				Binding.cross(Move, { up: Key(ArrowUp), left: Key(ArrowLeft), down: Key(ArrowDown), right: Key(ArrowRight) }),
				Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
				Binding.cross(Move, { up: Pad(DpadUp), left: Pad(DpadLeft), down: Pad(DpadDown), right: Pad(DpadRight) }),
				Binding.on(Move, Stick(Left)),
				Binding.on(Fire, Key(Space)),
				Binding.on(Fire, Pad(South)),
				Binding.on(Fire, Trigger(Right)),
				Binding.on(Pause, Key(Escape)).pressed(),
				Binding.on(Pause, Pad(Start)).pressed(),
				Binding.on(Pause, Area(0)).pressed(),
				Binding.on(Move, Area(1)),
				Binding.on(Fire, Area(2)),
			],
		},
		{
			name: "menu",
			modal: True,
			bindings: [
				Binding.on(Up, Key(ArrowUp)).repeat(400, 120),
				Binding.on(Up, Pad(DpadUp)).repeat(400, 120),
				Binding.on(Up, StickTo(Left, Up)).repeat(400, 120),
				Binding.on(Down, Key(ArrowDown)).repeat(400, 120),
				Binding.on(Down, Pad(DpadDown)).repeat(400, 120),
				Binding.on(Down, StickTo(Left, Down)).repeat(400, 120),
				Binding.on(Press, Pad(Confirm)).pressed(),
				Binding.on(Start, Pad(Start)).pressed(),
				Binding.on(Pause, Key(Escape)).pressed(),
				Binding.on(Pause, Pad(Start)).pressed(),
			],
		},
	],
).with_areas(touch)

# On a touch screen: the corner with the pause sign, a joystick at the left and a button at the right.
touch : List(Touch.Area)
touch = [
	{ x: 0.88, y: 0, width: 0.12, height: 0.2, kind: Press },
	{ x: 0, y: 0, width: 0.5, height: 1, kind: Joystick({ radius: 48, floating: True }) },
	{ x: 0.5, y: 0, width: 0.5, height: 1, kind: Press },
]

expect DotsKeys.keys.row_list() == keys.row_list() and DotsKeys.keys.context_names() == keys.context_names() and DotsKeys.keys.modal_bits() == keys.modal_bits() and DotsKeys.keys.area_list() == keys.area_list()

mix : Mix
mix = Mix.of(
	Mix.Bus.new
		.feed(
			Mix.Bus.new
				.effect(Compress({ threshold_db: -6, ratio: 4, attack_ms: 5, release_ms: 50 }))
				.feed(Mix.Bus.new.gain(0.8))
				.feed(Mix.Bus.new.effect(LowPass({ hz: 8000 }))),
		)
		.feed(Mix.Bus.new.gain(0.5).play_on().duck(Bus(1), { db: -9, attack_ms: 30, release_ms: 400 })),
)

expect Buses.mix.bytes() == mix.bytes()

# The round of the guard in examples/cove/town.
leg : U64 -> Do(Round.Job)
leg = |post| Do.first({}).steps([Do.act(Walk(post)), Do.seq({}).steps([Do.act(Call), Do.wait(1), Do.act(Follow)])])

round : Do.Plan(Round.Job)
round = Do.loop({}).steps([leg(1), leg(2), leg(3), leg(0)]).build()

# The jobs of 400 steps, in which the walk to the post `seen` fails, as when the player is near.
jobs : Do.Plan(Round.Job), U64 -> List(Str)
jobs = |plan, seen| {
	var $cursor = plan.start()
	var $jobs = []
	for _ in 1.U64..=400 {
		(ran, _, cursor) = plan.run($cursor, { dt: 0.1, facts: {} }, $jobs, {}, |l, o, job, _|
			match job {
				Walk(post) => (l.append("walk ${post.to_str()}"), o, if (post == seen) Failed else Done)
				Call => (l.append("call"), o, Done)
				Follow => (l.append("follow"), o, Done)
			})
		$jobs = ran
		$cursor = cursor
	}
	$jobs
}

expect jobs(Round.plan, 9) == jobs(round, 9) and jobs(Round.plan, 9).take_first(5) == ["walk 1", "walk 2", "walk 3", "walk 0", "walk 1"]

expect jobs(Round.plan, 2) == jobs(round, 2) and jobs(Round.plan, 2).take_first(4) == ["walk 1", "walk 2", "call", "follow"]

expect Walls.walls.spec(0).layer == 5
