app [Model, main] {
	core: "../../packages/core/main.roc",
	draw: "../../.tmp/rocconstein/packages/draw/main.roc",
	html: "../../packages/html/main.roc",
	input: "../../.tmp/rocconstein/packages/input/main.roc",
	pf: platform "../../platforms/web/main.roc",
	rb: "../../.tmp/rocconstein/packages/core/main.roc",
	rocco: "../../packages/rocco/main.roc",
	sound: "../../.tmp/rocconstein/packages/sound/main.roc",
	stage: "../../.tmp/rocconstein/packages/stage/main.roc",
	text: "../../.tmp/rocconstein/packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import draw.Pen
import html.Html exposing [attr, el, text, text_of]
import input.Actions
import input.Binding
import input.Bindings
import input.Rumble
import input.Touch
import rb.Game
import rocco.Kit
import rocco.Show
import stage.Stage
import text.Book

# The game of game_input_web.mjs: a square on a canvas of 640 by 360 CSS px, moved and counted by
# each kind of input. The page shows the numbers of the world.
Act := [Move, Fire, Click, Button, Pause].{
	index : Act -> U64
	index = |a|
		match a {
			Move => 0
			Fire => 8
			Click => 9
			Button => 10
			Pause => 11
		}
}

Cue := [Bump].{
	index : Cue -> U64
	index = |_| 0

	rumble : Cue -> Rumble.Say
	rumble = |_| Shake({ pad: 0, low: 1, high: 0.5, ms: 100 })
}

# `steps` counts the fixed steps.
World : { x : F32, y : F32, fires : U64, clicks : U64, buttons : U64, steps : U64 }

Ev : []

Model : { kit : Kit(World, Act, Ev, Cue) }

kit : Lens(Model, Kit(World, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

spec : Kit.Spec(World, Act, Ev, Cue)
spec = {
	canvas: "board",
	picture: { ..Stage.flat, clear: { r: 0, g: 0, b: 0, a: 1 } },
	keys,
	game,
	start: |_| { x: 320, y: 180, fires: 0, clicks: 0, buttons: 0, steps: 0 },
	show,
	control,
	rumble: Rumble.take,
}

keys : Bindings(Act)
keys = Bindings.new(
	[("move", Move), ("fire", Fire), ("click", Click), ("button", Button), ("pause", Pause)],
	[
		{
			name: "play",
			modal: False,
			bindings: [
				Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
				Binding.cross(Move, { up: Key(ArrowUp), left: Key(ArrowLeft), down: Key(ArrowDown), right: Key(ArrowRight) }),
				Binding.on(Move, Stick(Left)),
				Binding.on(Move, Area(1)),
				Binding.on(Fire, Key(Space)).pressed(),
				Binding.on(Fire, Pad(South)).pressed(),
				Binding.on(Fire, Area(2)).pressed(),
				Binding.on(Click, Button(Primary)).pressed(),
				Binding.on(Button, Virtual(3)).pressed(),
				Binding.on(Pause, Key(Escape)).pressed(),
				Binding.on(Pause, Pad(Start)).pressed(),
				Binding.on(Pause, Area(0)).pressed(),
			],
		},
	],
).with_areas(areas)

# A corner at the top right pauses, the left half is a joystick and the right half a button.
areas : List(Touch.Area)
areas = [
	{ x: 0.88, y: 0, width: 0.12, height: 0.2, kind: Press },
	{ x: 0, y: 0, width: 0.5, height: 1, kind: Joystick({ radius: 48, floating: True }) },
	{ x: 0.5, y: 0, width: 0.5, height: 1, kind: Press },
]

# Escape, Start, the touch corner and a gamepad that is gone pause.
control : Kit(World, Act, Ev, Cue), Actions(Act) -> Kit(World, Act, Ev, Cue)
control = |k, acts| {
	lost = k.pads_lost()
	if acts.pressed(Pause) or (lost and !k.paused) {
		k.mode(if (k.paused) Run else Paused)
	} else {
		k
	}
}

game : Game.Spec(World, Actions(Act), Ev, Cue, x)
game = {
	step_ns: 16666667,
	max_steps: 5,
	events: 16,
	cues: { room: 16, window: 0 },
	stores: [],
	phases: [Game.run("move", move)],
	huds: [
		Game.hud("x", |w| w.x.to_u64_wrap()),
		Game.hud("y", |w| w.y.to_u64_wrap()),
		Game.hud("fires", |w| w.fires),
		Game.hud("clicks", |w| w.clicks),
		Game.hud("buttons", |w| w.buttons),
		Game.hud("steps", |w| w.steps),
	],
	merge: Actions.merge,
}

move : Game.World(World, Ev, Cue), Game.Ctx(Actions(Act)) -> Game.World(World, Ev, Cue)
move = |g, c| {
	stick = c.input.axis2(Move)
	fired = c.input.pressed(Fire)
	moved = g.edit(
		|w| {
			..w,
			x: (w.x + stick.x * 200 * c.dt).max(20).min(620),
			y: (w.y - stick.y * 200 * c.dt).max(20).min(340),
			fires: w.fires + (if (fired) 1 else 0),
			clicks: w.clicks + (if (c.input.pressed(Click)) 1 else 0),
			buttons: w.buttons + (if (c.input.pressed(Button)) 1 else 0),
			steps: w.steps + 1,
		},
	)
	if (fired) moved.cue(0, Bump) else moved
}

# A second square at the top left stands for the touch controls: it is there while the device that
# the player used last is touch.
show : World, Show -> Show
show = |w, s| {
	device = s.device()
	seen = s.eye(Field({ width: 640, height: 360 })).hud((w.x, w.y), square)
	if (device == Touch) seen.hud((30, 30), square) else seen
}

square : Pen, (F32, F32) -> Pen
square = |pen, (x, y)| pen.sprite({ image: Book.white, w: 40, h: 40, tint: 0xFFFF_FFFF }, { x, y, angle: 0 })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, spec, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width: 640px; height: 360px; display: block")], []),
			el("button", [attr("id", "pad-button"), attr("data-control", "3"), attr("style", "width: 80px; height: 40px")], [text("A")]),
			el("p", [attr("id", "status")], [Html.scope("kit.status", text_of(|m| status(m.kit)))]),
			el("p", [attr("id", "paused")], [Html.scope("kit.paused", text_of(|m| if (m.kit.paused) "paused" else "running"))]),
			el("p", [attr("id", "state")], [Html.scope("kit.game.user", text_of(|m| state(m.kit)))]),
		],
	)

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault == "") "ready" else k.fault
		Failed(why) => "failed: ${why}"
	}

state : Kit(World, Act, Ev, Cue) -> Str
state = |k| {
	w = k.world()
	"${w.x.to_u64_wrap().to_str()} ${w.y.to_u64_wrap().to_str()} ${w.fires.to_str()} ${w.clicks.to_str()} ${w.buttons.to_str()} ${w.steps.to_str()}"
}
