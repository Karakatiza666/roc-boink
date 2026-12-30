# Games on Boink platforms: a frame loop, `Render`, controls, assets and audio

Stage 2 of `gpu-worker-design.md` (the "worker document"). Date: 2026-12-22. Status: proposal, nothing built, nothing measured.
Code paths without a prefix are in the roc-boink checkout `roc-boink-skip` (read only, not run). `~cargo/` means `~/.cargo/registry/src/index.crates.io-*/`.

## TL;DR

- Boink is the right home for games that need a real UI (menus, HUD, settings, forms) on web, desktop and Android from one source. roc-ray stays the better choice today for a desktop-only 2D game that wants raylib's ready-made drawing.
- State: the game state is one field of the one model, reached by a lens, as Boink's component parts are. The host keeps the only reference. `roc_frame` (one new provided entry, once per vsync) takes the model box, updates the game part in place with `over`, and gives the box back. Templates read game fields directly, between frames, with no copy.
- Reactivity: the loop declares labels (paths under the game part). Each frame returns a `changed` mask over them. The host runs Boink's existing labeled refresh for those paths only, at a rate the app sets. No handler turn, no gates, no full UI cycle per frame.
- Rendering is a new `core` module `Render`, separate from `Gpu`. Both use the stage 1 `GpuDevice` handles. Each frame returns ONE little-endian command list (bytes): buffer writes, passes, draws, compute dispatches and audio commands. The host replays it.
- Stage 2 adds modules, kinds 132 to 136 and 143 to 147, `roc_frame`, the command list and the state design. It changes no stage 1 kind or signature.
- Pacing: vsync (Fifo), frame latency 1, fixed timestep with interpolation. Audio: a host mixer driven by commands. Physics: a pure Roc package. First spike: a spinning textured cube with a reactive HUD on the web.
- DVUI gets the game stage as Blitz does, on Linux, Windows and macOS. The DVUI GPU host `window-gpu` draws the UI through `wgpu-native` on the device of the shared `gpu.zig`, so the game draws into a texture of that device with no copy. The frame loop is paced by the window's present (section 2.5). Shaders stay WGSL on every platform. Adapter and backend selection: worker document 6.13.

## Stages

| Stage | Delivers | Status here |
| --- | --- | --- |
| 1, `worker` | `GpuDevice`, `Gpu`, `Worker`; kinds 120 to 131, 140 to 142 (DVUI in round 2, with D1, its renderer swap); `Storage` surfaces; the registry, status codes, owners and threading rule (worker document, section 6) | frozen; this document uses it as it is |
| 2, `game` (this document) | modules `Render`, `Frame`, `Controls`, `Asset`, `Audio`; kinds 132 to 136 (two of them `GpuDevice` functions that stage 1 already declares) and 143 to 147; `Target` surfaces; `roc_frame`; the command list; game state in the model with labeled frame writes | proposal |

What stage 2 still adds to stage 1 code is listed in section 3.3 (the same list as worker document 6.10).

## 1. Terms

