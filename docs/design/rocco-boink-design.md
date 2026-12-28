# rocconstein: the design of the game engine on Boink

[rocconstein](https://github.com/Karakatiza666/rocconstein) is a game engine for Roc, made of pure Roc packages. Boink is a host that runs it. This document describes the design of the engine and its connection to Boink, as built on 2026-12-28 (rocconstein `b3185f3`, which is 0.1.0 plus later changes). Section 10 lists the parts that are not built.

Related documents:

- `gpu-game-design.md`: the frame loop, the command list and the render API of Boink.
- `gpu-worker-design.md`: the GPU and worker APIs of Boink.
- `rocconstein-author-design.md`: the design of the `.rocl` format and the IDE, which are not built.

## 1. Overview

- The packages import no host. They write GPU commands as bytes and ask for host values through `where` clauses and record shapes.
- User code writes functions for one entity (`e, Ctx -> e`) and a `react` function that runs once per fixed step. The engine applies the functions in place.
- The engine owns the entity lists, the interpolation buffers, the command list and the bits of the changed labels. Opaque types hide them from user code.
- A frame in steady state allocates only the box of the model. A test checks this on x64 and wasm32 (section 8).
- Physics runs on the main thread, in a worker or on the GPU behind one API (section 5).

| Term | Meaning |
| --- | --- |
| user code | the game: entity types, their functions, `react`, the spec and the templates |
| store | `Store(e)`: an engine-owned list of entities of one type, with its side buffers |
| system | a function for one entity that the engine applies to every item of one store |
| spec | `Game.Spec(w, i)`: the stores, systems, HUD numbers and `react` of a game, as a constant |
| world record `w` | the user's record of stores and scalars |
| step, frame | a simulation step of fixed length, and one call of the frame loop |

## 2. Packages

### 2.1 In the rocconstein repository

| Package | Contents |
| --- | --- |
| `core` | `Store`, `Game` (the fixed-step loop), `Late` (when a step reads an answer that arrives later) |
| `math` | vectors, quaternions, poses, matrices, a camera, a frustum, std140 packers, and trigonometry with the same bits on every target |
| `draw` | `Pen` (the command encoder), `Draw` (sprite batches), `Sprites` (the sprite pipeline), `Solid` (lit 3D meshes), `Field` (a buffer of cells drawn as an image) |
| `input` | `Source` (bindings), `Mapper` (evaluation), `Actions` (what a step reads), `Rebind` |
| `game` | `Loop` and `Link` (the frame order with physics), `Mirror` (bodies copied into another world), `Replay` |
| `phys`, `phys-cpu`, `phys-worker`, `phys-gpu`, `phys-auto`, `phys-conformance` | physics (section 5) |
| `gpu`, `gpu-prims` | compute graphs with a CPU executor, sort, scan, compaction, grid and linear BVH |
| `particles`, `cloth`, `fluid`, `crowd`, `cull` | effects, crowds and culling on the GPU |

### 2.2 In the roc-boink repository

The package `packages/rocco` (release artifact `rocco`) connects the engine to Boink. It imports both Boink `core` and the engine packages, so no engine package has to.

| Module | Contents |
| --- | --- |
| `RoccoFrame` | the `Frame.Spec` of a loop, the labels of a game, and the output of a turn |
| `RoccoGpu` | the device and the canvas, the GPU objects of `Solid` and `Sprites`, resizes and load errors |
| `RoccoInput` | `Mapper.eval` on the controls of a frame |
| `RoccoWorker` | the physics service in a Boink worker |

### 2.3 Relation to rocco-engine

`math` has the record shapes of `linalg` from [rocco-engine](https://github.com/Pixelsprout/rocco-engine), so values pass between the two without conversion. `phys` holds a port of code from its `collide`. Characters in `phys-cpu` cover the role of its `controller`. The UPL-1.0 notice of rocco stays in `NOTICE` and in the files copied into `math`.

## 3. Ownership and the frame

### 3.1 Who owns what

| Value | Lives in | Who writes it |
| --- | --- | --- |
| `Game.State(w, i)`, which is `{ user : w, engine }` | the model | `Game.step` |
| entity lists, start poses and id tables | each `Store(e)` in `w` | the engine |
| the clock, the step count, the kept input, the last HUD numbers and the changed bits | the opaque `engine` | the engine |
| the command list | `Draw` or `Solid`, beside the game state in the model | draw functions, through `Pen` methods |
| the state of the actions | `Mapper(a)`, beside the game state in the model | `Mapper.eval`, once per frame |
| contexts and bindings | the model | the game, when it switches a context or rebinds |
| physics worlds | `Sim(b)` in `w` | the physics hooks of the game |
| GPU objects | handle ids in the model | load tasks |

A buffer stays unique across frames because one opaque value holds it, and each method takes that value and returns it. `Game.State` is a structural record, so a template can read `game.user.wave`.

### 3.2 One frame

1. The app reads the actions of the frame with `RoccoInput.eval`. The result has one value for the first step and one for the later steps.
2. `Game.step` adds the elapsed time and computes the number of fixed steps, up to `max_steps`. It drops whole steps above this limit.
3. Each fixed step runs in this order:
   1. Each store keeps the pose of every entity as its start pose.
   2. The hook `before` runs. With physics, it reads the new results and calls `react_contacts` for each event.
   3. The systems run in the order of the spec.
   4. `react` runs once.
   5. The hook `after` runs. With physics, it sends the inputs of the next physics step.
   6. Each store removes its dead entities.
4. The app draws each store with `batch`, at the pose between the last two steps.
5. `RoccoFrame.out` returns the commands and the bits of the changed labels.

`Game.step_with` takes the hooks. `Loop.advance` of `game` supplies them for physics. The hook `ready` can hold a step until a physics result arrives.

### 3.3 Entities

An entity type is a nominal type with methods. The engine asks for them with `where` clauses:

```roc
e.pose : e -> Store.Pose                  # 2D, or `pose3 : e -> Store.Pose3` in 3D
e.alive : e -> Bool                       # False: the engine removes the entity after the step
e.draw : e, Pen, Store.Pose -> Pen        # for `Draw.batch`
e.look : e -> Solid.Look                  # for `Solid.batch`
e.body : e -> Phys.Body                   # for `Link.follow`, which copies poses from physics
e.follow : e, Phys.Pose -> e
```

A store keeps its items in a dense list. `Store.Id` holds a slot and a generation, so it stays valid while items move. `Store.get` answers `Gone` after the entity is removed. Removal swaps the last item into the free place, so the dense order changes.

### 3.4 Example

From `examples/rocks`, where 10,000 rocks and about 1,000 shots draw in two instanced draws:

```roc
Rock := { x : F32, y : F32, vx : F32, vy : F32, angle : F32, spin : F32, life : F32 }.{
	pose : Rock -> Store.Pose
	pose = |r| { x: r.x, y: r.y, angle: r.angle }

	alive : Rock -> Bool
	alive = |r| r.life > 0

	step : Rock, Game.Ctx(Actions(Act)) -> Rock
	step = |r, c| { ..r, x: wrap(r.x + r.vx * c.dt, field_w), y: wrap(r.y + r.vy * c.dt, field_h), angle: r.angle + r.spin * c.dt, life: r.life - c.dt }

	draw : Rock, Pen, Store.Pose -> Pen
	draw = |_r, pen, at| pen.sprite(rock_sprite, at)
}

spec : Game.Spec(W, Actions(Act))
spec = {
	step_ns: 8333333,
	max_steps: 4,
	stores: [Game.store("rocks", rocks), Game.store("shots", shots)],
	systems: [Game.system(rocks, Rock.step), Game.system(shots, Shot.step)],
	huds: [Game.hud("wave", |w| w.wave)],
	react,
	merge: Actions.merge,
}
```

`rocks` and `shots` are lenses on `W`: `{ get: |w| w.rocks, over: |w, f| { ..w, rocks: f(w.rocks) } }`.

## 4. API rules

The rules keep buffers unique and frames free of allocations. The number of a rule is stable, because the tests of rocconstein refer to it.

| Rule | How the API applies it | What catches a violation |
| --- | --- | --- |
| P1. Engine state is opaque | `Store`, `Pen`, `Draw`, `Solid`, `Actions` and `Mapper` hide their fields | type checker |
| P2. A system is a function for one entity | `Game.system(lens, f)`. The engine updates each item in place | type checker |
| P3. Entities are removed by `alive` and added through a lens | `Game.spawn(w, lens, e)`. `w.rocks.spawn(e)` on a `w` that is used again copies the store | type checker for removal, frame counters for the copy |
| P4. Drawing appends to the engine's command list | `Draw.batch` opens one buffer write, calls `draw` per entity, then writes the final length in place | type checker |
| P5. Engine methods of `Pen` need a `Key` | `Key` is in a module that `draw` does not expose. The engine methods of `Store` have no key, so user code can call them | type checker (`tests/p5`) |
| P6. The engine computes the changed labels | A store's bit is set after each frame that ran a step while the store had items, and when its count changes. A HUD number is a `U64` that the engine compares with its last value | type checker |
| P7. The engine owns the interpolation buffers | Start poses are kept once per step, before the first system | type checker |
| P8. Physics results arrive in a later step | A step reads the result of 1 or 2 steps before (section 5) | type checker |
| P9. Physics events reach `react_contacts` and `react_fx` one at a time | The buffers of the events are kept from frame to frame | type checker |
| P10. A frame builds no `Str` | HUD text is in the templates | frame counters |
| P11. Sprites, meshes and GPU objects are integers or tags | `Pen.sprite_of({ cell, size })`, `Solid.Mesh`, handle ids | type checker |
| P12. Buffers are made at run time | `Store.with_capacity`, `Draw.new` and `Mapper.new` run in `init!` or a load task. The first write to a top-level constant copies it | documentation |
| P13. A key press reaches one fixed step | `first` goes to the first step of a frame. `merge` keeps it over a frame that runs no step | type checker |
| P14. Escape hatches start with `dangerous_` | `Store.dangerous_with_items` for 2D stores, and `Pen.dangerous_record` | name |
| P15. An action has a fixed index | `a.index : a -> U64`, below 64. An index below 8 also holds a 2D value | type checker. An index of 64 or above never fires |
| P16. The state of the actions has a fixed size | `Actions` holds scalars only. A context is switched with its field `on` | type checker for the state, frame counters for a list built per step |
| P17. Systems read actions and no raw keys | `Ctx.input` holds `Actions(a)` | convention, because the type of `input` is a parameter of the game |

Types cannot prevent these mistakes: a kept copy of `w`, a store captured in a closure, or a `Str` or list built in a system. The frame counters show them (section 8).

Two forms copy a store without a type error. `examples/rocks` documents both:

- A branch that returns its input can keep that input alive. Pass the count 0 to a helper function, and do not skip the call with `if`.
- A `while` loop over a `var` of the whole world record can keep the old record alive. Use recursion.

## 5. Physics

`Sim(b)` of `phys` is one API for all backends. The backend is a type parameter, so a game changes it in one place.

| Backend | Where it runs | Determinism |
| --- | --- | --- |
| `Inline` of `phys-cpu` | main thread | the same bits on x86_64, aarch64 and wasm32 |
| `Port` of `phys-worker` | a worker. Large steps can run in parts on the host's pool | the same bits as `Inline` |
| `GpuBack` of `phys-gpu` | GPU compute | the same bits on one adapter and driver at most |
| `Auto` of `phys-auto` | chosen at run time by the size of the world and the abilities of the host | that of the chosen backend |

- **Latency.** `Fixed(1)`, `Fixed(2)` or `WhenReady({ max })`. A late result of a gameplay world holds the step. A cosmetic world never holds a step.
- **Input.** `add`, `remove` and `drive`, with the drives `Push`, `Kick`, `Aim`, `Move` and `Place`.
- **Output.** Poses, velocities, contact events, and answers to rays and overlaps. `ray_at` answers at once from a view that the main thread keeps.
- **Network play.** Worlds can run in lockstep, on an authoritative server, or predicted with corrections. State hashes and snapshots support these modes. `Phys.admit` refuses a world that its backend cannot run, e.g. lockstep gameplay on the GPU.
- **Conformance.** `phys-conformance` runs the same scenes on every backend.

The limits of each backend are in the README of its package.

## 6. Drawing

`Draw` draws sprites from an atlas, with one instanced draw per store. `Solid` draws lit 3D meshes with a depth texture, one directional light and ambient light. It also draws from GPU buffers (particles, cloth, culled instances), draws debug lines, and puts a 2D `Draw` over the 3D pass.

- Sprites of one batch draw in dense order. A game that needs another order sorts the items with `dangerous_with_items`. `Solid` uses the depth test.
- `Solid` has five built-in meshes: cube, sphere, capsule, plane and cylinder.
- Menus and HUD text are Boink templates over the canvas. The engine draws no UI.
- Rendering works on the web, Blitz and DVUI. `Render.pipeline!` answers `Unsupported` on macOS, Android and iOS.

GPU kernels are WGSL files. Each kernel has a Roc function that computes the same result. The CPU executor of `gpu` runs these functions, and CI compares both.

## 7. Input

`Mapper.eval` changes the controls of a frame into actions, in the style of Unreal's Enhanced Input. It accepts any controls value with the methods of its `where` clause, and Boink's `Controls` has them.

| Part | Values |
| --- | --- |
| source | `Key`, `Button`, `MouseDelta`, `Unbound` |
| modifier | `DeadZone`, `Negate`, `Swizzle`, `Scale`, `Curve` |
| trigger | `Down`, `Pressed`, `Released`, `Hold(ns)`, `Tap(ns)`, `Chord(index)` |
| context | a name, a priority, `on`, and a list of bindings. A higher context takes its sources from the lower ones, except for `Chord` bindings |

The value of an action is the sum of its bindings after their modifiers.

A rebinding form is a normal Boink view. It calls `Mapper.listen`, reads `Mapper.heard`, shows `Rebind.conflicts` and writes `Rebind.rebind`. `Rebind.to_text` and `Rebind.from_text` convert the bindings to and from text for storage. `Source.label` gives the US name of a key.

## 8. How violations are found

| Check | Where | What it shows |
| --- | --- | --- |
| Frame counters | check builds of the web host and the DVUI spec host | allocations, bytes, the largest request, and a moved or shared command list |
| `FrameStats` report | `Frame.Input.reports` in the same hosts | the counts of the last turn, for the game itself |
| Spec steps `(host expect frame-stats NAME max N)` | specs of any Boink app | a game can fail its own test when a frame allocates more |
| `tests/copies` | rocconstein CI, x64 and wasm32 | after the warm-up, no allocation besides the model box, for every case and two entity counts |
| Browser checks of the examples | rocconstein CI | `b0` runs `examples/rocks` for 2,000 frames without input (10,000 by default outside CI), and a deliberate copy of a store shows in the counters |
| `tests/determinism` | rocconstein CI | the same state hashes on x64 and wasm32 |

A build with `--opt=dev` also allocates for closures. The dev counts are logged and have no limit.

## 9. Decisions

| Question | Decision |
| --- | --- |
| Does `input` import Boink `core`? | No. It uses a `where` clause, and the adapter supplies the value |
| Is one changed bit per store enough? | Yes. A finer bit needs a report from each system, which the engine cannot check |
| Does `react` get the whole world record? | Yes. The frame counters show a kept copy |
| Are there struct-of-arrays stores on the CPU? | No. Large populations live in GPU streams of `gpu` |
| Do systems take reified `Code` values? | No. The engine works with the upstream Roc compiler |
| Where do authoring and asset bundling belong? | In a build plugin of roc-boink |

## 10. Not built

| Part | State | Plan |
| --- | --- | --- |
| Sound | `sound` holds only a README. Boink has no `core.Audio` | speakers paired with entities by id, and gain and pan from a listener |
| Asset packs | `assets` holds only a README. Boink has no `core.Asset`. Load tasks can make textures from raw bytes | one load task per pack, with handles for sprites, sounds, fonts and meshes |
| Meshes from files | `Solid.batch` draws only the built-in meshes | an importer in the build plugin |
| Text in the game picture | templates over the canvas show text | runs of glyphs and a number drawn without a `Str` |
| Touch, gamepad and wheel input | no source for them in `input`, and none in Boink's `Controls` | sticks, buttons and gestures on screen regions, up to 4 gamepads |
| Key labels of the user's layout, and button glyphs per gamepad family | `Source.label` gives US names only | a host call for the labels, and glyph tables in `input` |
| Events of entities | physics events reach `react_contacts`. Other events need a scan of the store in `react` | a method `event` per entity, and a fold over the events |
| Build-time checks of systems | `lint` holds only a README | a check that refuses lists, `Str` and closures in a system. It needs the reify compiler |
| GPU systems from Roc source | kernels are written in WGSL by hand | a translation of systems over scalar fields |
| Authoring | `plugins/rocco` holds only a README | `rocconstein-author-design.md` |
| Streaming of world chunks | none | none |
| Debug tools | the engine has no overlay for `FrameStats`, no search for the system that allocates, and no count of `dangerous_` calls | none |
| A list of entities in a template | `Store` has no method that returns its items for a view. A view can use `Store.fold_poses`. No test covers this use | a method for views only |
