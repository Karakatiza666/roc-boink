app [Model, main] {
	assets: "../../../.tmp/rocconstein/packages/assets/main.roc",
	core: "../../../packages/core/main.roc",
	cpu: "../../../.tmp/rocconstein/packages/phys-cpu/main.roc",
	debug: "../../../.tmp/rocconstein/packages/debug/main.roc",
	draw: "../../../.tmp/rocconstein/packages/draw/main.roc",
	game: "../../../.tmp/rocconstein/packages/game/main.roc",
	gltf: "../../../.tmp/rocconstein/packages/gltf/main.roc",
	input: "../../../.tmp/rocconstein/packages/input/main.roc",
	math: "../../../.tmp/rocconstein/packages/math/main.roc",
	pf: platform "../../copies/platform/main.roc",
	phys: "../../../.tmp/rocconstein/packages/phys/main.roc",
	rb: "../../../.tmp/rocconstein/packages/core/main.roc",
	rocco: "../../../packages/rocco/main.roc",
	sound: "../../../.tmp/rocconstein/packages/sound/main.roc",
	samples: "../../../.tmp/rocconstein/tests/samples/main.roc",
	stage: "../../../.tmp/rocconstein/packages/stage/main.roc",
	stream: "../../../.tmp/rocconstein/packages/stream/main.roc",
	terrain: "../../../.tmp/rocconstein/packages/terrain/main.roc",
	text: "../../../.tmp/rocconstein/packages/text/main.roc",
}

import core.Encoder
import core.Frame
import core.Lens
import debug.Debug
import pf.App
import rocco.Kit
import input.Bindings
import stage.Stage
import text.Book
import Cove
import Dots
import Fake
import Vale

# The cases of `Kit` in the copy check (tests/copies/run.sh with SUITE=kit, bounds.txt). The entities are the
# rocks of Dots.roc or the coins of Cove.roc. run.sh builds one program for each case, with the
# case in the line of `chosen`.
#
# | Case | A turn |
# | --- | --- |
# | dots | the loop of `Kit.loop` with the 2D game, and an entity that dies and one that comes |
# | dots_full | `dots`, and from the 9th turn on `passes` writes 12 kB of records, as after a late frame |
# | dots_debug | `dots` with a debug panel that is closed |
# | cove | the same with the 3D game: physics, models, sound, rumble |
# | dots_arrival, cove_arrival | an arrival turn with a step |
# | cove_own | a turn of the game: `Kit.step`, a record in `enc`, `Kit.show` |
# | cove_kept | `cove`, and the game keeps what `Kit.installed`, `Kit.pads_lost` and `Kit.keys` gave in the turn before |
# | vale | a land from files (Vale.roc), with a world of 1,024 or 10,000 cells |
# | made | `vale` with the ground of `Kit.made_land`, when all its tiles are made |
# | cove_bare | the 3D game with no `Kit` |
Model : { dots : Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue), cove : Kit(Cove.W, Cove.Act, Cove.Ev, Cove.Cue), vale : Kit(Vale.W, Vale.Act, Vale.Ev, Vale.Cue), made : Kit(Vale.W, Vale.Act, Vale.Ev, Vale.Cue), bare : Cove.Bare, arrival : List(U8), empty : List(U8), mail : List(U8), now : U64, kept : { installed : Stage.Parts, lost : Bool, keys : Bindings(Cove.Act) } }

Case : Model, List(U8), U64 -> Model

chosen : Case
chosen = none

main : App(Model)
main = App.{ cases: 1, init, turn: |m, _, fixed| chosen(m, fixed, m.now + 16666667) }

init : U64, U64 -> Model
init = |_, n| {
	dots: Fake.ready(Dots.spec, Dots.start(n)),
	cove: Fake.ready(Cove.spec, Cove.start(n)),
	vale: Vale.loaded(Fake.ready(Vale.spec, Vale.start(n)), Vale.start(n)),
	made: Vale.made_all(Fake.ready(Vale.made, Vale.start(n)), Vale.start(n)),
	bare: Cove.Bare.new(Cove.start(n), Fake.parts, Fake.port),
	arrival: Fake.fixed({ now_ns: 0, held: True, arrival: 7 }),
	empty: [],
	mail: [1, 0, 0, 0],
	now: 1000000000,
	kept: { installed: Stage.no_parts, lost: False, keys: Cove.spec.keys },
}

none : Case
none = |m, _, now| { ..m, now }

dots_loop : Frame.Loop(Model)
dots_loop = Kit.loop(Dots.spec, "dots", Lens.new(|m| m.dots, |m, f| { ..m, dots: f(m.dots) }))

cove_loop : Frame.Loop(Model)
cove_loop = Kit.loop(Cove.spec, "cove", Lens.new(|m| m.cove, |m, f| { ..m, cove: f(m.cove) }))

vale_loop : Frame.Loop(Model)
vale_loop = Kit.loop(Vale.spec, "vale", Lens.new(|m| m.vale, |m, f| { ..m, vale: f(m.vale) }))

