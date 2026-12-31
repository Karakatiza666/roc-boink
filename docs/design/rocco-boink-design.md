# rocconstein: the design of the game engine on Boink

[rocconstein](https://github.com/Karakatiza666/rocconstein) is a game engine for Roc, made of pure Roc packages. Boink is a host that runs it. This document describes the engine and its connection to Boink as they are at rocconstein `e3de6c9` and roc-boink `f6d0a686d`, with the Roc compiler `nightly-2026-12-28-23ebd0a`.

The limits of each package are in its `README.md`. This document gives the purpose, the main types and calls, the reasons for the main decisions and the limits that matter most. Section 7 has measured numbers, and section 8 lists what is not built.

Related documents:

- `gpu-game-design.md`: the frame loop, the command list and the render API of Boink.
- `gpu-worker-design.md`: the GPU and worker APIs of Boink.
- `rocconstein-author-design.md`: the design of the `.rocl` format and the IDE.

The Roc examples in sections 2 to 4 are short excerpts. They compile, and names that they do not define are values of the app around them.

## 1. Overview

- The packages import no host. They write GPU, audio and worker commands as bytes, and take host values through `where` clauses and record shapes.
- A game writes functions for one entity and functions for one event, and lists them as phases of a step. The engine changes the lists in place.
- A turn in steady state allocates the box of the model and nothing else. Tests count the allocations on x64 and wasm32.
- The simulation is deterministic with a CPU world: the same inputs give the same bits on x86_64, aarch64 and wasm32.
- The adapter `rocco` of roc-boink runs a whole game from one record, `Kit.Spec`.

| Term | Meaning |
| --- | --- |
| user code | the game: entity types, their functions, the specs and the templates |
| store | `Store(e)`: an engine-owned list of entities of one type |
| phase | one named part of a step, such as "change each rock" or "handle the events" |
| event | what the simulation tells itself in a step, such as a hit |
| cue | what a step tells the outside: a sound, particles, rumble |
| world record `w` | the user's record of stores and values |
| step, turn | a simulation step of fixed length, and one call of the frame loop |

## 2. A frame and who owns what

| Value | Lives in | Who writes it |
| --- | --- | --- |
| `Game.State(w, i, ev, c)`, which is `{ user : w, events, cues, engine }` | the model (in `Kit`) | `Game.step` |
| the lists, start poses and id tables of entities | each `Store(e)` in `w` | the engine |
| physics worlds | `Sim(b)` in `w` | the phases of the game |
| the input state | `Mapper(a)`, beside the game state | `Mapper.eval`, once a turn |
| the picture | `Stage` and the drawing values beside the game state | `draw` and `show` |
| the sounds | `Speakers` beside the game state | `Speakers.take` and `finish` |
| GPU objects | handle numbers in the model | load tasks |

One turn goes in this order:

1. The host gives the elapsed time, the controls, and the answers of workers, GPU reads and loads.
2. `Mapper.eval` turns the controls into actions, one value for the first step and one for later steps.
3. `Game.step` computes the number of fixed steps, at most `max_steps`, and drops whole steps above this limit.
4. Each step keeps the start poses, runs the phases in the order of the spec, runs the `gone` hooks and removes dead entities. A step waits when a physics result or a cell of the world is not there yet.
5. The game draws into a `Stage` at the pose between the last two steps, and sends its cues to the speakers.
6. The turn returns one command list for the GPU, one list for each port, and the bits of the changed labels for the templates.

A list stays in place only while one value holds it. So the engine values are opaque where user code could keep a second owner, and each method takes the value and returns it. [Change lists in place](https://github.com/Karakatiza666/rocconstein#change-lists-in-place) has the forms that keep one owner and the forms that copy.

### API rules

The number of a rule is stable, because the tests of rocconstein refer to it.

| Rule | How the API applies it | What catches a violation |
| --- | --- | --- |
| P1. Engine state is opaque | `Store`, `Pen`, `Stage`, `Actions` and `Mapper` hide their fields | type checker |
| P2. A phase for entities is a function for one entity | `Game.each(name, lens, f)`. The engine updates each item in place | type checker |
| P3. Entities are removed by `alive` and added through the world | `g.spawn(lens, e)` in a handler | type checker for removal, frame counters for a kept copy |
| P4. Drawing appends to the command list of the engine | `Draw.batch` writes all entities of a store into one buffer write | type checker |
| P5. Engine methods of `Pen` need a `Key` | `Key` is in a module that `draw` does not expose | type checker (`tests/p5`) |
| P6. The engine computes the changed labels | a store marks its label, and a HUD number is a `U64` that the engine compares | type checker |
| P7. The engine owns the buffers for interpolation | start poses are kept once a step | type checker |
| P8. Physics results arrive in a later step | a step reads the result of 1 or 2 steps before, with `Fixed` latency | type checker |
| P9. Physics events reach the game one at a time | the buffers of events are kept from turn to turn | type checker |
| P10. A turn builds no `Str` | HUD text is in templates or in a `Book` | frame counters |
| P11. Images, models and GPU objects are numbers or tags | handles of `text` and `assets` | type checker |
| P12. Buffers are made at run time | `Store.with_capacity`, `Mapper.new` run in `init!` or a load task. The first write to a top-level constant copies it | documentation |
| P13. A key press reaches one fixed step | `first` goes to the first step of a turn, and `merge` keeps it over a turn with no step | type checker |
| P14. Escape hatches start with `dangerous_` | `Store.dangerous_with_items`, `Pen.dangerous_str` | name |
| P15. An action has a fixed index | `a.index : a -> U64`, below 64 | type checker |
| P16. The state of the actions has a fixed size | `Actions` holds numbers only | type checker |
| P17. Phases read actions and no raw keys | `Ctx.input` holds `Actions(a)` | convention |

Types cannot prevent a kept copy of `w`, a store captured in a closure, or a list built in a phase. The frame counters show them (section 5).

## 3. The packages

All packages are in the folder `packages/` of rocconstein.

### 3.1 math

Vectors, quaternions, poses, matrices, a camera with its culling planes and pointer rays, std140 packers, and `sin`, `cos`, `atan2`, `sqrt`.

```roc
camera = Camera.look_at({ x: 0, y: 4, z: -8 }, Vec3.zero)
ray = match Camera.viewport(camera, { width: 1280, height: 720 }) {
	Ok(view) => Ok(Camera.unproject(view, mouse))
	Err(NoView) => Err(NoView)
}
moved = Pose.compose(Pose.identity, { ..Pose.identity, pos: { x: 1, y: 0, z: 0 } })
```

The package calls no platform math library and uses no fused multiply-add, because the simulation must give the same bits on every target. `Vec3`, `Quat` and `Pose` have the record shapes of `linalg` of [rocco-engine](https://github.com/Pixelsprout/rocco-engine), so values pass between the two. `NOTICE` names the parts that come from rocco.

Limit: `sin` and `cos` take angles up to 2^24 radians.

### 3.2 core

Entity stores, the game spec, events, cues, rollback (`Rewind`), timers (`Timer`), neighbours (`Near`) and the latency rules (`Late`).

A game is a `Game.Spec`: the stores, the phases of a step, the HUD numbers and `merge`. `Game.start` makes the state, and `Game.step` runs the steps of a turn.

```roc
Rock := { x : F32, y : F32, vy : F32 }.{
	pose : Rock -> Store.Pose
	pose = |r| { x: r.x, y: r.y, angle: 0 }

	alive : Rock -> Bool
	alive = |r| r.y < 100

	fall : Rock, Game.Ctx({}) -> Rock
	fall = |r, c| { ..r, y: r.y + r.vy * c.dt }
}

W : { rocks : Store(Rock), gone : U64 }

rocks : Game.Lens(W, Store(Rock), b, c)
rocks = |w, b, f| {
	(a, c) = f(w.rocks, b)
	({ ..w, rocks: a }, c)
}

spec : Game.Spec(W, {}, {}, [Nothing], {})
spec = {
	step_ns: 16666667,
	max_steps: 5,
	events: 16,
	cues: { room: 16, window: 0 },
	stores: [Game.store_gone("rocks", rocks, |g, _, _| g.edit(|w| { ..w, gone: w.gone + 1 }))],
	phases: [Game.each("fall", rocks, Rock.fall)],
	huds: [Game.hud("gone", |w| w.gone)],
	merge: |first, _| first,
}

run : U64 -> U64
run = |now_ns| {
	all = Store.with_capacity(64).spawn({ x: 0, y: 0, vy: 30 }).0
	state = Game.start(spec, { rocks: all, gone: 0 })
	(next, _) = Game.step(spec, state, { now_ns, first: {}, later: {} }, {})
	next.user.gone
}
```

The other phases are `Game.each_out` (an entity emits events and cues), `Game.on` (one call for each event), `Game.run` and `Game.run_with` (the whole world, through a `World` that handlers change).

Decisions:

- A step is a list of named phases. The order of a step is visible in one list, a save and the debug panel can name a phase, and a phase for one store keeps the list of that store in place.
- Events are separate from cues. An event changes the simulation and runs again after a rollback. A cue goes to sound and effects, and goes out once also after a rollback.
- `World` is opaque. A store that a handler takes out of it would be copied at the next change.

Limits: one `on` phase handles at most 4 events for each waiting event and 64 more. A store past its capacity allocates. An entity that jumps over an edge of the field is drawn at its new place only with `Store.jumps`.

### 3.3 input

Actions from keys, mouse, gamepads and touch areas, in the style of Unreal's Enhanced Input. `Bindings` is a table: contexts with bindings, each with an optional trigger (`pressed`, `hold`, `tap`, `double_tap`, `repeat`) and modifiers (dead zone, curve, scale, swap, rate).

```roc
Act := [Move, Jump].{
	index : Act -> U64
	index = |a|
		match a {
			Move => 0
			Jump => 1
		}
}

keys : {} -> Bindings(Act)
keys = |_| Bindings.new(
	[("move", Move), ("jump", Jump)],
	[
		{
			name: "play",
			modal: False,
			bindings: [
				Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
				Binding.on(Move, Stick(Left)),
				Binding.on(Jump, Key(Space)).pressed(),
				Binding.on(Jump, Pad(Confirm)).pressed(),
			],
		},
	],
)

# Each turn of the screen. `controls` is what the host says about the devices.
read = |mapper, bindings, controls, gap_ns| {
	out = Mapper.eval(mapper, bindings, controls, gap_ns)
	(out.mapper, out.first.axis2(Move), out.first.pressed(Jump))
}
```

`Rebind` finds conflicts, changes a binding and writes the changes as text for storage. `Menu` moves the focus of a page with a gamepad, and `Rumble` shakes it.

Decision: `input` imports no host. `Mapper.eval` takes any controls value with the methods of its `where` clause, and `core.Controls` of Boink has them.

Limits: 64 actions. Only the actions 0 to 7 have a value on two axes.

### 3.4 phys and its backends

`phys` is one API for a physics world, `Sim(b)`, with no backend. The backend is a type parameter, so a game changes it in one place.

```roc
config = { ..Phys.config(256), joints_cap: 8 }
on_main = Sim.start(config, Inline.new([]))
in_worker = Sim.start(config, Port.new(0))
floor = Phys.solid(Box({ hx: 20, hy: 0.5, hz: 20 }), Phys.identity)
added = match on_main {
	Ok(sim) => Ok(sim.add({ ..floor, kind: Static }))
	Err(why) => Err(why)
}
```

A game adds, removes and drives bodies (`Push`, `Kick`, `Aim`, `Move`, `Place`), joins them, loads static geometry, asks rays and overlaps, and reads poses and contact events.

| Package | Where the world runs | Determinism |
| --- | --- | --- |
| `phys-cpu` (`Inline`) | main thread | the same bits on every target |
| `phys-worker` (`Port`) | a Worker service. A large step can run in parts on the pool of the host | the same bits as `Inline` |
| `phys-gpu` (`GpuBack`) | GPU compute, 2D circles and boxes, or 3D spheres and boxes | the same bits on one adapter and driver at most |
| `phys-auto` (`Auto`) | chosen at run time by the size of the world and the host | that of the choice |

```roc
# `gpu` and `worker` are what the loads of the app answered.
backend = Auto.choose(need, host, gpu, worker, Inline.new([]))
```

`phys-conformance` runs the same scenes on every backend, for tests only.

Decisions:

- Results arrive in a later step (`Fixed(1)`, `Fixed(2)` or `WhenReady`), so that the same game runs on the main thread, in a Worker and on the GPU. A late result of a gameplay world holds the step.
- The backend that cannot run a world refuses it (`Phys.admit`), e.g. lockstep gameplay on the GPU.
- A load into a running world takes the backend and starts empty, so no answer of the old world reaches the new one.

Limits: `phys-cpu` has 4,096 bodies, no hulls, and `Ball`, `Hinge` and `Rope` joints only. `phys-gpu` has no capsules, meshes, characters, joints or snapshots. `phys-auto` chooses a Worker only on web, Linux and Windows.

### 3.5 game

The connection of physics to a game. A `Body` is a field of an entity. `Bodies.phases` gives the phases that make and remove the bodies of the stores, copy their poses and drive them.

```roc
Crate := { body : Body }.{
	body : Crate -> Body
	body = |c| c.body

	with_body : Crate, Body -> Crate
	with_body = |c, b| { ..c, body: b }

	spec : Crate -> Phys.Spec
	spec = |c| Phys.solid(Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), c.body.at)

	pose3 : Crate -> Store.Pose3
	pose3 = |c| c.body.at

	alive : Crate -> Bool
	alive = |c| c.body.at.y > -10
}

W : { sim : Sim(Inline), crates : Store(Crate), chase : Chase }

sim : Game.Lens(W, Sim(Inline), b, c)
sim = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

crates : Game.Lens(W, Store(Crate), b, c)
crates = |w, b, f| {
	(a, c) = f(w.crates, b)
	({ ..w, crates: a }, c)
}

# Call it in `init!`: a world is made at run time.
start : {} -> W
start = |_| {
	sim: Sim.start(Phys.config(128), Inline.new([])) ?? crash "the CPU world refuses the config",
	crates: Store.with_capacity(64),
	chase: Chase.new(Chase.tuning),
}

phases = |touch| Bodies.phases(sim, touch, [Bodies.pair("crates", crates, sim)], [Game.run("rules", |g, _| g)])

drop : Game.World(W, ev, c), Phys.Pose -> Game.World(W, ev, c)
drop = |g, at| Bodies.spawn(g, crates, sim, { body: Body.new(at) })
```

| Module | Use |
| --- | --- |
| `Loop` | the order of a physics step for a game that writes its own phases |
| `Bodies`, `Body`, `Owners` | bodies of entities, and who owns a body that a contact names |
| `Chase` | a third-person camera that walls do not hide |
| `Stride` | walking with acceleration and turns |
| `Reload` | a game after a load of a save, with its joints made again |
| `Mirror`, `Replay`, `Link` | bodies copied into another world, the replay of `WhenReady` worlds |

Decision: the entity holds its `Body` and the engine matches them, because a game that keeps its own table of bodies and entities must keep it right through removals, loads and rollbacks.

Limit: an entity gets its body in the next `Bodies` phase. Until then `Body.id` answers `Waits`.

### 3.6 stage

The frame of a picture: one frame buffer, one command list, and the phases `Casters`, `Opaque`, `Sky`, `Blend`, `Debug`, `Over` and `Screen`. It has the camera, the sun with shadow cascades, ambient light, lamps, fog, bloom and the tone curve.

```roc
s = stage
	.turn()
	.begin(Deep(camera), { width, height, scale: 1 })
	.light(Sun({ toward: { x: 0.3, y: 1, z: 0.2 }, colour: { x: 1, y: 0.95, z: 0.9 }, casts: Bool.True }))
	.light(Ambient({ up: { x: 0.3, y: 0.35, z: 0.4 }, down: { x: 0.15, y: 0.12, z: 0.1 } }))
# the drawing packages add their draws to `s`
commands = s.finish().commands()
```

Decisions:

- One buffer and one list. Every drawing package writes records into one buffer and adds draws with a sort key, so a turn has one buffer write and one command list, and allocates nothing.
- Drawing packages import `stage` and not each other. An app takes only what it draws.
- The tone curve keeps the hue (`KeepHue`, the default), so a colour that an artist chose stays that colour under strong light. `Clamp` is the other curve.

Limit: a room for records that does not fit is dropped, and the stage counts it.

### 3.7 draw

What draws on a stage.

```roc
# in a load task: `made` is what the platform made of `Draw.kit(config, built)`
kit = Draw.kit(config, built)
art = Draw.handles(parts, built, made)
# in a turn that draws
drawn = stage
	|> Draw.batch(art, Blend(0), rocks, alpha)
	|> Draw.paint(art, Screen, score, |pen, n| pen.number({ value: n, decimals: 0, plus: Bool.False }, style, { x: 20, y: 40, z: 0 }))
```

| Module | Draws |
| --- | --- |
| `Draw`, `Pen` | sprites, glyphs, numbers, labels over heads and a HUD |
| `Models` | models of asset packs, with skinned animation |
| `Streams` | GPU buffers as instances or meshes (particles, cloth, culled lists) |
| `Gizmo` | lines, arrows, boxes, balls and capsules for debugging |

An entity draws itself. `Pen` hides the command format.

```roc
Rock := { at : Store.Pose, image : Book.Image }.{
	pose : Rock -> Store.Pose
	pose = |r| r.at

	draw : Rock, Pen, Store.Pose -> Pen
	draw = |r, pen, at| pen.sprite({ image: r.image, w: 32, h: 32, tint: 0xFFFF_FFFF }, at)
}
```

```roc
marks = gizmo
	.clear()
	.arrow(Vec3.zero, { x: 0, y: 2, z: 0 }, 0xFF30_30FF)
	.ball(at, 0.5, 0xFF30_FF30)
drawn = Gizmo.draw(stage, handles, marks)
```

Decision: the engine draws no UI. Menus and forms are Boink templates over the canvas, and `Draw` draws only what belongs in the picture.

Limit: sprites of one store draw in the order of the store. A game that needs another order sorts the items with `dangerous_with_items`.

### 3.8 text

A `Book` of images, fonts and texts. The host rasterizes the glyphs once into distance fields, so a text keeps sharp edges at any size. A turn draws a text or a number with no new `Str`.

```roc
words : Book.Spec
words = {
	..Book.tiny,
	images: [Book.picture("coin"), Book.icon("jump", ButtonA)],
	fonts: [{ name: "body", source: Host({ family: "system-ui, sans-serif", weight: 700, chars: FromWords }), px: 48, spread: 6 }],
	inks: [{ name: "hit", font: "body", outline: 0.1, outline_colour: 0xFF00_0000, soft: 0, min_px: 0, max_px: 0 }],
	words: [{ key: "gold", font: "body" }],
}

gold : {} -> Book.Word
gold = |_| Book.word(words, "gold")
```

Decision: the words of a book are known at load time, and a change of language makes the texts again (`Kit.words!`). So no turn measures or shapes text.

Limits: a text is one line with at most one `{n}`. A font from files that lacks a character of a text fails `Book.build` with `NoGlyph`.

### 3.9 assets, gltf and the plugin

`assets` has the handles and the `Library`: which packs a game wants, which are loaded, and what a load needs next. `gltf` makes the files of a pack and a module of handles from `.glb`, PNG, JPEG and WAV files. The build plugin `plugins/assets` of rocconstein calls it, so a game names an asset by a Roc name.

```roc
library = Library.new({ ..Library.defaults, packs: [pack] })
	.want({ owner: 1, pack, priority: 1 })
# the index file has arrived
indexed = library.indexed(bytes)
# the row of a look. It is row 0, a box, until the pack is loaded
look = Look.model(model).scale(2)
row = library.row_of(look.model)
```

```roc
input : Bake.Input
input = { name: "yard", folder: "art/yard", files: [{ path: "art/yard/crate.glb", bytes }], options: {} }
# `outputs`: what the encoders of `Bake.runs(input)` wrote
baked = Bake.pack(input, outputs)
```

Decisions:

- The engine has its own pack codecs for meshes, animations, textures and land heights, because the packs must be small and the decoders must be fast in wasm. The device makes the texture blocks that it supports (BC7, BC5, ASTC, EAC).
- Each decoder is a file of its own, so an app that does not use a feature does not load its code.
- Sounds become small Opus files, at the quality that the option `sounds` sets (`Low`, `Normal`, `High`, `Exact`). The encoder is the program `boink-sound`, which boink downloads once, so `boink` carries no encoder.
- A pack is ready with the small levels of its textures (up to 64 texels), which the bake puts into the `.pack` file. The large levels follow while the game runs (`Library.next_detail`), and each texture sharpens in steps, so the picture does not jump.

Limits: no motion of the root of a clip, and the buffers of a library do not grow.

### 3.10 anim

Clips with fades, one overlay with a joint mask, markers, and a walking clip that keeps its pace with the speed of the entity. An `Anim` is a value in an entity. A kernel computes the joint matrices on the GPU.

```roc
anim = Anim.start(idle)
moving = if (speed > 0.1) anim.play_paced(run, { speed, fade: 0.2 }) else anim.play(idle, 0.3)
next = moving.advance(dt)
```

Decision: `Anim` holds no list, so an entity with animation costs no allocation and fits in a save.

Limits: one overlay and one mask for an entity, and the CPU does not know where a joint is. `Models.attach` draws a thing at a socket.

### 3.11 sound

Cues become sounds, with places in 2D or 3D, music, buses, effects and ducking. `Speakers.finish` posts one list of commands to the audio port of the host.

```roc
boom = Sound.of(boom_clip).vary(0.1).near(4).far(200).priority(200)
# in a turn that draws
(speakers2, pen2) = speakers
	.begin(clock)
	.hear3(camera)
	.take(library, cues)
	.hold(library, 1, boom.loop(), Here)
	.finish(pen)
```

Decision: the cue type of the game says how each cue sounds (`sound : Cue -> Speakers.Say`), so the simulation holds no sound handle, and a rollback does not play a sound again.

A browser decodes Opus itself, with a fallback in wasm that the page fetches only when needed. A native app gets the decoder `libboink_opus` only when its assets have an Opus sound. So a game with little sound can be smaller with `Exact` files ([asset plugin](https://github.com/Karakatiza666/rocconstein/blob/master/plugins/assets/README.md#sounds)).

Limit: a browser plays sound only after a click or a key.

### 3.12 scene

Levels as constants: things with places and bodies, prefabs as functions, scripted actions (`Do`) and rigs.

```roc
Kind := [Start, Crate({ hp : U32 })].{
	encoder_for : _
	parser_for : _
}

yard : {} -> Level.Built(Kind)
yard = |_| Level.new({}).things([
	Thing.wall(12, 0.5, 12).at(0, -0.5, 0),
	Thing.spawn(Kind.Start).at(0, 1, -8),
	Thing.prop(Box({ hx: 0.5, hy: 0.5, hz: 0.5 })).is(Kind.Crate({ hp: 3 })).at(-7, 0.5, 0).copies(8, (2, 0, 0)),
]).build()
```

A rig is a tree of parts with hinges and slides, such as a door or a crane. `Rig.phase` moves the joints to the values that the game sets and drives the bodies of the parts.

```roc
Door : { open : F32 }

open : Game.Lens(Door, F32, b, c)
open = |s, b, f| {
	(a, c) = f(s.open, b)
	({ open: a }, c)
}

door : {} -> Rig.Built(Door)
door = |_| Rig.new({}).parts([
	Part.box(0.1, 1.2, 0.1).on(0, 1.2, 0).parts([
		Part.box(0.7, 1.2, 0.05).hinge(Y, open).limits(0, 1.9).speed(1.5).centre(0.8, 0, 0),
	]),
]).build()
```

Decisions:

- A level is a Roc value, so a mistake in a constant is a compile error, and a prefab is a function.
- A joint stops when a body is wedged between its part and something else, so a door does not crush a player. `crushes` turns this off.

Limits: the values of a rig are those of its state record, and the pose of a part follows its source order of joints. The README of `scene` has the rest.

### 3.13 save

A save file of named sections: stores with their ids, values, parts with their own form, and the state of a physics world.

```roc
# A function, because a list of sections is made where it is used.
sections : {} -> List(Save.Section(W))
sections = |_| [
	Save.store("rocks", 1024, rocks),
	Save.value("score", score),
]

round : Game.State(W, {}, {}, [Nothing]), Game.State(W, {}, {}, [Nothing]) -> Try(Game.State(W, {}, {}, [Nothing]), Save.Error)
round = |old, fresh| {
	bytes = Save.write_game(sections({}), old)
	Save.read_game(sections({}), fresh, bytes)
}
```

Decisions:

- Sections with names, so an old file loads after a game adds a section or an optional field.
- The values are MessagePack ([roc-msgpack](https://github.com/Karakatiza666/roc-msgpack)), with a checksum, and every length and id is checked.
- A load stops the cues of the old game, so no sound of the old world goes on.

Limits: the reader checks no value of the game's own types. A save of 10,000 entities takes longer than a frame: use the writer of `Save.start_game`.

### 3.14 stream

A world in cells. `Zone` says which cells the simulation needs, and is part of the simulation. `Cells` keeps the bytes of cells, filled by workers or by files. `Land` reads the index of a large world in files.

```roc
zone = Zone.new({ edge: 32, radius: 64, keep: 16, delay: 12, per_step: 4, window: 16 })
cells = Cells.new({ dims: Flat, edge: 32, radii: [96, 192, 384], keep: 1, capacity: 512, in_flight: 8, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All })
# the maker of the cells, inline or in a worker service
lane = Lane.new(Terrain.scratch, Terrain.tile({ edge: 32, height, material }))
```

Decisions:

- A late cell holds the game. It never changes a result, so lockstep and replays stay right with slow loads.
- A cell takes effect `delay` steps after a player comes near, so peers agree on the step and the load has time.
- A maker is a pure function of its job, so every peer makes the same land.

A source of cells is workers that run the maker (`Kit.workers`) or a land baked from height pictures (`Kit.land`). The game code is the same for both.

Limits: the zone is flat (2D), and `capacity` must cover the radii.

### 3.15 terrain

Land of a streamed world: height tiles at levels of detail with joined borders, one draw for all tiles, colliders for the live cells (`Ground`) and `height_at`.

```roc
# `conf` has the edge of a cell, the number of slots and the materials
maker = Terrain.tile({ edge: conf.edge, height, material })
kit = Terrain.kit(config, conf)
```

Decision: the picture, the collider and `height_at` read the same heights, so a character stands where the picture shows the ground.

A land from files has heights at 1/32 of the spacing by default, in packs of cells with all levels of detail, about 224 KB a square kilometre in the test world. The heights decoder is a file of its own on the web (4.5 KB with Brotli). `Show.height_at` gives the height where the ground is loaded, and says when it is not loaded or outside the world.

Limit: heights only, so no caves or overhangs. Levels change with no blend.

### 3.16 gpu and gpu-prims

`gpu` has GPU streams, compute graphs that become a command list, their checks, answers through `Late`, and a CPU executor of every graph. `Gfx` describes render objects as data. `Gen` writes WGSL kernels from Roc functions at package build time.

`gpu-prims` has reduce, exclusive sum, compaction, a uniform grid, sorts and a linear BVH (`Lbvh`), each with a WGSL kernel and a Roc twin.

```roc
# the CPU form of the ray query of `Lbvh`
hit = Lbvh.ray_of(boxes, { origin: (0, 10, 0), dir: (0, -1, 0), tmax: 100 })
```

Decision: every kernel has a Roc function with the same result, so tests run the effects with no GPU, and CI compares both.

Limits: GPU results have the same bits on one adapter and driver at most. `Gen` makes kernels with one result for each item.

### 3.17 particles, cloth, fluid, crowd, cull

Large populations on the GPU. Each package has a config, a compute graph, a CPU form and a draw on a stage.

```roc
# `on_cpu` runs the same compute graph on the CPU, for tests
water = Sph.on_cpu(Sph.config(4096))
flag = Cloth.on_cpu(Cloth.config(32, 20))
sparks = Particles.on_cpu(Particles.config(4096, [Particles.style]))
```

`crowd` plans flow fields and steering:

```roc
# the streams and the compute graph of a crowd that follows flow fields
planned = Steer.plan(spec)
```

`cull` gives an index list and the arguments of an indirect draw for each level of detail:

```roc
seen = Cull.view_of(camera, aspect, { count: 1000, lod1: 30, lod2: 70, meshes })
```

| Package | Contents | Main limit |
| --- | --- | --- |
| `particles` | a ring of slots, forces, walls, contacts, mirrors of gameplay bodies | cosmetic: the game reads nothing back |
| `cloth` | XPBD cloth with pins, wind and colliders | 128 by 128 vertices, no contact of cloth with itself |
| `fluid` | particle fluid (`Sph`) and a 2D grid fluid with dye (`Smoke`, `Dye`) | a box of walls |
| `crowd` | flow fields to 4 goal sets and steering | 8,192 agents |
| `cull` | frustum culling and levels of detail | no occlusion test |

Decision: CPU stores are lists of records, and large populations live in GPU streams. There are no struct-of-arrays stores for entities.

### 3.18 debug

A panel of a running game: allocations by phase, probes, knobs and groups.

```roc
tools : {} -> Debug.Spec(W)
tools = |_| {
	probes: [Debug.entities("rocks", |w| w.rocks), Debug.number("wave", |w| w.wave.to_f32())],
	knobs: [Debug.knob(Setting.new("gravity", 0, 20), gravity)],
	groups: ["colliders"],
}
```

Decision: the panel names the phase that allocates, because an allocation in a turn is the usual sign of a copy.

Limit: the counters come from the frame reports of the host.

### 3.19 lint

The package `lint` reads the source and reports the forms that copy the lists of a game, and two forms that give a wrong game with no message. It has no effects. The plugin `plugins/lint` (release artifact `plugin-lint`) gives its findings as warnings of `boink check`, `boink dev` and `boink build`:

```roc
build = Build.{ plugins: [BoinkPlugin.use(Lint.plugin, {})] }
```

The README of `lint` lists the rules. A comment `# lint: ok, <why>` removes a finding.

## 4. The connection to Boink

### 4.1 rocco

`packages/rocco` of roc-boink (release artifact `rocco`) imports both Boink `core` and the engine packages, so no engine package has to. `Kit` runs a game from one spec. This is `examples/dots` of rocconstein, whose `Dots.spec` adds the field `told` to the record below:

```roc
untold : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
untold = {
	canvas: "dots",
	picture: { ..Stage.flat, clear: { r: 0.063, g: 0.055, b: 0.11, a: 1 } },
	keys,
	game,
	start: |_| Dots.start(Title, 1, English),
	show,
	packs: Kit.packs([Art.pack]),
	words: Words.book,
	text_of: Words.english,
	sounds: Speakers.take,
	rumble: Rumble.take,
	control,
	menu: |out, acts| Menu.write(out, acts, menu_moves),
}
```

```roc
Model : { kit : Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue) }

kit : Lens(Model, Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue))
kit = Lens.new(|m| m.kit, |m, f| { kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Dots.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| {
	ctx.latest!("words", |io| translate!(io, English))
	{ kit: Kit.start!(ctx, Dots.spec, kit) }
}
```

| Module | Content |
| --- | --- |
| `Kit` | the loop, the turn and the load task of a game |
| `Show` | what a frame shows and sounds like |
| `Held` | a value that a turn changes in place |
| `RoccoFrame`, `RoccoInput`, `RoccoGpu` | the frame loop, the actions, and the device and GPU objects |
| `RoccoAssets`, `RoccoLand`, `RoccoText`, `RoccoSound`, `RoccoWorker` | loads of packs and land, texts, the sound clock and the physics service |

Decisions:

- The optional parts of `Kit` are fields of the spec that hold code, such as `models: Kit.draw_models`. A game without the field has no byte of the part. A `from` with a tag union, or a `match` on a flag, would keep the code of both branches.
- A player can change keys (`Kit.rebind`), and `RoccoWorker.close!` frees a physics service.
- `Held` keeps the large parts in a list of one item. A turn changes them there and does not copy them into the new model. The other form that Roc has, `Box`, allocates.
- Name `Kit.loop` in a constant. A turn that names the spec makes its lists again.

The start of a game:

- `Kit` loads models, texts, audio and packs side by side, up to 4 packs at once. In the measured loads the requests that waited for each other took most of the time.
- A web page of a game preloads its add-ons and `packs.index`, and the pack decoder starts when the index opens.
- A large level of a texture that fails to load leaves the small one. The kit tries it again, and `Kit.fault` says why until a try succeeds.
- The large levels come in the order of the priority of their packs. The kit does not know which texture is near or large on the screen.

The [README of `rocco`](../../packages/rocco/README.md) has each field and method.

### 4.2 What Boink gives a game

| Core API | Use |
| --- | --- |
| `Frame` | the loop: `Frame.Input` with time, controls, mail and reports; `Frame.Out` with commands, ports and changed bits. `Frame.tell!` sends a text from the page to the loop |
| `GpuDevice`, `Gpu`, `Render` | the device, compute and draws |
| `Controls` | keys, mouse, gamepads, touches, wheel and virtual buttons (`data-control`) |
| `Audio` | a mixer on a port, with decoders |
| `Asset` | files of the app, read and decoded in parts into buffers and textures |
| `Saves` | named files of the player's data |
| `TextRaster` | glyphs as distance fields |
| `Worker` | jobs and services, with forks for large steps |
| `Tape` | a record of the frame loop, to play again |

Decision: an app that does not use an API carries no code of its host part. The web loads add-on files for devices, assets, text, audio and saves only when the wasm uses them.

### 4.3 Hosts

| Host | GPU | Games | Not possible on this host |
| --- | --- | --- | --- |
| Web | WebGPU | run, record and replay tapes | a browser with no WebGPU gives `Unsupported` |
| Blitz (Linux, macOS, Windows) | the device of the window | run, replay tapes | recording a tape, picked files (an upload request of a file fails), changed assets in `boink dev` |
| DVUI (Linux, macOS, Windows) | a window app of `boink build` or `boink dev`, or a `--headless` tool | run, replay tapes | recording a tape, `TextRaster` on macOS and Windows |
| macOS | Metal, with `libboink_gpu` | run, replay tapes | recording a tape, changed assets in `boink dev` |
| iOS | Metal, linked into the app | run, replay tapes | recording a tape, the rotation sensor, hover, the wheel, pointer lock, key labels, focus moves to text fields and pickers, `boink dev --host=ios` passes no assets |
| Android | Vulkan, linked into the app | run, replay tapes | recording a tape, `boink dev` passes no assets to `apk.sh` |

| Host | Verified on | Not verified |
| --- | --- | --- |
| Web | Chromium with SwiftShader and with an AMD GPU, Chrome on a Pixel 8 Pro. Opus sounds in Chromium, Firefox and WebKit | Safari, Firefox for Android, a real gamepad, sound by ear |
| Blitz | Linux with no window, on SwiftShader | a window on a screen, macOS, Windows, a real gamepad, sound by ear |
| DVUI | Linux under Xvfb and with no window, the device sound measured | a window on a real screen, macOS and Windows as game hosts, a real gamepad or touch screen, sound by ear |
| macOS | macOS 15 and 26 in virtual machines of CI, with `dots` and `cove` | a real GPU, more than 60 frames a second, a real gamepad, pointer lock in a game, sound by ear |
| iOS | the simulator of CI, with a test game | any iPhone: fingers, gamepads, haptics, keyboard, 120 Hz, a phone call, memory limits, indirect draws. `dots` and `cove` have not run |
| Android | a Pixel 8 Pro with `dots` and `cove`, at 60 and 120 frames a second | a phone call, split screen, the screen lock, a gamepad, other devices, sound by ear |

A host with a GPU thread (macOS, iOS, Android) skips a refresh while two command lists wait, so that a slow GPU does not add input lag. macOS, iOS and Android report the fact `touch-first` or `pointer-lock` to core `Facts`, and a game on a phone starts with touch controls.

The GPU, media, pack, audio and Opus code are separate libraries (`libboink_gpu`, `libboink_media`, `libboink_packs`, `libboink_audio`, `libboink_opus`). An app gets only the libraries that it uses.

### 4.4 Level files and editors

The package `rocl` of roc-boink reads a `.rocl` file of a level and makes its Roc module. The plugin `plugins/rocl` does this in a build.

```roc
doc = Doc.read(source)
out = Lower.module(doc, { module: "Yard", ref: "scene.Ref" })
problems = doc.errors()
```

The reader is a pure package, so an editor can use it: an edit reads only the items that it can change.

DVUI has `<code_editor>` (`Dvui.code_editor`) for source text, with line numbers, coloured spans, marks with a message, a selection and indentation ([TEMPLATES](../dvui/TEMPLATES.md#a-code-editor)). The host sends each change to the app as an `Editor.Edit`, and the app keeps the text and the undo steps (`Editor.History` with `push`, `undo`, `redo` and `pause`).

Decisions:

- An event sends the edit and not the text, so a key in a text of 50 KB costs 0.5 ms and 6 bytes to the app (2026-12-29, safe build, loaded machine). A `text_area` sends the whole text.
- Undo is in the app, so the app decides what one step is, and it can refuse an edit.
- An app without the field `editor` has no editor code. boink adds the field when a template has the element.

Limits: no line wrap, one caret, no folding, no search, no emoji in its font, and no `<code_editor>` for HTML targets, where `<textarea wrap="off">` with `Editor.change` serves. No test used a real input method in a window.

A change in a level shows in the running game. The package `live` of roc-boink has `Live.level`, and the field `keep` of `App` with `Kit.keep` lets a game go on over a build. In `boink dev` on the web a changed value in a `.rocl` file needs no build: the running game takes the new rows (0.13 to 0.56 s from the save, 2026-12-30, headless). A thing whose row changed starts again, and the others keep their state. A change of code or of a type, and each change on the desktop, needs a build. A release build holds no code for this.

The program `rocl` (`programs/rocl`) has `check`, `tree`, `diff`, `fmt` and `eval` for level files. It is a Roc app that `roc install` builds from its release bundle.

The IDE is a DVUI app in the folder `ide/` of rocconstein: files, a code editor, an outline, problems, one history over all files, the world of a level with handles, an inspector and a preview of assets. The [README](https://github.com/Karakatiza666/rocconstein/blob/master/ide/README.md) has its rules. It was tried with no window only, on Linux.

## 5. How violations are found

| Check | Where | What it shows |
| --- | --- | --- |
| Frame counters | check builds of the web host and the DVUI spec host | allocations, bytes, the largest request |
| `FrameStats` report | `Frame.Input.reports` in the same hosts, and the panel of `debug` | the counts of the last turn |
| Spec steps `(host expect frame-stats NAME max N)` | specs of any Boink app | a game fails its own test when a turn allocates more |
| `tests/copies` | rocconstein and roc-boink (`SUITE=kit`) | after the warm-up, no allocation besides the model box, with two entity counts |
| `lint` | rocconstein, and each app with the plugin | forms in the source that copy |
| Browser checks of the examples | rocconstein | pictures, sounds, inputs and allocations of the games |
| `tests/determinism` | rocconstein | the same state hashes on x64 and wasm32 |

A build with `--opt=dev` also allocates for closures. The dev counts have no limit.

## 6. Decisions about the whole engine

| Question | Decision |
| --- | --- |
| Do packages import the host? | No. The adapter `rocco` does, so the packages can serve another host |
| Does the engine need a changed compiler? | No. Kernels from Roc are generated when a package is built, and their output is committed |
| Does a phase get the whole world record? | Yes, through `World`. The frame counters show a kept copy |
| Is one changed bit for each store enough? | Yes. A finer bit would need a report from each phase, which the engine cannot check |
| Where do authoring and asset bundling belong? | In build plugins: `plugins/assets` of rocconstein and `plugins/rocl` of roc-boink |

## 7. Measured numbers

All times are from 2026. Numbers from a loaded or shared machine are marked.

### Allocations and bytes

| What | Result | Date and machine |
| --- | --- | --- |
| Allocations in a turn of `Kit.loop` | 1, the new model, at 1,000 and 10,000 entities (`SUITE=kit`) | 2026-12-29, x64 and wasm32 |
| A turn that names the spec (`Kit.turn`) | 3 more | the same |
| `trek` turn, step | 2 allocations and 1,232 bytes, 0 in a step | 2026-12-29, AMD GPU |
| `town` with 200 names | 4 allocations, 1 with `Show.labels` | 2026-12-29, AMD GPU |

Bytes of a turn, wasm32 check host, AMD GPU, 2026-12-29:

| Example | Bytes | Example | Bytes |
| --- | --- | --- | --- |
| `rocks` | 760 | `prophunt` | 4,824 |
| `pile` | 2,968 | `prophunt3d` | 5,656 |
| `sparks` | 1,032 | `solid` | 976 |

### Frame times

| Where | Result | Date and machine |
| --- | --- | --- |
| `trek`, walk of 2 km, 1304 x 734 | CPU turn 1.0 ms (95 %: 2.0), GPU 4.5 ms (95 %: 5.7), of this shadows 2.1 and main pass 1.8, 59 frames a second. 12 of 25,286 frames took more than 33.4 ms | 2026-12-29, Linux, AMD RDNA 3 integrated GPU, Mesa RADV, Chromium, load about 50 |
| `dots`, 300 turns | 59.4 frames a second, 16.7 ms median between turns, 95 % 16.9, longest 50.3; main thread 0.3 ms median, 3.4 longest | 2026-12-29, macOS 15 virtual machine (Apple Paravirtual GPU), arm64 |
| `cove` | 60.0 frames a second, 16.7 ms median, 95 % 17.6, longest 20.1; main thread 0.5 ms median, 4.6 longest | the same |
| `dots`, `cove` at 60 Hz, 15 s | 59.9 and 59.8 frames a second, 99 % 16.97 ms, one frame of 33 ms in `cove` | 2026-12-29, Pixel 8 Pro, Android 16 |
| the same at 120 Hz, 12 s | 119.8 frames a second, 99 % 8.59 and 8.72 ms. Queued to shown, median 35 to 41 ms | the same |
| `cove` with packs, ready | 0.52 s over USB, 1.63 s at 10 Mbit/s and 40 ms | 2026-12-29, Pixel 8 Pro |
| `cove` with packs, ready | 0.30 to 0.32 s, 1.36 s at 10 Mbit/s | 2026-12-29, Linux, AMD GPU, headless |

Two goals are open: no frame over 25 ms on the phone, and no frame over 33 ms in the walk of `trek`.

GPU time of one frame of the examples (release host, median, 2026-12-28, load 60 to 90): `cloth` 5.9 ms, `fluid` 18.3, `cull` 7.2, `crowd` 6.3 to 14.1, `smoke` 5.3. The CPU turn takes 0.1 to 0.3 ms.

The counts that fit 2 ms of GPU compute a step are in the [README of rocconstein](https://github.com/Karakatiza666/rocconstein#measured-capacity).

### Draws

| Scene | Draws |
| --- | --- |
| `solid` | 7 and 2 |
| `prophunt3d`, start view | 10 |
| `trek` terrain | 1 for the tiles and 1 for each shadow cascade |

### Sizes

| What | Size | Date |
| --- | --- | --- |
| 2D test game on `Kit`, `--opt=size` | 456 KB of wasm (188 KB gzip), 562 KB (230 KB) with packs | 2026-12-29 |
| `trek` | 2.1 MB of wasm, 750 KB gzip | 2026-12-29 |
| Packs of `cove`: textures | 79,192 bytes (208,200 as PNG) | 2026-12-28 |
| Packs of `cove`: meshes and animations | 22,948 bytes (117,316 with no codec) | 2026-12-28 |
| Land | 250 to 520 KB a square kilometre at level 0, real terrain at 1 m and 3 cm | 2026-12-29 |
| `dots`, `cove` for macOS arm64 | 2,684 KB and 36 KB of assets, 4,008 KB and 128 KB. Memory 87 and 120 MB | 2026-12-30 |
| Sounds of `dots` and `cove` in packs | 25,864 and 19,175 bytes (233,050 and 174,984 as WAV) | 2026-12-29 |
| `dots`, `cove` APK | 12.2 MB and 13.6 MB. Cold start median 170 and 153 ms. Memory about 225 and 300 MB | 2026-12-29, Pixel 8 Pro |
| Save of 10,000 entities | write 13 ms, read 15 ms | 2026-12-28, wasm32 in Node |

## 8. Not built

| Part | State |
| --- | --- |
| Play mode of the IDE, and a change in the running game before the save | the design is `rocconstein-author-design.md` |
| A network transport for lockstep and server modes | the simulation supports them, and the game sends the inputs itself |
| Occlusion culling | `cull` tests the frustum and the distance only |
| Contact of cloth with itself | none |
| Motion of the root of a clip | the game moves the entity |
| `Hull` geometry in the CPU world | `phys-cpu` refuses it |
| Recording of tapes on native hosts | only the web records |
| Buffers of an asset library that grow | the sizes come from its config |
| A blend between levels of terrain | levels change at once |