| Term | Meaning here |
| --- | --- |
| UI cycle | Boink's event and model cycle: dispatch of a handler, the new model, the refresh of the holes that read the written paths, the ops to the view (`docs/BOINK_SIGNALS.md` 6.3) |
| frame loop | the host loop that calls `roc_frame` once per display refresh while the loop's target surface is mounted and the loop runs |
| world | the part of the model that the frame step owns, at the path `at` (a type of the app's choice) |
| target surface | a `data-gpu` element (web, Blitz) or `gpu-surface` / `ui-gpu-surface` element (Android, macOS) opened with `GpuDevice.target!` (kind 133): draws go to its screen texture (worker document 6.6) |
| labeled refresh | Boink's refresh of only the holes whose read set meets a write set of paths (`docs/BOINK_WRITES.md` 3.1) |
| command list | the bytes that one frame returns; section 5.4 |

## 2. Is Boink the right home?

### 2.1 Three options

| | roc-ray (raylib) | Boink plus this design | A dedicated game platform on the same host crates |
| --- | --- | --- | --- |
| Targets | desktop; "There is no web target" (roc-ray 0.13.0 overview, through the roc-syntax server). Android unverified | web, Blitz (Linux, Windows, macOS), Android, macOS, DVUI (Linux, Windows, macOS; 2.5) | the same as Boink, if it reuses the hosts |
| Loop | host loop: `update!` then `render!` once per cycle, `VSync`, `Capped(fps)` or `Uncapped` | `roc_frame` per vsync; the UI cycle runs between frames, only when something happens | the same loop, with no UI between frames |
| Drawing | immediate mode: shapes, text, sprites, 3D helpers, GLSL as a `Str` | low level: pipelines, buffers, draw calls; sprites and text come from Roc packages | the same as Boink |
| UI for menus and HUD | drawn by the game | HTML and CSS on web and Blitz, Compose on Android, AppKit on macOS: layout, text input, accessibility, routing, forms | none; the game draws it |
| Audio | raylib audio | a host mixer (section 9) | the same mixer |
| Host size | raylib, small | Blitz carries Stylo, Vello and fonts; the web host is a wasm plus `runtime.js` | smaller than Boink: no template engine |
| Maturity for games | high: many examples, pacing settings, assets, audio | none yet | none yet |

### 2.2 What a game gains on Boink

- Real UI around the game: menus, settings forms, inventories, chat, store pages and HUD text with full text layout, in `.boink` templates, that read the game state directly (section 4).
- One app on web, desktop and Android. roc-ray has no web target.
- Everything else in `core`: `Http`, storage, tasks with cancellation, `Worker` jobs, the `Gpu` compute API.
- Tests: the frame step is a pure function, so `roc test` runs the game logic with no window.

### 2.3 What it costs

- The UI shares the UI thread with the frame loop. A long UI turn (a large list refresh) delays the next frame. Blitz already caps fiber work at 8 ms per turn (`platforms/blitz/host/src/window.rs:12` to `:19`).
- On Blitz the game frame reaches the screen through Vello's compositing: one more texture copy per frame (section 5.6).
- The drawing API is low level. A sprite batch, a text renderer and a mesh loader are Roc packages that do not exist yet.
- The host grows on every platform: a command replay, a mixer, asset loaders, on top of the stage 1 GPU service.

### 2.4 Recommendation

Build it in Boink, as `core` modules plus a game layer in each host. Keep the host game layer free of template-engine code: it takes command bytes, replays them, mixes audio and loads assets. A later UI-less platform (a "boink-game" with only a surface) can link the same layer and the same `core` modules. Do not fork a game platform now: it would duplicate the stage 1 GPU service and lose the UI, which is the main reason to choose Boink over roc-ray.

Tell users plainly: for a desktop 2D game with no UI needs, roc-ray is ready today and this is not.

### 2.5 DVUI: the game stage on `window-gpu`

DVUI is a supported platform on Linux, Windows and macOS (worker document 1.6). The game runs on the DVUI GPU host `window-gpu` (worker document 6.11): DVUI draws through `wgpu-native` on the device of the shared `gpu.zig`. The game draws into a texture of that device, and DVUI draws the texture in the canvas with no read-back. A window app without the GPU mark (plain `roc build`) has no GPU kinds: they answer status 3, and its frame loop paces on a 60 Hz timer. Each row was read in the source (`platforms/dvui/host/`, `hostlib/gpu/`, `dvuilib/` and `sdlzig/` as in worker document 1.6):

| Need | DVUI on `window-gpu` (0.0.9) | Fit |
| --- | --- | --- |
| a target surface, drawn every frame with depth | `Target` mode on the stage 1 surface texture (usages fixed in stage 1, worker document 6.6); passes draw into it with a `Depth32` texture of the app; P draws the texture in the canvas, and the HUD's shapes over it, in one pass. No copy, no read-back | good |
| a vsync loop that calls `roc_frame` | while the loop runs and the window is shown, each free record slot of the main window is the vsync signal: the next turn, `roc_frame` in `frame()` before the walk, and the DVUI frame (`loop.zig`, `game.zig`). P presents with Fifo and frame latency 1. DVUI's 60 fps cap is off while the loop runs. A throttled record stops the loop, which tries again after 250 ms. A hidden, minimized or occluded window stops it too (SDL events) | good, on a display with vsync (not verified: this machine has no display) |
| low-latency input | SDL3 events on the UI thread, an event watch already reads pen events before DVUI does (`dvui/host/oshooks_sdl.zig:37`, `:55`), pointer lock is SDL's relative mouse mode (`:49` to `:51`), and SDL3 has a gamepad API (not used today) | good |
| audio | no audio today; the shared miniaudio mixer (section 9.2) builds here, and SDL3's audio drivers are already compiled in on Linux (`sdlzig/src/linux.zig:696` to `:705`) | good |
| `frameWrite` | DVUI's engine instantiates the shared `hostlib` engine (`dvui/host/engine/engine.zig:42`, `:98`, `:104`), so `frameWrite` in `hostlib` reaches it with one forwarder | good |
| replay | the Zig replay of `gpu.zig` (section 5.4), shared with Android and macOS | good |

Rejected DVUI paths for games (worker document 6.11): the read-back path (a copy and one frame of latency every frame); SDL_GPU and shared OpenGL (a second GPU service and a second shader language); shared Vulkan (`wgpu-native` exports no Vulkan handle). Shaders stay WGSL (worker document 6.12).

The GPU kinds and the vsync loop paced by the record slots exist only on `window-gpu`. Its start checks, the exit with code 1 and one stderr line when there is no adapter, and its device lock are in worker document 6.11 and 6.13.

## 3. Modules and resource ownership

### 3.1 The module map

| Module (in `core`) | Contents | Mechanism | Stage |
| --- | --- | --- | --- |
| `GpuDevice` | the device, buffers, textures, samplers, surfaces; usage flags; owners | kinds 120, 122 to 124, 126 to 133 (worker document 6.4) | 1; kinds 132 (`sampler!`) and 133 (`target!`) work from stage 2 |
| `Gpu` | `Kernel`, compute pipelines, `dispatch!` | kinds 121, 125 | 1 |
| `Render` (new) | the handle `Render(s)`; render pipeline shapes, bind groups, the command `Encoder` | kinds 134 to 136; the frame's command list | 2 |
| `Frame` (new) | the loop declaration (`Frame.Loop`), `Frame.Input`, `Frame.Out`, `Frame.Clock` | the provided entry `roc_frame`; not an `Io.op!` | 2 |
| `Controls` (new) | polled input state: keys, mouse, pointer lock, gamepads, touches, and the frame's event list | bytes in `roc_frame`'s input | 2 |
| `Asset` (new) | load a texture, a sound or bytes by asset path | kinds 143 to 145 | 2 |
| `Audio` (new) | sounds, voices, buses; the audio commands | commands in the frame list; kinds 146, 147 from tasks and handlers | 2 |

### 3.2 Who owns shared resources

A compute pass can write a buffer that a draw reads as vertex data, or a texture that a draw samples. Stage 1 already decided this (worker document 6.1): `GpuDevice` owns the device and every resource; `Gpu` and `Render` both take its handles. So:

1. A game that never computes does not import `Gpu`. `Render` depends on `GpuDevice` only.
2. Usage is a property of the resource (`GpuDevice.Usage`, `GpuDevice.TextureUsage`). One buffer can be `Storage` for a compute pass and `Vertex` for a draw.
3. The host has one handle table per device. The command list carries the same ids (below 2^32, worker document 6.3).
4. A package's `where` alias can ask for `Render` methods alone, so a render-only package does not require compute methods from its handle.

Why the module is `GpuDevice` and not `Device`: the name `Device` must stay free for device features of mobile-native platforms (sensors, haptics and so on). The module also serves compute, so `Graphics` would mislead.

Resource owners for games: resources that frames use are made with the owner `App` or `Surface(target)` in a load task, so they outlive the task (worker document 6.3).

### 3.3 What stage 2 adds to stage 1 code

Nothing in stage 1's kinds, signatures, status codes, owners or surface rules changes. These additions cannot move into stage 1:

| Place | Addition | Why not in stage 1 |
| --- | --- | --- |
| each platform's `main.roc` `provides`, and the glue | `roc_frame` | its type uses `Frame` types; a provided entry changes the glue (worker document 9) |
| `core.App` (`packages/core/App.roc:26` to `:32`) | `game ?: Frame.Loop(model)` | `Frame` does not exist in stage 1 |
| the Boink engine (`hostlib/engine/engine.zig`; the Blitz engine `platforms/blitz/engine/engine.zig`) | `frameWrite`: a labeled refresh with no handler (section 4.5). DVUI's engine compiles the shared engine too; it calls it from D3 (2.5) | a Boink core change for the frame loop only |
| the GPU service of each host | kinds 132 to 136 and the command replay, on the same device, handle table and owner lists | additive branches of the stage 1 dispatch |
| the vsync path of each host | the loop that calls `roc_frame` | additive |
| the hosts | kinds 143 to 147: asset loaders, a mixer | additive |

## 4. Game state: storage, access and the frame loop

### 4.1 What Boink does today about model uniqueness

Read in the source, not run:

| Fact | Source |
| --- | --- |
| The engine keeps the model in one slot, `MODEL`, as an opaque `Box(Model)`. The platform never sees the layout | `hostlib/engine/engine.zig:1059`; `platforms/web/main.roc:69` |
| A handler gets the model with no extra reference. Its result goes back into the same slot: "The model goes without an extra reference, so it is written in place" | `engine.zig:2627` to `:2640` |
| A reply is called the same way | `platforms/web/host/host.zig:1208` to `:1215` |
| A hole call adds one reference for the call, and the hole consumes it | `engine.zig:1086` to `:1089` |
| Gates: before a full write, in an app with a gate, the host keeps the old model (one more reference) until the refresh ends | `host.zig:401` to `:412`, dropped in `refreshed` (`:332` to `:335`); Blitz `platforms/blitz/engine/engine.zig:444` to `:449`, also with `KEEP_BEFORE` |
| A lens has `get` and `over`, no `set`; `over` gives a unique part when the root is unique | `packages/core/Lens.roc:1` to `:36` (laws, then the type); measured in `docs/BOINK_SIGNALS.md:280` to `:289` (0.00 s through `over`, 1.79 s through get-then-set) |
| A handler with `Ctx` cannot run inside `over`: its part stays shared with the model while it runs, so its write copies the parts it writes | `packages/core/Lift.roc:628` to `:631`, `:690` to `:703` |
| A waiting task holds no model; a task read adds one reference for the read | `docs/BOINK_SIGNALS.md:426`; `host.zig:913` to `:915` |
| The check host reports a part of the model that something outside the model holds ("model capture") | `docs/BOINK_SIGNALS.md:619` to `:624` (`dbgCapture`) |
| Write sets are paths (labels). The host makes a read-bit mask per write (`writeMask`) and calls only the holes whose read set meets it | `docs/BOINK_WRITES.md:58` onward (3.1); `hostlib/engine/compile.zig:1046`; `engine.zig:2335` (`DEPS`), `:3055` (`refreshAll`) |
| `Html.on_frame` writes the model once per rAF frame with a write set, as a handler turn | `docs/ANIMATION_DESIGN.md:800` onward (8.7.1) |

So Boink keeps the model unique by construction: one owner slot, calls that consume and return the box, and lenses that only modify. There is no run-time guard; the check host finds holders after the fact. Not verified: that the Blitz and macOS engines call handlers exactly as the web engine does (only `keepBefore` was read on Blitz), and that a hole's cell keeps the hole's last text (assumed below).

Why `Html.on_frame` is not the game loop: each frame is a handler turn. In an app with a gate, `actStart` keeps the old model for a full write (`host.zig:322` to `:324`), so the step's `over` writes a world that the old model shares, and every written list is copied every frame. It also has no input sampling and no command list. The game loop keeps the labeled refresh of a handler turn and drops the turn.

### 4.2 Three options

| Question | (1) Two independent states | (2) One root, two lenses | (3) Published HUD view, copied on publish |
| --- | --- | --- | --- |
| Who owns what | the host holds `Box(Model)` and `Box(World)` in two slots | the host holds one `Box(Model)`; the world is the field `at` (for example `game`) | as (1) or (2), plus a small `hud` record in the UI part |
| Frame step | consumes and returns `Box(World)` | `over` of the game lens on the model box; consumes and returns it | as the base option, plus a write of `hud` |
| UI reads | a hole gets `Template.Call(s) = { model : Box(s), ... }` (`packages/core/Template.roc:19`), so it cannot see the world. Copy-free reads need a second box in every `Call`, `App(model, world)`, a second `requires` type on every platform and new glue | holes read `m.game.score` directly | holes read `hud` only |
| Uniqueness at hand-offs | trivially unique for the frame; the UI reads only copies | one slot; a hole borrows and releases before it returns; frames and hole calls never overlap (one thread) | the copied values are new; the world stays as in the base option |
| When the HUD reads | after a snapshot message | in the labeled refresh after a frame that set a bit, at the app's rate | at the publish |
| Menu to game | a message list that the host passes to the next frame | a plain handler writes `game.inbox` or a game field | as the base option |
| Same tick | messages wait for the next frame | serialized on the UI thread: the handler's write is in the model before the next frame | as the base option |
| Hole tracking changes | a second root for labels (`compile.zig`), plus the `Call` change | one engine entry, `frameWrite`; labels are the existing paths | none beyond the base option |
| Cost when uniqueness is lost | none for the world; but every snapshot is a copy | the parts on the written path that are shared are copied, for as long as the holder lives (4.7) | the `hud` copy at every publish, always |
| Copy-free reads and reactive holes | no, without the second-box change; with it, it is (2) with two slots and a breaking `App` type | yes | no: a copy by design |

**Choice: (2), one root with a game lens, and the frame as a labeled writer.** The deciding reason: it is the only option in which templates read game fields directly, with no copy, through the hole and label machinery that Boink already has, while the host's single slot keeps the world unique between frames, exactly as it keeps a component's part unique between handler calls. Option (1) needs the same hole changes plus a second root and a breaking `App(model, world)` type to get the same reads. Option (3) stays as an explicit opt-in for derived values (a sorted score table, a minimap image): the step writes them into `hud` fields under `at`.

### 4.3 Declaration

```roc
## In core.App (stage 2): one more optional field.
game ?: Frame.Loop(model)

## Checked shape (section 11.1).
Frame.loop : Frame.Spec, Lens(model, w), (w, Frame.Input -> w), (w -> Frame.Out) -> Frame.Loop(model)
Frame.Spec : { surface : Str, at : Str, labels : List(Str), ui_every_ns : U64 }
Frame.Out : { commands : List(U8), changed : U64, run : [Continue, Idle, Wake] }
```

- `surface`: the name of the target surface. The loop runs while that element is mounted and visible, and while the last `run` was `Continue`. `Idle` stops it. The next write under `at` (a "resume" click) starts it again.
- `at`: the path of the lens's place, in Boink's label syntax (`game`). The lens and `at` must name the same place, as a component's bind and its path do. Nothing checks this at run time (open question 1).
- `labels`: up to 63 paths relative to `at` (`score`, `player.hp`, `enemies`). Bit i of `changed` means "label i changed". Bit 63 means "anything under `at` changed".
- `ui_every_ns`: the shortest time between two labeled refreshes caused by frames. 0: after every frame that set a bit.
- `step : w, Frame.Input -> w` is pure. A frame never waits: waiting belongs to tasks (asset loads, HTTP), which write their results into the world between frames. Effects of a frame are data in the command list. `roc test` drives the step with synthetic inputs.

Optional fields cost nothing for apps that leave them out (`App.roc:22` to `:25`). No new type parameter: `App(model)` and the platforms' `requires` blocks (`platforms/web/main.roc:3` to `:5`) stay.

### 4.4 One frame, in host order, with the references

| Step | What happens | References to the model box |
| --- | --- | --- |
| 1 | the vsync signal arrives (section 4.8) | 1, in `MODEL` |
| 2 | the host fills `Frame.Raw`: queued events, polled state (section 6.4) | 1 |
| 3 | `roc_frame(model, raw)`: the box moves in with no extra reference, as a handler's does; the step runs inside `over` of the game lens; `out` reads the world with `get` after the write; the new box goes back into `MODEL` | 1; `out.commands` is the world's encoder list, so that list has 2 |
| 4 | the host replays the command list and presents, then drops `out.commands` | 1; the encoder list is back to 1 |
| 5 | `PENDING = PENDING or out.changed`. If `PENDING` is not 0 and `ui_every_ns` has passed: `frameWrite(PENDING)` (section 4.5), then `PENDING = 0` | each hole call adds 1 and releases it before it returns |
| 6 | effect nodes that the refresh woke start their tasks; queued UI events run as UI turns until the next vsync | 1 between turns |

```
roc_frame : Box(Model), Frame.Raw -> { model : Box(Model), out : Frame.Out }
Frame.Raw : { fixed : List(U8), events : List(U8) }   # host-encoded, section 6.4
```

The platform's `main.roc` implements `roc_frame` with `main.?game` (as it reads `main.?ops` today), decodes `Frame.Raw` into `Frame.Input`, and calls the loop's `step` and `out`. Nothing of the UI cycle runs in steps 1 to 4: no dispatch, no `Ctx`, no gate, no render law check, no ops. Step 5 runs only the holes that read a changed path.

### 4.5 Reactivity: the frame as a labeled writer

What hole tracking sees today: a `.boink` hole that reads `game.score` has that path in its read set (`docs/BOINK_WRITES.md` 3.1, row "L4, boink"); an L3 view uses `Html.scope("game", ...)`. A handler names its write paths, and `writeMask` turns them into read bits (`compile.zig:1046`). The refresh calls a hole only when its bits meet `DEPS` (`engine.zig:2335`, `:3055`).

What stage 2 adds:

1. At loop start, the host interns `at` joined to each label (`game.score`, `game.player.hp`) as write paths, the same way it interns a handler's labels (`compile.zig`, `pathSet`). Bit 63 is the path `at` itself.
2. `frameWrite(bits)` in the engine: `DEPS` = the union of `writeMask` of the paths of the set bits; `WPATHS` = those paths, so the keys of an `each` over `game.enemies` reconcile; `WRITE = .full`; then `refreshAll`. It is the tail of `runActs` (`engine.zig:2651` to `:2665`) without the acts and without `actStart`. So no old model is kept, and gates do not run (`gateOn` is false with no old model, `engine.zig:2293` to `:2295`); a gated part refreshes by its read set.
3. Rate: bits wait in `PENDING` until `ui_every_ns` has passed. A bit is never lost, only delayed. A frame that sets no bit costs no hole call.

Why the step reports its writes and Boink does not find them: boink derives write sets from handler statements and lens scopes at build time. The step is opaque Roc code, so only its scope `at` is known statically, which is bit 63 (coarse, never wrong). A finer set needs either a report from the step or a compare of the old world with the new one, and the compare keeps the old world alive: a copy every frame. So the step reports. A missing bit leaves a hole stale. This is an app bug, not a compiler invariant. A new check-host test finds it: every Nth frame, refresh with bit 63 and report a hole whose text changed with no bit set (as the render law reports a stale hole).

Effect nodes keyed on a game field (`effect(world.level_wanted, load!)`) are holes too, so a level change starts its load task at the refresh (section 8.2).

### 4.6 Data between the UI and the game

| Direction | How | When it takes effect |
| --- | --- | --- |
| game to UI | holes read game fields (`{game.score}`, `{#each game.enemies as e (e.id)}`); the frame sets the label bits | the labeled refresh after the frame, at the app's rate |
| game to tasks | an `effect` keyed on a game field | that refresh |
| menu to game | a plain handler writes under `at` (`game.paused`, or an intent appended to `game.inbox`); its write labels refresh the holes that read those paths | the next frame; a write under `at` also wakes an `Idle` loop |
| task to game | `io.write!` on the game part (loaded handles, network state); a task write is in place (`docs/BOINK_SIGNALS.md:266`) | the next frame |
| derived HUD values (opt-in) | the step writes a small `hud` record under `at` and sets its bit | the refresh |
| game to audio | audio commands in the command list | at replay |
| UI to audio | `Audio.play!` from a handler or task (kind 146) | at once |

Same tick: all of these run on the UI thread, one after the other. A write never races a frame, and a frame never sees half of a handler's write. When a handler and the step write the same field, the later one wins. Rule (a convention, not checked by types): the UI writes intents (`game.inbox`, `game.paused`); the step owns the simulation state and drains the inbox at its next fixed step. This also keeps the simulation deterministic.

A handler with `Ctx` that writes the game part copies the parts it writes (4.1, `Lift.roc:628`). Do the effects in the `Ctx` handler and the game write in a plain handler or a reply, as `packages/core/Lens.roc` already advises for item handlers.

### 4.7 What breaks uniqueness, and the cost

| Holder | When | Effect |
| --- | --- | --- |
| the gate's old model | during a UI full write in an app with a gate | that write copies the records on its path; the old model goes at the end of the refresh, so the next frame is in place again |
| a `Ctx` handler's shared part | while that handler runs | that handler's write copies the parts it writes |
| a task or reply that keeps a game part across frames | while it lives | every frame copies each held part that the step writes. `dbgCapture` reports it in a check build; stage 2 runs it after each frame too |
| a hole whose text is a `Str` stored in the world (assumed: the cell keeps the last text for its compare) | until the next refresh of that hole | the step's next write of that `Str` copies the `Str` only |
| a derive table keyed on game data (`{@render e}`, `docs/BOINK_SIGNALS.md:622`) | while the derive lives | as a task that keeps a part |
| dev-mode keep, the render law (check builds) | during the call | none after it: one reference added and consumed |
| `out.commands` | during replay | none after step 4 |

Cost when uniqueness is lost: `over` copies each shared record on the written path (the root record and the game record: their field words) and each shared list that the step writes (its whole buffer). The whole world is copied only when every large list is written while shared. The G0 test: after a frame of a world with a 100,000-element list, `stat_write` (`docs/BOINK_SIGNALS.md:840`) stays below a few KB, and `dbgCapture` stays silent over 10,000 frames.

### 4.8 Threads and the per-platform mechanism

Roc runs on the UI thread only, on every platform (worker document 6.2, threading rule). This avoids the Blitz stack guard problem and the non-atomic reference count issue. The replay may run on the GPU thread of the Zig engine (Android, macOS), where present can block: the bytes are a copied buffer, and no Roc value crosses.

| Platform | Vsync signal | Where `roc_frame` runs | Replay and present | Status |
| --- | --- | --- | --- | --- |
| web | `requestAnimationFrame`; the existing frame subscription is the model (`platforms/web/www/runtime.js:2022` to `:2033`) | the rAF callback, a direct wasm export call (no JSPI, no task) | `runtime.js` decodes the list and calls WebGPU on the canvas context; the browser presents at the end of the frame | design only |
| blitz | `RedrawRequested` of the window, asked again each frame while the loop runs, as the frame subscription does (`window.rs:640` to `:645`); Fifo present blocks in `get_current_texture`, which paces the loop | in `redraw`, before Vello paints (`window.rs:602`), on the main stack | the host replays with wgpu on Vello's shared device into the widget texture; Vello composites (section 5.6) | design only; winit's event order inside one loop turn is unverified |
| android | Choreographer through Compose's frame clock, as `Player.kt:137` uses `withFrameNanos` today | main thread, through JNI into the Zig engine | the engine's GPU thread with `wgpu-native` on the `ANativeWindow`; Compose draws the HUD above it | unverified: Compose surface APIs in this BOM (worker document 1.4) |
| macos | `NSView.displayLink` (CADisplayLink, macOS 14), as `FrameClock` does (`platforms/macos/host/Drawing.swift:983` to `:1001`); `targetTimestamp` gives the predicted present time | main thread | the engine's GPU thread with `wgpu-native` on a `CAMetalLayer` view; AppKit views over it for the HUD | unverified |
| dvui | Fifo present on the `wgpu-native` surface of P, with frame latency 1, while the loop runs; the record slots of the window pace the turns (before, vsync was off, `platforms/dvui/host/loop.zig:627`) | `frame()` before the walk, main stack | the `gpu.zig` thread replays into the surface texture; P draws it and the HUD's records | built in `window-gpu` (0.0.9) |

`Frame.Input.present_ns` is the predicted present time where the platform gives one (`targetTimestamp` on macOS; the rAF timestamp on the web is the frame start, not the present time). The step animates to that time.

When the surface is hidden (a background tab: rAF stops; a minimized window; an Android app in the background), the loop stops. The next frame has a large gap; `Frame.Clock` caps the simulation steps (section 6.3).

## 5. Rendering

### 5.1 Resources are made ahead, in tasks

Every resource is made by a `GpuDevice` or `Render` kind in a task, before the frames that use it: buffers, textures, samplers, depth textures, render pipelines, bind groups, with the owner `App` or `Surface(target)`. Errors come back as `GpuDevice.Error` values (`Invalid(text)` with the WGSL compiler's message, `OutOfMemory`). The task writes the handles into the world. The frame step only refers to handles, so a frame never waits for a compile.

A resize of the target surface wakes `GpuDevice.resized!` (kind 129). The app's task makes a new depth texture of the new size and writes it into the world. Until then the step draws with the old one; the host answers a size mismatch with a `PassInvalid` report and skips that pass.

### 5.2 The render pipeline shape

The structural contract holds: a render pipeline shape (`Render.Shape`) is a record of `Str`, numbers and lists, the same shape in `core.Render` and in the `wgsl` package.

```roc
Render.Shape : {
	contract : U32,                       # 1: WGSL, this shape
	source : Str,                         # one WGSL module
	vertex : Str,                         # @vertex entry
	fragment : Str,                       # @fragment entry
	buffers : List(Render.VertexBuffer),  # vertex buffer slots, in slot order
	groups : List(List(Render.Slot)),     # bind group layouts, in group order
	topology : [Triangles, TriangleStrip, Lines, Points],
	cull : [None, Back, Front],
	depth : [NoDepth, Depth({ compare : [Less, LessEqual, Greater, Always], write : Bool })],
	targets : List({ format : [Screen, Rgba8, Rgba16Float], blend : [Replace, Alpha, Add] }),
}
Render.VertexBuffer : { stride : U32, step : [PerVertex, PerInstance], attributes : List({ location : U32, format : [F32, F32x2, F32x3, F32x4, U32, U8x4Norm], offset : U32 }) }
Render.Slot : { binding : U32, stages : [VertexStage, FragmentStage, BothStages], kind : [Uniform({ size : U32, dynamic : Bool }), Storage({ stride : U32 }), Texture2d, Sampler] }
```

`Screen` is the target surface's format: kind 133 answers it (`W\tH\tFORMAT`; `getPreferredCanvasFormat()` on the web, the swapchain format elsewhere, `Rgba8Unorm` on Blitz). The depth format is fixed at `depth32float` (`GpuDevice.Format` `Depth32`) in contract 1: it is in core WebGPU on every adapter. Compute kernels keep their own shape (`Gpu.Kernel`, worker document 5.3), with no uniforms.

### 5.3 Shaders

- **WGSL text** works at once and needs no translator. An app or package puts the text in a `Str`, and the shape's lists by hand.
- **Roc functions through the reify WGSL translator.** Stage 1 maps compute kernels (worker document 8.2). A render pipeline adds one entry on the same front end:

```roc
## A sketch, not checked: the wgsl package does not exist yet.
Wgsl.render : Code(vs), Code(fs) -> Try(Render.Shape, Wgsl.Error)
## vs : Wgsl.Vertex(attrs), uniforms -> { position : Wgsl.Vec4, out : v }
## fs : v, uniforms -> Wgsl.Rgba
```

The translator emits one WGSL module with both entries. The varyings record `v` becomes one struct with `@location(i)` per field, in field order, so the two stages always agree. The `attrs` record gives `buffers`. The `uniforms` record gives `groups`: each field is a `Wgsl.Uniform(T)`, a `Wgsl.Storage(T)`, a `Wgsl.Texture` or a `Wgsl.Sampler`. New cut primitives: vector and matrix types (`Vec2`, `Vec3`, `Vec4`, `Mat4`) with their operators, and `Wgsl.sample(texture, sampler, uv)`. `Interp` samples a CPU texture, so an `expect` can run a fragment stage on a few pixels.

Uniform layout: the uniform address space needs 16-byte alignment of structs and of `vec3` and `vec4` fields (the reason compute kernels avoid uniforms, worker document 5.3). The translator owns the layout and gives a packer for each `uniforms` record. Hand-written WGSL packs by hand.

### 5.4 The command list

One frame returns one `List(U8)`. The host replays it in order.

- Little-endian 32-bit words. The list starts with one word: the contract (1).
- Each record: one header word, `op` in the low 16 bits and the record length in words (header included) in the high 16 bits. Then the arguments, one word each. 64-bit offsets are two words. Inline bytes are padded to a word.
- The length lets the host check bounds and stop at a bad record without reading past the list. A bad record (an unknown op, a stale handle, a length that does not fit) ends the replay of that frame. The host reports `CommandInvalid(index, text)` in the next frame's reports. This is a user-facing failure of app data, not a compiler invariant.
- Handles are the ids of `GpuDevice`, `Gpu` and `Render` values, one word each (worker document 6.3).

| Op | Name | Arguments |
| --- | --- | --- |
| 0x0101 | BeginPass | target (surface or texture), load (0 clear, 1 keep), clear r g b a (F32), depth texture (0 none), depth clear (F32) |
| 0x0102 | EndPass | |
| 0x0103 | SetPipeline | render pipeline |
| 0x0104 | SetBindGroup | group index, bind group, count, then the dynamic offsets |
| 0x0105 | SetVertexBuffer | slot, buffer, offset (2 words) |
| 0x0106 | SetIndexBuffer | buffer, format (16 or 32), offset (2 words) |
| 0x0107 | Draw | vertices, instances, first vertex, first instance |
| 0x0108 | DrawIndexed | indices, instances, first index, base vertex (I32), first instance |
| 0x0109 | SetViewport | x y w h min max (F32) |
| 0x010A | SetScissor | x y w h |
| 0x0201 | WriteBuffer | buffer, offset (2 words), byte count, the bytes |
| 0x0202 | WriteTexture | texture, x, y, w, h, bytes per row, byte count, the bytes |
| 0x0203 | Dispatch | compute pipeline (`Gpu.Pipeline`), items, count n, then n handles in binding order (buffer, texture or surface); the same binding rule as kind 125, outside any pass |
| 0x0301 | Play | voice, sound, bus, gain, pan, rate (F32), loop flag, delay in microseconds |
| 0x0302 | SetVoice | voice, parameter (gain, pan, rate), value (F32), ramp in ms |
| 0x0303 | Stop | voice, fade in ms |
| 0x0304 | SetBus | bus, gain (F32), ramp in ms |
| 0x0401 | Mark | a label for host debug tools (inline UTF-8) |

Every surface that a pass targets presents after the replay. A frame with no pass presents nothing, and the old picture stays.

Per-platform replay:

- Web: `www/game.js` reads the list through a `DataView` on the wasm memory. `WriteBuffer` calls `queue.writeBuffer(buffer, offset, memory.buffer, ptr, len)`: WebGPU copies straight from wasm memory, with no JavaScript copy. Every other op is one WebGPU call on the stage 1 handle table of `www/gpu.js`. Estimate: decoding is small next to the cost of the WebGPU calls themselves. Render bundles (`GPURenderBundle`) are a later op for static scenes.
- Web, direct writes: `queue.writeBuffer` and `queue.writeTexture` run at once, not with the submit of the list. The host check still comes first, so a list that the host rejects writes nothing. But if the GPU library rejects a list after that check, the bytes of its direct writes still land. A list is not all-or-nothing there. A write to a resource that an earlier command of the same submit uses goes through the upload buffer, so the order of the commands stays.
- Blitz: Rust, a new `host/src/game.rs`, next to `gpu_compute.rs`, on Vello's shared device.
- Android, macOS and DVUI: Zig over `webgpu.h`, in `gpu.zig`. The UI thread copies the list into a ring of host buffers; the GPU thread replays it.

### 5.5 Uniforms and per-instance data

The rule: per-frame data goes into the command list, written by the step straight into the encoder; there is no separate upload call and no per-draw allocation.

- One "frame data" buffer per game (`Uniform`, `Storage`, `CopyDst`), made ahead. Each frame, one `WriteBuffer` fills it: the camera block first, then the per-draw blocks at 256-byte steps (the default `minUniformBufferOffsetAlignment` in WebGPU), selected by dynamic offsets of `SetBindGroup`.
- Many instances of one mesh: one `Storage` buffer of instance records (a std430 array), written by one `WriteBuffer`, read in the vertex stage by `instance_index`. One `DrawIndexed` with `instances = n`.
- The encoder writes F32 values as their bits (`F32.to_bits`) into the list in place. Section 7.2 says why that stays unique.

### 5.6 Target surfaces and the UI per platform

| Platform | Target surface | How the UI sits over the game | Copies per frame |
| --- | --- | --- | --- |
| web | `<canvas data-gpu="NAME">`, `getContext("webgpu")`, `alphaMode: "opaque"` | HTML elements placed over the canvas with CSS; the browser compositor joins them | none by the app |
| blitz | `<canvas data-gpu="NAME">`, the stage 1 `GpuSurfaceWidget`; passes draw into its `Rgba8Unorm` texture (usages fixed in stage 1, worker document 6.6) | Vello paints the texture as a resource image, then the HTML over it | one atlas copy (`vello-0.12.0/src/lib.rs:564`); later option: a patch that draws the game into the swapchain texture first and blends Vello's UI over it |
| android | `gpu-surface`: `AndroidExternalSurface` | Compose content above the surface | none by the app |
| macos | `ui-gpu-surface`: a `CAMetalLayer` view | AppKit views above it | none by the app |
| dvui | `Dvui.canvas` with `gpu`, the stage 1 surface texture | P draws the texture in the window's pass, then the canvas's shapes and the rest of the UI over it | none by the app; kind 133 answers status 3 (2.5) |

Depth is a `GpuDevice` texture (`Depth32`, usage `Target`) that the app makes at the surface size.

Input on the surface: the element takes Boink's existing pointer flags. `onpointerdown|lock` asks for pointer lock (`docs/GUIDE.md:612`, `platforms/web/www/pointer.js:58`). On a target surface of a running loop, the moves and keys also go to the frame's input (section 6.4), and the element's handlers still run in the UI cycle. A game usually leaves them out.

## 6. Latency and pacing

### 6.1 Present modes and frame latency

| Setting | Meaning (wgpu docs, `~cargo/wgpu-types-30.0.2/src/surface.rs`) | Use |
| --- | --- | --- |
| `Fifo` (`AutoVsync` picks `FifoRelaxed`, then `Fifo`) | a queue of about 3 frames; `get_current_texture` blocks until a slot is free; no tearing | default; it paces the loop |
| `Mailbox` | the newest frame replaces a waiting one; no tearing; the loop is not paced | lower latency where supported; needs a host timer to stop the loop from spinning |
| `Immediate` | no wait; tearing | measurement only |
| `desired_maximum_frame_latency` | frames queued ahead: 1 favours latency, 2 throughput (`surface.rs:942` to `:958`); Vulkan swapchain images = value + 1, Metal `maximumDrawableCount` = value + 1 | 1 by default |

Blitz today: anyrender sets `PresentMode::AutoVsync` with no option (`~cargo/anyrender_vello-0.16.0/src/window_renderer.rs:375`) and a default latency of 1 (`window_renderer.rs:94`); Boink uses the default options (`window.rs:463`). So Blitz already has the low-latency default. A `Mailbox` choice needs an anyrender patch, and with the UI on the same surface it also unpaces Vello. Recommendation: keep Fifo with latency 1 on every native host. Offer `Mailbox` later as an app option on Blitz, with the loop paced by the display link time.

Android, macOS and DVUI: the hosts own the `wgpu-native` surface, so they set Fifo and latency 1 directly (DVUI on its present thread, always; worker document 6.11).

### 6.2 What the browser limits

- No present mode and no frame latency control: the browser composites the canvas with the page.
- rAF runs at the display rate on the page's thread, and stops in a background tab. Its time stamp is the frame start, not the present time.
- Input events are delivered by the browser on its own schedule; Chromium aligns mouse moves with frames and offers `getCoalescedEvents`, which Boink already reads for samples (`pointer.js:88` to `:91`). Unverified for other browsers.
- Pointer lock needs a user gesture (Boink's `|lock` is on `pointerdown`). Raw mouse input (`unadjustedMovement`) is Chromium only (public documentation, not tested).
- The Gamepad API is polled: `navigator.getGamepads()` in the rAF callback, which is exactly "sample late".
- Audio starts only after a user gesture (section 9.3).

### 6.3 Fixed timestep with interpolation

`Frame.Clock` is pure Roc in `core`: the step keeps it in the world.

```roc
## Sketch. `advance` gives the number of fixed steps to run now and the
## interpolation factor for drawing (0 to 1) between the last two states.
Frame.Clock : { step_ns : U64, max_steps : U32, acc_ns : U64, last_ns : U64 }
advance : Frame.Clock, U64 -> { clock : Frame.Clock, steps : U32, alpha : F32 }
```

The simulation runs `steps` fixed updates (for example 120 Hz). The draw interpolates between the previous and current state by `alpha`. `max_steps` caps the catch-up after a long gap (a background tab), so a frame never runs an unbounded number of steps. This is the classic accumulator; the gain is determinism and stable physics at any display rate.

### 6.4 Input: events plus polled state

The host fills `Frame.Raw` just before the call.

- `fixed`: a fixed-size record: frame number, `now_ns`, `present_ns`, the gap since the last frame, surface size and scale, keys down (a 256-bit set by physical key code: `KeyboardEvent.code` on the web), mouse position and the summed raw delta since the last frame, buttons, pointer lock state, up to 4 gamepads (buttons as bits, axes as F32), focus, audio state.
- `events`: the edges since the last frame, in arrival order: key down and up (with repeat and text), button down and up, wheel, touch start, move, end, gamepad connect and disconnect, surface resize, focus loss, and host reports (`CommandInvalid`, `PassInvalid`, `SoundEnded`, `DeviceLost`).

`Controls` decodes both into `Frame.Input` with `key_down(code)` (a level), `key_pressed(code)` (an edge: a tap between two frames still reads pressed, as in roc-ray) and `mouse_delta()`. On focus loss the host clears the key set, so no key sticks down. IME composition keys are dropped, as the web host does for handlers (`runtime.js:1926` to `:1927`).

## 7. Memory and per-frame cost in Roc

Nothing in this section is measured. Every number is an estimate.

### 7.1 What a frame allocates

| Item | Steady state | Note |
| --- | --- | --- |
| the world | 0 allocations | updated in place through `over` while the model box is unique (4.4, 4.7) |
| the command list | 0 allocations | kept in the world; unique again each frame (7.2) |
| `Frame.Raw` | 0 or 2 | the host reuses its two lists when their refcount is 1 after the call; else it makes new ones |
| decoded events | 1 small list when there are events | a frame with no events allocates nothing here |
| the labeled refresh | the texts of the holes it calls | none on a frame that sets no bit |
| game logic | the app's | lists built and thrown away per frame (for example `entities.map(...)` to collect draws) allocate; writing draws straight into the encoder does not |

Estimate for the spinning-cube spike: under 5 allocations and a few dozen reference count operations per frame. Reference counts of host-visible values are atomic (worker document 1.7); on one thread that is an uncontended atomic each.

### 7.2 Keeping the command list unique

The encoder is a `List(U8)` in the world. The step resets it (`drop_last(len)`) and appends. `out` returns the same list, so the host holds a second reference during replay. The host drops it at step 4 of 4.4. At the next frame the world's list is unique again, and the reset and the appends reuse its capacity. Unverified: that `drop_last` on a unique list keeps its capacity in the current builtins. The spike checks it with the web host's allocation counters (`stat_allocs`, `platforms/web/main.roc:54`). If it does not, add a capacity-keeping `List.clear` to the builtins.

### 7.3 A per-frame arena

The platform owns `roc_alloc`: the web host's size-class allocator (`hostlib/alloc.zig:1` to `:20`), `malloc` on Blitz (`platforms/blitz/host/src/roc.rs:49` to `:60`). A bump arena during `roc_frame`, reset after it, is possible in the host.

What makes a plain reset unsafe: values that outlive the frame. The new world, every list stored into it, the command list and anything a task captures live past the frame. Roc has no region types, so the host cannot know which blocks escape. A reset would free live data.

A safe variant: an arena chunk with a live count. `roc_alloc` inside a frame bumps a pointer and counts; `roc_dealloc` of a block in the chunk counts down and does nothing else. The host reuses a chunk only when its count is 0. A chunk with survivors stays until they die. This never frees live memory. Its gain is a faster alloc and free for temporaries; its cost is memory held by long-lived blocks. Recommendation: do not build it first. Measure allocator time per frame in the spike with a ReleaseFast compiler. Build the arena only if the allocator is a visible part of the frame.

## 8. Assets

### 8.1 Loading and decoding

| Asset | Decoded by | Reason |
| --- | --- | --- |
| images (PNG, JPEG, WebP) | the host | every host already has a decoder: `createImageBitmap` on the web; the `image` crate is in Blitz's lockfile (`platforms/blitz/host/Cargo.lock:1865`); `BitmapFactory` on Android; ImageIO on macOS; `stb_image` in the DVUI library. A pure Roc PNG decoder would be slow and would hold the UI thread |
| sounds (WAV, Ogg Vorbis, MP3) | the host mixer (section 9) | the decoded samples belong to the audio thread, not to Roc |
| meshes (glTF 2.0, `.glb`) | a pure Roc package, in a `Worker` job | the vertex layout is the app's choice; the job returns packed vertex and index bytes that go to `GpuDevice.upload!` with no decode (as the Mandelbrot orbit job) |
| levels, tiles, game data | pure Roc, in a task or a job | app formats |

`Asset` is a thin `core` module over three waiting kinds:

- 143 `texture!`: an asset path; the host loads, decodes, makes a `GpuDevice.Texture` (with mips if asked) and uploads it. The image bytes never enter Roc memory.
- 144 `sound!`: an asset path; the host loads and decodes into the mixer; the answer is an `Audio.Sound` handle.
- 145 `bytes!`: an asset path; the answer is a `List(U8)` (for meshes and data).

### 8.2 Sources per platform

| Platform | Asset path resolves to |
| --- | --- |
| web | `fetch` of the path under the app's base URL |
| blitz | a file under the app's `assets/` directory beside the program (as the macOS host finds assets: `platforms/macos/host/Assets.swift:8` to `:18`) |
| android | the APK's assets through `AAssetManager` (unverified: how the Android build packs `assets/` today) |
| macos | `Assets.swift` as today |
| dvui | the assets compiled into the app (`dvui/host/assets.zig`); other paths as on Blitz (design only) |

A level change: the step sets `game.level_wanted` and its label bit. An `effect` node keyed on it starts the load task at that labeled refresh (4.5). The task loads, uploads, makes bind groups and writes `game.level = Ready(handles)` with `io.write!`. The step shows a loading screen until then. The cancel rules of tasks apply: a newer `level_wanted` cancels the older load (`docs/GUIDE.md` Tasks, `effect`), and its `Task`-owned resources go with it.

## 9. Audio

### 9.1 Recommendation: a host mixer driven by commands

Two designs:

- (a) Roc code on the real-time audio thread, filling sample buffers.
- (b) A host mixer with voices and buses; Roc sends commands.

**Choice: (b).** Reasons:

- The audio callback must not block, allocate or take locks; it runs every few milliseconds. Roc allocates through `roc_alloc` and counts references; neither is real-time safe with `malloc`.
- On the web, real-time audio code runs in an `AudioWorklet`, in its own global scope. Roc there would be a second wasm instance, as the stage 1 Worker has, and would need its own memory and a copy of the command stream.
- A game needs to start, stop, fade and pan sounds at frame rate, not to compute samples. Commands at frame rate are enough.
- Mixers exist on every platform (9.2).

A later option, not in this design: a pure Roc DSP function as a named `Worker` job that runs in an `AudioWorklet` or on the native audio thread with preallocated buffers. Only after a measurement shows the allocator can be kept off that path.

The model: `Audio.Sound` (decoded data in the host), voices (`Audio.Voice`, a playing sound; the app picks the voice id, so a `Play` in a frame needs no answer), buses (`Music`, `Effects`, `Ui`, and app buses) with a gain each, and a master gain. Commands: `Play`, `SetVoice`, `Stop`, `SetBus` (5.4). A `delay` lets a frame schedule a sound at its predicted present time, so sound and picture line up. The host reports `SoundEnded(voice)` in the frame reports. Kind 146 carries the same commands from handlers and tasks (no wait); kind 147 resumes audio after a gesture (waits).

### 9.2 Backends

| Platform | Backend | Notes |
| --- | --- | --- |
| web | Web Audio: an `AudioBufferSourceNode`, a `GainNode` and a `StereoPannerNode` per voice; a `GainNode` per bus | the browser mixes; no worklet needed; `decodeAudioData` decodes |
| blitz | miniaudio, compiled in the Zig engine that Blitz already bundles (`platforms/blitz/engine/engine.zig`) | one mixer for all native hosts; miniaudio's engine API has sounds, groups (buses), fades and decoders for WAV, FLAC and MP3 (public documentation); Ogg Vorbis through `stb_vorbis`. Alternative: the Rust crate `kira` over `cpal`, Blitz only |
| android | miniaudio in the shared Zig engine, on its AAudio backend (AAudio is in Android since API 26; `minSdk = 29` at `android/host/app/build.gradle.kts:17`) | Oboe is a C++ wrapper of AAudio; Zig calls AAudio's C API through miniaudio with no C++ |
| macos | miniaudio in the shared Zig engine, on its Core Audio backend | the same code as Android |
| dvui | miniaudio in the shared Zig code, with D3; before D3, kinds 146 and 147 answer 3 (2.5) | the same code as Android and macOS, on the backend of each OS |

So two mixers in total: Web Audio, and one miniaudio mixer in Zig for Blitz, Android, macOS and DVUI. None of the hosts links an audio library today (no audio crate in Blitz's lockfile, no audio API in the macOS or Android hosts by grep).

### 9.3 Web autoplay

Browsers start an `AudioContext` suspended until a user gesture. The web host resumes it at the first `pointerdown` or `keydown` on the page. `Frame.Input` carries the audio state (`Suspended` or `Running`). Commands before that point update voices and buses, but nothing is heard. A game shows "click to start", which it needs anyway for pointer lock.

## 10. Physics (optional)

### 10.1 Recommendation: a pure Roc package

Two designs:

- (a) A pure Roc physics package (`physics2d`): bodies, shapes (circles, boxes, capsules, convex polygons), broad phase (a grid or sweep and prune), a sequential-impulse solver, raycasts. It runs inside the fixed steps of the frame step.
- (b) A host engine such as Rapier, driven by commands, with results in the frame input.

**Choice: (a).** Reasons tied to the structural contract:

- The contract is that a host interprets generic data (WGSL text, layouts, bytes, sound commands) and knows nothing about the app's domain. A physics engine is a large stateful domain model (bodies, colliders, joints, events). Putting it in the host makes every host carry it and every app follow its versions.
- Rapier is Rust. Blitz could link it, but Android and macOS have no Rust toolchain in their build (worker document 1.4), and the web would need Rapier's JavaScript and wasm build next to the app's wasm. Three integrations for one feature.
- A pure package is deterministic and testable with `roc test`, runs the same on every platform, and keeps the world in the model where the UI reads it.
- Lightweight games need lightweight physics. A 2D world of a few hundred bodies is estimated to fit a fixed step on the UI thread with a ReleaseFast build; not measured.

When a game outgrows it: run the physics step as a `Worker` job (bytes in, bytes out) one frame behind, or add a host engine later as a platform extension (`pf.Physics`), not as a `core` module.

## 11. API sketch

### 11.1 Checked with `roc_check`

The loop's shape was checked as one type module `Frame.roc` with the roc-syntax server's `roc_check` (it passed). It uses a local structural `Lens` in place of `core.Lens`, and small stand-ins for `Input`:

```roc
Frame :: [].{
	Lens(s, a) : { get : s -> a, over : s, (a -> a) -> s }
	Input : { frame : U64, now_ns : U64 }
	Out : { commands : List(U8), changed : U64, run : [Continue, Idle, Wake] }
	Spec : { surface : Str, at : Str, labels : List(Str), ui_every_ns : U64 }
	Loop(model) :: { spec : Frame.Spec, step : model, Frame.Input -> model, out : model -> Frame.Out }

	loop : Frame.Spec, Frame.Lens(model, w), (w, Frame.Input -> w), (w -> Frame.Out) -> Frame.Loop(model)
	loop = |spec, lens, step, out| {
		spec,
		step: |m, input| (lens.over)(m, |w| step(w, input)),
		out: |m| out((lens.get)(m)),
	}
	# plus an example: a model { game, menu }, the lens of `game`, labels ["score", "hp"],
	# a step that sets bit 0 when the score changes
}
```

An earlier check (second pass) covered the encoder shape:

```roc
Encoder :: { bytes : List(U8) }.{
	reset : Encoder -> Encoder
	reset = |e| { bytes: e.bytes.drop_last(e.bytes.len()) }
	word : Encoder, U32 -> Encoder         # four appends, low byte first
	f32 : Encoder, F32 -> Encoder
	f32 = |e, x| e.word(x.to_bits())
	draw_indexed : Encoder, { indices : U32, instances : U32 } -> Encoder
	bytes : Encoder -> List(U8)
}
```

Findings:

- A loop over a lens hides the world type inside two closures, so `Frame.Loop(model)` has one parameter and fits `App(model)`.
- `out` reads the world after `over` with `get`. Nothing is written while the extra reference lives, so it copies nothing (the copy case in `docs/BOINK_SIGNALS.md:287` is get, then write).
- `U32` has no shift method in the builtins searched (`shift_right` found only SIMD lanes); the check used `// 0x100`. The real encoder should use whatever byte-order builtin exists (open question 5).

### 11.2 The modules (sketch, not checked)

`GpuDevice` and `Gpu` are final in the worker document (6.4); stage 2 uses `GpuDevice.sampler!` (kind 132) and `GpuDevice.target!` (kind 133) from there.

```roc
Render(s) :: { device : GpuDevice(s) }.{
	Pipeline :: { id : U64 }
	BindGroup :: { id : U64 }
	Entry : [Buf(GpuDevice.Buffer, U64, U64), Tex(GpuDevice.Texture), Samp(GpuDevice.Sampler)]

	on : GpuDevice(s) -> Render(s)
	pipeline! : Render(s), Render.Shape => Try(Render.Pipeline, GpuDevice.Error)                                    # 134
	bind_group! : Render(s), Render.Pipeline, U32, List(Render.Entry) => Try(Render.BindGroup, GpuDevice.Error)       # 135
	## Replay one list now, from a task (tests, a loading screen, a still picture).
	submit! : Render(s), List(U8) => Try({}, GpuDevice.Error)                                                        # 136

	Encoder :: { bytes : List(U8) }        # the checked shape in 11.1
	# begin_pass, end_pass, pipeline, bind_group, vertex_buffer, index_buffer,
	# draw, draw_indexed, viewport, scissor, write_buffer, write_f32s, dispatch
}

Frame :: [].{
	Loop(model) :: { spec : Frame.Spec, step : model, Frame.Input -> model, out : model -> Frame.Out }
	Spec : { surface : Str, at : Str, labels : List(Str), ui_every_ns : U64 }
	Out : { commands : List(U8), changed : U64, run : [Continue, Idle, Wake] }
	Input : { frame : U64, now_ns : U64, present_ns : U64, gap_ns : U64, surface : { width : U32, height : U32, scale : F32 }, controls : Controls, audio : [Suspended, Running], reports : List(Frame.Report) }
	Report : [CommandInvalid(U32, Str), PassInvalid(Str), SoundEnded(U32), DeviceLost(Str)]
	loop : Frame.Spec, Lens(model, w), (w, Frame.Input -> w), (w -> Frame.Out) -> Frame.Loop(model)
	Clock : { step_ns : U64, max_steps : U32, acc_ns : U64, last_ns : U64 }
	advance : Frame.Clock, U64 -> { clock : Frame.Clock, steps : U32, alpha : F32 }
}

Controls :: { keys : { a : U64, b : U64, c : U64, d : U64 }, ... }.{
	key_down : Controls, Controls.Key -> Bool
	key_pressed : Controls, Controls.Key -> Bool
	mouse_delta : Controls -> { dx : F32, dy : F32 }
	pointer_locked : Controls -> Bool
	pads : Controls -> List(Controls.Pad)
	touches : Controls -> List({ id : U32, x : F32, y : F32 })
	events : Controls -> List(Controls.Event)
}

Asset :: [].{
	texture! : GpuDevice(s), Str, { mips : Bool, srgb : Bool, owner : GpuDevice.Owner } => Try(GpuDevice.Texture, Asset.Error)  # 143
	sound! : Io(s), Str => Try(Audio.Sound, Asset.Error)                                                                       # 144
	bytes! : Io(s), Str => Try(List(U8), Asset.Error)                                                                          # 145
	Error : [NotFound(Str), Decode(Str), Unsupported(Str), Canceled]
}

Audio :: [].{
	Sound :: { id : U64 }
	Bus : [Music, Effects, Ui, Bus(U32)]
	## For handlers and tasks (kind 146); a frame writes the same commands into its encoder.
	play! : Io(s), { voice : U32, sound : Audio.Sound, bus : Audio.Bus, gain : F32, pan : F32, rate : F32, looping : Bool } => {}
	# set_voice!, stop!, set_bus!; resume! (kind 147, after a gesture on the web)
}
```

`Lens` in `Frame.loop` is `core.Lens` (`packages/core/Lens.roc:36`), so an app passes the same lens value it gives `Html.focus`. `Controls.Key` is the physical key (the W3C `code` names). A layout-aware key for text is in the events, as the UI's `keyData` gives it (`runtime.js:1933`).

A package stays pure and generic, as in worker document 5.4: a sprite batch takes a `where` alias of the encoder methods it needs, so it works with `Render.Encoder` and with a test fake that records draws.

### 11.3 What is an `Io.op!` kind and what is not

| Part | Mechanism | New host entry |
| --- | --- | --- |
| `GpuDevice` 132, 133; `Render` 134 to 136 | `Io.op!` kinds (registry: worker document 6.5) | no |
| `Asset` | kinds 143 to 145 | no |
| `Audio` from handlers and tasks | kinds 146 (commands, no wait), 147 (resume) | no |
| the frame loop | the host calls `roc_frame` | **yes**: a new `provides` entry on every platform; glue changes |
| the frame's draws, writes, dispatches and audio | bytes in `Frame.Out.commands` | no |
| the frame's UI updates | `Frame.Out.changed`, then `frameWrite` in the engine | no |
| `Controls` | bytes in `Frame.Raw` | no |
| the target surface element | the stage 1 elements (`data-gpu`, `gpu-surface`, `ui-gpu-surface`), opened by kind 133 | no |

## 12. Spike and milestones

### 12.1 Spike G0: a spinning textured cube with a reactive HUD on the web

Why the web:

- WebGPU is native, with validation messages in the browser tools. The command replay is one JavaScript file, so iteration needs no Rust or Zig host build of the replay.
- The web is the strictest platform: no present-mode control, rAF timing, autoplay rules, the JSPI-free path. A design that works there works on the native hosts with more control.
- Stage 1's spike S0 already gives `GpuDevice`, `Gpu` and `www/gpu.js` on the web.

It needs one wasm host build: `roc_frame` is a new `provides` entry, and `frameWrite` is new engine code (build from source, diff the glue).

Steps:

1. `core/Render.roc`, `core/Frame.roc`, `core/Controls.roc`, with a local `core` path; kinds 132 to 136 in `www/gpu.js`.
2. `web/main.roc`: the `roc_frame` entry over `main.?game`. The engine: `frameWrite`. The web host: export `roc_frame`, and a `game` path in `runtime.js` that starts rAF while the loop's target surface is mounted.
3. `www/game.js`: the replay on the stage 1 handle table; keys and mouse delta into `Frame.Raw`.
4. The app: a load task makes the cube's vertex and index buffers, a texture from a generated checkerboard (`GpuDevice.texture!` with the bytes; no `Asset` yet), a depth texture, the pipeline from hand-written WGSL, one bind group, all with the owner `App`. The step turns the cube with arrow keys, writes a model-view-projection matrix with one `WriteBuffer`, and draws once. An HTML HUD over the canvas reads `{game.angle}` and `{game.frames}` directly, with labels `angle` and `frames` and `ui_every_ns` of 250 ms. A "pause" button writes `game.paused`; the step answers `Idle`.

Pass criteria:

- The cube draws with correct depth at the display rate; resize keeps it drawing.
- Arrow keys turn it within one frame (checked by a timestamp in the HUD; latency not measured in numbers).
- The HUD's holes run only in labeled refreshes, at most 4 times per second, and only the holes of the set bits (counted with the host's hole counters).
- `stat_allocs` per frame (`platforms/web/main.roc:54`) stays flat over 10,000 frames; `stat_write` stays small; `dbgCapture` stays silent (4.7).
- The stale-hole check (4.5) reports a label that the step leaves out on purpose.
- "Pause" stops rAF; "resume" starts it.
- A browser without WebGPU answers `Unsupported` or `NoGpu`, and the HUD says so.

### 12.2 Milestones

| # | Milestone | Proves |
| --- | --- | --- |
| G0 | web cube spike | `roc_frame`, the command list, the in-place world, labeled frame writes |
| G1 | web `Controls` complete (pointer lock, gamepads, touch), `Frame.Clock`, `Asset.texture!` | input and pacing on the strictest platform |
| G2 | web `Audio` over Web Audio; autoplay resume | the mixer model and the commands |
| G3 | Blitz: `game.rs` replay into the stage 1 widget, `frameWrite` in the Blitz engine, `RedrawRequested` loop, Fifo with latency 1 | native pacing and the compositing cost (measure the atlas copy with a ReleaseFast build of the host) |
| G4 | the miniaudio mixer in the Zig engine; Blitz audio | one native mixer |
| G5 | `wgsl` package: `Wgsl.render` with vertex and fragment stages, uniform packers, `Interp` with textures | Roc shaders, tested with `roc test` |
| G6 | `physics2d` package, tested with `roc test` | optional physics |
| G7 | a small 2D game on web and Blitz: sprites, sounds, a menu in `.boink`, a HUD that reads the game | the whole design |
| G8 | Android: Choreographer loop, replay on the `gpu.zig` thread, miniaudio on AAudio, APK assets | round 2 |
| G9 | macOS: display link loop, the same Zig replay and mixer | round 2 |
| G10 | DVUI D3, after stage 1's M10: the Fifo loop with the occlusion stop, the `gpu.zig` replay into the canvas texture, miniaudio; the cube spike of G0 on Linux, Windows and macOS | round 2: the game stage on DVUI with no new GPU code |

## 13. Risks

| Risk | Likelihood | Effect | Mitigation |
| --- | --- | --- | --- |
| Something keeps a game part across frames, so each frame copies it | medium | frame time grows with world size | `dbgCapture` after each frame in check builds; `stat_write` in G0 (4.7) |
| The step leaves a label bit out | medium | a stale HUD hole | the stale-hole check (4.5); bit 63 as a coarse fallback the app may set |
| A long UI turn delays a frame | medium | dropped frames when menus update | `ui_every_ns`; labeled refreshes only; the Blitz turn budget |
| `drop_last` does not keep capacity | unknown | one allocation of the command list per frame | measure in G0; a builtin `List.clear` |
| WebGPU call overhead in browsers at many draws | medium | CPU-bound frames on the web | instancing (5.5); render bundles later |
| Vello's atlas copy per frame on Blitz | medium | GPU time at 4K | measure in G3; the swapchain-first patch (5.6) |
| Fifo blocks the UI thread on Blitz | medium | a slow UI turn after a late frame | latency 1; measure; a present thread later |
| The new `provides` entry and prebuilt hosts disagree on ABI | unknown | crashes at link or run time | build from source and diff glue (worker document 9) |
| miniaudio in the Zig engines | low | build work per platform | it is one C file; Zig compiles C |
| Android present on a GPU thread with a `Surface` from Compose | medium | lifecycle bugs (surface destroyed while replaying) | stop the loop at surface destruction; unverified API details |

## 14. Open questions

1. **`at` and the lens.** The loop names its place twice: as a lens and as a path. Can boink derive the path from a `.boink` declaration of the game part, as it does for `bind:`, so the two cannot differ?
2. **Two target surfaces.** A split screen or a minimap in a second element: one loop that targets both surfaces by handle, as this design allows, or one loop per surface?
3. **Render on a thread on Blitz.** Replaying on a second thread with wgpu would free the UI thread from present blocking, but Vello paints on the main thread from the same device. Is the gain worth it?
4. **Gamepad on native hosts.** winit has no gamepad API. `gilrs` on Blitz, `InputDevice` on Android and Game Controller on macOS are three more integrations. Which order?
5. **Byte order builtin.** The encoder needs a fast `U32` to four bytes. Does the current builtin set have one (11.1)?
6. **`Mailbox` on Blitz.** Worth an anyrender patch, given that it unpaces the UI's Vello frames too?
7. **Frame step in a `Worker`.** A game whose simulation outgrows the UI thread could run its fixed steps as a job one frame behind. The job gets bytes, so the world stays in the model; the cost is an encode and a decode of the simulated part per frame. When is that worth it?
8. **A UI-less platform.** When does a `boink-game` platform (2.4) become worth its release cost?
