## rocco: rocconstein games on Boink. `Kit` is the frame loop and the load task of a game, and
## `Show` is what its frame shows. The other modules are the parts that `Kit` is made of, for a
## game that needs another order: `RoccoFrame`, `RoccoInput` and `RoccoSound` join the frame of
## Boink to the engine, `RoccoGpu` makes the GPU objects of a kit, `RoccoAssets` loads packs,
## `RoccoLand` loads the cells of a land, `RoccoHeights` loads its heights for the steps, `RoccoMade` makes those of `Kit.made_land`, `RoccoNet` keeps the line of a game with several players,
## `RoccoObjects` makes the GPU objects that a game asks for, `RoccoText` makes the pictures of the texts, `RoccoWorker` has the physics service, `Held`
## keeps a part of the model that a turn changes in place, and `Extra` has the state of the parts
## that a spec can leave out.
## An app that uses this package names each rocconstein package that it also imports by the
## same path (or URL) as this header, so that there is one copy of each type.
## The rocconstein paths are the checkout of `.rocconstein-version` (scripts/fetch-rocconstein.sh)
## until rocconstein 0.1.0 is released (README.md). Apps import this package as `rocco`.
package
	[Extra, Held, Kit, RoccoAssets, RoccoFrame, RoccoGpu, RoccoHeights, RoccoInput, RoccoLand, RoccoMade, RoccoNet, RoccoObjects, RoccoSound, RoccoText, RoccoWorker, Show]
	{
		anim: "../../.tmp/rocconstein/packages/anim/main.roc",
		assets: "../../.tmp/rocconstein/packages/assets/main.roc",
		core: "../core/main.roc",
		debug: "../../.tmp/rocconstein/packages/debug/main.roc",
		devmode: "../devmode/main.roc",
		draw: "../../.tmp/rocconstein/packages/draw/main.roc",
		game: "../../.tmp/rocconstein/packages/game/main.roc",
		gpu: "../../.tmp/rocconstein/packages/gpu/main.roc",
		input: "../../.tmp/rocconstein/packages/input/main.roc",
		net: "../../.tmp/rocconstein/packages/net/main.roc",
		particles: "../../.tmp/rocconstein/packages/particles/main.roc",
		phys: "../../.tmp/rocconstein/packages/phys/main.roc",
		phys_worker: "../../.tmp/rocconstein/packages/phys-worker/main.roc",
		rb: "../../.tmp/rocconstein/packages/core/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
		scene: "../../.tmp/rocconstein/packages/scene/main.roc",
		sound: "../../.tmp/rocconstein/packages/sound/main.roc",
		stage: "../../.tmp/rocconstein/packages/stage/main.roc",
		stream: "../../.tmp/rocconstein/packages/stream/main.roc",
		terrain: "../../.tmp/rocconstein/packages/terrain/main.roc",
		text: "../../.tmp/rocconstein/packages/text/main.roc",
		troops: "../../.tmp/rocconstein/packages/troops/main.roc",
	}
