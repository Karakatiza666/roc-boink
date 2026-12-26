## rocco: the adapter from the rocconstein packages to the Boink APIs `Frame`, `GpuDevice`,
## `Render` and `Worker`. `RoccoFrame`: the frame loop's spec and output. `RoccoGpu`: the GPU
## objects of a 3D or 2D scene and its resizes. `RoccoWorker`: the physics service.
## `RoccoInput`: core's `Controls` through the actions of `input`.
## An app that uses this package names each rocconstein package that it also imports by the
## same path (or URL) as this header, so that there is one copy of each type.
## The rocconstein paths are the checkout of `.rocconstein-version` (scripts/fetch-rocconstein.sh)
## until rocconstein 0.1.0 is released (README.md). Apps import this package as `rocco`.
package
	[RoccoFrame, RoccoGpu, RoccoInput, RoccoWorker]
	{
		core: "../core/main.roc",
		draw: "../../.tmp/rocconstein/packages/draw/main.roc",
		input: "../../.tmp/rocconstein/packages/input/main.roc",
		phys_worker: "../../.tmp/rocconstein/packages/phys-worker/main.roc",
		rb: "../../.tmp/rocconstein/packages/core/main.roc",
		roc: "nightly-2026-12-16-0107675",
	}