vale : Case
vale = |m, fixed, now| {
	mail = m.mail
	next = Frame.run(vale_loop, m, { fixed, events: [], readbacks: [], mail }).model
	if next.vale.parts.get().stage.stats().items == 0 {
		crash "the vale draws nothing"
	}
	{ ..next, now }
}

made_loop : Frame.Loop(Model)
made_loop = Kit.loop(Vale.made, "made", Lens.new(|m| m.made, |m, f| { ..m, made: f(m.made) }))

made : Case
made = |m, fixed, now| {
	mail = m.mail
	next = Frame.run(made_loop, m, { fixed, events: [], readbacks: [], mail }).model
	if next.made.parts.get().stage.stats().items == 0 {
		crash "the made land draws nothing"
	}
	{ ..next, now }
}

dots : Case
dots = |m, fixed, now| {
	mail = m.mail
	next = Frame.run(dots_loop, m, { fixed, events: [], readbacks: [], mail }).model
	{ ..next, now }
}

# The host makes 14 turns of 16 ms for each size and counts from the 7th.
full_loop : Frame.Loop(Model)
full_loop = Kit.loop(full_spec, "dots", Lens.new(|m| m.dots, |m, f| { ..m, dots: f(m.dots) }))

full_spec : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
full_spec = {
	canvas: "board",
	keys: Dots.spec.keys,
	game: Dots.spec.game,
	start: Dots.spec.start,
	show: Dots.spec.show,
	passes: |w, pen, eye, _| (w, if (eye.frame.now_ns // 16000000 % 14 >= 9) zeros(pen, 3000) else pen),
}

zeros : Encoder, U64 -> Encoder
zeros = |pen, n| if (n == 0) pen else zeros(pen.u32(0), n - 1)

dots_full : Case
dots_full = |m, fixed, now| {
	mail = m.mail
	next = Frame.run(full_loop, m, { fixed, events: [], readbacks: [], mail }).model
	{ ..next, now }
}

cove : Case
cove = |m, fixed, now| {
	mail = m.mail
	next = Frame.run(cove_loop, m, { fixed, events: [], readbacks: [], mail }).model
	{ ..next, now }
}

cove_kept : Case
cove_kept = |m, fixed, now| {
	next = cove(m, fixed, now)
	{ ..next, kept: { installed: next.cove.installed(), lost: next.cove.pads_lost(), keys: next.cove.keys() } }
}

panel_spec : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
panel_spec = {
	canvas: "board",
	keys: Dots.spec.keys,
	game: Dots.spec.game,
	start: Dots.spec.start,
	show: Dots.spec.show,
	debug: Kit.debug({ probes: [Debug.entities("rocks", |w| w.rocks)], knobs: [], groups: ["ways"] }, Book.ink(Book.tiny, "tiny")),
}

panel_loop : Frame.Loop(Model)
panel_loop = Kit.loop(panel_spec, "dots", Lens.new(|m| m.dots, |m, f| { ..m, dots: f(m.dots) }))

dots_debug : Case
dots_debug = |m, fixed, now| {
	mail = m.mail
	next = Frame.run(panel_loop, m, { fixed, events: [], readbacks: [], mail }).model
	{ ..next, now }
}

arrival_input : Model, U64 -> Frame.Input
arrival_input = |m, now| {
	i = Frame.decode({ fixed: m.arrival, events: [], readbacks: [], mail: m.mail })
	{ ..i, now_ns: now }
}

dots_arrival : Case
dots_arrival = |m, _, now| {
	i = arrival_input(m, now)
	{ dots: k, cove: c, vale: v, made, bare, arrival, empty, mail, now: _, kept } = m
	{ dots: Kit.turn(Dots.spec, k, i), cove: c, vale: v, made, bare, arrival, empty, mail, now, kept }
}

cove_arrival : Case
cove_arrival = |m, _, now| {
	i = arrival_input(m, now)
	{ dots: d, cove: k, vale: v, made, bare, arrival, empty, mail, now: _, kept } = m
	{ dots: d, cove: Kit.turn(Cove.spec, k, i), vale: v, made, bare, arrival, empty, mail, now, kept }
}

vsync_input : List(U8), List(U8), U64 -> Frame.Input
vsync_input = |fixed, mail, now| {
	i = Frame.decode({ fixed, events: [], readbacks: [], mail })
	{ ..i, now_ns: now }
}

cove_own : Case
cove_own = |m, fixed, now| {
	{ dots: d, cove: k0, vale: v, made, bare, arrival, empty, mail, now: _, kept } = m
	i = vsync_input(fixed, mail, now)
	k1 = Kit.step(Cove.spec, k0, i)
	k2 = { ..k1, enc: k1.enc.post(0x8000_0002, now, [1, 0, 0, 0]) }
	{ dots: d, cove: Kit.show(Cove.spec, k2, i), vale: v, made, bare, arrival, empty, mail, now, kept }
}

cove_bare : Case
cove_bare = |m, fixed, now| {
	{ dots: d, cove: k, vale: v, made, bare, arrival, empty, mail, now: _, kept } = m
	i = vsync_input(fixed, mail, now)
	{ dots: d, cove: k, vale: v, made, bare: bare.turn(k.art, k.library, i), arrival, empty, mail, now, kept }
}
