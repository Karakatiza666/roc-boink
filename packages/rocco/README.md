# rocco

The adapter from the [rocconstein](https://github.com/Karakatiza666/rocconstein) game packages to Boink. A game writes its world, its keys and what it shows, and `Kit` runs it on a canvas. The release artifact is `rocco` (bundle `rocco-<hash>.tar.zst`; `roc-boink/rocco` in a Talon registry). Apps import it as `rocco`.

## A game

```roc
spec : Kit.Spec(W, Act, Ev, Cue)
spec = { canvas: "board", scenery: Scenery.game, keys, game, start, show }

show : W, Show -> Show
show = |w, s|
	s.eye(Field({ width: 640, height: 360 }))
		.sprites(1, w.rocks)
		.sprites(0, w.ships)
		.hud(w.score, score)

Model : { kit : Kit(W, Act, Ev, Cue) }

kit : Lens(Model, Kit(W, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! = |_, ctx| { kit: Kit.start!(ctx, spec, kit) }
```

`game` is the `Game.Spec` of the engine: the stores, the phases of a step and the events. The page has the canvas `<canvas data-gpu="board">`. `Scenery` is the module that the plugin [scenery](https://github.com/Karakatiza666/rocconstein/tree/main/plugins/scenery) makes of the files `scenery/*.toml`, with the light, the air and the quality of the picture. A game in 2D has `flat = true` in its quality, or no `scenery` and a black picture. [tests/rocco/kit](../../tests/rocco/kit) has a whole 2D game (`Dots.roc`, `app.roc`) and a 3D game with physics, models and sounds (`Cove.roc`, `cove_app.roc`).

To lay a HUD over the picture, put controls on the canvas in the page: an `<overlay>` on Android, iOS and macOS, `Dvui.stack` on DVUI, and CSS on the web and Blitz ([the table](../../docs/GUIDE.md#phone-elements-overlay-controls-over-a-picture)). Their buttons send texts with `Frame.tell!`, or hold a virtual button with `data-control`.

Give `loop` a name and a type, as above. A call of `Kit.loop` inside `App.{ .. }` runs in each turn and makes 7 more allocations.

`Kit.loop` is the form that makes no list of the spec again. A turn of your own that names the spec, as in `Kit.turn(spec, k, i)`, `Kit.step` or `Kit.show`, makes the three lists of the `Game.Spec` (stores, phases, huds) again in each turn: 3 more allocations. So write one only for what no field of the spec does. `packages/lint` of rocconstein reports such a call of `Kit.turn` (L7).

A phase of the game has the cells of a streamed world (`RoccoFrame.here`) and the answers of `read_buffer` (`RoccoFrame.readbacks`), which a physics world on the GPU needs.

`Kit.status` is `Loading(part)`, `Ready` or `Failed(why)`. The game stands still until it is `Ready`. A file that fails to load is in `why` with its path. `Kit.restart!` tries again. The game starts with the small levels of its textures. The large levels follow while it runs, over a few frames each, a problem with them is in `fault`, and the kit tries them again.

A model whose pack is not loaded is a box, and a figure of `troops` is missing. In `boink dev`, `fault` names the model and its pack when nothing in the game asks for the pack. `Kit.unasked` gives the same to a test.

A picture has 256 lamps, and `frame_bytes` of the quality is the room for its draws and lamps. The picture leaves out what comes after that. In `boink dev`, `fault` tells it once, with the count. `Kit.dropped` gives the count of the last picture.

`fault` tells one more mistake in `boink dev`:

| `fault` | Reason | Way out |
| --- | --- | --- |
| a `Spot` with `casts` has no shadow | `outer` is more than 80 degrees (1.396), and the texels of its map would be too large | a narrower spot, or two spots side by side |

## Qualities

The game starts with `[quality.desktop]`. The program of a phone names its own quality, and a menu changes it while the game runs:

```roc
init! = |_, ctx| { kit: Kit.start!(ctx, spec, kit).drawn(Scenery.phone) }

on_low! = |io| Kit.redraw!(io, spec, kit, Scenery.low)
```

`redraw!` makes the GPU objects again, so the game stands still until it is `Ready`. The world stays. In `boink dev`, `Kit` does the same after a changed number of the quality in use. After a changed number of a `[ground.*]` it paints the ground again. Other numbers are in the next picture. None of this needs a build.

## Optional parts

A part of `Kit` that a game can do without is a field of the spec, and the field holds the code of the part. A game that does not write the field does not have that code in its wasm.

| Field | The game | Without the field |
| --- | --- | --- |
| `scenery: Scenery.game` | has the light, the air and the quality of its files. `show` calls `s.scenery(Scenery.day)` after `s.eye`, and `s.lamp(Scenery.street, { at, toward })`. With `sky_map = true` in the quality, `s.sky(Art.evening)` lights the world with a `.hdr` panorama of a pack | a picture in 2D on black. A 3D game gives the line to add in `fault` in `boink dev` |
| `veil: Stage.veil_over(cells)` | darkens the ground in cells. `show` gives the cells to `Stage.veil` of `s.parts().stage` | no veil |
| `sounds: Speakers.take` | plays sounds for its cues | its cues are silent |
| `rumble: Rumble.take` | shakes the gamepad | no shaking |
| `models: Kit.draw_models` | draws models | a 3D picture gives `Failed` with the line to add. A 3D game without models writes `Kit.no_models` |
| `packs: Kit.packs([Art.pack])` | loads packs, those in the list before it starts | a spec with `library`, or an image of a pack, gives `Failed` with the line to add. `Kit.want` puts it in `fault` |
| `control: \|k, acts\| ..` | pauses the game or turns input contexts on, also in a pause | only the page can pause (`Kit.mode`) |
| `told: \|k, text\| ..` | gets the texts that the page sends with `Frame.tell!`, for a button that starts the game | the texts are dropped |
| `contexts: \|m, c\| ..` | turns contexts of the keys on and off from the controls of the frame, such as the pointer lock | the contexts are on as the keys declare them, or as `Kit.input` last set them |
| `stream: { cells, zone, from, .. }` | has a world in cells (`stream` of rocconstein): the cells near the camera are loaded, and a step waits for those that the simulation needs. `from: Kit.workers(\|io\| RoccoWorker.open_cells!(io, hills, 2))` starts two workers that make the cells from the `seed`, where `hills = RoccoWorker.cells(..)` is also in `services` of the app. `from: Kit.land(Vale.land)` loads the cells from the files of a land that the plugin `assets` baked, and a load that fails is tried again. `s.trouble()` says for how long a cell fails to load | the game has no cells |
| `stream: Kit.made_land({ width, depth, height, material, materials })` | has the ground of a map of a fixed size, from two functions of (x, z). It needs no worker and no `Zone`, and `s.terrain()` draws it. With `ground: Kit.painted_ground(paint)`, `s.painted_terrain()` draws it with the exact edges of `areas`, and `Show.repaint_ground` writes a part of the paint again. `ground: Kit.textured_ground(paint)` adds textures, and then `s.textured_terrain(Soils.soils)` draws it. | the same |
| `ground: Kit.ground(conf)` in `stream` | draws the cells as land (`terrain`), with `s.terrain()` in `show`. `s.height_at(x, z)` gives the height of the ground, `Pending` where it is not loaded, and `Empty` outside the world | `s.terrain()` stops the game with a message |
| `water: Kit.water` in `stream` or in `Kit.made_land` | draws lakes, rivers and the sea (`Water` of `terrain`), with `s.water(bodies, now_ns)` after `s.terrain()` in `show` | `s.water(..)` stops the game with a message |
| `heights: Kit.heights(Vale.land, { of, put })` | has the heights of a whole land in its world, for steps far from the loaded cells (`HeightTable` of `terrain`, whose README has the memory for each size of land). The game is `Ready` when all of them are there | the world keeps `HeightTable.none`, where each point is `Outside` |
| `troops: Kit.troops({ figures, fallen })` | draws crowds of animated figures (`troops` of rocconstein), with `s.troops(w.men)` and `s.fallen(w.fallen)` in `show`. It needs `models: Kit.draw_models` and the pack of the figures in `packs` | `s.troops(..)` stops the game with a message |
| `objects: Kit.objects({ of, put, make! })` | makes the GPU objects of its own draws, such as marks, a small map or particles, see below | it draws what `Show` has |
| `passes: \|w, pen, eye, cues\| ..` | does GPU work in each frame before the picture, such as smoke. `cues` has the cues of all steps of the frame | no such work |
| `font_files: Book.file_sheet` | has fonts from files | such a font gives `Failed` with the line to add |
| `debug: Kit.debug(tools, ink)` | has the panel of the package `debug`: the counters of a turn, numbers of the world, knobs, the phase that allocates. `k.with_panel(Debug.toggle)` opens it, and `show` asks `s.debugs(0)` whether to draw the first group | no panel. `s.debugs` is False |
| `live: Live.level({ .. })` | goes on after a change of its level or its code in `boink dev`, see below | the game starts again after each build |
| `net: RoccoNet.part({ room, over_room, frame })`, with `Kit.online!` in `init!` | plays with others over a relay (`net` and `lockstep` of rocconstein), see below | no line, and no code for one |
| `no_gpu: Kit.run_without_gpu` | also runs with no GPU, for tests and servers: it steps as with a GPU, draws nothing and loads no models, packs, texts or audio. `fault` says why | `Failed` |

In `boink dev`, a game with `packs` loads a changed pack in place, and the game goes on (packages/devmode: a release build has no byte of this). On the web, the page loads again when the game cannot take a change in place: a change of the images of a pack (those that `words` takes are on the pages of the book), or of a skeleton or a socket. A line of `boink dev` names the pack and the reason. It also loads again when a change makes a build, such as a new or a removed name. A desktop app starts again in the same cases. After a build the game starts again, or goes on with `live`. The files of `assets/` that are not in a pack are for the app to watch (`Asset.changed!`).

The parts that each turn writes (the input, the sounds, the rumble, the picture, the models and the cells) are together in one place, `Held`, which a turn does not allocate again. So they add nothing to the bytes of a turn, whether a game uses them or not. A game reads `k.pads_lost()` and `k.installed()` from them, and changes the input with `Kit.input`.

### GPU objects of the game

`objects` makes what only this game draws with, and says where in the world it is:

```roc
objects: Kit.objects({
	of: |w| w.gpu,
	put: |w, gpu| { ..w, gpu },
	make!: |gpu| {
		marks = gpu.marks!()?
		map = gpu.canvas!({ width: 128, height: 128 })?
		Ok({ marks, map })
	},
}),
```

`start` gives the world `Marks.no_handles` and `Canvas.no_handles`, which draw nothing. `Kit` calls `make!` in the load, and gives the objects to each new world (`Kit.play`, `Kit.reload`). So `show` draws with the handles and asks nothing. An error is in `Failed` with the name of the part. `Kit` asks for the pipelines of its own parts before the canvas is there, but for those of `make!` only when `make!` runs. So give `make!` few kits with a new pipeline. `RoccoObjects` has `marks!`, `canvas!`, `streams!`, `gizmo!`, `particles!`, `upload!` for a buffer, and `make!` for any other `Gfx.Kit`.

Particles move in `passes`, once in each frame. A step tells what happened with a cue, so a frame with three steps has the smoke of all three, and a step that a rollback runs again makes no second puff:

```roc
passes: |w, pen, eye, cues| {
	(fx1, pen1) = cues.fold((w.fx, pen), |(fx, p), news| match news {
		Start({ id, what: Shot(at), .. }) => fx.emit(p, puff(at, id))
		_ => (fx, p)
	})
	(fx2, pen2) = fx1.step(pen1, eye.frame.gap_ns.to_f32() / 1000000000)
	({ ..w, fx: fx2 }, pen2)
},
```

A cue that finds no room is dropped, so give `cues.room` of the `Game.Spec` the most shots of a frame.

### A game that goes on while you change it

`Live.level` of the package [`live`](../live/Live.roc) names what of the world goes on, as the sections of a save do. A release build has no byte of it. [tests/live/yard](../../tests/live/yard/Place.roc) is a whole game. It needs these parts:

| Part | Why |
| --- | --- |
| `live: Live.level({ data: "Yard.rows", .. })` in the spec | the level of `Yard.rocl` and the state of the game |
| `keep = Kit.keep(spec, kit)`, with the type `Ctx.Keep(Model)`, in `App.{ .. }` | the game goes on after a build. If the state does not fit the new types, the game starts again, and the console says why |
| the level in the world (`w.level`), and `Yard.built` at one place of the app | the running game can take another level |
| `is_eq : _`, `encoder_for : _` and `parser_for : _` in the kind of the level | the rows go to the game as bytes |

| Change | In the running game |
| --- | --- |
| a value in `Yard.rocl` | no build. The new walls are there, and each thing that did not change goes on from its state. A thing whose own place, kind, body or look changed enters again |
| an item of a level with thousands of items | the same, and the compiler reads only the changed items when `Yard.rocl` has `built = yard.build()` with nothing after it. The first change after a checkout compiles all of them |
| a new name of an item | no build, but for an app that reads `Yard.names` |
| a table (`scene.Table`) in a `.rocl` file | no build. The world has the new table, and the game makes again what it takes from it |
| a type in `Yard.rocl`, or code | a build. The game goes on |
| a second use of `Yard.built`, or a use of another value of `Yard` | each change of a value is a build, because this code has the old value. A line of `boink dev` names the file and the line of the use. An `expect` at the start of a line does not count |

This works on the web, DVUI and Android. The iOS simulator uses the same way, which was not tried with a game there or on a device. On Blitz and macOS a changed value is a build.

A game with `open!` starts again after a build, because `open!` makes its world. Without a build it goes on.

The heights of a land from files (`Kit.land`) go to the running game with `land: Live.land({ ground, sim, changed })` beside `tables`: the picture, the colliders, and with `changed` the ways ([terrain](https://github.com/Karakatiza666/rocconstein/tree/main/packages/terrain)).

A map of `areas` in a `.rocl` file goes to the running game with `tables: [Live.areas("Field.rows", |w| w.map, set)]`. `set` gets the world, the new map and the boxes in which it changed, and makes again only what lies there. A change of numbers in literals takes no compiler. A map with a fault, such as an outline that crosses itself, leaves the old one, and `Kit.fault` or the report of `boink dev` names its line.

```roc
set = |w, map, boxes| Ok({
	..w,
	map,
	is_new: True,
	unpainted: w.unpainted.concat(boxes),
	cells: w.cells.concat(boxes),                                # what `navgrid` still has of the old map
	mesh: Old,
})

# in `show`
drawn = s.repaint_ground_in(w.version, w.boxes, 0, w.picture.data)   # writes once for each version

# in `view`, one part for each frame, while the units go on the old ground
later = |w|
	if w.is_new {
		{ ..w, is_new: False }                                   # the frame that took the map
	} else if !w.unpainted.is_empty() {
		{ ..w, picture: w.map.picture({ look: Land.look }), boxes: w.unpainted, unpainted: [], version: w.version + 1 }
	} else if !w.cells.is_empty() {
		{ ..w, cells: [], grid: w.grid.relayer("areas", w.cells, |p| w.map.at(p).index()), renews: True }
	} else if w.renews {
		{ ..w, grid: w.grid.renew(), renews: False }
	} else {
		match w.mesh {
			Fits => w
			Old => { ..w, mesh: Making(Ground.begin(w.map.outlines(0.1), size, walkers)) }
			Making(work) =>
				match Ground.go(work, w.ground, |g| g, 2000) {
					Making(next) => { ..w, mesh: Making(next) }
					Made(ground) => { ..w, mesh: Fits, ground, spot: Ground.nowhere }   # with the houses of the old one
				}
		}
	}
```

In a match in lockstep call `later` in a step and not in `view`, with 500 in place of 2000, because a late frame has up to four steps.

The longest time between two frames after a moved area, for a map of 512 m with 43 areas in a browser on a laptop:

| Build | All in one frame | In parts |
| --- | --- | --- |
| `boink dev` | 560 to 980 ms | 33 to 57 ms, the first change 80 to 92 ms |
| `boink dev --opt=speed` | 120 to 140 ms | 19 to 40 ms as with no change, the first change 63 ms |

[tests/live/field](../../tests/live/field/Walk.roc) is a whole game with it.

When the areas also shape the ground (`level`, `flat`, `cut`, `raise`), `set` takes `boxes = w.map.heights().changed(map.heights())` and counts `rises` up by 1, and `show` calls `s.remake_ground(w.rises, w.risen, w.height)` in each frame. Only the tiles in the boxes are made again. A number that `show` never got makes all tiles again.

Game data with no place, such as costs and lessons, is a `scene.Table`. `Live.table("Rules.rows", get, set)` names the table of the world, and `set` also makes what the game takes from it, such as flat lists of numbers. A game with a level writes `tables: [..]` in `Live.level`, and a game with no level writes `live: Live.tables({ tables, sections, rejoin })`. Each table needs `encoder_for : _` and `parser_for : _` in its tags, `Rules.built` at one place of the app outside of the `.rocl` files, and its name of the file in the code. A `.rocl` file may read `Rules.built` to check its own rows, but it must keep no number of that table. A new or a renamed row needs a build.

### Several players

`net` of the spec says where the room is in the world, and what each frame does with the clock before the steps. For a match in lockstep:

```roc
net: RoccoNet.part({
	room: |w| w.line.room(),
	over_room: |w, f| { ..w, line: w.line.over_room(f) },
	frame: |w, now| {
		line = w.line.frame(now)
		({ ..w, line }, line.drive())
	},
}),
```

`init!` starts the task that keeps the line. It opens a line when the game enters a room, and opens a new one when it breaks, for about 40 s:

```roc
Kit.online!(ctx, spec, kit, { url: |m| m.relay, open!: |io, url| WebSocket.connect!(io, { url: url }) })
```

On the web the address can be a path such as `/relay`, for a relay that also gives the page. `Kit.mode(Paused)` stops only this machine, and the others then wait for it. For a pause of the match use `pause` of the line. `examples/herd` of rocconstein is a whole game.

### Keys that the player changes

| What | How |
| --- | --- |
| Wait for a new key | `k.input(\|m\| m.listen(AnyDevice))`, then `k.listening()` until `k.heard()` has the key |
| Is the key taken? | `Rebind.conflicts(k.keys(), "play", Fire, key)` lists the other actions with this key. The kit changes none of them: both actions keep the key until the player decides, so show the list |
| Take the key | `k.rebind(\|b\| Rebind.rebind(b, "play", Fire, 0, key))` |
| Store the choice | `Rebind.to_text(k.keys())`, one line for each changed key: context, action, place among the keys of the action, key of the game, new key. It is empty with no change |
| Restore it | `k.rebind(\|b\| Rebind.from_text(b, text))`, once at the start. Ask `conflicts` again after a new release: a new action can have a key that the player took |
| Back to standard | `k.rebind(\|b\| Rebind.from_text(b, ""))` |

In a new release, an action that is new has the key of the spec, and the choice of the player stays when the spec has another key for an action. A line is skipped when its context, its action or its place is gone.

A new part of `Kit` has this form too. The compiler leaves code out only when the functions of a missing field are all that call it. It keeps both branches of a `match` on a field, and it keeps code that depends on a value, such as the tag of `picture`.

The 2D game of the tests has 456 KB of wasm (188 KB with gzip) without packs and 562 KB (230 KB) with them, built with `--opt=size` for a release.

## Without a part of Kit

| The game wants | It writes |
| --- | --- |
| a draw that `Show` does not have | `show.stage(c, \|stage, c, alpha\| ..)` |
| another order in the frame, or code between the parts | its own `turn` from `Kit.step`, `Kit.show`, `Kit.quiet` and `Kit.idle`, for `Frame.loop`. `Kit.turn` is the example |
| no `Kit` | `Game.step`, `Stage`, `Models` and `Speakers` with the modules below. `Cove.Bare` in the tests is the same game in this form, and a test compares the bytes of both |

The world, the spec of the game and the function `show` stay the same in the first two.

## Modules

| Module | Content |
| --- | --- |
| `Kit` | the loop, the turn and the load task of a game |
| `Show` | what a frame shows and sounds like |
| `Held` | a value that a turn changes in place, so that its bytes are not copied into the new model. For the large parts of a game with no `Kit` |
| `RoccoFrame` | what a frame lends to the steps, the `Frame.Spec` and the `Frame.Out` |
| `RoccoInput` | the actions of a frame |
| `RoccoSound` | the clock of the sounds |
| `RoccoGpu` | the device and the canvas, and the GPU objects of a `Gfx.Kit`. For a load task of a game with no `Kit`: `stage!`, `models!` and `run!` |
| `RoccoObjects` | what `objects` of the spec makes GPU objects with |
| `RoccoAssets` | the loads of an asset `Library` |
| `RoccoText` | the pictures and texts of a `Book` |
| `RoccoLand` | the loads of the cells of a land from files, which `Kit.land` uses |
| `RoccoMade` | the tiles of `Kit.made_land` |
| `RoccoNet` | the line of a game with several players to its relay: the field `net` and the task of `Kit.online!` |
| `RoccoWorker` | the physics service of `phys-worker`: open one, and `close!` it when the game changes to another |

## Cost

A turn of `Kit.loop` allocates nothing but the new model that Boink makes in each turn, the same for 1,000 and 10,000 entities. A turn of the game's own that names the spec makes 3 more allocations of together less than 1 KB, the lists in the `Game.Spec`.

## One copy of each package

An app must name the rocconstein packages by the same path or URL as this package does. With two names the app has two copies of each type, and the compiler refuses the mix.

## Before the release

The header names the rocconstein packages by relative path into `.tmp/rocconstein`, the checkout of `.rocconstein-version`. Get it before a check or a test:

```sh
scripts/fetch-rocconstein.sh
tools/roc/roc test packages/rocco/main.roc
```

## Tests

The `ci.sh` step `rocco` runs the checks of this package and those of `tests/rocco`:

| Folder | Check |
| --- | --- |
| `kit` | the games on `Kit` with no host, and in a browser with packs. `SUITE=kit tests/copies/run.sh` counts the allocations |
| `encoder` | the commands of `stage` are those of `core.Encoder` |
| `particles` | the compute words of `gpu` in `core.Encoder` give on WebGPU the buffers of the CPU executor |
| `parts.py` | what each optional part of `Kit` costs a game that does not have it |
| `types` | the Boink values fit the `where` clauses of `gpu`, `input` and `phys-worker` |
| `rocks` | 10,000 rocks in a browser |
| `phys` | the physics service in a browser and on DVUI |

## Release

`scripts/release.sh` makes the bundle `rocco`: it turns the `core` path into the core URL of the release, and each `.tmp/rocconstein` path into the URL of that bundle in the rocconstein release that `ROCCONSTEIN_URLS` names (docs/RELEASING.md "rocconstein and roc-boink"). `header-game.roc` of a release names all the packages of a game, and the README of rocconstein makes a first game with it.
